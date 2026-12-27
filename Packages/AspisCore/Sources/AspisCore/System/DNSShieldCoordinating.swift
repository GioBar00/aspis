// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Switches the DNS Shield on and off, and asks it how it is doing. `LiveDNSShieldCoordinator` does it, in a module of its own
/// (`AspisShieldControl`), which only the builds with the DNS Shield link: Apple's review may take that code for a VPN even if it never runs.
public protocol DNSShieldCoordinating: Sendable {
    func status() async -> DNSShieldStatus
    func statusUpdates() -> AsyncStream<DNSShieldStatus>
    func start() async throws
    func stop() async
    /// Hands the current rules and settings to a running shield.
    func reloadRulesIfRunning() async
    /// Replaces a running macOS extension that came with another version of the app. Returns whether it had to.
    func updateExtensionIfNeeded() async throws -> Bool
    func fetchLiveSnapshot() async -> DNSShieldSnapshot?
    func clearLiveLog() async
    /// Whether another app would have to make room for the shield: iOS runs only one of its kind at a time.
    func replacesAnother() -> Bool
}

public extension DNSShieldCoordinating {
    func replacesAnother() -> Bool { false }
}

/// For a build without the DNS Shield.
public struct NoDNSShield: DNSShieldCoordinating {
    public init() {}
    public func status() async -> DNSShieldStatus { .notInThisBuild }
    public func statusUpdates() -> AsyncStream<DNSShieldStatus> { AsyncStream { $0.finish() } }
    public func start() async throws { throw DNSShieldError.notInThisBuild }
    public func stop() async {}
    public func reloadRulesIfRunning() async {}
    public func updateExtensionIfNeeded() async throws -> Bool { false }
    public func fetchLiveSnapshot() async -> DNSShieldSnapshot? { nil }
    public func clearLiveLog() async {}
}
