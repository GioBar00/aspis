// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The messages at the bottom of a page. Each has a bar that runs out, and then it leaves by itself.
struct FeedbackBannerOverlay: View {
    @State private var model: MessagesViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @State private var window: NSWindow?
    #endif

    init(services: AppServices) { _model = State(initialValue: MessagesViewModel(services)) }

    var body: some View {
        VStack(spacing: Space.s) {
            if isShown {
                ForEach(model.messages, id: \.kind) { message in
                    MessageRow(message: message, model: model)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: 700) // As wide as the page behind it.
        .padding(.horizontal)
        .padding(.vertical, isShown && !model.messages.isEmpty ? Space.s : 0)
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: model.messages.map(\.id))
        .animation(.snappy, value: isShown)
        #if os(macOS)
        .background { WindowReader { window = $0 } }
        #endif
    }

    /// On the Mac several windows may be open, and only the one in front says it.
    private var isShown: Bool {
        #if os(macOS)
        FrontWindow.shared.isFront(window)
        #else
        true
        #endif
    }
}

private struct FloatingSurface: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, macOS 26, *) {
            content.glassEffect(.regular, in: .floating)
        } else {
            content
                .background(.regularMaterial, in: .floating)
                .overlay { RoundedRectangle.floating.strokeBorder(.separator.opacity(0.35), lineWidth: 0.75) }
        }
    }
}

private struct MessageRow: View {
    let message: MessageBoard.Message
    let model: MessagesViewModel
    @State private var isHeld = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlOn
    #if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(message.text)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.dismiss(message) } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(.quaternary, in: .circle)
                    .contentShape(.circle.inset(by: -9))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dismissLabel)
        }
        .padding(.leading, Space.l)
        .padding(.trailing, Space.m)
        .padding(.vertical, Space.m)
        .background(tint.opacity(0.14), in: .floating)
        .overlay(alignment: .bottomLeading) { bar }
        .clipShape(.floating)
        .modifier(FloatingSurface())
        .accessibilityElement(children: .contain)
        #if os(macOS)
        .onHover { isHeld = $0 } // Someone is reading it.
        #else
        .onLongPressGesture(minimumDuration: .infinity) {} onPressingChanged: { isHeld = $0 }
        #endif
        .task(id: message.id) { AccessibilityNotification.Announcement(message.text).post() }
        .task(id: Turn(id: message.id, runs: runs)) {
            if runs { await model.run(message) }
        }
    }

    /// The time it has left.
    private var bar: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !message.isRunning)) { _ in
            Rectangle()
                .fill(tint)
                .scaleEffect(x: message.shareLeft(), anchor: .leading)
        }
        .frame(height: 3)
        .opacity(model.isWorking || needsTime ? 0 : 0.8)
        .accessibilityHidden(true)
    }

    private struct Turn: Equatable {
        let id: Int
        let runs: Bool
    }

    /// Finding it with VoiceOver or Switch Control takes longer than reading it, so it then waits for its button.
    private var needsTime: Bool { isVoiceOverOn || isSwitchControlOn }

    private var runs: Bool {
        #if os(iOS)
        guard scenePhase == .active else { return false }
        #endif
        return !model.isWorking && !isHeld && !needsTime
    }

    private var systemImage: String {
        switch message.kind {
        case .repair: "wrench.and.screwdriver.fill"
        case .error: "exclamationmark.triangle.fill"
        case .status: "info.circle.fill"
        }
    }

    private var tint: Color { message.kind == .status ? theme.color : .warning }

    private var dismissLabel: LocalizedStringResource {
        switch message.kind {
        case .repair: .bannerDismissRepair
        case .error: .bannerDismissError
        case .status: .bannerDismissStatus
        }
    }
}

#if os(macOS)
/// Which of Aspis's windows was in front last and is still open.
@MainActor
@Observable
final class FrontWindow {
    static let shared = FrontWindow()

    private struct Entry { weak var window: NSWindow? }
    /// The one in front last comes last.
    @ObservationIgnored private var entries: [Entry] = []
    private var front: ObjectIdentifier?

    private init() {
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification, NSWindow.didChangeOcclusionStateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let isInFront = name == NSWindow.didBecomeKeyNotification
                let id = (note.object as? NSWindow).map(ObjectIdentifier.init)
                // A closing window counts as open until it has closed.
                Task { @MainActor in self?.update(inFront: isInFront ? id : nil) }
            }
        }
    }

    func isFront(_ window: NSWindow?) -> Bool { window.map { ObjectIdentifier($0) == front } ?? false }

    func add(_ window: NSWindow) {
        if !entries.contains(where: { $0.window === window }) { entries.insert(Entry(window: window), at: 0) }
        update(inFront: window.isKeyWindow ? ObjectIdentifier(window) : nil)
    }

    private func update(inFront id: ObjectIdentifier?) {
        entries.removeAll { $0.window == nil }
        if let id, let index = entries.firstIndex(where: { $0.window.map(ObjectIdentifier.init) == id }) {
            entries.append(entries.remove(at: index))
        }
        let newFront = entries.last { $0.window?.isVisible == true }?.window.map(ObjectIdentifier.init)
        if front != newFront { front = newFront }
    }
}

/// Tells in which window a view is.
private struct WindowReader: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    final class Reader: NSView {
        var found: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // Not during the update that adds the view.
            Task { @MainActor [found] in
                found?(window)
                FrontWindow.shared.add(window)
            }
        }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.found = found
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {}
}
#endif
