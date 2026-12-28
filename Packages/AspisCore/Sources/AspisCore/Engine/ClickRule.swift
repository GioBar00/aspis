// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A rule of `trusted-click-element`, taken apart. `banner-clicks.js` in the extension follows it. A changed name here has to change there, too.
public struct ClickRule: Codable, Equatable, Sendable, Hashable {
    /// Either a time to wait, or an element to click: found by a path of selectors, each leading into the shadow roots of the last, or by XPath.
    public struct Step: Codable, Equatable, Sendable, Hashable {
        /// In milliseconds.
        public var wait: Int?
        public var path: [String]?
        public var xpath: String?
        public var whenVisible: Bool?
    }

    /// Something the page must have stored, or must not have.
    public struct Condition: Codable, Equatable, Sendable, Hashable {
        public enum Place: String, Codable, Sendable { case cookie, localStorage }

        public let isNegated: Bool
        public let place: Place
        /// Text, or a regular expression between slashes. So is the value.
        public let key: String
        public let value: String?
    }

    public let steps: [Step]
    public let conditions: [Condition]
    /// Before the first step, in milliseconds.
    public let delay: Int
    public var excludedDomains: [String]?
}

extension ClickRule {
    /// Nil if the extension could not do all that the arguments ask for.
    init?(arguments: [String]) {
        func argument(_ index: Int) -> String { arguments.indices.contains(index) ? arguments[index] : "" }
        let parts = Self.splitAtCommas(argument(0))
        let steps = parts.compactMap(Step.init)
        let conditionParts = argument(1).isEmpty ? [] : Self.splitAtCommas(argument(1))
        let conditions = conditionParts.compactMap(Condition.init)
        guard steps.count == parts.count, conditions.count == conditionParts.count,
              steps.contains(where: { $0.wait == nil }),
              let delay = argument(2).isEmpty ? 0 : Int(argument(2)), delay >= 0
        else { return nil }
        self.init(steps: steps, conditions: conditions, delay: delay)
    }

    /// Also keeps empty parts, which are mistakes.
    private static func splitAtCommas(_ text: String) -> [String] {
        var nesting = SelectorNesting()
        return text.split(omittingEmptySubsequences: false) { nesting.isAtTopLevel($0) && $0 == "," }
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

private extension ClickRule.Step {
    init?(_ text: String) {
        if let wait = Int(text) {
            guard wait >= 0 else { return nil }
            self.init(wait: wait)
            return
        }
        var target = Substring(text)
        func drop(_ prefix: String) -> Bool {
            guard target.hasPrefix(prefix) else { return false }
            target = target.dropFirst(prefix.count)
            return true
        }
        let whenVisible = drop("when-visible:") ? true : nil
        if drop("xpath:") {
            let expression = target.trimmingCharacters(in: .whitespaces)
            guard !expression.isEmpty else { return nil }
            self.init(xpath: expression, whenVisible: whenVisible)
            return
        }
        let path = target.components(separatedBy: ">>>").map { $0.trimmingCharacters(in: .whitespaces) }
        // Some banners' buttons are links such as `a[href="javascript:reject()"]`. A hiding rule may not name them, a click may.
        guard path.allSatisfy({ CSSSelectorValidator.isValidWebKitSelector($0.replacingOccurrences(of: "javascript:", with: "")) })
        else { return nil }
        self.init(path: path, whenVisible: whenVisible)
    }
}

private extension ClickRule.Condition {
    /// `!cookie:name`, `localStorage:name=value`, with regular expressions such as `/^name[^=]+=/` in either place.
    init?(_ text: String) {
        guard let match = text.wholeMatch(of: #/(!?)(cookie|localStorage):(/.+/[a-z]*|[^=]+)(?:=(.*))?/#),
              let place = Place(rawValue: String(match.2))
        else { return nil }
        self.init(isNegated: !match.1.isEmpty, place: place, key: String(match.3), value: match.4.map(String.init))
    }
}
