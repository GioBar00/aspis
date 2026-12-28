// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Properties of the page: set them, or stop the script that reads or writes them. */

// uBlock Origin's `as, function|callback|resolved|rejected` extra argument.
function wrapConstant(value, mode) {
  switch (mode) {
    case "": case undefined: return value;
    case "function": return function () { return value; };
    case "callback": return function () { return function () { return value; }; };
    case "resolved": return _Promise.resolve(value);
    case "rejected": {
      const rejected = _Promise.reject(value);
      rejected.catch(() => {});
      return rejected;
    }
    default: return INVALID;
  }
}

function installAbortTrap(chain, trapOnRead, trapOnWrite) {
  const triggerAbort = () => {
    throw new _ReferenceError(ABORT_TOKEN);
  };

  installErrorSilencer();
  watchChain(chain, (owner, prop) => {
    let currentVal = owner[prop];
    try {
      _defineProperty(owner, prop, {
        configurable: true,
        get() {
          if (trapOnRead) triggerAbort();
          return currentVal;
        },
        set(v) {
          if (trapOnWrite) triggerAbort();
          currentVal = v;
        }
      });
    } catch {}
  });
}

define({
  "abort-on-property-read"(args) {
    if (!args[0]) return false;
    installAbortTrap(args[0], true, false);
    return true;
  },

  "abort-on-property-write"(args) {
    if (!args[0]) return false;
    installAbortTrap(args[0], false, true);
    return true;
  },

  // Port of uBlock Origin's abort-current-script(target, needle, context): only reads made by a
  // page <script> whose text matches `needle` (and whose src matches `context`) are aborted.
  "abort-current-script"(args) {
    const target = args[0] || "";
    if (!target || typeof document === "undefined") return false;
    const reNeedle = toRegex(args[1] || "", true);
    const context = args[2] || "";
    const reContext = toRegex(context, true);
    const thisScript = document.currentScript;
    const chain = target.split(".");
    let owner = globalThis;
    let prop;
    for (;;) {
      prop = chain.shift();
      if (chain.length === 0) break;
      if (!(prop in owner)) break;
      owner = owner[prop];
      if (!(owner instanceof Object)) return false;
    }
    let value;
    let desc = _getOwnPropertyDescriptor(owner, prop);
    if (!(desc instanceof Object) || !(desc.get instanceof Function)) {
      value = owner[prop];
      desc = undefined;
    }
    const scriptTexts = new _WeakMap();
    const scriptText = (elem) => {
      let text = _textContentGetter ? _textContentGetter.call(elem) : elem.textContent;
      if (String(text).trim() !== "") return text;
      if (scriptTexts.has(elem)) return scriptTexts.get(elem);
      const match = /^data:([^,]*),(.+)$/.exec(String(elem.src || "").trim());
      text = "";
      if (match) {
        try {
          text = match[1].endsWith(";base64") ? atob(match[2]) : decodeURIComponent(match[2]);
        } catch {}
      }
      scriptTexts.set(elem, text);
      return text;
    };
    const validate = () => {
      const elem = document.currentScript;
      if (typeof HTMLScriptElement === "undefined" || !(elem instanceof HTMLScriptElement)) return;
      if (elem === thisScript) return;
      if (context !== "" && !testAnew(reContext, elem.src)) return;
      if (!testAnew(reNeedle, scriptText(elem))) return;
      throw new _ReferenceError(ABORT_TOKEN);
    };
    installErrorSilencer();
    try {
      _defineProperty(owner, prop, {
        configurable: true,
        get() {
          validate();
          return desc ? desc.get.call(owner) : value;
        },
        set(next) {
          validate();
          if (desc && desc.set) desc.set.call(owner, next);
          else value = next;
        }
      });
      return true;
    } catch {
      return false;
    }
  },

  "set-constant"(args) {
    if (!args[0]) return false;
    const parsed = parseConstantValue(args[1] ?? "");
    if (parsed === INVALID) return false;
    const value = wrapConstant(parsed, extraOptions(args, 2).as);
    if (value === INVALID) return false;
    setConstantChain(args[0], value);
    return true;
  }
});
