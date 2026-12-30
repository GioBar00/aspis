// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AppKit
import AspisCore
import AspisEngine
import Foundation
import SwiftUI
import Testing

@Suite("Home")
@MainActor
struct HomeTests {
    @Test("The title says what Safari said", arguments: [
        (Scenario.allOn, ShieldLook.on, false), (.setupNeeded, .off, true), (.switchOff, .partlyOn, true), (.safariSilent, .unknown, true),
    ])
    func title(scenario: Scenario, look: ShieldLook, needsSetup: Bool) async throws {
        let services = makeServices(scenario)
        await services.safari.checkSwitches()
        let model = ProtectionViewModel(services)
        #expect(model.look == look)
        let title: LocalizedStringResource = switch look {
        case .on: .homeOnTitle
        case .off: .homeOffTitle
        case .partlyOn: .homeGoneOffTitle
        default: services.safari.protection == .checking ? .homeCheckingTitle : .homeUnknownTitle
        }
        #expect(model.title == title)
        #expect(HomeViewModel(services).needsSetup == needsSetup)
    }

    @Test("While the shield shows an update, the title says so, unless something is wrong in Safari", arguments: [(Scenario.allOn, true), (.switchOff, false)])
    func updating(scenario: Scenario, isSaid: Bool) async throws {
        let server = HeldServer()
        let services = makeServices(scenario) { $0.http = server }
        await services.safari.checkSwitches()
        let model = ProtectionViewModel(services), before = model.title
        model.showShield(isWatched: true, reduceMotion: true)
        let update = Task { await model.update(reduceMotion: true) }
        try await wait { await server.requests > 0 }
        #expect(model.shield.isUpdating)
        #expect(model.title == (isSaid ? .homeUpdatingTitle : before))
        await server.open()
        await update.value
        try await wait { !model.shield.isShowingUpdate }
        #expect(model.title == before)
    }

    @Test("Turning blocking on speaks of loading, and an update of updating, with its progress below the button")
    func loadingIsNoUpdate() async throws {
        let server = HeldServer(), safari = HeldSafari()
        let services = makeServices { $0.http = server; $0.safari = safari }
        await services.safari.checkSwitches()
        let model = ProtectionViewModel(services)
        model.showShield(isWatched: true, reduceMotion: true)
        services.setBlocking(false)
        try await wait { !services.settings.configuration.isBlockingOn && !services.rules.isWorking }
        await safari.hold()
        services.setBlocking(true)
        try await wait { services.rules.isWorking }
        model.showShield(isWatched: true, reduceMotion: true)
        model.followWork(reduceMotion: true)
        try await wait { model.isUpdating }
        #expect(model.title == .homeLoadingTitle && model.updatingText == .homeLoadingText)
        #expect(!model.isShowingListUpdate && model.updateProgress == nil)
        #expect(await server.requests == 0)
        await safari.goOn()
        try await wait { !model.isUpdating }

        let update = Task { await model.update(reduceMotion: true) }
        try await wait { services.rules.download?.listCount ?? 0 > 0 }
        #expect(model.title == .homeUpdatingTitle && model.isShowingListUpdate)
        #expect(model.updateProgress == .updateChecked(0, services.settings.configuration.enabledListIDs.count))
        await server.open()
        await update.value
        try await wait { !model.shield.isShowingUpdate }
        #expect(model.updateProgress == nil && model.title == .homeOnTitle)
    }

    @Test("The link in Aspis: Extra leads to Advanced Mode and points at it, and no other link does anything")
    func link() {
        let navigation = AppNavigation()
        navigation.open(URL(string: "aspis://settings/other")!)
        #expect(!navigation.pointsAtAdvancedMode && navigation.settingsRequests == 0)
        #expect(navigation.settingsPane == .general)
        navigation.open(AspisLink.advancedMode)
        #expect(navigation.pointsAtAdvancedMode && navigation.settingsRequests == 1)
        #expect(navigation.settingsPane == .advanced)
        #expect(AppNavigation().settingsPane == .general, "Aspis does not remember the page")
    }

