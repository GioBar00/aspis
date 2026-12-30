// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Foundation

/// A filter list from a file someone chose. Aspis keeps a copy, which belongs to this device: nothing updates it, and it is neither in iCloud nor
/// in a backup.
public struct FileList: Equatable, Sendable {
    /// The list's own title, or the name of the file.
    public let name: String
    public let text: String

    /// `nil` for what is no text with rules, or larger than a list from a server may be.
    public init?(contentsOf url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= EphemeralHTTPSClient.maxPayloadBytes,
              let data = try? Data(contentsOf: url), !data.contains(0), let text = String(data: data, encoding: .utf8),
              FilterListContentCheck.rejection(of: text, replacing: nil, requiresExpandedIncludes: false, acceptsShortList: true) == nil
        else { return nil }
        let title = FilterPreprocessor.extractMetadata(from: text).title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = String((title.isEmpty ? url.deletingPathExtension().lastPathComponent : title).prefix(100))
        self.text = text
    }
}

extension CustomSubscription {
    /// From a file: no server has it.
    public var isFile: Bool { urlString.isEmpty }

    /// Under which its text and its state are stored.
    public var listID: String { "custom-\(id)" }
}

extension AspisStore {
    /// Keeps the text, and returns what to change in the settings. A list from a file with the same name is replaced.
    public func keep(_ file: FileList, as name: String, slot: ContentBlockerSlot) async throws -> @Sendable (inout AspisConfiguration) -> Void {
        let old = await loadConfiguration().customSubscriptions.first { $0.isFile && $0.name == name }
        let list = CustomSubscription(id: old?.id ?? UUID().uuidString.lowercased(), name: name, urlString: "", slot: slot, addedAt: old?.addedAt ?? .now)
        try await saveRawFilterList(file.text, listID: list.listID)
        var state = ListSyncState(listID: list.listID)
        state.contentSHA256 = Data(file.text.utf8).sha256Hex
        state.byteCount = file.text.utf8.count
        state.lastUpdatedAt = .now
        return { [state] settings in
            if let index = settings.customSubscriptions.firstIndex(where: { $0.id == list.id }) {
                settings.customSubscriptions[index] = list
            } else {
                settings.customSubscriptions.append(list)
            }
            settings.listStates[list.listID] = state
            settings.usesOwnRules = true
            settings.compilerRevision = nil // Also the same choice may have another text now.
        }
    }
}
