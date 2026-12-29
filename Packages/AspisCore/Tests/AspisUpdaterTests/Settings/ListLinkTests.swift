// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Testing

@Suite("Links with a filter list")
struct ListLinkTests {
    @Test("The name and address of the list are read, in both ways to write such a link", arguments: [
        ("abp:subscribe?location=https%3A%2F%2Fexample.com%2Flist.txt&title=My%20List", "My List"),
        ("abp://subscribe/?location=https%3A%2F%2Fexample.com%2Flist.txt&title=My%0A%0A%20List", "My List"),
        ("ABP:subscribe?title=&location=https://example.com/list.txt", ""),
        ("abp:subscribe?location=https://example.com/list.txt&title=\(String(repeating: "a", count: 500))", String(repeating: "a", count: 100)),
    ])
    func list(link: String, name: String) throws {
        #expect(try AspisLink.offeredList(in: #require(URL(string: link))) == OfferedList(name: name, address: "https://example.com/list.txt"))
    }

    @Test("Any other link offers nothing", arguments: [
        "abp:subscribe", "abp:subscribe?title=a", "abp:other?location=https://example.com/list.txt", "aspis://subscribe?location=https://example.com/list.txt",
        "abp:subscribe?location=http://example.com/list.txt", "abp:subscribe?location=file:///etc/hosts", "abp:subscribe?location=https://192.168.1.1/list.txt",
        "abp:subscribe?location=https://localhost/list.txt",
    ])
    func nothing(link: String) throws {
        #expect(try AspisLink.offeredList(in: #require(URL(string: link))) == nil)
    }
}
