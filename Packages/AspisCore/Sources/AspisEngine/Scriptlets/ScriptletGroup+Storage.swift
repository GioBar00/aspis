// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Cookies and what a website stores.
extension ScriptletGroup {
    static let storage = ScriptletGroup(name: "storage", scriptlets: [
        // uBlock Origin ignores `domain` for the untrusted cookie scriptlets; so does Aspis.
        AuditedScriptlet("set-cookie", positional: 3, extraNames: cookieOptions, accepts: isSafeCookie),
        AuditedScriptlet("set-cookie-reload", positional: 3, extraNames: cookieOptions, accepts: isSafeCookie),
        AuditedScriptlet("trusted-set-cookie", isTrustedOnly: true, positional: 4, extraNames: cookieOptions, accepts: isCookie),
        AuditedScriptlet("trusted-set-cookie-reload", isTrustedOnly: true, positional: 4, extraNames: cookieOptions, accepts: isCookie),
        AuditedScriptlet("remove-cookie", "cookie-remover", positional: 1, extraNames: ["when"]),
        AuditedScriptlet("set-local-storage-item", positional: 2, extraNames: ["reload"], accepts: isSafeItem),
        AuditedScriptlet("set-session-storage-item", positional: 2, extraNames: ["reload"], accepts: isSafeItem),
        AuditedScriptlet("trusted-set-local-storage-item", isTrustedOnly: true, positional: 2, extraNames: ["reload"], accepts: isItem),
        AuditedScriptlet("trusted-set-session-storage-item", isTrustedOnly: true, positional: 2, extraNames: ["reload"], accepts: isItem)
    ])

    private static let cookieOptions: Set = ["reload", "dontOverwrite", "domain"]
    private static let cookiePaths: Set = ["", "/", "none"]

    /// Cookie values `set-cookie` may write. Free values need `trusted-set-cookie`. The list is uBlock Origin's:
    /// © 2019-present Raymond Hill and contributors, GPL-3.0-or-later (THIRD_PARTY_NOTICES.md).
    static let safeCookieValues: Set<String> = [
        "accept", "reject", "accepted", "rejected", "notaccepted", "allow", "disallow", "deny", "allowed",
        "denied", "approved", "disapproved", "checked", "unchecked", "dismiss", "dismissed", "enable",
        "disable", "enabled", "disabled", "essential", "nonessential", "forbidden", "forever", "hide",
        "hidden", "necessary", "required", "ok", "on", "off", "true", "t", "false", "f", "yes", "y", "no",
        "n", "all", "none", "functional", "granted", "done", "decline", "declined", "closed", "next",
        "mandatory", "disagree", "agree"
    ]

    @Sendable private static func isSafeCookie(_ arguments: AuditedScriptlet.Arguments) -> Bool {
        !arguments[0].isEmpty && cookiePaths.contains(arguments[2]) && isSafe(arguments[1])
    }

    /// Without this, any list could write free text, such as an ID to recognise someone by.
    @Sendable private static func isSafeItem(_ arguments: AuditedScriptlet.Arguments) -> Bool {
        !arguments[0].isEmpty
            && (["", "\"\"", "''", "null", "undefined", "{}", "[]", "$remove$"].contains(arguments[1]) || isSafe(arguments[1]))
    }

    private static func isSafe(_ value: String) -> Bool {
        let value = value.lowercased()
        let unquoted = value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"") ? String(value.dropFirst().dropLast()) : value
        return safeCookieValues.contains(unquoted) || unquoted.isSmallInteger
    }

    @Sendable private static func isCookie(_ arguments: AuditedScriptlet.Arguments) -> Bool {
        guard !arguments[0].isEmpty, cookiePaths.contains(arguments[3]) else { return false }
        if let domain = arguments.extras["domain"], domain.hasPrefix("/"),
           (try? NSRegularExpression(pattern: String(domain.dropFirst().dropLast()))) == nil {
            return false
        }
        let expiry = arguments[2]
        return ["", "1day", "1year"].contains(expiry) || expiry.isWholeNumber
    }

    @Sendable private static func isItem(_ arguments: AuditedScriptlet.Arguments) -> Bool {
        !arguments[0].isEmpty && arguments.all.count >= 2
    }
}
