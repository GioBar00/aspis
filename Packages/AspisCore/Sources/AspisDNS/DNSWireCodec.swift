// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Network

/// Parsed RFC 1035 DNS question extracted from an incoming query packet, plus optional EDNS0 OPT metadata.
public struct DNSQuestion: Equatable, Sendable {
    public let transactionID: UInt16
    public let flags: UInt16
    public let domain: String
    public let recordType: DNSRecordType
    public let recordClass: UInt16
    /// Byte offset immediately following the first question record.
    public let questionEndOffset: Int
    /// Client-advertised EDNS0 UDP payload size (RFC 6891), or `nil` when no OPT RR was present.
    public let ednsPayloadSize: UInt16?

    /// Effective UDP payload limit to enforce before setting `TC=1` (RFC 6891 / MTU-safe).
    public var effectiveUDPPayloadLimit: Int {
        min(max(Int(ednsPayloadSize ?? 0), 512), IPv4UDPPacketCodec.maxUDPPayloadSize)
    }
}

/// Pure Swift, bounds-checked RFC 1035 / RFC 2308 / RFC 6891 / RFC 8467 DNS wire codec.
public enum DNSWireCodec {
    public static let headerSize = 12
    private static let defaultEDNSPayloadSize: UInt16 = 1232
    private static let maxDomainWireLength = 255
    private static let maxLabelLength = 63
    private static let maxCompressionJumps = 8

    public static func parseQuery(_ data: Data) -> DNSQuestion? {
        let bytes = [UInt8](data)
        guard bytes.count >= headerSize else { return nil }

        let flags = uint16(bytes, at: 2)

        // Only an ordinary question:
        // - QR bit (0x8000) == 0 (query)
        // - OPCODE (0x7800) == 0 (standard query)
        // - QDCOUNT == 1 (prevent multi-question smuggling)
        // - ANCOUNT == 0 && NSCOUNT == 0 (queries should not smuggle answers/authority records)
        guard (flags & 0x8000) == 0,
              (flags & 0x7800) == 0,
              uint16(bytes, at: 4) == 1,
              uint16(bytes, at: 6) == 0,
              uint16(bytes, at: 8) == 0
        else {
            return nil
        }

        // First QNAME starts right at byte 12 — there are no earlier labels to point to,
        // so any compression pointer in QNAME is malformed/hostile.
        guard let (name, nextOffset) = readDomainName(
            bytes: bytes,
            startOffset: headerSize,
            allowCompression: false
        ) else {
            return nil
        }
        guard nextOffset + 4 <= bytes.count else { return nil }

        let qClass = uint16(bytes, at: nextOffset + 2)

        // Only filter standard IN class (1) queries.
        guard qClass == 1 else { return nil }

        let questionEnd = nextOffset + 4
        return DNSQuestion(
            transactionID: uint16(bytes, at: 0),
            flags: flags,
            domain: name.lowercased(),
            recordType: DNSRecordType(rawValue: uint16(bytes, at: nextOffset)),
            recordClass: qClass,
            questionEndOffset: questionEnd,
            ednsPayloadSize: parseEDNSPayloadSize(
                bytes: bytes,
                startOffset: questionEnd,
                arCount: Int(uint16(bytes, at: 10))
            )
        )
    }

    /// Validates that a raw upstream DNS reply matches the transaction ID and is a response (`QR=1`).
    public static func validateUpstreamResponse(_ response: Data, for question: DNSQuestion) -> Bool {
        guard response.count >= headerSize else { return false }
        let header = [UInt8](response.prefix(3))
        return uint16(header, at: 0) == question.transactionID && (header[2] & 0x80) != 0
    }

    /// The result code of a reply that `validateUpstreamResponse` accepted.
    static func responseCode(of response: Data) -> UInt8 { response[response.startIndex + 3] & 0x0F }

    static let serverFailure: UInt8 = 2
    /// "Not implemented" and "refused": the server does not want to answer, whatever the name is.
    static let refusals: Set<UInt8> = [4, 5]

