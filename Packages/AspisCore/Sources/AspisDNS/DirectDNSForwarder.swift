// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Network

/// Asks a plain DNS server: the network's own, or a VPN's.
public protocol DirectDNSBypassResolving: Sendable {
    func resolve(queryPacket: Data, server: String) async throws -> Data
}

/// Plain DNS over UDP, repeated over TCP when the server says the answer was cut short.
public final class DirectDNSForwarder: DirectDNSBypassResolving, Sendable {
    private let timeout: TimeInterval
    private let port: NWEndpoint.Port
    private let queue = DispatchQueue(label: "dev.barbiero.aspis.dns.direct", qos: .userInitiated)

    public init(timeout: TimeInterval = 2.5, port: UInt16 = 53) {
        self.timeout = timeout
        self.port = NWEndpoint.Port(rawValue: port) ?? 53
    }

    public func resolve(queryPacket: Data, server: String) async throws -> Data {
        let reply = try await exchange(queryPacket, server: server, overTCP: false)
        guard reply.count > 2, reply[reply.startIndex + 2] & 0x02 != 0 else { return reply }
        return (try? await exchange(queryPacket, server: server, overTCP: true)) ?? reply
    }

    private func exchange(_ query: Data, server: String, overTCP: Bool) async throws -> Data {
        let connection = NWConnection(host: NWEndpoint.Host(server), port: port, using: overTCP ? .tcp : .udp)
        defer { connection.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let result = OneShotContinuation(continuation)
                queue.asyncAfter(deadline: .now() + timeout) {
                    result.resume(with: .failure(DNSUpstreamError.timeout))
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        Self.send(query, over: connection, framed: overTCP, result: result)
                    case .waiting, .cancelled:
                        // Waiting means there is no route. A DNS query has no time for one to appear.
                        result.resume(with: .failure(DNSUpstreamError.unreachable))
                    case .failed(let error):
                        result.resume(with: .failure(error))
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    private static func send(
        _ query: Data,
        over connection: NWConnection,
        framed: Bool,
        result: OneShotContinuation<Data, any Error>
    ) {
        let length = withUnsafeBytes(of: UInt16(truncatingIfNeeded: query.count).bigEndian) { Data($0) }
        connection.send(content: framed ? length + query : query, completion: .contentProcessed { error in
            if let error { result.resume(with: .failure(error)) }
        })
        guard framed else {
            connection.receiveMessage { data, _, _, error in
                result.resume(with: reply(data, error))
            }
            return
        }
        connection.receive(minimumIncompleteLength: 2, maximumLength: 2) { header, _, _, error in
            guard let header, header.count == 2 else {
                result.resume(with: reply(nil, error))
                return
            }
            let count = Int(header[header.startIndex]) << 8 | Int(header[header.startIndex + 1])
            guard count >= DNSWireCodec.headerSize else {
                result.resume(with: reply(nil, nil))
                return
            }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                result.resume(with: reply(data, error))
            }
        }
    }

    private static func reply(_ data: Data?, _ error: NWError?) -> Result<Data, any Error> {
        if let data, data.count >= DNSWireCodec.headerSize { return .success(data) }
        return .failure(error ?? DNSUpstreamError.emptyResponse)
    }
}
