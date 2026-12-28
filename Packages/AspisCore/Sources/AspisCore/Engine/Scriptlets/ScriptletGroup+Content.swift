// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// The page itself: remove texts, attributes and classes, and clean links.
extension ScriptletGroup {
    static let content = ScriptletGroup(name: "content", scriptlets: [
        AuditedScriptlet(
            "remove-node-text", "rmnt", positional: 2, extraNames: ["includes", "excludes", "condition", "stay", "quitAfter"]
        ) {
            !$0[0].isEmpty && $0.extras["quitAfter"]?.isWholeNumber != false
        },
        AuditedScriptlet("remove-attr", "ra", positional: 2),
        AuditedScriptlet("remove-class", "rc", positional: 2),
        AuditedScriptlet("href-sanitizer", positional: 2) {
            let source = $0[1]
            return source.isEmpty || source == "text" || source.hasPrefix("?")
                || source.range(of: #"^\[[^\]]+\]$"#, options: .regularExpression) != nil
        },
        AuditedScriptlet("preserve-scrolling", positional: 0)
    ])
}
