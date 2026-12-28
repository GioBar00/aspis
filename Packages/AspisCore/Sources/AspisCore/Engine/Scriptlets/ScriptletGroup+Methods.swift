// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Functions of the browser: refuse some calls of the page.
extension ScriptletGroup {
    static let methods = ScriptletGroup(name: "methods", scriptlets: [
        AuditedScriptlet("addEventListener-defuser", "aeld", "prevent-addeventlistener", positional: 2, extraNames: ["elements", "protect"]),
        AuditedScriptlet("no-window-open-if", "nowoif", "window.open-defuser", positional: 1),
        AuditedScriptlet("noeval-if", "noeval", "noeval-silent", positional: 1),
        AuditedScriptlet("no-webrtc", "nowebrtc", positional: 0),
        // Without a second argument uBlock Origin gives the frame the page's whole window; Aspis does not.
        AuditedScriptlet("trusted-prevent-dom-bypass", isTrustedOnly: true, positional: 2) {
            $0[0].isPropertyPath && $0[1].isPropertyPath
        }
    ])
}
