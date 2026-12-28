// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Rewrites a filter list's regular expression into the few forms WebKit's content blockers accept.
///
/// WebKit has no alternation (`a|b`), no counted repetition (`a{2,5}`) and no lazy quantifiers. The lists use
/// them in most of their expressions for ad servers with random names, so:
/// - `a|b` becomes one expression per alternative,
/// - `a{2,4}` becomes `aaa?a?`, and `a{2,}` becomes `aa+`,
/// - a lazy quantifier becomes a normal one, which finds the same URLs,
/// - a number from 0 to 255 in the host becomes "some digits", because no browser opens an address with a larger one,
/// - `\b` after a letter at the end becomes "another character, or the end of the URL".
///
/// What cannot be written exactly, such as a lookahead, gives `nil`: a looser expression would block too much.
struct URLRegexExpansion {
    /// More alternatives than this are not worth their place in the blocker.
    static let maxBranches = 32
    /// The longest counted repetition. Each repeated character is a state of WebKit's matcher.
    static let maxRepetitions = 64

    private indirect enum Node {
        /// One WebKit term that matches exactly one character; `isWord` when that is always a letter, digit or `_`.
        case character(String, isWord: Bool)
        case start, end, wordEdge
        case group([[Node]])
        case repeated(Node, min: Int, max: Int?)
    }

    private struct Branch {
        var text = ""
        /// `$` was the last thing, so nothing can follow.
        var isClosed = false
        var endsInWordCharacter = false
    }

    private let bytes: [UInt8]
    private var index = 0

    /// The expressions that together match the same URLs as `raw`, which is printable ASCII.
    static func expand(_ raw: String) -> [String]? {
        var parser = URLRegexExpansion(bytes: Array(withPlainNumbers(raw).utf8))
        guard let alternatives = parser.parseAlternatives(depth: 0), parser.index == parser.bytes.count,
              let branches = branches(ofAny: alternatives, isLast: true)
        else { return nil }
        var seen: Set<String> = []
        let texts = branches.map(\.text).filter { seen.insert($0).inserted }
        // An alternative that matches everything means the expression was not understood.
        guard !texts.isEmpty, !texts.contains(where: { $0.isEmpty || $0 == "^" || $0 == "$" || $0 == "^$" }) else { return nil }
        return texts
    }

    /// A part of an address such as `192.168.0.1`, as the lists write it. Written out, four of them would be 256 expressions.
    private static let addressPart = #"(?:[1-9]?\d|1\d\d|2(?:[0-4]\d|5[0-5]))"#

