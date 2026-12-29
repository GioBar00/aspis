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
    case skipSponsors
    case showDislikes
    case betterTitles
    case stopAutoplay
    case pictureInPicture

    public var id: Self { self }

    var feature: BuildFeature {
        switch self {
        case .skipSponsors: .skipSponsors
        case .showDislikes: .showDislikes
        case .betterTitles: .betterTitles
        case .stopAutoplay: .stopAutoplay
        case .pictureInPicture: .pictureInPicture
        }
    }

    /// Its name in Aspis: Extra (`DEFAULT_SETTINGS` in `WebExtension/background/state.js`).
    var extensionSetting: String {
        switch self {
        case .skipSponsors: "skipsSponsors"
        case .showDislikes: "showsDislikes"
        case .betterTitles: "showsBetterTitles"
        case .stopAutoplay: "stopsAutoplay"
        case .pictureInPicture: "popsOutVideos"
        }
    }

    /// Those that a build with these features has.
    public static func included(in features: Set<BuildFeature> = BuildFeature.included) -> [AddOn] {
        allCases.filter { features.contains($0.feature) }
    }
}

/// Extra features beyond blocking. All of them are off until someone turns them on.
public struct AddOnSettings: Codable, Equatable, Sendable {
    /// Skips sponsored parts of YouTube videos. Asks SponsorBlock's server for each video.
    public var skipsSponsors: Bool
    /// Skipped as well as sponsors.
    public var alsoSkips: Set<SponsorCategory>
    /// Shows the estimated number of dislikes on YouTube. Asks Return YouTube Dislike's server for each video.
    public var showsDislikes: Bool
    /// Shows titles people voted for instead of YouTube's own. Asks DeArrow's server for the videos on the screen.
    public var showsBetterTitles: Bool
    /// Lets videos start only when someone presses something, on every website without an exception (`WebsitePart.autoplay`).
    public var stopsAutoplay: Bool
    /// Adds a button for Picture in Picture to the popup.
    public var popsOutVideos: Bool

    public init(
        skipsSponsors: Bool = false,
        alsoSkips: Set<SponsorCategory> = [],
        showsDislikes: Bool = false,
        showsBetterTitles: Bool = false,
        stopsAutoplay: Bool = false,
        popsOutVideos: Bool = false
    ) {
        self.skipsSponsors = skipsSponsors
        self.alsoSkips = alsoSkips
        self.showsDislikes = showsDislikes
        self.showsBetterTitles = showsBetterTitles
        self.stopsAutoplay = stopsAutoplay
        self.popsOutVideos = popsOutVideos
    }

    /// Whether an add-on is on.
    public subscript(addOn: AddOn) -> Bool {
        get {
            switch addOn {
            case .skipSponsors: skipsSponsors
            case .showDislikes: showsDislikes
            case .betterTitles: showsBetterTitles
            case .stopAutoplay: stopsAutoplay
            case .pictureInPicture: popsOutVideos
            }
        }
        set {
            switch addOn {
            case .skipSponsors: skipsSponsors = newValue
            case .showDislikes: showsDislikes = newValue
            case .betterTitles: showsBetterTitles = newValue
            case .stopAutoplay: stopsAutoplay = newValue
            case .pictureInPicture: popsOutVideos = newValue
            }
        }
    }

    /// With the add-ons off that a build does not include. They may be on in a backup from another build.
    func limited(to features: Set<BuildFeature>) -> AddOnSettings {
        var limited = self
        for addOn in AddOn.allCases where !features.contains(addOn.feature) { limited[addOn] = false }
        return limited
    }

    private enum CodingKeys: String, CodingKey { case skipsSponsors, alsoSkips, showsDislikes, showsBetterTitles, stopsAutoplay, popsOutVideos }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        skipsSponsors = try c.decodeIfPresent(Bool.self, forKey: .skipsSponsors) ?? false
        // A backup from a newer version may name categories this one does not have.
        alsoSkips = Set(try c.decodeIfPresent([String].self, forKey: .alsoSkips)?.compactMap(SponsorCategory.init) ?? [])
        showsDislikes = try c.decodeIfPresent(Bool.self, forKey: .showsDislikes) ?? false
        showsBetterTitles = try c.decodeIfPresent(Bool.self, forKey: .showsBetterTitles) ?? false
        stopsAutoplay = try c.decodeIfPresent(Bool.self, forKey: .stopsAutoplay) ?? false
        popsOutVideos = try c.decodeIfPresent(Bool.self, forKey: .popsOutVideos) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(skipsSponsors, forKey: .skipsSponsors)
        try c.encode(alsoSkips.map(\.rawValue).sorted(), forKey: .alsoSkips)
        try c.encode(showsDislikes, forKey: .showsDislikes)
        try c.encode(showsBetterTitles, forKey: .showsBetterTitles)
        try c.encode(stopsAutoplay, forKey: .stopsAutoplay)
        try c.encode(popsOutVideos, forKey: .popsOutVideos)
    }

    /// In the order of the enum, so that the same choice always gives the same request.
    var skippedCategories: [SponsorCategory] {
        SponsorCategory.allCases.filter { $0 == .sponsor || alsoSkips.contains($0) }
    }
}
