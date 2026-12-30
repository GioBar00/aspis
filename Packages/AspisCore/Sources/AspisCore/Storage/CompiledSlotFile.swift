// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import CryptoKit
import Foundation

/// The finished file of a blocker, whose rules for paused websites can be exchanged without reading the others.
///
/// Aspis: Extra does this when someone presses its switch, and an iPhone gives it too little memory for all the rules of a blocker.
struct CompiledSlotFile {
    /// A file that is missing, or does not have the rules it should. Compiling the lists makes it anew.
    struct Unexpected: Error {}

    let url: URL
    let slot: ContentBlockerSlot

    /// Lets the file follow a change of the websites that a blocker leaves alone.
    /// - Returns: The hash of the new file, or nil if nothing in it had to change.
    func exchangePauses(from old: WebsiteExemptions, to new: WebsiteExemptions) throws -> String? {
        // Mapped, so only what is looked at gets into memory, and the system can take it back.
        guard let file = try? Data(contentsOf: url, options: .alwaysMapped), file.first == UInt8(ascii: "["), file.last == UInt8(ascii: "]") else {
            throw Unexpected()
        }
        var pieces: [Data] = []
        var rest = file[...]

        for origin in ContentBlockerSlot.allCases where origin != slot {
            let rules = [old, new].map { SafariContentBlockerRule.pausingMovedBlocks(of: origin, on: $0.websites(without: origin)) }
            guard rules[0] != rules[1], let place = rest.range(of: try Self.encoded(rules[0])) else { continue }
            pieces += [rest[..<place.lowerBound], try Self.encoded(rules[1])]
            rest = rest[place.upperBound...]
        }

        let pauses = [old, new].map { SafariContentBlockerRule.pausing(on: $0.websites(without: slot)) }
        if pauses[0] != pauses[1] {
            rest = rest.dropLast()
            if let pause = try pauses[0].map(Self.encoded) {
                guard rest.suffix(pause.count) == pause else { throw Unexpected() }
                rest = rest.dropLast(pause.count)
                if rest.last == UInt8(ascii: ",") { rest = rest.dropLast() }
            }
            // `[]` or only the rule that stands for none
            let sentinel = try Self.encoded(.inertSentinel)
            let isEmpty = pieces.isEmpty && (rest.count <= 1 || rest.dropFirst() == sentinel)
            if isEmpty {
                pieces = [Data("[".utf8), try Self.encoded(pauses[1] ?? .inertSentinel)]
            } else {
                pieces.append(rest)
                if let pause = try pauses[1].map(Self.encoded) { pieces += [Data(",".utf8), pause] }
            }
            rest = Data("]".utf8)
        }
        guard !pieces.isEmpty else { return nil }
        return try write(pieces + [rest])
    }

    private func write(_ pieces: [Data]) throws -> String {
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

    private static func encoded(_ rule: SafariContentBlockerRule) throws -> Data {
        try CompiledSlotPayload.encoded([rule]).dropFirst().dropLast()
    }
}
