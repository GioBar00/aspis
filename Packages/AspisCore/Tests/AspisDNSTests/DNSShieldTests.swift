// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisDNS
@testable import AspisCore
@testable import AspisShieldControl
@testable import AspisPacketTunnel
@testable import AspisShieldRuntime
import Foundation
import Network
import Synchronization
import Testing

// MARK: - Helpers

/// The default, and the one that fills in for it.
private let first = DNSUpstreamPreset.cloudflareDoH.endpoint!.name
private let second = DNSUpstreamPreset.quad9DoH.endpoint!.name

private func query(_ domain: String, _ type: DNSRecordType = .a) -> Data {
    DNSWireCodec.makeQueryPacket(domain: domain, recordType: type, transactionID: 0x0101)
}

private func answer(to packet: Data, _ addresses: [String] = ["192.0.2.1"]) -> Data {
    DNSWireCodec.makeAddressResponse(for: packet, question: DNSWireCodec.parseQuery(packet)!, addresses: addresses)
}

private func rcode(_ reply: Data?) -> UInt8? {
    reply.map { [UInt8]($0)[3] & 0x0F }
}

/// Encrypted resolvers that can be switched off, as on a network that blocks them.
private final class FakeEncryptedDNS: DNSUpstreamResolving {
    enum Behaviour { case answers, unreachable, unreachableSlowly, hangs
        /// Answers every name with this code, such as 5 for "refused".
        case says(UInt8) }

    private let state = Mutex<(behaviour: [String: Behaviour], asked: [String], resets: Int)>(([:], [], 0))

    /// Who was asked, without the checks whether a resolver works.
    var asked: [String] { state.withLock { $0.asked } }
    var resets: Int { state.withLock { $0.resets } }

    func resetConnections() async {
        state.withLock { $0.resets += 1 }
    }

    func set(_ name: String, _ behaviour: Behaviour) {
        state.withLock { $0.behaviour[name] = behaviour }
    }

    func forget() {
        state.withLock { $0.asked = [] }
    }

    func resolve(queryPacket: Data, endpoint: DNSUpstreamEndpoint) async throws -> Data {
        let name = DNSWireCodec.parseQuery(queryPacket)!.domain
        let behaviour = state.withLock {
            if name != "example.com" { $0.asked.append(endpoint.name) }
            // The name's own servers are silent, which is no fault of the resolver.
            return name == "dead.example" ? .hangs : $0.behaviour[endpoint.name] ?? .answers
        }
        switch behaviour {
        case .answers:
            return answer(to: queryPacket, name == "many.example" ? (1...60).map { "192.0.2.\($0)" } : ["192.0.2.1"])
        case .says(let code):
            var reply = answer(to: queryPacket, [])
            reply[reply.startIndex + 3] = reply[reply.startIndex + 3] & 0xF0 | code
            return reply
        case .unreachable: throw DNSUpstreamError.unreachable
        case .unreachableSlowly:
            try await Task.sleep(for: .milliseconds(100))
            throw DNSUpstreamError.unreachable
        case .hangs:
            // Far longer than the 3 s deadline: tests run in parallel and can be held up for a second or more,
            // so a time limit has to sit well apart from both the deadline and this silence.
            try await Task.sleep(for: .seconds(30))
            throw DNSUpstreamError.timeout
        }
    }
}

private final class FakePlainDNS: DirectDNSBypassResolving {
    private let log = Mutex<[String]>([])
    private let silent = Mutex<Set<String>>([])
    var asked: [String] { log.withLock { $0 } }

    func silence(_ server: String) {
        silent.withLock { _ = $0.insert(server) }
    }

    func resolve(queryPacket: Data, server: String) async throws -> Data {
        log.withLock { $0.append(server) }
        guard !silent.withLock({ $0.contains(server) }) else { throw DNSUpstreamError.timeout }
        return answer(to: queryPacket)
    }
}

private struct Shield {
    let encrypted = FakeEncryptedDNS()
    let plain = FakePlainDNS()
    let pipeline: DNSResolverPipeline

    init(
        _ settings: DNSShieldSettings = DNSShieldSettings(),
        blocked: Set<String> = ["ads.example"],
        source: DNSLookupSource = .proxy,
        retryAfter: Duration = .seconds(60)
    ) {
        var isVPNServer: (@Sendable (String) -> Bool)?
        if source == .proxy { isVPNServer = { $0.hasPrefix("100.") } }
        pipeline = DNSResolverPipeline(
            matcher: DNSBlocklistMatcher(blockedDomains: blocked),
            settings: settings,
            upstream: encrypted,
            directBypass: plain,
            source: source,
            // The shield's own deadline: what must happen before it (a backup answering after the short head
            // start) then has seconds, not milliseconds, on a test machine that runs many tests at once.
            timing: .init(headStart: .milliseconds(50), deadline: .seconds(3), retryAfter: retryAfter),
            isVPNServer: isVPNServer
        )
    }

    func ask(_ domain: String, server: String? = "192.168.1.1") async -> UInt8? {
        rcode(await pipeline.handleDNSQuery(query(domain), originalServer: server))
    }

    /// The check of a resolver runs beside the queries, so give it as long as a busy test machine needs.
    func waitUntilSkipped(_ name: String) async throws {
        for _ in 0..<100 {
            encrypted.forget()
            _ = await ask("later.example")
            if !encrypted.asked.contains(name) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("\(name) is still asked")
    }
}

private struct NoSafari: SafariBlockerCoordinating {
    func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { .enabled }
    func allStates() async -> [ContentBlockerSlot: SlotExtensionState] { [:] }
    func webExtensionState() async -> SlotExtensionState { .enabled }
    func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] { [:] }
    func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool { false }
    func openWebExtensionSettings() async -> Bool { false }
}

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("aspis-dns-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func blocklist(_ domains: Set<String>) -> Data {
    DNSBlocklistMatcher.serializeBinaryTable(blocked: domains).data
}

private func config(_ settings: DNSShieldSettings = DNSShieldSettings(), paused: [String] = []) throws -> Data {
    try JSONEncoder().encode(DNSShieldConfigSlice(allowlistedDomains: paused, dnsShieldSettings: settings))
}

// MARK: - Where a query goes

