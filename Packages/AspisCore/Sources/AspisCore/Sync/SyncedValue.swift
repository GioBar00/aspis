// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A piece of the settings as JSON. Sync works on this and not on the settings' own types, so that what a newer version of Aspis
/// wrote on another device survives a version that does not know it.
enum SyncedValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([SyncedValue])
    case object([String: SyncedValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let value = try? c.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? c.decode(Double.self) {
            self = .number(value)
        } else if let value = try? c.decode(String.self) {
            self = .string(value)
        } else if let value = try? c.decode([SyncedValue].self) {
            self = .array(value)
        } else {
            self = .object(try c.decode([String: SyncedValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }

    subscript(key: String) -> SyncedValue? {
        get { if case .object(let fields) = self { fields[key] } else { nil } }
        set {
            guard case .object(var fields) = self else { return }
            fields[key] = newValue
            self = .object(fields)
        }
    }

    /// With the fields of `other` in place of its own.
    func overlaid(by other: SyncedValue) -> SyncedValue {
        guard case .object(let own) = self, case .object(let fields) = other else { return other }
        return .object(own.merging(fields) { $0.overlaid(by: $1) })
    }

    // MARK: - Merging

    /// Repeats on the copy in iCloud what was changed on this device since the last sync. Where both changed the same value,
    /// this device wins; in sets and lists each element counts by itself, so nothing that another device added is lost.
    /// - Parameter seen: This device's settings right after the last sync.
    func rebased(from seen: SyncedValue?, onto cloud: SyncedValue) -> SyncedValue {
        if self == seen || self == cloud { return cloud }
        if cloud == seen { return self }
        switch (self, cloud) {
        case (.object(let own), .object(let theirs)):
            return .object(own.reduce(into: theirs) { result, field in
                guard let their = theirs[field.key] else { return result[field.key] = field.value }
                // This version did not have the field before, so nobody changed it here.
                guard let old = seen?[field.key] else { return }
                result[field.key] = field.value.rebased(from: old, onto: their)
            })
        case (.array(let own), .array(let theirs)):
            let old = if case .array(let elements)? = seen { elements } else { [SyncedValue]() }
            return .array(Self.rebase(own, from: old, onto: theirs))
        default:
            return self
        }
    }

    /// An element with an ID, such as an own list, is the same one after a change of its other fields.
    private var identity: SyncedValue { self["id"] ?? self }

    private static func rebase(_ own: [SyncedValue], from old: [SyncedValue], onto cloud: [SyncedValue]) -> [SyncedValue] {
        func byIdentity(_ elements: [SyncedValue]) -> [SyncedValue: SyncedValue] {
            Dictionary(elements.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        }
        let mine = byIdentity(own), before = byIdentity(old), theirs = byIdentity(cloud)
        let kept = cloud.compactMap { element -> SyncedValue? in
            guard let old = before[element.identity] else { return element } // Added by another device.
            return mine[element.identity]?.rebased(from: old, onto: element) // `nil` if it was removed here.
        }
        return kept + own.filter { before[$0.identity] == nil && theirs[$0.identity] == nil }
    }

    /// The same for the user's own rules, which are a text: each line is a rule.
    static func rebaseLines(_ own: String, from old: String, onto cloud: String) -> String {
        if own == old || own == cloud { return cloud }
        if cloud == old { return own }
        func lines(_ text: String) -> [String] { text.isEmpty ? [] : text.components(separatedBy: "\n") }
        var result = lines(cloud)
        var added: [String] = []
        for change in lines(own).difference(from: lines(old)) {
            switch change {
            case .insert(_, let line, _): added.append(line)
            case .remove(_, let line, _): if let index = result.firstIndex(of: line) { result.remove(at: index) }
            }
        }
        // `!#if` and `!#endif` say something only around other lines, and may well occur more than once.
        let known = Set(result)
        let isNew = { (line: String) in !line.isEmpty && !line.hasPrefix("!#") && !known.contains(line) }
        guard added.contains(where: isNew) else { return result.joined(separator: "\n") }
        return (result + added.filter { isNew($0) || $0.hasPrefix("!#") }).joined(separator: "\n")
    }
}
