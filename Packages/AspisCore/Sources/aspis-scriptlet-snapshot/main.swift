// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

// Refreshes the copy of the default lists' scriptlet rules that ships in the Safari web extension.
// Run it through `scripts/refresh-scriptlet-snapshot.sh` before each release. See ScriptletSnapshot.swift.
//
//   aspis-scriptlet-snapshot --resources <WebExtension> [--lists-dir <dir>] [--render-only]
//
// --lists-dir   read <list id>.txt files from this folder instead of downloading the lists
// --render-only rebuild the shard files from the existing index.json and page-scriptlets.js (no lists needed)

import AspisCore
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

var resourcesPath: String?
var listsDir: String?
var renderOnly = false
var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
    switch argument {
    case "--resources": resourcesPath = arguments.next()
    case "--lists-dir": listsDir = arguments.next()
    case "--render-only": renderOnly = true
    default: fail("unknown argument \(argument)")
    }
}
guard let resourcesPath else { fail("--resources is required") }
let resources = URL(fileURLWithPath: resourcesPath, isDirectory: true)
let snapshotDir = resources.appendingPathComponent("snapshot", isDirectory: true)
let indexURL = snapshotDir.appendingPathComponent("index.json")

func listVersion(_ text: String) -> String {
    for line in text.split(separator: "\n", maxSplits: 40, omittingEmptySubsequences: true).prefix(40) {
        for prefix in ["! Version:", "! Last modified:", "# Last modified:"] where line.hasPrefix(prefix) {
            let version = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            // Downloaded text: keep it plain even though it only goes into JSON.
            return String(version.filter { $0.isASCII && ($0.isLetter || $0.isNumber || " :+.,-".contains($0)) }.prefix(64))
        }
    }
    return "unversioned"
}

func download(_ list: BuiltInFilterList) async -> String? {
    for url in list.urls {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8), !text.isEmpty
        else { continue }
        return text
    }
    return nil
}

let snapshot: ScriptletSnapshot
if renderOnly {
    guard let data = try? Data(contentsOf: indexURL) else { fail("no index at \(indexURL.path)") }
    snapshot = try ScriptletSnapshot.decode(indexJSON: data)
} else {
    guard let starter = BundledStarterLists.webExtensionStarterBaseline() else { fail("starter-extra list missing") }
    var sources: [(BuiltInFilterList, String)] = []
    for list in FilterListCatalog.all where list.defaultEnabled {
        let text: String?
        if let listsDir {
            text = try? String(contentsOfFile: "\(listsDir)/\(list.id).txt", encoding: .utf8)
        } else {
            text = await download(list)
        }
        guard let text else { fail("could not read list \(list.id)") }
        sources.append((list, text))
    }

    // The app parses lists for the platform it runs on, so build for both and keep what they share.
    let bundles = [false, true].map { isMobile -> WebExtensionRuleBundle in
        let parser = FilterParser(environment: .safari(isMobile: isMobile))
        var parsed = [parser.parse(starter, listID: "starter-extra", slot: .custom)]
        parsed += sources.map { parser.parse($0.1, listID: $0.0.id, slot: $0.0.slot) }
        return WebExtensionCompiler().compile(parsedLists: parsed, allowlistedDomains: [])
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withFullDate]
    snapshot = ScriptletSnapshot.build(
        from: bundles,
        lists: sources.map { ScriptletSnapshot.SourceList(id: $0.0.id, version: listVersion($0.1)) },
        generatedAt: formatter.string(from: Date())
    )
    try FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
    try snapshot.indexJSON().write(to: indexURL, options: .atomic)
}

var written: Set<String> = ["index.json"]
for shard in 0..<snapshot.shardCount {
    let name = ScriptletSnapshot.shardFileName(shard)
    try Data(snapshot.renderShard(shard).utf8)
        .write(to: snapshotDir.appendingPathComponent(name), options: .atomic)
    written.insert(name)
}
for stale in (try FileManager.default.contentsOfDirectory(atPath: snapshotDir.path)) where !written.contains(stale) {
    try FileManager.default.removeItem(at: snapshotDir.appendingPathComponent(stale))
}
print("\(snapshot.keys.count) hosts, \(snapshot.invocations.count) invocations, \(snapshot.groupCount) groups, \(snapshot.shardCount) shards")
