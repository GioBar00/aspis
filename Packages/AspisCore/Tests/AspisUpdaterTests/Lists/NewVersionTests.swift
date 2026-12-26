// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("New versions of the app")
struct NewVersionTests {
    @Test("Versions are compared number by number", arguments: [
        ("1.3.0", "1.2.1", true), ("1.10", "1.9", true), ("2", "1.9.9", true), ("1.2.2", "1.2.1", true),
        ("1.3", "1.3.0", false), ("1.2.1", "1.2.1", false), ("1.2.1", "1.3.0", false), ("", "1.0", false),
    ])
    func comparing(new: String, installed: String, isNewer: Bool) {
        #expect(NewVersion(version: new, page: URL(filePath: "/")).isNewer(than: installed) == isNewer)
    }

    @Test("The build decides only between two of the same version, if both are known", arguments: [
        ("1.2.2", "31", true), ("1.2.2", "30", false), ("1.2.2", "4", false), ("1.2.2", "", false), ("1.2.2", nil, false), ("1.2.1", "99", false), ("1.2.3", "1", true),
    ] as [(String, String?, Bool)])
    func comparingBuilds(new: String, build: String?, isNewer: Bool) {
        let version = NewVersion(version: new, build: build, page: URL(filePath: "/"))
        #expect(version.isNewer(than: "1.2.2", build: "30") == isNewer)
        #expect(version.isNewer(than: "1.2.2") == (new == "1.2.3"))
    }

    /// Answers like Apple's server, and remembers the question.
    private actor Store: HTTPFetching {
        let answer: String
        private(set) var question: URL?
        init(_ answer: String) { self.answer = answer }

        func fetch(url: URL, etag: String?, lastModified: String?, networks: AllowedNetworks) async throws -> HTTPFetchResult {
            question = url
            return HTTPFetchResult(statusCode: 200, data: Data(answer.utf8))
        }
    }

    private static let released = Date(timeIntervalSince1970: 1_798_185_600) // 2026-12-25 08:00
    private func answer(bundleID: String = "app.example") -> String {
        """
        {"resultCount":1,"results":[{"bundleId":"\(bundleID)","trackId":42,"version":"1.4.0","minimumOsVersion":"18.0",
        "currentVersionReleaseDate":"2026-12-25T08:00:00Z","trackName":"Example"}]}
        """
    }

    private func newest(
        _ answer: String, platform: AppStoreVersions.Platform = .iOS, daysLater: Double = 4, system: Int = 26, isFromStore: Bool = true
    ) async throws -> (NewVersion?, String) {
        let store = Store(answer)
        let versions = AppStoreVersions(
            http: store, bundleID: "app.example", platform: platform,
            system: OperatingSystemVersion(majorVersion: system, minorVersion: 0, patchVersion: 0), isFromStore: { isFromStore }
        )
        let found = try await versions.newest(now: Self.released.addingTimeInterval(daysLater * 86_400))
        return (found, await store.question?.absoluteString ?? "")
    }

    @Test("iPhone and Mac ask about their own version, and open the App Store")
    func platforms() async throws {
        let (iPhone, iPhoneQuestion) = try await newest(answer())
        #expect(iPhone == NewVersion(version: "1.4.0", page: URL(string: "https://apps.apple.com/app/id42")!))
        #expect(iPhoneQuestion == "https://itunes.apple.com/lookup?bundleId=app.example&entity=software")
        let (mac, macQuestion) = try await newest(answer(), platform: .macOS)
        #expect(mac?.page.absoluteString == "macappstore://apps.apple.com/app/id42")
        #expect(macQuestion.hasSuffix("entity=desktopSoftware"))
    }

    @Test("A copy from TestFlight asks nobody")
    func testFlight() async throws {
        let (found, question) = try await newest(answer(), isFromStore: false)
        #expect(found == nil && question.isEmpty)
    }

    @Test("Nothing to speak of: a version of the last days, for a newer system, of another app, or none")
    func silent() async throws {
        #expect(try await newest(answer(), daysLater: 2.9).0 == nil)
        #expect(try await newest(answer(), system: 17).0 == nil)
        #expect(try await newest(answer(), system: 18).0 != nil)
        #expect(try await newest(answer(bundleID: "other.example")).0 == nil)
        #expect(try await newest(#"{"resultCount":0,"results":[]}"#).0 == nil)
        await #expect(throws: (any Error).self) { try await newest("<html>") }
    }

    // MARK: - The address a copy came with

    private func ask(_ answer: String) async throws -> NewVersion? {
        let server = Store(answer), address = "https://example.com/v/1"
        let found = try await #require(AddressVersions(http: server, address: address)).newest(now: .now)
        #expect(await server.question?.absoluteString == address)
        return found
    }

    @Test("Without a secure address there is no source, so nobody is asked", arguments: [nil, "", " ", "http://example.com", "example.com", "https://", "file:///etc/hosts"])
    func noAddress(address: String?) {
        #expect(AddressVersions(http: Store(""), address: address) == nil)
        #expect(AddressVersions.server(of: address) == nil)
    }

    @Test("It understands a version with its page, with or without a build, and GitHub's latest release")
    func address() async throws {
        let page = URL(string: "https://example.com/app")!
        #expect(try await ask(#"{"version":"1.3.0","build":"31","page":"https://example.com/app"}"#) == NewVersion(version: "1.3.0", build: "31", page: page))
        #expect(try await ask(#"{"version":"1.3.0","page":"https://example.com/app"}"#) == NewVersion(version: "1.3.0", page: page))
        #expect(try await ask(#"{"tag_name":"v1.3.0","html_url":"https://example.com/app","draft":false}"#) == NewVersion(version: "1.3.0", page: page))
        #expect(AddressVersions.server(of: "https://example.com/v/1") == "example.com")
    }

    @Test("A page that is not on the web is not opened, and anything else is no answer")
    func badAnswers() async throws {
        #expect(try await ask(#"{"version":"1.3.0","page":"tel:123"}"#) == nil)
        #expect(try await ask(#"{"version":"1.3.0","page":"http://example.com"}"#) == nil)
        await #expect(throws: (any Error).self) { try await ask(#"{"detail":"Not Found"}"#) }
    }
}
