// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import WebKit

/// The rules WebKit takes, and those it does not.
public struct WebKitSanitizationResult: Sendable, Equatable {
    public let validRules: [SafariContentBlockerRule]
    public let droppedRules: [SafariContentBlockerRule]
    public let wasModified: Bool
}

/// Finds the rules because of which WebKit refuses a content blocker.
///
/// One bad rule costs all 150,000. The compiler should let none through, but if a list has something new that it does not know,
/// this looks for it: it halves the rules and compiles each half until only the bad ones are left. The others keep working.
public enum WebKitRuleListBisector {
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

        // First without WebKit, which only leaves out a rule with a bad selector and does not say so.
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
            let parts = CSSSelectorValidator.splitList(rawSelector)
            let selectors = parts.count > 1 ? parts : [rawSelector]
            let valid = selectors.filter {
                if CSSSelectorValidator.isValidWebKitSelector($0) { return true }
                dropped.append(hiding($0, like: rule))
                return false
            }
            if !valid.isEmpty { preSanitized.append(hiding(valid.joined(separator: ", "), like: rule)) }
        }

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
            // One rule hides up to 250 selectors, and the others of them may be fine.
            let parts = first.action.type == .cssDisplayNone ? CSSSelectorValidator.splitList(first.action.selector ?? "") : []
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
}
