// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

/// Opens a page from a page of the settings. The page it is on also needs `subpages`, with the same page for the same value.
///
/// A link by value does nothing on a page that was itself opened by a link with a view, as on iPhone. The Mac's settings need one:
/// they close what is open when someone chooses another page in the sidebar, and know only pages that were opened by value.
struct SubpageLink<Value: Hashable, Page: View, Label: View>: View {
    let value: Value
    @ViewBuilder let page: (Value) -> Page
    @ViewBuilder let label: Label

    var body: some View {
        #if os(iOS)
        NavigationLink { page(value) } label: { label }
        #else
        NavigationLink(value: value) { label }
        #endif
    }
}

extension View {
    /// What each `SubpageLink` on this page opens.
    func subpages<Value: Hashable>(@ViewBuilder page: @escaping (Value) -> some View) -> some View {
        #if os(iOS)
        self
        #else
        navigationDestination(for: Value.self, destination: page)
        #endif
    }
}
