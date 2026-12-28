// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Windows and tabs: ones the page opens, and pages that load themselves anew. */

/// What a page gets instead of the window it wanted: the empty window of a frame nobody sees, for `seconds`. It loads nothing.
function decoyWindow(seconds, useObject) {
  const parent = document.body || document.documentElement;
  if (!parent) return null;
  const make = (name, source) => {
    const element = document.createElement(name);
    element[source] = "about:blank";
    element.style.setProperty("position", "fixed", "important");
    element.style.setProperty("top", "-10px", "important");
    element.style.setProperty("width", "1px", "important");
    element.style.setProperty("height", "1px", "important");
    element.style.setProperty("visibility", "hidden", "important");
    parent.append(element);
    if (_setTimeout) _setTimeout(() => element.remove(), seconds * 1000);
    return element.contentWindow;
  };
  return (useObject ? make("object", "data") : null) ?? make("iframe", "src");
}

define({
  // prevent-window-open(pattern, seconds, `obj` or `blank`). The pattern is tested against all of window.open's arguments joined by
  // spaces (URL, target, features), as uBlock Origin does, so `nowoif, _blank` works. With seconds, the page gets a window that works.
  "no-window-open-if"(args) {
    const seconds = _Number(args[1] || 0);
    return wrapApply(globalThis, "open", (target, thisArg, callArgs) => {
      const haystack = Array.prototype.map.call(callArgs, (a) => String(a ?? "")).join(" ");
      if (!matchNeedle(args[0], haystack)) {
        return callNative(target, thisArg, callArgs);
      }
      if (args[2] === "blank") {
        callArgs[0] = "about:blank";
        return callNative(target, thisArg, callArgs);
      }
      return seconds > 0 ? decoyWindow(seconds, args[2] === "obj") : null;
    });
  },

  // Links that would open a new tab do nothing.
  "disable-newtab-links"() {
    if (typeof document === "undefined") return false;
    document.addEventListener("click", (event) => {
      if (!event.target?.closest?.("a[target]")) return;
      event.preventDefault();
      event.stopImmediatePropagation();
    }, true);
    return true;
  },

  // window-close-if(pattern): text is looked for in the path and the query, a pattern in the whole address.
  "window-close-if"(args) {
    const text = /^\/.+\/[a-z]*$/.test(args[0] || "") ? location.href : `${location.pathname}${location.search}`;
    if (matchNeedle(args[0], text)) globalThis.close();
    return true;
  },

  // prevent-refresh(seconds): stops `<meta http-equiv="refresh">`, which cannot be taken back once the page has been read.
  "refresh-defuser"(args) {
    if (typeof document === "undefined") return false;
    whenInteractive(() => {
      const meta = document.querySelector('meta[http-equiv="refresh" i][content]');
      if (!meta) return;
      const seconds = parseFloat(args[0] || meta.getAttribute("content"));
      _setTimeout(() => globalThis.stop(), _Math.max((_Number.isFinite(seconds) ? seconds : 0) * 1000 - 50, 0));
    });
    return true;
  }
});
