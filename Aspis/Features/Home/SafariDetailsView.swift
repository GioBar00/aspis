// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Advanced mode: every switch in Safari and the rules behind it.
struct SafariDetailsView: View {
    @State private var model: SafariDetailsViewModel
    @Environment(\.scenePhase) private var scenePhase

    init(services: AppServices) { _model = State(initialValue: SafariDetailsViewModel(services)) }

    var body: some View {
        let report = model.report
        Form {
            Section {
                ForEach(ContentBlockerSlot.allCases) { slot in
                    row(SafariSwitch(slot), detail: Text(.rulesCount(model.ruleCount(of: slot))))
                }
                row(
                    .extra,
                    detail: Text([
                        String(localized: .rulesScriptletsCount(report?.activeScriptletRules ?? 0)),
                        String(localized: .rulesProceduralCount(report?.activeProceduralRules ?? 0)),
                        String(localized: .rulesParametersCount(report?.dnrRemoveParamRules ?? 0)),
                    ].formatted(.list(type: .and, width: .narrow)))
                )
            }
            Section {
                ButtonBar {
                    Button(.safariExtensionSettings, systemImage: "safari") { model.openSafariSettings() }
                }
            }
            Section {
                ButtonBar {
                    Button(.updateDownloadAll, systemImage: "arrow.down.circle") { model.downloadAll() }
                    Button(.updateRebuild, systemImage: "hammer") { model.rebuild() }
                }
            }
        }
        .subpageTitle(.safariSwitches)
        .task(id: scenePhase == .background) {
            if scenePhase != .background { await model.watchSafari() }
        }
    }

    private func row(_ safariSwitch: SafariSwitch, detail: Text) -> some View {
        DetailRow(title: Text(verbatim: safariSwitch.name), detail: detail, image: safariSwitch.image) {
            switch model.state(of: safariSwitch) {
            case .on: state(.commonOn, "checkmark.circle.fill", .good)
            case .off: state(.commonOff, "xmark.circle.fill", .warning)
            case .checking: Text(.safariChecking)
            case .unknown(let reason): Text(.commonUnknown).help(reason ?? "")
            }
        }
    }
}

private func state(_ text: LocalizedStringResource, _ systemImage: String, _ color: Color) -> some View {
    Label { Text(text) } icon: { Image(systemName: systemImage).foregroundStyle(color) }
}

private extension SafariSwitch {
    var image: Image {
        ContentBlockerSlot.allCases.first { SafariSwitch($0) == self }.map { Image(systemName: $0.systemImage) } ?? .aspis
    }
}
