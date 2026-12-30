// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AppIntents
import AspisCore
import AspisEngine

/// What Siri and the Shortcuts app can do with Aspis. It all runs in the app itself, without opening it.
///
/// Xcode reads these texts from the source, so they cannot use the catalogue's symbols. The texts of `Summary` and the
/// phrases have no ID, because Apple looks them up by their English text.
struct PauseWebsiteIntent: AppIntent {
    static let title = LocalizedStringResource("intent.pause.title", defaultValue: "Pause on a Website")
    static let description = IntentDescription(
        LocalizedStringResource("intent.pause.description", defaultValue: "Stops Aspis from blocking anything on a website, for example because it does not work.")
    )

    @Parameter(
        title: LocalizedStringResource("intent.website", defaultValue: "Website"),
        description: LocalizedStringResource("intent.website.description", defaultValue: "An address such as example.com"),
        requestValueDialog: IntentDialog(LocalizedStringResource("intent.website.question", defaultValue: "On which website?"))
    )
    var website: String

    @Parameter(title: LocalizedStringResource("intent.pause.length", defaultValue: "Length"), default: .always)
    var length: PauseLengthChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Pause Aspis on \(\.$website)") { \.$length }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let domain = try websiteDomain(from: website)
        let services = AppServices.shared
        try await services.runForShortcut {
            await PausedWebsites(settings: services.settings, rules: services.rules).pause(domain, for: length.length)
        }
        return .result(dialog: IntentDialog(.intentPauseDone(domain)))
    }
}

/// `PauseLength` for Shortcuts, which reads the names from the source.
enum PauseLengthChoice: String, AppEnum {
    case always, hour, untilTomorrow

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("intent.pause.length", defaultValue: "Length"))
    static let caseDisplayRepresentations: [PauseLengthChoice: DisplayRepresentation] = [
        .always: DisplayRepresentation(title: LocalizedStringResource("pause.length.always", defaultValue: "Until I Resume")),
        .hour: DisplayRepresentation(title: LocalizedStringResource("pause.length.hour", defaultValue: "For an Hour")),
        .untilTomorrow: DisplayRepresentation(title: LocalizedStringResource("pause.length.tomorrow", defaultValue: "Until Tomorrow")),
    ]

    var length: PauseLength {
        switch self {
        case .always: .always
        case .hour: .hour
        case .untilTomorrow: .untilTomorrow
        }
    }
}

struct ResumeWebsiteIntent: AppIntent {
    static let title = LocalizedStringResource("intent.resume.title", defaultValue: "Resume on a Website")
    static let description = IntentDescription(
        LocalizedStringResource("intent.resume.description", defaultValue: "Lets Aspis block ads and trackers on a website again.")
    )

    @Parameter(
        title: LocalizedStringResource("intent.website", defaultValue: "Website"),
        description: LocalizedStringResource("intent.website.description", defaultValue: "An address such as example.com"),
        requestValueDialog: IntentDialog(LocalizedStringResource("intent.website.question", defaultValue: "On which website?"))
    )
    var website: String

    static var parameterSummary: some ParameterSummary {
        Summary("Resume Aspis on \(\.$website)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let domain = try websiteDomain(from: website)
        let services = AppServices.shared
        try await services.runForShortcut {
            await PausedWebsites(settings: services.settings, rules: services.rules).resume(domain)
        }
        return .result(dialog: IntentDialog(.intentResumeDone(domain)))
    }
}

struct CleanLinkIntent: AppIntent {
    static let title = LocalizedStringResource("intent.clean.title", defaultValue: "Remove Tracking from Link")
    static let description = IntentDescription(
        LocalizedStringResource("intent.clean.description", defaultValue: "Takes the codes out of a link that only serve to follow people.")
    )

    @Parameter(title: LocalizedStringResource("intent.clean.link", defaultValue: "Link"))
    var link: URL

    static var parameterSummary: some ParameterSummary {
        Summary("Remove tracking from \(\.$link)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<URL> {
        .result(value: await AppServices.shared.cleaned(link))
    }
}

struct TurnOnIntent: AppIntent {
    static let title = LocalizedStringResource("intent.on.title", defaultValue: "Turn On Blocking")
    static let description = IntentDescription(
        LocalizedStringResource("intent.on.description", defaultValue: "Turns on everything Aspis blocks.")
    )

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let services = AppServices.shared
        try await services.runForShortcut { await services.switchBlocking(to: true) }
        return .result(dialog: IntentDialog(.intentOnDone))
    }
}

struct TurnOffIntent: AppIntent {
    static let title = LocalizedStringResource("intent.off.title", defaultValue: "Turn Off Blocking")
    static let description = IntentDescription(
        LocalizedStringResource("intent.off.description", defaultValue: "Turns off everything Aspis blocks, until you turn it on again.")
    )

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let services = AppServices.shared
        try await services.runForShortcut { await services.switchBlocking(to: false) }
        return .result(dialog: IntentDialog(.intentOffDone))
    }
}

struct UpdateRulesIntent: AppIntent {
    static let title = LocalizedStringResource("intent.update.title", defaultValue: "Update Rules")
    static let description = IntentDescription(
        LocalizedStringResource("intent.update.description", defaultValue: "Downloads newer filter lists, if there are any.")
    )

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let services = AppServices.shared
        var isComplete = false
        try await services.runForShortcut {
            let outcome = await services.rules.updateNow()
            isComplete = outcome == .done
            return if case .failed(let problem) = outcome { problem } else { nil }
        }
        return .result(dialog: IntentDialog(isComplete ? .intentUpdateDone : .intentUpdatePartly))
    }
}

struct AspisShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PauseWebsiteIntent(),
            phrases: ["Pause \(.applicationName) on a website", "Pause \(.applicationName)"],
            shortTitle: LocalizedStringResource("intent.pause.title", defaultValue: "Pause on a Website"),
            systemImageName: "pause.circle"
        )
        AppShortcut(
            intent: ResumeWebsiteIntent(),
            phrases: ["Resume \(.applicationName) on a website", "Resume \(.applicationName)"],
            shortTitle: LocalizedStringResource("intent.resume.title", defaultValue: "Resume on a Website"),
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: TurnOnIntent(),
            phrases: ["Turn on \(.applicationName)"],
            shortTitle: LocalizedStringResource("intent.on.title", defaultValue: "Turn On Blocking"),
            systemImageName: "checkmark.shield"
        )
        AppShortcut(
            intent: TurnOffIntent(),
            phrases: ["Turn off \(.applicationName)"],
            shortTitle: LocalizedStringResource("intent.off.title", defaultValue: "Turn Off Blocking"),
            systemImageName: "shield.slash"
        )
        AppShortcut(
            intent: UpdateRulesIntent(),
            phrases: ["Update \(.applicationName)", "Update the rules of \(.applicationName)"],
            shortTitle: LocalizedStringResource("intent.update.title", defaultValue: "Update Rules"),
            systemImageName: "arrow.clockwise"
        )
    }
}

struct ShortcutError: Error, CustomLocalizedStringResourceConvertible {
    let localizedStringResource: LocalizedStringResource

    init(_ text: LocalizedStringResource) { localizedStringResource = text }

    /// - Parameter message: Already in the user's language.
    init(message: String) { localizedStringResource = "\(message)" }
}

@MainActor
private func websiteDomain(from text: String) throws -> String {
    guard let domain = DomainNormalizer.website(from: text) else {
        throw ShortcutError(.domainInvalid)
    }
    return domain
}
