// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

#if os(iOS)
/// The links to help, privacy and acknowledgements in the settings. On the Mac, the sidebar of `SettingsWindow` has them.
struct HelpSection: View {
    var body: some View {
        Section(.helpSection) {
            ForEach(SettingsPane.helpPages) { page in
                NavigationLink(value: page) { page.label }
            }
            GitHubLink(isRow: true)
        }
        .labelStyle(.themed)
    }
}
#endif

struct HelpPage: View {
    let pane: SettingsPane
    let features: Set<BuildFeature>

    var body: some View {
        switch pane {
        case .news: WhatIsNewView().pageTitle(.newsRow, isInline: true)
        case .privacy: PrivacyView(features: features)
        case .credits: AcknowledgementsView()
        default: HelpView(hasDNSShield: features.contains(.dnsShield))
        }
    }
}

private struct HelpView: View {
    let hasDNSShield: Bool

    var body: some View {
        Form {
            Section(.helpButtonTitle) {
                #if os(iOS)
                Text(.helpButtonIos)
                #else
                Text(.helpButtonMac)
                #endif
            }
            #if os(macOS)
            Section(.helpMenuBarTitle) {
                Text(.helpMenuBarText)
                Text(.helpMenuBarMissing)
            }
            #endif
            Section(.helpWebsiteTitle) {
                Text(.helpWebsiteText)
                Text(.helpWebsitePause)
            }
            Section(.helpAdTitle) {
                Text(.helpAdSetup)
                Text(.helpAdUpdate)
                Text(.helpAdHide)
                Text(.helpAdShowAgain)
            }
            Section(.helpVideosTitle) {
                Text(.helpVideosText)
            }
            Section(.helpAppsTitle) {
                Text(.helpAppsSafariOnly)
                if hasDNSShield {
                    Text(.helpAppsDns)
                    Text(.helpAppsBroken)
                }
            }
            Section(.helpSiriTitle) {
                Text(.helpSiriText)
            }
        }
        .pageTitle(.helpTitle, isInline: true)
    }
}

/// Every connection Aspis makes has to be in here.
private struct PrivacyView: View {
    let features: Set<BuildFeature>

    var body: some View {
        Form {
            Section {
                Text(.privacyNothingCollected)
                if let policy = PublicLinks.current.privacyPolicy { WebLink(title: .privacyPolicy, address: policy) }
            }
            Section(.privacyInternetTitle) {
                Text(.privacyInternetLists)
                Text(.privacyInternetOwnLists)
                if BuildFlavor.current == .appStore {
                    Text(.privacyInternetVersion)
                } else if let server = AddressVersions.server(of: Bundle.main.updateFeed) {
                    Text(.privacyInternetVersionServer(server))
                    Text(.privacyInternetVersionInstall)
                } else if let server = AddressVersions.server(of: Bundle.main.updateAddress) {
                    Text(.privacyInternetVersionServer(server))
                }
                if features.contains(.iCloudSync) { Text(.privacyInternetSync) }
                if features.contains(.skipSponsors) { Text(.privacyInternetSponsors) }
                if features.contains(.showDislikes) { Text(.privacyInternetDislikes) }
                if features.contains(.betterTitles) { Text(.privacyInternetTitles) }
                if features.contains(.websiteReports) { Text(.privacyInternetReport) }
                if features.contains(.dnsShield) {
                    Text(.privacyInternetDns)
                    Text(.privacyInternetNetworkDns)
                }
            }
            Section(.privacySafariTitle) {
                Text(.privacySafariBlockers)
                Text(.privacySafariExtra)
            }
        }
        .pageTitle(.privacyTitle, isInline: true)
    }
}

