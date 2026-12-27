// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import AspisShieldControl
import Foundation
import Testing

@Suite("BuildFlavor, AppGroup & Flavor Enforcement")
struct BuildFlavorTests {

    @Test("BuildFlavor resolves accurately from Info.plist dictionary without SwiftPM #if flags")
    func infoPlistResolution() {
        #expect(BuildFlavor.from(infoDictionary: nil) == .personal)
        #expect(BuildFlavor.from(infoDictionary: [:]) == .personal)
        #expect(BuildFlavor.from(infoDictionary: ["AspisBuildFlavor": "personal"]) == .personal)
        #expect(BuildFlavor.from(infoDictionary: ["AspisBuildFlavor": "appStore"]) == .appStore)
        #expect(BuildFlavor.from(infoDictionary: ["AspisBuildFlavor": "AppStore"]) == .appStore)
    }

    @Test("The list in Info.plist says what a build includes; without one, everything is included")
    func featuresFromInfoPlist() {
        #expect(BuildFeature.included(in: nil) == Set(BuildFeature.allCases))
        #expect(BuildFeature.included(in: ["AspisFeatures": " skipSponsors  fromTheFuture "]) == [.skipSponsors])
        #expect(BuildFeature.included(in: ["AspisFeatures": ""]) == [])
        #expect(AddOn.included(in: []) == [])
        #expect(AddOn.included(in: Set(BuildFeature.allCases)) == AddOn.allCases)
    }

    /// A misspelt name would silently leave a feature out.
    @Test("Both builds list only features that exist, and hand the list to the app and Aspis: Extra", arguments: ["Personal", "AppStore"])
    func featuresOfTheBuilds(build: String) throws {
        let root = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        func text(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }
        let lines = try text("Config/\(build).xcconfig").split(separator: "\n").filter { $0.hasPrefix("ASPIS_FEATURES") }
        // The App Store build has a second line for the Mac.
        let everywhere = "ASPIS_FEATURES = ", mac = "ASPIS_FEATURES[sdk=macosx*] = "
        #expect(lines.count == (build == "Personal" ? 1 : 2) && lines.allSatisfy { $0.hasPrefix(everywhere) || $0.hasPrefix(mac) })
        for line in lines {
            let names = try #require(line.components(separatedBy: " = ").last).split(separator: " ").map(String.init)
            #expect(names.filter { BuildFeature(rawValue: $0) == nil } == [])
            #expect(Set(names).count == names.count)
            #expect(names.contains("dnsShield") == (build == "Personal" || line.hasPrefix(mac)), "on the iPhone it is a VPN that filters")
        }
        // The flag decides whether its code is in the app, so the two have to agree.
        let flags = try text("Config/\(build).xcconfig").split(separator: "\n").filter { $0.hasPrefix("SWIFT_ACTIVE_COMPILATION_CONDITIONS") }
        #expect(flags.count == lines.count)
        for (flag, line) in zip(flags, lines) {
            #expect(flag.contains("[sdk=macosx*]") == line.contains("[sdk=macosx*]"))
            #expect(flag.contains("ASPIS_DNS_SHIELD") == line.contains("dnsShield"))
        }
        for plist in ["Aspis/Info.plist", "Extensions/WebExtension/Info.plist"] {
            #expect(try text(plist).contains("<key>AspisFeatures</key>\n\t<string>$(ASPIS_FEATURES)</string>"))
        }
    }

    @Test("The App Store version links to the source of its own version, and a privacy policy only shows once it has an address")
    func publicLinks() {
        let store = PublicLinks(infoDictionary: [
            "AspisBuildFlavor": "appStore", "CFBundleShortVersionString": "1.2.1", "AspisPrivacyPolicy": "https://example.com/privacy",
        ])
        #expect(store.sourceCode == "https://github.com/GioBar00/aspis/releases/tag/v1.2.1")
        #expect(store.privacyPolicy == "https://example.com/privacy")

        let personal = PublicLinks(infoDictionary: ["AspisBuildFlavor": "personal", "CFBundleShortVersionString": "1.2.1", "AspisPrivacyPolicy": ""])
        #expect(personal.sourceCode == "https://github.com/GioBar00/aspis")
        #expect(personal.privacyPolicy == nil)
        // What is left of an address when someone forgets that `//` starts a comment in an xcconfig file.
        #expect(PublicLinks(infoDictionary: ["AspisPrivacyPolicy": "https:"]).privacyPolicy == nil)
        #expect(PublicLinks(infoDictionary: nil).sourceCode == "https://github.com/GioBar00/aspis")
    }

    @Test("Without the feature, the DNS Shield's coordinator does nothing")
    func dnsCoordinatorAppStoreGate() async {
        let coordinator = LiveDNSShieldCoordinator(features: [])
        #expect(await coordinator.status() == .notInThisBuild)
        await #expect(throws: DNSShieldError.self) {
            try await coordinator.start()
        }
        #expect(await coordinator.fetchLiveSnapshot() == nil)
        #expect(await NoDNSShield().status() == .notInThisBuild)
        await #expect(throws: DNSShieldError.notInThisBuild) { try await NoDNSShield().start() }
    }
}
