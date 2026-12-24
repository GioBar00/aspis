// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Decides how each DNS query is answered. Shared by the iOS tunnel and the macOS DNS proxy.
///
/// In this order:
/// 1. Captive portal probes and NAT64 discovery go to the network's own DNS server.
/// 2. Names on the blocklist are answered here.
/// 3. Names that only a VPN or the local network knows go to the server that knows them.
/// 4. Everything else goes to the chosen encrypted resolver, then to the backup resolver and, if the
///    user allows it, to the network's own DNS server.
public actor DNSResolverPipeline {
    private static let maxLogEntries = 200

    public struct Timing: Sendable {
        /// How long the chosen resolver may stay silent before the backup is asked as well.
        public var headStart: Duration = .seconds(1)
        /// How long a query may wait for the encrypted resolvers together.
        public var deadline: Duration = .seconds(3)
        /// How long a resolver that is down is left alone before it is checked again.
        public var retryAfter: Duration = .seconds(15)

        public init() {}

        init(headStart: Duration, deadline: Duration, retryAfter: Duration) {
            self.headStart = headStart
            self.deadline = deadline
            self.retryAfter = retryAfter
        }
    }

    private struct Resolver: Sendable {
        let endpoint: DNSUpstreamEndpoint
        let state: DNSUpstreamState
    }

    private struct Health {
        var lastAnswer: ContinuousClock.Instant?
        /// Set while the resolver is considered down: when to check it again.
        var retryAt: ContinuousClock.Instant?
    }

    private enum EncryptedResult: Sendable {
        case answer(Data, Resolver)
        /// The resolvers work, but this name got no answer in time.
        case nameFailed
        case resolversUnreachable
    }

    private var matcher: DNSBlocklistMatcher
    private var settings: DNSShieldSettings
    private var networkDomains: Set<String> = []
    private let upstream: any DNSUpstreamResolving
    private let directBypass: any DirectDNSBypassResolving
    private let transport: DNSProtectionTransport
    private let maxInFlight: Int
    private let timing: Timing
    private let isVPNServer: @Sendable (String) -> Bool
    private let startedAt = Date.now

    /// The network's own servers, for queries that do not say which server they were meant for (iOS).
    private var networkServers: [String] = []
    /// Domains that a VPN or a system DNS setting assigns to a specific server (macOS).
    private var assignedDomains: Set<String> = []
    private var vpnServerCache: [String: Bool] = [:]

    private var inFlightCount = 0
    private var totalQueries = 0
    private var blockedQueries = 0
    /// The oldest first.
    private var logEntries: [DNSQueryLogEntry] = []

    private var health: [String: Health] = [:]
    private var checks: [String: Task<Void, Never>] = [:]
    /// Raised when the network or the resolvers change, so that late results say nothing about the new ones.
    private var generation = 0
    private var lastState = DNSUpstreamState.chosenResolver
    private var lastUpstreamName: String?

    public init(
        matcher: DNSBlocklistMatcher = .empty,
        settings: DNSShieldSettings = DNSShieldSettings(),
        upstream: any DNSUpstreamResolving = DoHUpstreamResolver(),
        directBypass: any DirectDNSBypassResolving = DirectDNSForwarder(),
        transport: DNSProtectionTransport = .platformDefault,
        maxInFlight: Int = 64,
        timing: Timing = Timing(),
        isVPNServer: (@Sendable (String) -> Bool)? = nil
    ) {
        self.matcher = matcher
        self.settings = settings
        self.networkDomains = DNSDomainListCodec.normalizedSet(settings.networkDNSDomains)
        self.upstream = upstream
        self.directBypass = directBypass
        self.transport = transport
        self.maxInFlight = max(1, maxInFlight)
        self.timing = timing
        // On iOS the shield takes the only VPN slot, so no other VPN can be up.
        self.isVPNServer = isVPNServer ?? { server in
            transport == .dnsProxySystemExtension && NetworkDNS.isVPNServer(server)
        }
    }

    public func reload(matcher: DNSBlocklistMatcher, settings: DNSShieldSettings) {
        let resolversChanged = settings.primaryEndpoint != self.settings.primaryEndpoint
            || settings.fallbackEndpoint != self.settings.fallbackEndpoint
        self.matcher = matcher
        self.settings = settings
        networkDomains = DNSDomainListCodec.normalizedSet(settings.networkDNSDomains)
        if resolversChanged { forgetResolverState() }
        if !settings.enableInMemoryQueryLog {
            logEntries.removeAll()
        }
    }

    public func clearLog() {
        logEntries.removeAll()
    }

    public func setNetworkServers(_ servers: [String]) {
        networkServers = servers.filter(NetworkDNS.isUsable)
    }

    public func setAssignedDomains(_ domains: [String]) {
        assignedDomains = DNSDomainListCodec.normalizedSet(domains)
        vpnServerCache.removeAll() // Called when a VPN comes or goes.
    }

    /// Call after sleep or when the network changed: connections are gone and servers may be others.
    public func handleNetworkChange() async {
        forgetResolverState()
        vpnServerCache.removeAll()
        await upstream.resetConnections()
    }

    private func forgetResolverState() {
        generation += 1
        health.removeAll()
        checks.removeAll()
        lastState = .chosenResolver
        lastUpstreamName = nil
    }

    /// Answers a raw IPv4 packet from the iOS tunnel. A TCP packet gets a reset, so that the sender gives
    /// up at once instead of waiting for a timeout.
    public func handleIPv4UDPPacket(_ packetData: Data) async -> Data? {
        guard let packet = IPv4UDPPacketCodec.parse(packetData) else {
            return IPv4UDPPacketCodec.buildTCPResetResponse(for: packetData)
        }
        guard packet.destinationPort == 53, let reply = await handleDNSQuery(packet.payload) else { return nil }
        return IPv4UDPPacketCodec.buildResponse(for: packet, payload: reply)
    }

    /// - Parameter originalServer: The server the query was sent to, where the system tells (macOS).
    public func handleDNSQuery(
        _ queryPacket: Data,
        forTCP: Bool = false,
        originalServer: String? = nil
    ) async -> Data? {
        guard let question = DNSWireCodec.parseQuery(queryPacket) else { return nil }
        let query = Query(packet: queryPacket, question: question, forTCP: forTCP, start: .now)
        totalQueries += 1

        let name = DNSDomainListCodec.normalizeDomain(question.domain)
        let route = SplitDNSPolicy.route(for: name)
        let servers = originalServer.flatMap { NetworkDNS.isUsable($0) ? [$0] : nil } ?? networkServers

        if route == .networkProbe, !servers.isEmpty {
            return await ask(servers, query)
        }

        // The custom resolver cannot be used to look up its own address.
        if let host = settings.customUpstreamHost, name == DNSDomainListCodec.normalizeDomain(host) {
            let addresses = settings.customUpstreamAddresses
            if !addresses.isEmpty {
                let reply = DNSWireCodec.makeAddressResponse(for: queryPacket, question: question, addresses: addresses)
                return finish(query, reply: reply, action: .allowed)
            }
            if !servers.isEmpty { return await ask(servers, query) }
            let standIn = Resolver(endpoint: DNSShieldSettings.defaultEndpoint, state: .backupResolver)
            return await askPublicResolvers(query, [standIn], networkServers: [])
        }

        if case .blocked = matcher.evaluate(name) {
            blockedQueries += 1
            let reply = DNSWireCodec.makeSinkholeResponse(
                for: queryPacket,
                question: question,
                mode: settings.sinkholeMode
            )
            return finish(query, reply: reply, action: .blocked)
        }

        if route == .tailscale, isVPN(SplitDNSPolicy.tailscaleMagicDNSAddress) {
            return await ask([SplitDNSPolicy.tailscaleMagicDNSAddress], query)
        }
        if let server = servers.first {
            if isVPN(server) {
                return await ask(servers, query, answeredBy: .vpnDNS)
            }
            if route == .localName || Self.matches(name, networkDomains) || Self.matches(name, assignedDomains) {
                return await ask(servers, query)
            }
        }
        return await askPublicResolvers(query, publicResolvers, networkServers: servers)
    }

    public func snapshot() -> DNSShieldSnapshot {
        DNSShieldSnapshot(
            startedAt: startedAt,
            totalQueries: totalQueries,
            blockedQueries: blockedQueries,
            activeDomainCount: matcher.blockedCount,
            upstreamName: lastUpstreamName ?? settings.primaryEndpoint.name,
            blocklistSHA256: matcher.sha256,
            recentEntries: logEntries.reversed(),
            transport: transport,
            upstreamState: lastState
        )
    }

    // MARK: - Plain DNS servers

    private func isVPN(_ server: String) -> Bool {
        if let known = vpnServerCache[server] { return known }
        let result = isVPNServer(server)
        vpnServerCache[server] = result
        return result
    }

    /// - Parameter state: Set when this is how ordinary names are being answered at the moment.
    private func ask(_ servers: [String], _ query: Query, answeredBy state: DNSUpstreamState? = nil) async -> Data {
        guard inFlightCount < maxInFlight else { return fail(query) }
        inFlightCount += 1
        defer { inFlightCount -= 1 }

        let generation = generation
        guard let (reply, server) = await plainAnswer(from: servers, to: query) else { return fail(query) }
        if let state, generation == self.generation { record(state, server: server) }
        return finish(query, reply: reply, action: .bypass)
    }

    /// Asks one server after another until one answers.
    private func plainAnswer(from servers: [String], to query: Query) async -> (reply: Data, server: String)? {
        for server in servers {
            if let reply = try? await directBypass.resolve(queryPacket: query.packet, server: server),
               DNSWireCodec.validateUpstreamResponse(reply, for: query.question)
            {
                return (reply, server)
            }
        }
        return nil
    }

    // MARK: - Encrypted resolvers

    private func askPublicResolvers(
        _ query: Query,
        _ resolvers: [Resolver],
        networkServers: [String]
    ) async -> Data {
        guard inFlightCount < maxInFlight else { return fail(query) }
        inFlightCount += 1
        defer { inFlightCount -= 1 }

        let generation = generation
        let plainServers = settings.useNetworkDNSWhenBlocked ? networkServers : []
        switch await encryptedAnswer(to: query, from: resolvers, hasAlternative: !plainServers.isEmpty) {
        case .answer(let reply, let resolver):
            if generation == self.generation { record(resolver.state, server: resolver.endpoint.name) }
            return finish(query, reply: reply, action: .allowed)
        case .nameFailed:
            return fail(query)
        case .resolversUnreachable:
            break
        }
        if let (reply, server) = await plainAnswer(from: plainServers, to: query) {
            if generation == self.generation { record(.networkDNS, server: server) }
            return finish(query, reply: reply, action: .networkDNS)
        }
        if generation == self.generation { record(.unreachable, server: nil) }
        return fail(query)
    }

    private var publicResolvers: [Resolver] {
        var resolvers = [Resolver(endpoint: settings.primaryEndpoint, state: .chosenResolver)]
        if let backup = settings.fallbackEndpoint {
            resolvers.append(Resolver(endpoint: backup, state: .backupResolver))
        }
        return resolvers
    }

    private func encryptedAnswer(
        to query: Query,
        from resolvers: [Resolver],
        hasAlternative: Bool
    ) async -> EncryptedResult {
        let wireQuery = DNSWireCodec.padQueryForDoH(query.packet)

        // Nobody waits for a resolver that is known to be down. It is checked again in the background.
        for resolver in resolvers {
            guard let retryAt = health[resolver.endpoint.name]?.retryAt, retryAt <= .now else { continue }
            check(resolver)
        }
        var waiting = resolvers.filter { health[$0.endpoint.name]?.retryAt == nil }
        if waiting.isEmpty {
            guard !hasAlternative else { return .resolversUnreachable }
            waiting = resolvers
        }
        let candidates = waiting

        enum Event: Sendable {
            case finished(Data?, Resolver)
            case checked
            case headStartOver
            case deadline
        }
        let (events, sink) = AsyncStream.makeStream(of: Event.self)
        let timing = timing
        let timers = Task {
            try await Task.sleep(for: timing.headStart)
            sink.yield(.headStartOver)
            try await Task.sleep(for: timing.deadline - timing.headStart)
            sink.yield(.deadline)
        }
        defer {
            timers.cancel()
            sink.finish()
        }

        // Silence may be the fault of the name's own servers, which any web page can arrange. So a resolver
        // that does not answer a query is also asked for a name that always works.
        var pending = 0
        var suspects: Set<String> = []
        func suspect(_ resolver: Resolver) {
            guard suspects.insert(resolver.endpoint.name).inserted else { return }
            pending += 1
            let result = check(resolver)
            Task {
                _ = await result.value
                sink.yield(.checked)
            }
        }
        // Each attempt runs to its own end even when another one wins, so that its answer still counts.
        func startNext() {
            guard !waiting.isEmpty else { return }
            let resolver = waiting.removeFirst()
            pending += 1
            Task { sink.yield(.finished(await attempt(wireQuery, query.question, resolver), resolver)) }
        }

        startNext()
        wait: for await event in events {
            switch event {
            case .finished(let reply?, let resolver):
                return .answer(reply, resolver)
            case .finished(nil, let resolver):
                pending -= 1
                suspect(resolver)
                startNext()
            case .checked:
                pending -= 1
            case .headStartOver:
                startNext()
                candidates.forEach(suspect)
            case .deadline:
                break wait
            }
            if pending == 0 { break wait }
        }
        let works = candidates.contains { resolver in
            (health[resolver.endpoint.name]?.lastAnswer).map { $0 >= query.start } ?? false
        }
        return works ? .nameFailed : .resolversUnreachable
    }

    private func attempt(_ wireQuery: Data, _ question: DNSQuestion, _ resolver: Resolver) async -> Data? {
        let generation = generation
        guard let reply = try? await upstream.resolve(queryPacket: wireQuery, endpoint: resolver.endpoint),
              DNSWireCodec.validateUpstreamResponse(reply, for: question),
              !DNSWireCodec.refusals.contains(DNSWireCodec.responseCode(of: reply))
        else { return nil }
        guard generation == self.generation else { return reply }
        if DNSWireCodec.responseCode(of: reply) == DNSWireCodec.serverFailure {
            // Mostly the fault of the name, such as a wrong signature, so the answer stands. The resolver itself may be
            // broken too, which a name that always works tells.
            check(resolver)
        } else {
            health[resolver.endpoint.name] = Health(lastAnswer: .now)
        }
        return reply
    }

    /// Finds out whether a resolver works at all and remembers it. Queries that need to know share one check.
    @discardableResult
    private func check(_ resolver: Resolver) -> Task<Void, Never> {
        let name = resolver.endpoint.name
        if let running = checks[name] { return running }
        let generation = generation
        let start = ContinuousClock.now
        let task = Task {
            let works = await DNSUpstreamProbe.answers(resolver.endpoint, resolver: upstream)
            guard generation == self.generation else { return }
            checks[name] = nil
            if works {
                health[name] = Health(lastAnswer: .now)
            } else if (health[name]?.lastAnswer).map({ $0 < start }) ?? true {
                health[name, default: Health()].retryAt = .now + timing.retryAfter
            }
        }
        checks[name] = task
        return task
    }

    // MARK: - Finishing a query

    private struct Query: Sendable {
        let packet: Data
        let question: DNSQuestion
        let forTCP: Bool
        let start: ContinuousClock.Instant
    }

    private func record(_ state: DNSUpstreamState, server: String?) {
        lastState = state
        lastUpstreamName = server
    }

    private func fail(_ query: Query) -> Data {
        log(query, .upstreamError)
        return DNSWireCodec.makeServFailResponse(for: query.packet, question: query.question)
    }

    private func finish(_ query: Query, reply: Data, action: DNSQueryLogEntry.Action) -> Data {
        log(query, action)
        guard !query.forTCP else { return reply }
        return DNSWireCodec.fitUDPResponse(
            reply,
            for: query.packet,
            question: query.question,
            maxPayloadSize: query.question.effectiveUDPPayloadLimit,
            canRetryOverTCP: transport == .dnsProxySystemExtension
        )
    }

    private func log(_ query: Query, _ action: DNSQueryLogEntry.Action) {
        guard settings.enableInMemoryQueryLog else { return }
        let elapsed = query.start.duration(to: .now)
        if logEntries.count == Self.maxLogEntries { logEntries.removeFirst() }
        logEntries.append(
            DNSQueryLogEntry(
                domain: query.question.domain,
                recordType: query.question.recordType.label,
                action: action,
                latencyMs: max(0, Int(elapsed / .milliseconds(1)))
            )
        )
    }

    /// Whether `name` is one of `domains` or below one of them.
    private static func matches(_ name: String, _ domains: Set<String>) -> Bool {
        guard !domains.isEmpty else { return false }
        var rest = name[...]
        while true {
            if domains.contains(String(rest)) { return true }
            guard let dot = rest.firstIndex(of: ".") else { return false }
            rest = rest[rest.index(after: dot)...]
        }
    }
}
