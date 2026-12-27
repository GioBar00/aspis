// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisDNS
@testable import AspisCore
@testable import AspisShieldControl
@testable import AspisPacketTunnel
@testable import AspisShieldRuntime
import Foundation
import Synchronization
import Testing

private actor MockDoHUpstream: DNSUpstreamResolving {
    var requested: [String] = []
    var failing: Set<String> = []
    var shouldFailAll = false
    var returnCorruptTxID = false
    var oversizedReplyBytes: Int?
    var delayNanoseconds: UInt64 = 0

    func setShouldFail(_ fail: Bool) {
        shouldFailAll = fail
    }

    func setFailing(_ names: Set<String>) {
        failing = names
    }

    func setReturnCorruptTxID(_ corrupt: Bool) {
        returnCorruptTxID = corrupt
    }

    func setOversizedReplyBytes(_ size: Int?) {
        oversizedReplyBytes = size
    }

    func setDelayNanoseconds(_ ns: UInt64) {
        delayNanoseconds = ns
    }

    func resolve(queryPacket: Data, endpoint: DNSUpstreamEndpoint) async throws -> Data {
        if DNSWireCodec.parseQuery(queryPacket)?.domain != "example.com" { // The name health checks ask for.
            requested.append(endpoint.name)
        }
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        if shouldFailAll || failing.contains(endpoint.name) {
            throw DNSUpstreamError.badHTTPStatus(503)
        }
        guard let question = DNSWireCodec.parseQuery(queryPacket) else {
            throw DNSUpstreamError.emptyResponse
        }
        if returnCorruptTxID {
            var bad = DNSWireCodec.makeSinkholeResponse(for: queryPacket, question: question, mode: .nullIP)
            bad[0] ^= 0xFF
            return bad
        }
        if let oversizedReplyBytes {
            var big = DNSWireCodec.makeSinkholeResponse(for: queryPacket, question: question, mode: .nullIP)
            if big.count < oversizedReplyBytes {
                big.append(Data(repeating: 0x00, count: oversizedReplyBytes - big.count))
            }
            return big
        }
        return DNSWireCodec.makeSinkholeResponse(
            for: queryPacket,
            question: question,
            mode: .nullIP
        )
    }
}

private actor MockDirectBypass: DirectDNSBypassResolving {
    struct Call: Equatable, Sendable {
        let server: String
        let domain: String
    }

    var calls: [Call] = []
    var delay: Duration = .zero

    func setDelay(_ delay: Duration) {
        self.delay = delay
    }

    func resolve(queryPacket: Data, server: String) async throws -> Data {
        guard let question = DNSWireCodec.parseQuery(queryPacket) else {
            throw DNSUpstreamError.emptyResponse
        }
        calls.append(Call(server: server, domain: question.domain))
        if delay > .zero { try await Task.sleep(for: delay) }
        return DNSWireCodec.makeSinkholeResponse(for: queryPacket, question: question, mode: .nullIP)
    }
}

@Suite("AspisDNS — Hardened Wire Codec, IPv4/UDP/TCP Framing, mmap Matcher, Split-DNS & Pipeline")
struct AspisDNSTests {

