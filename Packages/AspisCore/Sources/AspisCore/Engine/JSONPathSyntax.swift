// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Checks the JSONPath queries of the `edit` scriptlets, such as `..contents.*[?.adSlotRenderer]`.
///
/// `compileJSONPath` in `page-scriptlets.js` runs the queries; this type only decides when compiling whether it can, so
/// that a rule it refuses counts as unsupported. The two must accept the same queries (`ScriptletSemanticsTests`).
///
/// The syntax is uBlock Origin's (wiki page "uBO-flavored JSONPath"), without chains (`;`), filters inside filters and
/// `=call(...)`: that one names a function to call, and lists only choose arguments, never code.
enum JSONPathSyntax {
    /// - Parameter trusted: Whether the query may write values. Without it, it can only remove properties.
    static func accepts(_ query: String, trusted: Bool) -> Bool {
        let isRFC = query.hasPrefix("v2:")
        let text = isRFC ? String(query.dropFirst(3)) : query
        let expression = isRFC ? standardPath : path
        guard let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let end = Range(match.range, in: text)?.upperBound
        else { return false }

        let change = text[end...]
        if change.isEmpty {
            // The object itself cannot be removed, so the query must choose something in it. The older filters
            // (`[?.a]`) only test the object.
            return match.range(at: 1).location != NSNotFound
        }
        guard trusted, let equals = change.firstIndex(of: "=") else { return false }
        let value = String(change[change.index(after: equals)...])
        switch change[..<equals] {
        case "+":
            return json(value) is [String: Any]
        case "":
            guard value.hasPrefix("repl("), value.hasSuffix(")") else { return json(value) != nil }
            guard let options = json(String(value.dropFirst(5).dropLast())) as? [String: Any] else { return false }
            return options["replacement"] is String && (options["pattern"] is String) != (options["regex"] is String)
        default:
            return false
        }
    }

    private static func json(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
    }

    // MARK: Grammar

    private static let string = #"(?:"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')"#
    private static let regex = #"/(?:[^/\\\[]|\\.|\[(?:[^\]\\]|\\.)*\])+/[imsu]*"#
    private static let step = #"(?:\.\.?(?:\*(?!=)|"# + regex + #"|(?:[\p{L}\p{N}_-]|\$(?!=))+)"#
        + #"|(?:\.\.?)?\[(?:\*|-?\d+|"# + regex + "|" + string + "(?:," + string + #")*)\])"#
    private static let value = "(?:" + string + #"|-?\d+(?:\.\d+)?|true|false|null)"#

    /// `[?@.a=="b"]` chooses children, as in RFC 9535.
    private static let standardFilter = #"(?:\.\.)?\[\?!?@"# + step + "*(?:(?:==|!=|<=|>=|[\\^$*]=|<|>)" + value + "|=" + regex + #")?\]"#
    /// `[?.a=="b"]` is uBlock Origin's older form and tests the object itself.
    private static let olderFilter = #"\[\?!?"# + step + "+(?:(?:==|<=|>=|[\\^$*]=|<|>)" + value + "|=" + regex + #")?\]"#

    /// Group 1 is there when the query chooses something inside the object.
    private static let path = expression(#"^\$?(?:"# + olderFilter + "|(" + standardFilter + "|" + step + "))*")
    private static let standardPath = expression(#"^\$?(?:("# + standardFilter + "|" + step + "))*")

    private static func expression(_ pattern: String) -> NSRegularExpression {
        // Fixed text: a mistake in it shows in the first test.
        try! NSRegularExpression(pattern: pattern)
    }
}
