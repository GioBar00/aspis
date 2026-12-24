// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@_exported import AspisDNS
@_exported import AspisModel
import Foundation
import Network
import NetworkExtension

#if os(iOS) || os(macOS)
/// Reusable local DNS-only split-tunnel engine invoked by `Extensions/DNSTunnel/PacketTunnelProvider.swift`.
///
/// Links ONLY `AspisModel` and `AspisDNS` to keep the NetworkExtension footprint safely within
/// iOS's 50 MB Jetsam memory budget.
public final class AspisPacketTunnelEngine: @unchecked Sendable {
    private static let maxRunningQueries = 64

    private let container: AppGroupContainer
    private let pipeline: DNSResolverPipeline
    private let systemServers: @Sendable () -> [String]
    private let retryDelay: Duration
    private let slots = TaskSlots(limit: AspisPacketTunnelEngine.maxRunningQueries)
    private let writeQueue = DispatchQueue(label: "dev.barbiero.aspis.tunnel.write", qos: .userInitiated)
    private let lock = NSLock()
    private var network: NetworkSignature?
    /// The servers read before the tunnel started, and the network they belong to.
    private var startServers: [String] = []
    private var startNetwork: NetworkSignature?
    private var rulesRetry: Task<Void, Never>?

    public convenience init(container: AppGroupContainer = .shared()) {
        self.init(
            container: container,
            pipeline: DNSResolverPipeline(transport: .packetTunnelSplitDNS),
            systemServers: NetworkDNS.systemServers
        )
    }

    init(
        container: AppGroupContainer,
        pipeline: DNSResolverPipeline,
        retryDelay: Duration = .seconds(5),
        systemServers: @escaping @Sendable () -> [String]
    ) {
        self.container = container
        self.pipeline = pipeline
        self.systemServers = systemServers
        self.retryDelay = retryDelay
    }

    public static func makeNetworkSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(
            tunnelRemoteAddress: DNSShieldSettings.virtualTunnelRemoteAddress
        )

        let ipv4 = NEIPv4Settings(
            addresses: [DNSShieldSettings.virtualTunnelLocalAddress],
            subnetMasks: ["255.255.255.255"]
        )
        // Split-tunnel ONLY the virtual DNS resolver IP (`198.18.0.53/32`)
        ipv4.includedRoutes = [
            NEIPv4Route(
                destinationAddress: DNSShieldSettings.virtualDNSAddress,
                subnetMask: "255.255.255.255"
            )
        ]
        settings.ipv4Settings = ipv4

