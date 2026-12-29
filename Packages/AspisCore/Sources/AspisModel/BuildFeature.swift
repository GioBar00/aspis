// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// What a build includes. The names are listed in `ASPIS_FEATURES` in `Config/Personal.xcconfig` and `Config/AppStore.xcconfig`,
/// and nowhere else: to switch a feature on or off for a build, change its line there. A feature that a build does not
/// include has no switch in the app, and its requests are refused, whatever a restored backup says.
///
/// `Info.plist` hands the list to the code (`AspisFeatures`), because `#if` flags do not reach SwiftPM targets.
public enum BuildFeature: String, CaseIterable, Sendable {
    /// Also needs its extension, which only the app target `Aspis` embeds.
    case dnsShield
    /// Also needs the entitlement for iCloud: without it, the app crashes when someone turns sync on.
    case iCloudSync
    /// Another address instead of one someone goes to (`OwnRedirect`).
    case ownRedirects
    /// A report about a website, which someone sends on GitHub (`WebsiteReport`).
    case websiteReports
    case skipSponsors
    case showDislikes
    case stopAutoplay
    case appleVideoControls
    case copyAndPaste
    case pictureInPicture
    case doNotSell
    case shortsAsVideos
    case fixedVideoQuality
    case quietYouTube
    case searchWithoutAI
    /// In no build yet: DeArrow allows its data in a browser extension only with its author's permission.
    case betterTitles

    public static let infoPlistKey = "AspisFeatures"

    /// Those of the running app or extension.
    public static let included = included(in: Bundle.main.infoDictionary)

    /// Without a list, as in tests and command line tools, everything is included. An empty list includes nothing.
    public static func included(in infoDictionary: [String: Any]?) -> Set<BuildFeature> {
        guard let names = infoDictionary?[infoPlistKey] as? String else { return Set(allCases) }
        return Set(names.split(whereSeparator: \.isWhitespace).compactMap { BuildFeature(rawValue: String($0)) })
    }
}
