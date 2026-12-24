// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation

func makeTempStore() -> AspisStore {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("aspis-test-\(UUID().uuidString)", isDirectory: true)
    return AspisStore(container: AppGroupContainer(baseURL: dir))
}

func makeList(
    _ id: String,
    slot: ContentBlockerSlot = .ads,
    urls: [String]
) -> BuiltInFilterList {
    BuiltInFilterList(
        id: id,
        name: id,
        description: "",
        slot: slot,
        urls: urls.map { URL(string: $0)! },
        defaultRefreshIntervalHours: 24,
        defaultEnabled: true
    )
}

/// A small web server behind the real `EphemeralHTTPSClient`: serves bodies with an ETag, answers
/// matching conditional requests with 304, and 404 for unknown URLs. Use a distinct host per test.
final class StubWebServer: URLProtocol {
    struct Page {
        var status = 200
        var body: String
        var etag: String?
    }

    struct Request: Equatable {
        let url: String
        let etag: String?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var pages: [String: Page] = [:]
    nonisolated(unsafe) private static var log: [Request] = []

    static func makeClient() -> EphemeralHTTPSClient {
        EphemeralHTTPSClient(protocolClasses: [StubWebServer.self])
    }

    static func serve(_ body: String, status: Int = 200, etag: String? = nil, at url: String) {
        lock.withLock { pages[url] = Page(status: status, body: body, etag: etag) }
    }

    static func stopServing(_ url: String) {
        lock.withLock { _ = pages.removeValue(forKey: url) }
    }

    /// Requests to `host` since the last call.
    static func takeRequests(host: String) -> [Request] {
        lock.withLock {
            let matching = log.filter { URL(string: $0.url)?.host == host }
            log.removeAll { URL(string: $0.url)?.host == host }
            return matching
        }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let sentETag = request.value(forHTTPHeaderField: "If-None-Match")
        let page = Self.lock.withLock { () -> Page? in
            Self.log.append(Request(url: url.absoluteString, etag: sentETag))
            return Self.pages[url.absoluteString]
        }

        var status = page?.status ?? 404
        if let etag = page?.etag, etag == sentETag { status = 304 }
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: page?.etag.map { ["ETag": $0] }
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if status != 304, let page {
            client?.urlProtocol(self, didLoad: Data(page.body.utf8))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension SyncSummary {
    var differentialPatchCount: Int {
        outcomes.values.count { if case .patchedDifferentially = $0 { true } else { false } }
    }
}
