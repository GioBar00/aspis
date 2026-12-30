// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A copy of the built-in lists' scriptlet rules that ships inside the Safari web extension.
///
/// Scriptlets must run before a page's own scripts, and only content scripts registered ahead of time
/// (`scripting.registerContentScripts`, `runAt: "document_start"`) do. Those scripts are files in the
/// extension bundle, so the rules they carry are fixed when the app is built, as in uBlock Origin Lite.
///
/// At run time the extension compares this copy with the rules the app compiled from the lists the
/// user has now (`WebExtensionRuleBundle`). A host keeps its document_start registration only while
/// every rule the copy holds for it is still in the current rules, so a rule a list removed, a list the
/// user turned off, or a paused site stops at once. Rules newer than the copy still run, but later,
/// through `scripting.executeScript`. `scripts/refresh-scriptlet-snapshot.sh` refreshes the copy
/// before each release. Rules for an entity (`google.*`) always run late: no match pattern can express one.
///
/// The copy is split into shards so a page parses only a small table:
/// - `index.json`: every host key, its shard, its group and its invocations. Only the service worker reads it.
/// - `shard-NN.js`: the table of the keys in that shard. It is registered after `page-scriptlets.js`, whose
///   function it runs.
///
/// Keys that can apply to the same page (one is a parent domain of the other) are in one group and so
/// in one shard. The extension registers or drops whole groups; that keeps a shard script, which applies
/// every key in its table that matches the page, from running keys the extension dropped.
public struct ScriptletSnapshot: Equatable, Sendable {
    public static let formatVersion = 1
    public static let defaultShardCount = 16

    public struct SourceList: Codable, Equatable, Sendable {
        public let id: String
        public let version: String

        public init(id: String, version: String) {
            self.id = id
            self.version = version
        }
    }

    /// One scriptlet call: `[name, args, excludedDomains]` on disk.
    public struct Invocation: Codable, Equatable, Hashable, Sendable {
        public let name: String
        public let args: [String]
        public let excludedDomains: [String]?

        public init(name: String, args: [String], excludedDomains: [String]?) {
            self.name = name
            self.args = args
            self.excludedDomains = excludedDomains
        }

        public init(_ compiled: CompiledScriptletInvocation) {
            self.init(name: compiled.name, args: compiled.args, excludedDomains: compiled.excludedDomains)
        }

        public init(from decoder: any Decoder) throws {
            var container = try decoder.unkeyedContainer()
            name = try container.decode(String.self)
            args = try container.decode([String].self)
            excludedDomains = try container.decodeIfPresent([String].self)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.unkeyedContainer()
            try container.encode(name)
            try container.encode(args)
            if let excludedDomains {
                try container.encode(excludedDomains)
            } else {
                try container.encodeNil()
            }
        }
    }

    /// `[shard, group, invocationIndex...]` on disk.
    public struct KeyEntry: Codable, Equatable, Sendable {
        public let shard: Int
        public let group: Int
        public let invocations: [Int]

        public init(shard: Int, group: Int, invocations: [Int]) {
            self.shard = shard
            self.group = group
            self.invocations = invocations
        }

        public init(from decoder: any Decoder) throws {
            var container = try decoder.unkeyedContainer()
            shard = try container.decode(Int.self)
            group = try container.decode(Int.self)
            var ids: [Int] = []
            while !container.isAtEnd { ids.append(try container.decode(Int.self)) }
            invocations = ids
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.unkeyedContainer()
            try container.encode(shard)
            try container.encode(group)
            for id in invocations { try container.encode(id) }
        }
    }

    public let generatedAt: String
    public let lists: [SourceList]
    public let shardCount: Int
    public let groupCount: Int
    public let invocations: [Invocation]
    public let keys: [String: KeyEntry]

    // MARK: Building

