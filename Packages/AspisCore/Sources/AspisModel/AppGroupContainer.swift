// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Resolves the shared App Group container used to exchange compiled rules and configuration
/// between the host app, background tasks, and all app extensions.
public struct AppGroupContainer: Sendable {
    public let baseURL: URL
    /// `true` if `containerURL(forSecurityApplicationGroupIdentifier:)` returned `nil`
    /// (for example in unsigned CI/SwiftPM runs) and storage fell back to local Application Support.
    public let isUsingFallbackStorage: Bool

    public init(
        baseURL: URL,
        isUsingFallbackStorage: Bool = false
    ) {
        self.baseURL = baseURL
        self.isUsingFallbackStorage = isUsingFallbackStorage
    }

    public static func shared(bundle: Bundle = .main) -> AppGroupContainer {
        let files = FileManager.default
        let group = ContentBlockerSlot.resolvedAppGroupIdentifier(bundle: bundle)
        if let container = files.containerURL(forSecurityApplicationGroupIdentifier: group) {
            return AppGroupContainer(baseURL: container)
        }
        // Fallback for unsigned CI tests, previews, or unentitled local SwiftPM runs
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? files.temporaryDirectory
        return AppGroupContainer(
            baseURL: support.appendingPathComponent("Aspis", isDirectory: true),
            isUsingFallbackStorage: true
        )
    }

    public var compiledRulesDirectory: URL {
        baseURL.appendingPathComponent("CompiledRules", isDirectory: true)
    }

    public var filterListsDirectory: URL {
        baseURL.appendingPathComponent("FilterLists", isDirectory: true)
    }

    public var configurationFileURL: URL {
        baseURL.appendingPathComponent("config.json", isDirectory: false)
    }

    /// Exists while blocking is switched off. The content blockers look only at this, because they have too little memory
    /// and code to read the settings. `AspisStore` keeps it in step with `isBlockingOn` in `config.json`.
    public var blockingOffMarkerURL: URL {
        baseURL.appendingPathComponent("blocking-off", isDirectory: false)
    }

    public var isBlockingOff: Bool { FileManager.default.fileExists(atPath: blockingOffMarkerURL.path) }

    public func compiledSlotURL(for slot: ContentBlockerSlot) -> URL {
        compiledRulesDirectory.appendingPathComponent(slot.compiledFileName, isDirectory: false)
    }

    /// Rebuildable state about the files in this directory; excluded from backups together with them.
    public var derivedStateFileURL: URL {
        compiledRulesDirectory.appendingPathComponent("derived-state.json", isDirectory: false)
    }

    public var webExtensionBundleFileURL: URL {
        compiledRulesDirectory.appendingPathComponent("web-extension-rules.json", isDirectory: false)
    }

    public var dnsBlocklistFileURL: URL {
        compiledRulesDirectory.appendingPathComponent("dns-blocklist.txt", isDirectory: false)
    }

    /// Compact `mmap`-searchable binary DNS domain table (blocked + filter-list allowed + SHA-256).
    public var dnsBlocklistBinaryURL: URL {
        compiledRulesDirectory.appendingPathComponent("dns-blocklist.bin", isDirectory: false)
    }

    public func rawFilterListURL(for listID: String) -> URL {
        let sanitized = listID.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        return filterListsDirectory.appendingPathComponent("\(sanitized).txt", isDirectory: false)
    }

    public func ensureDirectoriesExist() throws {
        for directory in [baseURL, compiledRulesDirectory, filterListsDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        // App Store Guideline 2.23: large re-downloadable filter lists & compiled rule JSONs
        // must be excluded from iCloud / Time Machine backups.
        excludeFromBackup(compiledRulesDirectory)
        excludeFromBackup(filterListsDirectory)
    }

    private func excludeFromBackup(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }
}
