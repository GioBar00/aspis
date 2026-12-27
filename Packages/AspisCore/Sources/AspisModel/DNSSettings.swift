// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// RFC 1035 DNS record type identifiers commonly seen in Apple platform queries.
public enum DNSRecordType: Equatable, Sendable, Hashable, Codable {
    case a
    case cname
    case soa
    case ptr
    case txt
    case aaaa
    case opt
    case svcb
    case https
    case other(UInt16)

    public init(rawValue: UInt16) {
        switch rawValue {
        case 1: self = .a
        case 5: self = .cname
        case 6: self = .soa
        case 12: self = .ptr
        case 16: self = .txt
        case 28: self = .aaaa
        case 41: self = .opt
        case 64: self = .svcb
        case 65: self = .https
        default: self = .other(rawValue)
        }
    }

    public var rawValue: UInt16 {
        switch self {
        case .a: 1
        case .cname: 5
        case .soa: 6
        case .ptr: 12
        case .txt: 16
        case .aaaa: 28
        case .opt: 41
        case .svcb: 64
        case .https: 65
        case .other(let v): v
        }
    }

    public var label: String {
        switch self {
        case .a: "A"
        case .cname: "CNAME"
        case .soa: "SOA"
        case .ptr: "PTR"
        case .txt: "TXT"
        case .aaaa: "AAAA"
        case .opt: "OPT"
        case .svcb: "SVCB"
        case .https: "HTTPS"
        case .other(let v): "TYPE\(v)"
        }
    }
}

/// Active Layer 3 NetworkExtension transport mechanism.
public enum DNSProtectionTransport: String, Codable, Equatable, Sendable {
    /// macOS `NEDNSProxyProvider` System Extension (native TCP/UDP/IPv6, works beside a VPN).
    case dnsProxySystemExtension
    /// iOS/iPadOS `NEPacketTunnelProvider` DNS-only split tunnel (`198.18.0.53/32`).
    case packetTunnelSplitDNS

    public static var platformDefault: DNSProtectionTransport {
        #if os(macOS)
        return .dnsProxySystemExtension
        #else
        return .packetTunnelSplitDNS
        #endif
    }
}

/// How Aspis responds locally to blocked DNS queries.
public enum DNSSinkholeMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case nullIP
    case nxdomain
    case refused

    public var id: String { rawValue }
}

/// Encrypted DNS-over-HTTPS (RFC 8484) upstream resolver presets for non-blocked queries.
public enum DNSUpstreamPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case cloudflareDoH
    case quad9DoH
    case customDoH

    public var id: String { rawValue }

    /// The same service at several addresses. They are IP literals, so reaching them needs no DNS
    /// lookup; the certificates of both services cover these addresses.
    public var endpoint: DNSUpstreamEndpoint? {
        switch self {
        case .quad9DoH:
            DNSUpstreamEndpoint(name: "Quad9", addresses: ["9.9.9.9", "149.112.112.112", "[2620:fe::fe]", "[2620:fe::9]"])
        case .cloudflareDoH:
            DNSUpstreamEndpoint(
                name: "Cloudflare",
                addresses: ["1.1.1.1", "1.0.0.1", "[2606:4700:4700::1111]", "[2606:4700:4700::1001]"]
            )
        case .customDoH:
            nil
        }
    }
}

/// An RFC 8484 DNS-over-HTTPS service and the URLs it can be reached at.
public struct DNSUpstreamEndpoint: Equatable, Sendable {
    public let name: String
    public let urls: [URL]

    public init(name: String, urls: [URL]) {
        self.name = name
        self.urls = urls
    }

    init(name: String, addresses: [String]) {
        self.init(name: name, urls: addresses.compactMap { URL(string: "https://\($0)/dns-query") })
    }
}

/// User-configurable settings for Layer 3 Local NetworkExtension DNS Shield (`Personal` flavor).
public struct DNSShieldSettings: Codable, Equatable, Sendable {
    /// Virtual RFC 2544 benchmark IPv4 address captured by the iOS DNS-only split tunnel.
    /// Never collides with LAN (`192.168.0.0/16`, `10.0.0.0/8`) or the addresses many VPNs use (`100.64.0.0/10`).
    public static let virtualDNSAddress = "198.18.0.53"
    public static let virtualTunnelLocalAddress = "198.18.0.2"
    public static let virtualTunnelRemoteAddress = "198.18.0.1"

