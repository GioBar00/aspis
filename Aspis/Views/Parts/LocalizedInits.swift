// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

// SwiftUI has these for the catalogue's symbols (`Text(.homeOnTitle)`) only from iOS 26 and macOS 26. Delete them once Aspis
// needs those versions.

extension LabeledContent where Label == Text, Content == Text {
    init(_ title: LocalizedStringResource, value: String) {
        self.init { Text(value) } label: { Text(title) }
    }
}

extension LabeledContent where Label == Text, Content: View {
    init(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

extension Tab where Value: Hashable, Content: View, Label == DefaultTabLabel {
    init(_ title: LocalizedStringResource, systemImage: String, value: Value, @ViewBuilder content: () -> Content) {
        self.init(String(localized: title), systemImage: systemImage, value: value, content: content)
    }
}
