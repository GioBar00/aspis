// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

// The app's measures: every corner, distance and colour with a meaning has its name here, and nowhere else a number.
// `DesignRulesTests` checks that.

/// The corners. What people press is a capsule and has none of these.
///
/// A corner inside another one has the outer radius less the distance between the two, or it looks bent.
enum Radius {
    /// A mark behind a row, for example in the sidebar.
    static let small: CGFloat = 8
    /// What floats above a page.
    static let medium: CGFloat = 14
    /// Cards. The same as the groups of a form on each system, because cards lie among them and a form cuts its rows to that shape.
    static let card: CGFloat = {
        #if os(macOS)
        12
        #else
        if #available(iOS 26, *) { 26 } else { 10 }
        #endif
    }()
}

extension Shape where Self == RoundedRectangle {
    static var rowMark: Self { .rect(cornerRadius: Radius.small) }
    static var floating: Self { .rect(cornerRadius: Radius.medium) }
    static var card: Self { .rect(cornerRadius: Radius.card) }

    /// Around something with corners of its own, with the same distance on every side.
    static func ring(around radius: CGFloat, distance: CGFloat) -> Self { .rect(cornerRadius: radius + distance) }
}

/// The distances, in steps of 4. Less than 4 is for lines of text that belong together, and stays a number.
enum Space {
    /// Between a title and what explains it.
    static let xs: CGFloat = 4
    /// Between things that belong together.
    static let s: CGFloat = 8
    /// Between tiles, and between a symbol and its text.
    static let m: CGFloat = 12
    /// Inside a card, and at the sides of a page.
    static let l: CGFloat = 16
    /// At the top of a page.
    static let xl: CGFloat = 20
    /// Between groups.
    static let xxl: CGFloat = 24
}

/// Colours that say how something is. Always with a symbol and in words too. Everything else has the theme's colour.
extension ShapeStyle where Self == Color {
    static var good: Color { Color("Status-Good") }
    static var warning: Color { Color("Status-Warning") }
    /// For the symbol beside a text that the system draws red, because its button deletes something.
    static var destructive: Color { .red }
    static var bad: Color { Color("Status-Bad") }
}

extension Font {
    /// The one sentence a page starts with, in the serif of our design system. Everything else has the system's font.
    static func statement(_ style: TextStyle) -> Font { .system(style, design: .serif, weight: .bold) }
}

extension View {
    /// The surface of a card, with something over it while it stands for something that is on.
    func card(fill: AnyShapeStyle? = nil) -> some View { modifier(CardSurface(fill: fill)) }

    /// The one button a page is about: at most one at a time.
    @ViewBuilder func primaryButton() -> some View {
        if #available(iOS 26, macOS 26, *) {
            buttonStyle(.glassProminent).controlSize(.large)
        } else {
            buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
        }
    }

    /// For the label of that button. Without it, the colour of a text around the button would win.
    func onPrimaryButton() -> some View { modifier(OnPrimaryButton()) }

    /// Beside it, or where nothing is that important.
    func secondaryButton() -> some View {
        buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
    }
}

private struct OnPrimaryButton: ViewModifier {
    #if os(macOS)
    /// Behind the window of another app, the button is grey, and white on it cannot be read. That is where Aspis is while someone
    /// follows its steps in Safari.
    @Environment(\.appearsActive) private var isActive
    #else
    private let isActive = true
    #endif

    func body(content: Content) -> some View {
        content.foregroundStyle(isActive ? AnyShapeStyle(.onTheme) : AnyShapeStyle(.primary))
    }
}

private struct CardSurface: ViewModifier {
    let fill: AnyShapeStyle?

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(fill ?? AnyShapeStyle(.clear), in: .card)
            #if os(iOS)
            .background(Color(.secondarySystemGroupedBackground), in: .card)
            #else
            .background(.background.opacity(0.6), in: .card)
            .overlay { RoundedRectangle.card.strokeBorder(.separator.opacity(0.6), lineWidth: 0.75) }
            #endif
            .contentShape(.card)
    }
}