    /// Builds the snapshot from bundles compiled from the same lists for each platform the extension runs
    /// on. A host keeps only the invocations every bundle has, so the copy never runs a rule that the
    /// app, on that platform, would not compile.
    /// - Parameter optional: The same for each list that is off by default, by itself. It adds only hosts that have nothing to do with
    ///   those already there: without the list they would lose a rule, and with it their whole group would run late.
    public static func build(
        from bundles: [WebExtensionRuleBundle],
        optional: [[WebExtensionRuleBundle]] = [],
        lists: [SourceList],
        generatedAt: String,
        shardCount: Int = defaultShardCount
    ) -> ScriptletSnapshot {
        precondition(!bundles.isEmpty && shardCount > 0)

        var perKey = sharedInvocations(of: bundles)
        for bundles in optional {
            let parents = Set(perKey.keys.flatMap(WebExtensionRuleBundle.domainSuffixes))
            let new = sharedInvocations(of: bundles).filter { key, _ in
                !parents.contains(key) && WebExtensionRuleBundle.domainSuffixes(of: key).allSatisfy { perKey[$0] == nil }
            }
            perKey.merge(new) { own, _ in own }
        }

        // Groups: keys joined when one is a parent domain of the other.
        let sortedKeys = perKey.keys.sorted()
        var parent = Dictionary(uniqueKeysWithValues: sortedKeys.map { ($0, $0) })
        func root(_ key: String) -> String {
            var current = key
            while let next = parent[current], next != current { current = next }
            var walker = key
            while let next = parent[walker], next != current { parent[walker] = current; walker = next }
            return current
        }
        for key in sortedKeys {
            for suffix in WebExtensionRuleBundle.domainSuffixes(of: key).dropFirst() where perKey[suffix] != nil {
                let a = root(key), b = root(suffix)
                guard a != b else { continue }
                // The group is named after its shortest key, so names stay stable as keys come and go.
                if (b.count, b) < (a.count, a) { parent[a] = b } else { parent[b] = a }
            }
        }
        let groupNames = Set(sortedKeys.map(root)).sorted()
        let groupIndex = Dictionary(uniqueKeysWithValues: groupNames.enumerated().map { ($1, $0) })

        var invocationIndex: [Invocation: Int] = [:]
        var invocations: [Invocation] = []
        var keys: [String: KeyEntry] = [:]
        for key in sortedKeys {
            let name = root(key)
            let ids = perKey[key, default: []].map { invocation -> Int in
                if let existing = invocationIndex[invocation] { return existing }
                invocations.append(invocation)
                invocationIndex[invocation] = invocations.count - 1
                return invocations.count - 1
            }
            keys[key] = KeyEntry(
                shard: Int(fnv1a(name) % UInt32(shardCount)),
                group: groupIndex[name] ?? 0,
                invocations: ids
            )
        }

        return ScriptletSnapshot(
            generatedAt: generatedAt,
            lists: lists,
            shardCount: shardCount,
            groupCount: groupNames.count,
            invocations: invocations,
            keys: keys
        )
    }

    /// What every one of these bundles has, by host.
    private static func sharedInvocations(of bundles: [WebExtensionRuleBundle]) -> [String: [Invocation]] {
        var perKey: [String: [Invocation]] = [:]
        for (key, compiled) in bundles[0].scriptletsByDomain where isRegistrableHostKey(key) {
            // Shards know only domains, so rules that exclude an entity run late instead.
            var shared = compiled.map(Invocation.init).filter { !($0.excludedDomains ?? []).contains { $0.hasSuffix(".*") } }
            for other in bundles.dropFirst() {
                let present = Set((other.scriptletsByDomain[key] ?? []).map(Invocation.init))
                shared.removeAll { !present.contains($0) }
            }
            var seen: Set<Invocation> = []
            shared.removeAll { !seen.insert($0).inserted }
            if !shared.isEmpty { perKey[key] = shared }
        }
        return perKey
    }

    /// Whether `key` can be written as a `*://*.key/*` match pattern: lowercase ASCII labels, at least
    /// two of them, and not an IPv4 address.
    public static func isRegistrableHostKey(_ key: String) -> Bool {
        let labels = key.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, key.utf8.count <= 253 else { return false }
        for label in labels {
            guard !label.isEmpty, label.utf8.count <= 63, label.first != "-", label.last != "-" else { return false }
            guard label.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" })
            else { return false }
        }
        return !labels.last!.allSatisfy(\.isNumber)
    }