@Suite("DNS Shield: routing")
struct DNSRoutingTests {
    @Test("Public names go to the chosen resolver, blocked ones nowhere")
    func publicNames() async {
        let shield = Shield()
        #expect(await shield.ask("news.example") == 0)
        #expect(await shield.ask("ads.example") == 0)
        #expect(shield.encrypted.asked == [first])
        #expect(shield.plain.asked.isEmpty)
        #expect(await shield.pipeline.snapshot().blockedQueries == 1)
    }

    @Test("A query meant for a VPN's server stays with it, but ads are still blocked")
    func vpnServer() async {
        let shield = Shield()
        #expect(await shield.ask("wiki.corp.example", server: "100.100.100.100") == 0)
        #expect(await shield.ask("ads.example", server: "100.100.100.100") == 0)
        #expect(shield.plain.asked == ["100.100.100.100"])
        #expect(shield.encrypted.asked.isEmpty)
        let snapshot = await shield.pipeline.snapshot()
        #expect(snapshot.upstreamState == .privateDNS)
        #expect(snapshot.upstreamName == "100.100.100.100")
        #expect(snapshot.blockedQueries == 1)
    }

    @Test("Domains assigned by the system or by the user go to the server that was asked")
    func assignedDomains() async {
        let shield = Shield(DNSShieldSettings(networkDNSDomains: ["Home.Example"]), blocked: ["ads.home.example"])
        await shield.pipeline.setAssignedDomains(["", "corp.example"])
        _ = await shield.ask("nas.home.example")
        _ = await shield.ask("corp.example")
        #expect(shield.plain.asked == ["192.168.1.1", "192.168.1.1"])

        _ = await shield.ask("notcorp.example")
        _ = await shield.ask("ads.home.example")
        #expect(shield.plain.asked.count == 2)
        #expect(shield.encrypted.asked == [first])
    }

    @Test("On iOS, local names go to the network's server and public ones to the resolver")
    func iOSRouting() async {
        let shield = Shield(source: .packets)
        await shield.pipeline.setNetworkServers([DNSShieldSettings.virtualDNSAddress, "10.0.0.1"])
        for name in ["nas.lan", "1.0.168.192.in-addr.arpa", "captive.apple.com", "ipv4only.arpa"] {
            #expect(await shield.ask(name, server: nil) == 0)
        }
        #expect(shield.plain.asked == Array(repeating: "10.0.0.1", count: 4))
        _ = await shield.ask("news.example", server: nil)
        #expect(shield.encrypted.asked == [first])
    }

    @Test("The custom resolver's own address is not looked up through itself")
    func customResolverHost() async throws {
        var settings = DNSShieldSettings(
            upstreamPreset: .customDoH,
            customDoHURLString: "https://dns.example/dns-query",
            customDoHBootstrapIP: "192.0.2.53, 2001:db8::53"
        )
        let pinned = Shield(settings, blocked: ["example"])
        let v4 = try #require(await pinned.pipeline.handleDNSQuery(query("dns.example")))
        #expect(Data(v4.suffix(4)) == Data([192, 0, 2, 53]))
        let v6 = try #require(await pinned.pipeline.handleDNSQuery(query("dns.example", .aaaa)))
        #expect(v6.suffix(16) == IPv6Address("2001:db8::53")!.rawValue)
        #expect(pinned.encrypted.asked.isEmpty && pinned.plain.asked.isEmpty)

        settings.customDoHBootstrapIP = ""
        let unpinned = Shield(settings)
        #expect(await unpinned.ask("dns.example") == 0)
        #expect(unpinned.plain.asked == ["192.168.1.1"])
        #expect(unpinned.encrypted.asked.isEmpty)
    }
}

// MARK: - When resolvers do not answer

@Suite("DNS Shield: resolver outages")
struct DNSOutageTests {
    @Test("The snapshot names the resolver that answered")
    func namesTheRealUpstream() async {
        let shield = Shield()
        #expect(await shield.pipeline.snapshot().upstreamName == first)
        shield.encrypted.set(first, .unreachable)
        #expect(await shield.ask("news.example") == 0)
        let snapshot = await shield.pipeline.snapshot()
        #expect(snapshot.upstreamName == second)
        #expect(snapshot.upstreamState == .backupResolver)
    }

    @Test("A resolver that refuses is no resolver: the backup answers, and later queries go straight to it", arguments: [
        UInt8(5), 4,
    ])
    func refusingResolver(code: UInt8) async throws {
        let shield = Shield()
        shield.encrypted.set(first, .says(code))
        #expect(await shield.ask("news.example") == 0)
        let snapshot = await shield.pipeline.snapshot()
        #expect(snapshot.upstreamState == .backupResolver)
        #expect(snapshot.upstreamName == second)
        try await shield.waitUntilSkipped(first)
    }

    @Test("Where both resolvers refuse, the network's server answers")
    func bothRefuse() async {
        let shield = Shield()
        shield.encrypted.set(first, .says(5))
        shield.encrypted.set(second, .says(5))
        #expect(await shield.ask("news.example") == 0)
        #expect(shield.plain.asked == ["192.168.1.1"])
        #expect(await shield.pipeline.snapshot().upstreamState == .networkDNS)
    }

    @Test("A name the resolver cannot look up is not asked elsewhere, but a resolver that fails for every name is left")
    func serverFailure() async throws {
        let shield = Shield()
        shield.encrypted.set(first, .says(2))
        // It may be the name's own fault, such as a wrong signature, which the backup should not hide.
        #expect(await shield.ask("bad-signature.example") == 2)
        #expect(shield.encrypted.asked == [first])
        try await shield.waitUntilSkipped(first)
        #expect(await shield.ask("news.example") == 0)
        #expect(await shield.pipeline.snapshot().upstreamState == .backupResolver)
    }

    @Test("A silent resolver does not hold a query up for long")
    func silentResolver() async {
        let shield = Shield()
        shield.encrypted.set(first, .hangs)
        let start = ContinuousClock.now
        #expect(await shield.ask("news.example") == 0)
        #expect(start.duration(to: .now) < .seconds(10)) // Not the 30 s the silent resolver takes.
        #expect(shield.encrypted.asked == [first, second])
    }

