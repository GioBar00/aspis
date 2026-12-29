// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisDNS
import AspisModel
import Foundation
import Network

/// Minimal slice of `config.json` read directly by the DNS NetworkExtension without linking
/// `AspisCore` inside the 50 MB NE process.
public struct DNSShieldConfigSlice: Codable, Sendable {
    public let allowlistedDomains: [String]
    let pauseEnds: [String: Date]
    public let dnsShieldSettings: DNSShieldSettings

    public init(allowlistedDomains: [String] = [], dnsShieldSettings: DNSShieldSettings = DNSShieldSettings()) {
        self.allowlistedDomains = allowlistedDomains
        pauseEnds = [:]
        self.dnsShieldSettings = dnsShieldSettings
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        allowlistedDomains = try c.decodeIfPresent([String].self, forKey: .allowlistedDomains) ?? []
        // The app takes a pause out when it is over, and tells the extensions.
        pauseEnds = try c.decodeIfPresent([String: Date].self, forKey: .pauseEnds) ?? [:]
        dnsShieldSettings = try c.decodeIfPresent(DNSShieldSettings.self, forKey: .dnsShieldSettings) ?? DNSShieldSettings()
    }
}

/// What the DNS extensions filter with: the compiled blocklist and the user's settings.
package struct DNSRules: Sendable {
    enum Blocklist: Sendable {
        case table(DNSBinaryBlocklistTable)
        case domains(Set<String>)
    }

    enum LoadError: Error {
        case unreadableBlocklist
    }

    package var config = DNSShieldConfigSlice()
    var blocklist = Blocklist.domains([])

    init() {}

    /// Reads the files the app wrote. Missing files mean defaults. Files that exist but cannot be read,
    /// as before the first unlock after a restart, are an error: filtering with nothing would look fine.
    package init(configURL: URL, binaryURL: URL, legacyTextURL: URL? = nil) throws {
        let files = FileManager.default
        if files.fileExists(atPath: configURL.path) {
            config = try Self.decodeConfig(Data(contentsOf: configURL))
        }
        if files.fileExists(atPath: binaryURL.path) {
            guard let table = DNSBinaryBlocklistTable.loadMapped(from: binaryURL) else {
                throw LoadError.unreadableBlocklist
            }
            blocklist = .table(table)
        } else if let legacyTextURL, files.fileExists(atPath: legacyTextURL.path) {
            blocklist = .domains(DNSDomainListCodec.parse(try Data(contentsOf: legacyTextURL)))
        }
    }

    static func decodeConfig(_ data: Data) throws -> DNSShieldConfigSlice {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DNSShieldConfigSlice.self, from: data)
    }

    func makeMatcher() -> DNSBlocklistMatcher {
        let settings = config.dnsShieldSettings
        let blocked = Set(settings.customBlockedDomains)
        let allowed = Set(config.allowlistedDomains + config.pauseEnds.keys + settings.customAllowedDomains)
        let protected = Set([settings.customUpstreamHost].compactMap(\.self))
        return switch blocklist {
        case .table(let table):
            DNSBlocklistMatcher(
                binaryTable: table,
                overlayBlocked: blocked,
                overlayAllowed: allowed,
                extraProtectedHosts: protected
            )
        case .domains(let domains):
            DNSBlocklistMatcher(
                blockedDomains: domains.union(blocked),
                allowedDomains: allowed,
                extraProtectedHosts: protected
            )
        }
    }
}

extension DNSResolverPipeline {
    /// Switches to `rules` in one step, so that no query is ever checked against an empty list.
    package func apply(_ rules: DNSRules) {
        reload(matcher: rules.makeMatcher(), settings: rules.config.dnsShieldSettings)
    }

    /// The snapshot as the app reads it.
    package func encodedSnapshot() -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(snapshot())
    }
}

/// The parts of a network path that matter for DNS. The system reports many updates that change neither.
package struct NetworkSignature: Equatable, Sendable {
    package let isUsable: Bool
    package let interfaces: [String]
    package let gateways: [String]

    /// - Parameter ignoringTunnels: On iOS the shield's own tunnel would otherwise count as a change.
    package init(path: NWPath, ignoringTunnels: Bool) {
        isUsable = path.status == .satisfied
        interfaces = path.availableInterfaces.map(\.name).filter { !ignoringTunnels || !$0.hasPrefix("utun") }
        gateways = path.gateways.compactMap(Self.address)
    }

    init(isUsable: Bool, interfaces: [String], gateways: [String]) {
        self.isUsable = isUsable
        self.interfaces = interfaces
        self.gateways = gateways
    }

    /// What tells one network from another: how it is reached and its routers. Mobile data that comes up
    /// next to the same Wi-Fi is not another network, nor is an IPv6 router that is announced later.
    package var identity: [String] {
        let ipv4 = gateways.filter { IPv4Address($0) != nil }
        return Array(interfaces.prefix(1)) + (ipv4.isEmpty ? gateways : ipv4)
    }

    package static func address(of endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        return switch host {
        // Without the interface it came through, which is meaningless for IPv4.
        case .ipv4(let address): String("\(address)".prefix { $0 != "%" })
        case .ipv6(let address): "\(address)"
        case .name(let name, _): name
        @unknown default: nil
        }
    }
}
