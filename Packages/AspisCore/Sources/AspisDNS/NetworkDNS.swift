// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisResolverShim
import Foundation
import Network

/// The DNS servers of the network this device is on.
public enum NetworkDNS {
    /// Servers the system uses right now. While the iOS tunnel is up that is the tunnel itself, which is
    /// left out, so read them before the tunnel starts.
    public static func systemServers() -> [String] {
        lines(from: aspis_system_dns_servers).filter(isUsable)
    }

    /// The domains this network gives its devices, such as that of a router or a company. It may give none.
    public static func searchDomains() -> [String] {
        // "local" is not asked from any server.
        lines(from: aspis_system_search_domains).map { $0.lowercased() }.filter { $0 != "local" }
    }

    private static func lines(from read: (UnsafeMutablePointer<CChar>?, Int) -> Int32) -> [String] {
        var buffer = [CChar](repeating: 0, count: 2_048)
        guard read(&buffer, buffer.count) > 0 else { return [] }
        let text = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return text.split(separator: "\n").map(String.init)
    }

    package static func isUsable(_ server: String) -> Bool {
        !server.isEmpty && server != DNSShieldSettings.virtualDNSAddress
    }
}