    @Test("Where encrypted DNS is blocked, the network's server answers and the snapshot says so", arguments: [
        FakeEncryptedDNS.Behaviour.unreachable, .hangs
    ])
    fileprivate func blockedNetwork(_ behaviour: FakeEncryptedDNS.Behaviour) async {
        let shield = Shield()
        shield.encrypted.set(first, behaviour)
        shield.encrypted.set(second, behaviour)
        let start = ContinuousClock.now
        #expect(await shield.ask("news.example") == 0)
        #expect(start.duration(to: .now) < .seconds(10)) // Not the 30 s a silent resolver takes.
        #expect(shield.plain.asked == ["192.168.1.1"])
        let snapshot = await shield.pipeline.snapshot()
        #expect(snapshot.upstreamState == .networkDNS)
        #expect(snapshot.recentEntries.first?.action == .networkDNS)
        _ = await shield.ask("ads.example")
        #expect(shield.plain.asked.count == 1)
    }

    @Test("With network DNS switched off, queries fail instead of going out unencrypted")
    func networkDNSNotAllowed() async {
        let shield = Shield(DNSShieldSettings(useNetworkDNSWhenBlocked: false))
        shield.encrypted.set(first, .unreachable)
        shield.encrypted.set(second, .unreachable)
        for _ in 0..<4 { #expect(await shield.ask("news.example") == 2) }
        #expect(shield.plain.asked.isEmpty)
        #expect(await shield.pipeline.snapshot().upstreamState == .unreachable)
        // With nothing else to use, every query keeps trying, so it works again at once.
        shield.encrypted.set(first, .answers)
        #expect(await shield.ask("news.example") == 0)
    }

    @Test("Resolvers that are down are skipped, then tried again without delaying anyone")
    func recovery() async throws {
        let shield = Shield(retryAfter: .milliseconds(300))
        shield.encrypted.set(first, .unreachable)
        shield.encrypted.set(second, .unreachable)
        for _ in 0..<2 { _ = await shield.ask("news.example") }
        shield.encrypted.forget()
        _ = await shield.ask("news.example")
        #expect(shield.encrypted.asked.isEmpty)

        shield.encrypted.set(first, .answers)
        try await Task.sleep(for: .milliseconds(350))
        _ = await shield.ask("news.example") // Answered by the network, and triggers the new attempt.
        // The new attempt runs beside the queries; give it as long as a busy test machine needs.
        for _ in 0..<100 {
            if await shield.pipeline.snapshot().upstreamState == .chosenResolver { break }
            try await Task.sleep(for: .milliseconds(100))
            _ = await shield.ask("news.example")
        }
        #expect(await shield.pipeline.snapshot().upstreamState == .chosenResolver)
    }

    @Test("One name that nobody answers does not send everything else out unencrypted")
    func deadName() async {
        let shield = Shield()
        for _ in 0..<3 { #expect(await shield.ask("dead.example") == 2) }
        #expect(await shield.ask("bank.example") == 0)
        #expect(shield.plain.asked.isEmpty)
        #expect(shield.encrypted.asked.last == first)
        #expect(await shield.pipeline.snapshot().upstreamState == .chosenResolver)
    }

    @Test("A backup is always a different resolver", arguments: ["", "https://dns.example/dns-query"])
    func backup(_ customURL: String) throws {
        for preset in DNSUpstreamPreset.allCases {
            let settings = DNSShieldSettings(upstreamPreset: preset, customDoHURLString: customURL)
            #expect(try #require(settings.fallbackEndpoint).name != settings.primaryEndpoint.name)
        }
    }

    @Test("The next server of the network is asked when the first is silent")
    func secondNetworkServer() async {
        let shield = Shield(source: .packets)
        shield.plain.silence("10.0.0.1")
        await shield.pipeline.setNetworkServers(["10.0.0.1", "10.0.0.2"])
        #expect(await shield.ask("nas.lan", server: nil) == 0)
        shield.encrypted.set(first, .unreachable)
        shield.encrypted.set(second, .unreachable)
        #expect(await shield.ask("news.example", server: nil) == 0)
        #expect(shield.plain.asked == ["10.0.0.1", "10.0.0.2", "10.0.0.1", "10.0.0.2"])
        #expect(await shield.pipeline.snapshot().upstreamName == "10.0.0.2")
    }

    @Test("What was learned on the old network does not count on the new one")
    func lateFailure() async throws {
        let shield = Shield()
        shield.encrypted.set(first, .unreachableSlowly)
        shield.encrypted.set(second, .unreachableSlowly)
        async let old = shield.ask("news.example")
        try await Task.sleep(for: .milliseconds(80)) // The checks of both resolvers are under way.
        await shield.pipeline.handleNetworkChange()
        shield.encrypted.set(first, .answers)
        _ = await old
        try await Task.sleep(for: .milliseconds(250))
        shield.encrypted.forget()
        #expect(await shield.ask("news.example") == 0)
        #expect(shield.encrypted.asked == [first])
        #expect(await shield.pipeline.snapshot().upstreamState == .chosenResolver)
    }

    @Test("A VPN that comes up is noticed", arguments: [true, false])
    func vpnComesUp(_ pathChanges: Bool) async {
        let isUp = Mutex(false)
        let plain = FakePlainDNS()
        let encrypted = FakeEncryptedDNS()
        let pipeline = DNSResolverPipeline(
            upstream: encrypted, directBypass: plain, source: .proxy,
            isVPNServer: { _ in isUp.withLock { $0 } }
        )
        _ = await pipeline.handleDNSQuery(query("wiki.corp.example"), originalServer: "10.0.0.1")
        #expect(plain.asked.isEmpty)
        isUp.withLock { $0 = true }
        if pathChanges { await pipeline.handleNetworkChange() } else { await pipeline.setAssignedDomains([]) }
        _ = await pipeline.handleDNSQuery(query("wiki.corp.example"), originalServer: "10.0.0.1")
        #expect(plain.asked == ["10.0.0.1"])
        #expect(encrypted.resets == (pathChanges ? 1 : 0))
    }

    @Test("A change of network gives every resolver a new chance")
    func networkChange() async {
        let shield = Shield()
        shield.encrypted.set(first, .unreachable)
        shield.encrypted.set(second, .unreachable)
        for _ in 0..<2 { _ = await shield.ask("news.example") }
        shield.encrypted.set(first, .answers)
        await shield.pipeline.handleNetworkChange()
        _ = await shield.ask("news.example")
        #expect(await shield.pipeline.snapshot().upstreamState == .chosenResolver)
    }
}

// MARK: - DNS over HTTPS client

/// Plays DoH servers by host name. `URLSession` really sends the requests here.
private final class StubDoHServer: URLProtocol {
    static let seen = Mutex<[URLRequest]>([])

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.seen.withLock { $0.append(request) }
        let url = request.url!
        var body = Data(repeating: 7, count: 40)
        var status = 200
        switch url.host! {
        case let host where host.hasPrefix("silent"): return
        case let host where host.hasPrefix("http505"): status = 505
        case let host where host.hasPrefix("huge"): body = Data(count: 20_000)
        case let host where host.hasPrefix("junk"): body = Data(count: 40) // No error code, but no answer either.
        case let host where host.hasPrefix("moved"):
            let response = HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": "https://good.example/"]
            )!
            let next = URLRequest(url: URL(string: "https://good.example/")!)
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            return
        default: break
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/2", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("DNS Shield: DNS over HTTPS")
struct DoHClientTests {
    private let resolver = DoHUpstreamResolver(
        timeout: 1, hedgeDelay: .milliseconds(100), protocolClasses: [StubDoHServer.self]
    )

    private func endpoint(_ hosts: String...) -> DNSUpstreamEndpoint {
        DNSUpstreamEndpoint(name: hosts.joined(), urls: hosts.map { URL(string: "https://\($0).example/dns-query")! })
    }

    @Test("When the network changes during a lookup, its next address is still asked")
    func networkChange() async throws {
        // The first address fails only after the change, and only that makes this ask the next.
        let resolver = DoHUpstreamResolver(timeout: 0.5, hedgeDelay: .seconds(30), protocolClasses: [StubDoHServer.self])
        async let reply = resolver.resolve(queryPacket: query("news.example"), endpoint: endpoint("silent-at-change", "good"))
        while !StubDoHServer.seen.withLock({ $0.contains { $0.url?.host == "silent-at-change.example" } }) { try await Task.sleep(for: .milliseconds(1)) }
        await resolver.resetConnections()
        #expect(try await reply == Data(repeating: 7, count: 40))
    }

    @Test("Sends a POST with the DNS message type")
    func request() async throws {
        let reply = try await resolver.resolve(queryPacket: query("a.example"), endpoint: endpoint("format"))
        #expect(reply.count == 40)
        let sent = try #require(StubDoHServer.seen.withLock { $0.first { $0.url?.host == "format.example" } })
        #expect(sent.httpMethod == "POST")
        #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/dns-message")
        #expect(sent.value(forHTTPHeaderField: "User-Agent") == "DoH")
    }

    @Test("Errors, redirects and oversized answers are refused", arguments: ["http505", "moved", "huge"])
    func refused(_ host: String) async {
        await #expect(throws: (any Error).self) {
            try await resolver.resolve(queryPacket: query("a.example"), endpoint: endpoint(host))
        }
    }

    @Test("Asks the next address when one is silent or fails, and remembers which one works")
    func addresses() async throws {
        // A silent address times out after 30 s here, far from the 100 ms after which the next is asked.
        let resolver = DoHUpstreamResolver(timeout: 30, hedgeDelay: .milliseconds(100), protocolClasses: [StubDoHServer.self])
        let servers = endpoint("silent1", "http505b", "works")
        let start = ContinuousClock.now
        _ = try await resolver.resolve(queryPacket: query("a.example"), endpoint: servers)
        #expect(start.duration(to: .now) < .seconds(10))
        func requests(_ host: String) -> Int {
            StubDoHServer.seen.withLock { $0.filter { $0.url?.host == "\(host).example" }.count }
        }
        #expect(requests("silent1") == 1)
        _ = try await resolver.resolve(queryPacket: query("a.example"), endpoint: servers)
        #expect(requests("works") == 2)
        #expect(requests("silent1") == 1)
    }

    @Test("Gives up when no address answers")
    func allSilent() async {
        let start = ContinuousClock.now
        await #expect(throws: (any Error).self) {
            try await resolver.resolve(queryPacket: query("a.example"), endpoint: endpoint("silent2", "silent3"))
        }
        #expect(start.duration(to: .now) < .seconds(10)) // The timeout is 1 s; this only rules out waiting on.
    }

    @Test("A resolver is only accepted if it answers the question")
    func probe() async {
        let dns = FakeEncryptedDNS()
        #expect(await DNSUpstreamProbe.answers(.init(name: "x", urls: []), resolver: dns))
        dns.set("x", .unreachable)
        #expect(await !DNSUpstreamProbe.answers(.init(name: "x", urls: []), resolver: dns))
        #expect(await !DNSUpstreamProbe.answers(endpoint("junk"), resolver: resolver))
    }

    @Test(
        "Every built-in resolver answers at each of its IPv4 addresses",
        .enabled(if: ProcessInfo.processInfo.environment["ASPIS_LIVE_DNS"] == "1", "set ASPIS_LIVE_DNS=1 to use the network"),
        arguments: DNSUpstreamPreset.allCases.compactMap(\.endpoint)
    )
    func live(_ endpoint: DNSUpstreamEndpoint) async {
        for url in endpoint.urls where url.host?.contains(":") == false {
            #expect(await DNSUpstreamProbe.answers(.init(name: endpoint.name, urls: [url])), "\(url)")
        }
    }
}

// MARK: - Plain DNS client

@Suite("DNS Shield: plain DNS")
struct PlainDNSTests {
    /// A DNS server on this Mac whose UDP answers are marked as cut short.
    private static func startServer() async throws -> (port: UInt16, stop: () -> Void) {
        // The port is free for UDP, but another program may use the same one for TCP.
        for _ in 0..<20 {
            if let server = try await startServerOnAnyPort() { return server }
        }
        throw DNSUpstreamError.unreachable
    }

