// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import WebKit

/// Result of verifying and (if needed) bisecting a Safari Content Blocker rule array against real WebKit.
public struct WebKitSanitizationResult: Sendable, Equatable {
    public let validRules: [SafariContentBlockerRule]
    public let droppedRules: [SafariContentBlockerRule]
    public let wasModified: Bool
}

/// Defense-in-depth WebKit Content Blocker bisection sanitizer.
///
/// If an upstream filter list ever sneaks a single rule past compile-time validation that
/// causes WebKit's `WKContentRuleListStore` / `SFContentBlockerManager` to reject an entire
/// 150k-rule slot, `WebKitRuleListBisector` binary-searches the rule array in O(k log n)
/// (even splitting chunked `css-display-none` selectors) to isolate and drop ONLY the exact
/// offending rule(s), keeping the remaining 99.99% of the slot active.
public enum WebKitRuleListBisector {
    /// Verifies `rules` against an isolated temporary `WKContentRuleListStore`.
    /// When WebKit rejects the batch, bisects to isolate and drop only invalid rules/selectors.
    @MainActor
    public static func sanitize(_ rules: [SafariContentBlockerRule]) async -> WebKitSanitizationResult {
        guard !rules.isEmpty else {
            return WebKitSanitizationResult(validRules: [.inertSentinel], droppedRules: [], wasModified: false)
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aspis-wk-bisect-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        guard let store = WKContentRuleListStore(url: tempDir) else {
            return WebKitSanitizationResult(validRules: rules, droppedRules: [], wasModified: false)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        var kept: [SafariContentBlockerRule] = []
        var dropped: [SafariContentBlockerRule] = []

        // Pass 1: Strip any invalid `css-display-none` selectors (splitting chunked selector lists
        // so 1 invalid CSS selector never invalidates valid sibling selectors in Safari's CSS parser).
        var preSanitized: [SafariContentBlockerRule] = []
        preSanitized.reserveCapacity(rules.count)
        for rule in rules {
            guard rule.action.type == .cssDisplayNone else {
                preSanitized.append(rule)
                continue
            }
            guard let rawSelector = rule.action.selector, !rawSelector.isEmpty else {
                dropped.append(rule)
                continue
            }
            let parts = splitTopLevelCSSSelectors(rawSelector)
            let selectors = parts.count > 1 ? parts : [rawSelector]
            let valid = selectors.filter {
                if CSSSelectorValidator.isValidWebKitSelector($0) { return true }
                dropped.append(hiding($0, like: rule))
                return false
            }
            if !valid.isEmpty { preSanitized.append(hiding(valid.joined(separator: ", "), like: rule)) }
        }

        // Pass 2: Compile against real `WKContentRuleListStore` and bisect if WebKit rejects any rule.
        await bisect(preSanitized[...], encoder: encoder, store: store, kept: &kept, dropped: &dropped)

        if kept.isEmpty {
            kept = [.inertSentinel]
        }
        return WebKitSanitizationResult(validRules: kept, droppedRules: dropped, wasModified: !dropped.isEmpty)
    }

    /// Adds the rules WebKit accepts to `kept`, and the others to `dropped`.
    @MainActor
    private static func bisect(
        _ slice: ArraySlice<SafariContentBlockerRule>,
        encoder: JSONEncoder,
        store: WKContentRuleListStore,
        kept: inout [SafariContentBlockerRule],
        dropped: inout [SafariContentBlockerRule]
    ) async {
        guard let first = slice.first else { return }
        if await compilesCleanly(Array(slice), encoder: encoder, store: store) {
            kept.append(contentsOf: slice)
            return
        }

        if slice.count == 1 {
            // If a single offending rule is a chunked `css-display-none`, bisect its selectors
            // so 1 bad selector never drops 249 good selectors!
            let parts = first.action.type == .cssDisplayNone ? splitTopLevelCSSSelectors(first.action.selector ?? "") : []
            guard parts.count > 1 else {
                dropped.append(first)
                return
            }
            var keptParts: [SafariContentBlockerRule] = []
            await bisect(
                parts.map { hiding($0, like: first) }[...],
                encoder: encoder, store: store, kept: &keptParts, dropped: &dropped
            )
            if !keptParts.isEmpty {
                kept.append(hiding(keptParts.compactMap(\.action.selector).joined(separator: ", "), like: first))
            }
            return
        }

        let mid = slice.startIndex + (slice.count / 2)
        await bisect(slice[..<mid], encoder: encoder, store: store, kept: &kept, dropped: &dropped)
        await bisect(slice[mid...], encoder: encoder, store: store, kept: &kept, dropped: &dropped)
    }

    @MainActor
    private static func compilesCleanly(
        _ rules: [SafariContentBlockerRule],
        encoder: JSONEncoder,
        store: WKContentRuleListStore
    ) async -> Bool {
        guard !rules.isEmpty,
              let data = try? encoder.encode(rules),
              let json = String(data: data, encoding: .utf8)
        else {
            return false
        }
        let id = "bisect-\(UUID().uuidString)"
        do {
            let compiled = try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json)
            try? await store.removeContentRuleList(forIdentifier: id)
            return compiled != nil
        } catch {
            try? await store.removeContentRuleList(forIdentifier: id)
            return false
        }
    }

    private static func hiding(_ selector: String, like rule: SafariContentBlockerRule) -> SafariContentBlockerRule {
        SafariContentBlockerRule(trigger: rule.trigger, action: .init(type: .cssDisplayNone, selector: selector))
    }

    /// Splits a comma-separated CSS selector list while respecting quotes, escapes, `()`, and `[]`.
    static func splitTopLevelCSSSelectors(_ selector: String) -> [String] {
        var result: [String] = []
        var start = selector.startIndex
        var idx = start
        var parenDepth = 0
        var bracketDepth = 0
        var inSingle = false
        var inDouble = false
        var escaped = false

        while idx < selector.endIndex {
            let ch = selector[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else if inDouble {
                if ch == "\"" { inDouble = false }
            } else {
                switch ch {
                case "'": inSingle = true
                case "\"": inDouble = true
                case "(": parenDepth += 1
                case ")": parenDepth = max(0, parenDepth - 1)
                case "[": bracketDepth += 1
                case "]": bracketDepth = max(0, bracketDepth - 1)
                case "," where parenDepth == 0 && bracketDepth == 0:
                    let piece = selector[start..<idx].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !piece.isEmpty { result.append(piece) }
                    start = selector.index(after: idx)
                default: break
                }
            }
            idx = selector.index(after: idx)
        }
        if start < selector.endIndex {
            let piece = selector[start..<selector.endIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { result.append(piece) }
        }
        return result
    }
}
