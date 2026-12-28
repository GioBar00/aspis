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

  // prevent-canvas(kind): `getContext` answers that the browser cannot do it.
  "prevent-canvas"(args) {
    if (typeof HTMLCanvasElement === "undefined") return false;
    return wrapApply(HTMLCanvasElement.prototype, "getContext", (target, thisArg, callArgs) =>
      matchNeedle(args[0], String(callArgs[0])) ? null : callNative(target, thisArg, callArgs));
  },

  "alert-buster"() {
    return wrapApply(globalThis, "alert", () => undefined);
  },

  // prevent-clipboard-write(pattern): against pages that put a command into the clipboard and ask people to run it. Text that also fits
  // `excludeMatches` is fine.
  "prevent-clipboard-write"(args) {
    if (!args[0]) return false;
    const { excludeMatches } = extraOptions(args, 1);
    const isBad = (text) => matchNeedle(args[0], text) && !(excludeMatches && matchNeedle(excludeMatches, text));
    const viaClipboard = typeof navigator !== "undefined" && wrapApply(navigator.clipboard, "writeText", (target, thisArg, callArgs) =>
      isBad(String(callArgs[0])) ? _Promise.resolve() : callNative(target, thisArg, callArgs));
    const viaCommand = typeof document !== "undefined" && wrapApply(document, "execCommand", (target, thisArg, callArgs) => {
      if (/^(?:copy|cut)$/i.test(callArgs[0])) {
        const field = document.activeElement;
        const isField = typeof field?.value === "string" && typeof field.selectionStart === "number";
        const text = isField ? field.value.slice(field.selectionStart, field.selectionEnd) : String(document.getSelection() ?? "");
        if (isBad(text)) return true;
      }
      return callNative(target, thisArg, callArgs);
    });
    return viaClipboard || viaCommand;
  },

  // spoof-css(selector, property, value, …): what the page reads about these elements, not how they look.
  "spoof-css"(args) {
    const camelCase = (name) => name.replace(/-([a-z])/g, (_, letter) => letter.toUpperCase());
    const values = new Map();
    for (let i = 1; i + 1 < args.length; i += 2) values.set(camelCase(args[i]), args[i + 1]);
    if (!args[0] || values.size === 0 || typeof Element === "undefined") return false;
    const readsStyle = wrapApply(globalThis, "getComputedStyle", (target, thisArg, callArgs) => {
      const style = callNative(target, thisArg, callArgs);
      if (!isMatch(callArgs[0], args[0])) return style;
      return new _Proxy(style, {
        get(real, name) {
          if (typeof name === "string" && values.has(camelCase(name))) return values.get(camelCase(name));
          if (name === "getPropertyValue") return (wanted) => values.get(camelCase(String(wanted))) ?? real.getPropertyValue(wanted);
          const value = real[name];
          return typeof value === "function" ? value.bind(real) : value;
        }
      });
    });
    const readsPlace = wrapApply(Element.prototype, "getBoundingClientRect", (target, thisArg, callArgs) => {
      const real = callNative(target, thisArg, callArgs);
      if (!isMatch(thisArg, args[0])) return real;
      const number = (...names) => names.map((name) => parseFloat(values.get(name))).find(_Number.isFinite);
      return new DOMRect(
        number("_rectx") ?? real.x, number("_recty") ?? real.y,
        number("_rectw", "width") ?? real.width, number("_recth", "height") ?? real.height
      );
    });
    return readsStyle && readsPlace;
  },

  // trusted-prevent-dom-bypass(method, target): a page can add an empty frame and take the browser's own functions
  // from it, which no scriptlet has changed. After `method` added a frame, its `target` is the page's. There can be more than one.
  "trusted-prevent-dom-bypass"(args) {
    const targets = String(args[1] || "").split(" ").filter(Boolean).map((target) => target.split("."));
    if (targets.length === 0) return false;
    const [owner, method] = ownerOf(args[0]);
    return wrapApply(owner, method, (target, thisArg, callArgs) => {
      const result = callNative(target, thisArg, callArgs);
      for (const element of callArgs) {
        try {
          const frame = typeof element === "object" ? element?.contentWindow : null;
          if (!frame) continue;
          for (const target of targets) {
            let theirs = frame;
            let ours = globalThis;
            for (const name of target.slice(0, -1)) {
              theirs = theirs[name];
              ours = ours[name];
            }
            theirs[target.at(-1)] = ours[target.at(-1)];
          }
        } catch {
          // A frame of another website, which the page cannot use this way either.
        }
      }
      return result;
    });
  }
});