    @Test("A link with a filter list leads to Filters, or in standard mode to Advanced Mode, and changes nothing")
    func listLink() {
        let link = URL(string: "abp:subscribe?location=https%3A%2F%2Fexample.com%2Flist.txt&title=Example")!
        let navigation = AppNavigation()
        navigation.open(link)
        navigation.showOfferedList(in: AspisSection.visible(isAdvanced: true, features: []))
        #expect(navigation.section == .filters && !navigation.pointsAtAdvancedMode && navigation.mainWindowRequests == 1)
        #expect(navigation.offeredList == OfferedList(name: "Example", address: "https://example.com/list.txt"), "The page Filters takes it")

        let standard = AppNavigation()
        standard.open(link)
        standard.showOfferedList(in: AspisSection.visible(isAdvanced: false, features: []))
        #expect(standard.pointsAtAdvancedMode && standard.offeredList != nil)
    }

    @Test("The first tap on a category that is partly on turns all of it on")
    func partlyOn() async throws {
        let services = makeServices()
        await services.settings.save { $0.enabledListIDs.remove("easylist") }
        let model = HomeViewModel(services)
        #expect(model.isPartlyOn(.ads) && !model[blocks: .ads])
        model[blocks: .ads] = true
        #expect(model[blocks: .ads] && services.settings.configuration.enabledListIDs.contains("easylist"))
        await services.rules.waitUntilDone()
    }

    @Test("What Is New comes once after an update, and never to someone new")
    func news() {
        let updated = makeServices(.updated)
        let model = AppViewModel(services: updated, navigation: AppNavigation())
        #expect(model.showsNews)
        #expect(AppViewModel(services: updated, navigation: AppNavigation()).showsNews, "Nobody has closed it yet")
        model.showsNews = false
        #expect(!AppViewModel(services: updated, navigation: AppNavigation()).showsNews)
        #expect(!AppViewModel(services: makeServices(.setupNeeded), navigation: AppNavigation()).showsNews)
    }
}

@Suite("Own rules, own lists and websites")
@MainActor
struct OwnRulesTests {
    @Test("A rule from the form is saved at once, and what is being typed stays a draft")
    func form() async throws {
        let services = makeServices()
        let model = CustomRulesViewModel(services)
        model.text += "\n||half-typed"
        model.form.address = "ads.example.com"
        model.addRule()
        #expect(model.form == RuleForm())
        try await wait { services.settings.configuration.customRulesText.contains("||ads.example.com^") }
        #expect(!services.settings.configuration.customRulesText.contains("half-typed"))
        #expect(model.canSave && model.text.contains("||half-typed") && model.text.contains("||ads.example.com^"))
        await services.rules.waitUntilDone()
    }

    @Test("The domain of the network is suggested until someone adds or ignores it")
    func networkDomain() async throws {
        let services = makeServices { $0.networkDomains = { ["fritz.box", "home.example", "router.lan"] } }
        let model = DNSShieldViewModel(services)
        model.lookForNetworkDomain()
        #expect(model.newNetworkDomain == "fritz.box")
        model.ignoreNetworkDomain("fritz.box")
        #expect(model.newNetworkDomain == "home.example")
        model.addNetworkDomain("home.example")
        try await wait { services.settings.configuration.dnsShieldSettings.networkDNSDomains == ["home.example"] }
        let later = DNSShieldViewModel(services)
        later.lookForNetworkDomain()
        #expect(later.newNetworkDomain == nil)
    }

    @Test("Saved rules work even if the own rules were off, and what was typed stays until then")
    func editor() async throws {
        let services = makeServices()
        await services.settings.save { $0.usesOwnRules = false }
        let model = CustomRulesViewModel(services)
        let saved = model.text
        #expect(!model.canSave)
        model.text = saved + "\n||ads.example^"
        #expect(model.canSave && CustomRulesViewModel(services).text == model.text)
        model.discard()
        #expect(model.text == saved)

        model.text = saved + "\n||ads.example^"
        model.save()
        try await wait { services.settings.configuration.customRulesText.contains("||ads.example^") && !services.rules.isWorking }
        #expect(services.settings.configuration.usesOwnRules && !model.canSave)
    }

