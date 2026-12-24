// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import os
import Testing

@Suite("Add-ons: dislikes on YouTube")
struct VideoDislikesTests {
    private static let videoID = "dQw4w9WgXcQ"

    private actor Server: HTTPFetching {
        private(set) var asked: [URL] = []
        private var status: Int
        private let body: Data

        init(_ body: String = "", status: Int = 200) {
            self.body = Data(body.utf8)
            self.status = status
        }

        func answer(with status: Int) { self.status = status }

        func fetch(url: URL, etag: String?, lastModified: String?, allowExpensiveNetwork: Bool) async throws -> HTTPFetchResult {
            asked.append(url)
            // The real client throws for everything but 2xx.
            guard status == 200 else { throw HTTPClientError.unexpectedStatus(status) }
            return HTTPFetchResult(statusCode: status, data: body)
        }
    }

    private static func votes(_ dislikes: String = "498153", id: String = videoID, deleted: Bool = false) -> String {
        #"{"id":"\#(id)","dateCreated":"2026-12-23T10:00:00Z","likes":27326,"dislikes":\#(dislikes),"rating":1.21,"viewCount":3149885,"deleted":\#(deleted)}"#
    }

    /// Each with a pause of its own, so that tests do not stop one another.
    private func service(_ server: Server) -> VideoDislikesService {
        VideoDislikesService(httpClient: server, pause: .init())
    }

    @Test("The number of the video, asked for once and with nothing but its ID")
    func number() async throws {
        let server = Server(Self.votes())
        #expect(try await service(server).dislikes(videoID: Self.videoID) == 498_153)
        #expect(await server.asked.map(\.absoluteString) == ["https://returnyoutubedislikeapi.com/votes?videoId=dQw4w9WgXcQ"])
    }

    @Test("Nothing is asked for what is not a video's ID", arguments: ["", "short", "dQw4w9WgXcQ&x=1", "dQw4w9WgXc/", "dQw4w9WgXc\n", "dQw4w9WgXcé"])
    func badIDs(id: String) async throws {
        let server = Server(Self.votes())
        #expect(try await service(server).dislikes(videoID: id) == nil)
        #expect(await server.asked.isEmpty)
    }

    @Test("Nothing is known: an unknown or deleted video, or an answer for another one")
    func nothingKnown() async throws {
        for server in [Server(status: 404), Server(Self.votes(deleted: true)), Server(Self.votes(id: "AAAAAAAAAAA"))] {
            #expect(try await service(server).dislikes(videoID: Self.videoID) == nil)
        }
        #expect(try await service(Server(Self.votes("0"))).dislikes(videoID: Self.videoID) == 0, "none is a number too")
    }

    @Test("Damaged answers are errors", arguments: ["", "<html>", "{}", "[]", votes("-1"), votes("1.5"), votes("null"), votes("\"7\""), votes("99999999999999999999")])
    func damaged(body: String) async throws {
        await #expect(throws: (any Error).self) { try await service(Server(body)).dislikes(videoID: Self.videoID) }
    }

    @Test("So are a huge answer and other statuses, which do not stop the next question")
    func otherErrors() async throws {
        let huge = Server(Self.votes() + String(repeating: " ", count: VideoDislikesService.maxAnswerBytes))
        await #expect(throws: HTTPClientError.self) { try await service(huge).dislikes(videoID: Self.videoID) }

        let server = Server(Self.votes(), status: 500)
        // Not called `service`: Swift 6.1 would then take the call of the function above for this variable.
        let sameService = service(server)
        await #expect(throws: HTTPClientError.unexpectedStatus(500)) { try await sameService.dislikes(videoID: Self.videoID) }
        await server.answer(with: 200)
        #expect(try await sameService.dislikes(videoID: Self.videoID) == 498_153)
    }

    @Test("After too many requests nothing is sent for a while, also by another service with the same pause")
    func tooMany() async throws {
        let clock = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
        let pause = VideoDislikesService.Pause()
        let server = Server(Self.votes(), status: 429)
        let first = VideoDislikesService(httpClient: server, pause: pause, now: { clock.withLock { $0 } })
        let second = VideoDislikesService(httpClient: server, pause: pause, now: { clock.withLock { $0 } })

        await #expect(throws: HTTPClientError.unexpectedStatus(429)) { try await first.dislikes(videoID: Self.videoID) }
        await server.answer(with: 200)
        clock.withLock { $0 += VideoDislikesService.pauseAfterTooMany - .seconds(1) }
        await #expect(throws: HTTPClientError.unexpectedStatus(429)) { try await first.dislikes(videoID: Self.videoID) }
        await #expect(throws: HTTPClientError.unexpectedStatus(429)) { try await second.dislikes(videoID: Self.videoID) }
        #expect(await server.asked.count == 1)

        clock.withLock { $0 += .seconds(1) }
        #expect(try await second.dislikes(videoID: Self.videoID) == 498_153)
        #expect(await server.asked.count == 2)
    }
}
