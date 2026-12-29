// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Curated built-in filter list definition modeled directly on uBlock Origin's `assets.json`.
public struct BuiltInFilterList: Identifiable, Equatable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let description: String
    public let slot: ContentBlockerSlot
    public let urls: [URL]
    public let defaultRefreshIntervalHours: Int
    public let defaultEnabled: Bool
    public var bundledFallbackName: String?
    /// Set for a list about websites in some languages only.
    public var languages: Set<String> = []
    /// Set for a list that the acknowledgements show by itself. The others are among those of a project they name.
    public var credit: Credit?

    public struct Credit: Hashable, Sendable {
        public let homepage: String
        /// Missing where the author names none.
        public var licence: String?
    }

    /// Whether Aspis: Extra contains the list's scriptlet rules, to run them before the page does. Not for the many lists of
    /// single authors: Aspis may download them, but not every licence would let it contain them.
    public var shipsInSnapshot: Bool { credit == nil }
}

extension URL {
    /// A file of an open repository or package at jsDelivr.
    static func jsDelivr(_ path: String) -> URL { URL(string: "https://cdn.jsdelivr.net/\(path)")! }

    /// AdGuard's copy of a list, its own or another author's, in uBlock Origin's syntax and with `!#include` expanded.
    static func adGuardRegistry(_ name: String) -> URL { jsDelivr("gh/AdguardTeam/FiltersRegistry@master/platforms/extension/ublock/filters/\(name).txt") }
    static func adGuardRegistry(_ number: Int) -> URL { adGuardRegistry(String(number)) }
}

/// Built-in curated catalog using the same published files as uBlock Origin's `cdnURLs`.
///
/// `uAssetsCDN` holds the built lists: `!#include` is already expanded and `! Diff-Path:` is filled
/// in. The `uAssets` repository holds the sources, which have neither, so never point here at those.
public enum FilterListCatalog {
    public static let all = everywhere + LanguageLists.all

    /// A list that uBlock Origin publishes, and its copy at jsDelivr if GitHub does not answer.
    private static func uAssets(_ path: String) -> [URL] {
        ["https://ublockorigin.github.io/uAssetsCDN/", "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/"].map { URL(string: $0 + path)! }
    }

