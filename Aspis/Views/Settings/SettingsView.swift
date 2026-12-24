// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
/// On the Mac, `SettingsWindow` shows the same sections.
struct SettingsView: View {
    let services: AppServices
    let navigation: AppNavigation
    @State private var model: SettingsViewModel

    init(services: AppServices, navigation: AppNavigation) {
        self.services = services
        self.navigation = navigation
        _model = State(initialValue: SettingsViewModel(services))
    }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                ThemeSection(model: model)
                Section {
                    if model.hasAddOns {
                        NavigationLink { AddOnsView(services: services) } label: {
                            LabeledContent { Text(verbatim: model.addOnsSummary) } label: { Label(.addOnsTitle, systemImage: "puzzlepiece") }
                        }
                    }
                    NavigationLink { page(.updateTitle) { UpdatesSection(services: services) } } label: {
                        LabeledContent {
                            Text(model.updatesAutomatically ? .settingsAutomatic : .commonOff)
                        } label: { Label(.updateTitle, systemImage: "arrow.triangle.2.circlepath") }
                    }
                    NavigationLink {
                        page(model.backupTitle) {
                            if model.hasSync { SyncSection(services: services) }
                            BackupSection(services: services)
                        }
                    } label: {
                        LabeledContent {
                            if model.hasSync { Text(model.syncsSettings ? .commonOn : .commonOff) }
                        } label: { Label(model.backupTitle, systemImage: model.hasSync ? "icloud" : "externaldrive") }
                    }
                    Toggle(isOn: $model.tellsWhenProtectionStops) { Label(.noticeToggle, systemImage: "bell") }
                    LanguageRow(language: model.language)
                } header: {
                    Text(.settingsGeneral)
                } footer: {
                    // iOS does not always go to the page of the app that asks for it.
                    Text(.settingsLanguageWhereIos)
                }
                AdvancedModeSection(model: model, isPointedAt: navigation.pointsAtAdvancedMode)
                if model.isAdvanced {
                    Section {
                        NavigationLink { page(.commonExtra) { WebExtensionSection(services: services) } } label: {
                            Label { Text(.commonExtra) } icon: { Image.aspis }
                        }
                        NavigationLink { page(.helperTitle) { RuleHelperSettingsSections(services: services) } } label: {
                            Label(.helperTitle, systemImage: "wand.and.stars")
                        }
                        NavigationLink { page(.aboutTitle) { DiagnosticsSections(services: services) } } label: {
                            Label(.aboutTitle, systemImage: "info.circle")
                        }
                    } header: {
                        Text(.advancedTitle)
                    }
                }
                HelpSection(features: services.features)
                Section {} footer: {
                    VStack(spacing: Space.xs) {
                        Text(verbatim: "Aspis \(model.version)").monospacedDigit()
                        if let copyright = model.copyright { Text(verbatim: copyright) }
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .padding(.bottom, Space.xxl)
                }
            }
            .animation(.default, value: model.isAdvanced)
            .task {
                guard navigation.pointsAtAdvancedMode else { return }
                proxy.scrollTo(AdvancedModeSection.id, anchor: .center)
                try? await Task.sleep(for: .seconds(2))
                withAnimation(.easeOut(duration: 0.6)) { navigation.pointsAtAdvancedMode = false }
            }
        }
        .navigationTitle(.tabSettings)
    }

    private func page(_ title: LocalizedStringResource, @ViewBuilder content: () -> some View) -> some View {
        Form(content: content)
            .navigationTitle(title)
            .inlineTitle()
    }
}
#endif

/// The language is chosen in the system's settings, as in Apple's own apps: a second choice in here could contradict it.
struct LanguageRow: View {
    let language: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(action: open) {
            LabeledContent {
                HStack(spacing: Space.xs) {
                    Text(verbatim: language)
                    Image(systemName: "arrow.up.forward").imageScale(.small)
                }
                .foregroundStyle(Color.secondary)
            } label: {
                #if os(macOS)
                Text(.settingsLanguage)
                #else
                Label { Text(.settingsLanguage).foregroundStyle(Color.primary) } icon: { Image(systemName: "globe") }
                #endif
            }
            .contentShape(.rect)
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #endif
    }

    private func open() {
        #if os(macOS)
        let address = "x-apple.systempreferences:com.apple.Localization-Settings.extension"
        #else
        let address = UIApplication.openSettingsURLString
        #endif
        if let url = URL(string: address) { openURL(url) }
    }
}

struct UpdatesSection: View {
    @State private var model: UpdateSettingsViewModel
    @Environment(\.theme) private var theme

    init(services: AppServices) { _model = State(initialValue: UpdateSettingsViewModel(services)) }

