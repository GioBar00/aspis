// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import Foundation
import Testing

/// What holds for every add-on, so that a new one cannot miss it.
@Suite("Add-ons")
struct AddOnsTests {
    private actor Server: HTTPFetching {
        private(set) var asked: [URL] = []
        let answer: String
        init(_ answer: String) { self.answer = answer }

        func fetch(url: URL, etag _: String?, lastModified _: String?, networks _: AllowedNetworks) async throws -> HTTPFetchResult {
            asked.append(url)
            return HTTPFetchResult(statusCode: 200, data: Data(answer.utf8))
        }
    }

    private static let videoID = "dQw4w9WgXcQ"
    /// Those that ask a server.
    private static let questions: [AddOn: [String: String]] = [
        .skipSponsors: ["action": "sponsorParts", "videoID": videoID, "length": "212"],
        .showDislikes: ["action": "dislikes", "videoID": videoID],
        .betterTitles: ["action": "videoTitles", "videoIDs": videoID],
    ]
    private static let settingNames: [AddOn: String] = [
        .skipSponsors: "skipsSponsors", .showDislikes: "showsDislikes", .betterTitles: "showsBetterTitles", .stopAutoplay: "stopsAutoplay", .pictureInPicture: "popsOutVideos",
        .doNotSell: "asksNotToSell", .appleVideoControls: "usesAppleVideoControls", .copyAndPaste: "allowsCopyAndPaste", .shortsAsVideos: "opensShortsAsVideos", .fixedVideoQuality: "fixesVideoQuality", .quietYouTube: "quietsYouTube", .searchWithoutAI: "searchesWithoutAI",
    ]

    @Test("Each one is off at first, asks its server only while it is on, and never in a build without it", arguments: AddOn.allCases)
    func asksOnlyWhileOn(_ addOn: AddOn) async throws {
        let question = Self.questions[addOn], name = try #require(Self.settingNames[addOn])
        let store = makeTempStore(), server = Server("[]")
        let handler = WebExtensionNativeMessageHandler(store: store, features: Set(BuildFeature.allCases), httpClient: server, updatesLists: false)
        func isOnInExtension(_ handler: WebExtensionNativeMessageHandler) async -> Bool? {
            (await handler.handleMessageResponse(["action": "getBundle"]).dictionary["settings"] as? [String: Any])?[name] as? Bool
        }

        #expect(!AspisConfiguration().addOns[addOn])
        #expect(await isOnInExtension(handler) == false)
        func isAnswered(by handler: WebExtensionNativeMessageHandler) async -> Bool? {
            guard let question else { return nil }
            return await handler.handleMessageResponse(question).dictionary["ok"] as? Bool
        }
        #expect(await isAnswered(by: handler) != true)
        #expect(await server.asked.isEmpty)

        try await store.mutateConfiguration { $0.addOns[addOn] = true }
        let settings = await store.loadConfiguration().addOns
        #expect(AddOn.allCases.filter { settings[$0] } == [addOn])
        #expect(await isOnInExtension(handler) == true)
        _ = await isAnswered(by: handler)
        #expect(await server.asked.count == (question == nil ? 0 : 1))

        let without = WebExtensionNativeMessageHandler(
            store: store, features: Set(BuildFeature.allCases).subtracting([addOn.feature]), httpClient: server, updatesLists: false
        )
        #expect(await isOnInExtension(without) == false)
        #expect(await isAnswered(by: without) != true)
        #expect(await server.asked.count == (question == nil ? 0 : 1))
    }

    @Test("The settings of every add-on survive a save and a backup")
    func settings() async throws {
        var chosen = AddOnSettings(alsoSkips: [.intro], videoQuality: .p480, hiddenOnYouTube: [.comments])
        for addOn in AddOn.allCases { chosen[addOn] = true }
        #expect(try JSONDecoder().decode(AddOnSettings.self, from: JSONEncoder().encode(chosen)) == chosen)
        let store = makeTempStore()
        try await store.mutateConfiguration { [chosen] in $0.addOns = chosen }
        #expect(try await makeTempStore().importBackup(store.exportBackup()).addOns == chosen)
    }

