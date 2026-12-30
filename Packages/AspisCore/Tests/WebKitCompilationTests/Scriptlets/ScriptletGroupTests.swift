// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Foundation
import JavaScriptCore
import Testing

@Suite("Scriptlets: the groups")
struct ScriptletGroupTests: ScriptletSuite {
    static let group: ScriptletGroup? = nil

    @Test("Swift and JavaScript have the same groups with the same scriptlets")
    func swiftMatchesJavaScript() throws {
        let files = try FileManager.default.contentsOfDirectory(at: ScriptletBuild.groups, includingPropertiesForKeys: nil)
        let inJavaScript = try Dictionary(uniqueKeysWithValues: files.map { file in
            let name = file.deletingPathExtension().lastPathComponent
            // The same code, but it ends with the names of what it can run instead of running something.
            let source = try ScriptletBuild.source(ofGroup: name).replacing("const applied = [];", with: "return _keys(SCRIPTLETS);")
            let names = JSContext()?.evaluateScript("\(source); __aspisTestScriptlets.executeScriptlets([{}])")?.toArray() as? [String]
            return try (name, Set(#require(names)))
        })
        let inSwift = Dictionary(uniqueKeysWithValues: ScriptletGroup.all.map { group in
            (group.name, Set(group.scriptlets.filter(\.runsInPage).map(\.name)))
        }).filter { !$0.value.isEmpty }
        #expect(inJavaScript == inSwift)
    }

    @Test("The file the extension runs is made from the current groups")
    func builtFileIsCurrent() throws {
        let shipped = try String(contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appending(path: "page-scriptlets.js"), encoding: .utf8)
        #expect(try shipped == ScriptletBuild.source(of: nil), "Run scripts/build-page-scriptlets.sh")
    }

    @Test("Wrapped natives are Proxies, so their source still reads as native code")
    func wrappersKeepNativeSource() throws {
        let ctx = try context()
        ctx.evaluateScript("globalThis.setTimeout = Function.prototype.bind.call(Math.max, null);") // a native function
        #expect(run(ctx, "no-setTimeout-if", ["adblock"]))
        #expect(run(ctx, "json-prune", ["ads"]))
        #expect(ctx.evaluateScript("Function.prototype.toString.call(setTimeout).includes('[native code]')")?.toBool() == true)
        #expect(ctx.evaluateScript("Function.prototype.toString.call(JSON.parse).includes('[native code]')")?.toBool() == true)
    }
}
#endif
