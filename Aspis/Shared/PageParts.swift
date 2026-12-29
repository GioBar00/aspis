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
    let detail: Text?
    let image: Image
    /// Instead of the theme's colour.
    let color: Color?
    let value: Value
    @Environment(\.dynamicTypeSize) private var typeSize
    /// As wide as the widest symbol, so that all titles begin at the same place.
    @ScaledMetric private var symbolWidth = 34

    init(title: Text, detail: Text?, image: Image, color: Color? = nil, @ViewBuilder value: () -> Value) {
        self.title = title
        self.detail = detail
        self.image = image
        self.color = color
        self.value = value()
    }

    init(title: Text, detail: Text?, systemImage: String, color: Color? = nil, @ViewBuilder value: () -> Value) {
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
                .frame(width: typeSize.isAccessibilitySize ? nil : symbolWidth)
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
        // The line below begins at the title. By itself it would begin at the value, if that has a symbol.
        .modifier(SeparatorInset(width: typeSize.isAccessibilitySize ? 0 : symbolWidth + Space.m))
    }
}

/// Begins the line below a row this far after the row's start.
private struct SeparatorInset: ViewModifier {
    let width: CGFloat

    func body(content: Content) -> some View {
        content.alignmentGuide(.listRowSeparatorLeading) { [width] in $0[.leading] + width }
    }
}

/// A page of settings that opens from another one in a tab. On the Mac, the tabs take the place of the window's title, and a long title
/// beside them would push them away, so it is the first line of the page.
struct Subpage<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            #if os(macOS)
            // As a row it would have a box, like a setting. Without the footer, the next section's title would become its second line.
            Section {} header: { SubpageHeading(title: title) } footer: { Color.clear.frame(height: 0) }
            #endif
            content
        }
        .pageTitle(title, isInline: true)
    }
}

#if os(macOS)
struct SubpageHeading: View {
    let title: LocalizedStringResource

    var body: some View {
        Text(title)
            .font(.title2.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}
#endif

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

extension View {
    /// For every page, instead of `navigationTitle`. On iOS, it also keeps the page's last lines at a distance from the tab bar.
    /// Here and not once for all: a navigation stack does not hand safe areas to its pages, and lists on iOS 18 put
    /// `contentMargins` above their last footer.
    /// - Parameter isInline: A small title on iOS, for pages that open from another page: a large one cuts off longer titles.
    func pageTitle(_ title: LocalizedStringResource, isInline: Bool = false) -> some View {
        pageTitle(Text(title), isInline: isInline)
    }

    /// For a title from the package, which is translated already.
    func pageTitle(_ title: Text, isInline: Bool = false) -> some View {
        navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(isInline ? .inline : .automatic)
            .safeAreaPadding(.bottom, Space.xxl)
            #endif
    }

    /// A row with a button that deletes it, in the way of each platform.
    func deletable(_ title: LocalizedStringResource, perform: @escaping () -> Void) -> some View {
        let button = Button(title, systemImage: "trash", role: .destructive, action: perform)
        return HStack {
            self
            #if os(macOS)
            // There is no swipe on the Mac, and nobody looks for a menu behind the right button.
            button
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(Text(title))
            #endif
        }
        .swipeActions(edge: .trailing) { button }
        .contextMenu { button }
    }

    /// For a field that takes a website or an address, which no keyboard should correct.
    func forWebAddress() -> some View {
        autocorrectionDisabled()
            #if os(iOS)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            #endif
    }

    #if os(iOS)
    /// For a list of pages. In a sidebar, iOS would put a small title in the middle, or to the left when there are two buttons beside it.
    func pageListTitle(_ title: LocalizedStringResource, isSidebar: Bool) -> some View {
        navigationTitle(Text(title))
            .toolbarTitleDisplayMode(isSidebar ? .inlineLarge : .automatic)
            .safeAreaPadding(.bottom, Space.xxl)
    }
    #endif

    /// The ground of a form, for a page that is none. On white, one would not see where the sidebar ends.
    func formGround() -> some View {
        #if os(iOS)
        background(Color(.systemGroupedBackground))
        #else
        self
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

    /// A field with its title above it on every device, and a line below that says when it is needed.
    func labelAbove(_ title: LocalizedStringResource, help: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            #if os(iOS)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            #endif
            labelAboveOnMac(title)
            Text(help)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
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
