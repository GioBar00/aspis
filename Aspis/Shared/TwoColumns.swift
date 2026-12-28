// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(iOS)
import SwiftUI

/// Pages with a list of more pages, as in the system's settings: on iPad and an open iPhone Duo a sidebar with the page beside it. On
/// iPhone the system makes one list of it, on which the pages open. The list holds only pages, and all switches are in them.
struct TwoColumns<Page: Hashable, PageList: View, Detail: View>: View {
    let title: LocalizedStringResource
    @Binding var page: Page?
    /// Beside the sidebar until someone chooses another one.
    let firstPage: Page
    /// With `page` as its selection.
    @ViewBuilder let list: PageList
    @ViewBuilder let detail: (Page) -> Detail
    /// State, not a constant: otherwise the back button is missing after closing an iPhone Duo with a page open.
    @State private var column = NavigationSplitViewColumn.sidebar
    /// Both, as in the system's settings: by default, an iPad held upright shows only the page, and nothing says that there are more.
    @State private var columns = NavigationSplitViewVisibility.doubleColumn
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $column) {
            list.pageListTitle(title, isSidebar: width == .regular)
        } detail: {
            NavigationStack { detail(page ?? firstPage) }
                .id(page)
        }
        .navigationSplitViewStyle(.balanced)
        .ignoresSafeArea(.container, edges: .top) // In a tab, the columns would end below the status bar.
        .onChange(of: width, initial: true) {
            if width == .regular, page == nil { page = firstPage }
        }
    }
}
#endif
