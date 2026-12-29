// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// Addresses that open another one. No rule depends on them, so nothing is compiled.
@Observable
@MainActor
final class RedirectsViewModel {
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    var redirects: [OwnRedirect] { services.settings.configuration.redirects }

    var from = ""
    var to = ""
    private(set) var isInvalid = false

    var canAdd: Bool { ![from, to].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    func add() {
        let redirect = OwnRedirect(from: from, to: to)
        isInvalid = redirect == nil
        guard let redirect else { return }
        (from, to) = ("", "")
        change { $0.add(redirect) }
    }

    subscript(isOn redirect: OwnRedirect) -> Bool {
        get { redirect.isOn }
        set {
            var changed = redirect
            changed.isOn = newValue
            change { [changed] in $0.add(changed) }
        }
    }

    func delete(_ redirect: OwnRedirect) { change { $0.redirects.removeAll { $0.id == redirect.id } } }

    private func change(_ change: @escaping @Sendable (inout AspisConfiguration) -> Void) {
        services.settings.set(change) { await self.services.safari.notifyExtra() }
    }
}
