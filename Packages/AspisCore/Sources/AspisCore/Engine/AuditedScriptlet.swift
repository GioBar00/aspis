// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// The scriptlets Aspis: Extra can run. As in uBlock Origin, a filter list only names one and gives it arguments; the code
/// itself is part of the signed extension (`page-scriptlets.js`).
public enum AuditedScriptlet: String, CaseIterable, Codable, Sendable, Hashable {
    case abortOnPropertyRead = "abort-on-property-read"
    case abortOnPropertyWrite = "abort-on-property-write"
    case abortCurrentScript = "abort-current-script"
    case setConstant = "set-constant"
    case addEventListenerDefuser = "addEventListener-defuser"
    case noSetTimeoutIf = "no-setTimeout-if"
    case noSetIntervalIf = "no-setInterval-if"
    case noWindowOpenIf = "no-window-open-if"
    case nanoSetIntervalBooster = "nano-setInterval-booster"
    case nanoSetTimeoutBooster = "nano-setTimeout-booster"
    case noXHRIf = "no-xhr-if"
    case noFetchIf = "no-fetch-if"
    case noWebRTC = "no-webrtc"
    case noEvalIf = "noeval-if"
    case jsonPrune = "json-prune"
    case jsonPruneFetchResponse = "json-prune-fetch-response"
    case jsonPruneXHRResponse = "json-prune-xhr-response"
    case replaceXHRResponse = "trusted-replace-xhr-response"
    case replaceFetchResponse = "trusted-replace-fetch-response"
    case jsonEditFetchResponse = "json-edit-fetch-response"
    case trustedJSONEditFetchResponse = "trusted-json-edit-fetch-response"
    case jsonEditXHRResponse = "json-edit-xhr-response"
    case trustedJSONEditXHRResponse = "trusted-json-edit-xhr-response"
    case editInboundObject = "edit-inbound-object"
    case trustedEditInboundObject = "trusted-edit-inbound-object"
    case preventDOMBypass = "trusted-prevent-dom-bypass"
    case removeNodeText = "remove-node-text"
    case removeAttr = "remove-attr"
    case removeClass = "remove-class"
    case setCookie = "set-cookie"
    case setCookieReload = "set-cookie-reload"
    case trustedSetCookie = "trusted-set-cookie"
    case trustedSetCookieReload = "trusted-set-cookie-reload"
    case removeCookie = "remove-cookie"
    case setLocalStorageItem = "set-local-storage-item"
    case setSessionStorageItem = "set-session-storage-item"
    case trustedSetLocalStorageItem = "trusted-set-local-storage-item"
    case trustedSetSessionStorageItem = "trusted-set-session-storage-item"
    case trustedClickElement = "trusted-click-element"
    case hrefSanitizer = "href-sanitizer"
    case babDefuser = "bab-defuser"
    case fuckAdBlockDefuser = "fuckadblock-defuser"
    case preserveScrolling = "preserve-scrolling"

    /// Whether `page-scriptlets.js` has the scriptlet. Clicking has a script and a switch of its own (see `ClickRule`).
    public var runsInPage: Bool { self != .trustedClickElement }

    /// Whether the scriptlet can do so much, such as rewriting answers and cookies or clicking, that only the trusted lists may use it
    /// (`WebExtensionCompiler.defaultTrustedListIDs`), never a subscription.
    public var isTrustedOnly: Bool {
        switch self {
        case .replaceXHRResponse, .replaceFetchResponse, .trustedSetCookie, .trustedSetCookieReload,
             .trustedJSONEditFetchResponse, .trustedJSONEditXHRResponse, .trustedEditInboundObject, .preventDOMBypass,
             .trustedSetLocalStorageItem, .trustedSetSessionStorageItem, .trustedClickElement:
            return true
        default:
            return false
        }
    }

    /// The scriptlet with this name, or with one of uBlock Origin's short names such as `aopr`.
    public static func resolve(_ rawName: String) -> AuditedScriptlet? {
        var normalized = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.hasSuffix(".js") {
            normalized = String(normalized.dropLast(3))
        }
        return aliasMap[normalized]
    }

    private static let aliasMap = shortNames.merging(allCases.map { ($0.rawValue.lowercased(), $0) }) { $1 }