    @Test("Each group has the add-ons it is named after, and a build without some of them keeps the others in their group")
    func groups() {
        let groups = Dictionary(grouping: AddOn.allCases, by: \.group)
        #expect(Set(groups.keys) == Set(AddOn.Group.allCases))
        #expect(groups[.videos] == [.stopAutoplay, .appleVideoControls, .pictureInPicture])
        #expect(groups[.browsing] == [.searchWithoutAI, .copyAndPaste, .doNotSell])
        #expect(groups[.youTube]?.count == AddOn.allCases.count - 6)
    }

    @Test("The add-ons that change pages of all websites can be off on one, each by itself", arguments: AddOn.allCases)
    func singleWebsites(_ addOn: AddOn) async throws {
        let parts: [AddOn: WebsitePart] = [.stopAutoplay: .autoplay, .appleVideoControls: .videoControls, .copyAndPaste: .copyAndPaste, .doNotSell: .doNotSell]
        #expect(addOn.websitePart == parts[addOn])
        guard let part = addOn.websitePart else { return }

        var config = AspisConfiguration()
        config.addOns[addOn] = true
        #expect(config.partsInUse.filter { $0.addOn != nil } == [part])
        config.set(part, isOn: false, on: "example.com")
        #expect(config.exceptions(for: part) == ["example.com"] && config.partsOff(on: "www.example.com") == [part])
        // It comes back from the file, and reaches Aspis: Extra.
        let store = makeTempStore()
        try await store.mutateConfiguration { [config] in $0 = config }
        #expect(await store.loadConfiguration().exceptions(for: part) == ["example.com"])
        let handler = WebExtensionNativeMessageHandler(store: store, httpClient: Server("[]"), updatesLists: false)
        let sent = await handler.handleMessageResponse(["action": "getBundle"]).dictionary["partsOff"] as? [String: [String]]
        #expect(sent?.filter { !$0.value.isEmpty } == [part.rawValue: ["example.com"]])
        config.set(part, isOn: true, on: "example.com")
        #expect(config.websiteExceptions.isEmpty)
    }

    @Test("The chosen quality reaches Aspis: Extra, and one this version does not know becomes the usual one")
    func videoQuality() async throws {
        let store = makeTempStore()
        try await store.mutateConfiguration { $0.addOns.videoQuality = .p1440 }
        let handler = WebExtensionNativeMessageHandler(store: store, httpClient: Server("[]"), updatesLists: false)
        let settings = await handler.handleMessageResponse(["action": "getBundle"]).dictionary["settings"] as? [String: Any]
        #expect(settings?["videoQuality"] as? Int == 1440)
        #expect(try JSONDecoder().decode(AddOnSettings.self, from: Data(#"{"videoQuality":4320}"#.utf8)) == AddOnSettings())
    }

    @Test("What Quiet YouTube hides reaches Aspis: Extra. Nothing stays nothing, and a part this version does not know is left out")
    func hiddenOnYouTube() async throws {
        let store = makeTempStore()
        try await store.mutateConfiguration { $0.addOns.hiddenOnYouTube = [.home, .comments] }
        let handler = WebExtensionNativeMessageHandler(store: store, httpClient: Server("[]"), updatesLists: false)
        let settings = await handler.handleMessageResponse(["action": "getBundle"]).dictionary["settings"] as? [String: Any]
        #expect(settings?["hiddenOnYouTube"] as? [String] == ["comments", "home"])
        func saved(_ json: String) throws -> Set<YouTubePart> { try JSONDecoder().decode(AddOnSettings.self, from: Data(json.utf8)).hiddenOnYouTube }
        #expect(try saved("{}") == [.shorts, .suggestions])
        #expect(try saved(#"{"hiddenOnYouTube":[]}"#) == [])
        #expect(try saved(#"{"hiddenOnYouTube":["home","stories"]}"#) == [.home])
    }

    @Test("The numbers and titles the server knows reach the page")
    func answers() async throws {
        let store = makeTempStore()
        try await store.mutateConfiguration { $0.addOns[.showDislikes] = true }
        let handler = WebExtensionNativeMessageHandler(
            store: store, httpClient: Server(#"{"id":"\#(Self.videoID)","dislikes":7,"deleted":false}"#), updatesLists: false
        )
        #expect(await handler.handleMessageResponse(Self.questions[.showDislikes]!).dictionary["dislikes"] as? Int == 7)
    }
}
