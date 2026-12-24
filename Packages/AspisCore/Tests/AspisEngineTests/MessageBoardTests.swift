// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@MainActor
@Suite("Messages at the bottom of the pages")
struct MessageBoardTests {
    private let start = ContinuousClock.now

    @Test("One message of each kind, what went wrong first")
    func order() {
        let board = MessageBoard()
        board[.status] = "Done"
        board[.repair] = "Repaired"
        board[.error] = "Failed"
        #expect(board.messages.map(\.text) == ["Repaired", "Failed", "Done"])
        board[.status] = "Really done"
        #expect(board.messages.map(\.text) == ["Repaired", "Failed", "Really done"])
        board[.error] = nil
        #expect(board[.error] == nil && board.messages.count == 2)
    }

    @Test("The time runs only while a message is on the screen")
    func clock() throws {
        let board = MessageBoard()
        board.write("Done", as: .status, at: start)
        let id = board.messages[0].id
        #expect(board.messages[0].timeLeft(at: start + .seconds(100)) == .seconds(6))

        #expect(board.start(id, at: start) == .seconds(6))
        #expect(board.messages[0].shareLeft(at: start + .seconds(3)) == 0.5)
        board.stop(id, at: start + .seconds(3))
        #expect(!board.messages[0].isRunning)
        #expect(board.messages[0].timeLeft(at: start + .seconds(50)) == .seconds(3))

        // It moves to another window, which shows it before the first has let go.
        #expect(board.start(id, at: start + .seconds(50)) == .seconds(3))
        #expect(board.start(id, at: start + .seconds(51)) == .seconds(2))
        board.stop(id, at: start + .seconds(51))
        #expect(board.messages[0].isRunning)
        #expect(board.messages[0].timeLeft(at: start + .seconds(60)) == .zero)
    }

    @Test("The same text again starts from the beginning, and a longer one stays longer")
    func newMessage() {
        let board = MessageBoard()
        board.write("Failed", as: .error, at: start)
        let first = board.messages[0].id
        _ = board.start(first, at: start)
        board.write("Failed", as: .error, at: start + .seconds(5))
        #expect(board.messages[0].id != first)
        #expect(board.messages[0].timeLeft(at: start + .seconds(20)) == .seconds(12))
        #expect(board.start(first) == nil)
        board.stop(first) // Late: changes nothing.
        #expect(!board.messages[0].isRunning)

        board.write(String(repeating: "a", count: 300), as: .status, at: start)
        #expect(board.messages[1].timeLeft(at: start) == .seconds(22))
    }

    @Test("When the time is over, the message can go; when its page is left, it waits")
    func countDown() async {
        let board = MessageBoard()
        board[.status] = "Done"
        let id = board.messages[0].id
        let leaving = Task { await board.countDown(id) }
        while !board.messages[0].isRunning { await Task.yield() }
        leaving.cancel()
        #expect(await !leaving.value)
        #expect(!board.messages[0].isRunning)
        #expect(await !board.countDown(-1))
    }

    @Test("Old news is forgotten, but not what went wrong")
    func oldNews() {
        let board = MessageBoard()
        board.write("Done", as: .status, at: start)
        board.write("Failed", as: .error, at: start)
        board.forgetOldNews(at: start + .seconds(30))
        #expect(board.messages.count == 2)
        board.forgetOldNews(at: start + .seconds(3600))
        #expect(board.messages.map(\.text) == ["Failed"])
    }
}
