// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Playlists of videos: remove the parts that are advertisements.
extension ScriptletGroup {
    static let media = ScriptletGroup(name: "media", scriptlets: [
        AuditedScriptlet("m3u-prune", positional: 2) { !$0[0].isEmpty },
        AuditedScriptlet("xml-prune", positional: 3) { !$0[0].isEmpty }
    ])
}
