// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisTunnelRuntime
import Foundation
import Network
@preconcurrency import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {
    private let engine = AspisPacketTunnelEngine()
    private var pathUpdates: Task<Void, Never>?

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let settings = AspisPacketTunnelEngine.makeNetworkSettings()
        nonisolated(unsafe) let completionHandler = completionHandler // Called once, from the task below.
        Task {
            await engine.prepare()
            do {
                try await setTunnelNetworkSettings(settings)
            } catch {
                completionHandler(error)
                return
            }
            // One loop, so that changes take effect in the order they happened.
            pathUpdates = Task { [engine] in
                for await path in NWPathMonitor() { await engine.handlePathUpdate(path) }
            }
            engine.startPacketLoop(packetFlow: packetFlow)
            completionHandler(nil)
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        pathUpdates?.cancel()
        pathUpdates = nil
        nonisolated(unsafe) let completionHandler = completionHandler
        Task {
            await engine.stop()
            completionHandler()
        }
    }

    override func wake() {
        Task {
            await engine.handleWake()
        }
    }

    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        nonisolated(unsafe) let completionHandler = completionHandler
        Task {
            let reply = await engine.handleAppMessage(messageData)
            completionHandler?(reply)
        }
    }
}
