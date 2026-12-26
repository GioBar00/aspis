// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// Looks once a day whether there is a newer Aspis. It only says so and opens the page: people install it there.
@Observable
@MainActor
final class NewVersionService {
    /// Newer than this one, and nobody has skipped it.
    private(set) var offer: NewVersion?

    /// Whether it is the same version again, and only its build is new.
    var isOnlyNewBuild: Bool { offer.map { !$0.isNewer(than: installed) } ?? false }

    /// Whether this build knows where its new versions come from.
    var isAvailable: Bool { source != nil }

    @ObservationIgnored private let source: (any NewVersionSource)?
    @ObservationIgnored private let settings: LiveSettings
    @ObservationIgnored private let memory: UserDefaults
    @ObservationIgnored private let installed: String
    @ObservationIgnored private let installedBuild: String
    @ObservationIgnored private var isLooking = false

    private static let lookedAtKey = "aspis.lookedForVersionAt", foundKey = "aspis.foundVersion", skippedKey = "aspis.skippedVersion"
    private static let interval: TimeInterval = 86_400

    init(
        source: (any NewVersionSource)?, settings: LiveSettings, memory: UserDefaults,
        installed: String = Bundle.main.version, installedBuild: String = Bundle.main.build
    ) {
        self.source = source
        self.settings = settings
        self.memory = memory
        self.installed = installed
        self.installedBuild = installedBuild
    }

    /// Call it whenever the app opens or comes back, and when the setting changes.
    func look(now: Date = .now) async {
        guard let source, settings.configuration.updatePolicy.checksForNewVersions else { return offer = nil }
        showFound()
        let lookedAt = memory.object(forKey: Self.lookedAtKey) as? Date ?? .distantPast
        // A date in the future comes from a clock that was wrong.
        guard !isLooking, !(0..<Self.interval).contains(now.timeIntervalSince(lookedAt)) else { return }
        isLooking = true
        defer { isLooking = false }
        // Without a connection it looks again the next time. Nobody waits for it, so nobody needs to hear of it.
        do {
            let found = try await source.newest(now: now)
            memory.set(now, forKey: Self.lookedAtKey)
            if let found { memory.set(try JSONEncoder().encode(found), forKey: Self.foundKey) }
        } catch {
            return
        }
        showFound()
    }

    func skip() {
        memory.set(offer.map(Self.name(of:)), forKey: Self.skippedKey)
        offer = nil
    }

    /// What was found stays until it is installed, also when the app was closed meanwhile.
    private func showFound() {
        guard settings.configuration.updatePolicy.checksForNewVersions,
              let found = memory.data(forKey: Self.foundKey).flatMap({ try? JSONDecoder().decode(NewVersion.self, from: $0) }),
              found.isNewer(than: installed, build: installedBuild), Self.name(of: found) != memory.string(forKey: Self.skippedKey)
        else { return offer = nil }
        offer = found
    }

    private static func name(of version: NewVersion) -> String { version.build.map { "\(version.version) (\($0))" } ?? version.version }
}
