// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Foundation
import JavaScriptCore

extension WebExtensionRuleBundle {
    /// The rules Aspis: Extra applies on `host`, from the extension's own JavaScript. With `page`, for a frame inside a page of that website.
    func rules(forHostname host: String, inPageOf page: String? = nil) -> (scriptlets: [CompiledScriptletInvocation], procedural: [CompiledProceduralRule]) {
        struct Found: Decodable {
            let scriptlets: [CompiledScriptletInvocation]
            let procedural: [CompiledProceduralRule]
        }
        let background = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("WebExtension/background", isDirectory: true)
        do {
            let context = JSContext()!
            let bundle = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
            context.evaluateScript("var browser = { storage: { local: { get: async () => ({ aspisBundle: \(bundle) }) } } }; var found;")
            for file in ["state.js", "rules.js"] {
                context.evaluateScript(try String(contentsOf: background.appendingPathComponent(file), encoding: .utf8))
            }
            context.setObject(host, forKeyedSubscript: "host" as NSString)
            context.setObject(page ?? host, forKeyedSubscript: "page" as NSString)
            context.evaluateScript("resolveRulesForFrame(host, page, \(page == nil)).then((rules) => { found = JSON.stringify(rules); });")
            let json = context.objectForKeyedSubscript("found")?.toString() ?? ""
            let found = try JSONDecoder().decode(Found.self, from: Data(json.utf8))
            return (found.scriptlets, found.procedural)
        } catch {
            fatalError("The extension's lookup failed: \(error)")
        }
    }
}
