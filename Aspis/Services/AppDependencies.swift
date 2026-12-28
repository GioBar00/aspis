// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
#if ASPIS_DNS_SHIELD
import AspisShieldControl
#endif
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
    var shieldControl: any DNSShieldCoordinating
    var loginItem: any LoginItemCoordinating
    var dnsServiceAnswers: @Sendable (DNSUpstreamEndpoint) async -> Bool
    var cloud: any SettingsCloud
    var notifier: any Notifying
    /// The domains the network gives its devices.
    var networkDomains: @Sendable () -> [String]
    /// The languages of the device, the favourite first.
    var languages: @Sendable () -> [String]
    /// Nil if this build does not know where its new versions come from.
    var newVersions: (any NewVersionSource)?

    @MainActor static var live: AppDependencies {
        let store = AspisStore()
        return AppDependencies(
            store: store,
            memory: .standard,
            http: EphemeralHTTPSClient(),
            safari: SafariServicesBlockerCoordinator(store: store),
            shieldControl: shieldControl(store: store),
            loginItem: LiveLoginItemCoordinator(),
            dnsServiceAnswers: { await DNSUpstreamProbe.answers($0) },
            cloud: CloudKitSettingsCloud(),
            notifier: SystemNotifier(),
            networkDomains: { NetworkDNS.searchDomains() },
            languages: { Locale.preferredLanguages },
            newVersions: newVersionSource
        )
    }

    /// Not only switched off where it is missing: the App Store version for iPhone does not even contain the code.
    private static func shieldControl(store: AspisStore) -> any DNSShieldCoordinating {
        #if ASPIS_DNS_SHIELD
        LiveDNSShieldCoordinator(store: store)
        #else
        NoDNSShield()
        #endif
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
