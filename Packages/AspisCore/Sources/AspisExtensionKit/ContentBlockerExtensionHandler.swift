// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@_exported import AspisModel
import Foundation
import OSLog
#if os(macOS)
// macOS hands an app extension Safari's request only when AppKit is loaded in it. Without AppKit the
// extension starts, logs "external subsystem [NSSharingService_Subsystem] not present", and
// `beginRequest` is never called, so Safari gets no rules. Importing AppKit links it into each blocker.
import AppKit
#endif

/// Ultra-lightweight, zero-bloat handler called by all five Safari Content Blocker `.appex` targets.
///
/// Links only `AspisModel`, Foundation and (on macOS) AppKit — no `AspisCore`, `AspisDNS`,
/// `FoundationModels`, or `NetworkExtension`, keeping each Content Blocker `.appex` minimal.
public enum ContentBlockerExtensionHandler {
    private static let inertSentinelJSON = Data(
        "[{\"action\":{\"type\":\"block\"},\"trigger\":{\"url-filter\":\"^https?://aspis-noop\\\\.invalid/\"}}]".utf8
    )

    public static func handleRequest(
        for slot: ContentBlockerSlot,
        context: NSExtensionContext,
        bundle: Bundle
    ) {
        let container = AppGroupContainer.shared(bundle: bundle)

        var attachment: NSItemProvider?
        if let rules = rules(for: slot, in: container, starterRules: bundle.url(forResource: "blockerList", withExtension: "json")),
           let provider = NSItemProvider(contentsOf: rules)
        {
            log(slot: slot, source: rules.lastPathComponent, url: rules, fallback: container.isUsingFallbackStorage)
            attachment = provider
        } else {
            log(slot: slot, source: container.isBlockingOff ? "nothing, blocking is off" : "inert sentinel rule", url: nil,
                fallback: container.isUsingFallbackStorage)
            // Last-resort inert sentinel rule so Safari never receives an empty/invalid attachment
            let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent(slot.compiledFileName)
            if (try? inertSentinelJSON.write(to: tmpURL, options: .atomic)) != nil {
                attachment = NSItemProvider(contentsOf: tmpURL)
            }
        }

        let item = NSExtensionItem()
        if let attachment {
            item.attachments = [attachment]
        }
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }

    /// The compiled rules, or the starter rules in the extension until there are any. Nil for the rule that blocks nothing.
    static func rules(for slot: ContentBlockerSlot, in container: AppGroupContainer, starterRules: URL?) -> URL? {
        if container.isBlockingOff { return nil }
        return [container.compiledSlotURL(for: slot), starterRules].compactMap(\.self).first(where: isNonEmptyJSONFile)
    }

    private static func log(slot: ContentBlockerSlot, source: String, url: URL?, fallback: Bool) {
        let size = url.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? NSNumber }?.intValue ?? 0
        AspisLog.safari.notice(
            "Content blocker \(slot.rawValue, privacy: .public) serves \(source, privacy: .public) (\(size, privacy: .public) bytes, app group \(fallback ? "unavailable" : "available", privacy: .public))"
        )
    }

    /// Cheap O(1) structural guard: ensures that the file starts with '[' and ends with ']' (skipping whitespace)
    /// without loading a 10+ MB rule file into the Content Blocker extension's tight memory budget.
    private static func isNonEmptyJSONFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }

        guard let size = try? handle.seekToEnd(), size > 2,
              (try? handle.seek(toOffset: size - min(64, size))) != nil,
              let tail = try? handle.readToEnd(),
              tail.last(where: { !isASCIIWhitespace($0) }) == UInt8(ascii: "]"),
              (try? handle.seek(toOffset: 0)) != nil,
              let head = try? handle.read(upToCount: 64)
        else { return false }
        return head.first(where: { !isASCIIWhitespace($0) }) == UInt8(ascii: "[")
    }

    private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09
    }
}