    private static func withPlainNumbers(_ raw: String) -> String {
        let scheme = #"^\w+:\/\/"#
        guard raw.hasPrefix(scheme), raw.contains(addressPart) else { return raw }
        let host = raw.dropFirst(scheme.count).prefix { $0 != "/" }
        return scheme + host.replacing(addressPart, with: #"\d+"#) + raw[host.endIndex...]
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    // MARK: Parsing

    private mutating func parseAlternatives(depth: Int) -> [[Node]]? {
        guard depth < 12 else { return nil }
        var alternatives: [[Node]] = []
        var sequence: [Node] = []
        while index < bytes.count, bytes[index] != UInt8(ascii: ")") {
            if bytes[index] == UInt8(ascii: "|") {
                alternatives.append(sequence)
                sequence = []
                index += 1
                continue
            }
            guard let node = parseTerm(depth: depth) else { return nil }
            sequence.append(node)
        }
        return alternatives + [sequence]
    }

    private mutating func parseTerm(depth: Int) -> Node? {
        guard let atom = parseAtom(depth: depth) else { return nil }
        guard let (min, max) = parseQuantifier() else { return isAtQuantifier ? nil : atom }
        switch atom {
        case .start, .end, .wordEdge: return nil
        default: break
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "?") { index += 1 } // lazy
        return isAtQuantifier ? nil : .repeated(atom, min: min, max: max)
    }

    private var isAtQuantifier: Bool {
        index < bytes.count && "*+?{".utf8.contains(bytes[index])
    }

    private mutating func parseQuantifier() -> (min: Int, max: Int?)? {
        guard index < bytes.count else { return nil }
        switch bytes[index] {
        case UInt8(ascii: "*"): index += 1; return (0, nil)
        case UInt8(ascii: "+"): index += 1; return (1, nil)
        case UInt8(ascii: "?"): index += 1; return (0, 1)
        case UInt8(ascii: "{"):
            guard let close = bytes[index...].firstIndex(of: UInt8(ascii: "}")) else { return nil }
            let parts = bytes[(index + 1)..<close].split(separator: UInt8(ascii: ","), omittingEmptySubsequences: false)
                .map { String(decoding: $0, as: UTF8.self) }
            guard (1...2).contains(parts.count), let min = Int(parts[0]), min >= 0 else { return nil }
            var max: Int? = min
            if parts.count == 2 {
                if parts[1].isEmpty { max = nil } else if let upper = Int(parts[1]), upper >= min { max = upper } else { return nil }
            }
            index = close + 1
            return (min, max)
        default: return nil
        }
    }

    private mutating func parseAtom(depth: Int) -> Node? {
        let byte = bytes[index]
        switch byte {
        case UInt8(ascii: "^"): index += 1; return .start
        case UInt8(ascii: "$"): index += 1; return .end
        case UInt8(ascii: "["):
            guard let (text, next) = WebKitRegexTranslator.parseAndValidateCharClass(bytes, startingAt: index) else { return nil }
            index = next
            return .character(String(decoding: text, as: UTF8.self), isWord: Self.holdsOnlyWordCharacters(text))
        case UInt8(ascii: "("):
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "?") {
                // Only `(?:`; lookarounds and named groups have no counterpart.
                guard index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: ":") else { return nil }
                index += 2
            }
            guard let alternatives = parseAlternatives(depth: depth + 1), index < bytes.count else { return nil }
            index += 1 // the closing parenthesis
            return alternatives.allSatisfy(\.isEmpty) ? nil : .group(alternatives)
        case UInt8(ascii: "\\"):
            guard index + 1 < bytes.count else { return nil }
            let next = bytes[index + 1]
            index += 2
            switch next {
            case UInt8(ascii: "d"): return .character("[0-9]", isWord: true)
            case UInt8(ascii: "w"): return .character("[a-zA-Z0-9_]", isWord: true)
            case UInt8(ascii: "s"): return .character("[ ]", isWord: false) // URLs carry no other white space
            case UInt8(ascii: "D"): return .character("[^0-9]", isWord: false)
            case UInt8(ascii: "W"): return .character("[^a-zA-Z0-9_]", isWord: false)
            case UInt8(ascii: "S"): return .character("[^ ]", isWord: false)
            case UInt8(ascii: "b"): return .wordEdge
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"):
                return nil // back-references and escapes WebKit does not know
            default: return .character("\\" + String(UnicodeScalar(next)), isWord: next == UInt8(ascii: "_"))
            }
        case UInt8(ascii: "*"), UInt8(ascii: "+"), UInt8(ascii: "?"), UInt8(ascii: "{"), UInt8(ascii: "}"):
            return nil
        default:
            index += 1
            return .character(String(UnicodeScalar(byte)), isWord: Self.isWordCharacter(byte))
        }
    }

