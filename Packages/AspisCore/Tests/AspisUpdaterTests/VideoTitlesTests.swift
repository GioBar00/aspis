// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("Add-ons: better titles on YouTube")
struct VideoTitlesTests {
    /// SHA-256 of this ID starts with 5f6b.
    static let videoID = "dQw4w9WgXcQ"

    /// Answers with made-up titles and remembers what it was asked, and how many requests ran at once.
    private actor Server: HTTPFetching {
        private(set) var asked: [URL] = []
        private(set) var mostAtOnce = 0
        private var running = 0
        private var status: Int
        private let body: Data

        init(_ body: String = "{}", status: Int = 200) {
            self.body = Data(body.utf8)
            self.status = status
        }

        func answer(with status: Int) { self.status = status }

        func fetch(url: URL, etag: String?, lastModified: String?, allowExpensiveNetwork: Bool) async throws -> HTTPFetchResult {
            asked.append(url)
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            try? await Task.sleep(for: .milliseconds(5))
            running -= 1
            // The real client throws for everything but 2xx.
            guard status == 200 else { throw HTTPClientError.unexpectedStatus(status) }
            return HTTPFetchResult(statusCode: status, data: body)
        }
    }

    private static func title(_ title: String, original: Bool = false, votes: Int = 1, locked: Bool = false) -> String {
        #"{"title":"\#(title)","original":\#(original),"votes":\#(votes),"locked":\#(locked),"UUID":"x"}"#
    }

    private static func video(_ titles: String..., id: String = videoID) -> String {
        #""\#(id)":{"titles":[\#(titles.joined(separator: ","))],"thumbnails":[],"casualVotes":[],"randomTime":0.5,"videoDuration":null}"#
    }

    private func service(_ server: Server, pause: VideoTitlesPause = VideoTitlesPause(), now: @escaping @Sendable () -> Date = { Date() }) -> VideoTitlesService {
        VideoTitlesService(httpClient: server, pause: pause, now: now)
    }

    private func better(_ titles: String...) -> String? {
        let body = "{" + #""\#(Self.videoID)":{"titles":[\#(titles.joined(separator: ","))]}"# + "}"
        return VideoTitlesService.titles(in: Data(body.utf8), videoIDs: [Self.videoID])[Self.videoID]
    }

    private static func ids(_ count: Int) -> [String] { (0 ..< count).map { String(format: "video%06d", $0) } }

    @Test("Only four characters of the ID's hash leave the device, and only the video asked for comes back")
    func requestHidesTheVideo() async throws {
        let server = Server("{\(Self.video(Self.title("Calm"))),\(Self.video(Self.title("Another"), id: "AAAAAAAAAAA"))}")
        #expect(await service(server).titles(videoIDs: [Self.videoID]) == [Self.videoID: "Calm"])
        #expect(await server.asked.map(\.absoluteString) == ["https://api.sponsor.ajay.app/api/branding/5f6b"])
    }

    @Test("Nothing is asked for what is not a video's ID", arguments: ["", "short", "dQw4w9WgXcQ/../x", "dQw4w9WgXc\"", "dQw4w9WgXcQQ", "dQw4w9WgXé"])
    func badIDs(id: String) async {
        let server = Server()
        #expect(await service(server).titles(videoIDs: [id]).isEmpty)
        #expect(await server.asked.isEmpty)
    }

    @Test("Videos with the same hash beginning share a request, and a video asked for twice counts once")
    func sharedRequests() async throws {
        // Two IDs with the same beginning: among 1000 there are surely some.
        let byHash = Dictionary(grouping: Self.ids(1000)) { Data($0.utf8).sha256Hex.prefix(4) }
        let pair = try #require(byHash.values.first { $0.count == 2 })
        let server = Server("{\(Self.video(Self.title("One"), id: pair[0])),\(Self.video(Self.title("Two"), id: pair[1]))}")
        #expect(await service(server).titles(videoIDs: pair + pair) == [pair[0]: "One", pair[1]: "Two"])
        #expect(await server.asked.count == 1)
    }

    @Test("At most 20 videos for each call, and 4 requests at a time")
    func limits() async {
        let server = Server()
        _ = await service(server).titles(videoIDs: Self.ids(50))
        #expect(await server.asked.count == 20)
        #expect(await server.mostAtOnce <= 4)
    }

    @Test("The first title counts if it is locked or not voted down, and an original one means YouTube's own")
    func choosesTheTitle() {
        #expect(better(Self.title("Calm", votes: 0)) == "Calm")
        #expect(better(Self.title("Calm", votes: -1)) == nil)
        #expect(better(Self.title("Calm", votes: -1), Self.title("Second", votes: 5)) == nil)
        #expect(better(Self.title("Calm", votes: -1, locked: true)) == "Calm")
        #expect(better(Self.title("As it was", original: true), Self.title("Calm")) == nil)
        #expect(better() == nil)
    }

