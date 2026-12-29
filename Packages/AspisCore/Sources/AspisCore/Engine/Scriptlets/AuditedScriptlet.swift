// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A scriptlet Aspis: Extra can run. As in uBlock Origin, a filter list only names one and gives it arguments; the code itself is
/// part of the signed extension.
///
/// Each is one entry in the file of its `ScriptletGroup`, and one function in the JavaScript file of the same name.
public struct AuditedScriptlet: Sendable {
    public let name: String
    /// uBlock Origin's short and older names.
    let shortNames: [String]
    /// Whether it can do so much, such as rewriting answers and cookies or clicking, that only the trusted lists may use it
    /// (`WebExtensionCompiler.defaultTrustedListIDs`), never a subscription.
    public let isTrustedOnly: Bool
    /// Whether `page-scriptlets.js` has it. Clicking has a script and a switch of its own (see `ClickRule`).
    public let runsInPage: Bool
    /// How many leading arguments the scriptlet reads, and the names of the `name, value` pairs it knows after them. Any other
    /// argument would be ignored, which can turn a narrow rule into a broad one (an `rmnt` without its `excludes`), so such rules
    /// are unsupported.
    private let positional: Int
    private let extraNames: Set<String>
    /// Words that may stand alone where the pairs begin, as in rules from before uBlock Origin had pairs.
    private let loneOptions: Set<String>
    /// Whether the scriptlet can do what these arguments ask.
    private let accepts: @Sendable (Arguments) -> Bool

    init(
        _ name: String, _ shortNames: String..., isTrustedOnly: Bool = false, runsInPage: Bool = true, positional: Int,
        extraNames: Set<String> = [], loneOptions: Set<String> = [], accepts: @escaping @Sendable (Arguments) -> Bool = { _ in true }
    ) {
        self.name = name
        self.shortNames = shortNames
        self.isTrustedOnly = isTrustedOnly
        self.runsInPage = runsInPage
        self.positional = positional
        self.extraNames = extraNames
        self.loneOptions = loneOptions
        self.accepts = accepts
    }

    /// The arguments of a rule. One that is missing reads as empty, as in uBlock Origin.
    struct Arguments {
        let all: [String]
        /// The values of the `name, value` pairs.
        let extras: [String: String]

        subscript(index: Int) -> String { all.indices.contains(index) ? all[index] : "" }
    }
}

extension AuditedScriptlet: Hashable {
    public static func == (one: Self, other: Self) -> Bool { one.name == other.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

public extension AuditedScriptlet {
    static let all = ScriptletGroup.all.flatMap(\.scriptlets)

    /// The scriptlet with this name, or with one of uBlock Origin's short names such as `aopr`.
    static func resolve(_ rawName: String) -> AuditedScriptlet? {
        var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.hasSuffix(".js") { name.removeLast(3) }
        return byName[name]
    }

    /// What runs for a rule. `nil` if Aspis has no such scriptlet, the list may not use it, or it cannot honour the arguments, which would
    /// make an active rule that does nothing.
    internal static func resolve(_ rule: ScriptletRule, inTrustedList isTrusted: Bool) -> AuditedScriptlet? {
        guard let scriptlet = resolve(rule.name),
              isTrusted || !(scriptlet.isTrustedOnly || rule.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("trusted-")),
              scriptlet.acceptsArguments(rule.arguments)
        else { return nil }
        return scriptlet
    }

    private static let byName = Dictionary(
        uniqueKeysWithValues: all.flatMap { scriptlet in
            ([scriptlet.name] + scriptlet.shortNames).map { ($0.lowercased(), scriptlet) }
        }
    )

    /// Whether the extension can carry out a rule with these arguments. One it cannot is counted as unsupported instead of being
    /// shipped as an active rule that does nothing.
    func acceptsArguments(_ all: [String]) -> Bool {
        guard let extras = extras(in: all) else { return false }
        return accepts(Arguments(all: all, extras: extras))
    }

    /// Nil when what follows the leading arguments is not pairs with names the scriptlet knows. Trailing empty arguments do not
    /// count, as in uBlock Origin, nor do empty ones before the pairs, which AdGuard's lists have.
    private func extras(in all: [String]) -> [String: String]? {
        var rest = Array(all.dropFirst(positional))
        while rest.last == "" { rest.removeLast() }
        rest = Array(rest.drop { $0.isEmpty })
        if rest.count == 1, loneOptions.contains(rest[0]) { return [:] }
        guard rest.count % 2 == 0 else { return nil }
        var pairs: [String: String] = [:]
        for index in stride(from: 0, to: rest.count, by: 2) {
            guard extraNames.contains(rest[index]) else { return nil }
            pairs[rest[index]] = rest[index + 1]
        }
        return pairs
    }
}

/// Scriptlets that do the same kind of work and share helpers. A group knows nothing of the others: to add a scriptlet, add an entry
/// to its group here and the function to the file with the group's name in `Scriptlets/groups`.
public struct ScriptletGroup: Sendable {
    /// Also the name of its JavaScript file.
    public let name: String
    public let scriptlets: [AuditedScriptlet]

    public static let all: [ScriptletGroup] = [
        .properties, .timers, .requests, .json, .media, .content, .methods, .calls, .windows, .storage, .detectors, .standIns, .policies, .clicks
    ]
}

// MARK: Checks more than one group uses

extension String {
    /// Whole numbers uBlock Origin's untrusted scriptlets may write.
    var isSmallInteger: Bool {
        guard range(of: #"^-?\d+$"#, options: .regularExpression) != nil, let value = Int(self) else { return false }
        return abs(value) <= 0x7FFF
    }

    /// A time or count, such as `250`.
    var isWholeNumber: Bool { range(of: #"^\d+$"#, options: .regularExpression) != nil }

    /// The value of JSON text, also of text that is only a number or a word.
    var jsonValue: Any? { try? JSONSerialization.jsonObject(with: Data(utf8), options: .fragmentsAllowed) }

    /// A property such as `Node.prototype.appendChild`.
    var isPropertyPath: Bool { range(of: #"^[\w$]+(\.[\w$]+)*$"#, options: .regularExpression) != nil }
}
