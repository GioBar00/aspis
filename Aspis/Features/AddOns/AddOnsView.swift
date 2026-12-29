// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The add-ons, by what they are about. Each has a page of its own with its switch and everything else about it.
struct AddOnsView: View {
    @State private var model: AddOnsViewModel

    init(services: AppServices) { _model = State(initialValue: AddOnsViewModel(services)) }

    var body: some View {
        Form {
            ForEach(model.groups, id: \.group) { group, addOns in
                Section {
                    ForEach(addOns) { addOn in
                        SubpageLink(value: addOn, page: page) {
                            DetailRow(title: Text(addOn.title), detail: detail(of: addOn), systemImage: addOn.systemImage) {
                                Text(model[isOn: addOn] ? .commonOn : .commonOff)
                            }
                        }
                    }
                } header: {
                    group.title
                } footer: {
                    if group == model.groups.last?.group { Text(.addOnsHelp) }
                }
            }
        }
        .pageTitle(.addOnsTitle, isInline: true)
        .subpages(page: page)
    }

    /// Where it works, or whose data it shows. The group says already that something is for YouTube.
    private func detail(of addOn: AddOn) -> Text? {
        let exceptions = model.exceptions(for: addOn)?.count ?? 0
        return exceptions > 0 ? Text(.addOnsNotOnCount(exceptions)) : addOn.origin
    }

    private func page(of addOn: AddOn) -> some View {
        Form { AddOnSections(model: model, addOn: addOn) }
            .pageTitle(addOn.title, isInline: true)
    }
}

private extension AddOn.Group {
    var title: Text {
        switch self {
        case .youTube: Text(verbatim: "YouTube")
        case .videos: Text(.addOnsVideos)
        case .browsing: Text(.addOnsBrowsing)
        }
    }
}

private extension AddOn {
    var title: LocalizedStringResource {
        switch self {
        case .skipSponsors: .sponsorsToggle
        case .showDislikes: .dislikesToggle
        case .betterTitles: .titlesToggle
        case .stopAutoplay: .autoplayToggle
        case .appleVideoControls: .controlsToggle
        case .copyAndPaste: .copyToggle
        case .pictureInPicture: .pictureToggle
        case .doNotSell: .doNotSellToggle
        case .shortsAsVideos: .shortsToggle
        case .fixedVideoQuality: .qualityToggle
        case .quietYouTube: .quietToggle
        case .searchWithoutAI: .searchToggle
        }
    }

    /// Where its data is from, or the websites it is for.
    var origin: Text? {
        switch self {
        case .skipSponsors: Text(verbatim: "SponsorBlock")
        case .showDislikes: Text(verbatim: "Return YouTube Dislike")
        case .betterTitles: Text(verbatim: "DeArrow")
        case .shortsAsVideos, .fixedVideoQuality, .quietYouTube: nil
        case .searchWithoutAI: Text(verbatim: "Google")
        case .stopAutoplay, .appleVideoControls, .copyAndPaste, .pictureInPicture, .doNotSell: Text(.addOnsAllWebsites)
        }
    }

    var help: LocalizedStringResource {
        switch self {
        case .skipSponsors: .sponsorsHelp
        case .showDislikes: .dislikesHelp
        case .betterTitles: .titlesHelp
        case .stopAutoplay: .autoplayHelp
        case .appleVideoControls: .controlsHelp
        case .copyAndPaste: .copyHelp
        case .pictureInPicture: .pictureHelp
        case .doNotSell: .doNotSellHelp
        case .shortsAsVideos: .shortsHelp
        case .fixedVideoQuality: .qualityHelp
        case .quietYouTube: .quietHelp
        case .searchWithoutAI: .searchHelp
        }
    }

    var privacy: LocalizedStringResource {
        switch self {
        case .skipSponsors: .sponsorsPrivacy
        case .showDislikes: .dislikesPrivacy
        case .betterTitles: .titlesPrivacy
        case .shortsAsVideos, .fixedVideoQuality, .quietYouTube, .searchWithoutAI, .stopAutoplay, .appleVideoControls, .copyAndPaste, .pictureInPicture, .doNotSell: .addOnsNoServer
        }
    }

