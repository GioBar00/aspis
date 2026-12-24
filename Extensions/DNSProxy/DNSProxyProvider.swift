// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisTunnelRuntime
import Foundation
import Network
@preconcurrency import NetworkExtension

final class DNSProxyProvider: NEDNSProxyProvider, @unchecked Sendable {
    private let engine = AspisDNSProxyEngine()
    private var updates: [Task<Void, Never>] = []
    private var settingsObservation: NSKeyValueObservation?

    private final class CompletionBox<Value>: @unchecked Sendable {
        let handler: (Value) -> Void
        init(_ handler: @escaping (Value) -> Void) { self.handler = handler }
    }

    override func startProxy(
        options: [String: Any]? = nil,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let box = CompletionBox(completionHandler)
        let initialConfig = Self.config(from: options)
        // Observed before the first flow arrives, and again whenever a VPN comes or goes.
        let (settings, sink) = AsyncStream.makeStream(of: [NEDNSSettings].self, bufferingPolicy: .bufferingNewest(1))
        settingsObservation = observe(\.systemDNSSettings, options: [.initial, .new]) { provider, _ in
            sink.yield(provider.systemDNSSettings ?? [])
        }
        // One loop each, so that changes take effect in the order they happened.
        updates = [
            Task { [engine] in
                for await current in settings { await engine.updateSystemDNSSettings(current) }
            },
            Task { [engine] in
                for await path in NWPathMonitor() { await engine.handlePathUpdate(path) }
            }
        ]
        Task {
            await engine.start(initialConfig: initialConfig)
            box.handler(nil)
        }
    }

    /// The app's settings from the proxy configuration, which the system passes on as `VendorData`.
    private static func config(from options: [String: Any]?) -> DNSTunnelConfigSlice? {
        let values = options?["VendorData"] as? [String: Any] ?? options
        guard let data = values?[AspisDNSProxyConfigKey.settingsJSON] as? Data,
              let settings = try? JSONDecoder().decode(DNSShieldSettings.self, from: data)
        else { return nil }
        return DNSTunnelConfigSlice(
            allowlistedDomains: values?[AspisDNSProxyConfigKey.allowlistDomains] as? [String] ?? [],
            dnsShieldSettings: settings
        )
    }

    override func stopProxy(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        updates.forEach { $0.cancel() }
        updates = []
        settingsObservation = nil
        let box = CompletionBox(completionHandler)
        Task {
            await engine.stop()
            box.handler(())
        }
    }

    override func wake() {
        Task {
            await engine.handleWake()
        }
    }

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        engine.handleNewFlow(flow)
    }
}
