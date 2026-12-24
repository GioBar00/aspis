// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A copy of the settings from before many of them changed at once: something came from iCloud, a backup was restored,
/// or they were reset.
public struct EarlierSettings: Identifiable, Hashable, Sendable {
    private static let maxCopies = 5

    public let date: Date
    let url: URL
    public var id: URL { url }

    public func backup() throws -> Data { try Data(contentsOf: url) }

    /// The newest first.
    public static func all(in container: AppGroupContainer) -> [EarlierSettings] {
        let files = try? FileManager.default.contentsOfDirectory(at: folder(in: container), includingPropertiesForKeys: nil)
        return (files ?? []).compactMap { url in
            Double(url.deletingPathExtension().lastPathComponent).map { EarlierSettings(date: Date(timeIntervalSince1970: $0 / 1_000), url: url) }
        }
        .sorted { $0.date > $1.date }
    }

    static func keep(_ configuration: AspisConfiguration, in container: AppGroupContainer) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder(in: container), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let name = "\(Int(Date.now.timeIntervalSince1970 * 1_000)).json"
        try encoder.encode(AspisBackup(from: configuration))
            .write(to: folder(in: container).appendingPathComponent(name), options: .atomic)
        for old in all(in: container).dropFirst(maxCopies) { try? files.removeItem(at: old.url) }
    }

    private static func folder(in container: AppGroupContainer) -> URL {
        container.baseURL.appendingPathComponent("EarlierSettings", isDirectory: true)
    }
}
