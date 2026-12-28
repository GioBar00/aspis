// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
import JavaScriptCore
import Testing

@Suite("Scriptlets: JSON and objects")
struct JSONScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .json

    /// Edits `json` through `trusted-edit-inbound-object` (or the plain form) on `JSON.stringify`.
    private func edit(_ json: String, _ query: String, trusted: Bool = true) throws -> String? {
        let ctx = try context()
        guard run(ctx, trusted ? "trusted-edit-inbound-object" : "edit-inbound-object", ["JSON.stringify", "0", query]) else { return nil }
        return ctx.evaluateScript("JSON.stringify(\(json))")?.toString()
    }

    @Test("JSONPath queries choose, remove and change what uBlock Origin documents", arguments: [
        // Filters of the older form test the object itself, as the YouTube rules use them
        (#"{"a":1,"ua":"x; oaeb"}"#, #"[?.a][?.ua*="oaeb"]+={"params":"p"}"#, #"{"a":1,"ua":"x; oaeb","params":"p"}"#),
        (#"{"a":1,"ua":"x"}"#, #"[?.a][?.ua*="oaeb"]+={"params":"p"}"#, #"{"a":1,"ua":"x"}"#),
        (#"{"c":{"n":"WEB"}}"#, #".c[?.n=="WEB"]+={"s":"CHANNEL"}"#, #"{"c":{"n":"WEB","s":"CHANNEL"}}"#),
        (#"{"x":[{"contents":[{"ad":1},{"b":2},{"ad":3}]}]}"#, "..contents.*[?.ad]", #"{"x":[{"contents":[{"b":2}]}]}"#),
        (#"{"p":{"url":"/a?list=1"}}"#, #"[?!..url*="list="]+={"n":1}"#, #"{"p":{"url":"/a?list=1"}}"#),
        (#"{"p":{"url":"/a"}}"#, #"[?!..url*="list="]+={"n":1}"#, #"{"p":{"url":"/a"},"n":1}"#),
        (#"{"r":"https://y/"}"#, ##"[?.r=/^https/].r=repl({"regex":"(?:#mark)?$","replacement":"#mark"})"##, ##"{"r":"https://y/#mark"}"##),
        (#"{"r":"abc"}"#, #".r=repl({"pattern":"b","replacement":"-"})"#, #"{"r":"a-c"}"#),
        (#"{"r":"A1"}"#, #".r=repl({"regex":"/a/i","replacement":""})"#, #"{"r":"1"}"#),
        // RFC 9535: a filter chooses children
        (#"{"book":[{"p":5},{"p":12},{"q":1}]}"#, "v2:$..book[?@.p>10]", #"{"book":[{"p":5},{"q":1}]}"#),
        (#"{"book":[{"p":5},{"p":22}]}"#, "v2:$..book[?@.p>20].p=0", #"{"book":[{"p":5},{"p":0}]}"#),
        (#"{"a":[1,5,9]}"#, "$.a[?@>=5]", #"{"a":[1]}"#),
        (#"{"a":[{"t":"x"},{"t":"y"},{}]}"#, #"$.a[?@.t!="x"]"#, #"{"a":[{"t":"x"}]}"#),
        // Selectors
        (#"{"o":{"j j":1,"k":2}}"#, "$.o['j j']", #"{"o":{"k":2}}"#),
        (#"{"a":[1,2,3]}"#, "$.a[-1]", #"{"a":[1,2]}"#),
        (#"{"a":[1,2,3]}"#, "$.a[0]", #"{"a":[2,3]}"#),
        (#"{"a":{"x":1,"y":2,"z":3}}"#, #"$.a["x","z"]"#, #"{"a":{"y":2}}"#),
        (#"{"adv_a":1,"b":2}"#, "v2:$./^adv_/", #"{"b":2}"#),
        (#"{"a":[1,2]}"#, ".a.*", #"{"a":[]}"#),
        (#"{"a":[1,2]}"#, ".a.length", #"{"a":[1,2]}"#),
        // Only what is there is changed, and an assigned value may contain anything
        (#"{"b":1}"#, ".ads=false", #"{"b":1}"#),
        (#"{"ads":true}"#, #".ads={"x":"=;]"}"#, #"{"ads":{"x":"=;]"}}"#)
    ])
    func jsonPathEdits(object: String, query: String, expected: String) throws {
        #expect(try edit(object, query) == expected)
    }

    @Test("A query Aspis cannot run is refused when compiling and in the page alike")
    func jsonPathIsCheckedTheSameInSwiftAndJavaScript() throws {
        // The first ones are from the lists.
        let queries = [
            #"[?.attestationRequest][?.context.client.userAgent*="channel"].context.client[?.clientName=="WEB"]+={"clientScreen":"CHANNEL"}"#,
            ##"[?.attestationRequest][?.context.client.userAgent=/channel|oaeb|eafg|yaf4/].playbackContext.contentPlaybackContext.referer=repl({"regex":"(?:#reloadxhr)?$","replacement":"#reloadxhr"})"##,
            #"[?..playbackContext.contentPlaybackContext][?!.attestationRequest][?!.params^="YAHIAQ"]..client[?.clientName=="WEB"]+={"clientScreen":"CHANNEL"}"#,
            "..itemSectionRenderer.contents.*[?.adSlotRenderer]", #"..node[?.*.__typename=="SponsoredData"]"#,
            "v2:$.param_stores.*./^interstitial_/.value.shouldShow=false", #"$+={"ads_suppressed":true}"#, #".ads_mode="0""#,
            #"$.xplayerPluginSettings./^(ads|banner|bannerBottom)$/"#, ".bannerConfig..advertise.*", "$..durationInSeconds=0",
            #"$[?.operationName=="sendExperimentMeasurementReferences"].*"#, "[?.context.bidRequestId].*", ".streams.*.adUnits=[]",
            #"$.["onload","onerror"]"#, "v2:$..[/^b/]..price", "$..[?@.a]", "$[*]", ".a[?.b=/[/]x/i]", ".a-b", ".$a",
            // Refused: a function call, chains, the whole object, wrong syntax
            #"v2:$.["onload"]=call(["${obj}","removeAttribute","${key}"])"#, "=call([null,\"alert\"])", "v2:$.a;$.b", "$.a{1,}",
            "", "$", "v2:", "[?.a]", "$[?.a]", "abc", ".", "..", ".a.", ".a[", ".a[?", ".a[?]", ".a[?@]x", ".a[?.b!=1]", "v2:$.a[?.b]",
            "..[?.a]", ".a[?.b[?.c]]", ".a[?.b==]", ".a[?.b==x]", ".a[1:5]", ".a=", ".a=x", ".a+=1", ".a+=[1]", ".a~=1", ".a=repl({})",
            #".a=repl({"regex":"x"})"#, #".a=repl({"regex":"x","pattern":"x","replacement":""})"#, #".a["b""#, "$.a[?@.b>1 && @.c<2]"
        ]
        for query in queries {
            for trusted in [true, false] {
                let swift = JSONPathSyntax.accepts(query, trusted: trusted)
                let javaScript = try edit("{}", query, trusted: trusted) != nil
                #expect(javaScript == swift, "\(query), trusted: \(trusted), Swift says \(swift)")
            }
        }
        #expect(queries.prefix(21).allSatisfy { JSONPathSyntax.accepts($0, trusted: true) })
        #expect(!queries.dropFirst(21).contains { JSONPathSyntax.accepts($0, trusted: true) })
        // Without trust, a query can only remove something.
        #expect(queries.filter { JSONPathSyntax.accepts($0, trusted: false) }.allSatisfy { !$0.contains("={") && !$0.contains("=repl") })
    }

    @Test("edit-inbound-object edits a copy, at a position from the start or the end, and leaves cyclic objects alone")
    func editInboundObject() throws {
        let ctx = try context()
        ctx.evaluateScript("globalThis.api = { send(...args) { return args; } };")
        #expect(run(ctx, "edit-inbound-object", ["api.send", "-1", "..ad"]))
        #expect(!run(ctx, "edit-inbound-object", ["api.missing", "0", "..ad"]))
        #expect(!run(ctx, "edit-inbound-object", ["api.send", "", "..ad"]))
        ctx.evaluateScript("""
            const mine = { ad: 1, b: { ad: 2 } }; const got = api.send({ ad: 1 }, mine);
            const loop = { b: 1 }; loop.self = loop; const loopSent = api.send(loop)[0] === loop;
            const same = {}; const untouched = api.send(same)[0] === same;
        """)
        #expect(ctx.evaluateScript("JSON.stringify([got, mine])")?.toString() == #"[[{"ad":1},{"b":{}}],{"ad":1,"b":{"ad":2}}]"#)
        #expect(ctx.evaluateScript("loopSent && untouched")?.toBool() == true)
    }

    @Test("Prune paths support [-], {-}, [] and {} as in uBlock Origin")
    func prunePathSegments() throws {
        let ctx = try context()
        #expect(run(ctx, "json-prune", ["items.[-].ad"]))
        #expect(run(ctx, "json-prune", ["slots.{-}.sponsor"]))
        #expect(run(ctx, "json-prune", ["list.[].tracking"]))
        #expect(run(ctx, "json-prune", ["map.{}.beacon"]))
        ctx.evaluateScript("""
            var r = JSON.parse('{"items":[{"ad":1},{"id":2},{"ad":3}],"slots":{"a":{"sponsor":1},"b":{"x":1}},"list":[{"tracking":1,"v":1}],"map":{"k":{"beacon":1,"v":2}}}');
        """)
        #expect(ctx.evaluateScript("JSON.stringify(r)")?.toString()
            == #"{"items":[{"id":2}],"slots":{"b":{"x":1}},"list":[{"v":1}],"map":{"k":{"v":2}}}"#)
    }
}
#endif
