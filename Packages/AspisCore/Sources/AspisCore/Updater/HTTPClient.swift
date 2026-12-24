// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

public struct HTTPFetchResult: Sendable, Equatable {
    public let statusCode: Int
    public let data: Data
    public var etag: String?
    public var lastModified: String?

    public init(statusCode: Int, data: Data, etag: String? = nil, lastModified: String? = nil) {
        self.statusCode = statusCode
        self.data = data
        self.etag = etag
        self.lastModified = lastModified
    }
}

public enum HTTPClientError: Error, LocalizedError, Equatable, Sendable {
    case insecureScheme(String)
    case disallowedHost(String)
    case nonHTTPResponse
    case payloadTooLarge(Int)
    case tooManyRedirects
    case unexpectedStatus(Int)
    case transportFailure(String)

    public var errorDescription: String? {
        switch self {
        case .insecureScheme:
            String(localized: "download.not_https", defaultValue: "The address has to start with https://.", bundle: .module)
        case .disallowedHost(let host):
            String(localized: "download.local_address", defaultValue: "This address is on a local network: \(host)", bundle: .module)
        case .nonHTTPResponse:
            String(localized: "download.no_valid_answer", defaultValue: "The server gave no valid answer.", bundle: .module)
        case .payloadTooLarge:
            String(localized: "download.too_large", defaultValue: "The list is larger than 25 MB.", bundle: .module)
        case .tooManyRedirects:
            String(localized: "download.redirects", defaultValue: "The server redirects too often.", bundle: .module)
        case .unexpectedStatus(let code):
            String(localized: "download.server_error", defaultValue: "The server answered with error \(String(code)).", bundle: .module)
        case .transportFailure(let message):
            message
        }
    }
}

/// Which connections a download may use.
public enum AllowedNetworks: Sendable {
    /// Every one, for what someone asked for.
    case all
    /// Also cellular data and hotspots, but none in Low Data Mode.
    case allButLowData
    /// No cellular data, no hotspot, and none in Low Data Mode.
    case unmetered
}

public protocol HTTPFetching: Sendable {
    func fetch(
        url: URL,
        etag: String?,
        lastModified: String?,
        networks: AllowedNetworks
    ) async throws -> HTTPFetchResult
}

/// Validates HTTP redirects against SSRF, scheme downgrades, redirect loops, and cross-origin header leaks.
private final class HardenedRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private static let maxRedirects = 5
    private let lock = NSLock()
    private var redirectCounts: [Int: Int] = [:]

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url, EphemeralHTTPSClient.isPublic(nextURL) else {
            completionHandler(nil)
            return
        }

        let count = lock.withLock { () -> Int in
            let next = (redirectCounts[task.taskIdentifier] ?? 0) + 1
            redirectCounts[task.taskIdentifier] = next
            return next
        }
        guard count <= Self.maxRedirects else {
            completionHandler(nil)
            return
        }

        var sanitized = request
        // Strip conditional headers on cross-origin redirects so ETag/IMS never leak across hosts
        let originalHost = task.originalRequest?.url?.host?.lowercased()
        if originalHost != nextURL.host?.lowercased() {
            sanitized.setValue(nil, forHTTPHeaderField: "If-None-Match")
            sanitized.setValue(nil, forHTTPHeaderField: "If-Modified-Since")
        }
        completionHandler(sanitized)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        _ = lock.withLock { redirectCounts.removeValue(forKey: task.taskIdentifier) }
    }
}

/// Ephemeral, cookie-free, cache-free streaming HTTPS client for private filter-list downloads.
///
/// Reuses a single ephemeral `URLSession` for HTTP/2 & TLS session pooling, streams response bodies
/// with an immediate 25 MB safety abort (preventing gzip-bomb OOM), guards redirects against SSRF
/// and scheme downgrades, and propagates `CancellationError` cleanly for `BGTaskScheduler`.
public final class EphemeralHTTPSClient: HTTPFetching, @unchecked Sendable {
    public static let maxPayloadBytes = 25 * 1_024 * 1_024 // 25 MB safety limit

    private let session: URLSession
    private let delegate: HardenedRedirectDelegate

    public convenience init() {
        self.init(protocolClasses: nil)
    }

