// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import AspisModel

/// A part of Aspis that can be left out on one website, where it breaks something. The names are saved, and Aspis: Extra has them too.
///
/// In the order in which they are worth trying: first what breaks websites most often.
public enum WebsitePart: String, CaseIterable, Identifiable, Sendable {
    /// What Aspis: Extra changes in the page: scriptlets and the hiding rules Safari does not know.
    case page
    /// Cookie banners, also answering them, and pop-ups.
    case nuisances
    case trackers
    case ads
    case links
    /// The add-on Stop Autoplay.
    case autoplay
    /// The add-on Apple's Video Controls.
    case videoControls
    /// The add-on Allow Copy and Paste.
    case copyAndPaste
    /// The add-on Do Not Sell My Data.
    case doNotSell
    case ownRules

    public var id: Self { self }

    /// The blocker that does this part, or a share of it.
    var slot: ContentBlockerSlot? {
        switch self {
        case .page, .links, .autoplay, .videoControls, .copyAndPaste, .doNotSell: nil
        case .nuisances: .annoyances
        case .trackers: .privacy
        case .ads: .ads
        case .ownRules: .custom
        }
    }

    /// The add-on that this part is.
    var addOn: AddOn? {
        switch self {
        case .autoplay: .stopAutoplay
        case .videoControls: .appleVideoControls
        case .copyAndPaste: .copyAndPaste
        case .doNotSell: .doNotSell
        case .page, .nuisances, .trackers, .ads, .links, .ownRules: nil
        }
    }
}

/// The parts that are left out on a website and its subdomains.
public struct WebsiteException: Identifiable, Codable, Equatable, Sendable {
    /// Also in the file, so that sync recognises the same website.
    public let id: String
    public internal(set) var parts: Set<WebsitePart>

    public var website: String { id }

    init(website: String, parts: Set<WebsitePart>) {
        id = website
        self.parts = parts
    }

    private enum CodingKeys: String, CodingKey { case id, parts }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        // A newer version may know more parts.
        parts = Set(try c.decode([String].self, forKey: .parts).compactMap(WebsitePart.init))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(parts.map(\.rawValue).sorted(), forKey: .parts)
    }
}

/// Where Aspis does nothing, and where it leaves out a part.
public struct WebsiteExemptions: Equatable, Sendable {
    public var paused: [String]
    public var exceptions: [WebsiteException]

    public init(paused: [String] = [], exceptions: [WebsiteException] = []) {
        self.paused = paused
        self.exceptions = exceptions
    }

    /// The websites this part does not work on.
    func websites(without part: WebsitePart) -> [String] {
        paused + exceptions.filter { $0.parts.contains(part) }.map(\.website)
    }

    /// The websites this blocker does nothing on.
    func websites(without slot: ContentBlockerSlot) -> [String] {
        WebsitePart.allCases.first { $0.slot == slot }.map(websites) ?? paused
    }

    /// The same for all blockers, as the engine takes it.
    var bySlot: [ContentBlockerSlot: [String]] {
        Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, websites(without: $0)) })
    }
}

public extension AspisConfiguration {
    var exemptions: WebsiteExemptions { WebsiteExemptions(paused: pausedWebsites, exceptions: websiteExceptions) }

    /// What is left out on this website, also because of an exception for the domain it belongs to.
    func partsOff(on website: String) -> Set<WebsitePart> {
        websiteExceptions.filter { DomainNormalizer.domain(website, matchesScope: $0.website) }.reduce(into: []) { $0.formUnion($1.parts) }
    }

    /// The websites with an exception for this part, without the paused ones.
    func exceptions(for part: WebsitePart) -> [String] { WebsiteExemptions(exceptions: websiteExceptions).websites(without: part) }

    /// Leaves out one part on the website, or lets it work there again.
    mutating func set(_ part: WebsitePart, isOn: Bool, on website: String) {
        var off = partsOff(on: website)
        if isOn { off.remove(part) } else { off.insert(part) }
        setPartsOff(off, on: website)
    }

    /// Leaves out exactly these parts on the website. As with a pause, what goes on here also goes on for the domain it belongs to.
    mutating func setPartsOff(_ parts: Set<WebsitePart>, on website: String) {
        for index in websiteExceptions.indices where DomainNormalizer.domain(website, matchesScope: websiteExceptions[index].website) {
            websiteExceptions[index].parts.formIntersection(parts)
        }
        let new = parts.subtracting(partsOff(on: website))
        if let index = websiteExceptions.firstIndex(where: { $0.website == website }) {
            websiteExceptions[index].parts.formUnion(new)
        } else {
            websiteExceptions.append(WebsiteException(website: website, parts: new))
        }
        websiteExceptions = Self.cleaned(websiteExceptions)
    }

    /// Each website once, in order, without those where nothing is left out.
    internal static func cleaned(_ exceptions: [WebsiteException]) -> [WebsiteException] {
        Dictionary(exceptions.map { ($0.website, $0.parts) }, uniquingKeysWith: { $0.union($1) })
            .filter { !$0.value.isEmpty }.map(WebsiteException.init).sorted { $0.website < $1.website }
    }

    /// The parts that do something at the moment, and so may be what breaks a website.
    var partsInUse: [WebsitePart] {
        let extra = effectiveWebExtensionSettings, addOns = addOns.limited(to: BuildFeature.included)
        var slots = Set(FilterListCatalog.all.filter { enabledListIDs.contains($0.id) }.map(\.slot))
        slots.remove(.custom) // Our lists there mend websites.
        slots.formUnion(activeSubscriptions.map(\.slot))
        if !activeRulesText.isEmpty { slots.insert(.custom) }
        return WebsitePart.allCases.filter { part in
            switch part {
            case .page:
                extra.enableScriptlets || extra.enableStandIns || extra.enableHTMLFilters || extra.enablePagePolicies || extra.enableProceduralCosmetics
            case .links: extra.enableTrackingParamStripping || extra.skipsTrackingPages
            case .autoplay, .videoControls, .copyAndPaste, .doNotSell: part.addOn.map { addOns[$0] } ?? false
            case .nuisances: extra.enableBannerClicks || slots.contains(.annoyances)
            case .trackers, .ads, .ownRules: part.slot.map(slots.contains) ?? false
            }
        }
    }
}