/// Keep this in step with `THIRD_PARTY_NOTICES.md` and `WebExtension/NOTICE.txt`. The first section holds the "Appropriate
/// Legal Notices" the GPL asks for: copyright, no warranty, the right to share, and where to read the licence.
private struct AcknowledgementsView: View {
    var body: some View {
        Form {
            Section {
                Text(verbatim: "Aspis © 2026 Giovanni Barbiero")
                Text(.creditsFreeSoftware)
                SubpageLink(value: Page.licenceOfAspis, page: page) { Text(.creditsLicenceText) }
                WebLink(title: .creditsSourceCode, address: PublicLinks.current.sourceCode)
            }
            Section {
                project("uBlock Origin", about: .creditsUblock, homepage: "https://github.com/uBlockOrigin/uAssets", licence: "https://github.com/uBlockOrigin/uAssets/blob/master/LICENSE")
                project("Mozilla Firefox", about: .creditsMozilla, homepage: "https://github.com/gorhill/uBlock/blob/master/src/web_accessible_resources/google-ima.js", licence: "https://mozilla.org/MPL/2.0/")
                project("EasyList and EasyPrivacy", about: .creditsEasylist, homepage: "https://easylist.to/", licence: "https://easylist.to/pages/licence.html")
                project("AdGuard filters", about: .creditsAdguard, homepage: "https://github.com/AdguardTeam/AdguardFilters", licence: "https://github.com/AdguardTeam/AdguardFilters/blob/master/LICENSE")
                project("Peter Lowe's list", about: .creditsPeterLowe, homepage: "https://pgl.yoyo.org/adservers/", licence: "https://pgl.yoyo.org/license/")
                project("HaGeZi's DNS Blocklists", about: .creditsHagezi, homepage: "https://github.com/hagezi/dns-blocklists", licence: "https://github.com/hagezi/dns-blocklists/blob/main/LICENSE")
                project("URLhaus filter", about: .creditsUrlhaus, homepage: "https://gitlab.com/malware-filter/urlhaus-filter", licence: "https://gitlab.com/malware-filter/urlhaus-filter#license")
                SubpageLink(value: Page.otherLists, page: page) { Text(.creditsOtherLists) }
            } footer: {
                Text(.creditsThanks)
            }
            #if os(macOS) && ASPIS_PERSONAL
            Section(.versionInstallTitle) {
                project("Sparkle", about: .creditsSparkle, homepage: "https://sparkle-project.org/")
                SubpageLink(value: Page.licenceOfSparkle, page: page) { Text(.creditsLicence) }
            }
            #endif
            Section(.addOnsTitle) {
                project("SponsorBlock", about: .creditsSponsorblock, homepage: "https://sponsor.ajay.app/", licence: "https://creativecommons.org/licenses/by-nc-sa/4.0/")
                project("Return YouTube Dislike", about: .creditsDislikes, homepage: "https://returnyoutubedislike.com/")
                if BuildFeature.included.contains(.betterTitles) {
                    project("DeArrow", about: .creditsDearrow, homepage: "https://dearrow.ajay.app/", licence: "https://creativecommons.org/licenses/by-nc-sa/4.0/")
                }
            }
        }
        .pageTitle(.creditsTitle, isInline: true)
        .subpages(page: page)
    }

    private enum Page {
        case otherLists, licenceOfAspis
        #if os(macOS) && ASPIS_PERSONAL
        case licenceOfSparkle
        #endif
    }

    @ViewBuilder private func page(_ page: Page) -> some View {
        switch page {
        case .otherLists: otherLists
        case .licenceOfAspis: LicenceTextView(paragraphs: LicenceText.ofAspis)
        #if os(macOS) && ASPIS_PERSONAL
        case .licenceOfSparkle: LicenceTextView(paragraphs: LicenceText.ofSparkle)
        #endif
        }
    }

    private var otherLists: some View {
        Form {
            ForEach(FilterListCatalog.all) { list in
                if let credit = list.credit { project(list.name, about: "\(list.description)", homepage: credit.homepage, licence: credit.licence) }
            }
        }
        .pageTitle(.creditsOtherLists, isInline: true)
    }

    private func project(_ name: String, about: LocalizedStringResource, homepage: String, licence: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(verbatim: name)
            Text(about)
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: Space.xl) {
                WebLink(title: .creditsWebsite, address: homepage)
                if let licence { WebLink(title: .creditsLicence, address: licence) }
            }
            .font(.footnote)
            .buttonStyle(.borderless)
        }
    }
}
