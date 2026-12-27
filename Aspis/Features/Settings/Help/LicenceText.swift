// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A licence as a page can show it. The files break their lines at 70 characters, which looks torn on an iPhone, so each
/// paragraph flows. Not a word is changed: a licence is only valid as it is written, also with the examples at the end of the
/// GPL, whose `<year>` and `<name of author>` are for the authors of other programs.
struct LicenceText {
    struct Paragraph: Equatable {
        enum Kind { case title, heading, text, item, example }

        let kind: Kind
        let text: String
    }

    /// Our copyright notice and additional terms, then the GPL they belong to.
    static var ofAspis: [Paragraph] { notice(file("COPYRIGHT", "md")) + licence(file("LICENSE", "txt")) }
    static var ofSparkle: [Paragraph] { licence(file("Sparkle-LICENSE", "txt")) }

    private static func file(_ name: String, _ type: String) -> String {
        Bundle.main.url(forResource: name, withExtension: type).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    /// A licence in plain text, laid out like the GNU licences: titles in the middle of the line, examples with their line breaks.
    static func licence(_ text: String) -> [Paragraph] {
        text.components(separatedBy: "\n\n").compactMap { paragraph in
            let all = paragraph.split(separator: "\n").map(String.init)
            // Lines made of "=" or "-" stand for a heading or a gap.
            let lines = all.filter { !$0.allSatisfy { "=- ".contains($0) } }
            guard let first = lines.first?.trimmingCharacters(in: .whitespaces) else { return nil }
            let indent = lines.map { $0.prefix { $0 == " " }.count }.min() ?? 0
            if indent >= 10 {
                return Paragraph(kind: lines.count > 1 ? .title : .heading, text: lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n"))
            }
            if lines.count == 1, all.count > 1 && all.first?.hasPrefix("=") == true || first.wholeMatch(of: /\d+\. .+\./) != nil {
                return Paragraph(kind: .heading, text: first)
            }
            if indent >= 4, first.prefixMatch(of: #/[a-z]\) /#) == nil {
                return Paragraph(kind: .example, text: lines.map { String($0.dropFirst(indent)) }.joined(separator: "\n"))
            }
            return Paragraph(kind: indent >= 4 ? .item : .text, text: flowing(lines))
        }
    }

    /// `COPYRIGHT.md` as far as its terms go. The summary after them is for readers of the repository.
    static func notice(_ markdown: String) -> [Paragraph] {
        let terms = markdown.components(separatedBy: "\n## In short").first ?? ""
        return terms.components(separatedBy: "\n\n").flatMap { paragraph -> [Paragraph] in
            let lines = paragraph.split(separator: "\n").map(String.init)
            guard let first = lines.first else { return [] }
            if first.hasPrefix("# ") { return [Paragraph(kind: .title, text: String(first.dropFirst(2)))] }
            if first.hasPrefix("## ") { return [Paragraph(kind: .heading, text: String(first.dropFirst(3)))] }
            // Each point of a list is a paragraph of its own.
            var points: [[String]] = [[]]
            for line in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if line.hasPrefix("- ") {
                    points.append(["• " + line.dropFirst(2)])
                } else if line.prefixMatch(of: #/\d+\. /#) != nil {
                    points.append([line])
                } else {
                    points[points.count - 1].append(line.hasPrefix("> ") ? String(line.dropFirst(2)) : line)
                }
            }
            let isIndented = first.hasPrefix(" ")
            return points.filter { !$0.isEmpty }.map { point in
                Paragraph(kind: isIndented || point[0].hasPrefix("• ") ? .item : .text, text: flowing(point))
            }
        }
    }

    /// One line, except that each copyright notice has a line of its own.
    private static func flowing(_ lines: [String]) -> String {
        lines.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.reduce(into: ("", false)) { text, line in
            let isNotice = line.prefixMatch(of: /Copyright (\(|©|\d)/) != nil
            text.0 += text.0.isEmpty ? line : (isNotice || text.1 ? "\n" : " ") + line
            text.1 = isNotice
        }.0
    }
}