    private static func startServerOnAnyPort() async throws -> (port: UInt16, stop: () -> Void)? {
        let queue = DispatchQueue(label: "test.dns")
        let udp = try NWListener(using: .udp)
        udp.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receiveMessage { data, _, _, _ in
                var reply = answer(to: data!)
                reply[2] |= 0x02
                connection.send(content: reply, completion: .idempotent)
            }
        }
        let port: UInt16 = await withCheckedContinuation { ready in
            udp.stateUpdateHandler = { if case .ready = $0 { ready.resume(returning: udp.port!.rawValue) } }
            udp.start(queue: queue)
        }
        let tcp = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        tcp.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 14, maximumLength: 512) { data, _, _, _ in
                let reply = answer(to: Data(data!.dropFirst(2)), ["192.0.2.1", "192.0.2.2"])
                connection.send(content: Data([0, UInt8(reply.count)]) + reply, completion: .idempotent)
            }
        }
        let started = await withCheckedContinuation { ready in
            tcp.stateUpdateHandler = { state in
                switch state {
                case .ready: ready.resume(returning: true)
                case .failed: ready.resume(returning: false)
                default: return
                }
                tcp.stateUpdateHandler = nil
            }
            tcp.start(queue: queue)
        }
        guard started else {
            udp.cancel()
            return nil
        }
        return (port, { udp.cancel(); tcp.cancel() })
    }

    @Test("An answer that was cut short is fetched again over TCP")
    func truncatedAnswer() async throws {
        let server = try await Self.startServer()
        defer { server.stop() }
        let reply = try await DirectDNSForwarder(port: server.port)
            .resolve(queryPacket: query("a.example"), server: "127.0.0.1")
        #expect([UInt8](reply)[7] == 2) // Both addresses, which only the TCP answer has.
    }

    @Test("A server that does not answer fails in time")
    func noServer() async {
        let start = ContinuousClock.now
        await #expect(throws: (any Error).self) {
            try await DirectDNSForwarder(timeout: 0.3, port: 9).resolve(queryPacket: query("a.example"), server: "127.0.0.1")
        }
        #expect(start.duration(to: .now) < .seconds(10)) // The timeout is 0.3 s; this only rules out waiting on.
    }

    @Test("The network's own domains are names to look up, or there are none")
    func searchDomains() {
        for domain in NetworkDNS.searchDomains() {
            #expect(!domain.isEmpty && domain != "local" && domain == domain.lowercased() && !domain.contains(where: \.isWhitespace))
        }
    }

    @Test("Finds the network's servers and the interface that leads to one")
    func system() {
        for server in NetworkDNS.systemServers() {
            let address = String(server.prefix { $0 != "%" })
            #expect(IPv4Address(address) != nil || IPv6Address(address) != nil, "\(server)")
        }
        #expect(NetworkDNS.interfaceName(towards: "127.0.0.1") == "lo0")
        #expect(NetworkDNS.interfaceName(towards: "127.0.0.1%lo0") == "lo0")
        #expect(!NetworkDNS.isVPNServer("127.0.0.1"))
        for address in ["10.1.2.3", "172.16.0.1", "192.168.1.1", "100.100.100.100", "fd7a:115c:a1e0::53"] {
            #expect(NetworkDNS.isPrivateAddress(address), "\(address)")
        }
        for address in ["9.9.9.9", "172.32.0.1", "100.128.0.1", "2620:fe::fe", "dns.example"] {
            #expect(!NetworkDNS.isPrivateAddress(address), "\(address)")
        }
    }
}

