// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation

/// Everything outside the app that its services talk to: the disk, the network, Safari and the system. `AppServices` gets it
/// once, so that a simulated device can take its place.
struct AppDependencies {
    let store: AspisStore
    /// Small things the app remembers that are no settings.
    let memory: UserDefaults
    let http: any HTTPFetching
    let safari: any SafariBlockerCoordinating
    let dnsTunnel: any DNSTunnelCoordinating
    let loginItem: any LoginItemCoordinating
    let otherVPN: @Sendable () -> OtherVPN?
    let dnsServiceAnswers: @Sendable (DNSUpstreamEndpoint) async -> Bool
    let cloud: any SettingsCloud
    let notifier: any Notifying
    /// The domains the network gives its devices.
    let networkDomains: @Sendable () -> [String]

    @MainActor static var live: AppDependencies {
        let store = AspisStore()
        return AppDependencies(
            store: store,
            memory: .standard,
            http: EphemeralHTTPSClient(),
            safari: SafariServicesBlockerCoordinator(store: store),
            dnsTunnel: LiveDNSTunnelCoordinator(store: store),
            loginItem: LiveLoginItemCoordinator(),
            otherVPN: { .active() },
            dnsServiceAnswers: { await DNSUpstreamProbe.answers($0) },
            cloud: CloudKitSettingsCloud(),
            notifier: SystemNotifier(),
            networkDomains: { NetworkDNS.searchDomains() }
        )
    }

    /// Those of the app that runs now.
    @MainActor static var current: AppDependencies {
        #if DEBUG
        if let scenario = Scenario.current { return scenario.dependencies() }
        #endif
        return .live
    }
}
