// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisDNS
@_exported import AspisModel
import Foundation
@preconcurrency import NetworkExtension

public protocol DNSTunnelCoordinating: Sendable {
    func status() async -> DNSTunnelStatus
    func statusUpdates() -> AsyncStream<DNSTunnelStatus>
    func start() async throws
    func stop() async
    /// Hands the current rules and settings to a running shield.
    func reloadRulesIfRunning() async
    /// Replaces a running macOS extension that came with another version of the app. Returns whether it had to.
    func updateExtensionIfNeeded() async throws -> Bool
    func fetchLiveSnapshot() async -> DNSShieldSnapshot?
    func clearLiveLog() async
}

#if os(iOS)
/// The VPN settings loaded last, and the status last seen for them.
///
/// Loading the settings makes iOS announce a status change. So whoever hears one must neither load them again nor act
/// on a status it already knows, or it never stops.
private final class LoadedTunnelManager: @unchecked Sendable {
    private let lock = NSLock()
    private var manager: NETunnelProviderManager?
    private var lastStatus: NEVPNStatus?

    var current: NETunnelProviderManager? { lock.withLock { manager } }

    func replace(with new: NETunnelProviderManager?) {
        lock.withLock {
            manager = new
            // Freshly loaded settings can say "invalid" for a moment, before the announcement.
            if let status = new?.connection.status, status != .invalid { lastStatus = status }
        }
    }

    /// The settings an announcement is about, if it says something new.
    func newlyChanged(_ connection: NEVPNConnection?) -> NETunnelProviderManager? {
        lock.withLock {
            guard let connection, connection === manager?.connection, connection.status != lastStatus else { return nil }
            lastStatus = connection.status
            return manager
        }
    }
}
#endif


/// How the macOS DNS extension gets going again after an app update replaced it.
///
/// macOS starts the new extension by itself. That can fail because the new one is not ready yet, and macOS does not try
/// again, so the shield would stay off until someone switches it off and on. But doing that while macOS is still
/// starting it makes macOS start it twice. The extension then crashes, and lookups that were open at that moment never
/// get an answer.
enum DNSExtensionUpdate {
    /// - Parameter isFiltering: Waits for the new extension and returns whether it filters.
    static func bringUp(isFiltering: () async -> Bool, restart: () async throws -> Void) async rethrows -> Bool {
        if await isFiltering() { return true }
        try await restart()
        return await isFiltering()
    }

    /// Whether the snapshot comes from the new extension and not from the one it replaces.
    static func isNew(_ snapshot: DNSShieldSnapshot, replacedAt: Date) -> Bool {
        // The extension sends whole seconds.
        snapshot.startedAt.timeIntervalSince1970 >= replacedAt.timeIntervalSince1970.rounded(.down)
    }
}

/// Finds the DNS extension that runs on this Mac. That is not always the one of this app: another copy of Aspis may be open, or macOS
/// has not replaced the extension yet.
enum DNSExtensionLookup {
    /// - Parameters:
    ///   - ownBuild: Build of the extension in this app.
    ///   - activeBuilds: Asks macOS which builds are active. Only needed if this app's own does not answer.
    ///   - ask: Asks the extension of one build. Nil stands for the builds without a name of their own. Returns nil if nobody answers.
    static func firstAnswer<Answer>(
        ownBuild: String?,
        activeBuilds: () async -> [String]?,
        ask: (_ build: String?) async -> Answer?
    ) async -> Answer? {
        if let ownBuild, let answer = await ask(ownBuild) { return answer }
        for build in await activeBuilds() ?? [] where build != ownBuild {
            if let answer = await ask(build) { return answer }
        }
        return await ask(nil)
    }
}

/// Switches the DNS Shield on and off, and asks it how it is doing:
/// - On the Mac it is a DNS proxy in a system extension, which works beside a VPN.
/// - On iPhone and iPad it is a VPN on the device that only takes the lookups, because a DNS proxy needs a managed device there.
public final class LiveDNSTunnelCoordinator: DNSTunnelCoordinating, Sendable {
    private static let ipcTimeoutSeconds: TimeInterval = 3.0