    private static func isWordCharacter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): true
        default: false
        }
    }

    /// `[a-z0-9]`, but not `[-a-z]`, `[a-z%]` or `[^/]`.
    private static func holdsOnlyWordCharacters(_ charClass: [UInt8]) -> Bool {
        let inner = Array(charClass.dropFirst().dropLast())
        return inner.indices.allSatisfy { i in
            isWordCharacter(inner[i])
                || (inner[i] == UInt8(ascii: "-") && i > 0 && i < inner.count - 1
                    && isWordCharacter(inner[i - 1]) && isWordCharacter(inner[i + 1]))
        }
    }

    // MARK: Expansion

    private static func branches(ofAny alternatives: [[Node]], isLast: Bool) -> [Branch]? {
        var result: [Branch] = []
        for sequence in alternatives {
            guard let some = branches(of: sequence, isLast: isLast) else { return nil }
            result += some
            guard result.count <= maxBranches else { return nil }
        }
        return result
    }

    private static func branches(of sequence: [Node], isLast: Bool) -> [Branch]? {
        var result = [Branch()]
        for (offset, node) in sequence.enumerated() {
            let isLastNode = isLast && offset == sequence.count - 1
            if case .wordEdge = node {
                // Only `…word\b` at the end of the whole expression has a counterpart.
                guard isLastNode, result.allSatisfy(\.endsInWordCharacter) else { return nil }
                result = result.flatMap { branch in
                    [Branch(text: branch.text + "[^a-zA-Z0-9_]"), Branch(text: branch.text + "$", isClosed: true)]
                }
                continue
            }
            guard let next = branches(of: node, isLast: isLastNode) else { return nil }
            var joined: [Branch] = []
            for left in result {
                for right in next {
                    if right.text.isEmpty { joined.append(left); continue }
                    // `$` with something behind it and `^` with something before it match nothing.
                    if left.isClosed || (right.text.hasPrefix("^") && !left.text.isEmpty) { continue }
                    joined.append(Branch(text: left.text + right.text, isClosed: right.isClosed, endsInWordCharacter: right.endsInWordCharacter))
                }
            }
            guard !joined.isEmpty, joined.count <= maxBranches else { return nil }
            result = joined
        }
        return result
    }

    private static func branches(of node: Node, isLast: Bool) -> [Branch]? {
        switch node {
        case .character(let text, let isWord): return [Branch(text: text, endsInWordCharacter: isWord)]
        case .start: return [Branch(text: "^")]
        case .end: return [Branch(text: "$", isClosed: true)]
        case .wordEdge: return nil
        case .group(let alternatives):
            guard let inner = branches(ofAny: alternatives, isLast: isLast) else { return nil }
            guard inner.count == 1, !inner[0].isClosed, !inner[0].text.hasPrefix("^") else { return inner }
            return [Branch(text: "(\(inner[0].text))", endsInWordCharacter: inner[0].endsInWordCharacter)]
        case .repeated(let inner, let min, let max):
            return repeated(inner, min: min, max: max)
        }
    }

    private static func repeated(_ node: Node, min: Int, max: Int?) -> [Branch]? {
        guard (max ?? min) <= maxRepetitions, max != 0, let units = branches(of: node, isLast: false),
              !units.contains(where: { $0.text.isEmpty || $0.text.hasPrefix("^") })
        else { return nil }
        if units.count == 1, !units[0].isClosed {
            let unit = units[0].text
            let text: String
            if let max {
                text = String(repeating: unit, count: min) + String(repeating: unit + "?", count: max - min)
            } else {
                text = min == 0 ? unit + "*" : String(repeating: unit, count: min) + "+"
            }
            return [Branch(text: text, endsInWordCharacter: min > 0 && units[0].endsInWordCharacter)]
        }
        // `(a|b){1,2}` is written out: a, b, aa, ab, ba, bb. Without an upper limit that never ends.
        guard let max, max <= 4 else { return nil }
        var result: [Branch] = []
        var current = [Branch()]
        for count in 0...max {
            if count >= min { result += current }
            guard result.count <= maxBranches else { return nil }
            if count < max {
                current = current.flatMap { left in
                    left.isClosed ? [] : units.map {
                        Branch(text: left.text + $0.text, isClosed: $0.isClosed, endsInWordCharacter: $0.endsInWordCharacter)
                    }
                }
                guard current.count <= maxBranches else { return nil }
            }
        }
        return result
    }
}
