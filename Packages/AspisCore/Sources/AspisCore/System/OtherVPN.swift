// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Darwin
import Foundation

/// Another VPN that is on, judged by the addresses of this device's tunnels. An app gets no list of other VPNs, and the system
/// has tunnels of its own, such as the one to a Mac with Xcode. So this finds only those with addresses that the system never
/// uses, and names one only if its addresses are nobody else's.
public enum OtherVPN: Equatable, Sendable {
    case tailscale
    case unnamed

    public static func active() -> OtherVPN? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }

        var addresses: [String] = []
        for interface in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let interface = interface?.pointee else { break }
            guard Int32(interface.ifa_flags) & (IFF_UP | IFF_RUNNING) == IFF_UP | IFF_RUNNING,
                  String(cString: interface.ifa_name).hasPrefix("utun"),
                  let address = interface.ifa_addr
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            addresses.append(String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
        }
        return from(tunnelAddresses: addresses)
    }

    /// `fd7a:115c:a1e0::/48` is Tailscale's own. `100.64.0.0/10` is used by Tailscale, NetBird, Cloudflare and others.
    static func from(tunnelAddresses: [String]) -> OtherVPN? {
        if tunnelAddresses.contains(where: { $0.hasPrefix("fd7a:115c:a1e0:") }) { return .tailscale }
        return tunnelAddresses.contains { address in
            let parts = address.split(separator: ".").compactMap { UInt8($0) }
            return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
        } ? .unnamed : nil
    }
}
