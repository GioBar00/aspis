// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Synchronization

/// Sends a DNS query to an encrypted resolver.
public protocol DNSUpstreamResolving: Sendable {
    func resolve(queryPacket: Data, endpoint: DNSUpstreamEndpoint) async throws -> Data
    /// Drops open connections, which do not survive sleep or a change of network.
    func resetConnections() async
}

public extension DNSUpstreamResolving {
    func resetConnections() async {}
}

public enum DNSUpstreamError: Error, Sendable {
    case badHTTPStatus(Int)
    case responseTooLarge
    case emptyResponse
    case timeout
    case unreachable
}

/// RFC 8484 DNS-over-HTTPS client.
///
/// It uses `URLSession` because resolvers such as Quad9 only speak HTTP/2, which also lets many
/// queries share one connection. Built-in resolvers are reached by IP address, so no DNS lookup is
/// needed to get to them. Redirects, cookies, caches and proxies are off.
public final class DoHUpstreamResolver: DNSUpstreamResolving, Sendable {
    private struct State {
        var connections: Connections
        /// The address that answered last, per endpoint. It is asked first next time.
        var preferredURLs: [String: URL] = [:]
    }

    private let timeout: TimeInterval
    private let hedgeDelay: Duration
    private let protocolClasses: [AnyClass]
    private let state: Mutex<State>

    /// - Parameters:
    ///   - timeout: Limit for one request, including the connection setup.
    ///   - hedgeDelay: How long one address may stay silent before the next one is asked as well.
    ///   - protocolClasses: Lets tests serve the requests.
    public init(
        timeout: TimeInterval = 3,
        hedgeDelay: Duration = .milliseconds(500),
        protocolClasses: [AnyClass] = []
    ) {
        self.timeout = timeout
        self.hedgeDelay = hedgeDelay
        self.protocolClasses = protocolClasses
        state = Mutex(State(connections: Connections(timeout: timeout, protocolClasses: protocolClasses)))
    }

    public func resetConnections() async {
        let fresh = Connections(timeout: timeout, protocolClasses: protocolClasses)
        state.withLock { $0 = State(connections: fresh) }
    }

    private enum Event: Sendable {
        case answer(URL, Data)
        case failure(any Error)
        case hedge
    }

    /// Asks the addresses of the endpoint one after another, each `hedgeDelay` after the previous one
    /// or as soon as that one fails, and returns the first answer.
    public func resolve(queryPacket: Data, endpoint: DNSUpstreamEndpoint) async throws -> Data {
        let preferred = state.withLock { $0.preferredURLs[endpoint.name] }
        var waiting = endpoint.urls
        if let preferred, let index = waiting.firstIndex(of: preferred) {
            waiting.insert(waiting.remove(at: index), at: 0)
        }
        let hedgeDelay = hedgeDelay

        return try await withThrowingTaskGroup(of: Event.self) { group in
            defer { group.cancelAll() }
            var running = 0
            var lastError: any Error = DNSUpstreamError.unreachable
            var event = Event.hedge

            while true {
                switch event {
                case .answer(let url, let reply):
                    state.withLock { $0.preferredURLs[endpoint.name] = url }
                    return reply
                case .failure(let error):
                    running -= 1
                    lastError = error
                case .hedge:
                    break
                }

                if !waiting.isEmpty {
                    let url = waiting.removeFirst()
                    running += 1
                    group.addTask { [self] in
                        do {
                            // The connections of this moment: the network may have changed since the address before.
                            let connections = state.withLock { $0.connections }
                            return .answer(url, try await connections.send(queryPacket, to: url))
                        } catch {
                            return .failure(error)
                        }
                    }
                    if !waiting.isEmpty {
                        group.addTask {
                            try await Task.sleep(for: hedgeDelay)
                            return .hedge
                        }
                    }
                }
                guard running > 0, let next = try await group.next() else { throw lastError }
                event = next
            }
        }
    }
}

/// The connections to the resolvers on one network. They close when the last request that uses them is done: `URLSession` ends the
/// whole process if it gets a request after it was closed.
private final class Connections: Sendable {
    private static let maxResponseBytes = 16_384

    private let session: URLSession

    init(timeout: TimeInterval, protocolClasses: [AnyClass]) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.connectionProxyDictionary = [:]
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        // A generic value: resolvers do not need to learn which app is asking.
        configuration.httpAdditionalHeaders = ["User-Agent": "DoH"]
        if !protocolClasses.isEmpty { configuration.protocolClasses = protocolClasses }
        session = URLSession(configuration: configuration)
    }

    deinit { session.finishTasksAndInvalidate() }

    func send(_ query: Data, to url: URL) async throws -> Data {
        defer { withExtendedLifetime(self) {} }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = query
        request.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
        request.setValue("application/dns-message", forHTTPHeaderField: "Accept")

        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectRefuser())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw DNSUpstreamError.badHTTPStatus(status) }

        var reply = Data()
        for try await byte in bytes {
            guard reply.count < Self.maxResponseBytes else { throw DNSUpstreamError.responseTooLarge }
            reply.append(byte)
        }
        guard reply.count >= DNSWireCodec.headerSize else { throw DNSUpstreamError.emptyResponse }
        return reply
    }
}

private final class RedirectRefuser: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

/// Checks that a resolver answers before the user's choice is saved.
public enum DNSUpstreamProbe {
    public static func answers(
        _ endpoint: DNSUpstreamEndpoint,
        resolver: any DNSUpstreamResolving = DoHUpstreamResolver(timeout: 5)
    ) async -> Bool {
        let query = DNSWireCodec.makeQueryPacket(domain: "example.com", transactionID: .random(in: 1...UInt16.max))
        guard let question = DNSWireCodec.parseQuery(query),
              let reply = try? await resolver.resolve(queryPacket: query, endpoint: endpoint),
              DNSWireCodec.validateUpstreamResponse(reply, for: question)
        else { return false }
        return DNSWireCodec.responseCode(of: reply) == 0
    }
}