    @Test("DNSWireCodec parses RFC 1035 + EDNS0 queries and rejects hostile/malformed packets")
    func dnsQueryParsingAndHardening() throws {
        let query = DNSWireCodec.makeQueryPacket(
            domain: "ads.example.com",
            recordType: .aaaa,
            transactionID: 0xBEEF,
            ednsPayloadSize: 1232
        )
        let parsed = try #require(DNSWireCodec.parseQuery(query))

        #expect(parsed.transactionID == 0xBEEF)
        #expect(parsed.domain == "ads.example.com")
        #expect(parsed.recordType == .aaaa)
        #expect(parsed.recordClass == 1)
        #expect(parsed.ednsPayloadSize == 1232)

        // Truncated packet must return nil safely
        #expect(DNSWireCodec.parseQuery(Data([0x00, 0x01])) == nil)

        // QDCOUNT == 2 (smuggling) must be rejected
        var qd2 = [UInt8](query)
        qd2[5] = 2
        #expect(DNSWireCodec.parseQuery(Data(qd2)) == nil)

        // Non-zero OPCODE (UPDATE = 5) must be rejected
        var opcodeUpdate = [UInt8](query)
        opcodeUpdate[2] |= (5 << 3)
        #expect(DNSWireCodec.parseQuery(Data(opcodeUpdate)) == nil)

        // Non-IN QCLASS (CH = 3) must be rejected
        let plainQ = DNSWireCodec.makeQueryPacket(domain: "version.bind", recordType: .txt, transactionID: 0x4242)
        var chClass = [UInt8](plainQ)
        chClass[chClass.count - 1] = 3
        #expect(DNSWireCodec.parseQuery(Data(chClass)) == nil)

        // Compression pointer in QNAME (pointing to header or forward) must be rejected
        var ptrInQname = [UInt8](repeating: 0, count: 18)
        ptrInQname[5] = 1 // QDCOUNT = 1
        ptrInQname[12] = 0xC0
        ptrInQname[13] = 0x00 // Header pointer
        ptrInQname[15] = 1
        ptrInQname[17] = 1
        #expect(DNSWireCodec.parseQuery(Data(ptrInQname)) == nil)

        // Overlong >63-byte label must not be silently dropped into parent domain
        let hugeLabel = String(repeating: "a", count: 70)
        let invalidPacket = DNSWireCodec.makeQueryPacket(domain: "\(hugeLabel).example.com")
        let invalidParsed = try #require(DNSWireCodec.parseQuery(invalidPacket))
        #expect(invalidParsed.domain == "")
    }

    @Test("DNSWireCodec synthesizes RFC 2308 SOA on NXDOMAIN/NODATA, echoes EDNS0, pads DoH, and truncates TC=1")
    func sinkholeResponsesSOAEdnsAndTruncation() throws {
        // 1. A record -> 0.0.0.0 with EDNS0 echoed
        let qA = DNSWireCodec.makeQueryPacket(
            domain: "tracker.example.net",
            recordType: .a,
            transactionID: 0x1122,
            ednsPayloadSize: 1232
        )
        let parsedA = try #require(DNSWireCodec.parseQuery(qA))
        let rA = [UInt8](DNSWireCodec.makeSinkholeResponse(for: qA, question: parsedA, mode: .nullIP))
        #expect(rA[0] == 0x11 && rA[1] == 0x22)
        #expect((rA[2] & 0x80) == 0x80) // QR = 1
        #expect((rA[3] & 0x0F) == 0)    // NOERROR
        #expect(rA[6] == 0 && rA[7] == 1) // ANCOUNT = 1
        #expect(rA[10] == 0 && rA[11] == 1) // ARCOUNT = 1 (EDNS0 OPT echoed)

        // 2. AAAA record -> :: (no EDNS0)
        let qAAAA = DNSWireCodec.makeQueryPacket(domain: "tracker.example.net", recordType: .aaaa, transactionID: 0x3344)
        let parsedAAAA = try #require(DNSWireCodec.parseQuery(qAAAA))
        let rAAAA = [UInt8](DNSWireCodec.makeSinkholeResponse(for: qAAAA, question: parsedAAAA, mode: .nullIP))
        #expect(rAAAA[6] == 0 && rAAAA[7] == 1)
        #expect(Array(rAAAA.suffix(16)) == [UInt8](repeating: 0, count: 16))

        // 3. HTTPS record -> clean NODATA with RFC 2308 SOA in Authority (NSCOUNT = 1)
        let qHTTPS = DNSWireCodec.makeQueryPacket(domain: "tracker.example.net", recordType: .https, transactionID: 0x5566)
        let parsedHTTPS = try #require(DNSWireCodec.parseQuery(qHTTPS))
        let rHTTPS = [UInt8](DNSWireCodec.makeSinkholeResponse(for: qHTTPS, question: parsedHTTPS, mode: .nullIP))
        #expect((rHTTPS[3] & 0x0F) == 0)
        #expect(rHTTPS[6] == 0 && rHTTPS[7] == 0) // ANCOUNT = 0
        #expect(rHTTPS[8] == 0 && rHTTPS[9] == 1) // NSCOUNT = 1 (synthetic SOA)

        // 4. NXDOMAIN (RCODE=3, NSCOUNT=1 SOA) & REFUSED (RCODE=5)
        let rNX = [UInt8](DNSWireCodec.makeSinkholeResponse(for: qA, question: parsedA, mode: .nxdomain))
        #expect((rNX[3] & 0x0F) == 3)
        #expect(rNX[8] == 0 && rNX[9] == 1)
        let rRef = [UInt8](DNSWireCodec.makeSinkholeResponse(for: qA, question: parsedA, mode: .refused))
        #expect((rRef[3] & 0x0F) == 5)

        // 5. TC=1 truncation for oversized UDP response
        let huge = Data(repeating: 0xAA, count: 2_000)
        let truncated = [UInt8](DNSWireCodec.truncateResponse(huge, for: qA, question: parsedA, maxPayloadSize: 512))
        #expect(truncated.count <= 512)
        #expect((truncated[2] & 0x82) == 0x82) // QR=1, TC=1

        // 6. RFC 8467 DoH 128-byte block padding
        let padded = DNSWireCodec.padQueryForDoH(qAAAA)
        #expect(padded.count % 128 == 0)
        #expect(DNSWireCodec.parseQuery(padded)?.domain == "tracker.example.net")
    }

