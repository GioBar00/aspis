// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Foundation

/// How long Aspis is paused on a website.
public enum PauseLength: String, CaseIterable, Sendable {
    case hour, untilTomorrow
    /// Until someone resumes it.
    case always

    public func end(from now: Date = .now, in calendar: Calendar = .current) -> Date? {
        switch self {
        case .hour: now.addingTimeInterval(3_600)
        // Not at midnight: who is still up then would get only minutes.
        case .untilTomorrow: calendar.nextDate(after: now, matching: DateComponents(hour: 4), matchingPolicy: .nextTime)
        case .always: nil
        }
    }
}

/// A website Aspis is paused on, and until when.
public struct PausedWebsite: Identifiable, Hashable, Sendable {
    public let website: String
    public let end: Date?
    public var id: String { website }
}

/// A pause with an end is kept apart from the others (`pauseEnds`): it is about now and about this device, so neither a backup nor
/// iCloud has it. Whoever looks first after its end takes it away: the app, its work in the background, or Aspis: Extra.
public extension AspisConfiguration {
    /// All websites Aspis is paused on.
    var pausedWebsites: [String] { Set(allowlistedDomains).union(pauseEnds.keys).sorted() }

    var pauses: [PausedWebsite] { pausedWebsites.map { PausedWebsite(website: $0, end: pauseEnds[$0]) } }

    func isPaused(on website: String) -> Bool { pausedWebsites.contains { DomainNormalizer.domain(website, matchesScope: $0) } }

    /// Pausing or resuming `news.example.com`. A pause of `example.com` ends with it, or nothing would change there.
    mutating func setPaused(_ isPaused: Bool, on website: String) {
        if isPaused {
            allowlistedDomains = Set(allowlistedDomains + [website]).sorted()
            pauseEnds[website] = nil
        } else {
            allowlistedDomains.removeAll { DomainNormalizer.domain(website, matchesScope: $0) }
            pauseEnds = pauseEnds.filter { !DomainNormalizer.domain(website, matchesScope: $0.key) }
        }
    }

    /// When Aspis goes on there. `nil` also if only someone can end the pause.
    func pauseEnd(on website: String) -> Date? {
        let ends = pausedWebsites.filter { DomainNormalizer.domain(website, matchesScope: $0) }.map { pauseEnds[$0] }
        return ends.contains(nil) ? nil : ends.compactMap(\.self).max()
    }

    /// Gives the pauses that apply there this end, or pauses the website until then if there is none.
    mutating func setPauseEnd(_ end: Date?, on website: String) {
        let paused = pausedWebsites.filter { DomainNormalizer.domain(website, matchesScope: $0) }
        for website in paused.isEmpty ? [website] : paused {
            guard let end else { setPaused(true, on: website); continue }
            allowlistedDomains.removeAll { $0 == website }
            pauseEnds[website] = end
        }
    }

    var nextPauseEnd: Date? { pauseEnds.values.min() }

    /// Takes away the pauses that are over. Returns whether there was one.
    @discardableResult
    mutating func endPauses(at now: Date = .now) -> Bool {
        guard let nextPauseEnd, nextPauseEnd <= now else { return false }
        pauseEnds = pauseEnds.filter { $0.value > now }
        return true
    }
}