    public var isEnabled: Bool
    public var upstreamPreset: DNSUpstreamPreset
    public var customDoHURLString: String
    public var customDoHBootstrapIP: String
    public var allowFallbackToSecondaryDoH: Bool
    public var sinkholeMode: DNSSinkholeMode
    public var enableInMemoryQueryLog: Bool
    public var customBlockedDomains: [String]
    public var customAllowedDomains: [String]
    /// Use the network's own, unencrypted DNS while no encrypted resolver can be reached.
    public var useNetworkDNSWhenBlocked: Bool
    /// Domains that only the network's own DNS knows, such as a company or home domain.
    public var networkDNSDomains: [String]

    public init(
        isEnabled: Bool = false,
        upstreamPreset: DNSUpstreamPreset = Self.defaultPreset,
        customDoHURLString: String = "",
        customDoHBootstrapIP: String = "",
        allowFallbackToSecondaryDoH: Bool = true,
        sinkholeMode: DNSSinkholeMode = .nullIP,
        enableInMemoryQueryLog: Bool = true,
        customBlockedDomains: [String] = [],
        customAllowedDomains: [String] = [],
        useNetworkDNSWhenBlocked: Bool = true,
        networkDNSDomains: [String] = []
    ) {
        self.isEnabled = isEnabled
        self.upstreamPreset = upstreamPreset
        self.customDoHURLString = customDoHURLString
        self.customDoHBootstrapIP = customDoHBootstrapIP
        self.allowFallbackToSecondaryDoH = allowFallbackToSecondaryDoH
        self.sinkholeMode = sinkholeMode
        self.enableInMemoryQueryLog = enableInMemoryQueryLog
        self.customBlockedDomains = customBlockedDomains
        self.customAllowedDomains = customAllowedDomains
        self.useNetworkDNSWhenBlocked = useNetworkDNSWhenBlocked
        self.networkDNSDomains = networkDNSDomains
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        // Mullvad shut its public resolver down in 2026; whoever had chosen it moves to the default.
        let storedPreset = try c.decodeIfPresent(String.self, forKey: .upstreamPreset)
        self.upstreamPreset = try storedPreset == "mullvadDoH"
            ? Self.defaultPreset
            : c.decodeIfPresent(DNSUpstreamPreset.self, forKey: .upstreamPreset) ?? Self.defaultPreset
        self.customDoHURLString = try c.decodeIfPresent(String.self, forKey: .customDoHURLString) ?? ""
        self.customDoHBootstrapIP = try c.decodeIfPresent(String.self, forKey: .customDoHBootstrapIP) ?? ""
        self.allowFallbackToSecondaryDoH = try c.decodeIfPresent(Bool.self, forKey: .allowFallbackToSecondaryDoH) ?? true
        self.sinkholeMode = try c.decodeIfPresent(DNSSinkholeMode.self, forKey: .sinkholeMode) ?? .nullIP
        self.enableInMemoryQueryLog = try c.decodeIfPresent(Bool.self, forKey: .enableInMemoryQueryLog) ?? true
        self.customBlockedDomains = try c.decodeIfPresent([String].self, forKey: .customBlockedDomains) ?? []
        self.customAllowedDomains = try c.decodeIfPresent([String].self, forKey: .customAllowedDomains) ?? []
        self.useNetworkDNSWhenBlocked = try c.decodeIfPresent(Bool.self, forKey: .useNetworkDNSWhenBlocked) ?? true
        self.networkDNSDomains = try c.decodeIfPresent([String].self, forKey: .networkDNSDomains) ?? []
    }

    /// The custom resolver, if it is selected and its URL is usable.
    private var customURL: URL? {
        guard upstreamPreset == .customDoH,
              let url = URL(string: customDoHURLString.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }

    public var primaryEndpoint: DNSUpstreamEndpoint {
        if let customURL {
            return DNSUpstreamEndpoint(name: customURL.host ?? "", urls: [customURL])
        }
        return upstreamPreset.endpoint ?? Self.defaultEndpoint
    }

    /// Takes over while the chosen resolver does not answer.
    public var fallbackEndpoint: DNSUpstreamEndpoint? {
        guard allowFallbackToSecondaryDoH else { return nil }
        return primaryEndpoint == Self.defaultEndpoint ? DNSUpstreamPreset.quad9DoH.endpoint : Self.defaultEndpoint
    }

    /// Host name of the custom resolver. The shield has to answer lookups for it without using it.
    public var customUpstreamHost: String? {
        customURL?.host
    }

    /// Addresses the user entered for the custom resolver.
    public var customUpstreamAddresses: [String] {
        customDoHBootstrapIP.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
    }

    /// Whoever already uses Aspis keeps the service that is stored.
    public static let defaultPreset = DNSUpstreamPreset.cloudflareDoH
    public static let defaultEndpoint = defaultPreset.endpoint!
}

/// Ephemeral in-memory DNS query record (never persisted to disk).
public struct DNSQueryLogEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Action: String, Codable, Sendable {
        case blocked
        case allowed
        case bypass
        /// Allowed, but answered by the network's own DNS because encrypted DNS was unreachable.
        case networkDNS
        case upstreamError
    }