    @Test("A damaged video does not cost the others their titles", arguments: [#"{"titles":[{"title":5}]}"#, "null", "[]", #"{"titles":"no"}"#, "{}"])
    func damagedVideo(damaged: String) {
        let body = Data("{\"AAAAAAAAAAA\":\(damaged),\(Self.video(Self.title("Calm")))}".utf8)
        #expect(VideoTitlesService.titles(in: body, videoIDs: ["AAAAAAAAAAA", Self.videoID]) == [Self.videoID: "Calm"])
    }

    @Test("Damaged and huge answers give no titles", arguments: ["", "<html>", "[]", "{" + String(repeating: " ", count: VideoTitlesService.maxAnswerBytes) + "}"])
    func damagedAnswers(body: String) async {
        #expect(await service(Server(body)).titles(videoIDs: [Self.videoID]).isEmpty)
    }

    @Test("Titles are cleaned", arguments: [
        (">iPhone review: is >this > >>that a>b?", "iPhone review: is this > that a>b?"),
        ("  Two\n lines\tand\u{0}\u{7} a bell ", "Two lines and a bell"),
        ("Turned \u{202E}around\u{202C} \u{2066}text\u{2069}\u{FEFF}", "Turned around text"),
        ("Family 👨‍👩‍👧 and می‌خواهم", "Family 👨‍👩‍👧 and می‌خواهم"),
        ("<img src=x onerror=alert(1)>", "<img src=x onerror=alert(1)>"), // Text stays text: the page writes it as such.
        ("", nil), (" \n ", nil), ("\u{202E}\u{200B}", nil), (">", ">"),
    ])
    func cleans(title: String, expected: String?) {
        #expect(VideoTitlesService.clean(title) == expected)
    }

    @Test("Long titles are cut, also those made of a few endless characters")
    func cutsLongTitles() throws {
        let fits = String(repeating: "a", count: 200)
        #expect(VideoTitlesService.clean(fits) == fits)
        #expect(VideoTitlesService.clean(fits + "b") == String(repeating: "a", count: 199) + "…")
        let stacked = try #require(VideoTitlesService.clean("ok " + String(repeating: "e\u{301}\u{302}\u{303}", count: 500)))
        #expect(stacked.unicodeScalars.count <= 200)
        #expect(stacked.hasSuffix("…"))
        #expect(VideoTitlesService.clean("ok e" + String(repeating: "\u{301}", count: 5000)) == "ok…")
        #expect(VideoTitlesService.clean("e" + String(repeating: "\u{301}", count: 5000)) == nil)
    }

    @Test("404 costs only the video asked for; another error ends the round")
    func errors() async {
        let unknown = Server(status: 404)
        #expect(await service(unknown).titles(videoIDs: Self.ids(20)).isEmpty)
        #expect(await unknown.asked.count == 20)
        let broken = Server(status: 500)
        #expect(await service(broken).titles(videoIDs: Self.ids(20)).isEmpty)
        #expect(await broken.asked.count == 4)
    }

    @Test("After too many requests the server is left alone, longer each time, and also by a new service")
    func backsOff() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let pause = VideoTitlesPause()
        let server = Server("{\(Self.video(Self.title("Calm")))}", status: 429)
        /// Whether the server is asked at this moment.
        func asks(after seconds: TimeInterval) async -> Bool {
            let before = await server.asked.count
            _ = await service(server, pause: pause) { start + seconds }.titles(videoIDs: [Self.videoID])
            return await server.asked.count > before
        }
        #expect(await asks(after: 0))
        #expect(await !asks(after: 59))
        #expect(await asks(after: 60)) // Too many again: now two minutes.
        #expect(await !asks(after: 179))
        await server.answer(with: 200)
        #expect(await asks(after: 180))
        await server.answer(with: 429)
        #expect(await asks(after: 181)) // It answered in between, so a minute again.
        #expect(await !asks(after: 240))
        #expect(await asks(after: 241))
    }

    @Test("The pause never lasts longer than an hour")
    func longestPause() async {
        let pause = VideoTitlesPause()
        var now = Date(timeIntervalSince1970: 0)
        for _ in 0 ..< 20 {
            await pause.start(at: now)
            #expect(await pause.isOn(at: now))
            now += VideoTitlesPause.longest
            #expect(await !pause.isOn(at: now))
        }
    }
}