    // The answers below are written on the device, without asking anyone. Those without a record carry a synthetic SOA
    // (RFC 2308), so that `mDNSResponder` caches the negative result for as long. All echo an EDNS0 OPT RR if the client
    // sent one.

    /// Answers an A or AAAA query with the given addresses, and any other type with "no such record".
    public static func makeAddressResponse(for queryPacket: Data, question: DNSQuestion, addresses: [String]) -> Data {
        let ttl: UInt32 = 300
        let records = addresses.compactMap { address -> [UInt8]? in
            let rdata = switch question.recordType {
            case .a: IPv4Address(address)?.rawValue
            case .aaaa: IPv6Address(address)?.rawValue
            default: nil as Data?
            }
            return rdata.map { makeRecord(type: question.recordType, rdata: [UInt8]($0), ttl: ttl) }
        }
        return makeResponse(for: queryPacket, question, answers: records, negativeTTL: records.isEmpty ? ttl : nil)
    }

    /// Answers for a blocked name.
    public static func makeSinkholeResponse(for queryPacket: Data, question: DNSQuestion, mode: DNSSinkholeMode) -> Data {
        let ttl: UInt32 = 60
        switch mode {
        case .nxdomain:
            return makeResponse(for: queryPacket, question, rcode: 3, negativeTTL: ttl)
        case .refused:
            return makeResponse(for: queryPacket, question, rcode: 5)
        case .nullIP:
            let addressLength: Int
            switch question.recordType {
            case .a: addressLength = 4
            case .aaaa: addressLength = 16
            default: return makeResponse(for: queryPacket, question, negativeTTL: ttl)
            }
            let zeros = [UInt8](repeating: 0, count: addressLength)
            return makeResponse(
                for: queryPacket,
                question,
                answers: [makeRecord(type: question.recordType, rdata: zeros, ttl: ttl)]
            )
        }
    }

    public static func makeServFailResponse(for queryPacket: Data, question: DNSQuestion) -> Data {
        makeResponse(for: queryPacket, question, rcode: 2)
    }

    private static func makeResponse(
        for queryPacket: Data,
        _ question: DNSQuestion,
        rcode: UInt16 = 0,
        answers: [[UInt8]] = [],
        negativeTTL: UInt32? = nil
    ) -> Data {
        makeMessage(
            id: question.transactionID,
            flags: 0x8080 | (question.flags & 0x0100) | rcode, // QR=1 and RA=1, RD as in the query
            question: questionBytes(from: queryPacket, question: question),
            answers: answers,
            authority: negativeTTL.map { [makeSyntheticSOA(ttl: $0)] } ?? [],
            additional: question.ednsPayloadSize == nil ? [] : [makeEDNS0OptRecord()]
        )
    }

    /// Truncates an oversized UDP DNS response cleanly by setting `TC=1` (RFC 1035 / RFC 2181)
    /// while preserving txID, RD, RA, RCODE, and the question section so clients retry over TCP.
    static func truncateResponse(
        _ response: Data,
        for queryPacket: Data,
        question: DNSQuestion,
        maxPayloadSize: Int
    ) -> Data {
        guard response.count > maxPayloadSize else { return response }
        let questionSlice = questionBytes(from: queryPacket, question: question)
        let originalFlags: UInt16
        if response.count >= 4 {
            originalFlags = uint16([UInt8](response.prefix(4)), at: 2)
        } else {
            originalFlags = 0x8000 | (question.flags & 0x0100) | 0x0080
        }
        // Set QR=1 (0x8000) and TC=1 (0x0200), preserve RD/RA/RCODE
        let truncatedFlags: UInt16 = (originalFlags & 0x818F) | 0x8200
        let echoesEDNS = question.ednsPayloadSize != nil && headerSize + questionSlice.count + 11 <= maxPayloadSize
        return makeMessage(
            id: question.transactionID,
            flags: truncatedFlags,
            question: questionSlice,
            additional: echoesEDNS ? [makeEDNS0OptRecord()] : []
        )
    }