    /// `protocolClasses` lets tests answer requests without a network.
    init(protocolClasses: [AnyClass]?) {
        let delegate = HardenedRedirectDelegate()
        let config = URLSessionConfiguration.ephemeral
        if let protocolClasses { config.protocolClasses = protocolClasses }
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20 // Without a single byte. As long as something arrives, a slow line may take its time.
        config.timeoutIntervalForResource = 300
        self.delegate = delegate
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func fetch(
        url: URL,
        etag: String?,
        lastModified: String?,
        networks: AllowedNetworks
    ) async throws -> HTTPFetchResult {
        guard url.scheme?.lowercased() == "https" else {
            throw HTTPClientError.insecureScheme(url.scheme ?? "none")
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            throw HTTPClientError.disallowedHost("")
        }
        guard !Self.isDisallowedHost(host) else {
            throw HTTPClientError.disallowedHost(host)
        }

        try Task.checkCancellation()

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.allowsExpensiveNetworkAccess = networks != .unmetered
        request.allowsConstrainedNetworkAccess = networks == .all
        request.setValue("Aspis", forHTTPHeaderField: "User-Agent")
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastModified, !lastModified.isEmpty {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }

        do {
            return try await receive(request, etag: etag, lastModified: lastModified)
        } catch let clientError as HTTPClientError {
            throw clientError
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
        } catch {
            throw HTTPClientError.transportFailure(error.localizedDescription)
        }
    }

    private func receive(_ request: URLRequest, etag: String?, lastModified: String?) async throws -> HTTPFetchResult {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HTTPClientError.nonHTTPResponse
        }

        // 304 is in the 3xx range but is not a redirect, so it has to be handled first.
        let isConditional = request.value(forHTTPHeaderField: "If-None-Match") != nil
            || request.value(forHTTPHeaderField: "If-Modified-Since") != nil
        if http.statusCode == 304, isConditional {
            return HTTPFetchResult(
                statusCode: 304,
                data: Data(),
                etag: http.value(forHTTPHeaderField: "ETag") ?? etag,
                lastModified: http.value(forHTTPHeaderField: "Last-Modified") ?? lastModified
            )
        }

        if [301, 302, 303, 307, 308].contains(http.statusCode) {
            // Redirect was refused by HardenedRedirectDelegate (downgrade, SSRF, or depth limit)
            throw HTTPClientError.tooManyRedirects
        }

        guard (200...299).contains(http.statusCode) else {
            throw HTTPClientError.unexpectedStatus(http.statusCode)
        }

        if http.expectedContentLength > Int64(Self.maxPayloadBytes) {
            throw HTTPClientError.payloadTooLarge(Int(min(http.expectedContentLength, Int64(Int.max))))
        }

        var collected = Data()
        if http.expectedContentLength > 0 {
            collected.reserveCapacity(min(Int(http.expectedContentLength), 2 * 1_024 * 1_024))
        }

        for try await byte in bytes {
            if collected.count >= Self.maxPayloadBytes {
                throw HTTPClientError.payloadTooLarge(collected.count + 1)
            }
            collected.append(byte)
        }

        return HTTPFetchResult(
            statusCode: http.statusCode,
            data: collected,
            etag: http.value(forHTTPHeaderField: "ETag"),
            lastModified: http.value(forHTTPHeaderField: "Last-Modified")
        )
    }

    /// The address of a server outside the local network in what someone typed, or nothing if it is none.
    public static func publicURL(from text: String) -> URL? {
        URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { isPublic($0) ? $0 : nil }
    }

    static func isPublic(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && !isDisallowedHost(url.host ?? "")
    }

    /// Rejects loopback, RFC 1918, RFC 6598 CGNAT, link-local, ULA IPv6, and local mDNS hostnames
    /// to prevent SSRF via custom subscriptions, `! Diff-Path:`, or hostile HTTP redirects.
    public static func isDisallowedHost(_ rawHost: String) -> Bool {
        let host = rawHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "[].")) // `localhost.` is `localhost`.
        if host.isEmpty { return true }
        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".home.arpa")
            || host == "::1"
            || host == "::"
            || host == "0.0.0.0"
        {
            return true
        }

        // IPv4 literal check. `inet_aton` also reads the forms the system resolves: `2130706433`, `0177.0.0.1`, `127.1`.
        var addr4 = in_addr()
        if host.withCString({ inet_aton($0, &addr4) }) == 1 {
            let ip = UInt32(bigEndian: addr4.s_addr)
            let isLoopback = (ip & 0xFF00_0000) == 0x7F00_0000       // 127.0.0.0/8
            let isZeroNet = (ip & 0xFF00_0000) == 0x0000_0000        // 0.0.0.0/8
            let isRFC1918A = (ip & 0xFF00_0000) == 0x0A00_0000       // 10.0.0.0/8
            let isRFC1918B = (ip & 0xFFF0_0000) == 0xAC10_0000       // 172.16.0.0/12
            let isRFC1918C = (ip & 0xFFFF_0000) == 0xC0A8_0000       // 192.168.0.0/16
            let isLinkLocal = (ip & 0xFFFF_0000) == 0xA9FE_0000      // 169.254.0.0/16
            let isCGNAT = (ip & 0xFFC0_0000) == 0x6440_0000          // 100.64.0.0/10
            let isBenchmark = (ip & 0xFFFE_0000) == 0xC612_0000      // 198.18.0.0/15
            return isLoopback || isZeroNet || isRFC1918A || isRFC1918B || isRFC1918C || isLinkLocal || isCGNAT || isBenchmark
        }

        // IPv6 literal check (loopback ::1, unspecified ::, ULA fc00::/7, link-local fe80::/10, IPv4-mapped ::ffff:0:0/96)
        var addr6 = in6_addr()
        if host.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            let isAllZero = bytes.allSatisfy { $0 == 0 }
            let isLoopback = bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] == 1
            let isULA = (bytes[0] & 0xFE) == 0xFC
            let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80
            let isIPv4Mapped = bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
            return isAllZero || isLoopback || isULA || isLinkLocal || isIPv4Mapped
        }

        return false
    }
}
