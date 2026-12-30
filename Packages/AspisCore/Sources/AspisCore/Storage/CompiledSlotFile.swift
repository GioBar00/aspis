// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import CryptoKit
import Foundation

/// The finished file of a blocker. What changes most often in it, the rules for paused websites and what someone hides, can be exchanged
/// without reading the others.
///
/// Aspis: Extra does this when someone uses its button, and an iPhone gives it too little memory for all the rules of a blocker.
struct CompiledSlotFile {
    /// A file that is missing, or does not have the rules it should. Compiling the lists makes it anew.
    struct Unexpected: Error {}

    let url: URL
    let slot: ContentBlockerSlot

    /// Lets the file follow a change of the websites that a blocker leaves alone.
    /// - Returns: The hash of the new file, or nil if nothing in it had to change.
    func exchangePauses(from old: WebsiteExemptions, to new: WebsiteExemptions) throws -> String? {
        let pauses = [old, new].map(pause)
        var rest = try rules(before: pauses[0])
        var pieces: [Data] = []
        for origin in ContentBlockerSlot.allCases where origin != slot {
            let rules = [old, new].map { SafariContentBlockerRule.pausingMovedBlocks(of: origin, on: $0.websites(without: origin)) }
            guard rules[0] != rules[1], let place = rest.range(of: Data(rules[0].json.utf8)) else { continue }
            pieces += [rest[..<place.lowerBound], Data(rules[1].json.utf8)]
            rest = rest[place.upperBound...]
        }
        guard !pieces.isEmpty || pauses[0] != pauses[1] else { return nil }
        return try write([pieces + [rest], [pauses[1]]])
    }

    /// Lets the custom blocker follow a change of what someone hides, which stands at its end (`SafariRuleCompiler.endOfCustomBlocker`).
    /// - Parameter added: What to add if the file does not end as expected, because the app has not compiled a change yet. It does that later.
    /// - Returns: The hash of the new file, or nil if nothing in it had to change.
    func exchangeEnd(from old: Data, to new: Data, orAdding added: Data? = nil, paused: WebsiteExemptions) throws -> String? {
        let pause = pause(paused)
        let rules = try rules(before: pause)
        let sections: [Data]
        if rules.suffix(old.count) == old {
            guard old != new else { return nil }
            sections = [Self.withoutComma(rules.dropLast(old.count)), new, pause]
        } else if let added {
            sections = [rules, added, pause]
        } else {
            throw Unexpected()
        }
        // A full blocker first has to hand others to one with room.
        guard sections.reduce(2, { $0 + $1.count + 1 }) <= ContentBlockerSlot.maxBytesPerSlot,
              sections.reduce(0, { $0 + Self.ruleCount(in: $1) }) <= ContentBlockerSlot.maxRulesPerSlot
        else { throw Unexpected() }
        return try write(sections.map { [$0] })
    }

    /// The rule for the paused websites. Empty without any.
    private func pause(_ exemptions: WebsiteExemptions) -> Data {
        Data((SafariContentBlockerRule.pausing(on: exemptions.websites(without: slot))?.json ?? "").utf8)
    }

    /// All rules but the last one, which must be this pause, and without the one that stands for none.
    private func rules(before pause: Data) throws -> Data {
        // Mapped, so only what is looked at gets into memory, and the system can take it back.
        guard let file = try? Data(contentsOf: url, options: .alwaysMapped), file.first == UInt8(ascii: "["), file.last == UInt8(ascii: "]") else {
            throw Unexpected()
        }
        let rules = file.dropFirst().dropLast()
        guard rules.suffix(pause.count) == pause else { throw Unexpected() }
        let others = pause.isEmpty ? rules : Self.withoutComma(rules.dropLast(pause.count))
        return others == Self.sentinel ? Data() : others
    }

    private static let sentinel = Data(SafariContentBlockerRule.inertSentinel.json.utf8)

    private static func withoutComma(_ rules: Data) -> Data { rules.last == UInt8(ascii: ",") ? rules.dropLast() : rules }

    /// A text inside a rule has its quotation marks escaped, so it never looks like the beginning of one.
    private static func ruleCount(in rules: Data) -> Int {
        let beginning = Data(#"{"action":"#.utf8)
        var count = 0, rest = rules
        while let next = rest.range(of: beginning) {
            count += 1
            rest = rest[next.upperBound...]
        }
        return count
    }

    /// - Parameter sections: Each in pieces, and some may be empty. A comma goes between them.
    private func write(_ sections: [[Data]]) throws -> String {
        let rules = sections.filter { $0.contains { !$0.isEmpty } }
        let pieces = [Data("[".utf8)] + (rules.isEmpty ? [[Self.sentinel]] : rules).joined(separator: [Data(",".utf8)]) + [Data("]".utf8)]
        let draft = url.appendingPathExtension("new")
        defer { try? FileManager.default.removeItem(at: draft) }
        try Data().write(to: draft)
        let handle = try FileHandle(forWritingTo: draft)
        var hash = SHA256()
        for piece in pieces {
            for start in stride(from: piece.startIndex, to: piece.endIndex, by: 1_048_576) {
                let part = piece[start..<min(start + 1_048_576, piece.endIndex)]
                hash.update(data: part)
                try handle.write(contentsOf: part)
            }
        }
        try handle.close()
        _ = try FileManager.default.replaceItemAt(url, withItemAt: draft)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
