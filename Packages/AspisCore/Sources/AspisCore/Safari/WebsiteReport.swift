// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// A report on GitHub about a website that Aspis breaks. This only fills in the form; the person reads it there and sends it, or not.
/// So it names the website but not the page, whose address can say more about someone.
struct WebsiteReport {
    let website: String
    /// What has to be off there so that the website works.
    let part: String
    /// The version of Aspis, the device and its system.
    let system: String

    /// The names are those of the fields in `.github/ISSUE_TEMPLATE/website.yml`. In English, as the form is.
    var address: URL? {
        var parts = URLComponents(string: PublicLinks.repository + "/issues/new")
        parts?.queryItems = [
            URLQueryItem(name: "template", value: "website.yml"), URLQueryItem(name: "title", value: website),
            URLQueryItem(name: "address", value: "https://\(website)/"),
            URLQueryItem(name: "problem", value: "It works with this part of Aspis off: \(part)\n\nWhat did not work before: "),
            URLQueryItem(name: "system", value: system)
        ]
        return parts?.url
    }

    @MainActor
    static var thisDevice: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        #if canImport(UIKit)
        let device = "\(UIDevice.current.model), \(UIDevice.current.systemName)"
        #else
        let device = "Mac, macOS"
        #endif
        return "\(version), \(device) \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
    }
}
