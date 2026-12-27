// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisShieldRuntime
import Foundation

/// Parsed IPv4 + UDP datagram received from `NEPacketTunnelFlow`.
public struct IPv4UDPPacket: Equatable, Sendable {
    public let sourceIP: [UInt8]      // 4 bytes
    public let destinationIP: [UInt8] // 4 bytes
    public let sourcePort: UInt16
    public let destinationPort: UInt16
    public let payload: Data
}

/// Pure Swift RFC 791 (IPv4) + RFC 768 (UDP) packet parser, MTU-safe response framer,
/// and RFC 793 TCP/53 RST responder for `NEPacketTunnelFlow`.
public enum IPv4UDPPacketCodec {
    public static let defaultMTU = 1500

    private static let ipv4ProtocolTCP: UInt8 = 6
    private static let ipv4ProtocolUDP: UInt8 = 17
    private static let minIPv4HeaderBytes = 20
    private static let udpHeaderBytes = 8
    private static let minTCPHeaderBytes = 20

    public static func parse(_ packet: Data) -> IPv4UDPPacket? {
        let bytes = [UInt8](packet)
        guard let (udpStart, end) = findSegment(in: bytes, protocol: ipv4ProtocolUDP, minLength: udpHeaderBytes) else {
            return nil
        }
        let udpLength = Int(uint16(bytes, at: udpStart + 4))
        guard udpLength >= udpHeaderBytes, udpStart + udpLength <= end else { return nil }

        return IPv4UDPPacket(
            sourceIP: Array(bytes[12..<16]),
            destinationIP: Array(bytes[16..<20]),
            sourcePort: uint16(bytes, at: udpStart),
            destinationPort: uint16(bytes, at: udpStart + 2),
            payload: Data(bytes[(udpStart + udpHeaderBytes)..<(udpStart + udpLength)])
        )
    }

    /// Where the UDP or TCP part of an unfragmented IPv4 packet starts and ends.
    private static func findSegment(
        in bytes: [UInt8],
        protocol transport: UInt8,
        minLength: Int
    ) -> (start: Int, end: Int)? {
        guard bytes.count >= minIPv4HeaderBytes + minLength, bytes[0] >> 4 == 4, bytes[9] == transport else { return nil }
        let headerLength = Int(bytes[0] & 0x0F) * 4
        let totalLength = Int(uint16(bytes, at: 2))
        guard headerLength >= minIPv4HeaderBytes, totalLength >= headerLength + minLength, totalLength <= bytes.count
        else { return nil }

        // Reject IPv4 fragments (MF bit 0x2000 or non-zero 13-bit fragment offset 0x1FFF).
        // DF bit (0x4000) is permitted.
        guard uint16(bytes, at: 6) & 0x3FFF == 0 else { return nil }
        return (headerLength, totalLength)
    }

    /// Builds a valid IPv4/UDP response packet with swapped src/dst IP & ports and RFC checksums,
    /// enforcing the tunnel MTU ceiling so packets with `DF=1` are never silently dropped by the kernel.
    public static func buildResponse(for request: IPv4UDPPacket, payload: Data) -> Data? {
        buildPacket(
            sourceIP: request.destinationIP,
            destinationIP: request.sourceIP,
            sourcePort: request.destinationPort,
            destinationPort: request.sourcePort,
            payload: payload
        )
    }

    /// Nil if the packet would be larger than the MTU of the tunnel.
    static func buildPacket(
        sourceIP: [UInt8],
        destinationIP: [UInt8],
        sourcePort: UInt16,
        destinationPort: UInt16,
        payload: Data
    ) -> Data? {
        guard sourceIP.count == 4, destinationIP.count == 4 else { return nil }
        let udpLength = udpHeaderBytes + payload.count
        guard minIPv4HeaderBytes + udpLength <= defaultMTU else { return nil }

        var segment = [sourcePort, destinationPort, UInt16(udpLength), 0].flatMap(bigEndian)
        segment += payload
        let checksum = transportChecksum(segment, protocol: ipv4ProtocolUDP, from: sourceIP, to: destinationIP)
        // RFC 768: zero checksum is transmitted as all-ones
        segment.replaceSubrange(6..<8, with: bigEndian(checksum == 0 ? 0xFFFF : checksum))
        return packet(segment, protocol: ipv4ProtocolUDP, from: sourceIP, to: destinationIP)
    }

    /// Checksum of a UDP or TCP segment with the IPv4 pseudo-header.
    private static func transportChecksum(
        _ segment: [UInt8],
        protocol transport: UInt8,
        from source: [UInt8],
        to destination: [UInt8]
    ) -> UInt16 {
        var bytes = source + destination
        bytes += [0, transport]
        bytes += bigEndian(UInt16(segment.count))
        return onesComplementChecksum(bytes + segment)
    }

