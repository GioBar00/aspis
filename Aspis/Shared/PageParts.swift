// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

// What the pages below the main page are made of, on every device.

/// A label's symbol in the theme's colour. iPhone does this by itself, the Mac shows it in grey.
struct ThemedLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label { configuration.title } icon: { configuration.icon.foregroundStyle(.tint) }
    }
}

extension LabelStyle where Self == ThemedLabelStyle {
    static var themed: ThemedLabelStyle { ThemedLabelStyle() }
}

extension Image {
    /// Our logo as a symbol: it follows the size and colour of the text beside it. `scripts/generate-app-icon.swift` draws it.
    static let aspis = Image("aspis")
}

/// A row with two lines, a symbol before and a value behind them, all on one centre line. The Mac's own rows put both next to
/// the first line.
struct DetailRow<Value: View>: View {
    let title: Text
    let detail: Text
    let image: Image
    /// Instead of the theme's colour.
    let color: Color?
    let value: Value
    @Environment(\.dynamicTypeSize) private var typeSize

    init(title: Text, detail: Text, image: Image, color: Color? = nil, @ViewBuilder value: () -> Value) {
        self.title = title
        self.detail = detail
        self.image = image
        self.color = color
        self.value = value()
    }

    init(title: Text, detail: Text, systemImage: String, color: Color? = nil, @ViewBuilder value: () -> Value) {
        self.init(title: title, detail: detail, image: Image(systemName: systemImage), color: color, value: value)
    }

    var body: some View {
        // Beside each other, very large text would get only a few letters in a line.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.m))
        layout {
            image
                .imageScale(.large)
                .foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.tint))
                .frame(minWidth: 30) // As wide as the widest symbol, so that all titles begin at the same place.
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                title
                detail
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            value
                .foregroundStyle(.secondary)
        }
    }
}

/// The two texts of a switch that is drawn as a card.
struct TitleAndDetail<Label: View>: View {
    let label: Label
    var titleFont = Font.headline
    var detailFont = Font.subheadline
    var spacing: CGFloat = 2
    let style: (_ isTitle: Bool) -> AnyShapeStyle

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Group(subviews: label) { texts in
                ForEach(texts) { text in
                    let isTitle = text.id == texts.first?.id
                    text
                        .font(isTitle ? titleFont : detailFont)
                        .foregroundStyle(style(isTitle))
                }
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Something that is wrong, or worth knowing. Only the symbol has a colour, so that the text stays easy to read.
/// The colours are fixed, because `.secondary` fades again in a footer, which is grey already.
struct Notice: View {
    let text: String
    var isProblem = true

    init(_ text: String, isProblem: Bool = true) {
        self.text = text
        self.isProblem = isProblem
    }

    init(_ text: LocalizedStringResource, isProblem: Bool = true) {
        self.init(String(localized: text), isProblem: isProblem)
    }

    var body: some View {
        Label {
            Text(text).foregroundStyle(isProblem ? Color.primary : .secondary)
        } icon: {
            Image(systemName: isProblem ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(isProblem ? .warning : .secondary)
        }
        .font(.footnote)
    }
}

/// Turns as long as something goes on, in the theme's colour. A small `ProgressView` on the Mac does not take it.
struct Spinner: View {
    var body: some View {
        #if os(macOS)
        Image(systemName: "progress.indicator")
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeat(.continuous), isActive: true)
            .foregroundStyle(.tint)
        #else
        ProgressView().controlSize(.small)
        #endif
    }
}

/// Large numbers with what they count below.
struct NumberTiles: View {
    struct Number: Identifiable {
        let title: LocalizedStringResource
        let value: String
        var id: String { title.key }
    }

    let numbers: [Number]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: Space.m, alignment: .top)], spacing: Space.m) {
            ForEach(numbers) { number in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: number.value)
                        .font(.system(.title2, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(number.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Space.m)
                .card()
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.default, value: numbers.map(\.value))
        .withoutBox()
    }
}