    public let id: UUID
    public let timestamp: Date
    public let domain: String
    public let recordType: String
    public let action: Action
    public let latencyMs: Int

    public init(
        id: UUID = UUID(),
        timestamp: Date = .now,
        domain: String,
        recordType: String,
        action: Action,
        latencyMs: Int
    ) {
        self.id = id
        self.timestamp = timestamp
        self.domain = domain
        self.recordType = recordType
        self.action = action
        self.latencyMs = latencyMs
    }
}

/// The lookups of one name that ended the same way. An app usually asks for several record types at once.
public struct DNSLookup: Equatable, Sendable, Identifiable {
    public let domain: String
    public let action: DNSQueryLogEntry.Action
    public let lastSeen: Date
    public let latencyMs: Int
    public private(set) var count = 1
    public private(set) var recordTypes: [String]

    public var id: String { "\(action.rawValue) \(domain)" }

    /// Expects and returns the newest first.
    public static func grouped(_ entries: [DNSQueryLogEntry]) -> [DNSLookup] {
        var lookups: [DNSLookup] = []
        var positions: [String: Int] = [:]
        for entry in entries {
            let lookup = DNSLookup(
                domain: entry.domain, action: entry.action, lastSeen: entry.timestamp, latencyMs: entry.latencyMs,
                recordTypes: [entry.recordType]
            )
            if let position = positions[lookup.id] {
                lookups[position].count += 1
                if !lookups[position].recordTypes.contains(entry.recordType) {
                    lookups[position].recordTypes.append(entry.recordType)
                }
            } else {
                positions[lookup.id] = lookups.count
                lookups.append(lookup)
            }
        }
        return lookups
    }
}

/// How the shield currently gets its answers.
public enum DNSUpstreamState: String, Codable, Equatable, Sendable {
    case chosenResolver
    case backupResolver
    /// A VPN's own DNS server, which is the only one that knows the names behind that VPN.
    case vpnDNS
    /// Unencrypted, because no encrypted resolver can be reached.
    case networkDNS
    case unreachable
}

/// Live in-memory snapshot returned from the running DNS NetworkExtension via IPC/XPC.
public struct DNSShieldSnapshot: Codable, Equatable, Sendable {
    public let startedAt: Date
    public let totalQueries: Int
    public let blockedQueries: Int
    public let activeDomainCount: Int
    public let upstreamName: String
    public let blocklistSHA256: String
    public let recentEntries: [DNSQueryLogEntry]
    public let transport: DNSProtectionTransport
    public let upstreamState: DNSUpstreamState

    public init(
        startedAt: Date,
        totalQueries: Int,
        blockedQueries: Int,
        activeDomainCount: Int,
        upstreamName: String,
        blocklistSHA256: String,
        recentEntries: [DNSQueryLogEntry],
        transport: DNSProtectionTransport = .platformDefault,
        upstreamState: DNSUpstreamState = .chosenResolver
    ) {
        self.startedAt = startedAt
        self.totalQueries = totalQueries
        self.blockedQueries = blockedQueries
        self.activeDomainCount = activeDomainCount
        self.upstreamName = upstreamName
        self.blocklistSHA256 = blocklistSHA256
        self.recentEntries = recentEntries
        self.transport = transport
        self.upstreamState = upstreamState
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.startedAt = try c.decode(Date.self, forKey: .startedAt)
        self.totalQueries = try c.decode(Int.self, forKey: .totalQueries)
        self.blockedQueries = try c.decode(Int.self, forKey: .blockedQueries)
        self.activeDomainCount = try c.decode(Int.self, forKey: .activeDomainCount)
        self.upstreamName = try c.decode(String.self, forKey: .upstreamName)
        self.blocklistSHA256 = try c.decode(String.self, forKey: .blocklistSHA256)
        self.recentEntries = try c.decode([DNSQueryLogEntry].self, forKey: .recentEntries)
        self.transport = try c.decodeIfPresent(DNSProtectionTransport.self, forKey: .transport) ?? .platformDefault
        self.upstreamState = try c.decodeIfPresent(DNSUpstreamState.self, forKey: .upstreamState) ?? .chosenResolver
    }
}