// MARK: - UDP size

@Suite("DNS Shield: answers that are too large for UDP")
struct UDPFitTests {
    private let question = DNSWireCodec.parseQuery(query("big.example"))!

    private func reply(addresses: Int, padding: Int = 0) -> Data {
        var reply = answer(to: query("big.example"), (1...addresses).map { "192.0.2.\($0)" })
        if padding > 0 {
            // What a resolver adds when the query was padded: an OPT record with a padding option.
            reply[11] = 1
            reply += Data([0, 0, 41, 4, 208, 0, 0, 0, 0]) + Data([UInt8((padding + 4) >> 8), UInt8((padding + 4) & 0xFF)])
            reply += Data([0, 12, UInt8(padding >> 8), UInt8(padding & 0xFF)]) + Data(count: padding)
        }
        return reply
    }

    private func fit(_ reply: Data, tcp: Bool) -> [UInt8] {
        [UInt8](DNSWireCodec.fitUDPResponse(
            reply, for: query("big.example"), question: question, maxPayloadSize: 512, canRetryOverTCP: tcp
        ))
    }

    @Test("Padding is dropped before any answer is")
    func padding() {
        let bare = reply(addresses: 3)
        #expect(fit(reply(addresses: 3, padding: 600), tcp: true) == [UInt8](bare))
    }

    @Test("Where TCP works the client is told to use it, elsewhere it gets the addresses that fit")
    func tooManyAddresses() {
        let large = reply(addresses: 60)
        let overTCP = fit(large, tcp: true)
        #expect(overTCP[2] & 0x02 != 0 && overTCP[7] == 0)

        let partial = fit(large, tcp: false)
        #expect(partial[2] & 0x02 == 0)
        #expect(partial.count <= 512)
        let size = (large.count - question.questionEndOffset) / 60
        #expect(Int(partial[7]) == (512 - question.questionEndOffset) / size)
        #expect(partial.count == question.questionEndOffset + Int(partial[7]) * size)
    }

    @Test("A shortened answer repeats the question with the letters as they were asked")
    func keepsLetterCase() async throws {
        var asked = query("many.example")
        asked[13] = UInt8(ascii: "M")
        asked[15] = UInt8(ascii: "N")
        let end = try #require(DNSWireCodec.parseQuery(asked)).questionEndOffset
        let reply = [UInt8](try #require(await Shield().pipeline.handleDNSQuery(asked, originalServer: "192.168.1.1")))
        #expect(reply[2] & 0x02 != 0)
        #expect(reply[12...] == [UInt8](asked)[12..<end])
    }

    @Test("Damaged answers never crash and never exceed the limit")
    func damaged() {
        let large = [UInt8](reply(addresses: 60, padding: 300))
        for index in 0..<200 {
            for value in [0, 0x3F, 0xC0, 0xFF] as [UInt8] {
                var bytes = large
                bytes[index] = value
                #expect(fit(Data(bytes), tcp: index.isMultiple(of: 2)).count <= 512)
            }
        }
    }
}

// MARK: - Engines

@Suite("DNS Shield: engines")
struct DNSEngineTests {
    @Test("Every slot is free again after many short tasks")
    func slotsAreFreed() async throws {
        let slots = TaskSlots(limit: 8)
        #expect(!slots.run {})
        slots.open()
        var refused = 0
        for _ in 0..<20_000 where !slots.run({}) {
            refused += 1
            await Task.yield()
        }
        #expect(refused < 20_000)
        for _ in 0..<100 where slots.runningCount > 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(slots.runningCount == 0)
    }

