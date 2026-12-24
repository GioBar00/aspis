// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisDNS
@_exported import AspisModel
import Darwin
import Foundation
@preconcurrency import NetworkExtension
#if os(macOS)
@preconcurrency import SystemExtensions
#endif

/// Why a DNS Shield that is switched on does not filter.
public enum DNSShieldProblem: Equatable, Sendable {
    case notAnswering
    case rulesNotLoaded
}

public enum DNSTunnelStatus: Equatable, Sendable {
    /// On, and confirmed to filter with the current rules.
    case connected
    /// Switched on, but not filtering as it should.
    case notFiltering(DNSShieldProblem)
    case connecting
    case disconnecting
    case reasserting
    case awaitingSystemApproval
    case disconnected
    case notConfigured
    case unavailableInAppStoreBuild
    case invalid(String)

    /// Whether the shield is switched on. See `isFiltering` for whether it also works.
    public var isActive: Bool {
        switch self {
        case .connected, .notFiltering, .connecting, .reasserting: true
        default: false
        }
    }

    public var isFiltering: Bool {
        self == .connected
    }

    /// Status of a shield that the system reports as running, judged by what it says about itself.
    static func running(snapshot: DNSShieldSnapshot?, expectedBlocklist: String?) -> DNSTunnelStatus {
        guard let snapshot else { return .notFiltering(.notAnswering) }
        guard let expectedBlocklist, snapshot.blocklistSHA256 == expectedBlocklist else {
            return .notFiltering(.rulesNotLoaded)
        }
        return .connected
    }

    public var label: String {
        switch self {
        case .connected: String(localized: "dns.status.active", defaultValue: "Active", bundle: .module)
        case .notFiltering: String(localized: "dns.status.not_filtering", defaultValue: "On, but Not Working", bundle: .module)
        case .connecting: String(localized: "dns.status.starting", defaultValue: "Starting…", bundle: .module)
        case .disconnecting: String(localized: "dns.status.stopping", defaultValue: "Stopping…", bundle: .module)
        case .reasserting: String(localized: "dns.status.reconnecting", defaultValue: "Reconnecting…", bundle: .module)
        case .awaitingSystemApproval: String(localized: "dns.status.needs_approval", defaultValue: "Approval Needed", bundle: .module)
        case .disconnected: String(localized: "dns.status.stopped", defaultValue: "Stopped", bundle: .module)
        case .notConfigured: String(localized: "dns.status.not_set_up", defaultValue: "Not Set Up", bundle: .module)
        case .unavailableInAppStoreBuild: String(localized: "dns.status.personal_only", defaultValue: "Not in This Version", bundle: .module)
        case .invalid: String(localized: "dns.status.unavailable", defaultValue: "Unavailable", bundle: .module)
        }
    }
}

/// Another VPN that is on, judged by the addresses of this device's tunnels. An app gets no list of other VPNs, and the system
/// has tunnels of its own, such as the one to a Mac with Xcode. So this finds only those with addresses that the system never
/// uses, and names one only if its addresses are nobody else's.
public enum OtherVPN: Equatable, Sendable {
    case tailscale
    case unnamed

    public static func active() -> OtherVPN? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }

        var addresses: [String] = []
        for interface in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let interface = interface?.pointee else { break }
            guard Int32(interface.ifa_flags) & (IFF_UP | IFF_RUNNING) == IFF_UP | IFF_RUNNING,
                  String(cString: interface.ifa_name).hasPrefix("utun"),
                  let address = interface.ifa_addr
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            addresses.append(String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
        }
        return from(tunnelAddresses: addresses)
    }

    /// `fd7a:115c:a1e0::/48` is Tailscale's own. `100.64.0.0/10` is used by Tailscale, NetBird, Cloudflare and others.
    static func from(tunnelAddresses: [String]) -> OtherVPN? {
        if tunnelAddresses.contains(where: { $0.hasPrefix("fd7a:115c:a1e0:") }) { return .tailscale }
        return tunnelAddresses.contains { address in
            let parts = address.split(separator: ".").compactMap { UInt8($0) }
            return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
        } ? .unnamed : nil
    }
}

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

