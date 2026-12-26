// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

// Only for the Mac outside the App Store: the App Store installs its versions itself and allows no other way.
#if os(macOS) && ASPIS_PERSONAL
import AspisCore
import Foundation
import Observation
import Sparkle

/// New versions for the Mac, through Sparkle: it reads the signed feed, downloads the image, checks both signatures, closes Aspis, replaces it
/// and opens it again. When to look, what to skip and how all of it appears stay with Aspis (`NewVersionService` and the main page), so Sparkle
/// shows no window of its own.
@Observable
@MainActor
final class SparkleVersions: NSObject, NewVersionSource, NewVersionInstalling {
    private(set) var installation: NewVersionInstallation?

    @ObservationIgnored private var updater: SPUUpdater!
    @ObservationIgnored private var question: CheckedContinuation<NewVersion?, any Error>?
    @ObservationIgnored private var found: NewVersion?
    @ObservationIgnored private var stop: (() -> Void)?
    @ObservationIgnored private var expected: UInt64 = 0
    @ObservationIgnored private var received: UInt64 = 0

    /// Nil if Sparkle does not start, for example because the public key is missing.
    init?(feed: String) {
        super.init()
        // Nobody needs to recognise this Mac the next time it asks.
        HTTPCookieStorage.shared.cookieAcceptPolicy = .never
        updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        updater.userAgentString = "Aspis"
        do {
            try updater.start()
        } catch {
            return nil
        }
    }

    // MARK: - Looking

    func newest(now: Date) async throws -> NewVersion? {
        guard question == nil, !updater.sessionInProgress else { throw CancellationError() }
        found = nil
        return try await withCheckedThrowingContinuation {
            question = $0
            updater.checkForUpdateInformation()
        }
    }

    // MARK: - Installing

    func install() async {
        guard installation == nil || isFailed else { return }
        installation = .downloading(nil)
        // The daily look may be under way.
        while updater.sessionInProgress { try? await Task.sleep(for: .milliseconds(100)) }
        guard installation != nil else { return } // Cancelled meanwhile.
        updater.checkForUpdates()
    }

    func cancel() {
        guard installation?.canCancel == true else { return }
        installation = nil
        stop?()
        stop = nil
    }

    private var isFailed: Bool { if case .failed = installation { true } else { false } }

    private func fail(_ error: any Error) {
        stop = nil
        installation = .failed(error.localizedDescription)
    }
}

extension SparkleVersions: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        guard let page = item.infoURL ?? URL(string: PublicLinks.current.sourceCode) else { return }
        found = NewVersion(version: item.displayVersionString, build: item.versionString, page: page)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: (any Error)?) {
        guard check == .updateInformation, let question else { return }
        self.question = nil
        if let error, (error as NSError).code != Int(SUError.noUpdateError.rawValue) {
            question.resume(throwing: error)
        } else {
            question.resume(returning: found)
        }
    }
}

/// Someone clicked Install, so every question of Sparkle is answered with yes.
extension SparkleVersions: SPUUserDriver {
    /// Never asked: `SUEnableAutomaticChecks` is in the Info.plist.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { stop = cancellation }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        reply(installation == nil || appcastItem.isInformationOnlyUpdate ? .dismiss : .install)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        fail(error)
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        fail(error)
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        stop = cancellation
        (expected, received) = (0, 0)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) { expected = expectedContentLength }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        if expected > 0 { installation = .downloading(min(1, Double(received) / Double(expected))) }
    }

    func showDownloadDidStartExtractingUpdate() {
        stop = nil
        installation = .preparing
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        installation = .reopening
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        installation = .reopening
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

    func dismissUpdateInstallation() {
        stop = nil
        if !isFailed { installation = nil }
    }
}
#endif
