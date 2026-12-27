// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@_exported import AspisDNS
@_exported import AspisModel
import Foundation
#if os(macOS)
import Network
@preconcurrency import NetworkExtension
import os

/// Engine of the macOS `NEDNSProxyProvider` System Extension.
///
/// It answers UDP and TCP DNS flows through `DNSResolverPipeline` and offers an XPC service
/// (`NEMachServiceName`) to the Aspis app, which pushes the compiled rules and reads the live status.
public final class AspisDNSProxyEngine: NSObject, NSXPCListenerDelegate, AspisDNSProxyXPCProtocol, @unchecked Sendable {
    private static let maxTCPFrameBytes = 16_384
    private static let maxConcurrentFlows = 512
    private static let idleLimit: Duration = .seconds(30)

    private let pipeline: DNSResolverPipeline
    private let rules: DNSProxyRuleStore
    private let clientRequirement: String?
    private let slots = TaskSlots(limit: AspisDNSProxyEngine.maxConcurrentFlows)
    private let lock = NSLock()
    private var xpcListener: NSXPCListener?
    private var network: NetworkSignature?

    /// State lives in the extension's own container, the one place its sandbox lets it write to.
    public override convenience init() {
        let support = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        self.init(
            stateDirectory: (support ?? FileManager.default.temporaryDirectory)
                .appendingPathComponent(ContentBlockerSlot.dnsProxyBundleIdentifier, isDirectory: true),
            pipeline: DNSResolverPipeline(transport: .dnsProxySystemExtension),
            clientRequirement: XPCPeerRequirement.sameTeam(identifier: ContentBlockerSlot.appBundleIdentifier)
        )
    }

    /// - Parameter clientRequirement: Code signing requirement for XPC clients. Without one, nobody gets in.
    init(stateDirectory: URL, pipeline: DNSResolverPipeline, clientRequirement: String?) {
        self.pipeline = pipeline
        self.rules = DNSProxyRuleStore(directory: stateDirectory, pipeline: pipeline)
        self.clientRequirement = clientRequirement
        super.init()
    }

    /// - Parameter initialConfig: Settings from the proxy configuration, used until the app has pushed any.
    public func start(initialConfig: DNSTunnelConfigSlice? = nil) async {
        await rules.load(fallback: initialConfig)
        slots.open()
        startXPCListener()
    }

    public func stop() async {
        let listener = lock.withLock {
            defer { xpcListener = nil }
            return xpcListener
        }
        listener?.invalidate()
        slots.closeAndCancelAll()
        await pipeline.handleNetworkChange()
    }

    public func handlePathUpdate(_ path: Network.NWPath) async {
        let current = NetworkSignature(path: path, ignoringTunnels: false)
        let previous = lock.withLock {
            defer { network = current }
            return network
        }
        guard let previous, previous != current else { return }
        await pipeline.handleNetworkChange()
    }

    public func handleWake() async {
        await pipeline.handleNetworkChange()
    }

    /// Domains that VPNs and configuration profiles assign to a server of their own.
    public func updateSystemDNSSettings(_ settings: [NEDNSSettings]) async {
        await pipeline.setAssignedDomains(settings.flatMap { $0.matchDomains ?? [] })
    }

