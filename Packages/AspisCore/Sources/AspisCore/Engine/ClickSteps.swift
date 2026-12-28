// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Which arguments of `trusted-click-element` the extension can carry out. `page-scriptlets.js` reads them the same way.
enum ClickSteps {
    static func accepts(steps: String, conditions: String, delay: String) -> Bool {
        let steps = splitAtCommas(steps)
        guard steps.allSatisfy({ isWait($0) || isTarget($0) }), !steps.allSatisfy(isWait) else { return false }
        guard conditions.isEmpty || splitAtCommas(conditions).allSatisfy(isCondition) else { return false }
        return delay.isEmpty || isWait(delay)
    }

    /// Milliseconds until the next step.
    private static func isWait(_ step: String) -> Bool {
        step.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil
    }

    /// What to click: a selector, where `>>>` leads into a shadow root, or an XPath expression.
    private static func isTarget(_ step: String) -> Bool {
        var target = Substring(step)
        if target.hasPrefix("when-visible:") { target = target.dropFirst("when-visible:".count) }
        if target.hasPrefix("xpath:") {
            return !target.dropFirst("xpath:".count).trimmingCharacters(in: .whitespaces).isEmpty
        }
        // Some banners' buttons are links such as `a[href="javascript:reject()"]`. A hiding rule may not name them, a click may.
        return target.replacingOccurrences(of: "javascript:", with: "").components(separatedBy: ">>>").allSatisfy {
            CSSSelectorValidator.isValidWebKitSelector($0.trimmingCharacters(in: .whitespaces))
        }
    }

    private static func isCondition(_ condition: String) -> Bool {
        condition.range(of: #"^!?(cookie|localStorage):."#, options: .regularExpression) != nil
    }

    /// Also keeps empty parts, which are mistakes.
    private static func splitAtCommas(_ text: String) -> [String] {
        var nesting = SelectorNesting()
        return text.split(omittingEmptySubsequences: false) { nesting.isAtTopLevel($0) && $0 == "," }
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