    @Test("IPv4UDPPacketCodec rejects fragments, enforces MTU, and builds RFC 793 TCP/53 RST")
    func ipv4UDPRoundTripFragmentsAndTCPRST() throws {
        let dnsPayload = DNSWireCodec.makeQueryPacket(domain: "doubleclick.net", recordType: .a, transactionID: 0xABCD)
        let reqPacket = try #require(
            IPv4UDPPacketCodec.buildPacket(
                sourceIP: [198, 18, 0, 2],
                destinationIP: [198, 18, 0, 53],
                sourcePort: 54321,
                destinationPort: 53,
                payload: dnsPayload
            )
        )

        let parsed = try #require(IPv4UDPPacketCodec.parse(reqPacket))
        #expect(parsed.sourceIP == [198, 18, 0, 2])
        #expect(parsed.destinationIP == [198, 18, 0, 53])
        #expect(parsed.sourcePort == 54321)
        #expect(parsed.destinationPort == 53)
        #expect(parsed.payload == dnsPayload)
        #expect(IPv4UDPPacketCodec.onesComplementChecksum(Array([UInt8](reqPacket)[0..<20])) == 0)

        // Fragmented IPv4 (MF=1 or non-zero fragment offset) must be rejected
        var mfPacket = [UInt8](reqPacket)
        mfPacket[6] = 0x20 // MF=1
        #expect(IPv4UDPPacketCodec.parse(Data(mfPacket)) == nil)

        var offsetPacket = [UInt8](reqPacket)
        offsetPacket[7] = 0x05 // Non-zero fragment offset
        #expect(IPv4UDPPacketCodec.parse(Data(offsetPacket)) == nil)

        // Oversized payload > MTU 1500 must be rejected rather than generating dropped DF=1 packets
        let oversized = Data(repeating: 0x00, count: 1_480)
        #expect(IPv4UDPPacketCodec.buildResponse(for: parsed, payload: oversized) == nil)