    /// Makes a reply fit the size the client accepts over UDP.
    ///
    /// Whole records are dropped from the end, starting with the extras that the encrypted resolver added
    /// for padding. If answers have to go, the reply says so (`TC=1`) and the client asks again over TCP.
    /// Where that is impossible, address lookups get the addresses that fit.
    public static func fitUDPResponse(
        _ response: Data,
        for queryPacket: Data,
        question: DNSQuestion,
        maxPayloadSize: Int,
        canRetryOverTCP: Bool
    ) -> Data {
        guard response.count > maxPayloadSize else { return response }
        let bytes = [UInt8](response)
        let optBytes = question.ednsPayloadSize != nil ? makeEDNS0OptRecord() : []
        func count(at offset: Int) -> Int { Int(uint16(bytes, at: offset)) }

        guard bytes.count >= headerSize, count(at: 4) == 1,
              let nameEnd = endOfName(in: bytes, from: headerSize)
        else {
            return truncateResponse(response, for: queryPacket, question: question, maxPayloadSize: maxPayloadSize)
        }
        var end = nameEnd + 4
        var kept = [0, 0]
        var hasRequestedAnswer = false
        sections: for section in 0...1 {
            for _ in 0..<count(at: 6 + section * 2) {
                guard let nameEnd = endOfName(in: bytes, from: end), nameEnd + 10 <= bytes.count else { break sections }
                let recordEnd = nameEnd + 10 + count(at: nameEnd + 8)
                guard recordEnd <= bytes.count, recordEnd + optBytes.count <= maxPayloadSize else { break sections }
                end = recordEnd
                kept[section] += 1
                if count(at: nameEnd) == Int(question.recordType.rawValue) { hasRequestedAnswer = true }
            }
        }

        let isAddressLookup = question.recordType == .a || question.recordType == .aaaa
        guard kept[0] == count(at: 6) || (!canRetryOverTCP && isAddressLookup && hasRequestedAnswer),
              end + optBytes.count <= maxPayloadSize
        else {
            return truncateResponse(response, for: queryPacket, question: question, maxPayloadSize: maxPayloadSize)
        }
        var out = Array(bytes[..<6])
        appendUInt16(UInt16(kept[0]), to: &out)
        appendUInt16(UInt16(kept[1]), to: &out)
        appendUInt16(optBytes.isEmpty ? 0 : 1, to: &out)
        out.append(contentsOf: bytes[headerSize..<end])
        out.append(contentsOf: optBytes)
        return Data(out)
    }

    /// Offset just after the domain name at `start`, which may end in a compression pointer.
    private static func endOfName(in bytes: [UInt8], from start: Int) -> Int? {
        var offset = start
        while offset < bytes.count {
            let length = Int(bytes[offset])
            if length == 0 { return offset + 1 }
            if length & 0xC0 == 0xC0 { return offset + 2 <= bytes.count ? offset + 2 : nil }
            guard length <= maxLabelLength else { return nil }
            offset += 1 + length
        }
        return nil
    }

    /// Pads an outgoing DNS query to a multiple of 128 bytes (RFC 8467)
    /// using an EDNS0 Padding option (code 12) to reduce traffic-analysis leakage over DoH.
    /// Returns the original packet unchanged if it already has additional records or is malformed.
    public static func padQueryForDoH(_ queryPacket: Data) -> Data {
        guard queryPacket.count >= headerSize else { return queryPacket }
        var bytes = [UInt8](queryPacket)
        guard uint16(bytes, at: 10) == 0 else { return queryPacket }
        bytes[11] = 1 // ARCOUNT

        // OPT RR header = 11 bytes, Padding option header = 4 bytes -> 15 bytes overhead.
        let blockSize = 128
        let padding = (blockSize - (bytes.count + 15) % blockSize) % blockSize
        bytes += makeEDNS0OptRecord(optionsLength: UInt16(4 + padding))
        appendUInt16(12, to: &bytes)
        appendUInt16(UInt16(padding), to: &bytes)
        bytes += [UInt8](repeating: 0, count: padding)
        return Data(bytes)
    }

