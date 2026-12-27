// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Darwin
import Foundation
import Network

/// Whether another VPN is on, judged by the addresses of this device's tunnels: an app gets no list of other VPNs. The system has
/// tunnels of its own, such as the one to a Mac with Xcode, but those have only IPv6 addresses, so an IPv4 address tells them apart.
public enum OtherVPN {
    public static func isOn() -> Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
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
        return isOn(tunnelAddresses: addresses)
    }

    static func isOn(tunnelAddresses: [String]) -> Bool {
        tunnelAddresses.contains { IPv4Address($0) != nil && $0 != DNSShieldSettings.virtualTunnelLocalAddress }
    }
}
