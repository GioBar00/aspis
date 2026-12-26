// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A version of the app that can be installed now, and where.
public struct NewVersion: Codable, Equatable, Sendable {
    public let version: String
    /// Only where the same version can come out twice.
    public let build: String?
    public let page: URL

    public init(version: String, build: String? = nil, page: URL) {
        self.version = version
        self.build = build
        self.page = page
    }

    /// Compares number by number, so that 1.10 is newer than 1.9 and 1.3 the same as 1.3.0. The build counts only between two of the same version.
    public func isNewer(than installed: String, build installedBuild: String? = nil) -> Bool {
        switch Self.compare(version, installed) {
        case .orderedDescending: true
        case .orderedAscending: false
        case .orderedSame:
            if let build, let installedBuild { Self.compare(build, installedBuild) == .orderedDescending } else { false }
        }
    }

    private static func compare(_ new: String, _ old: String) -> ComparisonResult {
        let (new, old) = (numbers(of: new), numbers(of: old))
        for index in 0..<max(new.count, old.count) {
            let (a, b) = (index < new.count ? new[index] : 0, index < old.count ? old[index] : 0)
            if a != b { return a > b ? .orderedDescending : .orderedAscending }
        }
        return .orderedSame
    }

    private static func numbers(of version: String) -> [Int] {
        version.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    }
}

/// Where new versions of the app come from.
public protocol NewVersionSource: Sendable {
    /// The newest version that this device can install, or nil if there is none to speak of.
    func newest(now: Date) async throws -> NewVersion?
}

/// Asks Apple which version is in the App Store. The question names the app and nothing else.
public struct AppStoreVersions: NewVersionSource {
    public enum Platform: Sendable {
        case iOS, macOS

        public static var current: Platform {
            #if os(macOS)
            .macOS
            #else
            .iOS
            #endif
        }

        /// The two versions of an app come out separately. Without this, Apple answers with the one for iPhone. `macSoftware` does too.
        fileprivate var entity: String { self == .macOS ? "desktopSoftware" : "software" }
        /// Opens the App Store itself. On the Mac, a usual link would open the browser first.
        fileprivate var scheme: String { self == .macOS ? "macappstore" : "https" }
    }

    /// Most devices install new versions by themselves in this time, and need not be told.
    static let patience: TimeInterval = 3 * 86_400

    private let http: any HTTPFetching
    private let bundleID: String
    private let platform: Platform
    private let system: OperatingSystemVersion
    private let isFromStore: @Sendable () async throws -> Bool

    /// - Parameter isFromStore: Whether this copy came from the App Store. One from TestFlight gets its versions there, and asks nobody.
    public init(
        http: any HTTPFetching, bundleID: String, platform: Platform = .current,
        system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        isFromStore: @escaping @Sendable () async throws -> Bool
    ) {
        self.http = http
        self.bundleID = bundleID
        self.platform = platform
        self.system = system
        self.isFromStore = isFromStore
    }

    public func newest(now: Date = .now) async throws -> NewVersion? {
        guard try await isFromStore() else { return nil }
        var question = URLComponents(string: "https://itunes.apple.com/lookup")!
        question.queryItems = [URLQueryItem(name: "bundleId", value: bundleID), URLQueryItem(name: "entity", value: platform.entity)]
        // Nobody asked for it, so it waits while the device saves data.
        let answer = try await http.fetch(url: question.url!, etag: nil, lastModified: nil, networks: .allButLowData)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let app = try decoder.decode(Answer.self, from: answer.data).results.first(where: { $0.bundleId == bundleID }),
              now.timeIntervalSince(app.currentVersionReleaseDate) >= Self.patience, runs(app.minimumOsVersion),
              let page = URL(string: "\(platform.scheme)://apps.apple.com/app/id\(app.trackId)")
        else { return nil }
        return NewVersion(version: app.version, page: page)
    }

    private func runs(_ minimum: String) -> Bool {
        let installed = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return !NewVersion(version: minimum, page: URL(filePath: "/")).isNewer(than: installed)
    }

    private struct Answer: Decodable {
        struct App: Decodable {
            let bundleId: String
            let trackId: Int
            let version: String
            let minimumOsVersion: String
            let currentVersionReleaseDate: Date
        }

        let results: [App]
    }
}

/// Asks the address that whoever built or signed this copy wrote into its Info.plist (`UpdateAddress`), so that people hear of new versions
/// from where they got it. Without one there is no source, and a copy that someone built for themselves asks nobody.
///
/// The address answers with `{"version": "1.3.0", "build": "31", "page": "https://…"}`, where the build may be missing, or like GitHub's
/// `releases/latest`.
public struct AddressVersions: NewVersionSource {
    public static let infoKey = "UpdateAddress"

    private let http: any HTTPFetching
    private let address: URL

    /// Nil if there is no address, or not a secure one.
    public init?(http: any HTTPFetching, address: String?) {
        guard let address = Self.url(address) else { return nil }
        self.http = http
        self.address = address
    }

    /// The name of the server that would be asked, for people to read. Nil if nobody would be.
    public static func server(of address: String?) -> String? { url(address)?.host() }

    public func newest(now: Date) async throws -> NewVersion? {
        let answer = try await http.fetch(url: address, etag: nil, lastModified: nil, networks: .allButLowData)
        let decoder = JSONDecoder()
        let found = if let release = try? decoder.decode(GitHubRelease.self, from: answer.data) {
            NewVersion(version: String(release.tag_name.trimmingPrefix("v")), page: release.html_url)
        } else {
            try decoder.decode(NewVersion.self, from: answer.data)
        }
        return Self.isSecure(found.page) ? found : nil
    }

    private static func url(_ address: String?) -> URL? { address.flatMap { URL(string: $0) }.flatMap { isSecure($0) ? $0 : nil } }
    private static func isSecure(_ url: URL) -> Bool { url.scheme?.lowercased() == "https" && url.host()?.isEmpty == false }

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let html_url: URL
    }
}
