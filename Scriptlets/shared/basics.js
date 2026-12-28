// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* What every group uses: the browser's own functions, patterns, and wrapping a function of the page. */

// Natives captured before any scriptlet (or the page) can replace them.
const _defineProperty = Object.defineProperty;
const _getOwnPropertyDescriptor = Object.getOwnPropertyDescriptor;
const _getPrototypeOf = Object.getPrototypeOf;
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
const constructNative = Reflect.construct;
const _Math = Math;
const _Number = Number;
const _Date = Date;
const _setTimeout = typeof setTimeout === "function" ? setTimeout : null;
const _requestAnimationFrame = typeof requestAnimationFrame === "function" ? requestAnimationFrame : null;
const _matches = typeof Element !== "undefined" ? Element.prototype.matches : null;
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

/// Stops the page's script that is running. `installErrorSilencer` must have been called before.
function abort() {
  throw new _ReferenceError(ABORT_TOKEN);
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

/// Replaces `owner[prop]` with a Proxy whose calls go to `onApply(target, thisArg, args)`, and `new` to `onConstruct(target, args, newTarget)`.
function wrapApply(owner, prop, onApply, onConstruct) {
  if (!owner) return false;
  const native = owner[prop];
  if (typeof native !== "function") return false;
  const proxied = new _Proxy(native, onConstruct ? { apply: onApply, construct: onConstruct } : { apply: onApply });
  try {
    owner[prop] = proxied;
  } catch {
    return false;
  }
  return owner[prop] === proxied;
}

/// The object that holds the last name of `path`, such as `Node.prototype` for `Node.prototype.appendChild`, and that name.
function ownerOf(path) {
  const names = String(path || "").split(".");
  const name = names.pop();
  let owner = globalThis;
  for (const step of names) owner = owner?.[step];
  return [owner, name];
}

/// Replaces the function at `path`, also for `new`. `onCall` gets the call and gives the answer. It can change `self` and `args`
/// before it lets the browser do the work with `run()`.
function wrapCalls(path, onCall) {
  const [owner, name] = ownerOf(path);
  return wrapApply(owner, name, (target, self, args) => {
    const call = { self, args, run: () => callNative(target, call.self, call.args) };
    return onCall(call);
  }, (target, args, newTarget) => {
    const call = { self: undefined, args, isNew: true, run: () => constructNative(target, call.args, newTarget) };
    return onCall(call);
  });
}

function isMatch(element, selector) {
  try {
    return _matches ? callNative(_matches, element, [selector]) : Boolean(element?.matches?.(selector));
  } catch {
    return false; // Not an element, such as the window.
  }
}

/// The calls that led here, written as uBlock Origin does: `stackDepth:2`, then a tab and `name address:line:1` for each, the last
/// one first. `inlineScript` stands for the page's own address, `injectedScript` for code without one.
function callStack() {
  const frames = [];
  const page = typeof location !== "undefined" ? String(location.href).split("#")[0] : "";
  for (const line of String(new _Error().stack || "").split("\n")) {
    if (line.includes("[native code]")) continue;
    // `name@address:line:column`, without the name for a function that has none. An address can contain an @, too.
    const at = line.indexOf("@");
    const hasName = at >= 0 && !line.slice(0, at).includes("://");
    const place = /^(.*?)(?::(\d+))?(?::\d+)?$/.exec(hasName ? line.slice(at + 1) : line);
    frames.push({ name: hasName ? line.slice(0, at) : "", address: place[1], line: place[2] ?? "1" });
  }
  // The first ones are Aspis's own.
  const own = frames[0]?.address;
  while (frames.length && frames[0].address === own) frames.shift();
  const lines = frames.map(({ name, address, line }) => {
    const source = address === "" ? "injectedScript" : address.split("#")[0] === page ? "inlineScript" : address;
    return `${name} ${source}:${line}:1`.trim();
  });
  return [`stackDepth:${lines.length}`, ...lines].join("\t");
}

let isReadingStack = false;
/// Whether `pattern` fits the calls that led here.
function matchesStack(pattern) {
  // Reading it uses functions a rule may watch itself.
  if (isReadingStack) return false;
  isReadingStack = true;
  try {
    return matchNeedle(pattern, callStack());
  } finally {
    isReadingStack = false;
  }
}

function extraOptions(args, startIndex) {
  const options = {};
  // AdGuard's lists leave arguments empty that only their scriptlets have.
  while (startIndex < args.length && !args[startIndex]) startIndex += 1;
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

/// Runs `fn` when uBlock Origin's `runAt` says: at once, when the page has been read, or when everything on it has loaded.
function runAt(moment, fn) {
  if (["complete", "idle", "3"].includes(moment) && document.readyState !== "complete") {
    globalThis.addEventListener("load", () => fn(), { once: true });
  } else if (["interactive", "end", "2"].includes(moment)) {
    whenInteractive(fn);
  } else {
    fn();
  }
}