        // Synthetic IPv4 TCP/53 SYN -> immediate valid RST+ACK
        var tcpSyn = [UInt8](repeating: 0, count: 40)
        tcpSyn[0] = 0x45
        tcpSyn[3] = 40
        tcpSyn[6] = 0x40
        tcpSyn[8] = 64
        tcpSyn[9] = 6 // TCP
        tcpSyn[12] = 198; tcpSyn[13] = 18; tcpSyn[14] = 0; tcpSyn[15] = 2
        tcpSyn[16] = 198; tcpSyn[17] = 18; tcpSyn[18] = 0; tcpSyn[19] = 53
        tcpSyn[20] = 0xC0; tcpSyn[21] = 0x01 // srcPort 49153
        tcpSyn[22] = 0x00; tcpSyn[23] = 53   // dstPort 53
        tcpSyn[27] = 100                     // SEQ = 100
        tcpSyn[32] = 0x50                    // Data offset 20
        tcpSyn[33] = 0x02                    // SYN
        let rst = try #require(IPv4UDPPacketCodec.buildTCPResetResponse(for: Data(tcpSyn)))
        let rstBytes = [UInt8](rst)
        #expect(rstBytes.count == 40)
        #expect(rstBytes[9] == 6)
        #expect(rstBytes[33] == 0x14) // RST | ACK
        #expect(rstBytes[31] == 101)  // ACK = SEQ + 1
        #expect(IPv4UDPPacketCodec.onesComplementChecksum(Array(rstBytes[0..<20])) == 0)