    private static let everywhere: [BuiltInFilterList] = [
        // MARK: Ads Slot
        BuiltInFilterList(
            id: "ublock-filters",
            name: "uBlock filters — Ads",
            description: String(localized: "list.ublock_ads", defaultValue: "uBlock Origin's main list against ads.", bundle: .module),
            slot: .ads,
            urls: uAssets("filters/filters.min.txt"),
            defaultRefreshIntervalHours: 24,
            defaultEnabled: true,
            bundledFallbackName: "starter-ads"
        ),
        BuiltInFilterList(
            id: "easylist",
            name: "EasyList",
            description: String(localized: "list.easylist", defaultValue: "A large list against ads, kept up to date by volunteers.", bundle: .module),
            slot: .ads,
            urls: uAssets("thirdparties/easylist.txt") + [URL(string: "https://easylist.to/easylist/easylist.txt")!],
            defaultRefreshIntervalHours: 72,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "adguard-mobile",
            name: "AdGuard — Mobile Ads",
            description: String(localized: "list.adguard_mobile", defaultValue: "Ads in apps and on websites made for phones.", bundle: .module),
            slot: .ads,
            urls: [.adGuardRegistry(11)],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "adguard-base",
            name: "AdGuard — Base",
            description: String(localized: "list.adguard_base", defaultValue: "AdGuard's main list. It adds to EasyList.", bundle: .module),
            slot: .ads,
            urls: [.adGuardRegistry("2_without_easylist")],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false
        ),

        // MARK: Privacy Slot
        BuiltInFilterList(
            id: "ublock-privacy",
            name: "uBlock filters — Privacy",
            description: String(localized: "list.ublock_privacy", defaultValue: "uBlock Origin's list against trackers.", bundle: .module),
            slot: .privacy,
            urls: uAssets("filters/privacy.min.txt"),
            defaultRefreshIntervalHours: 24,
            defaultEnabled: true,
            bundledFallbackName: "starter-privacy"
        ),
        BuiltInFilterList(
            id: "easyprivacy",
            name: "EasyPrivacy",
            description: String(localized: "list.easyprivacy", defaultValue: "A large list against trackers and statistics services.", bundle: .module),
            slot: .privacy,
            urls: uAssets("thirdparties/easyprivacy.txt") + [URL(string: "https://easylist.to/easylist/easyprivacy.txt")!],
            defaultRefreshIntervalHours: 72,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "ublock-url-tracking",
            name: "AdGuard/uBO — URL Tracking Protection",
            description: String(localized: "list.url_tracking", defaultValue: "Removes more tracking codes from links. Can break some links.", bundle: .module),
            slot: .privacy,
            urls: uAssets("filters/privacy-removeparam.txt"),
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "dandelion-url-shortener",
            name: "Legitimate URL Shortener",
            description: String(localized: "list.url_shortener", defaultValue: "Removes tracking codes and other needless parts from many more links. Can break some links.", bundle: .module),
            slot: .privacy,
            urls: [.adGuardRegistry(251)],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false,
            credit: .init(homepage: "https://github.com/DandelionSprout/adfilt", licence: "https://github.com/DandelionSprout/adfilt/blob/master/LICENSE.md")
        ),

        // MARK: Security Slot
        BuiltInFilterList(
            id: "ublock-badware",
            name: "uBlock filters — Badware risks",
            description: String(localized: "list.ublock_badware", defaultValue: "Websites with malware and scams.", bundle: .module),
            slot: .security,
            urls: uAssets("filters/badware.min.txt"),
            defaultRefreshIntervalHours: 24,
            defaultEnabled: true,
            bundledFallbackName: "starter-security"
        ),
        BuiltInFilterList(
            id: "plowe-0",
            name: "Peter Lowe's Ad & Tracking Server List",
            description: String(localized: "list.peter_lowe", defaultValue: "A short list of ad and tracking servers.", bundle: .module),
            slot: .security,
            urls: [
                URL(string: "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=hosts&showintro=1&mimetype=plaintext")!
            ],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "hagezi-light",
            name: "HaGeZi — Multi Light",
            description: String(localized: "list.hagezi_light", defaultValue: "Many more ad and tracking servers, also of apps and devices. Can block pages for advertisers.", bundle: .module),
            slot: .security,
            urls: [.jsDelivr("gh/hagezi/dns-blocklists@latest/adblock/light.txt")],
            defaultRefreshIntervalHours: 72,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "urlhaus-1",
            name: "Online Malicious URL Blocklist (URLHaus)",
            description: String(localized: "list.urlhaus", defaultValue: "Websites that spread malware. It changes all the time.", bundle: .module),
            slot: .security,
            urls: [
                URL(string: "https://malware-filter.gitlab.io/urlhaus-filter/urlhaus-filter-agh-online.txt")!
            ],
            defaultRefreshIntervalHours: 24,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "ublock-lan-block",
            name: "uBlock filters — Local Network",
            description: String(localized: "list.local_network", defaultValue: "Keeps websites away from the router and other devices at home. Some websites can no longer talk to an app on this device.", bundle: .module),
            slot: .security,
            urls: uAssets("filters/lan-block.txt"),
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "dandelion-malware",
            name: "Dandelion Sprout's Anti-Malware List",
            description: String(localized: "list.dandelion_malware", defaultValue: "More websites with malware and scams.", bundle: .module),
            slot: .security,
            urls: [.adGuardRegistry(259)],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false,
            credit: .init(homepage: "https://github.com/DandelionSprout/adfilt", licence: "https://github.com/DandelionSprout/adfilt/blob/master/LICENSE.md")
        ),
        BuiltInFilterList(
            id: "phishing-filter",
            name: "Phishing URL Blocklist",
            description: String(localized: "list.phishing", defaultValue: "Websites that steal passwords. Safari warns about many of them itself.", bundle: .module),
            slot: .security,
            urls: [URL(string: "https://malware-filter.gitlab.io/phishing-filter/phishing-filter.txt")!],
            defaultRefreshIntervalHours: 24,
            defaultEnabled: false,
            credit: .init(homepage: "https://gitlab.com/malware-filter/phishing-filter", licence: "https://gitlab.com/malware-filter/phishing-filter#license")
        ),
        BuiltInFilterList(
            id: "kad-anti-scam",
            name: "KAD — Anti-Scam",
            description: String(localized: "list.kad", defaultValue: "Scams aimed at people in Poland.", bundle: .module),
            slot: .security,
            urls: [.adGuardRegistry(232)],
            defaultRefreshIntervalHours: 72,
            defaultEnabled: false,
            credit: .init(homepage: "https://kadantiscam.netlify.app", licence: "https://creativecommons.org/licenses/by-sa/4.0/")
        ),

        // MARK: Annoyances Slot
        BuiltInFilterList(
            id: "ublock-annoyances-cookies",
            name: "uBlock filters — Cookie Notices",
            description: String(localized: "list.ublock_cookies", defaultValue: "Hides cookie banners.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("filters/annoyances-cookies.txt"),
            defaultRefreshIntervalHours: 48,
            defaultEnabled: true,
            bundledFallbackName: "starter-annoyances"
        ),
        BuiltInFilterList(
            id: "easylist-cookies",
            name: "EasyList — Cookie Notices",
            description: String(localized: "list.easylist_cookies", defaultValue: "A large list against cookie banners. Answers some of them.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("thirdparties/easylist-cookies.txt"),
            defaultRefreshIntervalHours: 72,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "ublock-annoyances-others",
            name: "uBlock filters — Other Annoyances",
            description: String(localized: "list.ublock_annoyances", defaultValue: "Newsletter pop-ups, app banners and chat windows.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("filters/annoyances-others.txt"),
            defaultRefreshIntervalHours: 48,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-newsletters",
            name: "EasyList — Newsletter Notices",
            description: String(localized: "list.easylist_newsletters", defaultValue: "Invitations to subscribe to a newsletter.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("thirdparties/easylist-newsletters.txt"),
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-notifications",
            name: "EasyList — Notifications",
            description: String(localized: "list.easylist_notifications", defaultValue: "Requests to allow notifications.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("thirdparties/easylist-notifications.txt"),
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-chat",
            name: "EasyList — Chat Widgets",
            description: String(localized: "list.easylist_chat", defaultValue: "Chat windows and their buttons.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("thirdparties/easylist-chat.txt"),
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-annoyances",
            name: "EasyList — Other Annoyances",
            description: String(localized: "list.easylist_annoyances", defaultValue: "Surveys, app banners and other distractions.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("thirdparties/easylist-annoyances.txt"),
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-social",
            name: "EasyList — Social Widgets",
            description: String(localized: "list.easylist_social", defaultValue: "Buttons to share and like. Can also hide posts shown in an article.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("thirdparties/easylist-social.txt"),
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-ai",
            name: "EasyList — AI Widgets",
            description: String(localized: "list.easylist_ai", defaultValue: "AI answers and assistants on websites.", bundle: .module),
            slot: .annoyances,
            urls: uAssets("thirdparties/easylist-ai.txt"),
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "adguard-cookies",
            name: "AdGuard — Cookie Notices",
            description: String(localized: "list.adguard_cookies", defaultValue: "AdGuard's list against cookie banners. It adds to EasyList's.", bundle: .module),
            slot: .annoyances,
            urls: [.adGuardRegistry(18)],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "adguard-popups",
            name: "AdGuard — Popups",
            description: String(localized: "list.adguard_popups", defaultValue: "Windows inside a page that cover what you read.", bundle: .module),
            slot: .annoyances,
            urls: [.adGuardRegistry(19)],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "adguard-app-banners",
            name: "AdGuard — Mobile App Banners",
            description: String(localized: "list.adguard_app_banners", defaultValue: "Banners that ask you to open or get an app.", bundle: .module),
            slot: .annoyances,
            urls: [.adGuardRegistry(20)],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "adguard-annoyances",
            name: "AdGuard — Other Annoyances",
            description: String(localized: "list.adguard_annoyances", defaultValue: "Other distractions, such as surveys and floating videos.", bundle: .module),
            slot: .annoyances,
            urls: [.adGuardRegistry(21)],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "adguard-widgets",
            name: "AdGuard — Widgets",
            description: String(localized: "list.adguard_widgets", defaultValue: "Chat windows, assistants and other tools of third parties.", bundle: .module),
            slot: .annoyances,
            urls: [.adGuardRegistry(22)],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "adguard-social",
            name: "AdGuard — Social Media",
            description: String(localized: "list.easylist_social", defaultValue: "Buttons to share and like. Can also hide posts shown in an article.", bundle: .module),
            slot: .annoyances,
            urls: [.adGuardRegistry(4)],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "stevo-ai",
            name: "Stevo's AI Blocklist",
            description: String(localized: "list.stevo_ai", defaultValue: "AI features that websites add for everyone.", bundle: .module),
            slot: .annoyances,
            urls: [.adGuardRegistry(260)],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false,
            credit: .init(homepage: "https://github.com/Stevoisiak/Stevos-AI-Blocklist", licence: "https://github.com/Stevoisiak/Stevos-AI-Blocklist/blob/main/LICENSE.txt")
        ),

        // MARK: Custom & Unbreak Slot
        BuiltInFilterList(
            id: "ublock-unbreak",
            name: "uBlock filters — Unbreak",
            description: String(localized: "list.ublock_unbreak", defaultValue: "Exceptions that keep websites working.", bundle: .module),
            slot: .custom,
            urls: uAssets("filters/unbreak.min.txt"),
            defaultRefreshIntervalHours: 24,
            defaultEnabled: true,
            bundledFallbackName: "starter-unbreak"
        ),
        BuiltInFilterList(
            id: "ublock-quick-fixes",
            name: "uBlock filters — Quick Fixes",
            description: String(localized: "list.ublock_quick_fixes", defaultValue: "Quick repairs for websites that change often.", bundle: .module),
            slot: .custom,
            urls: uAssets("filters/quick-fixes.min.txt"),
            defaultRefreshIntervalHours: 12,
            defaultEnabled: true
        )
    ]

    public static func list(withID id: String) -> BuiltInFilterList? {
        all.first { $0.id == id }
    }
}