    var body: some View {
        Section {
            Toggle(.updateAutomatically, isOn: $model[\.backgroundRefreshEnabled])
            Group {
                #if os(iOS)
                Toggle(.updateCellular, isOn: $model[\.usesCellularData])
                #endif
                if model.isAdvanced {
                    Picker(.updateInterval, selection: $model[\.minimumRefreshIntervalHours]) {
                        Text(.updateIntervalHours(6)).tag(6)
                        Text(.updateIntervalHours(12)).tag(12)
                        Text(.updateIntervalHours(24)).tag(24)
                        Text(.updateIntervalHours(48)).tag(48)
                    }
                    .id(theme) // The menu keeps its old colour otherwise.
                }
            }
            .disabled(!model[\.backgroundRefreshEnabled])
            #if os(macOS)
            Toggle(.loginItemToggle, isOn: $model.opensAtLogin)
            if model.needsApprovalForLogin {
                Button(.loginItemAllow, systemImage: "gear") { model.openLoginItemsSettings() }
            }
            #endif
        } header: {
            #if os(macOS)
            Text(.updateTitle) // On iPhone, it is the title of the page.
            #endif
        } footer: {
            #if os(iOS)
            Text(.updateCellularHelp)
            #else
            Text(.updateHelp)
            #endif
        }
    }
}

struct BackupSection: View {
    @State private var model: BackupViewModel

    init(services: AppServices) { _model = State(initialValue: BackupViewModel(services)) }

    var body: some View {
        Section {
            BackupButtons {
                Button(.backupSave, systemImage: "square.and.arrow.down") { model.isExporting = true }
                    .fileExporter(
                        isPresented: $model.isExporting, item: model.backup, contentTypes: [.json], defaultFilename: "aspis-backup",
                        onCompletion: model.exported
                    )
                ShareLink(
                    item: model.backup,
                    preview: SharePreview(.backupFile, image: Image(systemName: "shield.lefthalf.filled"))
                ) {
                    Label(.backupSend, systemImage: "square.and.arrow.up")
                }
                Button(.backupRestore, systemImage: "arrow.counterclockwise") { model.isImporting = true }
                    .fileImporter(isPresented: $model.isImporting, allowedContentTypes: [.json], onCompletion: model.chosen)
                    .confirmationDialog(
                        .backupReplaceQuestion,
                        isPresented: $model.isAskingToReplace,
                        titleVisibility: .visible,
                        presenting: model.backupToRestore
                    ) { url in
                        Button(.backupReplace, role: .destructive) { model.restore(url) }
                    } message: { _ in
                        Text(.backupReplaceText)
                    }
            }
        } header: {
            Text(.backupTitle)
        } footer: {
            Text(.backupHelp)
        }
        Section {
            if !model.earlierSettings.isEmpty {
                Menu {
                    ForEach(model.earlierSettings) { settings in
                        Button { model.settingsToRestore = settings } label: { Text(verbatim: BackupViewModel.name(of: settings)) }
                    }
                } label: {
                    Label(.backupEarlier, systemImage: "clock.arrow.circlepath")
                }
                .confirmationDialog(
                    .backupEarlierQuestion, isPresented: $model.isAskingToGoBack, titleVisibility: .visible, presenting: model.settingsToRestore
                ) { settings in
                    Button(.backupReplace, role: .destructive) { model.restore(settings) }
                } message: { settings in
                    Text(verbatim: BackupViewModel.name(of: settings))
                }
            }
            DestructiveButton(title: .resetAll, systemImage: "arrow.uturn.backward") { model.isAskingToReset = true }
                .confirmationDialog(.resetQuestion, isPresented: $model.isAskingToReset, titleVisibility: .visible) {
                    Button(.resetAction, role: .destructive, action: model.reset)
                } message: {
                    Text(verbatim: model.resetText)
                }
        } footer: {
            Text(.backupEarlierHelp)
        }
    }
}

/// Rows on iPhone, and large buttons beside each other on the Mac.
private struct BackupButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        HStack(spacing: Space.m) { content }
            .fixedSize(horizontal: false, vertical: true) // All as high as the highest.
            .labelStyle(AboveLabelStyle())
            .buttonStyle(LargeButtonStyle())
            .withoutBox()
        #else
        content
        #endif
    }

    #if os(macOS)
    private struct AboveLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            VStack(spacing: Space.m) {
                configuration.icon
                    .font(.title)
                    .foregroundStyle(.tint)
                configuration.title
                    .multilineTextAlignment(.center)
            }
        }
    }

    private struct LargeButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { LargeButton(configuration: configuration) }
    }

    private struct LargeButton: View {
        let configuration: ButtonStyleConfiguration
        @State private var isPointedAt = false

        var body: some View {
            PressedStyle().makeBody(configuration: configuration)
                .padding(Space.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .card(fill: isPointedAt ? AnyShapeStyle(.quaternary.opacity(0.4)) : nil)
                .onHover { isPointedAt = $0 }
        }
    }
    #endif
}

// MARK: - Advanced: pages on iPhone and iPad, one pane on the Mac

struct WebExtensionSection: View {
    @State private var model: AdvancedSettingsViewModel

    init(services: AppServices) { _model = State(initialValue: AdvancedSettingsViewModel(services)) }

    var body: some View {
        Section {
            Toggle(.rulesScriptlets, isOn: $model[extra: \.enableScriptlets])
            Toggle(.extraProcedural, isOn: $model[extra: \.enableProceduralCosmetics])
            Toggle(.extraTracking, isOn: $model[extra: \.enableTrackingParamStripping])
            Toggle(.extraBadge, isOn: $model[extra: \.showBadgeCounts])
        } header: {
            #if os(macOS)
            TitleBelowCard(title: .commonExtra)
            #endif
        } footer: {
            Text(.extraHelp)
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