/// IPC command sent from the Aspis app to the running DNS NetworkExtension.
public enum DNSTunnelIPCRequest: String, Codable, Sendable {
    case getSnapshot
    case reloadRules
    case clearLog
}

/// Pure Foundation serializer/parser for both newline-delimited (`dns-blocklist.txt`) and
/// zero-copy `mmap`-searchable binary (`dns-blocklist.bin`) DNS domain tables.
///
/// Binary layout (v1, little-endian):
/// - `[0..<4]`   Magic `"ADNS"`
/// - `[4..<8]`   Version `UInt32(1)`
/// - `[8..<12]`  `blockedCount: UInt32`
/// - `[12..<16]` `blockedTableOffset: UInt32` (`blockedCount + 1` `UInt32` offsets into blocked blob)
/// - `[16..<20]` `blockedBlobOffset: UInt32`
/// - `[20..<24]` `allowedCount: UInt32`
/// - `[24..<28]` `allowedTableOffset: UInt32` (`allowedCount + 1` `UInt32` offsets into allowed blob)
/// - `[28..<32]` `allowedBlobOffset: UInt32`
/// - `[32..<64]` `sha256: 32 raw digest bytes`
public enum DNSDomainListCodec {
    public static let binaryMagic: [UInt8] = [0x41, 0x44, 0x4E, 0x53] // "ADNS"
    public static let binaryVersion: UInt32 = 1
    public static let binaryHeaderSize = 64

    public static func normalizeDomain(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while cleaned.hasSuffix(".") {
            cleaned.removeLast()
        }
        return cleaned
    }

    /// The set without empty names, each in the form `normalizeDomain` gives it.
    public static func normalizedSet(_ domains: some Sequence<String>) -> Set<String> {
        Set(domains.lazy.map(normalizeDomain).filter { !$0.isEmpty })
    }

    public static func serialize(_ domains: Set<String>) -> Data {
        let sorted = canonicalSortedDomains(domains)
        return Data((sorted.joined(separator: "\n") + (sorted.isEmpty ? "" : "\n")).utf8)
    }

    public static func parse(_ data: Data) -> Set<String> {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var set: Set<String> = []
        text.enumerateLines { line, _ in
            let trimmed = normalizeDomain(line)
            if !trimmed.isEmpty && !trimmed.hasPrefix("#") && !trimmed.hasPrefix("!") {
                set.insert(trimmed)
            }
        }
        return set
    }

    /// Serializes sorted blocked and filter-list allowed domain sets into a compact `mmap`-searchable binary table.
    public static func serializeBinary(blocked: Set<String>, allowed: Set<String>, sha256Bytes: [UInt8]) -> Data {
        precondition(sha256Bytes.count == 32)
        let (blockedCount, blockedTable, blockedBlob) = tableAndBlob(blocked)
        let (allowedCount, allowedTable, allowedBlob) = tableAndBlob(allowed)
        let blockedBlobOffset = binaryHeaderSize + blockedTable.count
        // Pad to 4-byte alignment before the second UInt32 offset table
        let allowedTableOffset = (blockedBlobOffset + blockedBlob.count + 3) & ~3
        let allowedBlobOffset = allowedTableOffset + allowedTable.count

        var out = Data(capacity: allowedBlobOffset + allowedBlob.count)
        out.append(contentsOf: binaryMagic)
        appendLE32(binaryVersion, to: &out)
        for value in [
            blockedCount, binaryHeaderSize, blockedBlobOffset, allowedCount, allowedTableOffset, allowedBlobOffset
        ] {
            appendLE32(UInt32(value), to: &out)
        }
        out.append(contentsOf: sha256Bytes)
        out.append(blockedTable)
        out.append(blockedBlob)
        out.append(Data(count: allowedTableOffset - out.count))
        out.append(allowedTable)
        out.append(allowedBlob)
        return out
    }

    /// The sorted domains one after another, and where each of them starts, followed by where the last one ends.
    private static func tableAndBlob(_ domains: Set<String>) -> (count: Int, table: Data, blob: Data) {
        let sorted = canonicalSortedDomains(domains)
        var table = Data(capacity: (sorted.count + 1) * 4)
        var blob = Data(capacity: sorted.count * 18)
        for domain in sorted {
            appendLE32(UInt32(blob.count), to: &table)
            blob.append(contentsOf: domain.utf8)
        }
        appendLE32(UInt32(blob.count), to: &table)
        return (sorted.count, table, blob)
    }

    private static func canonicalSortedDomains(_ domains: Set<String>) -> [String] {
        normalizedSet(domains).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    private static func appendLE32(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
