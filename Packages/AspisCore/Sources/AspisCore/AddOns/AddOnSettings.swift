// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Foundation

/// What Skip Sponsors can skip, by SponsorBlock's names.
public enum SponsorCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case sponsor
    case selfPromotion = "selfpromo"
    case reminder = "interaction"
    case intro
    case outro

    public var id: Self { self }

    /// Its colour on YouTube's bar and in the settings (RGB). Close to SponsorBlock's own, which many people know.
    public var color: UInt32 {
        switch self {
        case .sponsor: 0x00D45A
        case .selfPromotion: 0xFFD500
        case .reminder: 0xD26BFF
        case .intro: 0x00D5FF
        case .outro: 0x5C7CFF
        }
    }

    /// Those with a switch of their own. Sponsors are always skipped while the add-on is on.
    public static let extras = allCases.filter { $0 != .sponsor }
}

/// The add-ons, in the order of the list in the settings.
public enum AddOn: String, CaseIterable, Identifiable, Sendable {
    /// Skips sponsored parts of YouTube videos. Asks SponsorBlock's server for each video.
    case skipSponsors
    /// Shows the estimated number of dislikes on YouTube. Asks Return YouTube Dislike's server for each video.
    case showDislikes
    /// Shows titles people voted for instead of YouTube's own. Asks DeArrow's server for the videos on the screen.
    case betterTitles
    /// Opens YouTube's Shorts in the normal player.
    case shortsAsVideos
    /// Opens Google's searches in its tab with nothing but links.
    case searchWithoutAI
    /// Opens Reddit in its old design.
    case oldReddit
    /// Lets videos start only when someone presses something, on every website without an exception (`WebsitePart.autoplay`).
    case stopAutoplay
    /// Adds a button for Picture in Picture to the popup.
    case pictureInPicture
    /// Sends the signal Global Privacy Control with every request.
    case doNotSell

    public var id: Self { self }

    var feature: BuildFeature {
        switch self {
        case .skipSponsors: .skipSponsors
        case .showDislikes: .showDislikes
        case .betterTitles: .betterTitles
        case .shortsAsVideos: .shortsAsVideos
        case .searchWithoutAI: .searchWithoutAI
        case .oldReddit: .oldReddit
        case .stopAutoplay: .stopAutoplay
        case .pictureInPicture: .pictureInPicture
        case .doNotSell: .doNotSell
        }
    }

    /// Its name in the saved settings and in Aspis: Extra (`DEFAULT_SETTINGS` in `WebExtension/background/state.js`).
    var extensionSetting: String {
        switch self {
        case .skipSponsors: "skipsSponsors"
        case .showDislikes: "showsDislikes"
        case .betterTitles: "showsBetterTitles"
        case .shortsAsVideos: "opensShortsAsVideos"
        case .searchWithoutAI: "searchesWithoutAI"
        case .oldReddit: "opensOldReddit"
        case .stopAutoplay: "stopsAutoplay"
        case .pictureInPicture: "popsOutVideos"
        case .doNotSell: "asksNotToSell"
        }
    }

    /// Those that a build with these features has.
    public static func included(in features: Set<BuildFeature> = BuildFeature.included) -> [AddOn] {
        allCases.filter { features.contains($0.feature) }
    }
}

/// Extra features beyond blocking. All of them are off until someone turns them on.
public struct AddOnSettings: Codable, Equatable, Sendable {
    private var on: Set<AddOn>
    /// Skipped as well as sponsors.
    public var alsoSkips: Set<SponsorCategory>

    public init(_ on: Set<AddOn> = [], alsoSkips: Set<SponsorCategory> = []) {
        self.on = on
        self.alsoSkips = alsoSkips
    }

    /// Whether an add-on is on.
    public subscript(addOn: AddOn) -> Bool {
        get { on.contains(addOn) }
        set { if newValue { on.insert(addOn) } else { on.remove(addOn) } }
    }

    /// With the add-ons off that a build does not include. They may be on in a backup from another build.
    func limited(to features: Set<BuildFeature>) -> AddOnSettings {
        AddOnSettings(on.filter { features.contains($0.feature) }, alsoSkips: alsoSkips)
    }

    /// Each add-on has a key of its own, also while it is off, so that sync can merge them one by one.
    private struct Key: CodingKey {
        static let alsoSkips = Key(stringValue: "alsoSkips")
        let stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue _: Int) { nil }
        init(_ addOn: AddOn) { self.init(stringValue: addOn.extensionSetting) }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        on = Set(try AddOn.allCases.filter { try c.decodeIfPresent(Bool.self, forKey: Key($0)) ?? false })
        // A backup from a newer version may name categories this one does not have.
        alsoSkips = Set(try c.decodeIfPresent([String].self, forKey: .alsoSkips)?.compactMap(SponsorCategory.init) ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        for addOn in AddOn.allCases { try c.encode(self[addOn], forKey: Key(addOn)) }
        try c.encode(alsoSkips.map(\.rawValue).sorted(), forKey: .alsoSkips)
    }

    /// In the order of the enum, so that the same choice always gives the same request.
    var skippedCategories: [SponsorCategory] {
        SponsorCategory.allCases.filter { $0 == .sponsor || alsoSkips.contains($0) }
    }
}
