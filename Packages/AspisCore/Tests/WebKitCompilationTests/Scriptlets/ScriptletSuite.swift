// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
import Foundation
import JavaScriptCore
import Testing

/// Tests of one group of scriptlets, with the arguments uBlock Origin's lists use. The JavaScript they run holds no other group, so
/// they fail when a group needs another one.
protocol ScriptletSuite {
    /// Nil for all.
    static var group: ScriptletGroup? { get }
}

extension ScriptletSuite {
    /// A page as far as the scriptlets see it: the browser's functions that they wrap are simple recorders.
    func context() throws -> JSContext {
        let source = try ScriptletBuild.source(of: Self.group)
        let ctx = try #require(JSContext())
        ctx.exceptionHandler = { _, exception in
            Issue.record("JavaScript exception: \(exception?.toString() ?? "?")")
        }
        ctx.evaluateScript("""
            globalThis.__timeouts = []; globalThis.__opened = []; globalThis.__cookies = [];
            globalThis.setTimeout = function setTimeout(cb, ms) { __timeouts.push(ms); return 1; };
            globalThis.setInterval = function setInterval(cb, ms) { __timeouts.push(ms); return 1; };
            globalThis.open = function open(...args) { __opened.push(args.join(" ")); return {}; };
            globalThis.location = { hostname: "www.example.com", href: "https://www.example.com/", reload() { globalThis.__reloaded = true; } };
        """)
        ctx.evaluateScript(source)
        // After the runtime: it exports its test hook only where no `document` exists.
        ctx.evaluateScript("""
            globalThis.document = {
              get cookie() { return __cookies.map((c) => c.split(";")[0]).join("; "); },
              set cookie(v) { __cookies.push(v); }
            };
        """)
        return ctx
    }

    /// Whether the scriptlet did its work.
    func run(_ ctx: JSContext, _ name: String, _ args: [String]) -> Bool {
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: args), as: UTF8.self)
        return ctx.evaluateScript("__aspisTestScriptlets.runScriptlet(\(String(reflecting: name)), \(json))")?.toBool() ?? false
    }
}

/// What `scripts/build-page-scriptlets.sh` makes.
enum ScriptletBuild {
    static let repository = WebExtensionServiceWorkerTests.resourcesURL.deletingLastPathComponent()
    static let groups = repository.appending(path: "Scriptlets/groups")

    static func source(of group: ScriptletGroup?) throws -> String {
        try sources[group?.name ?? "", default: .failure(CocoaError(.fileNoSuchFile))].get()
    }

    /// One for each group, and one with all.
    private static let sources: [String: Result<String, any Error>] = Dictionary(
        uniqueKeysWithValues: ([""] + ScriptletGroup.all.map(\.name)).map { name in (name, Result { try build(name) }) }
    )

    private static func build(_ group: String) throws -> String {
        let script = Process(), output = Pipe()
        script.executableURL = repository.appending(path: "scripts/build-page-scriptlets.sh")
        script.arguments = ["--print"] + (group.isEmpty ? [] : [group])
        script.standardOutput = output
        try script.run()
        let source = try output.fileHandleForReading.readToEnd() ?? Data()
        script.waitUntilExit()
        return String(decoding: source, as: UTF8.self)
    }
}
#endif
