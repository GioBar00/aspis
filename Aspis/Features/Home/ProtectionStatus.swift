// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Whether Aspis works, said by the shield and in words, with the button that updates the rules. The home screen and the
/// Mac's menu bar panel show it.
struct ProtectionStatus: View {
    let model: ProtectionViewModel
    /// For the menu bar panel.
    var isCompact = false
    var shieldRadius = ShieldView.smallRadius
    /// How far the middle of the screen is from the middle of the page, if it is wider than high. A folding iPhone has its crease there.
    var middleOfScreen: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @State private var hinge = HingeSwitch.Position()
    private var crease: Double? { hinge.canFold ? middleOfScreen : nil }
    #else
    private let crease: Double? = nil
    #endif

    var body: some View {
        VStack(spacing: isCompact ? 12 : 16) {
            VStack(spacing: isCompact ? 4 : 10) {
                ShieldView(player: model.shield, radius: shieldRadius)
                    .frame(height: shieldRadius * 3.14)
                    #if os(iOS)
                    .rotation3DEffect(.degrees(48 * hinge.lean), axis: (0, 1, 0))
                    .animation(.spring(duration: 0.35, bounce: 0.4), value: hinge.lean)
                    #endif
                    .contentShape(.circle.inset(by: shieldRadius * 0.46))
                    .onTapGesture { model.switchBlocking() }
                    .padding(.horizontal, -Space.l) // To the edges of the screen, where the threats come from.
                    .padding(.vertical, shieldRadius * -0.36) // Room for what bounces off, without pushing the text away.
                // Without the shield: a double tap with VoiceOver on these words would switch blocking off.
                VStack(spacing: isCompact ? 4 : 10) {
                    Text(model.title)
                        .font(.statement(isCompact ? .title3 : .title))
                        .accessibilityAddTraits(.isHeader)
                    // The monitor has waited already before it says that it is asking.
                    WhileBusy(isBusy: model.isAskingSafari, delay: .zero) { isAsking in
                        // Both keep their place, so that nothing below moves.
                        ZStack(alignment: .top) {
                            Text(model.subtitle)
                                .opacity(isAsking || model.isUpdating ? 0 : 1)
                                .accessibilityHidden(isAsking || model.isUpdating)
                            Text(.homeUpdatingText)
                                .opacity(model.isUpdating ? 1 : 0)
                                .accessibilityHidden(!model.isUpdating)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .overlay(alignment: .top) {
                            if isAsking {
                                HStack(spacing: Space.s) {
                                    Spinner()
                                    Text(.homeCheckingTitle)
                                }
                                .fixedSize()
                                .transition(.opacity)
                            }
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            VStack(spacing: Space.s) {
                ViewThatFits(in: .horizontal) {
                    if crease != nil, model.canSwitchBlocking {
                        // One on each side of the crease, whatever their widths.
                        HStack(alignment: .top, spacing: Space.m) {
                            switchButton.frame(maxWidth: .infinity, alignment: .trailing)
                            updateColumn.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        HStack(alignment: .top, spacing: Space.m) { buttons }.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(spacing: Space.m) { buttons }
                }
                updateProblem
                #if os(iOS)
                if hinge.canFold, model.canSwitchBlocking { HingeSwitch.Tip() }
                #endif
            }
        }
        #if os(iOS)
        .modifier(HingeSwitch(position: $hinge) { model.switchBlocking() })
        #endif
        // Whatever starts work on the rules, the shield and the button show it together.
        .onAppear { model.followWork(reduceMotion: reduceMotion) }
        .onChange(of: model.isWorkingOnRules) { model.followWork(reduceMotion: reduceMotion) }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        // The bar at the side of an open iPhone Duo moves the page away from the crease. The shield folds with the phone, so it lies on it.
        .offset(x: crease ?? 0)
        // Short, because two texts lie over each other meanwhile.
        .animation(.easeOut(duration: 0.18), value: model.state)
        .animation(.easeOut(duration: 0.18), value: model.isOff)
        .animation(.easeOut(duration: 0.18), value: model.isUpdating)
    }

    @ViewBuilder private var buttons: some View {
        if model.canSwitchBlocking { switchButton }
        updateColumn
    }

    private var updateColumn: some View {
        CaptionLayout {
            updateButton
            if model.slowDownload == nil { lastUpdated }
        }
    }

    private var switchButton: some View {
        let isOn = model.isBlockingOn
        return Button { model.switchBlocking() } label: {
            Label(isOn ? .blockingTurnOff : .blockingTurnOn, systemImage: "power")
        }
        .accessibilityLabel(isOn ? .menuBlockingOff : .menuBlockingOn)
        .buttonStyle(CapsuleButtonStyle(isFilled: !isOn, isCompact: isCompact))
    }

    private var updateButton: some View {
        let isUpdating = model.shield.isShowingUpdate, canCancel = isUpdating && model.canCancelUpdate
        return Button {
            if canCancel { model.cancelUpdate() } else { Task { await model.update(reduceMotion: reduceMotion) } }
        } label: {
            ZStack {
                // As wide as in rest, so that nothing moves when an update starts.
                Label(.updateNow, systemImage: "arrow.clockwise").hidden()
                Label {
                    Text(canCancel ? .commonCancel : isUpdating ? .updateRunning : .updateNow)
                } icon: {
                    if isUpdating {
                        Spinner()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .accessibilityLabel(canCancel ? .updateCancel : isUpdating ? .updateRunning : .updateNow)
        .buttonStyle(CapsuleButtonStyle(isCompact: isCompact))
        .disabled(!model.isBlockingOn) // It stays, so that the button beside it does not move away under the finger.
        .allowsHitTesting(!isUpdating || canCancel) // Not disabled, which would take the colour from the spinner.
        #if os(iOS)
        .keyboardShortcut("r") // On the Mac it is in the menu, so it works on every page.
        #endif
    }

    private var lastUpdated: some View {
        TimelineView(.everyMinute) { _ in
            Group {
                if let date = model.lastUpdate {
                    if date.timeIntervalSinceNow > -60 {
                        Text(.updateJustNow)
                    } else {
                        Text(.updateTime(date.formatted(.relative(presentation: .named))))
                    }
                } else {
                    Text(.updateNever)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    /// Whole sentences, so they have the whole width.
    @ViewBuilder private var updateProblem: some View {
        Group {
            if let slow = model.slowDownload {
                Text(slow)
            } else if model.lastUpdateFailed {
                Text(.updateFailed)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// A text centred below a button. It is as wide as the button, so it never moves the button beside it.
private struct CaptionLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let button = subviews.first?.sizeThatFits(.init(width: proposal.width, height: nil)) else { return .zero }
        let caption = subviews.dropFirst().reduce(0) { $0 + Space.s + $1.sizeThatFits(.init(width: button.width, height: nil)).height }
        return CGSize(width: button.width, height: button.height + caption)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let button = subviews.first else { return }
        let size = button.sizeThatFits(.init(width: bounds.width, height: nil))
        var y = bounds.minY
        button.place(at: CGPoint(x: bounds.midX, y: y), anchor: .top, proposal: .init(size))
        y += size.height
        for caption in subviews.dropFirst() {
            let proposal = ProposedViewSize(width: size.width, height: nil)
            y += Space.s
            caption.place(at: CGPoint(x: bounds.midX, y: y), anchor: .top, proposal: proposal)
            y += caption.sizeThatFits(proposal).height
        }
    }
}

/// A capsule that can change between filled and not without becoming another button, so quick taps all reach it.
private struct CapsuleButtonStyle: ButtonStyle {
    var isFilled = false
    let isCompact: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .fontWeight(.medium)
            // The surface below has the same colour, so the text needs a little more of its own to be easy to read.
            .foregroundStyle(isFilled ? AnyShapeStyle(.onTheme) : AnyShapeStyle(theme.color.mix(with: .primary, by: 0.2)))
            .padding(.horizontal, isCompact ? Space.l : Space.xl)
            #if os(iOS)
            .frame(minHeight: 50)
            #else
            .frame(minHeight: isCompact ? 28 : 34)
            #endif
            .background(isFilled ? AnyShapeStyle(.tint) : AnyShapeStyle(.themedSurface), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? configuration.isPressed ? 0.6 : 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.2), value: isFilled)
    }
}

/// The light behind the shield. Only when Aspis is on, so that it looks quieter when it is off.
struct ShieldGlow: View {
    let look: ShieldLook
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    /// Below the buttons of the main page.
    var end = UnitPoint(x: 0.5, y: 0.7)
    /// What the shield says first appears with the page. Only changes after that fade.
    @State private var fades = false

    var body: some View {
        Rectangle()
            // Only the colour: an animation around the view would also catch its size, which is still growing at launch.
            .animation(fades ? .easeInOut(duration: 0.6) : nil) { $0.foregroundStyle(look.glow(theme, isDark: colorScheme == .dark)) }
            .mask { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: end) }
            .onAppear { fades = look != .unknown }
            .onChange(of: look) { fades = true }
    }
}

extension ShieldLook {
    fileprivate func glow(_ theme: AppTheme, isDark: Bool) -> Color {
        switch self {
        // The theme's colour is dark in light mode, so that text in it is easy to read. Over a light page it would look grey.
        case .on: isDark ? theme.color.opacity(0.35) : Color(ShieldPalette(theme: theme).dome.top).opacity(0.55)
        case .updateFailed: .warning.opacity(0.2)
        case .partlyOn, .off, .unknown, .switchedOff: .clear
        }
    }
}

extension ProtectionCategory {
    var title: LocalizedStringResource {
        switch self {
        case .ads: .categoryAds
        case .trackers: .categoryTrackers
        case .dangerousSites: .categoryDangerous
        case .cookieBanners: .categoryCookies
        case .popups: .categoryPopups
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .ads: .categoryAdsDetail
        case .trackers: .categoryTrackersDetail
        case .dangerousSites: .categoryDangerousDetail
        case .cookieBanners: .categoryCookiesDetail
        case .popups: .categoryPopupsDetail
        }
    }

    var systemImage: String {
        switch self {
        case .ads: "rectangle.slash"
        case .trackers: "eye.slash"
        case .dangerousSites: "exclamationmark.shield"
        case .cookieBanners: "hand.raised"
        case .popups: "bubble.left.and.exclamationmark.bubble.right"
        }
    }
}