    private let features: Set<BuildFeature>
    private let store: any AspisStoring
    private let ipcQueue = DispatchQueue(label: "dev.barbiero.aspis.dns.ipc", qos: .userInitiated)
    #if os(iOS)
    private let loadedManager = LoadedTunnelManager()
    #endif

    public init(
        features: Set<BuildFeature> = BuildFeature.included,
        store: any AspisStoring = AspisStore()
    ) {
        self.features = features
        self.store = store
    }

    public func status() async -> DNSTunnelStatus {
        guard features.contains(.dnsShield) else {
            return .notInThisBuild
        }
        #if os(macOS)
        return await macOSDNSProxyStatus()
        #elseif os(iOS)
        do {
            guard let manager = try await loadExistingTunnelManager() else {
                return .notConfigured
            }
            return await status(of: manager)
        } catch {
            return .invalid(error.localizedDescription)
        }
        #else
        return .invalid("Unsupported platform")
        #endif
    }

    /// The system only knows that the extension runs. Whether it filters, only the extension can tell.
    private func verifiedStatus() async -> DNSTunnelStatus {
        .running(
            snapshot: await fetchLiveSnapshot(),
            expectedBlocklist: await store.loadConfiguration().dnsBlocklistHash
        )
    }

    public func updateExtensionIfNeeded() async throws -> Bool {
        #if os(macOS)
        guard features.contains(.dnsShield),
              await macOSProxyIsEnabled(),
              let bundled = Self.bundledExtensionVersion(),
              let enabled = await Self.activeExtensionVersions(),
              !enabled.contains(bundled)
        else { return false }
        let replacedAt = Date.now
        try await activateExtension()
        let isFiltering = try await DNSExtensionUpdate.bringUp(
            isFiltering: { await self.pushRulesUntilFiltering(startedSince: replacedAt) },
            restart: { try await self.restartMacOSDNSProxy() }
        )
        if !isFiltering, await macOSProxyIsEnabled() { throw DNSTunnelError.startedWithoutRules }
        return true
        #else
        return false
        #endif
    }