    @Test("A scriptlet that Aspis does not have counts as a problem, not as a rule")
    func unknownScriptlet() async {
        let model = CustomRulesViewModel(makeServices())
        model.text = "example.com##+js(nonsense, a)\nexample.com##+js(set-constant, a, 1)"
        await model.updatePreview()
        #expect(model.preview.scriptletRules == 1 && model.preview.skippedCount == 1)
        #expect(model.preview.problems.map(\.reason) == [.scriptlet("nonsense")])
    }

    @Test("Every own rule for Safari counts, also an exception with nothing to lift and a block without a host")
    func ownRulesForSafari() async {
        let model = CustomRulesViewModel(makeServices())
        model.text = "@@||shop.example^\n/banner/"
        await model.updatePreview()
        #expect(model.preview.nativeRules == 2 && model.preview.skippedCount == 0)
    }

    @Test("Only the public address of a list is accepted", arguments: ["", "lists.example/a.txt", "http://lists.example/a.txt", "https://127.0.0.1/a.txt"])
    func wrongAddress(_ address: String) async {
        let model = FilterListsViewModel(makeServices())
        #expect(await model.add(name: "", address: address, slot: .ads) == String(localized: .listsAddAddressInvalid))
        #expect(model.ownLists.isEmpty)
    }

    @Test("Lists are found by name, purpose and language, also as its speakers call it", arguments: [
        ("easyprivacy", "easyprivacy"), ("Svenska", "Swedish"), ("  ", nil), ("no-such-list", nil),
    ])
    func search(_ text: String, expected: String?) async {
        let services = makeServices()
        let model = FilterListsViewModel(services)
        model.search = text
        #expect(model.isSearching == (text != "  "))
        guard model.isSearching else { return }
        guard let expected else { return #expect(model.found.isEmpty && model.foundOwnLists.isEmpty) }
        #expect(model.found.contains { ($0.id + $0.name + $0.description).localizedCaseInsensitiveContains(expected) || $0.languages.contains("sv") })
        #expect(model.found.count < 10)

        await services.settings.save { $0.customSubscriptions = [CustomSubscription(name: "Mine", urlString: "https://lists.example/a.txt", slot: .ads, isEnabled: true)] }
        model.search = "lists.example mine"
        #expect(model.found.isEmpty && model.foundOwnLists.map(\.name) == ["Mine"])
    }

    @Test("A new list is called after its server, works at once and exists once")
    func newList() async throws {
        let services = makeServices()
        await services.settings.save { $0.usesOwnRules = false }
        let model = FilterListsViewModel(services)
        #expect(await model.add(name: " ", address: " https://lists.example/a.txt ", slot: .ads) == nil)
        #expect(model.ownLists.map(\.name) == ["lists.example"] && model.usesOwnRules)
        #expect(await model.add(name: "Again", address: "https://lists.example/a.txt", slot: .ads) == String(localized: .listsAddTwice))
        try await wait { if case .updated = model.state(of: model.ownLists[0]) { true } else { false } }

        model.delete(model.ownLists[0])
        try await wait { model.ownLists.isEmpty && !services.rules.isWorking }
        #expect(!services.settings.configuration.listStates.keys.contains { $0.hasPrefix("custom-") })
    }

    @Test("A list from a file works at once, without a server")
    func listFromFile() async throws {
        let services = makeServices()
        let model = FilterListsViewModel(services)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data("||ads.example^".utf8).write(to: url)
        let file = try #require(FileList(contentsOf: url))
        #expect(await model.add(name: " Mine ", file: file, slot: .ads) == nil)
        let list = try #require(model.ownLists.first)
        #expect(list.name == "Mine" && list.isFile)
        if case .updated = model.state(of: list) {} else { Issue.record("It should be there.") }
        try await wait { !services.rules.isWorking }
    }

    @Test("Websites are paused once, by whatever someone typed")
    func websites() async throws {
        let model = WebsitesViewModel(makeServices())
        #expect(await model.pause("not a website") == String(localized: .domainInvalid))
        #expect(await model.pause("https://www.news.example/today") == nil)
        let pause = try #require(model.pauses.first { $0.website == "news.example" })
        #expect(pause.end == nil)
        #expect(await model.pause("news.example") == String(localized: .websitesAlreadyPaused))
        model.setLength(.hour, of: pause)
        try await wait { model.pauses.contains { $0.website == "news.example" && $0.end != nil } }
        model.resume("news.example")
        try await wait { !model.pauses.contains { $0.website == "news.example" } }
    }

    @Test("What someone hid is in words, website by website, and comes back one by one or all at once")
    func hiddenParts() async throws {
        let services = makeServices()
        let model = WebsitesViewModel(services)
        #expect(model.hiddenWebsites.map(\.website) == ["news.example", "example.com"])
        let parts = model.hiddenParts(on: "news.example")
        #expect(parts.map(\.kind) == [.video, .area, .image, .area, .area])
        #expect(parts[2].title.contains("Get our app") && parts[4].title == "Newsletter popup")
        model.showAgain([parts[2]])
        #expect(model.hiddenParts(on: "news.example").map(\.rule) == parts.map(\.rule).filter { $0 != parts[2].rule })
        model.showAgain(model.hiddenParts(on: "news.example"))
        #expect(model.hiddenWebsites.map(\.website) == ["example.com"])
        await services.rules.waitUntilDone()
    }

    @Test("Single parts of Aspis go off on one website, and it leaves the list when all are on again")
    func partsOfAWebsite() async throws {
        let model = WebsitesViewModel(makeServices())
        #expect(model.chooseParts("not a website") == String(localized: .domainInvalid))
        #expect(model.chooseParts("https://www.news.example/today") == nil)
        let website = try #require(model.chosen)
        #expect(website == "news.example" && model.parts(for: website).contains(.ads) && model.isOn(.ads, on: website))
        model.set(.ads, isOn: false, on: website)
        #expect(!model.isOn(.ads, on: website) && model.isOn(.trackers, on: website))
        let exception = try #require(model.exceptions.first { $0.website == website })
        #expect(model.titles(of: exception) == WebsitePart.ads.title)
        model.set(.ads, isOn: true, on: website)
        #expect(!model.exceptions.contains { $0.website == website })
    }

    @Test("A redirect is added, goes off and is deleted, and what was typed stays while it is wrong")
    func redirects() throws {
        let model = RedirectsViewModel(makeServices())
        #expect(!model.canAdd)
        (model.from, model.to) = ("a.example", "https://a.example/")
        model.add()
        #expect(model.isInvalid && model.redirects.isEmpty && model.from == "a.example")
        model.to = "b.example"
        model.add()
        #expect(!model.isInvalid && model.from.isEmpty)
        let redirect = try #require(model.redirects.first)
        model[isOn: redirect] = false
        #expect(model.redirects.map(\.isOn) == [false])
        model.delete(redirect)
        #expect(model.redirects.isEmpty)
    }
}

@Suite("Add-ons")
@MainActor
struct AddOnsViewModelTests {
    @Test("Every add-on of this build is in one group, and no group is empty")
    func groups() {
        let groups = AddOnsViewModel(makeServices()).groups
        #expect(groups.flatMap(\.addOns).sorted { $0.rawValue < $1.rawValue } == AddOn.included().sorted { $0.rawValue < $1.rawValue })
        #expect(groups.allSatisfy { !$0.addOns.isEmpty })
    }

