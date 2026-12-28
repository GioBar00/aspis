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

const always = () => true;
const never = () => false;

// set-constant(property, value) with the extra arguments `as` and `runAt`. Older rules have the moment as a third argument.
function setConstant(args, parse) {
  if (!args[0]) return false;
  const parsed = parse(args[1] ?? "");
  if (parsed === INVALID) return false;
  const options = extraOptions(args, 2);
  const value = wrapConstant(parsed, options.as);
  if (value === INVALID) return false;
  runAt(options.runAt ?? (args.length === 3 ? args[2] : ""), () => setConstantChain(args[0], value));
  return true;
}

define({
  "abort-on-property-read"(args) {
    if (!args[0]) return false;
    installAbortTrap(args[0], always, never);
    return true;
  },

  "abort-on-property-write"(args) {
    if (!args[0]) return false;
    installAbortTrap(args[0], never, always);
    return true;
  },

  // abort-on-stack-trace(property, pattern): only for a script whose calls fit the pattern. Without one it would only log.
  "abort-on-stack-trace"(args) {
    if (!args[0] || !args[1]) return false;
    const fits = () => matchesStack(args[1]);
    installAbortTrap(args[0], fits, fits);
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
      abort();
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
    return setConstant(args, parseConstantValue);
  },

  "trusted-set-constant"(args) {
    return setConstant(args, parseTrustedValue);
  }
});
