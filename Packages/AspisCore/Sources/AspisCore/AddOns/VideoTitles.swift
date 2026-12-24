// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Asks DeArrow for the titles people voted for, for videos whose own title promises too much.
///
/// Only the first characters of a hash of each video's ID are sent, which very many videos share. The server answers with
/// every video among them, and the right ones are picked here. Nothing is kept: it would be a list of the videos someone saw.
struct VideoTitlesService: Sendable {
    /// The same server as for Skip Sponsors (`SponsorPartsService.server`), without Cloudflare.
    static let server = SponsorPartsService.server
    static let hashLength = 4
    static let maxVideos = 20
    static let maxRequestsAtOnce = 4
    static let maxAnswerBytes = 1_024 * 1_024
    /// YouTube allows 100 characters. Counted in Unicode scalars, because one character may be made of any number of them.
    static let maxTitleLength = 200

    let httpClient: any HTTPFetching
    /// Shared, because the app makes a new service now and then.
    var pause = VideoTitlesPause.shared
    var now: @Sendable () -> Date = { Date() }

    /// The better titles of these videos. A video is missing if it has none, or if asking for it failed.
    func titles(videoIDs: [String]) async -> [String: String] {
        var seen = Set<String>()
        let videos = videoIDs.filter { SponsorPartsService.isVideoID($0) && seen.insert($0).inserted }.prefix(Self.maxVideos)
        var byHash: [String: [String]] = [:]
        var waiting: ArraySlice<String> = [] // In the order the page named the videos: from top to bottom.
        for video in videos {
            let hash = String(Data(video.utf8).sha256Hex.prefix(Self.hashLength))
            if byHash[hash] == nil { waiting.append(hash) }
            byHash[hash, default: []].append(video)
        }

        return await withTaskGroup(of: [String: String]?.self) { group in
            func askNext() {
                guard let hash = waiting.popFirst(), let videos = byHash[hash] else { return }
                group.addTask { await ask(hash: hash, videoIDs: videos) }
            }
            for _ in 0 ..< Self.maxRequestsAtOnce { askNext() }
            var titles: [String: String] = [:]
            for await answer in group {
                if let answer {
                    titles.merge(answer) { $1 }
                    askNext()
                } else {
                    waiting = [] // The server or the network has a problem: do not ask it for the rest.
                }
            }
            return titles
        }
    }

    /// `nil` if the server gave no answer.
    private func ask(hash: String, videoIDs: [String]) async -> [String: String]? {
        guard await !pause.isOn(at: now()), let url = URL(string: "\(Self.server)/api/branding/\(hash)") else { return nil }
        do {
            let answer = try await httpClient.fetch(url: url, etag: nil, lastModified: nil, allowExpensiveNetwork: true)
            await pause.serverAnswered()
            guard answer.data.count <= Self.maxAnswerBytes else { return [:] }
            return Self.titles(in: answer.data, videoIDs: videoIDs)
        } catch HTTPClientError.unexpectedStatus(404) {
            return [:] // Nobody sent in anything for a video whose hash starts like this.
        } catch HTTPClientError.unexpectedStatus(429) {
            await pause.start(at: now())
            return nil
        } catch {
            return nil
        }
    }

    static func titles(in data: Data, videoIDs: [String]) -> [String: String] {
        guard let videos = try? JSONDecoder().decode(Answer.self, from: data).videos else { return [:] }
        return videos.filter { videoIDs.contains($0.key) }.compactMapValues { video in
            // The best one comes first. With fewer votes than 0 nobody has confirmed it yet, and then neither the next ones.
            guard let best = video.titles.first, best.locked || best.votes >= 0, !best.original else { return nil }
            return clean(best.title)
        }
    }

    /// This text comes from strangers.
    static func clean(_ title: String) -> String? {
        // Control characters, and invisible ones such as those that turn the direction of the text around. Joiners stay: some
        // languages and emoji need them.
        let allowed = title.unicodeScalars.prefix(4 * maxTitleLength).filter { scalar in
            scalar.properties.isWhitespace || scalar == "\u{200C}" || scalar == "\u{200D}"
                || !CharacterSet.controlCharacters.contains(scalar)
        }
        let words = String(String.UnicodeScalarView(allowed))
            // A ">" before a word is a hint for DeArrow's own formatting.
            .replacing(/(^|\s)>+(?=\S)/) { $0.output.1 }
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        guard words.unicodeScalars.count > maxTitleLength else { return words }
        var cut = ""
        var length = 0
        for character in words {
            length += character.unicodeScalars.count
            guard length < maxTitleLength else { break }
            cut.append(character)
        }
        return cut.isEmpty ? nil : cut.trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Video → its titles. One damaged video does not cost the others theirs.
    private struct Answer: Decodable {
        struct Video: Decodable {
            struct Title: Decodable {
                let title: String
                let original: Bool
                let votes: Int
                let locked: Bool
            }
            let titles: [Title]
        }
        struct Lenient: Decodable {
            let video: Video?
            init(from decoder: any Decoder) throws { video = try? Video(from: decoder) }
        }
        let videos: [String: Video]
        init(from decoder: any Decoder) throws {
            videos = try decoder.singleValueContainer().decode([String: Lenient].self).compactMapValues(\.video)
        }
    }
}

/// Leaves the server alone after it said that these are too many requests: for a minute, then twice as long each time, up to an hour.
actor VideoTitlesPause {
    static let shared = VideoTitlesPause()
    static let shortest: TimeInterval = 60
    static let longest: TimeInterval = 3600

    private var end = Date.distantPast
    private var length: TimeInterval = 0

    func isOn(at now: Date) -> Bool { now < end }

    func start(at now: Date) {
        guard !isOn(at: now) else { return } // Several requests at once count as one.
        length = min(max(length * 2, Self.shortest), Self.longest)
        end = now.addingTimeInterval(length)
    }

    func serverAnswered() { length = 0 }
}
