// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation
import UserNotifications

/// The only notification of Aspis: Safari switched something off that was on, so ads come back and nobody would know why.
/// Off until someone turns it on, and only once each time it happens.
@Observable
@MainActor
final class ProtectionNoticeService {
    private(set) var isOn: Bool {
        didSet {
            memory.set(isOn, forKey: Self.onKey)
            if isOn != oldValue { didSwitch() }
        }
    }
    @ObservationIgnored var didSwitch: @MainActor () -> Void = {}
    private static let onKey = "aspis.tellsWhenProtectionStops"
    private static let toldKey = "aspis.toldThatProtectionStopped"

    @ObservationIgnored private let safari: SafariService
    @ObservationIgnored private let settings: LiveSettings
    @ObservationIgnored private let notifier: any Notifying
    @ObservationIgnored private let memory: UserDefaults
    /// Right after an update of Aspis, Safari may say "off" for a moment.
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private var looking: Task<Void, Never>?

    init(safari: SafariService, settings: LiveSettings, notifier: any Notifying, memory: UserDefaults, patience: Duration = .seconds(5)) {
        self.safari = safari
        self.settings = settings
        self.notifier = notifier
        self.memory = memory
        self.patience = patience
        isOn = memory.bool(forKey: Self.onKey)
    }

    /// The system asks for permission the first time. Without it, the switch goes back.
    func setOn(_ isOn: Bool) {
        self.isOn = isOn
        guard isOn else { return notifier.remove() }
        Task {
            guard await !notifier.requestPermission() else { return }
            self.isOn = false
            settings.messages[.status] = String(localized: .noticeDenied)
        }
    }

    /// After each time Safari was asked. The system shows no notification while Aspis is in front, where the main page says it.
    func look() {
        guard looking == nil else { return }
        guard !safari.switchesGoneOff.isEmpty else {
            if memory.bool(forKey: Self.toldKey) {
                memory.set(false, forKey: Self.toldKey)
                notifier.remove()
            }
            return
        }
        guard isOn, !memory.bool(forKey: Self.toldKey) else { return }
        looking = Task {
            await lookAgain()
            looking = nil
        }
    }

    /// For the background, where the system stops Aspis as soon as it says that it is done.
    func finish() async { await looking?.value }

    private func lookAgain() async {
        try? await Task.sleep(for: patience)
        _ = await safari.monitor.check()
        guard !safari.switchesGoneOff.isEmpty else { return }
        memory.set(true, forKey: Self.toldKey)
        await notifier.show(title: String(localized: .noticeTitle), text: String(localized: .noticeText))
    }
}

@MainActor
protocol Notifying {
    func requestPermission() async -> Bool
    func show(title: String, text: String) async
    func remove()
}

/// The system's notifications. A click leads to the main page.
final class SystemNotifier: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private static let id = "protection-stopped"

    /// Before the app has finished launching, or the click that opened it gets lost.
    func listenForClicks() { UNUserNotificationCenter.current().delegate = self }

    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func show(title: String, text: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.id, content: content, trigger: nil))
    }

    func remove() { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.id]) }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { AppNavigation.shared.showHome() }
    }
}