        // Responding to a RST must return nil (RFC 793)
        #expect(IPv4UDPPacketCodec.buildTCPResetResponse(for: rst) == nil)
    }

    @Test("Zero-copy mmap DNSBinaryBlocklistTable matches 100k domains, filter-list allowlist, and custom DoH protection")
    func mmapBinaryBlocklistAndMatcherSemantics() throws {
        var domains: Set<String> = ["doubleclick.net", "dns.quad9.net", "tracker.trusted.org", "custom-doh.internal.test"]
        for i in 0..<100_000 {
            domains.insert("ad-\(i).tracker-network.example")
        }
        let filterAllowed: Set<String> = ["safe.doubleclick.net", "trusted.org"]

        let (binaryData, shaHex) = DNSBlocklistMatcher.serializeBinaryTable(
            blocked: domains,
            allowed: filterAllowed
        )
        #expect(shaHex.count == 64)

        // Write to temp file and load via .mappedIfSafe (mmap)
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("aspis-test-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        try binaryData.write(to: tmpURL, options: .atomic)

        let table = try #require(DNSBinaryBlocklistTable.loadMapped(from: tmpURL))
        #expect(table.blockedCount == domains.count)
        #expect(table.allowedCount == filterAllowed.count)
        #expect(table.sha256Hex == shaHex)

        let matcher = DNSBlocklistMatcher(
            binaryTable: table,
            overlayBlocked: ["extra-user-block.example"],
            overlayAllowed: ["unblock.ad-42.tracker-network.example"],
            extraProtectedHosts: ["custom-doh.internal.test"]
        )

        #expect(matcher.evaluate("ad.doubleclick.net") == .blocked(matchedDomain: "doubleclick.net"))
        #expect(matcher.evaluate("DOUBLECLICK.NET.") == .blocked(matchedDomain: "doubleclick.net"))
        #expect(matcher.evaluate("sub.ad-99999.tracker-network.example") == .blocked(matchedDomain: "ad-99999.tracker-network.example"))
        // Filter-list allowlist beats parent blocklist
        #expect(matcher.evaluate("safe.doubleclick.net") == .allowed)
        // More specific block beats parent allowlist
        #expect(matcher.evaluate("tracker.trusted.org") == .blocked(matchedDomain: "tracker.trusted.org"))
        #expect(matcher.evaluate("app.trusted.org") == .allowed)
        // Runtime overlay block & allow work on top of mmap table
        #expect(matcher.evaluate("cdn.extra-user-block.example") == .blocked(matchedDomain: "extra-user-block.example"))
        #expect(matcher.evaluate("unblock.ad-42.tracker-network.example") == .allowed)
        // Built-in AND custom DoH hosts are protected against self-blocking
        #expect(matcher.evaluate("dns.quad9.net") == .allowed)
        #expect(matcher.evaluate("custom-doh.internal.test") == .allowed)

        // Corrupt binary header must fail cleanly without crashing
        #expect(DNSBinaryBlocklistTable(data: Data([0x00, 0x01, 0x02, 0x03])) == nil)
    }

    @Test("SplitDNSPolicy recognises network probes and local names")
    func splitDNSPolicyRouting() {
        for name in ["ipv4only.arpa", "captive.apple.com"] {
            #expect(SplitDNSPolicy.route(for: name) == .networkProbe, "\(name)")
        }
        for name in [
            "nas", "printer.local", "router.home.arpa",
            "1.1.168.192.in-addr.arpa", "1.0.16.172.in-addr.arpa", "5.2.64.100.in-addr.arpa",
            "1.0.0.0.d.f.ip6.arpa"
        ] {
            #expect(SplitDNSPolicy.route(for: name) == .localName, "\(name)")
        }
        // `::1`, and a name that only ends in the same characters.
        let loopback = "1." + String(repeating: "0.", count: 31) + "ip6.arpa"
        #expect(SplitDNSPolicy.route(for: loopback) == .localName)
        for name in ["doubleclick.net", "apple.com", "1.0.32.172.in-addr.arpa", "1.0.128.100.in-addr.arpa", "1" + loopback] {
            #expect(SplitDNSPolicy.route(for: name) == .publicName, "\(name)")
        }
    }

    @Test("Answers are the same for a query cut out of a larger buffer")
    func queryInsideABuffer() throws {
        let query = DNSWireCodec.makeQueryPacket(domain: "Ads.example.com", ednsPayloadSize: 1232)
        let slice = (Data(repeating: 0xEE, count: 4) + query).dropFirst(4)
        #expect(slice.startIndex == 4)
        let question = try #require(DNSWireCodec.parseQuery(slice))
        #expect(question == DNSWireCodec.parseQuery(query))
        #expect(DNSWireCodec.makeServFailResponse(for: slice, question: question)
            == DNSWireCodec.makeServFailResponse(for: query, question: question))
    }

    @Test("DNSResolverPipeline blocks, bypasses, fails over, checks transaction IDs, fits UDP and clears the log")
    func endToEndHardenedPipeline() async throws {
        let upstream = MockDoHUpstream()
        let bypass = MockDirectBypass()
        let matcher = DNSBlocklistMatcher(blockedDomains: ["ads.example.com"])
        let settings = DNSShieldSettings(
            isEnabled: true,
            upstreamPreset: .quad9DoH,
            allowFallbackToSecondaryDoH: true,
            sinkholeMode: .nxdomain,
            enableInMemoryQueryLog: true
        )
        let pipeline = DNSResolverPipeline(
            matcher: matcher,
            settings: settings,
            upstream: upstream,
            directBypass: bypass,
            source: .proxy,
            isVPNServer: { $0.hasPrefix("100.") }
        )

        // 1. Blocked domain -> instant local NXDOMAIN with SOA, zero upstream calls
        let blockedDNS = DNSWireCodec.makeQueryPacket(domain: "banner.ads.example.com", recordType: .a, transactionID: 0x0001)
        let blockedIP = try #require(
            IPv4UDPPacketCodec.buildPacket(
                sourceIP: [198, 18, 0, 2],
                destinationIP: [198, 18, 0, 53],
                sourcePort: 50001,
                destinationPort: 53,
                payload: blockedDNS
            )
        )
        let blockedReplyIP = try #require(await pipeline.handleIPv4UDPPacket(blockedIP))
        let blockedReplyBytes = [UInt8](try #require(IPv4UDPPacketCodec.parse(blockedReplyIP)).payload)
        #expect((blockedReplyBytes[3] & 0x0F) == 3) // NXDOMAIN
        #expect(blockedReplyBytes[9] == 1)          // NSCOUNT = 1 (RFC 2308 SOA)
        #expect(await upstream.requested.isEmpty)

        // 2. Allowed domain -> forwarded to Quad9
        let allowedDNS = DNSWireCodec.makeQueryPacket(domain: "apple.com", recordType: .a, transactionID: 0x0002)
        let allowedIP = try #require(
            IPv4UDPPacketCodec.buildPacket(
                sourceIP: [198, 18, 0, 2],
                destinationIP: [198, 18, 0, 53],
                sourcePort: 50002,
                destinationPort: 53,
                payload: allowedDNS
            )
        )
        let allowedReplyIP = try #require(await pipeline.handleIPv4UDPPacket(allowedIP))
        #expect(IPv4UDPPacketCodec.parse(allowedReplyIP)?.destinationPort == 50002)
        #expect(await upstream.requested == ["Quad9"])

        // 3. A query for a VPN's server -> stays with that server
        let vpnQuery = DNSWireCodec.makeQueryPacket(domain: "server.vpn.example", recordType: .a, transactionID: 0x0003)
        _ = try #require(await pipeline.handleDNSQuery(vpnQuery, originalServer: "100.100.100.100"))
        let bypassCalls = await bypass.calls
        #expect(bypassCalls.last?.server == "100.100.100.100")
        #expect(bypassCalls.last?.domain == "server.vpn.example")

        // 4. Primary DoH outage -> automatic failover to Cloudflare DoH
        await upstream.setFailing(["Quad9"])
        let failoverReply = try #require(await pipeline.handleDNSQuery(allowedDNS))
        #expect(([UInt8](failoverReply)[3] & 0x0F) == 0) // NOERROR via fallback
        #expect(await upstream.requested.last == "Cloudflare")

        // 5. Mismatched txID from upstream -> rejected as SERVFAIL
        await upstream.setFailing([])
        await upstream.setReturnCorruptTxID(true)
        let corruptReply = try #require(await pipeline.handleDNSQuery(allowedDNS))
        #expect(([UInt8](corruptReply)[3] & 0x0F) == 2) // SERVFAIL
        await upstream.setReturnCorruptTxID(false)

        // 6. Oversized response -> made to fit on UDP, full length on TCP
        await upstream.setOversizedReplyBytes(1_800)
        let udpReply = try #require(await pipeline.handleDNSQuery(allowedDNS, forTCP: false))
        #expect(udpReply.count <= 512)
        let tcpReply = try #require(await pipeline.handleDNSQuery(allowedDNS, forTCP: true))
        #expect(tcpReply.count == 1_800)
        await upstream.setOversizedReplyBytes(nil)

        // 7. Reloading with enableInMemoryQueryLog = false immediately clears the log
        var quietSettings = settings
        quietSettings.enableInMemoryQueryLog = false
        await pipeline.reload(matcher: matcher, settings: quietSettings)
        #expect((await pipeline.snapshot()).recentEntries.isEmpty)
    }

    @Test("More lookups than may run at once wait for their turn, and all are answered", arguments: [false, true])
    func burstWaits(throughVPN: Bool) async throws {
        let upstream = MockDoHUpstream()
        await upstream.setDelayNanoseconds(5_000_000)
        let plain = MockDirectBypass()
        await plain.setDelay(.milliseconds(5))
        var timing = DNSResolverPipeline.Timing(headStart: .seconds(20), deadline: .seconds(30), retryAfter: .seconds(15))
        timing.placeWait = .seconds(30)
        let pipeline = DNSResolverPipeline(
            settings: DNSShieldSettings(isEnabled: true, allowFallbackToSecondaryDoH: false),
            upstream: upstream,
            directBypass: plain,
            source: .proxy,
            maxPlain: 4,
            maxEncrypted: 4,
            timing: timing,
            isVPNServer: { _ in throughVPN }
        )
        let codes = await withTaskGroup(of: UInt8?.self) { group in
            for number in 0..<60 {
                group.addTask {
                    let query = DNSWireCodec.makeQueryPacket(domain: "site\(number).example.org", transactionID: UInt16(number))
                    return await pipeline.handleDNSQuery(query, originalServer: "192.0.2.53").map { [UInt8]($0)[3] & 0x0F }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(codes == Array(repeating: 0, count: 60))
        #expect(await upstream.requested.count == (throughVPN ? 0 : 60))
        #expect(await plain.calls.count == (throughVPN ? 60 : 0))
    }

    @Test("A lookup that waited too long gets a failure, so that nobody waits forever")
    func waitingEnds() async throws {
        let upstream = MockDoHUpstream()
        await upstream.setDelayNanoseconds(1_000_000_000)
        var timing = DNSResolverPipeline.Timing(headStart: .seconds(20), deadline: .seconds(30), retryAfter: .seconds(15))
        timing.placeWait = .milliseconds(50)
        let pipeline = DNSResolverPipeline(
            settings: DNSShieldSettings(isEnabled: true, allowFallbackToSecondaryDoH: false),
            upstream: upstream,
            directBypass: MockDirectBypass(),
            source: .proxy,
            maxEncrypted: 1,
            timing: timing
        )
        async let first = pipeline.handleDNSQuery(DNSWireCodec.makeQueryPacket(domain: "one.example.org", transactionID: 1))
        for _ in 0..<500 where await upstream.requested.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let second = await pipeline.handleDNSQuery(DNSWireCodec.makeQueryPacket(domain: "two.example.org", transactionID: 2))
        #expect([UInt8](try #require(second))[3] & 0x0F == 2)
        #expect([UInt8](try #require(await first))[3] & 0x0F == 0)
    }
}

@Suite("Places for lookups")
struct LookupPlacesTests {
    private func waitUntil(_ count: Int, waitIn places: LookupPlaces) async throws {
        for _ in 0..<1000 where places.waitingCount != count { try await Task.sleep(for: .milliseconds(5)) }
        try #require(places.waitingCount == count)
    }

    @Test("Who waits longest is next, and a place nobody waits for is free again")
    func order() async throws {
        let places = LookupPlaces(count: 1, maxWaiting: 10)
        #expect(await places.take(within: .zero))
        let turns = Mutex<[Int]>([])
        await withTaskGroup(of: Void.self) { group in
            for number in 0..<5 {
                group.addTask {
                    #expect(await places.take(within: .seconds(30)))
                    turns.withLock { $0.append(number) }
                    places.giveBack()
                }
                try? await waitUntil(number + 1, waitIn: places)
            }
            places.giveBack()
        }
        #expect(turns.withLock { $0 } == [0, 1, 2, 3, 4])
        #expect(await places.take(within: .zero))
    }

    @Test("Waiting ends after its time, when the task is cancelled, and at once if too many wait")
    func refusals() async throws {
        let places = LookupPlaces(count: 1, maxWaiting: 1)
        #expect(await places.take(within: .zero))
        #expect(await !places.take(within: .milliseconds(20)))

        let waiting = Task { await places.take(within: .seconds(30)) }
        try await waitUntil(1, waitIn: places)
        let start = ContinuousClock.now
        #expect(await !places.take(within: .seconds(30)))
        #expect(start.duration(to: .now) < .seconds(15))
        waiting.cancel()
        #expect(await !waiting.value)

        let cancelledBefore = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await places.take(within: .seconds(30))
        }
        #expect(await !cancelledBefore.value)
        #expect(start.duration(to: .now) < .seconds(15))

        // None of them took the place with it.
        places.giveBack()
        #expect(await places.take(within: .zero))
    }

    @Test("Never more at once than there are places, and none gets lost")
    func manyAtOnce() async {
        let places = LookupPlaces(count: 8, maxWaiting: 5_000)
        let running = Mutex((now: 0, most: 0, done: 0))
        await withTaskGroup(of: Void.self) { group in
            for number in 0..<3_000 {
                group.addTask {
                    // Some give up early, just when a place may be handed to them.
                    guard await places.take(within: number % 3 == 0 ? .milliseconds(1) : .seconds(60)) else { return }
                    running.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
                    await Task.yield()
                    running.withLock { $0.now -= 1; $0.done += 1 }
                    places.giveBack()
                }
            }
        }
        #expect(running.withLock { $0.most } <= 8 && running.withLock { $0.done } >= 2_000)
        for _ in 0..<8 { #expect(await places.take(within: .zero)) }
        #expect(await !places.take(within: .zero))
    }
}
