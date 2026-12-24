// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import os

/// Asks Return YouTube Dislike for the estimated number of dislikes of a YouTube video.
///
/// The service has no way to ask without the video's real ID. Nothing is kept: it would be a list of watched videos.
/// Its limits are 100 requests per minute and 10,000 per day, and it asks to stop for a while after status 429.
struct VideoDislikesService: Sendable {
    /// There is no second address on purpose: the app names this server where people turn the add-on on.
    static let server = "https://returnyoutubedislikeapi.com"
    /// An answer has about 200 bytes.
    static let maxAnswerBytes = 16 * 1_024
    static let pauseAfterTooMany = Duration.seconds(5 * 60)

    /// Until when nothing is sent. Shared by all services of the process, because the limit counts for the device.
    final class Pause: Sendable {
        static let shared = Pause()
        private let end = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)

        func isOver(at now: ContinuousClock.Instant) -> Bool { end.withLock { $0.map { now >= $0 } ?? true } }
        func start(until later: ContinuousClock.Instant) { end.withLock { $0 = later } }
    }

    let httpClient: any HTTPFetching
    var pause = Pause.shared
    var now: @Sendable () -> ContinuousClock.Instant = { .now }

    static func requestURL(videoID: String) -> URL? {
        guard SponsorPartsService.isVideoID(videoID) else { return nil }
        return URL(string: "\(server)/votes?videoId=\(videoID)")
    }

    /// `nil` means that nothing is known about this video.
    func dislikes(videoID: String) async throws -> Int? {
        guard let url = Self.requestURL(videoID: videoID) else { return nil }
        guard pause.isOver(at: now()) else { throw HTTPClientError.unexpectedStatus(429) }
        let answer: HTTPFetchResult
        do {
            answer = try await httpClient.fetch(url: url, etag: nil, lastModified: nil, allowExpensiveNetwork: true)
        } catch HTTPClientError.unexpectedStatus(404) {
            return nil
        } catch HTTPClientError.unexpectedStatus(429) {
            pause.start(until: now().advanced(by: Self.pauseAfterTooMany))
            throw HTTPClientError.unexpectedStatus(429)
        }
        guard answer.data.count <= Self.maxAnswerBytes else { throw HTTPClientError.payloadTooLarge(answer.data.count) }
        return try Self.dislikes(in: answer.data, videoID: videoID)
    }

    static func dislikes(in data: Data, videoID: String) throws -> Int? {
        struct Votes: Decodable {
            let id: String
            let dislikes: Int
            let deleted: Bool?
        }
        let votes = try JSONDecoder().decode(Votes.self, from: data)
        guard votes.id == videoID, votes.deleted != true else { return nil }
        guard votes.dislikes >= 0 else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "A negative number of dislikes"))
        }
        return votes.dislikes
    }
}
