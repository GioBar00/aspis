// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import JavaScriptCore
import Testing

@Suite("Scriptlets: cookies and storage")
struct StorageScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .storage

    @Test("A pattern with the flag g or y starts anew for each cookie", arguments: ["g", "y"])
    func patternsKeepNoPosition(flag: String) throws {
        let ctx = try context()
        ctx.evaluateScript(#"__cookies.push("ad_1=1", "ad_2=1", "ad_3=1", "keep=1");"#)
        #expect(run(ctx, "remove-cookie", ["/ad_/\(flag)"]))
        let expired = ctx.evaluateScript("[...new Set(__cookies.filter((c) => c.includes('1970')).map((c) => c.split('=')[0]))].join()")
        #expect(expired?.toString() == "ad_1,ad_2,ad_3")
    }

    @Test("Cookies: trusted-set-cookie sets an expiry; set-cookie does not")
    func cookieScriptlets() throws {
        let ctx = try context()
        #expect(run(ctx, "trusted-set-cookie", ["consent", #"{"a":1,"b":2}"#, "1year"]))
        #expect(run(ctx, "set-cookie", ["cookie_ok", "accept", "none"]))
        #expect(!run(ctx, "set-cookie", ["cookie_path", "accept", "/deep"]))
        let written = (ctx.evaluateScript("__cookies")?.toArray() as? [String]) ?? []
        #expect(written.count == 2)
        #expect(written[0].hasPrefix(#"consent={"a":1,"b":2}; expires="#) && written[0].hasSuffix("; path=/"))
        #expect(written[1] == "cookie_ok=accept")

        let reload = try context()
        #expect(run(reload, "trusted-set-cookie-reload", ["seen", "1"]))
        #expect(reload.evaluateScript("globalThis.__reloaded === true")?.toBool() == true)
    }

    @Test("Cookie values follow uBlock Origin: $now$ anywhere, encoded separators, Secure, trusted-only domain")
    func cookieValueHandling() throws {
        let ctx = try context()
        ctx.evaluateScript("location.protocol = 'https:'; Date.now = () => 1700000000000;")
        #expect(run(ctx, "trusted-set-cookie", ["CONSENTMGR", "c1:0%7Cts:$now$", "", "", "domain", "example.com"]))
        #expect(run(ctx, "trusted-set-cookie", ["semi", "a;b"]))
        #expect(run(ctx, "set-cookie", ["plain", "accept", "", "domain", "example.com"]))
        #expect(run(ctx, "set-cookie", ["__Secure-consent", "declined"]))
        let written = (ctx.evaluateScript("__cookies")?.toArray() as? [String]) ?? []
        #expect(written.count == 4)
        #expect(written[0].hasPrefix("CONSENTMGR=c1:0%7Cts:1") && !written[0].contains("$now$"))
        #expect(written[0].hasSuffix("; path=/; domain=example.com; Secure"))
        #expect(written[1] == "semi=a%3Bb; path=/; Secure")
        #expect(written[2] == "plain=accept; path=/", "set-cookie ignores domain, as uBlock Origin does")
        #expect(written[3] == "__Secure-consent=declined; path=/; Secure")

        // On an http page a Secure cookie would be dropped, so a trusted cookie goes without it
        let http = try context()
        http.evaluateScript("location.protocol = 'http:';")
        #expect(run(http, "trusted-set-cookie", ["consent", "1"]))
        #expect(((http.evaluateScript("__cookies")?.toArray() as? [String]) ?? []) == ["consent=1; path=/"])
    }

    @Test("Stored items: with `reload` the page loads again, but only once")
    func storedItemReloads() throws {
        let ctx = try context()
        ctx.evaluateScript("""
            const items = {};
            globalThis.localStorage = { getItem: (k) => items[k] ?? null, setItem(k, v) { items[k] = v; } };
            globalThis.reloads = 0; location.reload = () => { reloads += 1; }; globalThis.setTimeout = (work) => work();
        """)
        for _ in 1...2 { #expect(run(ctx, "set-local-storage-item", ["consent", "true", "", "reload", "1"])) }
        #expect(run(ctx, "set-local-storage-item", ["other", "true"]))
        #expect(ctx.evaluateScript("reloads")?.toInt32() == 1)
    }

    @Test("Stored items: the trusted scriptlets write any value and fill in the time")
    func trustedStorageItems() throws {
        let ctx = try context()
        ctx.evaluateScript("""
            const storage = () => ({ items: {}, getItem(k) { return this.items[k] ?? null; }, setItem(k, v) { this.items[k] = v; }, removeItem(k) { delete this.items[k]; } });
            globalThis.localStorage = storage(); globalThis.sessionStorage = storage();
            localStorage.items.old = "1";
        """)
        #expect(run(ctx, "trusted-set-local-storage-item", ["consent", #"{"ads":false,"at":$now$,"on":"$currentISODate$"}"#]))
        #expect(run(ctx, "trusted-set-local-storage-item", ["old", "$remove$"]))
        #expect(run(ctx, "trusted-set-session-storage-item", ["empty", ""]))
        #expect(!run(ctx, "trusted-set-local-storage-item", ["alone"]))
        #expect(ctx.evaluateScript("""
            const saved = JSON.parse(localStorage.items.consent);
            saved.ads === false && Math.abs(Date.now() - saved.at) < 60000 && new Date(saved.at).toISOString() === saved.on
              && Object.keys(localStorage.items).join() === "consent" && sessionStorage.items.empty === ""
        """)?.toBool() == true)
    }

    @Test("Free text, such as an ID to recognise someone by, never reaches the extension", arguments: [
        "set-cookie", "set-cookie-reload", "set-local-storage-item", "set-session-storage-item"
    ])
    func freeValues(name: String) throws {
        let list = FilterParser().parse(["id-4711", "9999999999999", "1; Domain=.evil.com", "accepted"].map { "a.test##+js(\(name), a, \($0))" }.joined(separator: "\n"), listID: "custom", slot: .custom)
        #expect(WebExtensionCompiler().compile(parsedLists: [list]).scriptletsByDomain == [
            "a.test": [CompiledScriptletInvocation(name: name, args: ["a", "accepted"], excludedDomains: nil)]
        ])
    }

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "remove-cookie waits for the events that when names", ["remove-cookie", "_track", "when", "scroll keydown"],
            script: #"const until = async (f) => { for (let i = 0; i < 500 && !f(); i++) await new Promise((done) => setTimeout(done, 20)); }; document.cookie = "_track=1"; document.cookie = "keep=1"; const before = document.cookie; document.dispatchEvent(new Event("keydown")); await until(() => !document.cookie.includes("_track")); return `${before} | ${document.cookie}`;"#, expected: #"_track=1; keep=1 | keep=1"#
        ),
        PageCase(
            "Lists that are not trusted store only safe values", ["set-local-storage-item", "a", "accepted"], ["set-local-storage-item", "b", "{}"], ["set-session-storage-item", "c", "''"],
            script: #"return JSON.stringify([localStorage.a, localStorage.b, sessionStorage.c]);"#, expected: #"["accepted","{}",""]"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
