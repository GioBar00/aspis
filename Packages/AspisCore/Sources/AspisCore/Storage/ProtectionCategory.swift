// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// What someone can switch on and off without knowing filter lists. Each category stands for some of them.
public enum ProtectionCategory: String, CaseIterable, Identifiable, Sendable {
    case ads
    case trackers
    case dangerousSites
    case cookieBanners
    case popups

    public enum State: Equatable, Sendable {
        case off, partlyOn, on
    }

    public var id: Self { self }

    /// The lists that switching the category on enables.
    public var recommendedListIDs: Set<String> {
        switch self {
        case .ads: ["ublock-filters", "easylist", "adguard-mobile", "plowe-0", "hagezi-light"]
        case .trackers: ["ublock-privacy", "easyprivacy"]
        case .dangerousSites: ["ublock-badware"]
        case .cookieBanners: ["ublock-annoyances-cookies", "easylist-cookies"]
        case .popups: ["ublock-annoyances-others", "easylist-newsletters", "easylist-notifications", "easylist-chat", "easylist-annoyances", "adguard-popups", "adguard-app-banners"]
        }
    }

    /// The lists that switching the category off disables. Also those someone added to it in advanced mode.
    public var allListIDs: Set<String> {
        switch self {
        case .ads: recommendedListIDs.union(["adguard-base"]).union(LanguageLists.all.map(\.id))
        case .trackers: recommendedListIDs.union(["ublock-url-tracking", "dandelion-url-shortener"])
        case .dangerousSites: recommendedListIDs.union(["urlhaus-1", "ublock-lan-block", "dandelion-malware", "phishing-filter", "kad-anti-scam"])
        case .popups: recommendedListIDs.union(["easylist-social", "easylist-ai", "adguard-annoyances", "adguard-widgets", "adguard-social", "stevo-ai"])
        case .cookieBanners: recommendedListIDs.union(["adguard-cookies"])
        }
    }

    public func state(in enabledListIDs: Set<String>) -> State {
        if enabledListIDs.isSuperset(of: recommendedListIDs) { return .on }
        return enabledListIDs.isDisjoint(with: allListIDs) ? .off : .partlyOn
    }

    func set(enabled: Bool, in enabledListIDs: inout Set<String>) {
        if enabled {
            enabledListIDs.formUnion(recommendedListIDs)
        } else {
            enabledListIDs.subtract(allListIDs)
        }
    }
}
