// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

@main
struct AspisApp: App {
    @State private var model = AppViewModel()
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: MacAppDelegate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    #endif

    init() {
        AppServices.registerWithSystem()
        Task { @MainActor in await AppServices.shared.start() }
    }

    var body: some Scene {
        #if os(macOS)
        Window(.commonAspis, id: "main") { mainWindow }
            .defaultSize(width: 980, height: 680)
            // The delegate decides, because at login only the menu bar icon should appear.
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .onChange(of: delegate.mainWindowRequests) { openMainWindow() }
            .onChange(of: model.navigation.mainWindowRequests) { openMainWindow() }
            .onChange(of: model.navigation.settingsRequests) {
                openWindow.settings()
            }
            // The delegate opens links. SwiftUI would open this window for each of them.
            .handlesExternalEvents(matching: [])
            .commands { commands }

        Window(.helpWindow, id: "help") {
            HelpWindow(features: model.services.features)
                .theme(model.theme)
        }
        .defaultSize(width: 560, height: 560)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .commandsRemoved() // The Help menu opens it, so it needs no entry in the Window menu.

        MenuBarExtra(.commonAspis, systemImage: model.protection.menuBarSymbol) {
            MenuBarPanel(services: model.services, protection: model.protection)
                .theme(model.theme)
        }
        .menuBarExtraStyle(.window)

        // Not a `Settings` scene: its toolbar is made for panes and puts the back button in the middle, below the title.
        Window(.tabSettings, id: SettingsWindow.id) {
            SettingsWindow(services: model.services)
                .theme(model.theme)
        }
        .defaultSize(width: SettingsWindow.width, height: 540)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .commandsRemoved() // The app's menu opens it.
        #else
        WindowGroup(.commonAspis, id: "main") { mainWindow }
        #endif
    }

    private var mainWindow: some View {
        RootNavigationView(model: model)
            .theme(model.theme)
            #if os(macOS)
            // Without a size of its own the window grows to the height of the whole page when a message is showing and
            // the Mac changes between light and dark.
            .frame(minWidth: 620, idealWidth: 980, minHeight: 420, idealHeight: 680)
            #endif
            #if os(iOS)
            .onOpenURL { model.navigation.open($0) }
            .onChange(of: model.theme, initial: true) { _, theme in UIKitTheme.show(theme) }
            #endif
            .sheet(isPresented: $model.showsNews) { WhatIsNewSheet().theme(model.theme) }
            .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(to: phase) }
    }
    #if os(macOS)
    @CommandsBuilder private var commands: some Commands {
        CommandGroup(before: .toolbar) {
            ForEach(Array(model.sections.enumerated()), id: \.element) { index, section in
                Button(section.title) {
                    model.navigation.section = section
                    openMainWindow()
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            Button(.updateNow) { Task { await model.protection.update(reduceMotion: reduceMotion) } }
                .keyboardShortcut("r")
            Button(model.protection.isBlockingOn ? .menuBlockingOff : .menuBlockingOn) {
                model.protection.switchBlocking()
            }
            .disabled(!model.protection.canSwitchBlocking)
            Divider()
        }
        CommandGroup(replacing: .appSettings) {
            Button(.menuSettings, systemImage: "gearshape") { openWindow.settings() }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .help) {
            Button(.helpWindow) {
                MacAppDelegate.comeForward()
                openWindow(id: "help")
            }
            .keyboardShortcut("?")
        }
    }

    private func openMainWindow() {
        MacAppDelegate.comeForward()
        openWindow(id: "main")
    }
    #endif
}
