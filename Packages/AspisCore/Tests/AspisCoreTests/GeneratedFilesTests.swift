// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import AspisPageScriptlets
import Foundation
import Testing

/// What `scripts/refresh-scriptlet-snapshot.sh` writes into the web extension.
@Suite("Generated files of Aspis: Extra")
struct GeneratedFilesTests {
    private static let webExtension = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("WebExtension", isDirectory: true)

    @Test("The scriptlets are those of the engine that Aspis uses")
    func scriptletsAreCurrent() throws {
        let committed = try Data(contentsOf: Self.webExtension.appendingPathComponent(PageScriptlets.fileName))
        #expect(try committed == PageScriptlets.source(), "Run scripts/refresh-scriptlet-snapshot.sh --render-only")
    }

    @Test("The committed shard files match the committed index")
    func committedShardsAreCurrent() throws {
        let snapshotDir = Self.webExtension.appendingPathComponent("snapshot", isDirectory: true)
        let snapshot = try ScriptletSnapshot.decode(indexJSON: Data(contentsOf: snapshotDir.appendingPathComponent("index.json")))
        #expect(snapshot.keys.count > 10_000)
        #expect(snapshot.keys["www.youtube.com"] != nil)
        for shard in 0..<snapshot.shardCount {
            let committed = try String(
                contentsOf: snapshotDir.appendingPathComponent(ScriptletSnapshot.shardFileName(shard)), encoding: .utf8
            )
            #expect(
                committed == (try snapshot.renderShard(shard)),
                "Shard \(shard) is stale: run scripts/refresh-scriptlet-snapshot.sh --render-only"
            )
        }
    }
}