    public func statusUpdates() -> AsyncStream<DNSTunnelStatus> {
        guard features.contains(.dnsShield) else {
            return AsyncStream { continuation in
                continuation.yield(.notInThisBuild)
                continuation.finish()
            }
        }
        #if os(macOS) || os(iOS)
        #if os(macOS)
        let name = Notification.Name.NEDNSProxyConfigurationDidChange
        #else
        let name = Notification.Name.NEVPNStatusDidChange
        #endif
        return AsyncStream { continuation in
            nonisolated(unsafe) let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
                guard let self else { return }
                #if os(iOS)
                guard let manager = loadedManager.newlyChanged(notification.object as? NEVPNConnection) else { return }
                // Invalid: someone removed the settings, so look for them again.
                let isRemoved = manager.connection.status == .invalid
                Task { continuation.yield(isRemoved ? await self.status() : await self.status(of: manager)) }
                #else
                Task { continuation.yield(await self.status()) }
                #endif
            }
            continuation.onTermination = { _ in
                NotificationCenter.default.removeObserver(token)
            }
        }
        #else
        return AsyncStream { $0.finish() }
        #endif
    }

    public func start() async throws {
        guard features.contains(.dnsShield) else {
            throw DNSTunnelError.notInThisBuild
        }
        #if os(macOS)
        try await startMacOSDNSProxy()
        #elseif os(iOS)
        let manager = try await loadOrCreateTunnelManager()
        manager.isEnabled = true
        let connectRule = NEOnDemandRuleConnect()
        connectRule.interfaceTypeMatch = .any
        manager.onDemandRules = [connectRule]
        manager.isOnDemandEnabled = true
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
        do {
            try manager.connection.startVPNTunnel()
        } catch {
            throw DNSTunnelError.startFailed(error.localizedDescription)
        }
        #else
        throw DNSTunnelError.missingNetworkExtensionFramework
        #endif
    }

    public func stop() async {
        guard features.contains(.dnsShield) else { return }
        #if os(macOS)
        await stopMacOSDNSProxy()
        #elseif os(iOS)
        guard let manager = try? await loadExistingTunnelManager() else { return }
        // Disable On-Demand before stopping so iOS does not immediately reconnect the tunnel.
        manager.isOnDemandEnabled = false
        try? await manager.saveToPreferences()
        manager.connection.stopVPNTunnel()
        #endif
    }

    public func reloadRulesIfRunning() async {
        guard features.contains(.dnsShield) else { return }
        #if os(macOS)
        guard await macOSProxyIsEnabled() else { return }
        _ = await pushRulesOverMacOSXPC()
        #elseif os(iOS)
        _ = await sendIOSIPC(.reloadRules)
        #endif
    }

    public func fetchLiveSnapshot() async -> DNSShieldSnapshot? {
        guard features.contains(.dnsShield) else { return nil }
        let data: Data?
        #if os(macOS)
        data = await fetchMacOSSnapshotOverXPC()
        #elseif os(iOS)
        data = await sendIOSIPC(.getSnapshot)
        #else
        data = nil
        #endif
        guard let data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DNSShieldSnapshot.self, from: data)
    }

    public func clearLiveLog() async {
        guard features.contains(.dnsShield) else { return }
        #if os(macOS)
        await clearMacOSLogOverXPC()
        #elseif os(iOS)
        _ = await sendIOSIPC(.clearLog)
        #endif
    }

    // MARK: - macOS `NEDNSProxyProvider` System Extension + XPC

    #if os(macOS)
    /// The system's DNS proxy settings, freshly loaded. Nil if they are not for Aspis.
    private func loadProxyManager() async throws -> NEDNSProxyManager? {
        let manager = NEDNSProxyManager.shared()
        try await manager.loadFromPreferences()
        return manager.providerProtocol?.providerBundleIdentifier == ContentBlockerSlot.dnsProxyBundleIdentifier ? manager : nil
    }

    private func macOSDNSProxyStatus() async -> DNSTunnelStatus {
        do {
            guard let manager = try await loadProxyManager() else { return .notConfigured }
            return manager.isEnabled ? await verifiedStatus() : .disconnected
        } catch {
            return .invalid(error.localizedDescription)
        }
    }

    private func macOSProxyIsEnabled() async -> Bool {
        (try? await loadProxyManager())?.isEnabled == true
    }

    private static func bundledExtensionVersion() -> String? {
        let url = Bundle.main.bundleURL.appendingPathComponent(
            "Contents/Library/SystemExtensions/\(ContentBlockerSlot.dnsProxyBundleIdentifier).systemextension"
        )
        return Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    private static func activeExtensionVersions() async -> [String]? {
        await SystemExtensionActivationBridge().enabledVersions(bundleIdentifier: ContentBlockerSlot.dnsProxyBundleIdentifier)
    }

    private func activateExtension() async throws {
        let bridge = SystemExtensionActivationBridge()
        let outcome = await bridge.activate(bundleIdentifier: ContentBlockerSlot.dnsProxyBundleIdentifier)
        switch outcome {
        case .completed, .installed:
            break
        case .needsUserApproval:
            throw DNSTunnelError.awaitingSystemApproval
        case .willCompleteAfterReboot:
            throw DNSTunnelError.rebootRequired
        case .failed(let detail):
            throw DNSTunnelError.startFailed(detail)
        }
    }

    private func startMacOSDNSProxy() async throws {
        // 1. Activate the embedded System Extension (`dev.barbiero.aspis.dns-proxy`)
        try await activateExtension()

        // 2. Configure and enable `NEDNSProxyManager`
        let manager = NEDNSProxyManager.shared()
        try await manager.loadFromPreferences()

        let config = await store.loadConfiguration()
        let settingsData = (try? JSONEncoder().encode(config.dnsShieldSettings)) ?? Data()

        let proto = NEDNSProxyProviderProtocol()
        proto.providerBundleIdentifier = ContentBlockerSlot.dnsProxyBundleIdentifier
        proto.providerConfiguration = [
            AspisDNSProxyConfigKey.settingsJSON: settingsData,
            AspisDNSProxyConfigKey.allowlistDomains: config.allowlistedDomains
        ]

        manager.localizedDescription = "Aspis Local DNS Shield"
        manager.providerProtocol = proto
        manager.isEnabled = true

        do {
            try await manager.saveToPreferences()
        } catch {
            throw DNSTunnelError.startFailed(error.localizedDescription)
        }

        // 3. Push the compiled binary blocklist + config to the freshly launched System Extension over XPC
        guard await pushRulesUntilFiltering() else { throw DNSTunnelError.startedWithoutRules }
    }

    /// The extension needs a moment to launch, so this tries for a few seconds until it reports the rules.
    /// - Parameter startedSince: Answers from an extension that has been running for longer do not count.
    private func pushRulesUntilFiltering(startedSince: Date = .distantPast) async -> Bool {
        for delay in [0, 0.5, 1, 2, 4] {
            try? await Task.sleep(for: .seconds(delay))
            guard await pushRulesOverMacOSXPC(),
                  let snapshot = await fetchLiveSnapshot(),
                  DNSExtensionUpdate.isNew(snapshot, replacedAt: startedSince)
            else { continue }
            let expected = await store.loadConfiguration().dnsBlocklistHash
            if DNSTunnelStatus.running(snapshot: snapshot, expectedBlocklist: expected) == .connected { return true }
        }
        return false
    }

    /// Only for a proxy that did not start: see `DNSExtensionUpdate`.
    private func restartMacOSDNSProxy() async throws {
        guard await macOSProxyIsEnabled() else { return } // Switched off in the meantime.
        let manager = NEDNSProxyManager.shared()
        do {
            for isEnabled in [false, true] {
                manager.isEnabled = isEnabled
                try await manager.saveToPreferences()
                try await manager.loadFromPreferences()
                // Off is saved before the proxy has stopped. Starting it again too soon would start it twice.
                if !isEnabled { try? await Task.sleep(for: .seconds(1)) }
            }
        } catch {
            throw DNSTunnelError.startFailed(error.localizedDescription)
        }
    }

    private func stopMacOSDNSProxy() async {
        guard let manager = try? await loadProxyManager() else { return }
        manager.isEnabled = false
        try? await manager.saveToPreferences()
    }

    /// Returns nil if no extension answers.
    private func withMacOSXPC<T: Sendable>(
        _ invoke: @escaping @Sendable (any AspisDNSProxyXPCProtocol, @escaping @Sendable (T) -> Void) -> Void
    ) async -> T? {
        guard let requirement = XPCPeerRequirement.sameTeam(identifier: ContentBlockerSlot.dnsProxyBundleIdentifier) else { return nil }
        return await DNSExtensionLookup.firstAnswer(
            ownBuild: Self.bundledExtensionVersion(),
            activeBuilds: Self.activeExtensionVersions,
            ask: { build in
                await self.ask(ContentBlockerSlot.dnsProxyMachServiceName(build: build), requirement: requirement, invoke)
            }
        )
    }

    private func ask<T: Sendable>(
        _ machServiceName: String,
        requirement: String,
        _ invoke: @escaping @Sendable (any AspisDNSProxyXPCProtocol, @escaping @Sendable (T) -> Void) -> Void
    ) async -> T? {
        await withCheckedContinuation { continuation in
            let box = OneShotContinuation(continuation)
            nonisolated(unsafe) let connection = NSXPCConnection(machServiceName: machServiceName, options: [])
            connection.setCodeSigningRequirement(requirement)
            connection.remoteObjectInterface = NSXPCInterface(with: AspisDNSProxyXPCProtocol.self)

            let timer = DispatchSource.makeTimerSource(queue: ipcQueue)
            let finish: @Sendable (T?) -> Void = { value in
                timer.cancel()
                connection.invalidate()
                box.resume(returning: value)
            }

            timer.schedule(deadline: .now() + Self.ipcTimeoutSeconds)
            timer.setEventHandler {
                finish(nil)
            }
            timer.resume()

            connection.interruptionHandler = {
                finish(nil)
            }
            connection.invalidationHandler = {
                timer.cancel()
                box.resume(returning: nil)
            }
            connection.resume()

            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
                finish(nil)
            }) as? AspisDNSProxyXPCProtocol else {
                finish(nil)
                return
            }

            invoke(proxy) { finish($0) }
        }
    }

    private func fetchMacOSSnapshotOverXPC() async -> Data? {
        await withMacOSXPC { proxy, done in
            proxy.getSnapshot(reply: done)
        } ?? nil
    }

    private func pushRulesOverMacOSXPC() async -> Bool {
        let binaryData = await store.loadDNSBlocklistBinaryData()
        let config = await store.loadConfiguration()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let configData = try? encoder.encode(config)

        return await withMacOSXPC { proxy, done in
            proxy.updateRules(blocklistBinary: binaryData, configJSON: configData, reply: done)
        } ?? false
    }

    private func clearMacOSLogOverXPC() async {
        let _: Bool? = await withMacOSXPC { proxy, done in
            proxy.clearLog(reply: done)
        }
    }
    #endif

    // MARK: - iOS `NETunnelProviderManager` + Timeout-Guarded IPC

    #if os(iOS)
    private func status(of manager: NETunnelProviderManager) async -> DNSTunnelStatus {
        let status = mapVPNStatus(manager.connection.status)
        return status == .connected ? await verifiedStatus() : status
    }

    private func sendIOSIPC(_ request: DNSTunnelIPCRequest) async -> Data? {
        if loadedManager.current == nil { _ = try? await loadExistingTunnelManager() }
        guard let manager = loadedManager.current,
              manager.connection.status == .connected,
              let session = manager.connection as? NETunnelProviderSession,
              let payload = try? JSONEncoder().encode(request)
        else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            let box = OneShotContinuation(continuation)
            let timer = DispatchSource.makeTimerSource(queue: ipcQueue)
            timer.schedule(deadline: .now() + Self.ipcTimeoutSeconds)
            timer.setEventHandler {
                timer.cancel()
                box.resume(returning: nil)
            }
            timer.resume()

            do {
                try session.sendProviderMessage(payload) { responseData in
                    timer.cancel()
                    box.resume(returning: responseData)
                }
            } catch {
                timer.cancel()
                box.resume(returning: nil)
            }
        }
    }

    private func loadExistingTunnelManager() async throws -> NETunnelProviderManager? {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        let ours = managers.first { manager in
            let proto = manager.protocolConfiguration as? NETunnelProviderProtocol
            return proto?.providerBundleIdentifier == ContentBlockerSlot.dnsTunnelBundleIdentifier
        }
        loadedManager.replace(with: ours)
        return ours
    }

    private func loadOrCreateTunnelManager() async throws -> NETunnelProviderManager {
        if let existing = try await loadExistingTunnelManager() {
            return existing
        }
        let manager = NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = ContentBlockerSlot.dnsTunnelBundleIdentifier
        proto.serverAddress = "Aspis Local DNS (\(DNSShieldSettings.virtualDNSAddress))"
        manager.protocolConfiguration = proto
        manager.localizedDescription = "Aspis Local DNS Shield"
        manager.isEnabled = true
        loadedManager.replace(with: manager)
        return manager
    }

    private func mapVPNStatus(_ status: NEVPNStatus) -> DNSTunnelStatus {
        switch status {
        case .connected: .connected
        case .connecting: .connecting
        case .disconnecting: .disconnecting
        case .reasserting: .reasserting
        case .disconnected: .disconnected
        case .invalid: .invalid("VPN profile invalid")
        @unknown default: .disconnected
        }
    }
    #endif
}
