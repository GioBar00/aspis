// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Reads a CSS selector as a person would: `div.newsletter-popup` is a "Newsletter popup".
enum SelectorName {
    /// The words a website gave the part, or nothing if they say nothing, such as `css-1x2y3z`.
    static func words(in selector: String) -> String? {
        let part = SelectorPart(lastOf: selector)
        if let label = part.label { return label }
        for names in [part.ids, part.classes, part.attributes, [part.tag].filter { $0.contains("-") }] {
            var seen: Set<String> = []
            let words = names.flatMap(meaningfulWords).filter { seen.insert($0).inserted }.prefix(4)
            guard let first = words.first else { continue }
            return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
        }
        return nil
    }

    static func kind(of selector: String) -> HiddenPartNote.Kind {
        switch SelectorPart(lastOf: selector).tag {
        case "img", "picture", "svg", "canvas": .image
        case "video", "audio": .video
        case "iframe", "frame", "embed", "object": .frame
        case "a", "button": .button
        case "p", "span", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote": .text
        default: .area
        }
    }

    /// What tools put before names they make up.
    private static let toolPrefixes = ["css-", "sc-", "jsx-", "jss", "svelte-", "emotion-", "_"]

    /// About how a page is built, not about what a part is.
    private static let layoutWords: Set<String> = [
        "wrapper", "wrap", "container", "inner", "outer", "content", "block", "module", "component", "item", "element", "box", "row", "col",
        "column", "grid", "flex", "root", "main", "div", "section", "styles", "style", "class", "layout", "renderer", "relative", "absolute",
        "fixed", "sticky", "hidden", "visible", "left", "right", "center", "full", "width", "height", "auto", "none", "size", "small", "medium",
        "large", "my", "is", "has", "js", "id",
    ]

    private static func meaningfulWords(in name: String) -> [String] {
        guard !toolPrefixes.contains(where: name.hasPrefix) else { return [] }
        return name.split { !$0.isLetter && !$0.isNumber }.flatMap { segment -> [String] in
            guard !segment.contains(where: \.isNumber) else { return [] }
            let pieces = pieces(ofCamelCase: segment)
            // Made up names change between large and small letters all the time.
            guard pieces.count(where: { !isWord($0) && !layoutWords.contains($0) }) * 2 < pieces.count else { return [] }
            return pieces.filter { isWord($0) && !layoutWords.contains($0) }
        }
    }

    private static func pieces(ofCamelCase name: Substring) -> [String] {
        var pieces: [String] = [], wasLarge = true
        for letter in name {
            if letter.isUppercase, !wasLarge { pieces.append("") }
            if pieces.isEmpty { pieces.append("") }
            pieces[pieces.count - 1] += letter.lowercased()
            wasLarge = letter.isUppercase
        }
        return pieces
    }

    private static func isWord(_ piece: String) -> Bool {
        guard piece.allSatisfy(\.isASCII) else { return true } // Vowels tell only about Latin letters.
        return piece == "ad" || (3...24).contains(piece.count) && (piece.contains { "aeiou".contains($0) } || piece.dropFirst().contains("y"))
    }
}

/// The tag and names of the part a selector is about: what comes last in it.
private struct SelectorPart {
    var tag = ""
    var ids: [String] = []
    var classes: [String] = []
    /// From attributes for people who write tests or place ads.
    var attributes: [String] = []
    /// What the website tells people who cannot see the part.
    var label: String?

    init(lastOf selector: String) {
        var rest = Substring(selector)
        while let character = rest.first {
            switch character {
            case "#": rest.removeFirst(); ids.append(Self.name(from: &rest))
            case ".": rest.removeFirst(); classes.append(Self.name(from: &rest))
            case "[": readAttribute(String(Self.group(from: &rest, to: "]")))
            case "(": _ = Self.group(from: &rest, to: ")")
            case ":":
                rest = rest.drop { $0 == ":" }
                _ = Self.name(from: &rest)
            case ",": return
            case " ", ">", "+", "~":
                rest = rest.drop { " >+~".contains($0) }
                if let next = rest.first, next != "," { self = SelectorPart() }
            default:
                let name = Self.name(from: &rest)
                if name.isEmpty { _ = rest.popFirst() } else { tag = name.lowercased() }
            }
        }
    }

    private init() {}

    private mutating func readAttribute(_ text: String) {
        guard let equals = text.firstIndex(of: "=") else { return }
        let name = text[..<equals].trimmingCharacters(in: CharacterSet(charactersIn: " ~|^$*"))
        var value = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        if let quote = value.first, quote == "\"" || quote == "'" {
            var characters = value.dropFirst(), text = ""
            while let next = characters.popFirst(), next != quote {
                if next != "\\" { text.append(next) } else if let escaped = characters.popFirst() { text.append(escaped) }
            }
            value = text
        }
        switch name {
        case "aria-label", "alt", "title":
            let note = HiddenPartNote(kind: .area, text: value)
            if !note.text.isEmpty { label = note.text }
        case "id": ids.append(value)
        case "class": classes += value.split(separator: " ").map(String.init)
        case "data-testid", "data-ad": attributes.append(value)
        default: break
        }
    }

    /// A name with its escapes undone (`md\:flex`, `\31 23`).
    private static func name(from rest: inout Substring) -> String {
        var name = ""
        while let character = rest.first {
            if character == "\\" {
                rest.removeFirst()
                let digits = rest.prefix(6).prefix(while: \.isHexDigit)
                if digits.isEmpty {
                    if let escaped = rest.popFirst() { name.append(escaped) }
                } else {
                    rest = rest.dropFirst(digits.count)
                    if rest.first == " " { rest.removeFirst() }
                    if let scalar = UInt32(digits, radix: 16).flatMap(Unicode.Scalar.init) { name.unicodeScalars.append(scalar) }
                }
            } else if character.isLetter || character.isNumber || character == "-" || character == "_" || !character.isASCII {
                name.append(rest.removeFirst())
            } else {
                break
            }
        }
        return name
    }

    /// What stands between brackets, also if there are more in it or in quotes.
    private static func group(from rest: inout Substring, to end: Character) -> Substring {
        let start = rest.removeFirst()
        let whole = rest
        var depth = 1, quote: Character?
        while let character = rest.popFirst() {
            if character == "\\" {
                _ = rest.popFirst()
            } else if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == start {
                depth += 1
            } else if character == end {
                depth -= 1
                if depth == 0 { return whole[..<whole.index(before: rest.startIndex)] }
            }
        }
        return whole
    }
}