    private static func packet(
        _ segment: [UInt8],
        protocol transport: UInt8,
        from source: [UInt8],
        to destination: [UInt8]
    ) -> Data {
        var header: [UInt8] = [0x45, 0] // Version 4, 20 bytes of header; DSCP/ECN
        header += bigEndian(UInt16(minIPv4HeaderBytes + segment.count))
        header += [0, 0, 0x40, 0]       // Identification; Don't Fragment
        header += [64, transport, 0, 0] // TTL, protocol, checksum
        header += source
        header += destination
        header.replaceSubrange(10..<12, with: bigEndian(onesComplementChecksum(header)))
        return Data(header + segment)
    }

    /// If `packet` is an unfragmented IPv4 TCP segment destined for port 53 (and not itself a RST),
    /// synthesizes an immediate RFC 793 `RST` (or `RST+ACK`) reply so `mDNSResponder` fails fast
    /// instead of stalling on a 30-second TCP SYN timeout in the iOS split tunnel.
    public static func buildTCPResetResponse(for packet: Data) -> Data? {
        let bytes = [UInt8](packet)
        guard let (tcpStart, end) = findSegment(in: bytes, protocol: ipv4ProtocolTCP, minLength: minTCPHeaderBytes),
              uint16(bytes, at: tcpStart + 2) == 53
        else { return nil }

        let dataOffset = Int((bytes[tcpStart + 12] >> 4) & 0x0F) * 4
        guard dataOffset >= minTCPHeaderBytes, tcpStart + dataOffset <= end else { return nil }

        let tcpFlags = bytes[tcpStart + 13]
        // Never send a RST in response to a RST (RFC 793)
        if (tcpFlags & 0x04) != 0 { return nil }

        let payloadLength = UInt32(end - (tcpStart + dataOffset))
        let synOrFin: UInt32 = ((tcpFlags & 0x02) != 0 ? 1 : 0) + ((tcpFlags & 0x01) != 0 ? 1 : 0)

        var segment = Array(bytes[(tcpStart + 2)..<(tcpStart + 4)])
        segment += bytes[tcpStart..<(tcpStart + 2)] // Ports, swapped
        if (tcpFlags & 0x10) != 0 {
            // Incoming ACK -> send bare RST with SEQ = incoming ACK
            segment += bytes[(tcpStart + 8)..<(tcpStart + 12)]
            segment += [0, 0, 0, 0]
            segment += [0x50, 0x04] // 20 bytes of header, RST
        } else {
            // Incoming SYN -> send RST+ACK acknowledging SYN + payload
            let sequence = bytes[(tcpStart + 4)..<(tcpStart + 8)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            segment += [0, 0, 0, 0]
            segment += bigEndian(sequence &+ payloadLength &+ synOrFin)
            segment += [0x50, 0x14] // 20 bytes of header, RST | ACK
        }
        segment += [0, 0, 0, 0, 0, 0] // Window, checksum, urgent pointer

        let source = Array(bytes[16..<20]), destination = Array(bytes[12..<16]) // Swapped
        let checksum = transportChecksum(segment, protocol: ipv4ProtocolTCP, from: source, to: destination)
        segment.replaceSubrange(16..<18, with: bigEndian(checksum))
        return Self.packet(segment, protocol: ipv4ProtocolTCP, from: source, to: destination)
    }

    static func onesComplementChecksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count {
            let word = (UInt32(bytes[i]) << 8) | UInt32(bytes[i + 1])
            sum &+= word
            i += 2
        }
        if i < bytes.count {
            sum &+= UInt32(bytes[i]) << 8
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) &+ (sum >> 16)
        }
        return ~UInt16(sum & 0xFFFF)
    }

    private static func uint16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    private static func bigEndian(_ value: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }
}

extension DNSResolverPipeline {
    /// Answers a raw IPv4 packet from the tunnel. A TCP packet gets a reset, so that the sender gives up at once instead of waiting
    /// for a timeout.
    func handleIPv4UDPPacket(_ packetData: Data) async -> Data? {
        guard let packet = IPv4UDPPacketCodec.parse(packetData) else {
            return IPv4UDPPacketCodec.buildTCPResetResponse(for: packetData)
        }
        guard packet.destinationPort == 53, let reply = await handleDNSQuery(packet.payload) else { return nil }
        return IPv4UDPPacketCodec.buildResponse(for: packet, payload: reply)
    }
}
