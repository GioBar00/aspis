// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Testing
@testable import AspisCore

@Suite("Filter lists from a file")
struct FileListTests {
    private func file(_ content: Data, _ name: String = "mine.txt") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "aspis-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try content.write(to: url)
        return url
    }

    @Test("It is called like its title, or like the file")
    func name() throws {
        #expect(FileList(contentsOf: try file(Data("! Title: Quiet Web\n||ads.example^".utf8)))?.name == "Quiet Web")
        #expect(FileList(contentsOf: try file(Data("||ads.example^".utf8), "my list.filters"))?.name == "my list")
    }

    @Test("Refuses what is no list", arguments: [
        Data(), Data("! only a comment".utf8), Data("<!doctype html><p>Page".utf8), Data([0x89, 0x50, 0x4E, 0x47, 0, 1]), Data([0xFF, 0xFE, 0x41]),
    ])
    func refused(content: Data) throws { #expect(FileList(contentsOf: try file(content)) == nil) }

    @Test("Its rules work, a file with the same name replaces it, and it stays on this device")
    func kept() async throws {
        let store = makeTempStore()
        let updater = SmartListUpdater(store: store, catalog: [])
        func add(_ rules: String) async throws {
            let list = try #require(FileList(contentsOf: try file(Data(rules.utf8))))
            let change = try await store.keep(list, as: "Mine", slot: .ads)
            try await store.mutateConfiguration { change(&$0) }
            #expect(try await updater.needsLocalCompile())
            _ = try await updater.compileLocal()
        }
        func blocks(_ name: String) async throws -> Bool {
            try String(contentsOf: await store.compiledSlotURL(for: .ads), encoding: .utf8).contains(name)
        }
        try await add("||first.example^")
        #expect(try await blocks("first"))
        try await add("||second.example^")
        #expect(try await blocks("second"))
        #expect(try await !blocks("first"))

        let config = await store.loadConfiguration()
        #expect(config.customSubscriptions.count == 1)
        #expect(await updater.listsAreMissing() == false) // No server has it.
        try await store.removeLeftovers(catalog: [])
        #expect(await store.loadRawFilterList(listID: config.customSubscriptions[0].listID) == "||second.example^")

        let backup = AspisBackup(from: config)
        #expect(backup.customSubscriptions.isEmpty)
        var after = config
        try AspisStore.changes(of: backup)(&after)
        #expect(after.customSubscriptions == config.customSubscriptions)
    }
}
