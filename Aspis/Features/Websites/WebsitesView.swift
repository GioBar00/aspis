// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The websites Aspis is paused on.
struct WebsitesView: View {
    let services: AppServices
    @State private var model: WebsitesViewModel

    init(services: AppServices) {
        self.services = services
        _model = State(initialValue: WebsitesViewModel(services))
    }

    var body: some View {
        Form {
            Section {
                DomainField(prompt: "example.com", actions: [(.websitesPause, { await model.pause($0) })])
            } header: {
                Text(.websitesPauseTitle)
            } footer: {
                Text(.websitesPauseHelp)
            }

            if model.isAdvanced {
                Section {
                    NavigationLink {
                        BreakageAdvisorView(services: services)
                    } label: {
                        Label(.breakageTitle, systemImage: "wrench.and.screwdriver").labelStyle(.themed)
                    }
                } footer: {
                    Text(.breakageAbout)
                }
            }

            Section {
                ForEach(model.paused, id: \.self) { domain in
                    LabeledContent {
                        Button(.websitesResume) { model.resume(domain) }
                        .buttonStyle(.row)
                        .accessibilityLabel(.websitesResumeLabel(domain))
                    } label: {
                        Label(domain, systemImage: "pause.circle").labelStyle(.themed)
                    }
                }
                if model.paused.isEmpty {
                    Text(.websitesNone)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(.websitesPaused)
            } footer: {
                if model.isDNSShieldOn {
                    Text(.websitesDnsNote)
                }
            }

            if !model.hiddenParts.isEmpty {
                Section {
                    ForEach(model.hiddenParts) { part in
                        DetailRow(title: Text(part.website), detail: model.isAdvanced ? Text(part.selector).monospaced() : Text(.websitesHiddenPart(model.number(of: part))), systemImage: "eye.slash") {
                            Button(.websitesShowAgain) { model.showAgain(part) }
                                .buttonStyle(.row)
                        }
                        .lineLimit(2)
                    }
                } header: {
                    Text(.websitesHidden)
                } footer: {
                    Text(.websitesHiddenHelp)
                }
            }
        }
        .navigationTitle(.tabWebsites)
        #if os(macOS)
        .toolbar { SettingsToolbarButton() }
        #endif
    }
}