/// A card in a form with nothing around it. The Mac draws a box around every row, but not around a header.
struct CardSection<Card: View, Footer: View>: View {
    @ViewBuilder let card: Card
    @ViewBuilder let footer: Footer
    #if os(macOS)
    /// The Mac moves a header in by this much. Without it, the card is as wide as the groups.
    private let inset: CGFloat = 10
    #endif

    var body: some View {
        #if os(macOS)
        Section {} header: {
            VStack(alignment: .leading, spacing: Space.s) {
                card
                    .environment(\.isInForm, true)
                    .padding(.horizontal, -inset)
                footer
                    .font(.footnote)
                    .fontWeight(.regular)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Space.l)
        }
        #else
        Section { card.withoutBox() } footer: { footer }
        #endif
    }
}

enum Pasteboard {
    @MainActor
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// A sheet that explains something: in the middle of the screen, with the buttons at its end, and scrolling if it does not fit.
struct CenteredPage<Content: View, Buttons: View>: View {
    /// Whether the buttons stay on the screen while the text scrolls. Not where people have to see the text first.
    var keepsButtons = false
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        #if os(iOS)
        VStack(spacing: 0) {
            GeometryReader { screen in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        content
                        Spacer(minLength: keepsButtons ? 0 : Space.xl)
                        if !keepsButtons { buttons.padding(.bottom, Space.l) }
                    }
                    .padding(.horizontal, Space.xxl)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: screen.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            if keepsButtons {
                buttons
                    .padding(.horizontal, Space.xxl)
                    .padding(.vertical, Space.l)
                    .frame(maxWidth: 520)
            }
        }
        #else
        VStack(spacing: Space.xxl) {
            content
            buttons
        }
        .padding(Space.xxl)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 440)
        #endif
    }
}

/// The title of the section below a `CardSection`. The Mac makes the title after a section without rows small.
struct TitleBelowCard: View {
    let title: LocalizedStringResource

    var body: some View {
        Text(title)
            #if os(macOS)
            .font(.headline)
            .foregroundStyle(.primary)
            #endif
    }
}

extension View {
    /// For every page, instead of `navigationTitle`. On iOS, it also keeps the page's last lines at a distance from the tab bar.
    /// Here and not once for all: a navigation stack does not hand safe areas to its pages, and lists on iOS 18 put
    /// `contentMargins` above their last footer.
    /// - Parameter isInline: A small title on iOS, for pages that open from another page: a large one cuts off longer titles.
    func pageTitle(_ title: LocalizedStringResource, isInline: Bool = false) -> some View {
        navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(isInline ? .inline : .automatic)
            .safeAreaPadding(.bottom, Space.xxl)
            #endif
    }

    /// The title of a page that opens from another one in a tab. On the Mac, the tabs take the place of the window's title,
    /// so it goes next to the back button.
    func subpageTitle(_ title: LocalizedStringResource) -> some View {
        pageTitle(title, isInline: true)
            #if os(macOS)
            .toolbar {
                if #available(macOS 26, *) {
                    ToolbarItem(placement: .navigation) { Text(title).font(.headline).fixedSize() }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .navigation) { Text(title).font(.headline).fixedSize() }
                }
            }
            #endif
    }

    /// A field for a sentence in a form. The Mac puts a form's text at the right edge, which suits a number, not a sentence.
    func labelAboveOnMac(_ title: LocalizedStringResource) -> some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title)
            labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
        }
        .padding(.vertical, 2)
        #else
        self
        #endif
    }

    /// The one button a form on the Mac is about. On iPhone it is a row like the others.
    func prominentOnMac() -> some View {
        #if os(macOS)
        primaryButton()
            .frame(maxWidth: .infinity, alignment: .trailing)
        #else
        self
        #endif
    }

    /// A row of a form that is a card itself.
    func withoutBox() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
