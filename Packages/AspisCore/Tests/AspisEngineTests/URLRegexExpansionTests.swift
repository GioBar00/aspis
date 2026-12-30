// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Foundation
import Testing

@Suite("Regular expressions of the filter lists")
struct URLRegexExpansionTests {
    @Test("Alternatives, counts, lazy quantifiers and a final \\b are written out", arguments: [
        ("(?:banner)_ad", ["(banner)_ad"]),
        ("(?:ad|ads)", ["ad", "ads"]),
        ("a|b", ["a", "b"]),
        ("fo{2,4}x", ["fooo?o?x"]),
        ("[a-f0-9]{3}", ["[a-f0-9][a-f0-9][a-f0-9]"]),
        ("a{2,}", ["aa+"]),
        ("a{0,1}b", ["a?b"]),
        ("foo.*?bar", ["foo.*bar"]),
        (#"\.js(?:\?|$)"#, [#"\.js\?"#, #"\.js$"#]),
        (#"\.js\b"#, [#"\.js[^a-zA-Z0-9_]"#, #"\.js$"#]),
        ("(?:^|x)y", ["^y", "xy"]),
        ("(?:a|b)?c", ["c", "ac", "bc"]),
        ("(?:a|b){1,2}", ["a", "b", "aa", "ab", "ba", "bb"]),
        (#"(-[a-z]+){2}\.com"#, [#"(-[a-z]+)(-[a-z]+)\.com"#])
    ])
    func writtenOut(raw: String, expected: [String]) {
        #expect(URLRegexExpansion.expand(raw) == expected)
    }

    @Test("What has no exact counterpart is left out", arguments: [
        "foo(?=bar)", "foo(?!bar)", "(?<=a)b", #"(a)\1"#, #"\bad"#, #"ad\b/x"#, #"-\b"#, "(?:ad|)", "ad||banner", "a|^",
        "(?:a|b)+c", "(?:a|b)*", "a{4,2}", "a{,2}", "a{x}", "a{65}", "x{1000}", "a++", "a**", "*a", "^*", "$a", "a^b", "(ab", "ab)", "()",
        "[a-j][k-z](?:a|b|c|d|e|f)(?:a|b|c|d|e|f)"
    ])
    func leftOut(raw: String) {
        #expect(URLRegexExpansion.expand(raw) == nil)
    }

    @Test("The written-out expressions match the same addresses as the original", arguments: [
        (#"^https?:\/\/[a-z]{8,15}\.xyz(\/(?:\d{1,5}|0NaN|page)){1,2}(?:\.html|\/)$"#, [
            "https://abcdefgh.xyz/12/page.html", "https://abcdefgh.xyz/12/", "https://abcdefg.xyz/12/", "https://abcdefgh.xyz/1/2/3/",
            "https://abcdefghijklmnop.xyz/1/", "http://abcdefgh.xyz/0NaN.html", "http://abcdefgh.xyz/0NaN.htmlx"
        ]),
        (#"\/(?:com|net)\/[a-z-]{3,5}\.html$"#, ["https://a.b/com/abc.html", "https://a.b/net/a-b-c.html", "https://a.b/org/abc.html", "https://a.b/net/ab.html"]),
        (#"^https:\/\/s\.example/[0-9]+\.js\b"#, ["https://s.example/1.js", "https://s.example/1.js?x", "https://s.example/1.json", "https://s.example/a.js"]),
        (#"^\w+:\/\/172\.(?:1[6-9]|2\d|3[01])(?:\.(?:[1-9]?\d|1\d\d|2(?:[0-4]\d|5[0-5]))){2}[:/]"#, [
            "http://172.16.0.1/", "https://172.31.255.254:8443/x", "http://172.32.0.1/", "http://172.16.0.1.example/", "https://a.example/172.16.0.1/"
        ])
    ])
    func sameMatches(raw: String, addresses: [String]) throws {
        func matches(_ expression: String, _ address: String) throws -> Bool {
            try NSRegularExpression(pattern: expression)
                .firstMatch(in: address, range: NSRange(address.startIndex..., in: address)) != nil
        }
        let expressions = try #require(URLRegexExpansion.expand(raw))
        for address in addresses {
            #expect(try expressions.contains { try matches($0, address) } == matches(raw, address), "\(address)")
        }
    }

    @Test("Each alternative becomes a rule of its own with the same options")
    func rulePerAlternative() throws {
        let parsed = FilterParser().parse(#"/^https:\/\/[a-z]{3}\.example\/(?:ads|pop)\//$script,3p,domain=a.example"#, listID: "t", slot: .ads)
        let payload = try #require(SafariRuleCompiler().compile(parsedLists: [parsed]).payloads[.ads])
        let rules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: payload.jsonData)
        #expect(rules.map(\.trigger.urlFilter) == [
            #"^https:\/\/[a-z][a-z][a-z]\.example\/ads\/"#, #"^https:\/\/[a-z][a-z][a-z]\.example\/pop\/"#
        ])
        #expect(rules.allSatisfy { $0.trigger.ifDomain == ["*a.example"] && $0.trigger.resourceType == ["script"] && $0.trigger.loadType == ["third-party"] })
    }
}