public enum DNSTunnelError: Error, LocalizedError, Equatable, Sendable {
    case unavailableInAppStoreBuild
    case missingNetworkExtensionFramework
    case awaitingSystemApproval
    case rebootRequired
    case startedWithoutRules
    case startFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailableInAppStoreBuild:
            String(localized: "dns.error.not_included", defaultValue: "This version of Aspis cannot block ads in other apps.", bundle: .module)
        case .missingNetworkExtensionFramework:
            String(localized: "dns.error.unsupported", defaultValue: "Blocking in other apps does not work on this device.", bundle: .module)
        case .awaitingSystemApproval:
            String(localized: "dns.error.needs_approval", defaultValue: "Allow Aspis in System Settings → General → Login Items & Extensions, then turn on blocking in other apps again.", bundle: .module)
        case .rebootRequired:
            String(localized: "dns.error.restart", defaultValue: "Restart your Mac to finish updating the blocking in other apps.", bundle: .module)
        case .startedWithoutRules:
            String(localized: "dns.error.rules_not_loaded", defaultValue: "Blocking in other apps is on but did not load its rules, so it blocks nothing yet. Turn it off and on again.", bundle: .module)
        case .startFailed(let detail):
            String(localized: "dns.error.start_failed", defaultValue: "Blocking in other apps could not start: \(detail)", bundle: .module)
        }
    }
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

private final class ObserverTokenBox: @unchecked Sendable {
    let token: any NSObjectProtocol
    init(_ token: any NSObjectProtocol) { self.token = token }
}

#if os(macOS)
private final class XPCConnectionBox: @unchecked Sendable {
    let connection: NSXPCConnection
    init(_ connection: NSXPCConnection) { self.connection = connection }
}

/// Bridges `OSSystemExtensionRequestDelegate` into Swift structured concurrency.
private final class SystemExtensionActivationBridge: NSObject, OSSystemExtensionRequestDelegate, @unchecked Sendable {
    enum Outcome: Sendable {
        case completed
        case willCompleteAfterReboot
        case needsUserApproval
        case failed(String)
        case installed(versions: [String])
    }

    private let lock = NSLock()
    private var continuation: CheckedContinuation<Outcome, Never>?

    func activate(bundleIdentifier: String) async -> Outcome {
        await submit(.activationRequest(forExtensionWithIdentifier: bundleIdentifier, queue: .main))
    }

    /// Build numbers of the copies of the extension that are switched on. `nil` if macOS does not say.
    func enabledVersions(bundleIdentifier: String) async -> [String]? {
        let outcome = await submit(.propertiesRequest(forExtensionWithIdentifier: bundleIdentifier, queue: .main))
        guard case .installed(let versions) = outcome else { return nil }
        return versions
    }

    private func submit(_ request: OSSystemExtensionRequest) async -> Outcome {
        await withCheckedContinuation { continuation in
            lock.withLock { self.continuation = continuation }
            request.delegate = self
            OSSystemExtensionManager.shared.submitRequest(request)
        }
    }

    func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        finish(with: .installed(versions: properties.filter(\.isEnabled).map(\.bundleVersion)))
    }

    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        finish(with: .needsUserApproval)
    }

    func request(
        _ request: OSSystemExtensionRequest,
        didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        switch result {
        case .completed:
            finish(with: .completed)
        case .willCompleteAfterReboot:
            finish(with: .willCompleteAfterReboot)
        @unknown default:
            finish(with: .completed)
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: any Error) {
        finish(with: .failed(error.localizedDescription))
    }

    private func finish(with outcome: Outcome) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: outcome)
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