        let dns = NEDNSSettings(servers: [DNSShieldSettings.virtualDNSAddress])
        dns.matchDomains = [""]
        dns.matchDomainsNoSearch = true
        settings.dnsSettings = dns
        settings.mtu = NSNumber(value: IPv4UDPPacketCodec.defaultMTU)
        return settings
    }

    /// Reads the network's own DNS servers and the rules. Call it before the tunnel settings are applied:
    /// from then on the system only reports the tunnel as DNS server.
    public func prepare() async {
        let servers = systemServers()
        lock.withLock {
            startServers = servers
            startNetwork = nil
            network = nil
        }
        await pipeline.setNetworkServers(servers)
        await reloadFromAppGroup()
    }

    /// Returns whether the rules could be read. If not, the current ones stay in use and it tries again
    /// until it works, for example once the device has been unlocked after a restart.
    @discardableResult
    public func reloadFromAppGroup() async -> Bool {
        let loaded = await loadRules()
        lock.withLock {
            rulesRetry?.cancel()
            rulesRetry = loaded ? nil : Task { [weak self, retryDelay] in
                repeat {
                    do { try await Task.sleep(for: retryDelay) } catch { return }
                } while await self?.loadRules() == false
            }
        }
        return loaded
    }

    private func loadRules() async -> Bool {
        guard let rules = try? DNSRules(
            configURL: container.configurationFileURL,
            binaryURL: container.dnsBlocklistBinaryURL,
            legacyTextURL: container.dnsBlocklistFileURL
        ) else { return false }
        await pipeline.apply(rules)
        return true
    }

    private final class SendablePacketFlow: @unchecked Sendable {
        let flow: NEPacketTunnelFlow
        init(_ flow: NEPacketTunnelFlow) { self.flow = flow }
    }

    public func startPacketLoop(packetFlow: NEPacketTunnelFlow) {
        slots.open()
        readNextBatch(packetFlow: SendablePacketFlow(packetFlow))
    }

    public func handlePathUpdate(_ path: Network.NWPath) async {
        await handleNetwork(NetworkSignature(path: path, ignoringTunnels: true))
    }

    func handleNetwork(_ current: NetworkSignature) async {
        let (previous, known): (NetworkSignature?, [String]) = lock.withLock {
            // The first report describes the network that `prepare()` already read the servers of.
            let start = startNetwork ?? current
            startNetwork = start
            defer { network = current }
            return (network, start.identity == current.identity ? startServers : [])
        }
        guard let previous, previous != current else { return }

        if previous.identity != current.identity {
            // With the tunnel up the system may name no server but the tunnel. The router is the best
            // guess then: it answers DNS on nearly every Wi-Fi network.
            let servers = systemServers().filter { $0 != DNSShieldSettings.virtualDNSAddress }
            let guesses = known + current.gateways.filter { !known.contains($0) }
            await pipeline.setNetworkServers(servers.isEmpty ? guesses : servers)
        }
        await pipeline.handleNetworkChange()
    }

    public func handleWake() async {
        await pipeline.handleNetworkChange()
    }

    public func stop() async {
        slots.closeAndCancelAll()
        lock.withLock {
            rulesRetry?.cancel()
            rulesRetry = nil
        }
        await pipeline.handleNetworkChange()
    }

    public func handleAppMessage(_ messageData: Data) async -> Data? {
        guard let request = try? JSONDecoder().decode(DNSTunnelIPCRequest.self, from: messageData) else {
            return nil
        }

        switch request {
        case .getSnapshot:
            return await pipeline.encodedSnapshot()

        case .reloadRules:
            let loaded = await reloadFromAppGroup()
            return Data("{\"ok\":\(loaded)}".utf8)

        case .clearLog:
            await pipeline.clearLog()
            return Data("{\"ok\":true}".utf8)
        }
    }

    private func readNextBatch(packetFlow: SendablePacketFlow) {
        guard slots.isAccepting else { return }
        packetFlow.flow.readPackets { [weak self] packets, protocols in
            guard let self, self.slots.isAccepting else { return }

            for (packet, proto) in zip(packets, protocols) where proto.int32Value == AF_INET {
                self.dispatchPacketTask(rawPacket: packet, packetFlow: packetFlow)
            }

            self.readNextBatch(packetFlow: packetFlow)
        }
    }

    private func dispatchPacketTask(rawPacket: Data, packetFlow: SendablePacketFlow) {
        let admitted = slots.run { [weak self] in
            guard let self, let reply = await self.pipeline.handleIPv4UDPPacket(rawPacket), !Task.isCancelled else {
                return
            }
            self.writeSerialized(reply, to: packetFlow)
        }
        guard !admitted else { return }

        // Say so at once instead of queueing without limit.
        if let udp = IPv4UDPPacketCodec.parse(rawPacket),
           udp.destinationPort == 53,
           let question = DNSWireCodec.parseQuery(udp.payload),
           let reply = IPv4UDPPacketCodec.buildResponse(
               for: udp,
               payload: DNSWireCodec.makeServFailResponse(for: udp.payload, question: question)
           )
        {
            writeSerialized(reply, to: packetFlow)
        }
    }

    /// Serializes writes onto `writeQueue` so concurrent tasks never race `NEPacketTunnelFlow.writePackets`.
    private func writeSerialized(_ packet: Data, to packetFlow: SendablePacketFlow) {
        writeQueue.async {
            packetFlow.flow.writePackets([packet], withProtocols: [NSNumber(value: AF_INET)])
        }
    }
}
#endif
