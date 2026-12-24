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

    static func isUsable(_ server: String) -> Bool {
        !server.isEmpty && server != DNSShieldSettings.virtualDNSAddress
    }

    /// Whether `server` is a private address reached through a VPN. Such a server may know names that
    /// no public resolver does, so queries sent to it must stay with it.
    public static func isVPNServer(_ server: String) -> Bool {
        guard isPrivateAddress(server), let interface = interfaceName(towards: server) else { return false }
        return ["utun", "ipsec", "ppp", "tun", "tap"].contains { interface.hasPrefix($0) }
    }

    static func isPrivateAddress(_ address: String) -> Bool {
        if let v4 = IPv4Address(address) {
            let b = [UInt8](v4.rawValue)
            return b[0] == 10
                || (b[0] == 172 && (16...31).contains(b[1]))
                || (b[0] == 192 && b[1] == 168)
                || (b[0] == 100 && (64...127).contains(b[1]))
        }
        if let v6 = IPv6Address(address) {
            return v6.rawValue[v6.rawValue.startIndex] & 0xFE == 0xFC
        }
        return false
    }

    /// Name of the interface the system would use to reach `address`. Nothing is sent.
    static func interfaceName(towards address: String) -> String? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        hints.ai_socktype = SOCK_DGRAM
        var info: UnsafeMutablePointer<addrinfo>?
        // An IPv4 address may carry the name of an interface, which `getaddrinfo` refuses.
        let bare = String(address.prefix { $0 != "%" })
        let address = IPv4Address(bare) != nil ? bare : address
        guard getaddrinfo(address, "53", &hints, &info) == 0, let target = info else { return nil }
        defer { freeaddrinfo(info) }

        let fd = socket(target.pointee.ai_family, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard connect(fd, target.pointee.ai_addr, target.pointee.ai_addrlen) == 0 else { return nil }

        var local = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let named = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0, let localAddress = withUnsafePointer(to: &local, { text(of: UnsafeRawPointer($0)) }) else {
            return nil
        }

        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var current = list
        while let interface = current {
            if let candidate = interface.pointee.ifa_addr, text(of: UnsafeRawPointer(candidate)) == localAddress {
                return String(cString: interface.pointee.ifa_name)
            }
            current = interface.pointee.ifa_next
        }
        return nil
    }

    private static func text(of address: UnsafeRawPointer) -> String? {
        let family = Int32(address.assumingMemoryBound(to: sockaddr.self).pointee.sa_family)
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let result: UnsafePointer<CChar>?
        switch family {
        case AF_INET:
            var v4 = address.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
            result = inet_ntop(family, &v4, &buffer, socklen_t(buffer.count))
        case AF_INET6:
            var v6 = address.assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
            result = inet_ntop(family, &v6, &buffer, socklen_t(buffer.count))
        default:
            return nil
        }
        return result.map { String(cString: $0) }
    }
}