    private static func fnv1a(_ text: String) -> UInt32 {
        var hash: UInt32 = 0x811C_9DC5
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x0100_0193
        }
        return hash
    }

    // MARK: Files

    public enum SnapshotError: Error, Equatable {
        case invalidIndex
    }

    public func indexJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(IndexFile(
            formatVersion: Self.formatVersion,
            generatedAt: generatedAt,
            lists: lists,
            shardCount: shardCount,
            groupCount: groupCount,
            invocations: invocations,
            keys: keys
        ))
    }

    public static func decode(indexJSON data: Data) throws -> ScriptletSnapshot {
        let file = try JSONDecoder().decode(IndexFile.self, from: data)
        guard file.formatVersion == formatVersion else { throw SnapshotError.invalidIndex }
        return ScriptletSnapshot(
            generatedAt: file.generatedAt,
            lists: file.lists,
            shardCount: file.shardCount,
            groupCount: file.groupCount,
            invocations: file.invocations,
            keys: file.keys
        )
    }

    public static func shardFileName(_ shard: Int) -> String {
        String(format: "shard-%02d.js", shard)
    }

    /// The content script for one shard: its table and the lookup of the page's host.
    public func renderShard(_ shard: Int) throws -> String {
        let shardKeys = keys.filter { $0.value.shard == shard }.keys.sorted()
        var localIndex: [Int: Int] = [:]
        var localInvocations: [Invocation] = []
        var table: [String: [Int]] = [:]
        for key in shardKeys {
            table[key] = keys[key]!.invocations.map { id in
                if let local = localIndex[id] { return local }
                localInvocations.append(invocations[id])
                localIndex[id] = localInvocations.count - 1
                return localInvocations.count - 1
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let invocationsJSON = String(decoding: try encoder.encode(localInvocations), as: UTF8.self)
        let tableJSON = String(decoding: try encoder.encode(table), as: UTF8.self)
        // Only fixed text, numbers and JSONEncoder output go into the JavaScript: list headers and
        // other downloaded text stay in index.json.
        return """
        /* Aspis — generated by scripts/refresh-scriptlet-snapshot.sh. Do not edit.
         * Scriptlet rules of the default lists (versions in index.json).
         * Shard \(shard) of \(shardCount): \(shardKeys.count) hosts. The service worker registers it for the
         * hosts whose rules still match the lists the user has (see ScriptletSnapshot.swift).
         */
        (() => {
          "use strict";
          const executeScriptlets = globalThis.__aspisExecuteScriptlets;
          delete globalThis.__aspisExecuteScriptlets;
          if (!executeScriptlets) return;
          const INVOCATIONS = \(invocationsJSON);
          const KEYS = \(tableJSON);
          // A host written with a trailing dot gets its rules from the service worker instead.
          const host = String(location.hostname || "").toLowerCase();
          if (!host || host.endsWith(".")) return;
          const labels = host.split(".");
          const chosen = [];
          const seen = new Set();
          for (let i = 0; i < labels.length - 1; i++) {
            const ids = KEYS[labels.slice(i).join(".")];
            if (!ids) continue;
            for (const id of ids) {
              if (seen.has(id)) continue;
              seen.add(id);
              const [name, args, excluded] = INVOCATIONS[id];
              if (excluded && excluded.some((d) => host === d || host.endsWith("." + d))) continue;
              chosen.push({ name, args });
            }
          }
          if (chosen.length > 0) executeScriptlets(chosen);
        })();

        """
    }

    private struct IndexFile: Codable {
        let formatVersion: Int
        let generatedAt: String
        let lists: [SourceList]
        let shardCount: Int
        let groupCount: Int
        let invocations: [Invocation]
        let keys: [String: KeyEntry]
    }
}
