// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* What every group uses: the browser's own functions, patterns, and wrapping a function of the page. */

// Natives captured before any scriptlet (or the page) can replace them.
const _defineProperty = Object.defineProperty;
const _getOwnPropertyDescriptor = Object.getOwnPropertyDescriptor;
const _hasOwn = Object.prototype.hasOwnProperty;
const _keys = Object.keys;
const _isArray = Array.isArray;
const _fnToString = Function.prototype.toString;
const _jsonParse = JSON.parse;
const _jsonStringify = JSON.stringify;
const _RegExp = RegExp;
const _ReferenceError = ReferenceError;
const _Error = Error;
const _WeakMap = WeakMap;
const _Promise = Promise;
const _Proxy = Proxy;
const callNative = Reflect.apply;
const _Math = Math;
const _Number = Number;
const _Date = Date;
const _setTimeout = typeof setTimeout === "function" ? setTimeout : null;
const _textContentGetter = typeof Node !== "undefined"
  ? _getOwnPropertyDescriptor(Node.prototype, "textContent")?.get
  : undefined;

// Opaque random abort token with no identifiable prefix
const ABORT_TOKEN = "_" + _Math.random().toString(36).slice(2, 10) + _Math.random().toString(36).slice(2, 10);
const INVALID = {};
let errorSilencerInstalled = false;

function installErrorSilencer() {
  if (errorSilencerInstalled) return;
  if (typeof globalThis.addEventListener !== "function") return;
  errorSilencerInstalled = true;
  globalThis.addEventListener("error", (ev) => {
    if (ev && typeof ev.message === "string" && ev.message.includes(ABORT_TOKEN)) {
      ev.preventDefault();
      ev.stopImmediatePropagation();
    }
  }, true);
}

// `defaultFlags` apply when the pattern carries none, as uBlock Origin's patternToRegex does.
function toRegex(rawPattern, defaultMatchAll = false, defaultFlags = "") {
  if (rawPattern === undefined || rawPattern === null || rawPattern === "") {
    return defaultMatchAll ? /.*/ : /^\b$/;
  }
  const str = String(rawPattern);
  const literal = /^\/(.+)\/([dgimsuvy]*)$/.exec(str);
  try {
    if (literal) {
      return new _RegExp(literal[1], literal[2] || defaultFlags);
    }
    return new _RegExp(str.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), defaultFlags);
  } catch {
    return /^\b$/;
  }
}

/// For a pattern used more than once: with the flag `g` or `y` it would go on where the last match ended.
function testAnew(rx, text) {
  rx.lastIndex = 0;
  return rx.test(text);
}

function safeStringify(val) {
  if (typeof val === "string") return val;
  if (typeof val === "function") {
    try { return _fnToString.call(val); } catch { return ""; }
  }
  try { return _jsonStringify(val) ?? String(val); } catch { return String(val ?? ""); }
}

function matchNeedle(pattern, value) {
  if (pattern === undefined || pattern === "" || pattern === "*") return true;
  const str = safeStringify(value);
  const negated = pattern.startsWith("!");
  const rx = toRegex(negated ? pattern.slice(1) : pattern, true);
  const matched = rx.test(str);
  return negated ? !matched : matched;
}

/// Replaces `owner[prop]` with a Proxy whose calls go to `onApply(target, thisArg, args)`.
function wrapApply(owner, prop, onApply) {
  if (!owner) return false;
  const native = owner[prop];
  if (typeof native !== "function") return false;
  const proxied = new _Proxy(native, { apply: onApply });
  try {
    owner[prop] = proxied;
  } catch {
    return false;
  }
  return owner[prop] === proxied;
}

function extraOptions(args, startIndex) {
  const options = {};
  for (let i = startIndex; i + 1 < args.length; i += 2) {
    const key = String(args[i] ?? "").trim();
    if (key) options[key] = String(args[i + 1] ?? "");
  }
  return options;
}

function whenInteractive(fn) {
  if (typeof document === "undefined" || document.readyState !== "loading") {
    fn();
    return;
  }
  const onChange = () => {
    if (document.readyState === "loading") return;
    document.removeEventListener("readystatechange", onChange, true);
    fn();
  };
  document.addEventListener("readystatechange", onChange, true);
}
