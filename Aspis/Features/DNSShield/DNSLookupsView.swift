// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The names apps looked up last, with a button to decide otherwise about each.
struct DNSLookupsView: View {
    @State private var model: DNSLookupsViewModel
    @State private var isAskingToClear = false

    init(services: AppServices) { _model = State(initialValue: DNSLookupsViewModel(services)) }

    var body: some View {
        let shown = model.shown
        Subpage(title: .DNSShield.dnsLookupsTitle) {
            Section {
                #if os(iOS)
                filter
                #endif
                if shown.isEmpty {
                    ContentUnavailableView {
                        Label(model.isEmpty ? .DNSShield.dnsLookupsEmpty : .DNSShield.dnsLookupsNothingFound, systemImage: "magnifyingglass")
                    }
                    .frame(maxWidth: .infinity)
                }
                ForEach(shown) { row($0) }
            }
            Section {
                Toggle(.DNSShield.dnsLookupsKeep, isOn: $model.keepsLog)
                DestructiveButton(title: .DNSShield.dnsLookupsClear, systemImage: "trash") { isAskingToClear = true }
                    .disabled(model.isEmpty)
                    .confirmationDialog(.DNSShield.dnsLookupsClearQuestion, isPresented: $isAskingToClear, titleVisibility: .visible) {
                        Button(.DNSShield.dnsLookupsClear, role: .destructive, action: model.clear)
                    }
            } footer: {
                Text(.DNSShield.dnsLookupsHelp)
            }
        }
        .searchable(text: $model.search)
        .toolbar {
            #if os(macOS)
            filter
            #endif
            Button(.DNSShield.dnsLookupsRefresh, systemImage: "arrow.clockwise") {
                Task { await model.refresh() }
            }
        }
        #if os(iOS)
        .refreshable { await model.refresh() }
        #endif
        .task { await model.refresh() }
    }

    private var filter: some View {
        Picker(.DNSShield.dnsLookupsShow, selection: $model.showsOnlyBlocked) {
            Text(.DNSShield.dnsLookupsAll).tag(false)
            Text(.DNSShield.dnsLookupsBlocked).tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func row(_ lookup: DNSLookup) -> some View {
        let outcome = model.isAlwaysBlocked(lookup).map { $0 ? DNSQueryLogEntry.Action.blocked : .allowed } ?? lookup.action
        return DetailRow(
            // Lines may break after a dot. Otherwise the system adds hyphens that are not in the name.
            title: Text(verbatim: lookup.domain.replacingOccurrences(of: ".", with: ".\u{200B}")),
            detail: Text(verbatim: details(of: lookup)),
            systemImage: outcome.symbol,
            color: outcome.tint
        ) {
            decision(for: lookup).fixedSize()
        }
        .lineLimit(3)
    }

    private func decision(for lookup: DNSLookup) -> some View {
        Group {
            if model.isAlwaysBlocked(lookup) != nil {
                Button(.DNSShield.dnsUndo) { model.decide(lookup, isBlocked: nil) }
                    .accessibilityLabel(.DNSShield.dnsUndoLabel(lookup.domain))
            } else {
                let isBlocked = lookup.action == .blocked
                Button(isBlocked ? .dnsAllow : .dnsBlock) { model.decide(lookup, isBlocked: !isBlocked) }
                    .accessibilityLabel(isBlocked ? .DNSShield.dnsAllowLabel(lookup.domain) : .DNSShield.dnsBlockLabel(lookup.domain))
            }
        }
        .buttonStyle(.row)
    }

    private func details(of lookup: DNSLookup) -> String {
        let decided = model.isAlwaysBlocked(lookup).map { $0 ? String(localized: .DNSShield.dnsAlwaysBlocked) : String(localized: .DNSShield.dnsAlwaysAllowed) }
        return [
            decided ?? (lookup.count > 1 ? "\(lookup.action.label) ×\(lookup.count)" : lookup.action.label),
            lookup.lastSeen.formatted(date: .omitted, time: .standard),
            lookup.recordTypes.joined(separator: ", "),
            "\(lookup.latencyMs) ms",
        ].joined(separator: " · ")
    }
}

private extension DNSQueryLogEntry.Action {
    var tint: Color {
        switch self {
        case .blocked: .bad
        case .allowed: .good
        case .bypass: .secondary
        case .networkDNS, .upstreamError: .warning
        }
    }

    var symbol: String {
        switch self {
        case .blocked: "xmark.shield.fill"
        case .allowed: "checkmark.circle.fill"
        case .bypass: "arrow.triangle.branch"
        case .networkDNS: "lock.open.fill"
        case .upstreamError: "exclamationmark.triangle.fill"
        }
    }

    var label: String {
        switch self {
        case .blocked: String(localized: .DNSShield.dnsLookupsBlocked)
        case .allowed: String(localized: .DNSShield.dnsLookupsAllowed)
        case .bypass: String(localized: .DNSShield.dnsLookupsLocal)
        case .networkDNS: String(localized: .DNSShield.dnsLookupsUnencrypted)
        case .upstreamError: String(localized: .DNSShield.dnsLookupsError)
        }
    }
}
