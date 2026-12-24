// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
#if canImport(FoundationModels) && compiler(>=6.2)
import FoundationModels
#endif

/// Reports whether on-device Apple Intelligence (`FoundationModels`) is ready for Layer 4
/// privacy-preserving local rule assistance.
public enum LocalAIReadiness: Equatable, Sendable {
    case available
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unsupportedOS
    case unavailable(String)

    public var detail: String {
        switch self {
        case .available:
            String(localized: "ai.private", defaultValue: "Runs on this device only. Aspis sends nothing to a server.", bundle: .module)
        case .deviceNotEligible:
            String(localized: "ai.unsupported", defaultValue: "This device does not support Apple Intelligence. The built-in patterns work without it.", bundle: .module)
        case .appleIntelligenceNotEnabled:
            String(localized: "ai.off", defaultValue: "Apple Intelligence is off in the settings of this device. The built-in patterns work without it.", bundle: .module)
        case .modelNotReady:
            String(localized: "ai.preparing", defaultValue: "Apple Intelligence is still getting ready on this device. Try again later.", bundle: .module)
        case .unsupportedOS:
            String(localized: "ai.needs_os", defaultValue: "Apple Intelligence needs iOS 26 or macOS 26. The built-in patterns work without it.", bundle: .module)
        case .unavailable(let reason):
            reason
        }
    }

    public var isReady: Bool {
        self == .available
    }

    public static func probe() -> LocalAIReadiness {
        #if canImport(FoundationModels) && compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return .deviceNotEligible
                case .appleIntelligenceNotEnabled:
                    return .appleIntelligenceNotEnabled
                case .modelNotReady:
                    return .modelNotReady
                @unknown default:
                    return .unavailable(String(localized: "ai.not_now", defaultValue: "Apple Intelligence is not available right now.", bundle: .module))
                }
            }
        }
        #endif
        return .unsupportedOS
    }
}
