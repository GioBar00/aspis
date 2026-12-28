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
        AuditedScriptlet("remove-attr", "ra", positional: 3, extraNames: ["quitAfter"], accepts: canKeepRemoving),
        AuditedScriptlet("remove-class", "rc", positional: 3, extraNames: ["quitAfter"], accepts: canKeepRemoving),
        AuditedScriptlet("set-attr", positional: 3) {
            canSetAttribute($0) && (["", "true", "false"].contains($0[2]) || $0[2].isWholeNumber && $0[2].isSmallInteger
                || $0[2].range(of: #"^\[[^\]]+\]$"#, options: .regularExpression) != nil)
        },
        AuditedScriptlet("trusted-set-attr", isTrustedOnly: true, positional: 3, accepts: canSetAttribute),
        AuditedScriptlet("prevent-innerHTML", positional: 2) { !$0[0].isEmpty || !$0[1].isEmpty },
        AuditedScriptlet("prevent-dialog", positional: 1),
        // Not uBlock Origin's: what `HTMLFilter` makes of `##^script:has-text(…)`.
        AuditedScriptlet("remove-html", positional: .max) { !$0[0].isEmpty },
        AuditedScriptlet("href-sanitizer", positional: 2) {
            let source = $0[1]
            return source.isEmpty || source == "text" || source.hasPrefix("?")
                || source.range(of: #"^\[[^\]]+\]$"#, options: .regularExpression) != nil
        },
        AuditedScriptlet("preserve-scrolling", positional: 0)
    ])

    @Sendable private static func canKeepRemoving(_ arguments: AuditedScriptlet.Arguments) -> Bool {
        !arguments[0].isEmpty && arguments.extras["quitAfter"]?.isWholeNumber != false
            && Set(arguments[2].split(separator: " ")).isSubset(of: ["asap", "stay", "complete"])
    }

    /// No list, not even a trusted one, may write an attribute whose value is a script.
    @Sendable private static func canSetAttribute(_ arguments: AuditedScriptlet.Arguments) -> Bool {
        let name = arguments[1].lowercased()
        return !arguments[0].isEmpty && !name.isEmpty && !name.hasPrefix("on") && name != "srcdoc"
    }
}
