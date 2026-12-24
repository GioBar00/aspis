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

/// A link to a website in the theme's colour, which the Mac's links ignore.
struct WebLink: View {
    let title: LocalizedStringResource
    let address: String

    var body: some View {
        Link(title, destination: URL(string: address)!)
            .foregroundStyle(.tint)
    }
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
                .frame(minWidth: 26)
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

/// A button at the end of a row, in the theme's colour also on the Mac, and as easy to hit as the row is high.
struct RowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityShowButtonShapes) private var showsButtonShapes

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .underline(showsButtonShapes)
            .foregroundStyle(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .opacity(configuration.isPressed ? 0.4 : 1)
            .contentShape(.rect.inset(by: -12))
    }
}

extension ButtonStyle where Self == RowButtonStyle {
    static var row: RowButtonStyle { RowButtonStyle() }
}

/// A row that deletes something, after a question. iOS gives the symbols of a form the theme's colour, also where the text is red.
struct DestructiveButton: View {
    let title: LocalizedStringResource
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Label { Text(title) } icon: { Image(systemName: systemImage).foregroundStyle(.destructive) }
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

#if os(macOS)
/// Opens the settings, from the top right corner of the main window.
struct SettingsToolbarButton: ToolbarContent {
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
        ToolbarItem(placement: .primaryAction) {
            Button(.menuSettings, systemImage: "gearshape") { openWindow.settings() }
                .help(.menuSettings)
        }
    }
}
#endif

/// Buttons that belong together: beside each other on the Mac if they fit, rows on iPhone.
struct ButtonBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.m) { content }
            VStack(alignment: .leading, spacing: Space.s) { content }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        #else
        content
        #endif
    }
}

/// The way out of a sheet that has nothing to lose, always top leading. Where something would be lost it says "Cancel" instead.
struct CloseButton: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if #available(iOS 26, macOS 26, *) {
                Button(role: .close, action: action)
            } else {
                Button(.commonCancel, role: .cancel, action: action)
            }
        }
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
    /// A small title on iOS, for pages that open from another page: a large one cuts off longer titles.
    func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// The title of a page that opens from another one in a tab. On the Mac, the tabs take the place of the window's title,
    /// so it goes next to the back button.
    func subpageTitle(_ title: LocalizedStringResource) -> some View {
        navigationTitle(title)
            .inlineTitle()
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