    @Test("Slots are limited, and closing them cancels what runs")
    func slotLimit() async throws {
        let slots = TaskSlots(limit: 2)
        slots.open()
        let cancelled = Mutex(0)
        for _ in 0..<2 {
            #expect(slots.run {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { cancelled.withLock { $0 += 1 } }
            })
        }
        #expect(!slots.run {})
        slots.closeAndCancelAll()
        for _ in 0..<100 where cancelled.withLock({ $0 }) < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(cancelled.withLock { $0 } == 2)
        #expect(!slots.run {})
    }

    @Test("The iOS tunnel keeps its rules when they cannot be read, and follows the network's servers")
    func tunnel() async throws {
        let root = try temporaryDirectory()
        let container = AppGroupContainer(baseURL: root)
        for file in [container.configurationFileURL, container.dnsBlocklistBinaryURL] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try config().write(to: container.configurationFileURL)
        try blocklist(["ads.example"]).write(to: container.dnsBlocklistBinaryURL)

        let shield = Shield(blocked: [], source: .packets)
        let servers = Mutex(["192.168.1.1"])
        let engine = AspisPacketTunnelEngine(container: container, pipeline: shield.pipeline) { servers.withLock { $0 } }
        let home = NetworkSignature(isUsable: true, interfaces: ["en0"], gateways: ["192.168.1.254"])
        await engine.prepare()
        #expect(await shield.pipeline.snapshot().activeDomainCount == 1)

        // From here on the system only knows the tunnel.
        servers.withLock { $0 = [DNSShieldSettings.virtualDNSAddress] }
        let homeAndMobile = NetworkSignature(isUsable: true, interfaces: ["en0", "pdp_ip0"], gateways: ["192.168.1.254", "fe80::1%en0"])
        let cafe = NetworkSignature(isUsable: true, interfaces: ["en0"], gateways: ["10.0.0.1"])
        for network in [home, homeAndMobile, cafe, home] {
            await engine.handleNetwork(network)
            _ = await shield.ask("nas", server: nil)
        }
        #expect(shield.plain.asked == ["192.168.1.1", "192.168.1.1", "10.0.0.1", "192.168.1.1"])
        #expect(shield.encrypted.resets == 3)

        for (file, good) in [(container.configurationFileURL, try config()), (container.dnsBlocklistBinaryURL, blocklist(["ads.example"]))] {
            try Data("damaged".utf8).write(to: file)
            #expect(await !engine.reloadFromAppGroup())
            #expect(await shield.pipeline.snapshot().activeDomainCount == 1)
            try good.write(to: file)
        }
        #expect(await engine.reloadFromAppGroup())
        await engine.stop()
    }

    @Test("The iOS tunnel keeps trying until it can read its rules")
    func tunnelRetries() async throws {
        let container = AppGroupContainer(baseURL: try temporaryDirectory())
        for file in [container.configurationFileURL, container.dnsBlocklistBinaryURL] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try config().write(to: container.configurationFileURL)
        try Data("damaged".utf8).write(to: container.dnsBlocklistBinaryURL)
        let shield = Shield(blocked: [], source: .packets)
        let engine = AspisPacketTunnelEngine(
            container: container, pipeline: shield.pipeline, retryDelay: .milliseconds(20)
        ) { [] }
        await engine.prepare()
        try blocklist(["ads.example"]).write(to: container.dnsBlocklistBinaryURL)
        for _ in 0..<100 where await shield.pipeline.snapshot().activeDomainCount == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await shield.pipeline.snapshot().activeDomainCount == 1)
        await engine.stop()
    }

    @Test("Status says whether the running shield filters with the current rules")
    func status() {
        func snapshot(_ sha: String) -> DNSShieldSnapshot {
            DNSShieldSnapshot(
                startedAt: .now, totalQueries: 0, blockedQueries: 0, activeDomainCount: 1,
                upstreamName: first, blocklistSHA256: sha, recentEntries: []
            )
        }
        #expect(DNSShieldStatus.running(snapshot: nil, expectedBlocklist: "a") == .notFiltering(.notAnswering))
        #expect(DNSShieldStatus.running(snapshot: snapshot("empty"), expectedBlocklist: "a") == .notFiltering(.rulesNotLoaded))
        #expect(DNSShieldStatus.running(snapshot: snapshot("a"), expectedBlocklist: nil) == .notFiltering(.rulesNotLoaded))
        #expect(DNSShieldStatus.running(snapshot: snapshot("a"), expectedBlocklist: "a") == .connected)
        #expect(DNSShieldStatus.notFiltering(.rulesNotLoaded).isActive)
        #expect(!DNSShieldStatus.notFiltering(.rulesNotLoaded).isFiltering)
    }

    @Test("After an update, the DNS extension is restarted only if it does not start by itself", arguments: [
        (answers: [true], restarts: 0, works: true),
        (answers: [false, true], restarts: 1, works: true),
        (answers: [false, false], restarts: 1, works: false)
    ])
    func extensionUpdate(answers: [Bool], restarts: Int, works: Bool) async {
        var remaining = answers
        var restarted = 0
        let result = await DNSExtensionUpdate.bringUp(
            isFiltering: { remaining.removeFirst() },
            restart: { restarted += 1 }
        )
        #expect(result == works)
        #expect(restarted == restarts)
        #expect(remaining.isEmpty)
    }

    @Test("The extension that is being replaced does not pass for the new one")
    func replacedExtension() throws {
        let replacedAt = Date(timeIntervalSince1970: 1_000.4)
        func sent(startedAt: TimeInterval) throws -> DNSShieldSnapshot {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(DNSShieldSnapshot.self, from: encoder.encode(DNSShieldSnapshot(
                startedAt: Date(timeIntervalSince1970: startedAt),
                totalQueries: 0,
                blockedQueries: 0,
                activeDomainCount: 0,
                upstreamName: "Quad9",
                blocklistSHA256: "a",
                recentEntries: []
            )))
        }
        #expect(DNSExtensionUpdate.isNew(try sent(startedAt: 1_000.8), replacedAt: replacedAt))
        #expect(!DNSExtensionUpdate.isNew(try sent(startedAt: 990), replacedAt: replacedAt))
    }

    @Test("Every build of the DNS extension has a name of its own, inside the App Group")
    func extensionNames() {
        let names = ["33", "34", nil].map { ContentBlockerSlot.dnsProxyMachServiceName(build: $0) }
        #expect(names == [
            "group.dev.barbiero.aspis.dns-proxy.33", "group.dev.barbiero.aspis.dns-proxy.34", "group.dev.barbiero.aspis.dns-proxy"
        ])
    }

    @Test("The app reaches the extension that runs, also if another copy of Aspis brought it", arguments: [
        // This app's own answers, so macOS is not asked.
        (running: "33", active: ["33"], asked: ["33"]),
        // Another copy's.
        (running: "34", active: ["34"], asked: ["33", "34"]),
        // During an update macOS may name both.
        (running: "34", active: ["33", "34"], asked: ["33", "34"]),
        // One from before builds had their own name.
        (running: "old", active: ["32"], asked: ["33", "32", "old"]),
        // macOS does not say.
        (running: "old", active: nil, asked: ["33", "old"]),
        (running: "none", active: [], asked: ["33", "old"])
    ] as [(running: String, active: [String]?, asked: [String])])
    func extensionLookup(running: String, active: [String]?, asked: [String]) async {
        var names: [String] = []
        var askedSystem = false
        let answer = await DNSExtensionLookup.firstAnswer(
            ownBuild: "33",
            activeBuilds: {
                askedSystem = true
                return active
            },
            ask: { build -> String? in
                names.append(build ?? "old")
                return names.last == running ? running : nil
            }
        )
        #expect(answer == (running == "none" ? nil : running))
        #expect(names == asked)
        #expect(askedSystem == (running != "33"))
    }

    @Test("Settings that name the retired Mullvad resolver move to the default")
    func retiredResolver() throws {
        let stored = Data(#"{"isEnabled":true,"upstreamPreset":"mullvadDoH","customBlockedDomains":["a.example"]}"#.utf8)
        let settings = try JSONDecoder().decode(DNSShieldSettings.self, from: stored)
        #expect(settings.upstreamPreset == .cloudflareDoH)
        #expect(settings.isEnabled && settings.customBlockedDomains == ["a.example"])
        #expect(settings.useNetworkDNSWhenBlocked)
    }

    #if os(macOS)
    @Test("A flow counts as idle only after its last use, and the wait can be cancelled")
    func idleFlow() async throws {
        let clock = ActivityClock()
        let start = ContinuousClock.now
        // The use at 100 ms must come before the wait would end, even on a busy test machine.
        async let idle = clock.waitUntilIdle(for: .seconds(2))
        try await Task.sleep(for: .milliseconds(100))
        clock.touch()
        #expect(await idle)
        #expect(start.duration(to: .now) >= .milliseconds(2100))

        let cancelled = Task { await ActivityClock().waitUntilIdle(for: .seconds(30)) }
        cancelled.cancel()
        #expect(await !cancelled.value)
    }

    @Test("The macOS proxy filters with pushed rules even where it cannot save them")
    func rulesWithoutDisk() async throws {
        let shield = Shield(blocked: [])
        let store = DNSProxyRuleStore(directory: URL(fileURLWithPath: "/dev/null/aspis"), pipeline: shield.pipeline)
        await store.load(fallback: nil)
        let table = blocklist(["tracker.example"])
        #expect(await store.update(blocklistBinary: table, configJSON: try config()))
        _ = await shield.ask("tracker.example")
        let snapshot = await shield.pipeline.snapshot()
        #expect(snapshot.blockedQueries == 1)
        #expect(snapshot.blocklistSHA256 == DNSBinaryBlocklistTable(data: table)?.sha256Hex)
    }

    @Test("The macOS proxy has its rules again after a restart, and ignores damaged ones")
    func rulesSurviveRestart() async throws {
        let directory = try temporaryDirectory().appendingPathComponent("state")
        let first = DNSProxyRuleStore(directory: directory, pipeline: Shield().pipeline)
        let settings = DNSShieldSettings(upstreamPreset: .quad9DoH)
        #expect(await first.update(blocklistBinary: blocklist(["tracker.example"]), configJSON: try config(settings)))
        #expect(await !first.update(blocklistBinary: Data("damaged".utf8), configJSON: nil))
        #expect(await !first.update(blocklistBinary: nil, configJSON: Data("damaged".utf8)))

        let shield = Shield(blocked: [])
        await DNSProxyRuleStore(directory: directory, pipeline: shield.pipeline)
            .load(fallback: DNSShieldConfigSlice())
        let snapshot = await shield.pipeline.snapshot()
        #expect(snapshot.activeDomainCount == 1)
        #expect(snapshot.upstreamName == second)
    }

    /// Asks the engine for a snapshot over a real XPC connection. `nil` if the connection was refused.
    private func snapshotOverXPC(requirement: String?) async throws -> Data? {
        let engine = AspisDNSProxyEngine(
            stateDirectory: try temporaryDirectory(), pipeline: Shield().pipeline, clientRequirement: requirement
        )
        let listener = NSXPCListener.anonymous()
        listener.delegate = engine
        listener.resume()
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: AspisDNSProxyXPCProtocol.self)
        connection.resume()
        defer {
            connection.invalidate()
            listener.invalidate()
        }
        return await withCheckedContinuation { continuation in
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in continuation.resume(returning: nil) }
            (proxy as! any AspisDNSProxyXPCProtocol).getSnapshot { continuation.resume(returning: $0) }
        }
    }

    @Test("Only a client that meets the signing requirement gets an answer")
    func clientRequirement() async throws {
        // This process is the client. `cdhash` of nothing matches nobody, `!` of it matches everybody.
        let nobody = #"cdhash H"0000000000000000000000000000000000000000""#
        #expect(try await snapshotOverXPC(requirement: "! (\(nobody))") != nil)
        #expect(try await snapshotOverXPC(requirement: nobody) == nil)
        #expect(try await snapshotOverXPC(requirement: nil) == nil)
        let app = XPCPeerRequirement.requirement(identifier: "dev.barbiero.aspis", team: "ABCDE12345")
        #expect(try await snapshotOverXPC(requirement: app) == nil)
        var parsed: SecRequirement?
        #expect(SecRequirementCreateWithString(app as CFString, [], &parsed) == errSecSuccess)
    }
    #endif
}

