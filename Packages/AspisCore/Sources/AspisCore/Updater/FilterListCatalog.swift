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
}

/// Built-in curated catalog using the same published files as uBlock Origin's `cdnURLs`.
///
/// `uAssetsCDN` holds the built lists: `!#include` is already expanded and `! Diff-Path:` is filled
/// in. The `uAssets` repository holds the sources, which have neither, so never point here at those.
public enum FilterListCatalog {
    public static let all = everywhere + LanguageLists.all

    private static let everywhere: [BuiltInFilterList] = [
        // MARK: Ads Slot
        BuiltInFilterList(
            id: "ublock-filters",
            name: "uBlock filters — Ads",
            description: String(localized: "list.ublock_ads", defaultValue: "uBlock Origin's main list against ads.", bundle: .module),
            slot: .ads,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/filters/filters.min.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/filters/filters.min.txt")!
            ],
            defaultRefreshIntervalHours: 24,
            defaultEnabled: true,
            bundledFallbackName: "starter-ads"
        ),
        BuiltInFilterList(
            id: "easylist",
            name: "EasyList",
            description: String(localized: "list.easylist", defaultValue: "A large list against ads, kept up to date by volunteers.", bundle: .module),
            slot: .ads,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easylist.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easylist.txt")!,
                URL(string: "https://easylist.to/easylist/easylist.txt")!
            ],
            defaultRefreshIntervalHours: 72,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "adguard-mobile",
            name: "AdGuard — Mobile Ads",
            description: String(localized: "list.adguard_mobile", defaultValue: "Ads in apps and on websites made for phones.", bundle: .module),
            slot: .ads,
            urls: [
                URL(string: "https://cdn.jsdelivr.net/gh/AdguardTeam/FiltersRegistry@master/platforms/extension/ublock/filters/11.txt")!
            ],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: true
        ),

        // MARK: Privacy Slot
        BuiltInFilterList(
            id: "ublock-privacy",
            name: "uBlock filters — Privacy",
            description: String(localized: "list.ublock_privacy", defaultValue: "uBlock Origin's list against trackers.", bundle: .module),
            slot: .privacy,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/filters/privacy.min.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/filters/privacy.min.txt")!
            ],
            defaultRefreshIntervalHours: 24,
            defaultEnabled: true,
            bundledFallbackName: "starter-privacy"
        ),
        BuiltInFilterList(
            id: "easyprivacy",
            name: "EasyPrivacy",
            description: String(localized: "list.easyprivacy", defaultValue: "A large list against trackers and statistics services.", bundle: .module),
            slot: .privacy,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easyprivacy.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easyprivacy.txt")!,
                URL(string: "https://easylist.to/easylist/easyprivacy.txt")!
            ],
            defaultRefreshIntervalHours: 72,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "ublock-url-tracking",
            name: "AdGuard/uBO — URL Tracking Protection",
            description: String(localized: "list.url_tracking", defaultValue: "Removes more tracking codes from links. Can break some links.", bundle: .module),
            slot: .privacy,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/filters/privacy-removeparam.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/filters/privacy-removeparam.txt")!
            ],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),

        // MARK: Security Slot
        BuiltInFilterList(
            id: "ublock-badware",
            name: "uBlock filters — Badware risks",
            description: String(localized: "list.ublock_badware", defaultValue: "Websites with malware and scams.", bundle: .module),
            slot: .security,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/filters/badware.min.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/filters/badware.min.txt")!
            ],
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
            urls: [
                URL(string: "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/light.txt")!
            ],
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

        // MARK: Annoyances Slot
        BuiltInFilterList(
            id: "ublock-annoyances-cookies",
            name: "uBlock filters — Cookie Notices",
            description: String(localized: "list.ublock_cookies", defaultValue: "Hides cookie banners.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/filters/annoyances-cookies.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/filters/annoyances-cookies.txt")!
            ],
            defaultRefreshIntervalHours: 48,
            defaultEnabled: true,
            bundledFallbackName: "starter-annoyances"
        ),
        BuiltInFilterList(
            id: "easylist-cookies",
            name: "EasyList — Cookie Notices",
            description: String(localized: "list.easylist_cookies", defaultValue: "A large list against cookie banners. Answers some of them.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easylist-cookies.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easylist-cookies.txt")!
            ],
            defaultRefreshIntervalHours: 72,
            defaultEnabled: true
        ),
        BuiltInFilterList(
            id: "ublock-annoyances-others",
            name: "uBlock filters — Other Annoyances",
            description: String(localized: "list.ublock_annoyances", defaultValue: "Newsletter pop-ups, app banners and chat windows.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/filters/annoyances-others.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/filters/annoyances-others.txt")!
            ],
            defaultRefreshIntervalHours: 48,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-newsletters",
            name: "EasyList — Newsletter Notices",
            description: String(localized: "list.easylist_newsletters", defaultValue: "Invitations to subscribe to a newsletter.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easylist-newsletters.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easylist-newsletters.txt")!
            ],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-notifications",
            name: "EasyList — Notifications",
            description: String(localized: "list.easylist_notifications", defaultValue: "Requests to allow notifications.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easylist-notifications.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easylist-notifications.txt")!
            ],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-chat",
            name: "EasyList — Chat Widgets",
            description: String(localized: "list.easylist_chat", defaultValue: "Chat windows and their buttons.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easylist-chat.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easylist-chat.txt")!
            ],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-annoyances",
            name: "EasyList — Other Annoyances",
            description: String(localized: "list.easylist_annoyances", defaultValue: "Surveys, app banners and other distractions.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easylist-annoyances.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easylist-annoyances.txt")!
            ],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-social",
            name: "EasyList — Social Widgets",
            description: String(localized: "list.easylist_social", defaultValue: "Buttons to share and like. Can also hide posts shown in an article.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easylist-social.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easylist-social.txt")!
            ],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),
        BuiltInFilterList(
            id: "easylist-ai",
            name: "EasyList — AI Widgets",
            description: String(localized: "list.easylist_ai", defaultValue: "AI answers and assistants on websites.", bundle: .module),
            slot: .annoyances,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/thirdparties/easylist-ai.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/thirdparties/easylist-ai.txt")!
            ],
            defaultRefreshIntervalHours: 168,
            defaultEnabled: false
        ),

        // MARK: Custom & Unbreak Slot
        BuiltInFilterList(
            id: "ublock-unbreak",
            name: "uBlock filters — Unbreak",
            description: String(localized: "list.ublock_unbreak", defaultValue: "Exceptions that keep websites working.", bundle: .module),
            slot: .custom,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/filters/unbreak.min.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/filters/unbreak.min.txt")!
            ],
            defaultRefreshIntervalHours: 24,
            defaultEnabled: true,
            bundledFallbackName: "starter-unbreak"
        ),
        BuiltInFilterList(
            id: "ublock-quick-fixes",
            name: "uBlock filters — Quick Fixes",
            description: String(localized: "list.ublock_quick_fixes", defaultValue: "Quick repairs for websites that change often.", bundle: .module),
            slot: .custom,
            urls: [
                URL(string: "https://ublockorigin.github.io/uAssetsCDN/filters/quick-fixes.min.txt")!,
                URL(string: "https://cdn.jsdelivr.net/gh/uBlockOrigin/uAssetsCDN@main/filters/quick-fixes.min.txt")!
            ],
            defaultRefreshIntervalHours: 12,
            defaultEnabled: true
        )
    ]

    public static func list(withID id: String) -> BuiltInFilterList? {
        all.first { $0.id == id }
    }
}
