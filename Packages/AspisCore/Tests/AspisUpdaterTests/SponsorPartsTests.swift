// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("Add-ons: skipping sponsors")
struct SponsorPartsTests {
    /// SHA-256 of this ID starts with 5f6b0.
    static let videoID = "dQw4w9WgXcQ"
    static let length = 212.0

    /// Answers every request with the same thing and remembers the addresses.
    private actor Server: HTTPFetching {
        private(set) var asked: [URL] = []
        let status: Int
        let body: Data

        init(_ body: String = "[]", status: Int = 200) {
            self.body = Data(body.utf8)
            self.status = status
        }

        func fetch(url: URL, etag: String?, lastModified: String?, allowExpensiveNetwork: Bool) async throws -> HTTPFetchResult {
            asked.append(url)
            // The real client throws for everything but 2xx.
            guard status == 200 else { throw HTTPClientError.unexpectedStatus(status) }
            return HTTPFetchResult(statusCode: status, data: body)
        }
    }

    private static func mark(
        _ start: Double, _ end: Double, _ category: String = "sponsor", length: Double = length, action: String = "skip"
    ) -> String {
        #"{"segment":[\#(start),\#(end)],"category":"\#(category)","actionType":"\#(action)","videoDuration":\#(length),"UUID":"x","votes":1}"#
    }

    private static func answer(_ marks: String..., id: String = videoID) -> String {
        #"[{"videoID":"AAAAAAAAAAA","segments":[\#(mark(1, 200))]},{"videoID":"\#(id)","segments":[\#(marks.joined(separator: ","))]}]"#
    }

    private func parts(_ body: String, _ categories: [SponsorCategory] = [.sponsor]) throws -> [SponsorPart] {
        try SponsorPartsService.parts(in: Data(body.utf8), videoID: Self.videoID, length: Self.length, categories: categories).skips
    }

    @Test("Only five characters of the ID's hash leave the device")
    func requestHidesTheVideo() async throws {
        let server = Server()
        _ = try await SponsorPartsService(httpClient: server).parts(videoID: Self.videoID, length: Self.length, categories: [.sponsor, .intro])
        let url = try #require(await server.asked.first)
        #expect(url.host() == "api.sponsor.ajay.app")
        #expect(url.path() == "/api/skipSegments/5f6b0")
        #expect(url.query(percentEncoded: false) == #"service=YouTube&actionTypes=["skip"]&categories=["sponsor","intro"]"#)
        #expect(!url.absoluteString.contains(Self.videoID))
    }

    @Test("Nothing is asked for what is not a video's ID, or without a length", arguments: [
        ("", 10.0), ("short", 10), ("dQw4w9WgXcQ/../x", 10), ("dQw4w9WgXc\"", 10), (videoID, 0), (videoID, .infinity), (videoID, .nan), (videoID, -1),
    ])
    func badQuestions(id: String, length: Double) async throws {
        let server = Server()
        #expect(try await SponsorPartsService(httpClient: server).parts(videoID: id, length: length, categories: [.sponsor]) == SponsorParts())
        #expect(await server.asked.isEmpty)
    }