    /// Builds a minimal RFC 1035 query packet (useful for tests & health probes).
    /// Labels longer than 63 bytes or total names longer than 255 wire bytes are rejected safely.
    public static func makeQueryPacket(
        domain: String,
        recordType: DNSRecordType = .a,
        transactionID: UInt16 = 0x1234,
        ednsPayloadSize: UInt16? = nil
    ) -> Data {
        makeMessage(
            id: transactionID,
            flags: 0x0100, // Standard query, RD=1
            question: makeQuestion(domain: domain, recordType: recordType, recordClass: 1),
            additional: ednsPayloadSize.map { [makeEDNS0OptRecord(udpPayloadSize: $0)] } ?? []
        )
    }

    // MARK: - Private Helpers

    /// The question as it was asked, letter case included: some clients vary it and check that the answer has the same (0x20).
    private static func questionBytes(from queryPacket: Data, question: DNSQuestion) -> [UInt8] {
        if queryPacket.count >= question.questionEndOffset, question.questionEndOffset > headerSize {
            return Array(queryPacket.prefix(question.questionEndOffset).dropFirst(headerSize))
        }
        return makeQuestion(domain: question.domain, recordType: question.recordType, recordClass: question.recordClass)
    }

    private static func makeQuestion(domain: String, recordType: DNSRecordType, recordClass: UInt16) -> [UInt8] {
        var out = encodeDomainName(domain)
        appendUInt16(recordType.rawValue, to: &out)
        appendUInt16(recordClass, to: &out)
        return out
    }

    /// A message with one question and the given records.
    private static func makeMessage(
        id: UInt16,
        flags: UInt16,
        question: [UInt8],
        answers: [[UInt8]] = [],
        authority: [[UInt8]] = [],
        additional: [[UInt8]] = []
    ) -> Data {
        var out: [UInt8] = []
        for field in [id, flags, 1, UInt16(answers.count), UInt16(authority.count), UInt16(additional.count)] {
            appendUInt16(field, to: &out)
        }
        out += question
        for records in [answers, authority, additional] { out += records.joined() }
        return Data(out)
    }

    private static func encodeDomainName(_ domain: String) -> [UInt8] {
        let normalized = DNSDomainListCodec.normalizeDomain(domain)
        guard !normalized.isEmpty else { return [0] }
        var out: [UInt8] = []
        var wireLength = 0
        for rawLabel in normalized.split(separator: ".", omittingEmptySubsequences: false) {
            let utf8 = Array(rawLabel.utf8)
            guard !utf8.isEmpty, utf8.count <= maxLabelLength else {
                // Reject invalid label rather than silently dropping it and shifting domain semantics
                return [0]
            }
            wireLength += 1 + utf8.count
            guard wireLength + 1 <= maxDomainWireLength else {
                return [0]
            }
            out.append(UInt8(utf8.count))
            out.append(contentsOf: utf8)
        }
        out.append(0)
        return out
    }

    /// A record about the name that was asked for.
    private static func makeRecord(type: DNSRecordType, rdata: [UInt8], ttl: UInt32) -> [UInt8] {
        var out: [UInt8] = [0xC0, 0x0C] // Compression pointer to offset 12 (the question QNAME)
        appendUInt16(type.rawValue, to: &out)
        appendUInt16(1, to: &out) // CLASS IN
        appendUInt32(ttl, to: &out)
        appendUInt16(UInt16(rdata.count), to: &out)
        return out + rdata
    }

    /// Builds a minimal RFC 2308 negative-caching SOA RR in the Authority section pointing to the QNAME.
    /// `mDNSResponder` uses `min(SOA TTL, MINIMUM)` to cache `NXDOMAIN` and `NODATA` responses.
    private static func makeSyntheticSOA(ttl: UInt32) -> [UInt8] {
        var rdata = encodeDomainName("aspis.invalid") + encodeDomainName("sinkhole.aspis.invalid") // MNAME, RNAME
        appendUInt32(1, to: &rdata)      // SERIAL
        appendUInt32(3_600, to: &rdata)  // REFRESH
        appendUInt32(600, to: &rdata)    // RETRY
        appendUInt32(86_400, to: &rdata) // EXPIRE
        appendUInt32(ttl, to: &rdata)    // MINIMUM (negative cache TTL)
        return makeRecord(type: .soa, rdata: rdata, ttl: ttl)
    }

