// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A rule such as `site.com##^script:has-text(ads)`, which takes elements out of the page before the browser uses them. uBlock Origin
/// changes the page on its way from the network. Safari lets no extension do that, but the scriptlet `remove-html` can take an element out
/// while the page is being read: a script runs only once all of it is there.
enum HTMLFilter {
    /// The arguments of `remove-html` for what follows the `^`: a selector, and the text or patterns the element must contain. Nil for what
    /// comes too late in the page: the headers of the answer, and `<meta>`, which works as soon as it is there.
    static func scriptletArguments(for body: String) -> [String]? {
        guard !body.hasPrefix("responseheader("), !body.hasPrefix("meta") else { return nil }
        guard let chains = ProceduralSelectorParser.chains(of: body), chains.count == 1, let chain = chains.first,
              chain.steps.allSatisfy({ $0.op == "has-text" })
        else { return nil }
        return [chain.baseSelector] + chain.steps.map(\.arg)
    }
}
