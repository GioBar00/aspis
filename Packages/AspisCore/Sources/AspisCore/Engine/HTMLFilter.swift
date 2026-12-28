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
        guard let (selector, steps) = WebExtensionCompiler().parseProceduralChain(body) else {
            return CSSSelectorValidator.isValidWebKitSelector(body) ? [body] : nil
        }
        guard steps.allSatisfy({ $0.op == "has-text" && !$0.arg.isEmpty }) else { return nil }
        return [selector] + steps.map { unquoted($0.arg) }
    }

    /// `'text'` is the text without the quotes, and `\'text\'` with them.
    private static func unquoted(_ text: String) -> String {
        guard !text.hasPrefix("/") else { return text }
        for quote in ["'", "\""] where text.count > 2 && text.hasPrefix(quote) && text.hasSuffix(quote) {
            return String(text.dropFirst().dropLast())
        }
        return text.replacing("\\'", with: "'").replacing("\\\"", with: "\"")
    }
}
