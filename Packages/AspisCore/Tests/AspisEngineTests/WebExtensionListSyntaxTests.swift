// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Foundation
import Testing

@Suite("Layer 2 — list syntax, argument checks and the scriptlet snapshot")
struct WebExtensionListSyntaxTests {

    private func scriptlet(_ line: String) throws -> ScriptletRule {
        let parsed = FilterParser().parse(line, listID: "ublock-filters", slot: .ads)
        return try #require(parsed.scriptletRules.first)
    }

    // MARK: engine-1

    @Test("Scriptlet arguments split the way uBlock Origin splits them (verbatim uAssets lines)")
    func argumentsSplitLikeUBlockOrigin() throws {
        let quoted = try scriptlet(#"tv.youtube.com##+js(trusted-replace-xhr-response, '"adPlacements"', '"no_ads"', /playlist\?list=|\/player(?:\?.+)?$|watch\?[tv]=/)"#)
        #expect(quoted.arguments == [#""adPlacements""#, #""no_ads""#, #"/playlist\?list=|\/player(?:\?.+)?$|watch\?[tv]=/"#])

        let escapedComma = try scriptlet(#"pussyspace.com,pussyspace.net##+js(aeld, /^load[A-Za-z]{12\,}/)"#)
        #expect(escapedComma.arguments == [#"/^load[A-Za-z]{12,}/"#])

        let regexWithCommas = try scriptlet(#"www.youtube.com##+js(trusted-replace-xhr-response, /"adPlacements.*?([A-Z]"\}|"\}{2\,4})\}\]\,/, , /playlist\?list=|\/player(?:\?.+)?$|watch\?[tv]=/)"#)
        #expect(regexWithCommas.arguments == [#"/"adPlacements.*?([A-Z]"\}|"\}{2,4})\}\],/"#, "", #"/playlist\?list=|\/player(?:\?.+)?$|watch\?[tv]=/"#])

        let emptyQuoted = try scriptlet("economictimes.indiatimes.com##+js(set, objVc.interstitial_web,'')")
        #expect(emptyQuoted.arguments == ["objVc.interstitial_web", ""])

        let json = try scriptlet(#"threads.com##+js(trusted-set-cookie, cb, '{"version":"1","date":"2029_07_03","categories":{}}', , ,reload, 1)"#)
        #expect(json.arguments == ["cb", #"{"version":"1","date":"2029_07_03","categories":{}}"#, "", "", "reload", "1"])

        let wordBoundary = try scriptlet(#"example.com##+js(acs, document.createElement, /\badblock\b/)"#)
        #expect(wordBoundary.arguments == ["document.createElement", #"/\badblock\b/"#])

        let unquotedTail = try scriptlet(#"ashemaletube.com##+js(rpnt, script, /vastURL:.*?'\,/, vastURL: ''\,)"#)
        #expect(unquotedTail.arguments == ["script", #"/vastURL:.*?',/"#, "vastURL: '',"])

        let escapedQuote = try scriptlet(#"example.com##+js(rmnt, script, 'it\'s an ad, really')"#)
        #expect(escapedQuote.arguments == ["script", "it's an ad, really"])
    }

    // MARK: webext-7

    @Test("Invocations the bundled scriptlets cannot carry out are counted as unsupported, not active")
    func unsupportedArgumentsAreCounted() throws {
        let rules = """
        a.test##+js(set, adCfg, {})
        a.test##+js(set, adList, [])
        a.test##+js(set, freeText, someArbitraryString)
        a.test##+js(set-cookie, consent, accept)
        a.test##+js(set-cookie, consent2, {"a":1})
        a.test##+js(set-cookie, consent3, accept, /deep/path)
        a.test##+js(trusted-set-cookie, cb, '{"a":1,"b":2}', 1year)
        a.test##+js(trusted-set-cookie, cb2, x, 2weeks)
        a.test##+js(no-fetch-if, method:HEAD)
        a.test##+js(no-fetch-if, ads, weirdBody)
        a.test##+js(no-fetch-if)
        """
        let parsed = FilterParser().parse(rules, listID: "ublock-filters", slot: .ads)
        let bundle = WebExtensionCompiler().compile(parsedLists: [parsed])
        let active = (bundle.scriptletsByDomain["a.test"] ?? []).map { "\($0.name)(\($0.args.joined(separator: "|")))" }
        #expect(active.sorted() == [
            "no-fetch-if(method:HEAD)",
            "set-constant(adCfg|{})",
            "set-constant(adList|[])",
            "set-cookie(consent|accept)",
            #"trusted-set-cookie(cb|{"a":1,"b":2}|1year)"#
        ])
        #expect(bundle.activeScriptletCount == 5)
        #expect(bundle.unsupportedScriptletCount == 6)
    }

    @Test("Extra arguments are accepted only where the runtime implements them (uAssets lines)")
    func extraArgumentsMustBeImplemented() {
        func accepted(_ line: String) -> Bool {
            let parsed = FilterParser().parse(line, listID: "ublock-filters", slot: .ads)
            return WebExtensionCompiler().compile(parsedLists: [parsed]).activeScriptletCount == 1
        }
        // Implemented, as in uBlock Origin
        #expect(accepted(#"example.com##+js(rmnt, script, /admiral|adblockerDisabled/, excludes, /self\.__next|pageProps/)"#))
        #expect(accepted("example.com##+js(rmnt, script, alert, condition, adblock)"))
        #expect(accepted("example.com##+js(rmnt, script, /adbl/i, stay, 1)"))
        #expect(accepted("example.com##+js(aeld, click, , elements, .dropdown-menu a[href])"))
        #expect(accepted("example.com##+js(set, adFn, true, as, function)"))
        #expect(accepted("example.com##+js(set, adText, '')"))
        #expect(accepted("example.com##+js(json-prune-fetch-response, ads, , propsToMatch, /_next/data)"))
        #expect(accepted("example.com##+js(trusted-set-cookie, ac, 1, 1year, , reload, 1)"))
        #expect(accepted("example.com##+js(set-cookie, cookieconsent_status, allow, , reload, 1)"))
        #expect(accepted("example.com##+js(ra, onclick, [onclick], stay)"))
        #expect(accepted("example.com##+js(ra, onerror, script[id][onerror], asap, quitAfter, 10)"))
        #expect(accepted("example.com##+js(nowoif, /^/, 1)"))
        #expect(accepted("example.com##+js(nowoif, !work, 120, obj)"))
        #expect(accepted("example.com##+js(remove-cookie, _pkc, when, scroll keydown)"))
        #expect(accepted("example.com##+js(set, adFn, true, runAt, idle)"))
        // Ignored by the runtime, so refused instead of running broader than written
        #expect(!accepted("example.com##+js(rmnt, script, /adbl/, sedCount, 1)"))
        #expect(!accepted("example.com##+js(no-fetch-if, adsbygoogle, , , throttle, 40)"))
        #expect(!accepted("example.com##+js(ra, onclick, [onclick], sometimes)"))
        #expect(!accepted("example.com##+js(set, adFn, true, runAt, later)"))
        #expect(!accepted("example.com##+js(set, adFn, true, as, nonsense)"))
        #expect(!accepted("example.com##+js(json-prune, ads, , stackNeedle)"))
        #expect(!accepted("example.com##+js(aeld, click, atob, runAt, idle)"))
        #expect(!accepted(#"example.com##+js(rmnt, script, /a{2/, }/g, excludes, /^self/)"#))
    }

    @Test("HTML filters become a scriptlet, unless they come too late in the page", arguments: [
        ("a.test##^script:has-text(ads)", ["script", "ads"]),
        ("a.test##^script[data-x=\"a:b\"]:has-text(/a|b/i):has-text(c)", ["script[data-x=\"a:b\"]", "/a|b/i", "c"]),
        ("a.test##^script:has-text('shift')", ["script", "shift"]),
        (#"a.test##^script:has-text(\'shift\')"#, ["script", "'shift'"]),
        ("a.test##^script[onload][onerror]", ["script[onload][onerror]"]),
        ("a.test##^responseheader(location)", nil),
        (#"a.test##^meta[http-equiv="refresh"]"#, nil),
        ("a.test##^script:upward(2)", nil)
    ] as [(String, [String]?)])
    func htmlFilters(line: String, arguments: [String]?) {
        let parsed = FilterParser().parse(line, listID: "ublock-filters", slot: .ads)
        #expect(parsed.scriptletRules.map(\.arguments) == (arguments.map { [$0] } ?? []))
        #expect(parsed.scriptletRules.allSatisfy { $0.name == "remove-html" })
        let excepted = FilterParser().parse("\(line)\n\(line.replacing("##", with: "#@#"))", listID: "ublock-filters", slot: .ads)
        #expect(WebExtensionCompiler().compile(parsedLists: [excepted]).activeScriptletCount == 0)
    }

    @Test("trusted-set-cookie is its own scriptlet and only trusted lists may use it")
    func trustedSetCookieNeedsTrustedList() {
        #expect(AuditedScriptlet.resolve("trusted-set-cookie")?.name == "trusted-set-cookie")
        #expect(AuditedScriptlet.resolve("trusted-set-cookie-reload")?.name == "trusted-set-cookie-reload")
        #expect(AuditedScriptlet.resolve("set-cookie-reload")?.name == "set-cookie-reload")
        let line = "a.test##+js(trusted-set-cookie, cb, x, 1year)"
        let untrusted = FilterParser().parse(line, listID: "some-subscription", slot: .custom)
        let bundle = WebExtensionCompiler().compile(parsedLists: [untrusted])
        #expect(bundle.scriptletsByDomain["a.test"] == nil)
        #expect(bundle.unsupportedScriptletCount == 1)
    }

    @Test("Rules that click or store any value: what the lists write is accepted, what Aspis cannot do is refused", arguments: [
        ("trusted-click-element, button.reject-all", true),
        ("trusted-click-element, 'button.settings, button.save', , 1000", true),
        ("trusted-click-element, '31000, .VerifyBtn, 100, .NextBtn, 33000'", true),
        ("trusted-click-element, 'button[title=\"Yes, I agree\"], :is(.a, .b)'", true),
        ("trusted-click-element, #cmpwrapper >>> .cmpboxbtnyes, '', 1500", true),
        ("trusted-click-element, when-visible:#reject-all", true),
        (#"trusted-click-element, a[href="javascript:Didomi.setUserDisagreeToAll()"], , 1000"#, true),
        (#"trusted-click-element, 'xpath://button[contains(text(), "Reject")]'"#, true),
        ("trusted-click-element, #accept, !cookie:/^gpt_ppid[^=]+=/, 5000", true),
        ("trusted-click-element, #accept, 'cookie:consent, localStorage:promo=yes'", true),
        ("trusted-set-local-storage-item, consent, '{\"ads\":false,\"at\":$now$}'", true),
        ("trusted-set-session-storage-item, consent, ''", true),
        ("trusted-set-local-storage-item, consent, x, , reload, 1", true),
        ("trusted-set-local-storage-item, consent, x, , renew, 1", false),
        ("trusted-click-element", false),
        ("trusted-click-element, 1000", false),
        ("trusted-click-element, '.a, , .b'", false),
        ("trusted-click-element, 'button:nonsense(x)'", false),
        ("trusted-click-element, #host >>>", false),
        ("trusted-click-element, xpath:", false),
        ("trusted-click-element, .a, 1000", false),
        ("trusted-click-element, .a, sessionStorage:x", false),
        ("trusted-click-element, .a, , soon", false),
        ("trusted-click-element, .a, , , reloadAfterClick:200", false),
        ("trusted-set-local-storage-item, consent", false),
        ("trusted-set-local-storage-item, , x", false)
    ])
    func clickAndStorageArguments(call: String, isAccepted: Bool) {
        func active(_ listID: String) -> Int {
            let parsed = FilterParser().parse("a.test##+js(\(call))", listID: listID, slot: .annoyances)
            return WebExtensionCompiler().compile(parsedLists: [parsed]).activeScriptletCount
        }
        #expect(active("ublock-annoyances-cookies") == (isAccepted ? 1 : 0))
        #expect(active("some-subscription") == 0, "only trusted lists may click or store any value")
    }

    @Test("A rule that clicks is not a scriptlet of the page, and exceptions and paused sites hold for it too")
    func clicksAreRulesOfTheirOwn() {
        let parsed = FilterParser().parse("""
        a.test,b.test,c.test##+js(trusted-click-element, .no)
        a.test##+js(trusted-click-element, .no)
        a.test##+js(set-constant, ads, false)
        b.test#@#+js(trusted-click-element)
        sub.a.test#@#+js(trusted-click-element, .no)
        @@||c.test^$document
        """, listID: "user-custom-rules", slot: .annoyances)
        let bundle = WebExtensionCompiler().compile(parsedLists: [parsed])
        #expect(bundle.clicksByDomain?.keys.sorted() == ["a.test"])
        #expect(bundle.clicksByDomain?["a.test"]?.map(\.excludedDomains) == [["sub.a.test"]])
        #expect(bundle.scriptletsByDomain["a.test"]?.map(\.name) == ["set-constant"])
        #expect(bundle.activeScriptletCount == 2)
    }

    // MARK: webext-9 / webext-2

    @Test("Paused sites keep their scriptlets and procedural rules in the bundle; only DNR excludes them")
    func pausedSitesStayInTheBundle() {
        let rules = """
        paused.test##+js(set-constant, gate, false)
        paused.test##div:has-text(Sponsored)
        ||paused.test^$removeparam=foo
        """
        let parsed = FilterParser().parse(rules, listID: "user-custom-rules", slot: .custom)
        let bundle = WebExtensionCompiler().compile(parsedLists: [parsed], allowlistedDomains: ["paused.test"])
        #expect(bundle.scriptletsByDomain["paused.test"]?.count == 1)
        #expect(bundle.proceduralByDomain["paused.test"]?.count == 1)
        #expect(bundle.dnrRemoveParamRules.compactMap(\.sparedWebsites) == [["paused.test"], ["paused.test"]])
        let resumed = bundle.patchingAllowlist(oldAllowlist: ["paused.test"], newAllowlist: [])
        #expect(resumed.dnrRemoveParamRules == bundle.dnrRemoveParamRules.filter { $0.sparedWebsites == nil })
        #expect(resumed.patchingAllowlist(oldAllowlist: [], newAllowlist: ["paused.test"]).dnrRemoveParamRules == bundle.dnrRemoveParamRules)

        // A list's own `@@||site^$document` still removes them
        let exempt = FilterParser().parse(rules + "\n@@||paused.test^$document", listID: "ublock-filters", slot: .ads)
        let exemptBundle = WebExtensionCompiler().compile(parsedLists: [exempt])
        #expect(exemptBundle.scriptletsByDomain["paused.test"] == nil)
        // but not one for the pages of some websites only.
        let partly = FilterParser().parse(rules + "\n@@||paused.test^$document,domain=other.*", listID: "ublock-filters", slot: .ads)
        #expect(WebExtensionCompiler().compile(parsedLists: [partly]).scriptletsByDomain["paused.test"] != nil)
    }

    @Test("All $removeparam rules share one priority and the built-in rules have the low IDs")
    func removeParamRulesShareOnePriority() {
        let parsed = FilterParser().parse("||a.test^$removeparam=foo\n||b.test^$removeparam=bar", listID: "ublock-privacy", slot: .privacy)
        let rules = WebExtensionCompiler().compile(parsedLists: [parsed]).dnrRemoveParamRules
        let builtIn = rules.filter { $0.id < WebExtensionCompiler.firstListDNRRuleID }
        #expect(rules.count == builtIn.count + 2)
        #expect(builtIn.flatMap { $0.action.redirect?.transform.queryTransform.removeParams ?? [] }
            == WebExtensionCompiler.baselineTrackingParams)
        #expect(Set(rules.map(\.priority)) == [WebExtensionCompiler.removeParamDNRPriority])
    }

    @Test("A $removeparam rule matches only URLs that carry the parameter, or it would cancel blocks", arguments: [
        ("*", ["^ref="]),
        ("||a.test^", ["||a.test^*^ref="]),
        ("||a.test/page^", ["||a.test/page^ref=", "||a.test/page^*^ref="]),
        ("/click/*", ["/click/*^ref="]),
        ("||a.test/?ref=", ["||a.test/?ref="]),
        ("/end|", ["/end|"])
    ])
    func removeParamFilterNamesTheParameter(pattern: String, expected: [String]) {
        #expect(WebExtensionCompiler.urlFilters(matching: pattern, withParam: "ref") == expected)
    }

    // MARK: webext-1 snapshot

    @Test("The snapshot keeps only invocations every platform compiles, and groups related hosts in one shard")
    func snapshotBuild() throws {
        let shared = "x.test##+js(set-constant, a, false)\nsub.x.test##+js(set-constant, b, false)\ny.test##+js(set-constant, c, false)\n"
        let desktop = FilterParser().parse(shared + "y.test##+js(set-constant, desktopOnly, 1)\n1.2.3.4##+js(set-constant, ip, 1)", listID: "ublock-filters", slot: .ads)
        let mobile = FilterParser().parse(shared + "z.test##+js(set-constant, mobileOnly, 1)", listID: "ublock-filters", slot: .ads)
        let compiler = WebExtensionCompiler()
        let snapshot = ScriptletSnapshot.build(
            from: [compiler.compile(parsedLists: [desktop]), compiler.compile(parsedLists: [mobile])],
            lists: [.init(id: "ublock-filters", version: "1")],
            generatedAt: "2026-12-17",
            shardCount: 8
        )
        #expect(Set(snapshot.keys.keys) == ["x.test", "sub.x.test", "y.test"])
        let yNames = try #require(snapshot.keys["y.test"]).invocations.map { snapshot.invocations[$0].args[0] }
        #expect(yNames == ["c"])
        let x = try #require(snapshot.keys["x.test"]), sub = try #require(snapshot.keys["sub.x.test"])
        #expect(x.group == sub.group && x.shard == sub.shard)
        #expect(snapshot.keys["y.test"]?.group != x.group)

        let decoded = try ScriptletSnapshot.decode(indexJSON: try snapshot.indexJSON())
        #expect(decoded == snapshot)

        #expect(ScriptletSnapshot.isRegistrableHostKey("www.example.co.uk"))
        #expect(!ScriptletSnapshot.isRegistrableHostKey("1.2.3.4"))
        #expect(!ScriptletSnapshot.isRegistrableHostKey("example.*"))
        #expect(!ScriptletSnapshot.isRegistrableHostKey("localhost"))
        #expect(!ScriptletSnapshot.isRegistrableHostKey("bücher.de"))
    }

    @Test("Text from a list's header never reaches a shard's JavaScript")
    func listHeadersStayOutOfShards() throws {
        let parsed = FilterParser().parse("x.test##+js(set-constant, a, false)", listID: "ublock-filters", slot: .ads)
        let hostile = "1 */ globalThis.__listCodeRan = true; /*"
        let snapshot = ScriptletSnapshot.build(
            from: [WebExtensionCompiler().compile(parsedLists: [parsed])],
            lists: [.init(id: "easylist", version: hostile)],
            generatedAt: "2026-12-17 */ globalThis.__listCodeRan = true; /*",
            shardCount: 1
        )
        let shard = try snapshot.renderShard(0)
        #expect(!shard.contains("__listCodeRan"))
        #expect(try ScriptletSnapshot.decode(indexJSON: try snapshot.indexJSON()).lists.first?.version == hostile)
    }

    @Test("The committed shard files match the committed index and the current scriptlet runtime")
    func committedShardsAreCurrent() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("WebExtension", isDirectory: true)
        let snapshotDir = resources.appendingPathComponent("snapshot", isDirectory: true)
        let snapshot = try ScriptletSnapshot.decode(indexJSON: Data(contentsOf: snapshotDir.appendingPathComponent("index.json")))
        #expect(snapshot.keys.count > 10_000)
        #expect(snapshot.keys["www.youtube.com"] != nil)
        for shard in 0..<snapshot.shardCount {
            let committed = try String(
                contentsOf: snapshotDir.appendingPathComponent(ScriptletSnapshot.shardFileName(shard)), encoding: .utf8
            )
            #expect(
                committed == (try snapshot.renderShard(shard)),
                "Shard \(shard) is stale: run scripts/refresh-scriptlet-snapshot.sh --render-only"
            )
        }
    }
}