    /// Entry point invoked by `NEDNSProxyProvider.handleNewFlow(_:)`.
    public func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        if let udpFlow = flow as? NEAppProxyUDPFlow {
            return slots.run { [weak self] in await self?.processUDPFlow(udpFlow) }
        }
        if let tcpFlow = flow as? NEAppProxyTCPFlow {
            return slots.run { [weak self] in await self?.processTCPFlow(tcpFlow) }
        }
        return false
    }

    // MARK: - Flows

    private func processUDPFlow(_ flow: NEAppProxyUDPFlow) async {
        defer { Self.close(flow) }
        do { try await flow.open(withLocalFlowEndpoint: nil) } catch { return }

        let activity = ActivityClock()
        let idleWatch = closeWhenIdle(flow, activity)
        defer { idleWatch.cancel() }

        // A flow takes one write at a time, so the answers queue up here.
        let (replies, sink) = AsyncStream.makeStream(of: (Data, Network.NWEndpoint).self)
        let writer = Task {
            for await reply in replies {
                do { try await flow.writeDatagrams([reply]) } catch { return }
                activity.touch()
            }
        }

        // One slow lookup must not hold up the others on the same flow.
        await withDiscardingTaskGroup { group in
            while !Task.isCancelled {
                let (datagrams, error) = await flow.readDatagrams()
                guard error == nil, let datagrams, !datagrams.isEmpty else { break }
                activity.touch()
                for (query, endpoint) in datagrams {
                    group.addTask { [pipeline] in
                        let server = NetworkSignature.address(of: endpoint)
                        if let reply = await pipeline.handleDNSQuery(query, originalServer: server) {
                            sink.yield((reply, endpoint))
                        }
                    }
                }
            }
        }
        sink.finish()
        await writer.value
    }

    /// DNS over TCP: each message follows its length in two bytes (RFC 1035).
    private func processTCPFlow(_ flow: NEAppProxyTCPFlow) async {
        defer { Self.close(flow) }
        do { try await flow.open(withLocalFlowEndpoint: nil) } catch { return }

        let activity = ActivityClock()
        let idleWatch = closeWhenIdle(flow, activity)
        defer { idleWatch.cancel() }

        let server = NetworkSignature.address(of: flow.remoteFlowEndpoint)
        var buffer = Data()

        while !Task.isCancelled {
            let chunk: Data? = await withCheckedContinuation { continuation in
                flow.readData { data, error in
                    continuation.resume(returning: error == nil ? data : nil)
                }
            }
            guard let chunk, !chunk.isEmpty, buffer.count + chunk.count <= Self.maxTCPFrameBytes * 2 else { return }
            activity.touch()
            buffer.append(chunk)

            while buffer.count >= 2 {
                let length = Int(buffer[buffer.startIndex]) << 8 | Int(buffer[buffer.startIndex + 1])
                guard length >= DNSWireCodec.headerSize, length <= Self.maxTCPFrameBytes else { return }
                guard buffer.count >= 2 + length else { break }
                let query = Data(buffer.dropFirst(2).prefix(length))
                buffer.removeFirst(2 + length)

                guard let reply = await pipeline.handleDNSQuery(query, forTCP: true, originalServer: server),
                      reply.count <= Int(UInt16.max)
                else { continue }

                let header = withUnsafeBytes(of: UInt16(reply.count).bigEndian) { Data($0) }
                let written: Bool = await withCheckedContinuation { continuation in
                    flow.write(header + reply) { continuation.resume(returning: $0 == nil) }
                }
                guard written else { return }
                activity.touch()
            }
        }
    }

    /// Closing the flow makes the pending read return, which ends its task and frees its slot.
    private func closeWhenIdle(_ flow: NEAppProxyFlow, _ activity: ActivityClock) -> Task<Void, Never> {
        Task {
            if await activity.waitUntilIdle(for: Self.idleLimit) { Self.close(flow) }
        }
    }

    private static func close(_ flow: NEAppProxyFlow) {
        flow.closeReadWithError(nil)
        flow.closeWriteWithError(nil)
    }

    // MARK: - XPC service

    private func startXPCListener() {
        guard let name = ContentBlockerSlot.ownDNSProxyMachServiceName() else { return }
        let listener = NSXPCListener(machServiceName: name)
        listener.delegate = self
        let previous = lock.withLock {
            defer { xpcListener = listener }
            return xpcListener
        }
        previous?.invalidate()
        listener.resume()
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let clientRequirement else { return false }
        connection.setCodeSigningRequirement(clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: AspisDNSProxyXPCProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    public func getSnapshot(reply: @escaping @Sendable (Data?) -> Void) {
        Task { reply(await pipeline.encodedSnapshot()) }
    }

    public func updateRules(
        blocklistBinary: Data?,
        configJSON: Data?,
        reply: @escaping @Sendable (Bool) -> Void
    ) {
        Task { reply(await rules.update(blocklistBinary: blocklistBinary, configJSON: configJSON)) }
    }

    public func clearLog(reply: @escaping @Sendable (Bool) -> Void) {
        Task {
            await pipeline.clearLog()
            reply(true)
        }
    }
}

/// The rules the proxy filters with. A copy on disk lets it filter right after a restart, before the
/// app has run.
actor DNSProxyRuleStore {
    private static let logger = Logger(subsystem: ContentBlockerSlot.dnsProxyBundleIdentifier, category: "rules")

    private let directory: URL
    private let pipeline: DNSResolverPipeline
    private var rules = DNSRules()

    init(directory: URL, pipeline: DNSResolverPipeline) {
        self.directory = directory
        self.pipeline = pipeline
    }

    private var binaryURL: URL { directory.appendingPathComponent("dns-blocklist.bin", isDirectory: false) }
    private var configURL: URL { directory.appendingPathComponent("config.json", isDirectory: false) }

    func load(fallback: DNSTunnelConfigSlice?) async {
        do {
            rules = try DNSRules(configURL: configURL, binaryURL: binaryURL)
        } catch {
            Self.logger.error("Could not read the saved rules: \(error)")
        }
        if let fallback, !FileManager.default.fileExists(atPath: configURL.path) {
            rules.config = fallback
        }
        await pipeline.apply(rules)
    }

    /// Filters with what it was given from now on. Returns false, changing nothing, if it is damaged.
    func update(blocklistBinary: Data?, configJSON: Data?) async -> Bool {
        var updated = rules
        if let blocklistBinary {
            guard let table = DNSBinaryBlocklistTable(data: blocklistBinary) else { return false }
            updated.blocklist = .table(table)
        }
        if let configJSON {
            guard let config = try? DNSRules.decodeConfig(configJSON) else { return false }
            updated.config = config
        }
        rules = updated
        do {
            try save(blocklistBinary: blocklistBinary, config: configJSON == nil ? nil : updated.config)
        } catch {
            Self.logger.error("Could not save the rules, so they last until the next restart: \(error)")
        }
        await pipeline.apply(updated)
        return true
    }

    private func save(blocklistBinary: Data?, config: DNSTunnelConfigSlice?) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try blocklistBinary?.write(to: binaryURL, options: .atomic)
        // Only the part that is used: the rest of the app's settings is none of the proxy's business.
        if let config {
            try JSONEncoder().encode(config).write(to: configURL, options: .atomic)
        }
    }
}

final class ActivityClock: Sendable {
    private let lastUse = OSAllocatedUnfairLock(initialState: ContinuousClock.now)

    /// Returns true once nothing has happened for `limit`, or false if it was cancelled before.
    func waitUntilIdle(for limit: Duration) async -> Bool {
        while true {
            let remaining = limit - lastUse.withLock { $0.duration(to: .now) }
            guard remaining > .zero else { return true }
            do { try await Task.sleep(for: remaining) } catch { return false }
        }
    }

    func touch() {
        lastUse.withLock { $0 = .now }
    }
}
#endif
