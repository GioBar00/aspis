// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Foundation

/// What kind of name a query asks for, judged by the name alone.
public enum SplitDNSRoute: Equatable, Sendable {
    /// Captive portal probes and NAT64 discovery (RFC 7050). Only the network itself can answer them, and
    /// they are never blocked.
    case networkProbe
    /// Tailscale MagicDNS (`*.ts.net`, reverse lookups of `100.64.0.0/10`).
    case tailscale
    /// Names that exist only on the local network: single labels, `.lan`, private reverse zones.
    case localName
    /// Everything else.
    case publicName
}

/// Recognises the names that a public resolver cannot answer correctly.
public enum SplitDNSPolicy {
    public static let tailscaleMagicDNSAddress = "100.100.100.100"

    private static let captivePortalHosts: Set<String> = [
        "captive.apple.com",
        "connectivitycheck.gstatic.com",
        "connectivitycheck.android.com",
        "clients3.google.com",
        "detectportal.firefox.com",
        "msftconnecttest.com",
        "www.msftconnecttest.com",
        "msftncsi.com",
        "www.msftncsi.com",
        "nmcheck.gnome.org",
        "network-test.debian.org",
        "neverssl.com"
    ]

    private static let localSuffixes: [String] = [
        ".local",
        ".lan",
        ".home",
        ".home.arpa",
        ".internal",
        ".localdomain",
        ".corp",
        ".intranet",
        ".private",
        ".localhost"
    ]

    public static func route(for rawDomain: String) -> SplitDNSRoute {
        let host = DNSDomainListCodec.normalizeDomain(rawDomain)
        guard !host.isEmpty else { return .publicName }

        // 1. Tailscale MagicDNS (`*.ts.net` and `100.64.0.0/10` reverse lookups)
        if host == "ts.net" || host.hasSuffix(".ts.net") || isTailscaleReverseZone(host) {
            return .tailscale
        }

        // 2. RFC 7050 NAT64/DNS64 synthesis probe (must hit carrier/network DNS64 resolver)
        if host == "ipv4only.arpa" {
            return .networkProbe
        }

        // 3. Captive portal detection hosts (must hit local Wi-Fi DHCP DNS)
        if captivePortalHosts.contains(host) {
            return .networkProbe
        }

        // 4. Single-label hostnames (e.g., `router`, `nas`, `localhost`)
        if !host.contains(".") {
            return .localName
        }

        // 5. Private LAN / mDNS / RFC 8375 suffixes
        if localSuffixes.contains(where: host.hasSuffix) {
            return .localName
        }

        // 6. RFC 1918 / link-local / loopback / ULA reverse DNS zones
        if isPrivateReverseZone(host) {
            return .localName
        }

        return .publicName
    }

    private static func isTailscaleReverseZone(_ host: String) -> Bool {
        secondOctet(ofReverseName: host, in: 100).map((64...127).contains) ?? false // 100.64.0.0/10
    }

    /// The second octet of the address or network that a name such as `4.3.2.100.in-addr.arpa` stands for, which is 2 here.
    private static func secondOctet(ofReverseName host: String, in firstOctet: Int) -> Int? {
        guard host.hasSuffix(".\(firstOctet).in-addr.arpa") else { return nil }
        let labels = host.split(separator: ".")
        guard (4...6).contains(labels.count) else { return nil }
        return Int(labels[labels.count - 4])
    }

    private static func isPrivateReverseZone(_ host: String) -> Bool {
        if host.hasSuffix(".in-addr.arpa") {
            for zone in ["10", "127", "168.192", "254.169"]
                where host == "\(zone).in-addr.arpa" || host.hasSuffix(".\(zone).in-addr.arpa")
            {
                return true
            }
            return secondOctet(ofReverseName: host, in: 172).map((16...31).contains) ?? false // 172.16.0.0/12
        }

        if host.hasSuffix(".ip6.arpa") {
            // ULA fc00::/7 (`c.f.ip6.arpa`, `d.f.ip6.arpa`) and link-local fe80::/10 (`8/9/a/b.e.f.ip6.arpa`),
            // and loopback `::1`
            let privateV6Suffixes = [
                ".c.f.ip6.arpa",
                ".d.f.ip6.arpa",
                ".8.e.f.ip6.arpa",
                ".9.e.f.ip6.arpa",
                ".a.e.f.ip6.arpa",
                ".b.e.f.ip6.arpa",
                ".1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.ip6.arpa"
            ]
            for suffix in privateV6Suffixes where host == suffix.dropFirst() || host.hasSuffix(suffix) {
                return true
            }
        }
        return false
    }
}