    /// uBlock Origin's short and older names.
    private static let shortNames: [String: AuditedScriptlet] = [
        "aopr": .abortOnPropertyRead,
        "aopw": .abortOnPropertyWrite,
        "acs": .abortCurrentScript,
        "abort-current-inline-script": .abortCurrentScript,
        "set": .setConstant,
        "aeld": .addEventListenerDefuser,
        "prevent-addeventlistener": .addEventListenerDefuser,
        "nostif": .noSetTimeoutIf,
        "settimeout-defuser": .noSetTimeoutIf,
        "nosiif": .noSetIntervalIf,
        "setinterval-defuser": .noSetIntervalIf,
        "nowoif": .noWindowOpenIf,
        "window.open-defuser": .noWindowOpenIf,
        "nano-sib": .nanoSetIntervalBooster,
        "nano-stb": .nanoSetTimeoutBooster,
        "prevent-xhr": .noXHRIf,
        "prevent-fetch": .noFetchIf,
        "nowebrtc": .noWebRTC,
        "noeval": .noEvalIf,
        "noeval-silent": .noEvalIf,
        "trusted-rpfr": .replaceFetchResponse,
        "trusted-replace-fetch": .replaceFetchResponse,
        "rmnt": .removeNodeText,
        "ra": .removeAttr,
        "rc": .removeClass,
        "cookie-remover": .removeCookie,
        "nobab": .babDefuser,
        "nofab": .fuckAdBlockDefuser
    ]

    // MARK: Argument checks

    /// Values `set-constant` can assign, as in uBlock Origin. Anything else needs `trusted-set-constant`,
    /// which Aspis does not run.
    public static let constantValues: Set<String> = [
        "undefined", "false", "true", "null", "", "''", "\"\"", "emptyStr", "emptyObj", "{}", "emptyArr", "[]",
        "noopFunc", "()=>{}", "trueFunc", "falseFunc", "throwFunc", "noopPromiseResolve", "noopPromiseReject",
        "yes", "no"
    ]

    /// Cookie values `set-cookie` may write. Free values need `trusted-set-cookie`. The list is uBlock Origin's:
    /// © 2019-present Raymond Hill and contributors, GPL-3.0-or-later (THIRD_PARTY_NOTICES.md).
    public static let safeCookieValues: Set<String> = [
        "accept", "reject", "accepted", "rejected", "notaccepted", "allow", "disallow", "deny", "allowed",
        "denied", "approved", "disapproved", "checked", "unchecked", "dismiss", "dismissed", "enable",
        "disable", "enabled", "disabled", "essential", "nonessential", "forbidden", "forever", "hide",
        "hidden", "necessary", "required", "ok", "on", "off", "true", "t", "false", "f", "yes", "y", "no",
        "n", "all", "none", "functional", "granted", "done", "decline", "declined", "closed", "next",
        "mandatory", "disagree", "agree"
    ]

    /// The leading arguments the bundled runtime reads, and the uBlock Origin `key, value` pairs it
    /// implements after them. Any other argument would be silently ignored, which can turn a narrow
    /// rule into a broad one (an `rmnt` without its `excludes`), so such invocations are unsupported.
    public var argumentShape: (positional: Int, extraKeys: Set<String>) {
        switch self {
        case .noWebRTC, .babDefuser, .fuckAdBlockDefuser, .preserveScrolling: return (0, [])
        case .abortOnPropertyRead, .abortOnPropertyWrite, .noWindowOpenIf, .noEvalIf, .removeCookie: return (1, [])
        case .setConstant: return (2, ["as"])
        case .addEventListenerDefuser: return (2, ["elements", "protect"])
        case .noSetTimeoutIf, .noSetIntervalIf, .noXHRIf, .jsonPrune, .removeAttr, .removeClass,
             .setLocalStorageItem, .setSessionStorageItem, .trustedSetLocalStorageItem, .trustedSetSessionStorageItem,
             .hrefSanitizer, .preventDOMBypass:
            return (2, [])
        case .jsonEditFetchResponse, .trustedJSONEditFetchResponse, .jsonEditXHRResponse, .trustedJSONEditXHRResponse:
            return (1, ["propsToMatch"])
        case .jsonPruneFetchResponse, .jsonPruneXHRResponse: return (2, ["propsToMatch"])
        case .removeNodeText: return (2, ["includes", "excludes", "condition", "stay", "quitAfter"])
        case .abortCurrentScript, .nanoSetTimeoutBooster, .nanoSetIntervalBooster, .noFetchIf,
             .replaceXHRResponse, .replaceFetchResponse, .editInboundObject, .trustedEditInboundObject,
             .trustedClickElement:
            return (3, [])
        // uBlock Origin ignores `domain` for the untrusted cookie scriptlets; so does Aspis.
        case .setCookie, .setCookieReload: return (3, ["reload", "dontOverwrite", "domain"])
        case .trustedSetCookie, .trustedSetCookieReload: return (4, ["reload", "dontOverwrite", "domain"])
        }
    }

