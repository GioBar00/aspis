// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import StoreKit

/// Everything outside the app that its services talk to: the disk, the network, Safari and the system. `AppServices` gets it
/// once, so that a simulated device can take its place.
struct AppDependencies {
    var store: AspisStore
    /// Small things the app remembers that are no settings.
    var memory: UserDefaults
    var http: any HTTPFetching
    var safari: any SafariBlockerCoordinating
    var dnsTunnel: any DNSTunnelCoordinating
    var loginItem: any LoginItemCoordinating
    var isOtherVPNOn: @Sendable () -> Bool
    var dnsServiceAnswers: @Sendable (DNSUpstreamEndpoint) async -> Bool
    var cloud: any SettingsCloud
    var notifier: any Notifying
    /// The domains the network gives its devices.
    var networkDomains: @Sendable () -> [String]
    /// Nil if this build does not know where its new versions come from.
    var newVersions: (any NewVersionSource)?

    @MainActor static var live: AppDependencies {
        let store = AspisStore()
        return AppDependencies(
            store: store,
            memory: .standard,
            http: EphemeralHTTPSClient(),
            safari: SafariServicesBlockerCoordinator(store: store),
            dnsTunnel: LiveDNSTunnelCoordinator(store: store),
            loginItem: LiveLoginItemCoordinator(),
            isOtherVPNOn: { OtherVPN.isOn() },
            dnsServiceAnswers: { await DNSUpstreamProbe.answers($0) },
            cloud: CloudKitSettingsCloud(),
            notifier: SystemNotifier(),
            networkDomains: { NetworkDNS.searchDomains() },
            newVersions: newVersionSource
        )
    }

    /// The App Store for the version from there, and otherwise the address this copy came with. A build of one's own has none.
    @MainActor private static var newVersionSource: (any NewVersionSource)? {
        guard BuildFlavor.current == .appStore else {
            #if os(macOS) && ASPIS_PERSONAL
            if let feed = Bundle.main.updateFeed { return SparkleVersions(feed: feed) }
            #endif
            return AddressVersions(http: EphemeralHTTPSClient(), address: Bundle.main.updateAddress)
        }
        return Bundle.main.bundleIdentifier.map {
            AppStoreVersions(http: EphemeralHTTPSClient(), bundleID: $0) {
                // TestFlight and Apple's reviewers have `sandbox`, Xcode has `xcode`.
                try await AppTransaction.shared.payloadValue.environment == .production
            }
        }
    }

    /// Those of the app that runs now.
    @MainActor static var current: AppDependencies {
        #if DEBUG
        if let scenario = Scenario.current { return scenario.dependencies() }
        #endif
        return .live
    }
}
