// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import Foundation
import Synchronization
@preconcurrency import SystemExtensions

/// One request to macOS about our system extension, and its answer. The delegate it needs hears back on the main queue.
final class SystemExtensionActivationBridge: NSObject, OSSystemExtensionRequestDelegate, Sendable {
    enum Outcome: Sendable {
        case completed
        case willCompleteAfterReboot
        case needsUserApproval
        case failed(String)
        case installed(versions: [String])
    }

    private let waiting = Mutex<CheckedContinuation<Outcome, Never>?>(nil)

    func activate(bundleIdentifier: String) async -> Outcome {
        await submit(.activationRequest(forExtensionWithIdentifier: bundleIdentifier, queue: .main))
    }

    /// Build numbers of the copies of the extension that are switched on. `nil` if macOS does not say.
    func enabledVersions(bundleIdentifier: String) async -> [String]? {
        let outcome = await submit(.propertiesRequest(forExtensionWithIdentifier: bundleIdentifier, queue: .main))
        guard case .installed(let versions) = outcome else { return nil }
        return versions
    }

    private func submit(_ request: OSSystemExtensionRequest) async -> Outcome {
        await withCheckedContinuation { continuation in
            waiting.withLock { $0 = continuation }
            request.delegate = self
            OSSystemExtensionManager.shared.submitRequest(request)
        }
    }

    func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        finish(with: .installed(versions: properties.filter(\.isEnabled).map(\.bundleVersion)))
    }

    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        finish(with: .needsUserApproval)
    }

    func request(
        _ request: OSSystemExtensionRequest,
        didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        switch result {
        case .completed:
            finish(with: .completed)
        case .willCompleteAfterReboot:
            finish(with: .willCompleteAfterReboot)
        @unknown default:
            finish(with: .completed)
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: any Error) {
        finish(with: .failed(error.localizedDescription))
    }

    private func finish(with outcome: Outcome) {
        waiting.withLock { $0.take() }?.resume(returning: outcome)
    }
}
#endif