    /// Whose data it shows, for those that ask a server.
    var source: (title: LocalizedStringResource, address: String)? {
        switch self {
        case .skipSponsors: (.sponsorsSource, "https://sponsor.ajay.app/")
        case .showDislikes: (.dislikesSource, "https://returnyoutubedislike.com/")
        case .betterTitles: (.titlesSource, "https://dearrow.ajay.app/")
        case .shortsAsVideos, .fixedVideoQuality, .quietYouTube, .searchWithoutAI, .stopAutoplay, .appleVideoControls, .copyAndPaste, .pictureInPicture, .doNotSell: nil
        }
    }

    var systemImage: String {
        switch self {
        case .skipSponsors: "forward.end.fill"
        case .showDislikes: "hand.thumbsdown.fill"
        case .betterTitles: "text.quote"
        case .stopAutoplay: "pause.rectangle.fill"
        case .appleVideoControls: "slider.horizontal.below.rectangle"
        case .copyAndPaste: "doc.on.clipboard.fill"
        case .pictureInPicture: "pip.enter"
        case .doNotSell: "hand.raised.fill"
        case .shortsAsVideos: "play.rectangle.fill"
        case .fixedVideoQuality: "4k.tv.fill"
        case .quietYouTube: "moon.fill"
        case .searchWithoutAI: "text.magnifyingglass"
        }
    }
}

/// Everything about one add-on. The text at its switch says which server it asks and what that server sees.
private struct AddOnSections: View {
    @Bindable var model: AddOnsViewModel
    let addOn: AddOn

    var body: some View {
        Section {
            Toggle(isOn: $model[isOn: addOn]) {
                if addOn == .skipSponsors { label(for: .sponsor) } else { Text(addOn.title) }
            }
            if addOn == .fixedVideoQuality {
                Picker(.qualityChoice, selection: $model.videoQuality) {
                    ForEach(VideoQuality.allCases) { Text(verbatim: $0 == .p2160 ? "2160p (4K)" : "\($0.rawValue)p") }
                }
                .disabled(!model[isOn: addOn])
            }
        } footer: {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(addOn.help)
                Text(addOn.privacy)
                if let source = addOn.source { WebLink(title: source.title, address: source.address) }
            }
        }
        if addOn == .skipSponsors {
            Section {
                ForEach(SponsorCategory.extras) { category in
                    Toggle(isOn: $model[skips: category]) { label(for: category) }
                }
            } header: {
                Text(.sponsorsAlso)
            } footer: {
                Text(.sponsorsColors)
            }
            .disabled(!model[isOn: .skipSponsors])
        }
        if addOn == .quietYouTube {
            Section(.quietHide) {
                ForEach(YouTubePart.allCases) { part in
                    Toggle(title(of: part), isOn: $model[hides: part])
                }
            }
            .disabled(!model[isOn: .quietYouTube])
        }
        if let exceptions = model.exceptions(for: addOn) {
            Section {
                DomainField(prompt: "example.com", actions: [(.commonAdd, { model.turnOff(addOn, on: $0) })])
                ForEach(exceptions, id: \.self) { website in
                    LabeledContent {
                        Button(.addOnsTurnOn) { model.turnOn(addOn, on: website) }
                            .buttonStyle(.row)
                            .accessibilityLabel(.addOnsTurnOnLabel(website))
                    } label: {
                        Text(verbatim: website)
                    }
                }
            } header: {
                Text(.addOnsNotOn)
            } footer: {
                Text(.addOnsNotOnHelp)
            }
            .disabled(!model[isOn: addOn])
        }
    }

    /// The dot has the category's colour on YouTube's bar.
    private func label(for category: SponsorCategory) -> some View {
        Label {
            Text(title(of: category))
        } icon: {
            Circle()
                .fill(Color(
                    red: Double(category.color >> 16 & 0xFF) / 255,
                    green: Double(category.color >> 8 & 0xFF) / 255,
                    blue: Double(category.color & 0xFF) / 255
                ))
                .strokeBorder(.primary.opacity(0.15))
                .frame(width: 12, height: 12)
                .accessibilityIgnoresInvertColors()
                .accessibilityHidden(true)
        }
    }

    private func title(of part: YouTubePart) -> LocalizedStringResource {
        switch part {
        case .shorts: .quietShorts
        case .suggestions: .quietSuggestions
        case .comments: .quietComments
        case .home: .quietHome
        }
    }

    private func title(of category: SponsorCategory) -> LocalizedStringResource {
        switch category {
        case .sponsor: .sponsorsToggle
        case .selfPromotion: .sponsorsSelfPromotion
        case .reminder: .sponsorsReminders
        case .intro: .sponsorsIntros
        case .outro: .sponsorsOutros
        }
    }
}
