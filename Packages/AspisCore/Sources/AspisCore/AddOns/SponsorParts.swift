// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A marked part of a video, in seconds.
struct SponsorPart: Equatable, Sendable {
    var start: Double
    var end: Double
    var category: SponsorCategory
}

struct SponsorParts: Equatable, Sendable {
    /// What volunteers marked, for the colours on YouTube's bar. Parts of different categories may overlap.
    var marks: [SponsorPart] = []

    /// What to skip: the marks without overlaps, so that no jump lands in the next part. A joined part counts as a sponsor if one is in it.
    var skips: [SponsorPart] {
        marks.joinedWhereOverlapping { $0 == .sponsor || $1 == .sponsor ? .sponsor : $0 }
    }
}

private extension [SponsorPart] {
    /// Expects the parts in the order of their start.
    func joinedWhereOverlapping(_ category: (SponsorCategory, SponsorCategory) -> SponsorCategory) -> [SponsorPart] {
        reduce(into: []) { joined, part in
            guard let last = joined.last, part.start <= last.end else { return joined.append(part) }
            joined[joined.count - 1].end = Swift.max(last.end, part.end)
            joined[joined.count - 1].category = category(last.category, part.category)
        }
    }
}

/// Asks SponsorBlock which parts of a YouTube video to skip.
///
/// Only the first characters of a hash of the video's ID are sent, which very many videos share. The server answers with
/// every marked video among them, and the right one is picked here. Nothing is kept: it would be a list of watched videos.
struct SponsorPartsService: Sendable {
    /// SponsorBlock's address without Cloudflare, which logs IP addresses. There is no second one on purpose: the app names
    /// this server where people turn the add-on on.
    static let server = "https://api.sponsor.ajay.app"
    static let hashLength = 5
    static let maxAnswerBytes = 1_024 * 1_024
    static let maxParts = 100
    /// How far the length of the marked video may be from that of the playing one. A larger difference means another cut of the
    /// video, or an advert in the same player.
    static let lengthTolerance = 2.0

    let httpClient: any HTTPFetching

    static func isVideoID(_ id: String) -> Bool {
        id.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil
    }

    static func requestURL(videoID: String, categories: [SponsorCategory]) -> URL? {
        let hash = Data(videoID.utf8).sha256Hex.prefix(hashLength)
        var components = URLComponents(string: "\(server)/api/skipSegments/\(hash)")
        components?.queryItems = [
            URLQueryItem(name: "service", value: "YouTube"),
            URLQueryItem(name: "actionTypes", value: #"["skip"]"#),
            URLQueryItem(name: "categories", value: "[\(categories.map { "\"\($0.rawValue)\"" }.joined(separator: ","))]")
        ]
        return components?.url
    }

    /// The marked parts of a video of this length.
    func parts(videoID: String, length: Double, categories: [SponsorCategory]) async throws -> SponsorParts {
        guard Self.isVideoID(videoID), length.isFinite, length > 0,
              let url = Self.requestURL(videoID: videoID, categories: categories) else { return SponsorParts() }
        let answer: HTTPFetchResult
        do {
            answer = try await httpClient.fetch(url: url, etag: nil, lastModified: nil, allowExpensiveNetwork: true)
        } catch HTTPClientError.unexpectedStatus(404) {
            return SponsorParts() // Nobody marked a video whose hash starts like this.
        }
        guard answer.data.count <= Self.maxAnswerBytes else { throw HTTPClientError.payloadTooLarge(answer.data.count) }
        return try Self.parts(in: answer.data, videoID: videoID, length: length, categories: categories)
    }

    static func parts(in data: Data, videoID: String, length: Double, categories: [SponsorCategory]) throws -> SponsorParts {
        struct Video: Decodable {
            struct Segment: Decodable {
                let segment: [Double]
                let category: String
                let actionType: String
                let videoDuration: Double?
            }
            let videoID: String
            let segments: [Segment]
        }
        let marked = try JSONDecoder().decode([Video].self, from: data).first { $0.videoID == videoID }?.segments ?? []
        let parts = marked.prefix(maxParts).compactMap { mark -> SponsorPart? in
            guard mark.actionType == "skip", mark.segment.count == 2,
                  let category = SponsorCategory(rawValue: mark.category), categories.contains(category) else { return nil }
            // 0 stands for a length nobody noted.
            let markedLength = mark.videoDuration ?? 0
            guard markedLength == 0 || abs(markedLength - length) <= lengthTolerance else { return nil }
            let start = mark.segment[0], end = min(mark.segment[1], length)
            guard start >= 0, end - start >= 1 else { return nil }
            return SponsorPart(start: start, end: end, category: category)
        }
        // Several people may have marked the same part.
        let marks = Dictionary(grouping: parts, by: \.category).values.flatMap { same in
            same.sorted { $0.start < $1.start }.joinedWhereOverlapping { category, _ in category }
        }
        return SponsorParts(marks: marks.sorted { ($0.start, $0.end) < ($1.start, $1.end) })
    }
}