    @Test("An add-on goes off on one website by whatever someone typed, shows there under Websites, and comes back")
    func singleWebsites() throws {
        let services = makeServices()
        let model = AddOnsViewModel(services), websites = WebsitesViewModel(services)
        #expect(model.exceptions(for: .doNotSell) == [] && model.exceptions(for: .quietYouTube) == nil && model.exceptions(for: .pictureInPicture) == nil)
        #expect(model.turnOff(.doNotSell, on: "not a website") == String(localized: .domainInvalid))
        #expect(model.turnOff(.doNotSell, on: "https://www.news.example/today") == nil)
        #expect(model.exceptions(for: .doNotSell) == ["news.example"] && model.exceptions(for: .copyAndPaste) == [])
        #expect(!websites.isOn(.doNotSell, on: "news.example") && websites.isOn(.copyAndPaste, on: "news.example"))
        model.turnOn(.doNotSell, on: "news.example")
        #expect(model.exceptions(for: .doNotSell) == [] && !websites.exceptions.contains { $0.website == "news.example" })
    }
}

@Suite("Rule Helper")
@MainActor
struct RuleHelperTests {
    @Test("Every example waits for a website and then gives rules", arguments: [
        LocalizedStringResource.helperExampleCookies, .helperExampleSponsored, .helperExampleNewsletter, .helperExampleScroll,
    ])
    func examples(_ example: LocalizedStringResource) async throws {
        let model = RuleHelperViewModel(makeServices())
        model.request = String(localized: example)
        #expect(!model.canSuggest)
        model.website = "https://www.example.com/news"
        #expect(model.canSuggest)
        model.suggest()
        try await wait { model.response != nil }
        #expect(model.response?.suggestions.isEmpty == false)
    }

