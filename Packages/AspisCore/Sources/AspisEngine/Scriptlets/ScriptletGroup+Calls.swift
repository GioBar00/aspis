// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Calls of the page to any function: refuse some, or change what goes in and what comes out.
///
/// For trusted lists only, and even those must not hand a function text it would run as code: lists choose arguments, never code.
extension ScriptletGroup {
    static let calls = ScriptletGroup(name: "calls", scriptlets: [
        AuditedScriptlet("trusted-replace-argument", isTrustedOnly: true, positional: 3, extraNames: ["condition"]) {
            $0[0].isPropertyPath && ($0[1] == "this" || $0[1].isSmallInteger) && isArgument($0[2]) && !isCode($0[2], for: $0[0])
        },
        AuditedScriptlet(
            "trusted-replace-outbound-text", "trusted-rpot", isTrustedOnly: true, positional: 3, extraNames: ["condition", "encoding"]
        ) {
            $0[0].isPropertyPath && !$0[1].isEmpty && ["", "base64"].contains($0.extras["encoding"] ?? "")
                && (!$0[2].hasPrefix("json:") || String($0[2].dropFirst(5)).jsonValue is String)
        },
        AuditedScriptlet("trusted-suppress-native-method", isTrustedOnly: true, positional: 4) {
            $0[0].isPropertyPath && !$0[1].isEmpty && ["", "abort", "prevent"].contains($0[2])
        },
        AuditedScriptlet("trusted-override-element-method", isTrustedOnly: true, positional: 3) {
            $0[0].isPropertyPath && ($0[2] == "throw" || isConstant($0[2]))
        }
    ])

    private static func isArgument(_ value: String) -> Bool {
        value.hasPrefix("repl:")
            ? value.range(of: #"^repl:/(\\.|[^\\/])+/(\\.|[^\\/])*/[a-z]*$"#, options: .regularExpression) != nil
            : isTrustedValue(value)
    }

    /// Functions that run text they get, or put it into the page as HTML.
    private static let runningText: Set = [
        "eval", "Function", "setTimeout", "setInterval", "write", "writeln", "setHTMLUnsafe", "insertAdjacentHTML", "createContextualFragment"
    ]

    /// Whether a rule would write text of its own into a function that runs it. The fixed values of `set-constant` are no code.
    private static func isCode(_ value: String, for method: String) -> Bool {
        guard !isConstant(value) else { return false }
        let names = method.split(separator: ".").map(String.init)
        return names.contains { runningText.contains($0) } || names.last == "setAttribute"
    }
}
