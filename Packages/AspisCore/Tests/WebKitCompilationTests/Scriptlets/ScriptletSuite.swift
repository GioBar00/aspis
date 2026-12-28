// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
import Foundation
import JavaScriptCore
import Testing
import WebKit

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

/// A rule and something to try on a page.
struct PageCase: Sendable, CustomTestStringConvertible {
    let name: String
    var rules: [[String]]
    var html = ""
    /// What a content blocker holds back, as WebKit's regular expression.
    var blocked: String?
    /// The body of an asynchronous function that returns text.
    let script: String
    let expected: String

    init(_ name: String, _ rules: [String]..., html: String = "", blocked: String? = nil, script: String, expected: String) {
        (self.name, self.rules, self.html, self.blocked, self.script, self.expected) = (name, rules, html, blocked, script, expected)
    }

    var testDescription: String { name }
}

extension ScriptletSuite {
    /// Runs the rules in a real page before its own scripts, as Safari does, then the script of the case.
    @MainActor func result(of test: PageCase) async throws -> String? {
        let invocations = test.rules.map { ["name": $0[0], "args": Array($0.dropFirst())] as [String: Any] }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: invocations), as: UTF8.self)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            // A page without a window is never drawn.
            globalThis.requestAnimationFrame = (draw) => setTimeout(draw, 16);
            // Never the clipboard of the Mac that runs the tests.
            Clipboard.prototype.writeText = async (text) => { globalThis.copied = text; };
            \(try ScriptletBuild.source(of: Self.group))
            globalThis.applied = __aspisExecuteScriptlets(\(json)).length; delete globalThis.__aspisExecuteScriptlets;
            """,
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page
        ))
        if let blocked = test.blocked {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let rules = [["trigger": ["url-filter": blocked], "action": ["type": "block"]]]
            let json = String(decoding: try JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
            let store = try #require(WKContentRuleListStore(url: folder))
            let list = try #require(try await store.compileContentRuleList(forIdentifier: "blocked", encodedContentRuleList: json))
            configuration.userContentController.add(list)
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        webView.loadHTMLString("<!DOCTYPE html><html><head></head><body>\(test.html)</body></html>", baseURL: URL(string: "https://www.example.com/"))
        // What is not there yet when the view has only just begun to load.
        let deadline = ContinuousClock.now + .seconds(30)
        while try await webView.evaluateJavaScript("location.host === 'www.example.com' && document.readyState === 'complete'") as? Bool != true {
            try #require(ContinuousClock.now < deadline, "The page did not load")
            try await Task.sleep(for: .milliseconds(20))
        }
        let applied = try await webView.evaluateJavaScript("applied") as? Int
        #expect(applied == test.rules.count, "Not every scriptlet did its work")
        return try await webView.callAsyncJavaScript(
            "const attempt = async (f) => { try { return String(await f()); } catch (error) { return error.name; } };\n" + test.script,
            contentWorld: .page
        ) as? String
    }
}

/// What `scripts/build-page-scriptlets.sh` makes.
enum ScriptletBuild {
    static let repository = WebExtensionServiceWorkerTests.resourcesURL.deletingLastPathComponent()
    static let groups = repository.appending(path: "Scriptlets/groups")

    static func source(of group: ScriptletGroup?) throws -> String { try source(ofGroup: group?.name ?? "") }

    /// All of them for an empty name.
    static func source(ofGroup name: String) throws -> String {
        try sources[name, default: .failure(CocoaError(.fileNoSuchFile))].get()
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