    @Test("404 means that nobody marked the video; other errors stay errors")
    func statusCodes() async throws {
        let none = SponsorPartsService(httpClient: Server(status: 404))
        #expect(try await none.parts(videoID: Self.videoID, length: Self.length, categories: [.sponsor]) == SponsorParts())
        let broken = SponsorPartsService(httpClient: Server(status: 500))
        await #expect(throws: HTTPClientError.unexpectedStatus(500)) {
            try await broken.parts(videoID: Self.videoID, length: Self.length, categories: [.sponsor])
        }
        let huge = SponsorPartsService(httpClient: Server(String(repeating: " ", count: SponsorPartsService.maxAnswerBytes + 1)))
        await #expect(throws: HTTPClientError.self) {
            try await huge.parts(videoID: Self.videoID, length: Self.length, categories: [.sponsor])
        }
    }

    @Test("Only the parts of the right video, category and kind count")
    func choosesParts() throws {
        #expect(try parts(Self.answer(Self.mark(10, 20))) == [SponsorPart(start: 10, end: 20, category: .sponsor)])
        #expect(try parts(Self.answer(Self.mark(10, 20), id: "BBBBBBBBBBB")).isEmpty)
        #expect(try parts(Self.answer(Self.mark(10, 20, "intro"))).isEmpty)
        #expect(try parts(Self.answer(Self.mark(10, 20, "intro")), [.sponsor, .intro]) == [SponsorPart(start: 10, end: 20, category: .intro)])
        #expect(try parts(Self.answer(Self.mark(10, 20, "filler"), Self.mark(30, 40, action: "mute"))).isEmpty)
        #expect(throws: (any Error).self) { try parts("<html>") }
    }

    @Test("Parts marked in a video of another length are ignored, such as an advert in the same player")
    func checksTheLength() throws {
        #expect(try parts(Self.answer(Self.mark(10, 20, length: 213.9))).count == 1)
        #expect(try parts(Self.answer(Self.mark(10, 20, length: 214.1))).isEmpty)
        #expect(try parts(Self.answer(Self.mark(10, 20, length: 0))).count == 1)
    }

    @Test("Impossible parts are dropped, long ones cut to the video, and overlapping ones joined")
    func cleansParts() throws {
        #expect(try parts(Self.answer(Self.mark(-5, 20), Self.mark(30, 25), Self.mark(40, 40.5), Self.mark(300, 400))).isEmpty)
        #expect(try parts(Self.answer(Self.mark(200, 230))) == [SponsorPart(start: 200, end: 212, category: .sponsor)])
        let joined = try parts(Self.answer(Self.mark(50, 60), Self.mark(12, 30), Self.mark(10, 20, "intro"), Self.mark(15, 18)), [.sponsor, .intro])
        #expect(joined == [SponsorPart(start: 10, end: 30, category: .sponsor), SponsorPart(start: 50, end: 60, category: .sponsor)])
    }

    @Test("The bar shows each category by itself, also where parts overlap")
    func marks() throws {
        let body = Self.answer(Self.mark(50, 60), Self.mark(12, 30), Self.mark(10, 20, "intro"), Self.mark(15, 32))
        let marks = try SponsorPartsService.parts(
            in: Data(body.utf8), videoID: Self.videoID, length: Self.length, categories: [.sponsor, .intro]
        ).marks
        #expect(marks == [
            SponsorPart(start: 10, end: 20, category: .intro), SponsorPart(start: 12, end: 32, category: .sponsor), SponsorPart(start: 50, end: 60, category: .sponsor),
        ])
        #expect(Set(SponsorCategory.allCases.map(\.color)).count == SponsorCategory.allCases.count)
    }

    @Test("The app asks the server only while the add-on is on")
    func offMeansNoRequest() async throws {
        let store = makeTempStore()
        let server = Server(Self.answer(Self.mark(10, 20), Self.mark(100, 110, "outro")))
        let handler = WebExtensionNativeMessageHandler(store: store, httpClient: server, updatesLists: false)
        let question = ["action": "sponsorParts", "videoID": Self.videoID, "length": "212"]

        #expect(await handler.handleMessageResponse(question).dictionary["ok"] as? Bool == false)
        #expect(await server.asked.isEmpty)

        try await store.mutateConfiguration { $0.addOns.skipsSponsors = true }
        #expect(await (handler.handleMessageResponse(question).dictionary["parts"] as? [[String: Any]])?.count == 1)
        let answer = await handler.handleMessageResponse(question).dictionary
        #expect((answer["parts"] as? [[String: Any]])?.first?["category"] as? String == "sponsor")
        #expect((answer["marks"] as? [[String: Any]])?.first?["color"] as? String == "#00d45a")
        try await store.mutateConfiguration { $0.addOns.alsoSkips = [.outro] }
        #expect(await (handler.handleMessageResponse(question).dictionary["parts"] as? [[String: Any]])?.count == 2)

        try await store.mutateConfiguration { $0.addOns.skipsSponsors = false }
        #expect(await handler.handleMessageResponse(question).dictionary["ok"] as? Bool == false)
        #expect(await server.asked.count == 3)
    }

    @Test("A build without the add-on asks nothing, even if restored settings have it on")
    func buildWithoutTheAddOn() async throws {
        let server = Server(Self.answer(Self.mark(10, 20)))
        let store = makeTempStore()
        try await store.mutateConfiguration { $0.addOns = AddOnSettings(skipsSponsors: true) }
        let handler = WebExtensionNativeMessageHandler(store: store, features: [], httpClient: server, updatesLists: false)
        let answer = await handler.handleMessageResponse(["action": "sponsorParts", "videoID": Self.videoID, "length": "212"]).dictionary
        #expect(answer["ok"] as? Bool == false)
        #expect(await server.asked.isEmpty)
        let settings = await handler.handleMessageResponse(["action": "getBundle"]).dictionary["settings"] as? [String: Any]
        #expect(settings?["skipsSponsors"] as? Bool == false)
    }

    @Test("The add-on is off for new and older settings, survives a backup, and unknown categories are dropped")
    func settings() async throws {
        #expect(!AspisConfiguration().addOns.skipsSponsors)
        #expect(try JSONDecoder().decode(AspisConfiguration.self, from: Data(#"{"schemaVersion":4}"#.utf8)).addOns == AddOnSettings())
        let newer = #"{"skipsSponsors":true,"alsoSkips":["intro","not-yet-invented"]}"#
        let chosen = AddOnSettings(skipsSponsors: true, alsoSkips: [.intro])
        #expect(try JSONDecoder().decode(AddOnSettings.self, from: Data(newer.utf8)) == chosen)

        let store = makeTempStore()
        try await store.mutateConfiguration { $0.addOns = chosen }
        #expect(await store.loadConfiguration().addOns == chosen)
        let other = makeTempStore()
        #expect(try await other.importBackup(store.exportBackup()).addOns == chosen)

        // A backup from before the add-ons leaves the choice of this device alone.
        let file = try await store.exportBackup()
        var backup = try #require(try JSONSerialization.jsonObject(with: file) as? [String: Any])
        backup["addOns"] = nil
        #expect(try await other.importBackup(JSONSerialization.data(withJSONObject: backup)).addOns == chosen)
    }

    @Test("No compiled rule depends on the add-on")
    func compilesNothing() {
        var config = AspisConfiguration()
        let before = config.ruleChoicesFingerprint
        config.addOns = AddOnSettings(skipsSponsors: true, alsoSkips: [.intro])
        #expect(config.ruleChoicesFingerprint == before)
    }
}