    /// - Parameter optionsLength: Bytes of the options, which the caller adds after the record.
    private static func makeEDNS0OptRecord(
        udpPayloadSize: UInt16 = defaultEDNSPayloadSize,
        optionsLength: UInt16 = 0
    ) -> [UInt8] {
        var out: [UInt8] = [0] // Root domain
        appendUInt16(DNSRecordType.opt.rawValue, to: &out)
        appendUInt16(udpPayloadSize, to: &out)
        appendUInt32(0, to: &out) // Extended RCODE=0, Version=0, Flags=0
        appendUInt16(optionsLength, to: &out)
        return out
    }

    /// The UDP payload size in the OPT record, if there is one (RFC 6891).
    private static func parseEDNSPayloadSize(bytes: [UInt8], startOffset: Int, arCount: Int) -> UInt16? {
        guard arCount > 0, arCount <= 16 else { return nil }
        var offset = startOffset
        for _ in 0..<arCount {
            guard offset < bytes.count else { return nil }
            guard let (_, afterName) = readDomainName(
                bytes: bytes,
                startOffset: offset,
                allowCompression: true
            ) else {
                return nil
            }
            guard afterName + 10 <= bytes.count else { return nil }
            let nextRecord = afterName + 10 + Int(uint16(bytes, at: afterName + 8))
            guard nextRecord <= bytes.count else { return nil }

            if DNSRecordType(rawValue: uint16(bytes, at: afterName)) == .opt {
                return min(max(uint16(bytes, at: afterName + 2), 512), 4096)
            }
            offset = nextRecord
        }
        return nil
    }

    private static func readDomainName(
        bytes: [UInt8],
        startOffset: Int,
        allowCompression: Bool
    ) -> (String, Int)? {
        var labels: [String] = []
        var offset = startOffset
        var endOffset: Int?
        var jumps = 0
        var totalLength = 0

        while offset < bytes.count {
            let len = bytes[offset]
            if len == 0 {
                // Include the final 0x00 root octet in RFC 1035 255-byte wire length cap
                guard totalLength + 1 <= maxDomainWireLength else { return nil }
                if endOffset == nil {
                    endOffset = offset + 1
                }
                break
            }
            // Compression pointer (top two bits = 11)
            if (len & 0xC0) == 0xC0 {
                guard allowCompression else { return nil }
                guard offset + 1 < bytes.count else { return nil }
                jumps += 1
                guard jumps <= maxCompressionJumps else { return nil }
                if endOffset == nil {
                    endOffset = offset + 2
                }
                let ptr = (Int(len & 0x3F) << 8) | Int(bytes[offset + 1])
                // RFC 1035 strictly requires backward pointers outside the 12-byte header
                guard ptr >= headerSize, ptr < offset else { return nil }
                offset = ptr
                continue
            }
            // Reject reserved label types
            guard (len & 0xC0) == 0 else { return nil }
            let labelLen = Int(len)
            offset += 1
            guard offset + labelLen <= bytes.count else { return nil }
            totalLength += labelLen + 1
            // Reserve at least 1 byte for the trailing root 0x00 terminator
            guard totalLength + 1 <= maxDomainWireLength else { return nil }

            let slice = bytes[offset..<(offset + labelLen)]
            guard let label = String(bytes: slice, encoding: .ascii) else { return nil }
            labels.append(label)
            offset += labelLen
        }

        guard let finalEnd = endOffset else { return nil }
        return (labels.joined(separator: "."), finalEnd)
    }

    private static func uint16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    private static func appendUInt16(_ value: UInt16, to bytes: inout [UInt8]) {
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8(value & 0xFF))
    }

    private static func appendUInt32(_ value: UInt32, to bytes: inout [UInt8]) {
        appendUInt16(UInt16(value >> 16), to: &bytes)
        appendUInt16(UInt16(value & 0xFFFF), to: &bytes)
    }
}