    @Test("A description that names the website is enough")
    func websiteInDescription() {
        let model = RuleHelperViewModel(makeServices())
        model.request = "Block ads.example.org"
        #expect(model.canSuggest)
        model.request = "Hide div.promo"
        #expect(!model.canSuggest)
    }
}

@Suite("Settings")
@MainActor
struct SettingsTests {
    @Test("Advanced Mode goes on only after its page, and what it changed shows when it is off")
    func advancedMode() async throws {
        let services = makeServices(.changed)
        let model = SettingsViewModel(services)
        #expect(model.hasAdvancedChanges && !model.isAdvanced)
        model.advancedSwitch = true
        #expect(model.isIntroducingAdvanced && !model.isAdvanced)
        model.isIntroducingAdvanced = false
        model.introductionClosed()
        #expect(!model.isAdvanced, "Someone only closed the page")
        model.advancedSwitch = true
        model.agreeToAdvanced()
        model.introductionClosed()
        #expect(model.isAdvanced)

        model.resetAdvanced()
        try await wait { services.message(.resetDone) }
        #expect(!model.hasAdvancedChanges && model.isAdvanced)
        #expect(services.settings.configuration.customRulesText.hasPrefix("example.com##.promo\n"))
        #expect(!services.settings.configuration.customRulesText.contains("||ads.example^"))
    }

    @Test("The settings from before a reset can be brought back, and a broken backup changes nothing")
    func backup() async throws {
        let services = makeServices()
        let model = BackupViewModel(services)
        let before = services.settings.configuration.allowlistedDomains
        model.reset()
        try await wait { services.message(.resetDone) }
        #expect(services.settings.configuration.allowlistedDomains.isEmpty)
        model.restore(try #require(model.earlierSettings.first))
        try await wait { services.message(.backupEarlierRestored) }
        #expect(services.settings.configuration.allowlistedDomains == before)

        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        try Data("no backup".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        model.restore(file)
        try await wait { services.settings.messages[.error] != nil }
        #expect(services.settings.configuration.allowlistedDomains == before)
    }

    @Test("The technical details name no website, own rule or address of an own list")
    func details() async throws {
        let services = makeServices()
        await services.settings.save {
            $0.customSubscriptions = [CustomSubscription(id: "one", name: "My list", urlString: "https://lists.example/one.txt")]
        }
        let details = AdvancedSettingsViewModel(services).details
        #expect(details.contains("easylist") && details.contains("paused websites=2"))
        for secret in ["example.com", "example.org", "promo", "lists.example", "My list"] { #expect(!details.contains(secret)) }
    }
}

@Suite("What the Mac draws itself")
@MainActor
struct AppKitThemeTests {
    @Test("An open menu has the theme's colour, and nothing else changes",
          .enabled(if: UserDefaults.standard.object(forKey: "AppleAccentColor") == nil, "A colour chosen for all apps goes first"))
    func menuColour() {
        // Nothing here waits, so no other test can show its theme in between.
        let center = NotificationCenter.default
        let usual = NSColor.controlAccentColor
        for theme in AppTheme.allCases {
            AppKitTheme.show(theme)
            #expect(NSColor.controlAccentColor == usual)
            center.post(name: NSMenu.didBeginTrackingNotification, object: nil)
            let color = NSColor.controlAccentColor
            #expect(color.usingColorSpace(.sRGB) == NSColor(theme.color).usingColorSpace(.sRGB))
            #expect(color != NSColor(theme.color), "Switches with this tint would lose it")
            center.post(name: NSMenu.didEndTrackingNotification, object: nil)
            #expect(NSColor.controlAccentColor == usual)
        }
    }
}