// MARK: - What the app shows

@Suite("DNS Shield: list of lookups")
struct DNSLookupTests {
    @Test("Lookups of one name that ended the same way are one row, the newest first")
    func grouped() {
        func entry(_ domain: String, _ type: String, _ action: DNSQueryLogEntry.Action, at second: Double) -> DNSQueryLogEntry {
            DNSQueryLogEntry(
                timestamp: Date(timeIntervalSince1970: second), domain: domain, recordType: type, action: action, latencyMs: Int(second)
            )
        }
        let lookups = DNSLookup.grouped([
            entry("ads.example", "HTTPS", .blocked, at: 5),
            entry("shop.example", "A", .allowed, at: 4),
            entry("ads.example", "A", .blocked, at: 3),
            entry("ads.example", "A", .blocked, at: 2),
            entry("ads.example", "A", .allowed, at: 1),
        ])
        #expect(lookups.map(\.domain) == ["ads.example", "shop.example", "ads.example"])
        #expect(lookups.map(\.count) == [3, 1, 1])
        #expect(lookups[0].recordTypes == ["HTTPS", "A"])
        #expect(lookups[0].lastSeen == Date(timeIntervalSince1970: 5))
        #expect(Set(lookups.map(\.id)).count == 3)
    }
}

@Suite("DNS Shield: other VPNs")
struct OtherVPNTests {
    @Test("Any tunnel with an IPv4 address counts, but not the system's tunnels or our own", arguments: [
        (["100.98.1.2", "fd7a:115c:a1e0::1"], true), (["fe80::1%utun3", "10.8.0.2"], true), (["192.0.2.7"], true),
        ([], false), (["198.18.0.2"], false), (["fd66:a63f:1::1", "fe80::1%utun3"], false),
    ])
    func addresses(_ addresses: [String], expected: Bool) {
        #expect(OtherVPN.isOn(tunnelAddresses: addresses) == expected)
    }
}

