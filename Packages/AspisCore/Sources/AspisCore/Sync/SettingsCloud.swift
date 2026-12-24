// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// The user's own place in iCloud, as sync needs it. The app has the real one, tests and simulated devices have their own.
/// Everything throws `SyncProblem`.
public protocol SettingsCloud: Sendable {
    /// Something that differs between two iCloud accounts.
    func account() async throws -> String
    /// The parts that are there. `nil` if there is no place for them, because nothing was ever saved or it was deleted.
    func load(_ parts: [SyncedPart]) async throws -> [SyncedPart: CloudCopy]?
    func createPlace() async throws
    /// - Parameter old: What the new data was made from.
    /// - Returns: `false`, and saves nothing, if another device saved something else meanwhile.
    func save(_ data: Data, as part: SyncedPart, replacing old: CloudCopy?) async throws -> Bool
    func deleteEverything() async throws
}

public struct CloudCopy: Sendable {
    public let data: Data
    /// What the cloud needs to know which state this is.
    public let version: Data

    public init(data: Data, version: Data) {
        self.data = data
        self.version = version
    }
}

public enum SyncProblem: Error, Equatable, Sendable {
    case signedOut
    /// No connection, or iCloud is busy.
    case unreachable
    case storageFull
    case tooLarge
    /// This version cannot read what a newer one saved.
    case needsNewerVersion
    /// The copy in iCloud is gone or belongs to another account. Sync is off now, so that it does not come back by itself.
    case turnedOff
    case other(String)
}
