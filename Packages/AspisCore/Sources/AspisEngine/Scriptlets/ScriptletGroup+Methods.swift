// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Functions of the browser: refuse some calls of the page.
extension ScriptletGroup {
    static let methods = ScriptletGroup(name: "methods", scriptlets: [
        AuditedScriptlet("addEventListener-defuser", "aeld", "prevent-addeventlistener", positional: 2, extraNames: ["elements", "protect"]),
        AuditedScriptlet("noeval-if", "noeval", "noeval-silent", "prevent-eval-if", positional: 1),
        AuditedScriptlet("no-webrtc", "nowebrtc", positional: 0),
        AuditedScriptlet("prevent-canvas", positional: 1),
        AuditedScriptlet("alert-buster", positional: 0),
        // `domAlert` is a message of uBlock Origin's own. Aspis shows none.
        AuditedScriptlet("prevent-clipboard-write", positional: 1, extraNames: ["excludeMatches", "domAlert"]) { !$0[0].isEmpty },
        // Pairs of a property and its value, as many as the list wants.
        AuditedScriptlet("spoof-css", positional: .max) {
            !$0[0].isEmpty && $0.all.count >= 3 && $0.all.count % 2 == 1 && !$0.all.contains("_debug")
        },
        // Without a second argument uBlock Origin gives the frame the page's whole window; Aspis does not.
        AuditedScriptlet("trusted-prevent-dom-bypass", isTrustedOnly: true, positional: 2) {
            $0[0].isPropertyPath && !$0[1].isEmpty && $0[1].split(separator: " ").allSatisfy { String($0).isPropertyPath }
        }
    ])
}
