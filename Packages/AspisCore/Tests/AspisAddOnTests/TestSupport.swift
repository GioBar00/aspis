// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation

func makeTempStore() -> AspisStore {
    let folder = FileManager.default.temporaryDirectory.appending(path: "aspis-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    return AspisStore(container: AppGroupContainer(baseURL: folder))
}
