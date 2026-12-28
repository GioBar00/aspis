// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Functions of the browser: refuse some calls of the page. */

define({
  // uBlock Origin's prevent-addEventListener, with its `elements` and `protect` extra arguments.
  "addEventListener-defuser"(args) {
    if (typeof EventTarget === "undefined") return false;
    const typePattern = args[0] || "";
    const fnPattern = args[1] || "";
    // Both empty only logs in uBlock Origin; it prevents nothing.
    if (typePattern === "" && fnPattern === "") return false;
    const extra = extraOptions(args, 2);
    const targetSelector = extra.elements || undefined;
    const elementMatches = (elem) => {
      if (targetSelector === "window") return elem === globalThis;
      if (targetSelector === "document") return typeof document !== "undefined" && elem === document;
      try {
        if (elem && typeof elem.matches === "function" && elem.matches(targetSelector)) return true;
        return Array.prototype.includes.call(document.querySelectorAll(targetSelector), elem);
      } catch {
        return false;
      }
    };
    const proto = EventTarget.prototype;
    const installed = wrapApply(proto, "addEventListener", (target, thisArg, callArgs) => {
      const handler = callArgs[1] && typeof callArgs[1] === "object" && typeof callArgs[1].handleEvent === "function"
        ? callArgs[1].handleEvent
        : callArgs[1];
      if (matchNeedle(typePattern, String(callArgs[0])) && matchNeedle(fnPattern, handler)
        && (targetSelector === undefined || elementMatches(thisArg))) {
        return undefined;
      }
      return callNative(target, thisArg, callArgs);
    });
    if (installed && extra.protect) {
      const wrapped = proto.addEventListener;
      try {
        _defineProperty(proto, "addEventListener", { configurable: true, set() {}, get() { return wrapped; } });
      } catch {}
    }
    return installed;
  },

  // The pattern is tested against all of window.open's arguments joined by spaces (URL, target,
  // features), as uBlock Origin does, so `nowoif, _blank` works.
  "no-window-open-if"(args) {
    const needle = args[0] || "";
    return wrapApply(globalThis, "open", (target, thisArg, callArgs) => {
      const haystack = Array.prototype.map.call(callArgs, (a) => String(a ?? "")).join(" ");
      if (matchNeedle(needle, haystack)) {
        return null;
      }
      return callNative(target, thisArg, callArgs);
    });
  },

  "noeval-if"(args) {
    const needle = args[0] || "";
    return wrapApply(globalThis, "eval", (target, thisArg, callArgs) => {
      if (matchNeedle(needle, String(callArgs[0] ?? ""))) {
        return undefined;
      }
      return callNative(target, thisArg, callArgs);
    });
  },

  "no-webrtc"() {
    const noopRTC = function () {
      if (typeof DOMException === "function") {
        throw new DOMException("The operation is not supported.", "NotSupportedError");
      }
      throw new _Error("NotSupportedError");
    };
    try {
      _defineProperty(globalThis, "RTCPeerConnection", { value: noopRTC, configurable: true });
      _defineProperty(globalThis, "webkitRTCPeerConnection", { value: noopRTC, configurable: true });
    } catch {}
    return true;
  },

  // trusted-prevent-dom-bypass(method, target): a page can add an empty frame and take the browser's own functions
  // from it, which no scriptlet has changed. After `method` added a frame, its `target` is the page's.
  "trusted-prevent-dom-bypass"(args) {
    const path = String(args[0] || "").split(".");
    const targetPath = String(args[1] || "").split(".");
    const targetName = targetPath.pop();
    if (!targetName) return false;
    const method = path.pop();
    let owner = globalThis;
    for (const name of path) owner = owner?.[name];
    return wrapApply(owner, method, (target, thisArg, callArgs) => {
      const result = callNative(target, thisArg, callArgs);
      for (const element of callArgs) {
        try {
          let theirs = typeof element === "object" ? element?.contentWindow : null;
          if (!theirs) continue;
          let ours = globalThis;
          for (const name of targetPath) {
            theirs = theirs[name];
            ours = ours[name];
          }
          theirs[targetName] = ours[targetName];
        } catch {
          // A frame of another website, which the page cannot use this way either.
        }
      }
      return result;
    });
  }
});