@Suite("DNS Shield: paused websites")
struct DNSPausedWebsitesTests {
    @Test("A pause with an end counts like one without")
    func pauses() throws {
        var rules = DNSRules()
        rules.config = try DNSRules.decodeConfig(Data(#"{"allowlistedDomains": ["bank.test"], "pauseEnds": {"shop.test": "2027-01-01T12:00:00Z"}}"#.utf8))
        rules.blocklist = .domains(["bank.test", "shop.test", "ad.test"])
        let matcher = rules.makeMatcher()
        #expect(["bank.test", "shop.test", "ad.test"].map { matcher.evaluate($0) == .allowed } == [true, true, false])
    }

    @Test("Pausing and resuming a website in Safari reaches the running tunnel, also after the app compiled the rules in between")
    func fromSafari() async throws {
        let store = AspisStore(container: AppGroupContainer(baseURL: try temporaryDirectory()))
        try await store.mutateConfiguration {
            $0.enabledListIDs = []
            $0.customRulesText = "||ads.example^"
        }
        let app = SmartListUpdater(store: store, catalog: [])
        _ = try await app.compileLocal()
        let shield = Shield(blocked: [], source: .packets)
        let engine = AspisPacketTunnelEngine(container: store.container, pipeline: shield.pipeline) { [] }
        await engine.prepare()
        func isBlocked() async -> Bool {
            let before = await shield.pipeline.snapshot().blockedQueries
            _ = await shield.ask("ads.example")
            return await shield.pipeline.snapshot().blockedQueries > before
        }
        #expect(await isBlocked())

        let safari = WebExtensionNativeMessageHandler(store: store, safariCoordinator: NoSafari())
        for isPaused in [true, false] {
            _ = await safari.handleMessageResponse(["action": "toggleAllowlist", "domain": "ads.example"])
            for _ in 0..<100 where await isBlocked() == isPaused { try await Task.sleep(for: .milliseconds(20)) }
            #expect(await isBlocked() != isPaused)
            _ = try await app.compileIfNeeded()
        }
        await engine.stop()
    }
}

@Suite("Names with a wildcard")
struct DNSNamesTests {
    @Test("A star stands for any characters, and names below count too")
    func wildcards() {
        let names = DNSNames(["ads*.example.com", "a.*.b.example.org", "plain.example"])
        for name in ["ads.example.com", "ads12.example.com", "x.ads12.example.com", "ads.eu.example.com", "a.1.b.example.org", "x.plain.example"] {
            #expect(names.covers(name), "\(name)")
        }
        for name in ["example.com", "bads.example.com", "ads.example.com.evil.net", "a.b.example.org", "plainexample"] {
            #expect(!names.covers(name), "\(name)")
        }
        #expect(!DNSNames([]).covers("example.com"))
        // Many stars must not take for ever.
        #expect(!DNSNames([String(repeating: "a*", count: 30) + "b.example.com"]).covers(String(repeating: "a", count: 63) + ".example.com"))
    }

    @Test("The user's names with a wildcard block and allow")
    func matcher() {
        let matcher = DNSBlocklistMatcher(blockedDomains: ["ads*.example.com", "tracker.example"], allowedDomains: ["ok*.tracker.example"])
        #expect(matcher.evaluate("ads3.example.com") == .blocked(matchedDomain: "ads3.example.com"))
        #expect(matcher.evaluate("www.example.com") == .allowed)
        #expect(matcher.evaluate("ok1.tracker.example") == .allowed)
        #expect(matcher.evaluate("no.tracker.example") == .blocked(matchedDomain: "tracker.example"))
    }
}
