// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Web pages about Aspis itself that the app links to, as they fit the running build.
public struct PublicLinks: Sendable, Equatable {
    /// In the App Store version, the release with exactly the source it was built from: the GPL owes people that one, and the page
    /// asks for nothing. Its tag has to be public before the version is. Other builds link to the repository.
    public let sourceCode: String
    /// `ASPIS_PRIVACY_POLICY` in `Config/App.xcconfig`. `nil` as long as there is none.
    public let privacyPolicy: String?

    public static let privacyPolicyKey = "AspisPrivacyPolicy"
    /// The front page of the project, in every build. The App Store allows the link, but no word in the app about supporting the project.
    public static let repository = "https://github.com/GioBar00/aspis"

    public static let current = PublicLinks(infoDictionary: Bundle.main.infoDictionary)

    public init(infoDictionary: [String: Any]?) {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String
        if BuildFlavor.from(infoDictionary: infoDictionary) == .appStore, let version {
            sourceCode = "\(Self.repository)/releases/tag/v\(version)"
        } else {
            sourceCode = Self.repository
        }
        let policy = (infoDictionary?[Self.privacyPolicyKey] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        privacyPolicy = policy.hasPrefix("https://") && URL(string: policy) != nil ? policy : nil
    }
}
