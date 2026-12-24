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

    private final class CompletionBox<Value>: @unchecked Sendable {
        let handler: (Value) -> Void
        init(_ handler: @escaping (Value) -> Void) { self.handler = handler }
    }

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let settings = AspisPacketTunnelEngine.makeNetworkSettings()
        let box = CompletionBox(completionHandler)
        Task {
            await engine.prepare()
            do {
                try await setTunnelNetworkSettings(settings)
            } catch {
                box.handler(error)
                return
            }
            // One loop, so that changes take effect in the order they happened.
            pathUpdates = Task { [engine] in
                for await path in NWPathMonitor() { await engine.handlePathUpdate(path) }
            }
            engine.startPacketLoop(packetFlow: packetFlow)
            box.handler(nil)
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        pathUpdates?.cancel()
        pathUpdates = nil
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

    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        let box = completionHandler.map(CompletionBox.init)
        Task {
            let reply = await engine.handleAppMessage(messageData)
            box?.handler(reply)
        }
    }
}
