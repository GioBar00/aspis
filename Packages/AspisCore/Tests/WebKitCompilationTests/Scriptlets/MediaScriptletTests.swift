// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Testing

@Suite("Scriptlets: playlists of videos")
struct MediaScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .media

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "m3u-prune removes pieces from an address, and the mark after them", ["m3u-prune", #"/ads\d/"#, "blob"],
            script: ##"const answer = async (text) => (await fetch(URL.createObjectURL(new Blob([text])))).text(); return (await answer("#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:5,\nfilm1.ts\n#EXT-X-DISCONTINUITY\n#EXTINF:5,\nads1.ts\n#EXTINF:5,\nads2.ts\n#EXT-X-DISCONTINUITY\n#EXTINF:5,\nfilm2.ts\n")).split("\n").join(" ");"##, expected: ##"#EXTM3U #EXT-X-VERSION:3 #EXTINF:5, film1.ts #EXT-X-DISCONTINUITY #EXTINF:5, film2.ts "##
        ),
        PageCase(
            "m3u-prune with the flag m removes whole lines only", ["m3u-prune", #"/#AD[^]+?#END\n?/gm"#],
            script: ##"const answer = async (text) => (await fetch(URL.createObjectURL(new Blob([text])))).text(); return (await answer("#EXTM3U\nfilm1.ts\n#AD\nx.ts\n#END\nfilm2.ts?#AD\n#END\n")).split("\n").join(" ");"##, expected: ##"#EXTM3U film1.ts film2.ts?#AD #END "##
        ),
        PageCase(
            "Other texts stay as they are", ["m3u-prune", "ads"], ["xml-prune", "ads"],
            script: #"const answer = async (text) => (await fetch(URL.createObjectURL(new Blob([text])))).text(); return await answer("ads, ads");"#, expected: #"ads, ads"#
        ),
        PageCase(
            "xml-prune finds elements by selector", ["xml-prune", #"Period[id*="-ad-"]"#, "MPD"],
            script: #"const answer = async (text) => (await fetch(URL.createObjectURL(new Blob([text])))).text(); return await answer("<MPD><Period id=\"x-ad-1\"/><Period id=\"film\"/></MPD>");"#, expected: #"<MPD><Period id="film"/></MPD>"#
        ),
        PageCase(
            "xml-prune removes attributes by XPath, also in bytes for XMLHttpRequest", ["xml-prune", #"xpath(//*[name()="MPD"]/@duration | //*[name()="Ad"])"#],
            script: #"const address = URL.createObjectURL(new Blob(["<MPD duration=\"5\"><Ad/><Film/></MPD>"])); return await new Promise((done) => { const x = new XMLHttpRequest(); x.open("GET", address); x.responseType = "arraybuffer"; x.onload = () => done(new TextDecoder().decode(x.response)); x.send(); });"#, expected: #"<MPD><Film/></MPD>"#
        ),
        PageCase(
            "xml-prune does nothing without what its second argument asks for", ["xml-prune", "Ad", "Marker"],
            script: #"const answer = async (text) => (await fetch(URL.createObjectURL(new Blob([text])))).text(); return await answer("<MPD><Ad/></MPD>");"#, expected: #"<MPD><Ad/></MPD>"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
