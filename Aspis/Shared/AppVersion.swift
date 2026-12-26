// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation

extension Bundle {
    var version: String { object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    /// Where this copy asks for new versions, if it came with an address for it.
    var updateAddress: String? { object(forInfoDictionaryKey: AddressVersions.infoKey) as? String }
    var build: String { object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
    var versionAndBuild: String { "\(version) (\(build))" }
}