    /// The `key, value` pairs after the positional arguments, or nil when they are not pairs of
    /// implemented keys. Trailing empty arguments are ignored, as uBlock Origin ignores them.
    public func extraArguments(_ args: [String]) -> [String: String]? {
        let shape = argumentShape
        var rest = Array(args.dropFirst(shape.positional))
        while rest.last == "" { rest.removeLast() }
        guard rest.count % 2 == 0 else { return nil }
        var pairs: [String: String] = [:]
        for index in stride(from: 0, to: rest.count, by: 2) {
            guard shape.extraKeys.contains(rest[index]) else { return nil }
            pairs[rest[index]] = rest[index + 1]
        }
        return pairs
    }

    /// Whether the bundled implementation can do what these arguments ask. An invocation it cannot
    /// carry out is counted as unsupported instead of being shipped as an active rule that does nothing.
    public func acceptsArguments(_ args: [String]) -> Bool {
        guard let extras = extraArguments(args) else { return false }
        func arg(_ index: Int) -> String { index < args.count ? args[index] : "" }
        func isSmallInteger(_ raw: String) -> Bool {
            guard let value = Int(raw), raw.range(of: #"^-?\d+$"#, options: .regularExpression) != nil else {
                return false
            }
            return abs(value) <= 0x7FFF
        }
        /// A property such as `Node.prototype.appendChild`.
        func isPropertyPath(_ raw: String) -> Bool {
            raw.range(of: #"^[\w$]+(\.[\w$]+)*$"#, options: .regularExpression) != nil
        }
        let cookiePaths: Set<String> = ["", "/", "none"]

        switch self {
        case .setConstant:
            guard !arg(0).isEmpty else { return false }
            let value = arg(1)
            guard Self.constantValues.contains(value) || isSmallInteger(value) else { return false }
            return ["function", "callback", "resolved", "rejected"].contains(extras["as"] ?? "function")
        case .setCookie, .setCookieReload:
            guard !arg(0).isEmpty, cookiePaths.contains(arg(2)) else { return false }
            let value = arg(1).lowercased()
            let unquoted = value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"")
                ? String(value.dropFirst().dropLast()) : value
            return Self.safeCookieValues.contains(unquoted) || isSmallInteger(unquoted)
        case .trustedSetCookie, .trustedSetCookieReload:
            guard !arg(0).isEmpty, cookiePaths.contains(arg(3)) else { return false }
            if let domain = extras["domain"], domain.hasPrefix("/"),
               (try? NSRegularExpression(pattern: String(domain.dropFirst().dropLast()))) == nil {
                return false
            }
            let expiry = arg(2)
            return expiry.isEmpty || expiry == "1day" || expiry == "1year"
                || expiry.range(of: #"^\d+$"#, options: .regularExpression) != nil
        case .noFetchIf:
            guard !arg(0).trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            guard ["", "emptyObj", "emptyArr", "emptyStr", "true"].contains(arg(1)) else { return false }
            return ["", "basic", "cors", "default", "error", "opaque"].contains(arg(2))
        case .noXHRIf:
            guard !arg(0).trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            return ["", "true"].contains(arg(1))
        case .removeNodeText:
            if let quitAfter = extras["quitAfter"], quitAfter.range(of: #"^\d+$"#, options: .regularExpression) == nil {
                return false
            }
            return !arg(0).isEmpty
        case .jsonEditFetchResponse, .trustedJSONEditFetchResponse, .jsonEditXHRResponse, .trustedJSONEditXHRResponse:
            return JSONPathSyntax.accepts(arg(0), trusted: isTrustedOnly)
        case .editInboundObject, .trustedEditInboundObject:
            return isPropertyPath(arg(0)) && isSmallInteger(arg(1)) && JSONPathSyntax.accepts(arg(2), trusted: isTrustedOnly)
        case .preventDOMBypass:
            // Without a second argument uBlock Origin gives the frame the page's whole window; Aspis does not.
            return isPropertyPath(arg(0)) && isPropertyPath(arg(1))
        case .trustedSetLocalStorageItem, .trustedSetSessionStorageItem:
            return !arg(0).isEmpty && args.count >= 2
        case .trustedClickElement:
            return ClickRule(arguments: args) != nil
        case .hrefSanitizer:
            let source = arg(1)
            return source.isEmpty || source == "text" || source.hasPrefix("?")
                || source.range(of: #"^\[[^\]]+\]$"#, options: .regularExpression) != nil
        default:
            return true
        }
    }
}
