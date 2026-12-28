// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

// All in the page "Advanced".

struct WebExtensionSection: View {
    @State private var model: AdvancedSettingsViewModel

    init(services: AppServices) { _model = State(initialValue: AdvancedSettingsViewModel(services)) }

    var body: some View {
        Section {
            Toggle(isOn: $model[extra: \.enableScriptlets]) {
                Text(.rulesScriptlets)
                Text(.extraHelp)
            }
            Toggle(isOn: $model[extra: \.enableStandIns]) {
                Text(.extraStandins)
                Text(.extraStandinsHelp)
            }
            Toggle(isOn: $model[extra: \.enableHTMLFilters]) {
                Text(.extraHtml)
                Text(.extraHtmlHelp)
            }
            Toggle(isOn: $model[extra: \.enablePagePolicies]) {
                Text(.extraPolicies)
                Text(.extraPoliciesHelp)
            }
            Toggle(isOn: $model[extra: \.enableProceduralCosmetics]) {
                Text(.extraProcedural)
                Text(.extraProceduralHelp)
            }
            Toggle(isOn: $model[extra: \.enableBannerClicks]) {
                Text(.extraClicks)
                Text(.extraClicksHelp)
            }
            Toggle(.extraTracking, isOn: $model[extra: \.enableTrackingParamStripping])
            Toggle(isOn: $model[extra: \.skipsTrackingPages]) {
                Text(.extraSkips)
                Text(.extraSkipsHelp)
            }
            Toggle(.extraBadge, isOn: $model[extra: \.showBadgeCounts])
        } header: {
            Text(.commonExtra)
        }
    }
}

struct RuleHelperSettingsSections: View {
    @State private var model: AdvancedSettingsViewModel

    init(services: AppServices) { _model = State(initialValue: AdvancedSettingsViewModel(services)) }

    var body: some View {
        Section {
            Toggle(.helperTitle, isOn: $model[helper: \.isEnabled])
            Group {
                Toggle(.helperAppleIntelligence, isOn: $model[helper: \.preferFoundationModels])
                Toggle(.helperPatterns, isOn: $model[helper: \.allowHeuristicFallback])
                Toggle(.helperScan, isOn: $model[helper: \.allowWebExtensionPageScan])
            }
            .disabled(!model[helper: \.isEnabled])
        } footer: {
            Text(.helperHelp)
        }
        Section(.aiTitle) {
            LabeledContent(.aiStatus) {
                Text(model.appleIntelligence.isReady ? .aiReady : .aiUnavailable)
            }
            Text(model.appleIntelligence.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

struct DiagnosticsSections: View {
    @State private var model: AdvancedSettingsViewModel

    init(services: AppServices) { _model = State(initialValue: AdvancedSettingsViewModel(services)) }

    var body: some View {
        Section {
            LabeledContent(.aboutVersion, value: model.version)
            LabeledContent(.aboutEdition, value: model.edition)
            LabeledContent(.aboutAppGroup, value: model.appGroup)
            if model.isUnsigned {
                Notice(.aboutUnsigned)
            }
            Button(.aboutCopy, systemImage: "doc.on.doc", action: model.copyDetails)
        } header: {
            Text(.commonAspis)
        } footer: {
            Text(.aboutCopyHelp)
        }
        Section(.aboutBuild) {
            if let report = model.report {
                LabeledContent(.aboutBuildDate, value: report.compiledAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent(.rulesSafari, value: report.totalNativeRules.formatted())
                ForEach(report.slots, id: \.slot) { slot in
                    LabeledContent(slot.slot.title) {
                        Text(verbatim: "\(String(localized: .rulesCount(slot.ruleCount))) · \(slot.byteCount.formatted(.byteCount(style: .file)))")
                    }
                }
                LabeledContent(.rulesScriptlets, value: report.activeScriptletRules.formatted())
                LabeledContent(.rulesProcedural, value: report.activeProceduralRules.formatted())
                LabeledContent(.rulesParameters, value: report.dnrRemoveParamRules.formatted())
                LabeledContent(.rulesDns, value: report.dnsDomainsExtracted.formatted())
                LabeledContent(.rulesCancelled, value: report.badFilterCancellations.formatted())
            } else {
                Text(.aboutBuildNever)
            }
        }
    }
}
