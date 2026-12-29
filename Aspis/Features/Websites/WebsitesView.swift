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
                DomainField(prompt: "example.com", actions: actions)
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
                if model.hasRedirects {
                    Section {
                        NavigationLink {
                            RedirectsView(services: services)
                        } label: {
                            Label(.redirectsTitle, systemImage: "arrow.triangle.turn.up.right.diamond").labelStyle(.themed)
                        }
                    } footer: {
                        Text(.redirectsAbout)
                    }
                }
            }

            Section {
                ForEach(model.pauses) { pause in
                    DetailRow(title: Text(pause.website), detail: Text(model.duration(of: pause)), systemImage: "pause.circle") {
                        HStack(spacing: Space.l) {
                            Menu {
                                ForEach(PauseLength.allCases, id: \.self) { length in
                                    Button(length.title) { model.setLength(length, of: pause) }
                                }
                            } label: {
                                Image(systemName: "clock")
                            }
                            .menuStyle(.button)
                            .menuIndicator(.hidden)
                            .buttonStyle(.row)
                            .fixedSize()
                            .accessibilityLabel(.websitesPausedLength(pause.website))
                            Button(.websitesResume) { model.resume(pause.website) }
                                .buttonStyle(.row)
                                .accessibilityLabel(.websitesResumeLabel(pause.website))
                        }
                    }
                }
                if model.pauses.isEmpty {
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

            if !model.exceptions.isEmpty {
                Section {
                    ForEach(model.exceptions) { exception in
                        Button { model.chosen = exception.website } label: {
                            DetailRow(
                                title: Text(exception.website), detail: Text(.websitesPartlyOffDetail(model.titles(of: exception))),
                                systemImage: "slider.horizontal.3"
                            ) {
                                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(.websitesPartlyOff)
                } footer: {
                    Text(.websitesPartlyOffHelp)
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
        .pageTitle(.tabWebsites)
        .navigationDestination(item: $model.chosen) { WebsitePartsView(website: $0, model: model) }
        #if os(macOS)
        .toolbar { SettingsToolbarButton() }
        #endif
    }
    private var actions: [(title: LocalizedStringResource, perform: (String) async -> String?)] {
        let pause = (title: LocalizedStringResource.websitesPause, perform: { (text: String) async -> String? in await model.pause(text) })
        guard model.isAdvanced else { return [pause] }
        return [pause, (.websitesChooseParts, { model.chooseParts($0) })]
    }
}

private extension PauseLength {
    var title: LocalizedStringResource {
        switch self {
        case .hour: .pauseLengthHour
        case .untilTomorrow: .pauseLengthTomorrow
        case .always: .pauseLengthAlways
        }
    }
}

/// What Aspis does on one website, with a switch for each part.
private struct WebsitePartsView: View {
    let website: String
    let model: WebsitesViewModel

    var body: some View {
        Form {
            Section {
                ForEach(model.parts(for: website)) { part in
                    Toggle(part.title, isOn: Binding { model.isOn(part, on: website) } set: { model.set(part, isOn: $0, on: website) })
                }
            } footer: {
                Text(.websitesPartsHelp)
            }
        }
        .pageTitle(Text(verbatim: website), isInline: true)
    }
}