/// Manages Layer 3 Local DNS Shield across platforms (`Personal` build flavor):
/// - **macOS**: `NEDNSProxyProvider` System Extension (`OSSystemExtensionManager` + `NEDNSProxyManager` + XPC)
///   for native UDP+TCP+IPv4+IPv6 DNS filtering and true Tailscale MagicDNS coexistence.
/// - **iOS / iPadOS**: `NEPacketTunnelProvider` local DNS-only split tunnel (`NETunnelProviderManager` +
///   `NEOnDemandRuleConnect` + timeout-guarded `sendProviderMessage` IPC).
public final class LiveDNSTunnelCoordinator: DNSTunnelCoordinating, @unchecked Sendable {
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
            return .unavailableInAppStoreBuild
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
              let enabled = await SystemExtensionActivationBridge()
                  .enabledVersions(bundleIdentifier: ContentBlockerSlot.dnsProxyBundleIdentifier),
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
                continuation.yield(.unavailableInAppStoreBuild)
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
            let tokenBox = ObserverTokenBox(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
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
            )
            continuation.onTermination = { _ in
                NotificationCenter.default.removeObserver(tokenBox.token)
            }
        }
        #else
        return AsyncStream { $0.finish() }
        #endif
    }

    public func start() async throws {
        guard features.contains(.dnsShield) else {
            throw DNSTunnelError.unavailableInAppStoreBuild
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

    private func withMacOSXPC<T: Sendable>(
        defaultValue: T,
        _ invoke: @escaping @Sendable (any AspisDNSProxyXPCProtocol, @escaping @Sendable (T) -> Void) -> Void
    ) async -> T {
        let machServiceName = ContentBlockerSlot.resolvedDNSProxyMachServiceName(bundle: .main)
        guard let requirement = XPCPeerRequirement.sameTeam(identifier: ContentBlockerSlot.dnsProxyBundleIdentifier) else {
            return defaultValue
        }
        return await withCheckedContinuation { continuation in
            let box = OneShotContinuation(continuation)
            let connBox = XPCConnectionBox(NSXPCConnection(machServiceName: machServiceName, options: []))
            connBox.connection.setCodeSigningRequirement(requirement)
            connBox.connection.remoteObjectInterface = NSXPCInterface(with: AspisDNSProxyXPCProtocol.self)

            let timer = DispatchSource.makeTimerSource(queue: ipcQueue)
            let finish: @Sendable (T) -> Void = { value in
                timer.cancel()
                connBox.connection.invalidate()
                box.resume(returning: value)
            }

            timer.schedule(deadline: .now() + Self.ipcTimeoutSeconds)
            timer.setEventHandler {
                finish(defaultValue)
            }
            timer.resume()

            connBox.connection.interruptionHandler = {
                finish(defaultValue)
            }
            connBox.connection.invalidationHandler = {
                timer.cancel()
                box.resume(returning: defaultValue)
            }
            connBox.connection.resume()

            guard let proxy = connBox.connection.remoteObjectProxyWithErrorHandler({ _ in
                finish(defaultValue)
            }) as? AspisDNSProxyXPCProtocol else {
                finish(defaultValue)
                return
            }

            invoke(proxy, finish)
        }
    }

    private func fetchMacOSSnapshotOverXPC() async -> Data? {
        await withMacOSXPC(defaultValue: nil) { proxy, done in
            proxy.getSnapshot(reply: done)
        }
    }

    private func pushRulesOverMacOSXPC() async -> Bool {
        let binaryData = await store.loadDNSBlocklistBinaryData()
        let config = await store.loadConfiguration()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let configData = try? encoder.encode(config)

        return await withMacOSXPC(defaultValue: false) { proxy, done in
            proxy.updateRules(blocklistBinary: binaryData, configJSON: configData, reply: done)
        }
    }

    private func clearMacOSLogOverXPC() async {
        _ = await withMacOSXPC(defaultValue: false) { proxy, done in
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
