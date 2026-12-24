// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The list of add-ons. Each has a page of its own with its switch and everything else about it.
struct AddOnsView: View {
    @State private var model: AddOnsViewModel

    init(services: AppServices) { _model = State(initialValue: AddOnsViewModel(services)) }

    var body: some View {
        Form {
            Section {
                ForEach(model.addOns) { addOn in
                    let row = DetailRow(
                        title: Text(addOn.title), detail: Text(verbatim: addOn.origin), systemImage: addOn.systemImage
                    ) { Text(model[isOn: addOn] ? .commonOn : .commonOff) }
                    // A link by value does nothing on a page that was itself opened by a link with a view, as on iPhone. The
                    // Mac's settings need one: with a view in it, their window stays empty.
                    #if os(iOS)
                    NavigationLink { page(of: addOn) } label: { row }
                    #else
                    NavigationLink(value: addOn) { row }
                    #endif
                }
            } footer: {
                Text(.addOnsHelp)
            }
        }
        .navigationTitle(.addOnsTitle)
        .inlineTitle()
        #if os(macOS)
        .navigationDestination(for: AddOn.self) { page(of: $0) }
        #endif
    }

    private func page(of addOn: AddOn) -> some View {
        Form { AddOnSections(model: model, addOn: addOn) }
            .navigationTitle(addOn.title)
            .inlineTitle()
    }
}

private extension AddOn {
    var title: LocalizedStringResource {
        switch self {
        case .skipSponsors: .sponsorsToggle
        case .showDislikes: .dislikesToggle
        case .betterTitles: .titlesToggle
        }
    }

    /// The website it is for, and where its data is from.
    var origin: String {
        switch self {
        case .skipSponsors: "YouTube · SponsorBlock"
        case .showDislikes: "YouTube · Return YouTube Dislike"
        case .betterTitles: "YouTube · DeArrow"
        }
    }

    var help: LocalizedStringResource {
        switch self {
        case .skipSponsors: .sponsorsHelp
        case .showDislikes: .dislikesHelp
        case .betterTitles: .titlesHelp
        }
    }

    var privacy: LocalizedStringResource {
        switch self {
        case .skipSponsors: .sponsorsPrivacy
        case .showDislikes: .dislikesPrivacy
        case .betterTitles: .titlesPrivacy
        }
    }

    var source: LocalizedStringResource {
        switch self {
        case .skipSponsors: .sponsorsSource
        case .showDislikes: .dislikesSource
        case .betterTitles: .titlesSource
        }
    }

    var website: String {
        switch self {
        case .skipSponsors: "https://sponsor.ajay.app/"
        case .showDislikes: "https://returnyoutubedislike.com/"
        case .betterTitles: "https://dearrow.ajay.app/"
        }
    }

    var systemImage: String {
        switch self {
        case .skipSponsors: "forward.end.fill"
        case .showDislikes: "hand.thumbsdown.fill"
        case .betterTitles: "text.quote"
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
        } footer: {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(addOn.help)
                Text(addOn.privacy)
                WebLink(title: addOn.source, address: addOn.website)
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
