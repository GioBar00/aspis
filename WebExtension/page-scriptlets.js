/* The scriptlets, which run among the page's own scripts.
 * `scripts/build-page-scriptlets.sh` makes `WebExtension/page-scriptlets.js` from this file, `shared` and `groups`: a page
 * gets one function, but each group stands alone. Change the files in `Scriptlets`, never the result.
 *
 * Only the functions below can run. Filter lists supply a scriptlet
 * name and string arguments; no JavaScript text from a list is ever evaluated.
 *
 * The same `executeScriptlets` function reaches pages two ways:
 * - At `document_start`: the service worker registers this file together with a generated
 *   `snapshot/shard-*.js`, which holds the rules. The shard takes the function over from here.
 * - Later, for rules the snapshot does not cover (newer list rules, custom rules), through
 *   `scripting.executeScript({ world: "MAIN", injectImmediately: true, func: self.__aspisExecuteScriptlets })`.
 * So the function must stay self-contained: no references to anything outside its own body.
 * A group may use what is in `shared`, but nothing of another group.
 *
 * Wrapped natives are replaced with `Proxy` objects, as uBlock Origin does, so `toString()` still
 * reports native code. A determined page can still detect changes to the objects it inspects.
 *
 * Copyright (C) 2026 Giovanni Barbiero. GPL-3.0-or-later, with the additional terms in COPYRIGHT.md.
 * Contains functions ported from uBlock Origin (https://github.com/gorhill/uBlock) and changed for Aspis in 2026:
 * Copyright (C) 2019-present Raymond Hill and contributors, GPL-3.0-or-later. See NOTICE.txt.
 */
(() => {
  "use strict";

  function executeScriptlets(invocations) {
    "use strict";

    if (!Array.isArray(invocations) || invocations.length === 0) {
      return [];
    }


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

/* Watching and setting properties of the page, such as `app.ads.enabled`. */

// `set-constant` values, as in uBlock Origin. Free strings need `trusted-set-constant`.
function parseConstantValue(raw) {
  switch (raw) {
    case "undefined": return undefined;
    case "false": return false;
    case "true": return true;
    case "null": return null;
    case "": case "''": case "\"\"": case "emptyStr": return "";
    case "emptyObj": case "{}": return {};
    case "emptyArr": case "[]": return [];
    case "noopFunc": case "()=>{}": return function () {};
    case "trueFunc": return function () { return true; };
    case "falseFunc": return function () { return false; };
    case "throwFunc": return function () { throw new _Error(); };
    case "noopPromiseResolve": return function () { return _Promise.resolve(); };
    case "noopPromiseReject": return function () { return _Promise.reject(); };
    case "yes": case "no": return raw;
    default: {
      if (/^-?\d+$/.test(raw)) {
        const n = _Number(raw);
        if (_Math.abs(n) <= 0x7FFF) return n;
      }
      return INVALID;
    }
  }
}

function isObjectLike(value) {
  return Boolean(value) && (typeof value === "object" || typeof value === "function");
}

/// Like `parseConstantValue`, but also any text, and JSON after `json:` or in `{ "value": … }`. For trusted lists only.
function parseTrustedValue(raw) {
  const known = parseConstantValue(raw);
  if (known !== INVALID) return known;
  try {
    if (raw.startsWith("json:")) return _jsonParse(raw.slice(5));
    if (raw.startsWith("{") && raw.endsWith("}")) return _jsonParse(raw).value;
  } catch {
    return INVALID;
  }
  return raw;
}

/// The getter and setter behind `owner[prop]`, its own or inherited ones such as `document.cookie` has. Undefined for a plain value.
function accessorOf(owner, prop) {
  for (let at = owner; isObjectLike(at); at = _getPrototypeOf(at)) {
    const found = _getOwnPropertyDescriptor(at, prop);
    if (found) return found.get || found.set ? found : undefined;
  }
  return undefined;
}

/// Calls `install(owner, prop)` for the last name of `chain`, and again whenever the page makes a missing object on the way.
function watchChain(chain, install) {
  const parts = chain.split(".").filter(Boolean);
  if (parts.length === 0) return;

  function walk(obj, idx) {
    if (!isObjectLike(obj)) return;
    const prop = parts[idx];
    if (idx === parts.length - 1) {
      install(obj, prop);
      return;
    }

    let current = obj[prop];
    if (isObjectLike(current)) {
      walk(current, idx + 1);
    } else {
      // Another trap may watch this property already, such as the YouTube script's, or it is the browser's own, such as
      // `document.body` before there is one: it keeps working.
      const earlier = accessorOf(obj, prop);
      try {
        _defineProperty(obj, prop, {
          configurable: true,
          get() { return earlier?.get ? earlier.get.call(this) : current; },
          set(nextVal) {
            if (earlier?.set) earlier.set.call(this, nextVal);
            current = nextVal;
            // An earlier abort trap in the new object throws when it is read here. The page must not see that.
            try { walk(nextVal, idx + 1); } catch {}
          }
        });
      } catch {}
    }
  }

  walk(globalThis, 0);
}

function setConstantChain(chain, constantVal) {
  watchChain(chain, (owner, prop) => {
    try {
      _defineProperty(owner, prop, {
        configurable: true,
        get() { return constantVal; },
        set() {}
      });
    } catch {}
  });
}

/// Aborts the script that reads the last name of `chain` while `onRead` returns true, or writes it while `onWrite` does.
function installAbortTrap(chain, onRead, onWrite) {
  installErrorSilencer();
  watchChain(chain, (owner, prop) => {
    const native = accessorOf(owner, prop);
    let value = native ? undefined : owner[prop];
    try {
      _defineProperty(owner, prop, {
        configurable: true,
        get() {
          if (onRead()) abort();
          return native ? native.get?.call(this ?? owner) : value;
        },
        set(next) {
          if (onWrite()) abort();
          if (native) native.set?.call(this ?? owner, next);
          else value = next;
        }
      });
    } catch {}
  });
}

/* Requests the page makes with `fetch` and `XMLHttpRequest`: which ones a rule means, and editing their answers. */

// `propsToMatch`, as in uBlock Origin: space-separated `name:pattern` pairs, all of which must
// match. A token without a known property name matches the URL.
const REQUEST_PROPS = [
  "url", "method", "headers", "body", "mode", "credentials", "cache", "redirect", "referrer",
  "referrerPolicy", "integrity", "keepalive", "signal", "priority", "async", "user", "password"
];
function parsePropsToMatch(raw) {
  const text = String(raw ?? "").trim();
  if (text === "") return null;
  const props = new Map();
  for (const token of text.split(/\s+/)) {
    if (!token) continue;
    const idx = token.indexOf(":");
    const name = idx > 0 ? token.slice(0, idx) : "";
    if (name && REQUEST_PROPS.includes(name)) {
      props.set(name, token.slice(idx + 1));
    } else {
      props.set("url", token);
    }
  }
  return props;
}

function matchProps(props, details) {
  if (!props) return true;
  for (const [name, pattern] of props) {
    const value = details[name];
    if (value === undefined || value === null) {
      if (pattern === "" || pattern === "*") continue;
      return false;
    }
    if (!matchNeedle(pattern, value)) return false;
  }
  return true;
}

function fetchDetails(callArgs) {
  const input = callArgs[0];
  const init = callArgs[1];
  const details = {};
  if (typeof Request !== "undefined" && input instanceof Request) {
    // Read with the browser's own getters: a page can give the object itself another `url`, and YouTube does,
    // to see whether a blocker edits an answer that is not what the request claims.
    for (const name of REQUEST_PROPS) {
      try {
        const value = _getOwnPropertyDescriptor(Request.prototype, name)?.get?.call(input);
        if (value !== undefined) details[name] = value;
      } catch {}
    }
  } else {
    details.url = String(input ?? "");
  }
  if (init && typeof init === "object") {
    for (const name of REQUEST_PROPS) {
      if (name !== "url" && init[name] !== undefined) details[name] = init[name];
    }
  }
  details.method = String(details.method || "GET").toUpperCase();
  try {
    if (typeof location !== "undefined" && details.url) {
      details.url = new URL(details.url, location.href).href;
    }
  } catch {}
  return details;
}

// Response-editing scriptlets take `propsToMatch, <props>` pairs among their extra arguments;
// older lists put the URL pattern positionally.
function extraPropsToMatch(args, startIndex) {
  for (let i = startIndex; i < args.length; i++) {
    const raw = String(args[i] ?? "").trim();
    if (!raw) continue;
    if (raw === "propsToMatch") return parsePropsToMatch(args[i + 1]);
    if (raw === "stackToMatch") {
      i += 1;
      continue;
    }
    return parsePropsToMatch(raw);
  }
  return null;
}

function cloneResponsePreservingMetadata(body, original) {
  const next = new Response(body, {
    status: original.status,
    statusText: original.statusText,
    headers: original.headers
  });
  try {
    if (original.url) {
      _defineProperty(next, "url", { value: original.url, configurable: true });
    }
    if (original.type) {
      _defineProperty(next, "type", { value: original.type, configurable: true });
    }
  } catch {}
  return next;
}

/// What each XMLHttpRequest was opened with.
function rememberXHR() {
  const requests = new _WeakMap();
  wrapApply(XMLHttpRequest.prototype, "open", (target, thisArg, callArgs) => {
    forgetAnswer(thisArg);
    requests.set(thisArg, { method: String(callArgs[0] ?? "GET").toUpperCase(), url: String(callArgs[1] ?? "") });
    return callNative(target, thisArg, callArgs);
  });
  return requests;
}

const ANSWER_FIELDS = ["readyState", "status", "statusText", "responseText", "response", "responseURL"];
/// Makes `xhr` look as if `body` had come from `url`.
function describeAnswer(xhr, url, body) {
  let response = body;
  if (xhr.responseType === "json") {
    try { response = _jsonParse(body); } catch { response = null; }
  }
  const values = [4, 200, "OK", body, response, url];
  ANSWER_FIELDS.forEach((key, index) => {
    try { _defineProperty(xhr, key, { value: values[index], configurable: true }); } catch {}
  });
}

/// A page can open the same object again for another address, and then the browser's own values count.
function forgetAnswer(xhr) {
  for (const key of ANSWER_FIELDS) {
    try { delete xhr[key]; } catch {}
  }
}

function emitAll(xhr, types) {
  for (const type of types) {
    try {
      if (typeof xhr.dispatchEvent === "function" && typeof Event === "function") {
        xhr.dispatchEvent(new Event(type));
      } else if (typeof xhr["on" + type] === "function") {
        xhr["on" + type]({ type });
      }
    } catch {}
  }
}

// Gives the page `edit(answer)` for the XHR requests that match `props`. The answer is a string or a parsed object.
function editXHRResponses(props, edit) {
  if (typeof XMLHttpRequest === "undefined") return false;
  const proto = XMLHttpRequest.prototype;
  const requests = rememberXHR();
  for (const name of ["responseText", "response"]) {
    const native = _getOwnPropertyDescriptor(proto, name)?.get;
    if (!native) continue;
    _defineProperty(proto, name, {
      configurable: true,
      get() {
        const raw = native.call(this);
        const request = requests.get(this);
        if (raw === undefined || raw === null || request === undefined || !matchProps(props, request)) return raw;
        try {
          return edit(raw);
        } catch {
          return raw;
        }
      }
    });
  }
  return true;
}

// Gives the page `edit(text, response)` for the answers to `fetch` that match `props`, or the answer itself if that fails.
function editFetchResponses(props, edit) {
  return wrapApply(globalThis, "fetch", (target, thisArg, callArgs) => {
    const details = fetchDetails(callArgs);
    const pending = callNative(target, thisArg, callArgs);
    if (!matchProps(props, details)) return pending;
    return _Promise.resolve(pending).then(async (response) => {
      try {
        return edit(await response.clone().text(), response);
      } catch {
        return response;
      }
    });
  });
}

/* Holding back timers of the page. */

function matchDelayFilter(delayFilter, actualDelay) {
  if (delayFilter === undefined || delayFilter === "" || delayFilter === "*") return true;
  const normalized = String(delayFilter).trim();
  const actualNum = _Number(actualDelay) || 0;
  if (normalized.startsWith("!")) {
    const target = _Number(normalized.slice(1));
    return _Number.isFinite(target) ? actualNum !== target : true;
  }
  const target = _Number(normalized);
  if (_Number.isFinite(target)) {
    return actualNum === target;
  }
  return String(actualDelay ?? 0) === normalized;
}

function preventTimer(prop, args) {
  const needle = args[0] || "";
  const delayFilter = args[1] || "";
  return wrapApply(globalThis, prop, (target, thisArg, callArgs) => {
    if (matchDelayFilter(delayFilter, callArgs[1]) && matchNeedle(needle, callArgs[0])) {
      return 0;
    }
    return callNative(target, thisArg, callArgs);
  });
}

    // The names are those of `AuditedScriptlet` in Swift. A test compares them.
    const SCRIPTLETS = Object.create(null);
    const define = (scriptlets) => {
      for (const name of _keys(scriptlets)) SCRIPTLETS[name] = scriptlets[name];
    };

{

/* Calls of the page to any function: refuse some, or change what goes in and what comes out. For trusted lists only.
 * Swift refuses rules that would hand a function text to run as code. */

/// `repl:/pattern/replacement/`, or a value as for `trusted-set-constant`. Null if it is neither.
function argumentChange(raw) {
  if (raw.startsWith("repl:")) {
    const parts = /^\/((?:\\.|[^\\/])+)\/((?:\\.|[^\\/])*)\/([a-z]*)$/s.exec(raw.slice(5));
    if (!parts) return null;
    const pattern = new _RegExp(parts[1], parts[3]);
    const replacement = parts[2].replaceAll("\\/", "/");
    return (value) => typeof value === "string" ? value.replace(pattern, replacement) : value;
  }
  const value = parseTrustedValue(raw);
  return value === INVALID ? null : () => value;
}

/// The arguments a rule of trusted-suppress-native-method means, separated by `|`: text or a pattern, with or without quotes around it,
/// a value such as `null` or `5`, or JSON of which an object must have every part. An empty one fits anything.
function readSignature(text) {
  const parts = text.match(/\s*(?:"(?:\\.|[^"\\])*"|\/(?:\\.|\[(?:\\.|[^\]\\])*\]|[^/\\[])+\/[a-z]*|\{.*?\}(?=\s*(?:\||$))|\[.*?\](?=\s*(?:\||$))|[^|]*)\s*(?:\||$)/gs) ?? [];
  // The pattern above also finds the empty text at the end.
  if (parts.length > 1 && parts.at(-1) === "" && !parts.at(-2).endsWith("|")) parts.pop();
  return parts.map((part) => {
    const raw = part.replace(/\|$/, "").trim();
    if (raw === "") return () => true;
    if (raw === '""') return (value) => value === "";
    if (/^(?:true|false|null|-?\d+(?:\.\d+)?)$/.test(raw)) return (value) => value === _jsonParse(raw);
    if (raw === "undefined") return (value) => value === undefined;
    if (/^[{[]/.test(raw)) {
      const wanted = _jsonParse(raw);
      return (value) => hasParts(value, wanted);
    }
    const pattern = toRegex(/^".*"$/s.test(raw) ? raw.slice(1, -1) : raw);
    return (value) => testAnew(pattern, String(value));
  });
}

function hasParts(value, wanted) {
  if (_isArray(wanted)) return _isArray(value) && wanted.every((item) => value.some((candidate) => hasParts(candidate, item)));
  if (wanted && typeof wanted === "object") return isObjectLike(value) && _keys(wanted).every((key) => hasParts(value[key], wanted[key]));
  return typeof wanted === "string" ? typeof value === "string" && value.includes(wanted) : value === wanted;
}

/// What a refused call gives back. `new` must give an object.
function nothing(call) {
  return call.isNew ? {} : undefined;
}

define({
  // trusted-replace-argument(method, position or `this`, value), and `condition` for what must be there before
  "trusted-replace-argument"(args) {
    const change = argumentChange(args[2] ?? "");
    const { condition } = extraOptions(args, 3);
    const position = _Number(args[1] || "x");
    if (!change || (args[1] !== "this" && !_Number.isInteger(position))) return false;
    return wrapCalls(args[0], (call) => {
      if (args[1] === "this") {
        if (matchNeedle(condition, call.self)) call.self = change(call.self);
      } else {
        const index = position < 0 ? call.args.length + position : position;
        if (index >= 0 && matchNeedle(condition, call.args[index])) call.args[index] = change(call.args[index]);
      }
      return call.run();
    });
  },

  // trusted-replace-outbound-text(method, pattern, replacement), with `condition` and `encoding, base64`
  "trusted-replace-outbound-text"(args) {
    if (!args[1]) return false;
    const pattern = toRegex(args[1]);
    const { condition, encoding } = extraOptions(args, 3);
    let replacement = args[2] ?? "";
    if (replacement.startsWith("json:")) replacement = String(_jsonParse(replacement.slice(5)));
    return wrapCalls(args[0], (call) => {
      const result = call.run();
      if (typeof result !== "string") return result;
      try {
        const text = encoding === "base64" ? atob(result) : result;
        if (!matchNeedle(condition, text)) return result;
        const next = text.replace(pattern, replacement);
        return encoding === "base64" ? btoa(next) : next;
      } catch {
        return result;
      }
    });
  },

  // trusted-suppress-native-method(method, signature, `abort` or `prevent`, pattern for the calls that led there)
  "trusted-suppress-native-method"(args) {
    if (!args[1]) return false;
    const signature = readSignature(args[1]);
    const how = args[2] || "abort";
    if (how !== "abort" && how !== "prevent") return false;
    installErrorSilencer();
    return wrapCalls(args[0], (call) => {
      let fits = false;
      try {
        fits = signature.every((test, index) => test(call.args[index])) && (!args[3] || matchesStack(args[3]));
      } catch {}
      if (!fits) return call.run();
      if (how === "abort") abort();
      return nothing(call);
    });
  },

  // trusted-override-element-method(method, selector, `throw` or a value of set-constant)
  "trusted-override-element-method"(args) {
    const answer = args[2] ? parseConstantValue(args[2]) : undefined;
    if (answer === INVALID && args[2] !== "throw") return false;
    installErrorSilencer();
    return wrapCalls(args[0], (call) => {
      if (args[1] && !isMatch(call.self, args[1])) return call.run();
      if (args[2] === "throw") abort();
      return answer;
    });
  }
});
}
{

/* The page itself: remove texts, attributes and classes, and clean links. */

function escapeCSSIdent(ident) {
  if (typeof CSS !== "undefined" && typeof CSS.escape === "function") {
    return CSS.escape(ident);
  }
  return String(ident).replace(/([^\w-])/g, "\\$1");
}

function createThrottledRunner(fn) {
  let scheduled = false;
  return () => {
    if (scheduled) return;
    scheduled = true;
    const run = () => {
      scheduled = false;
      fn();
    };
    if (_requestAnimationFrame) _requestAnimationFrame(run);
    else if (_setTimeout) _setTimeout(run, 50);
    else run();
  };
}

/// Runs `fn` again after elements were added or what `attributes` names changed: at most once for each picture drawn, or `isInstant`.
/// Returns how to stop it.
function runOnChanges(fn, attributes, isInstant) {
  if (typeof MutationObserver === "undefined") return () => {};
  const observer = new MutationObserver(isInstant ? () => fn() : createThrottledRunner(fn));
  observer.observe(document.documentElement || document, { ...attributes, childList: true, subtree: true });
  return () => observer.disconnect();
}

/// The third argument of remove-attr and remove-class, words with spaces between them. Aspis goes on by itself, as with `stay`.
/// `asap` does not wait for the next picture. `complete` waits for everything to load, and then runs once unless `stay` is there, too.
/// `quitAfter` (in milliseconds after the page has been read) ends it.
function keepRemoving(remove, attributes, args) {
  const words = (args[2] || "").split(/\s+/);
  const quitAfter = _Number(extraOptions(args, 3).quitAfter) || 0;
  const waits = words.includes("complete");
  runAt(waits ? "complete" : "", () => {
    remove();
    if (waits && !words.includes("stay")) return;
    const stop = runOnChanges(remove, { attributes: true, attributeFilter: attributes }, words.includes("asap"));
    if (quitAfter > 0) whenInteractive(() => _setTimeout(stop, quitAfter));
  });
}

/// set-attr and trusted-set-attr. `valueFor(element)` gives the value, or null to leave it as it is.
function keepSetting(selector, name, valueFor, attributes) {
  const set = () => {
    try {
      for (const element of document.querySelectorAll(selector)) {
        const value = valueFor(element);
        if (value !== null && element.getAttribute(name) !== value) element.setAttribute(name, value);
      }
    } catch {}
  };
  whenInteractive(() => {
    set();
    runOnChanges(set, { attributes: true, attributeFilter: attributes });
  });
}

/// Attributes whose value is a script. No list may write those.
function holdsCode(name) {
  return /^(?:on.*|srcdoc)$/i.test(name);
}

define({
  // uBlock Origin's remove-node-text (replaceNodeTextFn with an empty pattern): empties matching
  // nodes, honours `includes`/`condition`/`excludes`, and stops watching once the page is
  // interactive unless `stay` or `quitAfter` (ms) says otherwise.
  "remove-node-text"(args) {
    if (typeof document === "undefined") return false;
    const rawNodeName = args[0] || "";
    if (!rawNodeName) return false;
    const extra = { includes: args[1] || "", ...extraOptions(args, 2) };
    const nodeLiteral = /^\/(.+)\/([dgimsuvy]*)$/.exec(rawNodeName);
    let reNodeName = null;
    try {
      reNodeName = nodeLiteral ? new _RegExp(nodeLiteral[1], nodeLiteral[2].includes("i") ? nodeLiteral[2] : nodeLiteral[2] + "i") : null;
    } catch {
      return false;
    }
    const nodeNameMatches = (node) => reNodeName
      ? testAnew(reNodeName, node.nodeName)
      : String(node.nodeName).toLowerCase() === rawNodeName.toLowerCase();
    const includes = extra.includes || extra.condition || "";
    const reIncludes = includes ? toRegex(includes, true, "ms") : null;
    const reExcludes = extra.excludes ? toRegex(extra.excludes, true, "ms") : null;

    const handleNode = (node) => {
      const before = node.textContent || "";
      if (reIncludes && !testAnew(reIncludes, before)) return;
      if (reExcludes && testAnew(reExcludes, before)) return;
      node.textContent = "";
    };
    const handleTree = (root) => {
      if (!root || typeof document.createTreeWalker !== "function" || typeof NodeFilter === "undefined") return;
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
      const current = document.currentScript;
      for (let node = walker.nextNode(); node !== null; node = walker.nextNode()) {
        if (node === current) continue;
        if (nodeNameMatches(node)) handleNode(node);
        else if (node.nodeName === "TEMPLATE") handleTree(node.content);
      }
    };
    handleTree(document.documentElement);
    if (typeof MutationObserver === "undefined") return true;

    const handleMutations = (mutations) => {
      for (const mutation of mutations) {
        for (const node of mutation.addedNodes || []) {
          if (nodeNameMatches(node)) handleNode(node);
          else if (node.nodeName === "TEMPLATE") handleTree(node.content);
        }
      }
    };
    const observer = new MutationObserver(handleMutations);
    observer.observe(document, { childList: true, subtree: true });
    if (extra.stay) return true;
    const stop = () => {
      handleMutations(observer.takeRecords());
      observer.disconnect();
    };
    whenInteractive(() => {
      const quitAfter = _Number(extra.quitAfter) || 0;
      if (quitAfter === 0 || !_setTimeout) stop();
      else _setTimeout(stop, quitAfter);
    });
    return true;
  },

  // remove-html(selector, text, …): an HTML filter (`##^script:has-text(ads)`). Takes the elements out while the page is being read. The
  // browser tells what is new before it runs a script, and does not run one that is no longer there.
  "remove-html"(args) {
    if (typeof document === "undefined" || typeof MutationObserver === "undefined" || !args[0]) return false;
    const patterns = args.slice(1).map((text) => toRegex(text));
    const check = (node) => {
      if (node?.nodeType === 1 && isMatch(node, args[0]) && patterns.every((pattern) => testAnew(pattern, node.textContent))) node.remove();
    };
    const handle = (mutations) => {
      for (const { target, addedNodes } of mutations) {
        // Text can come in pieces.
        check(target.nodeType === 3 ? target.parentNode : target);
        addedNodes.forEach(check);
      }
    };
    const checkAll = () => {
      try { document.querySelectorAll(args[0]).forEach(check); } catch {}
    };
    checkAll();
    const observer = new MutationObserver(handle);
    observer.observe(document, { childList: true, characterData: true, subtree: true });
    // Only what the page came with.
    whenInteractive(() => {
      observer.disconnect();
      checkAll();
    });
    return true;
  },

  "remove-attr"(args) {
    if (typeof document === "undefined") return false;
    const attrs = (args[0] || "").split("|").map((a) => a.trim()).filter(Boolean);
    const selector = args[1] || attrs.map((a) => `[${escapeCSSIdent(a)}]`).join(",");
    if (!attrs.length || !selector) return false;
    const clean = () => {
      try {
        for (const el of document.querySelectorAll(selector)) {
          for (const attr of attrs) {
            if (el.hasAttribute(attr)) el.removeAttribute(attr);
          }
        }
      } catch {}
    };
    keepRemoving(clean, attrs, args);
    return true;
  },

  "remove-class"(args) {
    if (typeof document === "undefined") return false;
    const classes = (args[0] || "").split("|").map((c) => c.trim()).filter(Boolean);
    const selector = args[1] || classes.map((c) => `.${escapeCSSIdent(c)}`).join(",");
    if (!classes.length || !selector) return false;
    const clean = () => {
      try {
        for (const el of document.querySelectorAll(selector)) {
          for (const cls of classes) {
            if (el.classList?.contains(cls)) el.classList.remove(cls);
          }
        }
      } catch {}
    };
    keepRemoving(clean, ["class"], args);
    return true;
  },

  // set-attr(selector, name, value): only uBlock Origin's safe values, or `[other]` for the value of another attribute.
  "set-attr"(args) {
    const [selector, name, value = ""] = args;
    if (typeof document === "undefined" || !selector || !name || holdsCode(name)) return false;
    const other = /^\[([^\]]+)\]$/.exec(value)?.[1];
    if (!other && !["", "true", "false"].includes(value) && !(/^\d+$/.test(value) && _Number(value) <= 0x7FFF)) return false;
    keepSetting(selector, name, (element) => {
      if (!other) return value;
      const copied = element.getAttribute(other);
      return copied === null || /^\s*javascript:/i.test(copied) ? null : copied;
    }, other ? [name, other] : [name]);
    return true;
  },

  // trusted-set-attr(selector, name, value)
  "trusted-set-attr"(args) {
    const [selector, name, value = ""] = args;
    if (typeof document === "undefined" || !selector || !name || holdsCode(name)) return false;
    keepSetting(selector, name, () => value, [name]);
    return true;
  },

  // prevent-innerHTML(selector, pattern)
  "prevent-innerHTML"(args) {
    const native = typeof Element === "undefined" ? undefined : _getOwnPropertyDescriptor(Element.prototype, "innerHTML");
    if (!native?.set || (!args[0] && !args[1])) return false;
    _defineProperty(Element.prototype, "innerHTML", {
      ...native,
      set(value) {
        if ((args[0] && !isMatch(this, args[0])) || !matchNeedle(args[1], String(value))) native.set.call(this, value);
      }
    });
    return true;
  },

  // prevent-dialog(selector): closes every `<dialog>`, or only those the selector fits.
  "prevent-dialog"(args) {
    if (typeof document === "undefined") return false;
    const close = () => {
      try {
        for (const dialog of document.querySelectorAll(`dialog${args[0] || ""}`)) {
          if (dialog.open) dialog.close();
        }
      } catch {}
    };
    close();
    runOnChanges(close, { attributes: true, attributeFilter: ["open"] });
    return true;
  },

  // href-sanitizer(selector, source): source is `text` (default), `?param` or `[attribute]`.
  "href-sanitizer"(args) {
    if (typeof document === "undefined" || !args[0]) return false;
    const selector = args[0];
    const source = args[1] || "text";
    const attribute = /^\[([^\]]+)\]$/.exec(source)?.[1] || "";
    if (source !== "text" && !source.startsWith("?") && !attribute) return false;
    const sanitize = () => {
      try {
        for (const a of document.querySelectorAll(selector)) {
          let cleanURL = "";
          if (source.startsWith("?")) {
            const base = (typeof location !== "undefined" && location.href) ? location.href : "https://example.invalid/";
            const u = new URL(a.href, base);
            cleanURL = u.searchParams.get(source.slice(1)) || "";
          } else if (attribute) {
            cleanURL = (a.getAttribute(attribute) || "").trim();
          } else {
            cleanURL = (a.textContent || "").trim();
          }
          if (/^https?:\/\//i.test(cleanURL) && a.href !== cleanURL) {
            a.href = cleanURL;
          }
        }
      } catch {}
    };
    if (document.readyState === "loading" && typeof document.addEventListener === "function") {
      document.addEventListener("DOMContentLoaded", sanitize, { once: true });
    } else {
      sanitize();
    }
    runOnChanges(sanitize);
    return true;
  },

  "preserve-scrolling"() {
    if (typeof document === "undefined") return false;
    const unlockClasses = ["modal--activeNoScroll", "cookielaw-blur-background", "no-scroll", "noscroll"];
    const restore = () => {
      for (const el of [document.documentElement, document.body]) {
        if (!el) continue;
        if (el.style?.overflow === "hidden" || el.style?.overflowY === "hidden") {
          el.style.setProperty("overflow-y", "auto", "important");
        }
        for (const cls of unlockClasses) {
          if (el.classList?.contains(cls)) el.classList.remove(cls);
        }
      }
    };
    if (typeof MutationObserver !== "undefined") {
      const throttled = createThrottledRunner(restore);
      const obs = new MutationObserver(throttled);
      if (document.documentElement) {
        obs.observe(document.documentElement, { attributes: true, attributeFilter: ["style", "class"] });
      }
      if (document.body) {
        obs.observe(document.body, { attributes: true, attributeFilter: ["style", "class"] });
      } else if (typeof document.addEventListener === "function") {
        document.addEventListener("DOMContentLoaded", () => {
          if (document.body) {
            obs.observe(document.body, { attributes: true, attributeFilter: ["style", "class"] });
          }
          restore();
        }, { once: true });
      }
    }
    restore();
    return true;
  }
});
}
{

/* Known scripts that look for ad blockers: stand-ins that find none. */

define({
  "bab-defuser"() {
    return preventTimer("setTimeout", ["BlockAdBlock"]);
  },

  "fuckadblock-defuser"() {
    const noopFab = function () {};
    noopFab.prototype = {
      check() { return false; },
      clearEvent() {},
      emitEvent() { return this; },
      on(detected, fn) { if (!detected && typeof fn === "function") fn(); return this; },
      onDetected() { return this; },
      onNotDetected(fn) { if (typeof fn === "function") fn(); return this; },
      setOption() { return this; }
    };
    const instance = new noopFab();
    setConstantChain("FuckAdBlock", noopFab);
    setConstantChain("BlockAdBlock", noopFab);
    setConstantChain("fuckAdBlock", instance);
    setConstantChain("blockAdBlock", instance);
    return true;
  },

  // For pages that ask whether the script of PopAds has run.
  "popads-dummy"() {
    setConstantChain("PopAds", {});
    setConstantChain("popns", {});
    return true;
  },

  "popads.net"() {
    installAbortTrap("PopAds", () => false, () => true);
    installAbortTrap("popns", () => false, () => true);
    return true;
  }
});
}
{

/* JSON and other objects of the page: remove what is an ad from them. */

// Port of uBlock Origin's `objectFindOwnerFn`. Path segments:
// `*` or `{}` every own value, `[]` every array item, `[-]` / `{-}` remove the array items /
// object values in which the rest of the path exists.
function findOwner(root, path, prune) {
  let owner = root;
  let chain = path;
  for (;;) {
    if (typeof owner !== "object" || owner === null) return false;
    const pos = chain.indexOf(".");
    if (pos === -1) {
      if (!prune) return _hasOwn.call(owner, chain);
      let modified = false;
      if (chain === "*") {
        for (const key of _keys(owner)) {
          delete owner[key];
          modified = true;
        }
      } else if (_hasOwn.call(owner, chain)) {
        delete owner[chain];
        modified = true;
      }
      return modified;
    }
    const prop = chain.slice(0, pos);
    const next = chain.slice(pos + 1);
    let found = false;
    if (prop === "[-]" && _isArray(owner)) {
      let i = owner.length;
      while (i--) {
        if (!findOwner(owner[i], next, false)) continue;
        owner.splice(i, 1);
        found = true;
      }
      return found;
    }
    if (prop === "{-}" && owner instanceof Object) {
      for (const key of _keys(owner)) {
        if (!findOwner(owner[key], next, false)) continue;
        delete owner[key];
        found = true;
      }
      return found;
    }
    if ((prop === "[]" && _isArray(owner)) || ((prop === "{}" || prop === "*") && owner instanceof Object)) {
      for (const key of _keys(owner)) {
        if (findOwner(owner[key], next, prune)) found = true;
      }
      return found;
    }
    if (!_hasOwn.call(owner, prop)) return false;
    owner = owner[prop];
    chain = next;
  }
}

function pruneObjectByPaths(obj, pathsStr, needlePathsStr) {
  if (!obj || typeof obj !== "object") return obj;
  const paths = String(pathsStr || "").split(/ +/).filter(Boolean);
  if (paths.length === 0) return obj;
  const needles = String(needlePathsStr || "").split(/ +/).filter(Boolean);
  for (const needle of needles) {
    if (!findOwner(obj, needle, false)) return obj;
  }
  for (const path of paths) {
    findOwner(obj, path, true);
  }
  return obj;
}

// uBlock Origin's JSONPath, written from its documentation (wiki page "uBO-flavored JSONPath") and the rules in use.
// Returns `edit(value, isShared)`, or null for a query Aspis does not support. `edit` gives undefined when nothing
// matched; it edits a copy when `isShared`. Queries only choose properties and plain values: `=call(...)`, which
// names a function to call, is refused. `JSONPathSyntax` in Swift must accept the same queries.
function compileJSONPath(source, trusted) {
  const isRFC = source.startsWith("v2:");
  const text = isRFC ? source.slice(3) : source;
  let at = 0;
  const take = (rx) => {
    rx.lastIndex = at;
    const match = rx.exec(text);
    if (match) at = rx.lastIndex;
    return match;
  };
  const refuse = () => { throw new _Error("unsupported query"); };
  const need = (rx) => take(rx) || refuse();
  const STRING = /"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'/y;
  const REGEX = /\/((?:[^\/\\\[]|\\.|\[(?:[^\]\\]|\\.)*\])+)\/([imsu]*)/y;
  const string = (raw) => raw[0] === "\"" ? _jsonParse(raw) : raw.slice(1, -1).replace(/\\(.)/g, "$1");
  const pattern = (match) => new _RegExp(match[1], match[2]);

  // Selectors give the keys they choose in an object or array.
  const everyKey = (value) => _keys(value);
  const named = (names) => (value) => names.filter((n) => _hasOwn.call(value, n) && (!_isArray(value) || /^\d+$/.test(n)));
  const matching = (rx) => (value) => _isArray(value) ? [] : _keys(value).filter((key) => rx.test(key));
  const indexed = (index) => (value) => {
    const i = index < 0 && _isArray(value) ? value.length + index : index;
    return _isArray(value) && i >= 0 && i < value.length ? [String(i)] : [];
  };

  function readFilter() {
    const negated = Boolean(take(/!/y));
    // `[?@.a]` chooses children, as in RFC 9535. The older `[?.a]` tests the node itself.
    const ofChildren = Boolean(take(/@/y));
    if (!ofChildren && isRFC) refuse();
    const path = readSteps(true);
    if (!ofChildren && path.length === 0) refuse();
    let test = null;
    const operator = take(/==|!=|<=|>=|\^=|\$=|\*=|<|>/y)?.[0];
    if (operator) {
      if (operator === "!=" && !ofChildren) refuse();
      const raw = need(/"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|-?\d+(?:\.\d+)?|true|false|null/y)[0];
      const wanted = /^["']/.test(raw) ? string(raw) : _jsonParse(raw);
      const isText = typeof wanted === "string";
      test = {
        "==": (v) => v === wanted,
        "!=": (v) => v === wanted,
        "<": (v) => typeof v === typeof wanted && v < wanted,
        ">": (v) => typeof v === typeof wanted && v > wanted,
        "<=": (v) => typeof v === typeof wanted && v <= wanted,
        ">=": (v) => typeof v === typeof wanted && v >= wanted,
        "^=": (v) => isText && typeof v === "string" && v.startsWith(wanted),
        "$=": (v) => isText && typeof v === "string" && v.endsWith(wanted),
        "*=": (v) => isText && typeof v === "string" && v.includes(wanted)
      }[operator];
    } else if (take(/=/y)) {
      const rx = pattern(need(REGEX));
      test = (v) => typeof v === "string" && rx.test(v);
    }
    const expected = negated === (operator === "!=");
    const passes = (node) => select(node, path).some((n) => !test || test(n.owner[n.key])) === expected;
    return { passes, ofChildren };
  }

  function readSteps(insideFilter) {
    const steps = [];
    while (at < text.length) {
      const dots = take(/\.\.?/y)?.[0] || "";
      const deep = dots === "..";
      let match;
      if (take(/\[/y)) {
        if (!insideFilter && take(/\?/y)) {
          const filter = readFilter();
          if (dots && !(deep && filter.ofChildren)) refuse();
          steps.push({ deep, choose: filter.ofChildren ? everyKey : null, passes: filter.passes });
        } else if (take(/\*/y)) {
          steps.push({ deep, choose: everyKey });
        } else if ((match = take(/-?\d+/y))) {
          steps.push({ deep, choose: indexed(_Number(match[0])) });
        } else if ((match = take(REGEX))) {
          steps.push({ deep, choose: matching(pattern(match)) });
        } else {
          const names = [string(need(STRING)[0])];
          while (take(/,/y)) names.push(string(need(STRING)[0]));
          steps.push({ deep, choose: named(names) });
        }
        need(/\]/y);
      } else if (!dots) {
        break;
      } else if (take(/\*(?!=)/y)) {
        steps.push({ deep, choose: everyKey });
      } else if ((match = take(REGEX))) {
        steps.push({ deep, choose: matching(pattern(match)) });
      } else {
        steps.push({ deep, choose: named([need(/(?:[\p{L}\p{N}_-]|\$(?!=))+/uy)[0]]) });
      }
    }
    return steps;
  }

  // A node is a property of its owner, so that it can be removed or replaced.
  function children(node, choose) {
    const value = node.owner[node.key];
    if (!value || typeof value !== "object") return [];
    return choose(value).map((key) => ({ owner: value, key }));
  }

  function withDescendants(nodes) {
    const all = [];
    const seen = new Set();
    const visit = (node) => {
      const value = node.owner[node.key];
      if (!value || typeof value !== "object" || seen.has(value)) return;
      seen.add(value);
      all.push(node);
      for (const child of children(node, everyKey)) visit(child);
    };
    for (const node of nodes) visit(node);
    return all;
  }

  function select(start, steps) {
    let nodes = [start];
    for (const { deep, choose, passes } of steps) {
      if (deep) nodes = withDescendants(nodes);
      if (choose) nodes = nodes.flatMap((node) => children(node, choose));
      if (passes) nodes = nodes.filter(passes);
      if (nodes.length === 0) break;
    }
    return nodes;
  }

  // What happens to each chosen property: undefined removes it.
  function readChange() {
    const raw = text.slice(at);
    if (raw === "") return undefined;
    if (!trusted) refuse();
    if (raw.startsWith("+=")) {
      const added = raw.slice(2);
      const probe = _jsonParse(added);
      if (!probe || typeof probe !== "object" || _isArray(probe)) refuse();
      return (value) => value && typeof value === "object" && !_isArray(value)
        ? Object.assign(value, _jsonParse(added)) : value;
    }
    const replace = /^=repl\((\{.*\})\)$/s.exec(raw);
    if (replace) {
      const { pattern: plain, regex, replacement } = _jsonParse(replace[1]);
      if (typeof replacement !== "string" || (typeof plain === "string") === (typeof regex === "string")) refuse();
      const literal = /^\/(.+)\/([dgimsuvy]*)$/s.exec(regex ?? "");
      const find = regex === undefined ? plain : literal ? new _RegExp(literal[1], literal[2]) : new _RegExp(regex);
      return (value) => typeof value === "string" ? value.replace(find, replacement) : value;
    }
    if (!raw.startsWith("=")) refuse();
    _jsonParse(raw.slice(1));
    return () => _jsonParse(raw.slice(1));
  }

  let steps, change;
  try {
    take(/\$/y);
    steps = readSteps(false);
    change = readChange();
  } catch {
    return null;
  }
  // Without a change, a query must choose something inside the object: the object itself cannot be removed.
  if (!change && !steps.some((step) => step.choose)) return null;

  return (value, isShared) => {
    let root = { owner: { value }, key: "value" };
    if (select(root, steps).length === 0) return undefined;
    if (isShared) root = { owner: { value: _jsonParse(_jsonStringify(value)) }, key: "value" };
    const chosen = new Map();
    for (const { owner, key } of select(root, steps)) {
      if (!chosen.has(owner)) chosen.set(owner, new Set());
      chosen.get(owner).add(key);
    }
    for (const [owner, keys] of chosen) {
      // Last first, so that removing an array item does not move the ones still to come.
      const ordered = _isArray(owner) ? [...keys].sort((a, b) => b - a) : [...keys];
      for (const key of ordered) {
        if (change) owner[key] = change(owner[key]);
        else if (_isArray(owner)) owner.splice(_Number(key), 1);
        else delete owner[key];
      }
    }
    return root.owner.value;
  };
}

// Shared by the `json-edit-*` scriptlets: the edited answer, or the same one when the query matches nothing.
function editJSONAnswer(edit, raw) {
  if (typeof raw !== "string") return typeof raw === "object" ? edit(raw) ?? raw : raw;
  const next = edit(_jsonParse(raw));
  return next === undefined ? raw : _jsonStringify(next);
}

// The same for JSONL: one JSON text in each line.
function editJSONLines(edit, raw) {
  if (typeof raw !== "string") return raw;
  return raw.split("\n").map((line) => {
    try {
      return editJSONAnswer(edit, line);
    } catch {
      return line;
    }
  }).join("\n");
}

// Each scriptlet below has a trusted form, whose query may also write values.

// json-edit(query): what `JSON.parse` returns. With `matches`, only if that pattern fits the JSON text.
function jsonEdit(args, trusted) {
  const edit = compileJSONPath(args[0] || "", trusted);
  const { matches } = extraOptions(args, 1);
  return Boolean(edit) && wrapApply(JSON, "parse", (target, thisArg, callArgs) => {
    const parsed = callNative(target, thisArg, callArgs);
    try {
      return matchNeedle(matches, callArgs[0]) ? edited(edit, parsed) : parsed;
    } catch {
      return parsed;
    }
  });
}

function edited(edit, value, isShared) {
  if (!value || typeof value !== "object") return value;
  const next = edit(value, isShared);
  return next === undefined ? value : next;
}

// json-edit-xhr-response(query, propsToMatch), and with `editJSONLines` jsonl-edit-xhr-response
function jsonEditXHRResponse(args, trusted, editText = editJSONAnswer) {
  const edit = compileJSONPath(args[0] || "", trusted);
  return Boolean(edit) && editXHRResponses(extraPropsToMatch(args, 1), (raw) => editText(edit, raw));
}

// json-edit-fetch-response(query, propsToMatch), and with `editJSONLines` jsonl-edit-fetch-response
function jsonEditFetchResponse(args, trusted, editText = editJSONAnswer) {
  const edit = compileJSONPath(args[0] || "", trusted);
  return Boolean(edit) && editFetchResponses(extraPropsToMatch(args, 1), (text, response) => {
    const next = editText(edit, text);
    return next === text ? response : cloneResponsePreservingMetadata(next, response);
  });
}

// json-edit-fetch-request(query, propsToMatch): the text the page sends.
function jsonEditFetchRequest(args, trusted) {
  const edit = compileJSONPath(args[0] || "", trusted);
  const props = extraPropsToMatch(args, 1);
  return Boolean(edit) && wrapApply(globalThis, "fetch", (target, thisArg, callArgs) => {
    try {
      const init = callArgs[1];
      if (typeof init?.body === "string" && matchProps(props, fetchDetails(callArgs))) {
        callArgs[1] = { ...init, body: editJSONAnswer(edit, init.body) };
      }
    } catch {}
    return callNative(target, thisArg, callArgs);
  });
}

// json-edit-xhr-request(query, propsToMatch)
function jsonEditXHRRequest(args, trusted) {
  const edit = compileJSONPath(args[0] || "", trusted);
  const props = extraPropsToMatch(args, 1);
  if (!edit || typeof XMLHttpRequest === "undefined") return false;
  const requests = rememberXHR();
  return wrapApply(XMLHttpRequest.prototype, "send", (target, thisArg, callArgs) => {
    try {
      const request = requests.get(thisArg);
      if (typeof callArgs[0] === "string" && request && matchProps(props, request)) callArgs[0] = editJSONAnswer(edit, callArgs[0]);
    } catch {}
    return callNative(target, thisArg, callArgs);
  });
}

// edit-inbound-object(method, argument position, query)
function editInboundObject(args, trusted) {
  const position = _Number(args[1] || "x");
  const edit = compileJSONPath(args[2] || "", trusted);
  if (!edit || !_Number.isInteger(position)) return false;
  return wrapCalls(args[0], (call) => {
    try {
      const index = position < 0 ? call.args.length + position : position;
      // A copy, because the page keeps using its own object.
      if (index in call.args) call.args[index] = edited(edit, call.args[index], true);
    } catch {}
    return call.run();
  });
}

// edit-outbound-object(method, query)
function editOutboundObject(args, trusted) {
  const edit = compileJSONPath(args[1] || "", trusted);
  return Boolean(edit) && wrapCalls(args[0], (call) => {
    const result = call.run();
    try {
      return edited(edit, result);
    } catch {
      return result;
    }
  });
}

// edit-this-object(method, query)
function editThisObject(args, trusted) {
  const edit = compileJSONPath(args[1] || "", trusted);
  return Boolean(edit) && wrapCalls(args[0], (call) => {
    try { edited(edit, call.self); } catch {}
    return call.run();
  });
}

// edit-object-on-setter(property, query): each object the page puts there.
function editObjectOnSetter(args, trusted) {
  const edit = compileJSONPath(args[1] || "", trusted);
  if (!args[0] || !edit) return false;
  const clean = (value) => {
    try {
      return edited(edit, value);
    } catch {
      return value;
    }
  };
  watchChain(args[0], (owner, prop) => {
    const native = accessorOf(owner, prop);
    let value = native ? undefined : clean(owner[prop]);
    try {
      _defineProperty(owner, prop, {
        configurable: true,
        get() { return native ? native.get?.call(this ?? owner) : value; },
        set(next) {
          if (native) native.set?.call(this ?? owner, clean(next));
          else value = clean(next);
        }
      });
    } catch {}
  });
  return true;
}

define({
  "json-prune"(args) {
    let paths = args[0] || "";
    // YouTube parses samples of ad data to find ad blockers, so its ad fields must survive `JSON.parse`.
    // scriptlets-youtube.js removes them from the real responses instead.
    if (/(?:^|\.)(?:youtube|youtube-nocookie|youtubekids)\.com$/.test(String(location.hostname || "").toLowerCase())) {
      paths = paths.split(/ +/).filter((path) => !/(?:^|\.)(?:adPlacements|playerAds|adSlots|isAd|important|legacyImportant)$/.test(path)).join(" ");
    }
    const needlePaths = args[1] || "";
    if (!paths) return false;
    return wrapApply(JSON, "parse", (target, thisArg, callArgs) => {
      const parsed = callNative(target, thisArg, callArgs);
      try {
        return pruneObjectByPaths(parsed, paths, needlePaths);
      } catch {
        return parsed;
      }
    });
  },

  "json-prune-fetch-response"(args) {
    const paths = args[0] || "";
    const needlePaths = args[1] || "";
    if (!paths) return false;
    return editFetchResponses(extraPropsToMatch(args, 2), (text, response) =>
      cloneResponsePreservingMetadata(_jsonStringify(pruneObjectByPaths(_jsonParse(text), paths, needlePaths)), response));
  },

  "json-prune-xhr-response"(args) {
    const paths = args[0] || "";
    const needlePaths = args[1] || "";
    if (!paths) return false;
    return editXHRResponses(extraPropsToMatch(args, 2), (raw) => typeof raw === "string"
      ? _jsonStringify(pruneObjectByPaths(_jsonParse(raw), paths, needlePaths))
      : pruneObjectByPaths(raw, paths, needlePaths));
  }
});

const EDITS = {
  "json-edit": jsonEdit,
  "json-edit-xhr-response": jsonEditXHRResponse,
  "json-edit-xhr-request": jsonEditXHRRequest,
  "json-edit-fetch-response": jsonEditFetchResponse,
  "json-edit-fetch-request": jsonEditFetchRequest,
  "jsonl-edit-xhr-response": (args, trusted) => jsonEditXHRResponse(args, trusted, editJSONLines),
  "jsonl-edit-fetch-response": (args, trusted) => jsonEditFetchResponse(args, trusted, editJSONLines),
  "edit-inbound-object": editInboundObject,
  "edit-outbound-object": editOutboundObject,
  "edit-this-object": editThisObject,
  "edit-object-on-setter": editObjectOnSetter
};
for (const name of _keys(EDITS)) {
  define({
    [name]: (args) => EDITS[name](args, false),
    ["trusted-" + name]: (args) => EDITS[name](args, true)
  });
}
}
{

/* Playlists of videos: remove the parts that are advertisements. */

/// Edits every text the page loads from an address that fits `address`, with `edit(text)`.
function editTexts(address, edit) {
  const props = address ? new Map([["url", address]]) : null;
  const viaFetch = editFetchResponses(props, (text, response) => {
    const edited = edit(text);
    return edited === text ? response : cloneResponsePreservingMetadata(edited, response);
  });
  const viaXHR = editXHRResponses(props, (raw) => {
    if (typeof raw === "string") return edit(raw);
    if (!(raw instanceof ArrayBuffer)) return raw;
    const text = new TextDecoder().decode(raw);
    const edited = edit(text);
    return edited === text ? raw : new TextEncoder().encode(edited).buffer;
  });
  return viaFetch || viaXHR;
}

// m3u-prune(pattern, address). A pattern with the flag `m` is looked for in the whole playlist, and what it finds is removed if it is
// whole lines. Any other one is compared with the address of each piece of the video.
function prunePlaylist(text, pattern) {
  if (!text.trimStart().startsWith("#EXTM3U")) return text;
  if (pattern.multiline) {
    return text.replace(pattern, (found, ...rest) => {
      const start = rest.find((value) => typeof value === "number");
      const end = start + found.length;
      const isWhole = (start === 0 || text[start - 1] === "\n") && (found.endsWith("\n") || end === text.length || /[\r\n]/.test(text[end]));
      return isWhole ? "" : found;
    });
  }
  const kept = [];
  let hasRemoved = false;
  for (const line of text.split("\n")) {
    const isAddress = line.trim() !== "" && !line.startsWith("#");
    if (isAddress && testAnew(pattern, line)) {
      const start = kept.findLastIndex((earlier) => earlier.startsWith("#EXTINF"));
      if (start >= 0 && kept.slice(start).every((earlier) => earlier.startsWith("#"))) kept.length = start;
      hasRemoved = true;
      continue;
    }
    // The mark of the change back from the advertisement.
    if (hasRemoved && line.startsWith("#EXT-X-DISCONTINUITY") && !line.startsWith("#EXT-X-DISCONTINUITY-")) {
      hasRemoved = false;
      continue;
    }
    if (isAddress) hasRemoved = false;
    kept.push(line);
  }
  return kept.join("\n");
}

/// The elements or attributes of an XML document that a selector or `xpath(…)` finds.
function selectNodes(xml, selector) {
  const xpath = /^xpath\((.+)\)$/s.exec(selector);
  if (!xpath) return [...xml.querySelectorAll(selector)];
  const found = xml.evaluate(xpath[1], xml, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE);
  return Array.from({ length: found.snapshotLength }, (_, index) => found.snapshotItem(index));
}

// xml-prune(selector, selector that must find something, address)
function pruneXML(text, selector, condition) {
  if (!text.trimStart().startsWith("<")) return text;
  const xml = new DOMParser().parseFromString(text, "text/xml");
  if (xml.querySelector("parsererror") || (condition && selectNodes(xml, condition).length === 0)) return text;
  const nodes = selectNodes(xml, selector);
  if (nodes.length === 0) return text;
  for (const node of nodes) {
    if (node.nodeType === 2) node.ownerElement?.removeAttributeNode(node);
    else node.remove();
  }
  return new XMLSerializer().serializeToString(xml);
}

define({
  "m3u-prune"(args) {
    if (!args[0]) return false;
    const pattern = toRegex(args[0]);
    return editTexts(args[1], (text) => prunePlaylist(text, pattern));
  },

  "xml-prune"(args) {
    if (!args[0]) return false;
    return editTexts(args[2], (text) => pruneXML(text, args[0], args[1]));
  }
});
}
{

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
}
{

/* What a page may not do, for `$csp` rules. Each fails as it does in WebKit under such a policy. */

const refusal = () => new DOMException("The operation is insecure.", "SecurityError");

function forbidWorkers() {
  const refuse = () => { throw refusal(); };
  const names = ["Worker", "SharedWorker"].filter((name) => typeof globalThis[name] === "function");
  for (const name of names) wrapApply(globalThis, name, refuse, refuse);
  if (typeof ServiceWorkerContainer !== "undefined") {
    wrapApply(ServiceWorkerContainer.prototype, "register", () => _Promise.reject(refusal()));
  }
  return names.length > 0;
}

/// Also those of links and forms.
function forbidWindows() {
  if (typeof document === "undefined") return false;
  const opensWindow = (target) => Boolean(target) && !["_self", "_top", "_parent"].includes(target.toLowerCase());
  const stop = (event, element) => {
    if (opensWindow(element?.target)) event.preventDefault();
  };
  globalThis.addEventListener("click", (event) => stop(event, event.target?.closest?.("a[target], area[target]")), true);
  globalThis.addEventListener("submit", (event) => stop(event, event.target), true);
  return wrapApply(globalThis, "open", () => null);
}

define({
  // forbid(what): what `ContentPolicyRule` in Swift makes of `$csp`.
  forbid([what]) {
    switch (what) {
      case "workers": return forbidWorkers();
      case "windows": return forbidWindows();
      default: return false;
    }
  }
});
}
{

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
}
{

/* Requests of the page: answer them without the network, or change their answers. */

function randomText(length) {
  let out = "";
  while (out.length < length) {
    out += _Math.random().toString(36).slice(2);
  }
  return out.slice(0, length);
}

/// What a request that is held back gets for an answer: one of uBlock Origin's words, or for trusted lists any text. Null if Aspis
/// does not know the word.
function standIn(directive, trusted) {
  const known = { "": "", emptyStr: "", emptyObj: "{}", emptyArr: "[]" };
  if (_hasOwn.call(known, directive)) return () => known[directive];
  if (directive === "true") return () => randomText(30);
  const length = /^length:(\d+)(?:-(\d+))?$/.exec(directive);
  if (length) {
    const least = _Math.min(_Number(length[1]), 500000);
    const most = _Math.max(least, _Math.min(_Number(length[2] ?? 0), 500000));
    return () => randomText(least + _Math.floor(_Math.random() * (most - least + 1)));
  }
  return trusted && !/^(?:length|war):/.test(directive) ? () => directive : null;
}

const RESPONSE_TYPES = ["basic", "cors", "default", "error", "opaque"];
/// The third argument of prevent-fetch: a type, or JSON with what the answer must say of itself.
function responseOptions(raw, trusted) {
  if (raw === "") return {};
  if (RESPONSE_TYPES.includes(raw)) return { type: raw };
  try {
    const options = _jsonParse(raw);
    const allowed = trusted ? ["ok", "type", "statusText", "headers"] : ["ok", "type", "statusText"];
    return _keys(options).every((key) => allowed.includes(key)) ? options : null;
  } catch {
    return null;
  }
}

// prevent-xhr(propsToMatch, answer)
function preventXHR(args, trusted) {
  if (typeof XMLHttpRequest === "undefined") return false;
  const props = parsePropsToMatch(args[0]);
  const answer = standIn(args[1] || "", trusted);
  if (!props || !answer) return false;
  const details = new _WeakMap();
  const proto = XMLHttpRequest.prototype;
  const openOK = wrapApply(proto, "open", (target, thisArg, callArgs) => {
    let url = String(callArgs[1] ?? "");
    try {
      if (typeof location !== "undefined") url = new URL(url, location.href).href;
    } catch {}
    forgetAnswer(thisArg);
    details.set(thisArg, {
      method: String(callArgs[0] ?? "GET").toUpperCase(),
      url,
      async: callArgs.length > 2 ? String(callArgs[2]) : "true",
      user: callArgs[3],
      password: callArgs[4]
    });
    return callNative(target, thisArg, callArgs);
  });
  const sendOK = wrapApply(proto, "send", (target, thisArg, callArgs) => {
    const request = details.get(thisArg);
    if (!request || !matchProps(props, request)) {
      return callNative(target, thisArg, callArgs);
    }
    const body = answer();
    describeAnswer(thisArg, request.url, body);
    const emit = () => emitAll(thisArg, ["readystatechange", "load", "loadend"]);
    if (_setTimeout) _setTimeout(emit, 1);
    else emit();
    return undefined;
  });
  return openOK && sendOK;
}

// prevent-fetch(propsToMatch, answer, type or options)
function preventFetch(args, trusted) {
  if (typeof Response === "undefined") return false;
  const props = parsePropsToMatch(args[0]);
  const answer = standIn(args[1] || "", trusted);
  const options = responseOptions(args[2] || "", trusted);
  if (!props || !answer || !options) return false;
  return wrapApply(globalThis, "fetch", (target, thisArg, callArgs) => {
    const details = fetchDetails(callArgs);
    if (!matchProps(props, details)) {
      return callNative(target, thisArg, callArgs);
    }
    const response = new Response(answer(), { status: 200, statusText: options.statusText ?? "OK", headers: options.headers });
    try {
      _defineProperty(response, "url", { value: details.url || "", configurable: true });
      for (const key of ["ok", "type"]) {
        if (_hasOwn.call(options, key)) _defineProperty(response, key, { value: options[key], configurable: true });
      }
    } catch {}
    return _Promise.resolve(response);
  });
}

define({
  "no-xhr-if"(args) {
    return preventXHR(args, false);
  },

  "trusted-prevent-xhr"(args) {
    return preventXHR(args, true);
  },

  "no-fetch-if"(args) {
    return preventFetch(args, false);
  },

  "trusted-prevent-fetch"(args) {
    return preventFetch(args, true);
  },

  "trusted-replace-xhr-response"(args) {
    const pattern = args[0] || "";
    const replacement = args[1] ?? "";
    if (!pattern) return false;
    const rx = pattern === "*" ? /^[\s\S]*$/ : toRegex(pattern);
    return editXHRResponses(parsePropsToMatch(args[2] || ""), (raw) => typeof raw === "string" ? raw.replace(rx, replacement) : raw);
  },

  "trusted-replace-fetch-response"(args) {
    const pattern = args[0] || "";
    const replacement = args[1] ?? "";
    if (!pattern) return false;
    const rx = pattern === "*" ? /^[\s\S]*$/ : toRegex(pattern);
    return editFetchResponses(parsePropsToMatch(args[2] || ""), (text, response) => {
      const edited = text.replace(rx, replacement);
      return edited === text ? response : cloneResponsePreservingMetadata(edited, response);
    });
  }
});
}
{

/* Something harmless in place of a file that was blocked, for `$redirect` rules. The network rules of Safari can only block, and many
   pages take a file that fails to load for a sign of an ad blocker, or need the program in it. */

const EMPTY_IMAGE = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";

/// A tenth of a second of silence: 800 samples of one byte, after the header of a WAV file.
const makeSilence = () =>
  `data:audio/wav;base64,${btoa(`RIFF\x44\x03\0\0WAVEfmt \x10\0\0\0\x01\0\x01\0\x40\x1f\0\0\x40\x1f\0\0\x01\0\x08\0data\x20\x03\0\0${"\x80".repeat(800)}`)}`;

/// Runs in the page as the blocked file would have.
const PROGRAMS = {
"ad-block-detector"() {

/* FuckAdBlock and BlockAdBlock, with which a page asks whether ads are blocked: never. */

class FuckAdBlock {
  setOption() { return this; }
  check() { return true; }
  clearEvent() {}
  emitEvent() { return this; }
  onDetected() { return this; }
  onNotDetected(then) { setTimeout(then, 0); return this; }
  on(isDetected, then) { return isDetected ? this : this.onNotDetected(then); }
}
window.FuckAdBlock = window.BlockAdBlock = FuckAdBlock;
window.fuckAdBlock = window.blockAdBlock = window.sniffAdBlock = new FuckAdBlock();
},
"ads-allowed"() {

/* A script named like one for ads, by which a page tells whether ads are blocked (`prebid-ads.js`). */

window.canRunAds = true;
window.isAdBlockActive = false;
},
"amazon-apstag"() {

/* Amazon's bidding for ads (apstag): there are never any bids. */

const queue = window.apstag?._Q || [];
const apstag = {
  _Q: queue,
  fetchBids: (options, done) => { if (typeof done === "function") setTimeout(done, 0, []); return Promise.resolve([]); },
  debug() {}, init: (options, done) => { if (typeof done === "function") setTimeout(done, 0); }, setDisplayBids() {}, targetingKeys: () => [],
  punt() {}, rpa() {}, upa() {}, dpa() {}
};
window.apstag = apstag;
for (const [command, values] of queue.splice(0)) {
  if (command === "f") apstag.fetchBids(...values);
  if (command === "i") apstag.init(...values);
}
},
"fingerprint2"() {

/* FingerprintJS 2, which recognises a browser by its properties: a new random answer on every page. */

const answer = () => Array.from(crypto.getRandomValues(new Uint8Array(16)), (byte) => byte.toString(16).padStart(2, "0")).join("");
const last = (values) => values.findLast((value) => typeof value === "function");
class Fingerprint2 {
  get(...values) { setTimeout(() => last(values)?.(answer(), []), 0); }
  static get(...values) { setTimeout(() => last(values)?.([]), 0); }
  static getPromise() { return Promise.resolve([]); }
  static getV18(...values) { setTimeout(() => last(values)?.(answer(), []), 0); }
  static x64hash128() { return answer(); }
}
window.Fingerprint2 = Fingerprint2;
},
"google-adsense"() {

/* Google AdSense: the page puts an object into `adsbygoogle` for each ad, and looks at the element afterwards. */

const waiting = Array.isArray(window.adsbygoogle) ? window.adsbygoogle : [];
const fill = () => {
  const place = document.querySelector("ins.adsbygoogle:not([data-adsbygoogle-status])");
  place?.setAttribute("data-adsbygoogle-status", "done");
  place?.setAttribute("data-ad-status", "unfilled");
};
window.adsbygoogle = { loaded: true, length: undefined, push: fill };
waiting.forEach(fill);
},
"google-analytics"() {

/* Google Analytics, Tag Manager and gtag.js: nothing is measured, but what a page wants to do after a measurement happens. */

/// The page can wait in several ways: https://developers.google.com/analytics/devguides/collection/analyticsjs
function goOn(fields) {
  for (const name of ["hitCallback", "eventCallback", "event_callback"]) {
    if (typeof fields?.[name] === "function") setTimeout(fields[name], 0);
  }
}

const makeTracker = (name) => ({ get: (field) => (field === "name" ? name : undefined), set() {}, send: (...values) => values.forEach(goOn) });
const trackers = [];
const queueName = typeof window.GoogleAnalyticsObject === "string" ? window.GoogleAnalyticsObject : "ga";
const before = window[queueName]?.q;
const ga = (...values) => {
  const [command] = values;
  if (typeof command === "function") return void setTimeout(command, 0, trackers[0] ?? makeTracker("t0"));
  if (command === "create") trackers.push(makeTracker(values.find((value) => value?.name)?.name ?? "t0"));
  values.forEach(goOn);
};
Object.assign(ga, {
  create: (...values) => { ga("create", ...values); return trackers.at(-1); }, getAll: () => [...trackers], loaded: true, remove() {},
  getByName: (name) => trackers.find((tracker) => tracker.get("name") === name) ?? null
});
window[queueName] = ga;
for (const values of before || []) ga(...values);

/// `gtag` and Tag Manager both pass everything on through `dataLayer`, as an object or as arguments.
const handle = (entry) => (entry && typeof entry === "object" && "length" in entry ? Array.from(entry).forEach(goOn) : goOn(entry));
const layer = Array.isArray(window.dataLayer) ? window.dataLayer : (window.dataLayer = []);
const push = layer.push;
layer.push = (...entries) => { const length = push.apply(layer, entries); entries.forEach(handle); return length; };
[...layer].forEach(handle);
// Hides the page until an experiment has begun, or for four seconds.
try { layer.hide?.end?.(); } catch {}
},
"google-ima"() {

/* Google's IMA SDK, which video players use for ads: https://developers.google.com/interactive-media-ads/docs/sdks/html5/client-side/reference
 * Every ad is over as soon as it begins, so the player goes on with the video. A player that finds no SDK, or hears of an error, often stops. */

const ima = {};
const nothing = () => {};

/// An object with a method for each name, which gives back what stands here.
const answering = (answers) => Object.fromEntries(Object.entries(answers).map(([name, value]) => [name, () => value]));

class Target {
  #listeners = new Map();
  addEventListener(types, listener, options, scope) {
    for (const type of [types].flat()) {
      const listeners = this.#listeners.get(type) || new Map();
      listeners.set(listener, scope ?? this);
      this.#listeners.set(type, listeners);
    }
  }
  removeEventListener(types, listener) {
    for (const type of [types].flat()) this.#listeners.get(type)?.delete(listener);
  }
  tell(event) {
    for (const [listener, scope] of [...(this.#listeners.get(event.type) || [])]) {
      try {
        if (typeof listener === "function") listener.call(scope, event);
        else listener?.handleEvent?.(event);
      } catch (error) {
        console.error(error);
      }
    }
  }
  forget() { this.#listeners.clear(); }
}

const POD = answering({ getAdPosition: 1, getIsBumper: false, getMaxDuration: -1, getPodIndex: 0, getTimeOffset: 0, getTotalAds: 1 });
const AD = {
  ...answering({
    getAdId: "", getAdPodInfo: POD, getAdSystem: "", getAdvertiserName: "", getApiFramework: null, getCompanionAds: [], getContentType: "",
    getCreativeAdId: "", getCreativeId: "", getDealId: "", getDescription: "", getDuration: 0, getHeight: 0, getMediaUrl: null,
    getMinSuggestedDuration: -2, getSkipTimeOffset: -1, getSurveyUrl: null, getTitle: "", getTraffickingParameters: {},
    getTraffickingParametersString: "", getUiElements: [""], getUniversalAdIdRegistry: "unknown", getUniversalAdIdValue: "unknown",
    getUniversalAdIds: [], getVastMediaBitrate: 0, getVastMediaHeight: 0, getVastMediaWidth: 0, getWidth: 0, getWrapperAdIds: [],
    getWrapperAdSystems: [], getWrapperCreativeIds: [], isLinear: true, isSkippable: true, isUiDisabled: false
  })
};

class AdEvent {
  constructor(type, ad = AD, data = {}) {
    this.type = type;
    Object.assign(this, answering({ getAd: ad, getAdData: data }));
  }
  stopPropagation() {}
  preventDefault() {}
}
AdEvent.Type = {
  AD_BREAK_READY: "adBreakReady", AD_BUFFERING: "adBuffering", AD_CAN_PLAY: "adCanPlay", AD_METADATA: "adMetadata", AD_PROGRESS: "adProgress",
  ALL_ADS_COMPLETED: "allAdsCompleted", CLICK: "click", COMPLETE: "complete", CONTENT_PAUSE_REQUESTED: "contentPauseRequested",
  CONTENT_RESUME_REQUESTED: "contentResumeRequested", DURATION_CHANGE: "durationChange", EXPANDED_CHANGED: "expandedChanged",
  FIRST_QUARTILE: "firstQuartile", IMPRESSION: "impression", INTERACTION: "interaction", LINEAR_CHANGED: "linearChanged", LOADED: "loaded",
  LOG: "log", MIDPOINT: "midpoint", PAUSED: "pause", RESUMED: "resume", SKIPPABLE_STATE_CHANGED: "skippableStateChanged", SKIPPED: "skip",
  STARTED: "start", THIRD_QUARTILE: "thirdQuartile", USER_CLOSE: "userClose", VIDEO_CLICKED: "videoClicked",
  VIDEO_ICON_CLICKED: "videoIconClicked", VOLUME_CHANGED: "volumeChange", VOLUME_MUTED: "mute"
};
/// An ad from its beginning to its end.
const COURSE = [
  "LOADED", "CONTENT_PAUSE_REQUESTED", "IMPRESSION", "STARTED", "FIRST_QUARTILE", "MIDPOINT", "THIRD_QUARTILE", "COMPLETE",
  "CONTENT_RESUME_REQUESTED", "ALL_ADS_COMPLETED"
];

class AdError extends Error {
  #type; #code; #vastCode;
  constructor(type, code, vastCode, message, adsRequest, userRequestContext) {
    super(message);
    [this.#type, this.#code, this.#vastCode] = [type, code, vastCode];
    Object.assign(this, { adsRequest, userRequestContext });
  }
  getErrorCode() { return this.#code; }
  getInnerError() { return null; }
  getMessage() { return this.message; }
  getType() { return this.#type; }
  getVastErrorCode() { return this.#vastCode; }
  toString() { return `AdError ${this.#code}: ${this.message}`; }
}
AdError.ErrorCode = {
  ADS_REQUEST_NETWORK_ERROR: 1012, COMPANION_AD_LOADING_FAILED: 603, COMPANION_REQUIRED_ERROR: 602, FAILED_TO_REQUEST_ADS: 1005,
  INVALID_ADX_EXTENSION: 1105, INVALID_ARGUMENTS: 1101, NONLINEAR_DIMENSIONS_ERROR: 501, OVERLAY_AD_LOADING_FAILED: 502,
  OVERLAY_AD_PLAYING_FAILED: 500, STREAM_INITIALIZATION_FAILED: 1020, TRAFFICKING_ERROR: 200, UNKNOWN_AD_RESPONSE: 1010,
  UNKNOWN_ERROR: 900, UNSUPPORTED_LOCALE: 1011, VAST_ASSET_NOT_FOUND: 1007, VAST_EMPTY_RESPONSE: 1009,
  VAST_LINEAR_ASSET_MISMATCH: 403, VAST_LOAD_TIMEOUT: 301, VAST_MALFORMED_RESPONSE: 100, VAST_MEDIA_LOAD_TIMEOUT: 402,
  VAST_NONLINEAR_ASSET_MISMATCH: 503, VAST_NO_ADS_AFTER_WRAPPER: 303, VAST_SCHEMA_VALIDATION_ERROR: 101,
  VAST_TOO_MANY_REDIRECTS: 302, VAST_TRAFFICKING_ERROR: 200, VAST_UNEXPECTED_DURATION_ERROR: 202, VAST_UNEXPECTED_LINEARITY: 201,
  VAST_UNSUPPORTED_VERSION: 102, VAST_WRAPPER_ERROR: 300, VIDEO_PLAY_ERROR: 400, VPAID_ERROR: 901
};
AdError.Type = { AD_LOAD: "adLoadError", AD_PLAY: "adPlayError" };

class AdErrorEvent {
  type = "adError";
  #error; #context;
  constructor(error, context) { [this.#error, this.#context] = [error, context]; }
  getError() { return this.#error; }
  getUserRequestContext() { return this.#context; }
}
AdErrorEvent.Type = { AD_ERROR: "adError" };

class AdsManager extends Target {
  #volume = 1; #isOver = false;
  /// The events one after the other, as with a real ad: a player may end everything in one of them.
  start() {
    const next = (index) => {
      if (this.#isOver || index === COURSE.length) return;
      this.tell(new AdEvent(AdEvent.Type[COURSE[index]]));
      setTimeout(next, 0, index + 1);
    };
    setTimeout(next, 0, 0);
  }
  destroy() { this.#isOver = true; this.forget(); }
  getVolume() { return this.#volume; }
  setVolume(volume) { this.#volume = volume; }
  getCuePoints() { return [0]; }
  getRemainingTime() { return 0; }
  getAdSkippableState() { return false; }
  isCustomClickTrackingUsed() { return false; }
  isCustomPlaybackUsed() { return false; }
}
for (const name of ["clicked", "collapse", "discardAdBreak", "expand", "focus", "init", "pause", "resize", "resume", "skip", "stop", "updateAdsRenderingSettings"]) {
  AdsManager.prototype[name] = nothing;
}

class AdsManagerLoadedEvent {
  type = "adsManagerLoaded";
  #manager; #context;
  constructor(manager, context) { [this.#manager, this.#context] = [manager, context]; }
  getAdsManager() { return this.#manager; }
  getUserRequestContext() { return this.#context; }
}
AdsManagerLoadedEvent.Type = { ADS_MANAGER_LOADED: "adsManagerLoaded" };

class ImaSdkSettings {
  #values = {};
  static {
    const defaults = {
      AutoPlayAdBreaks: true, CompanionBackfill: "always", CookiesEnabled: true, DisableCustomPlaybackForIOS10Plus: false, DisableFlashAds: true,
      FeatureFlags: {}, Locale: "en", NumRedirects: 4, PlayerType: "", PlayerVersion: "", Ppid: "", SessionId: "",
      VpaidAllowed: false, VpaidMode: 1
    };
    for (const [name, value] of Object.entries(defaults)) {
      this.prototype[`get${name}`] = function () { return this.#values[name] ?? value; };
      this.prototype[`set${name}`] = function (newValue) { this.#values[name] = newValue; };
    }
    this.prototype.isAutoPlayAdBreaks = this.prototype.getAutoPlayAdBreaks;
    this.prototype.isCookiesEnabled = this.prototype.getCookiesEnabled;
    this.prototype.isVpaidAdapter = () => false;
  }
}
ImaSdkSettings.CompanionBackfillMode = { ALWAYS: "always", ON_MASTER_AD: "on_master_ad" };
ImaSdkSettings.VpaidMode = { DISABLED: 0, ENABLED: 1, INSECURE: 2 };

const settings = new ImaSdkSettings();

class AdsLoader extends Target {
  requestAds(request, context) {
    setTimeout(() => this.tell(new AdsManagerLoadedEvent(new AdsManager(), context ?? {})), 0);
  }
  contentComplete() {}
  destroy() { this.forget(); }
  getSettings() { return settings; }
  getVersion() { return ima.VERSION; }
}

class AdDisplayContainer {
  // Players look for what the SDK puts there.
  constructor(container) {
    try { container?.appendChild?.(document.createElement("div")); } catch {}
  }
  initialize() {}
  destroy() {}
}

class AdsRequest {
  setAdWillAutoPlay() {}
  setAdWillPlayMuted() {}
  setContinuousPlayback() {}
}

class AdsRenderingSettings {}
class CompanionAdSelectionSettings {}
CompanionAdSelectionSettings.CreativeType = { ALL: "All", FLASH: "Flash", IMAGE: "Image" };
CompanionAdSelectionSettings.ResourceType = { ALL: "All", HTML: "Html", IFRAME: "IFrame", STATIC: "Static" };
CompanionAdSelectionSettings.SizeCriteria = { IGNORE: "IgnoreSize", SELECT_EXACT_MATCH: "SelectExactMatch", SELECT_NEAR_MATCH: "SelectNearMatch", SELECT_FLUID: "SelectFluid" };

/// Streams with ads inside come from Google. Hearing of an error, a player plays the stream it has for this case.
class StreamManager extends Target {
  requestStream() {
    setTimeout(() => this.tell(Object.assign(new AdEvent("error", null), answering({ getStreamData: { errorMessage: "No stream" } }))), 0);
  }
  contentTimeForStreamTime(time) { return time; }
  streamTimeForContentTime(time) { return time; }
  previousCuePointForStreamTime() { return null; }
}
for (const name of ["focus", "loadStreamMetadata", "onTimedMetadata", "processMetadata", "replaceAdTagParameters", "reset", "setClickElement"]) {
  StreamManager.prototype[name] = nothing;
}
class StreamRequest {}
class StreamEvent extends AdEvent {}
StreamEvent.Type = {
  AD_BREAK_ENDED: "adBreakEnded", AD_BREAK_STARTED: "adBreakStarted", AD_PERIOD_ENDED: "adPeriodEnded", AD_PERIOD_STARTED: "adPeriodStarted",
  AD_PROGRESS: "adProgress", CLICK: "click", COMPLETE: "complete", CUEPOINTS_CHANGED: "cuepointsChanged", ERROR: "error",
  FIRST_QUARTILE: "firstQuartile", LOADED: "loaded", MIDPOINT: "midpoint", PAUSED: "paused", RESUMED: "resumed",
  SKIPPABLE_STATE_CHANGED: "skippableStateChanged", SKIPPED: "skip", STARTED: "started", STREAM_INITIALIZED: "streamInitialized",
  THIRD_QUARTILE: "thirdQuartile", VIDEO_CLICKED: "videoClicked"
};

Object.assign(ima, {
  AdDisplayContainer, AdError, AdErrorEvent, AdEvent, AdsLoader, AdsManager, AdsManagerLoadedEvent, AdsRenderingSettings, AdsRequest,
  CompanionAdSelectionSettings, ImaSdkSettings, settings,
  AdCuePoints: class { getCuePoints() { return []; } },
  AdPodInfo: class { constructor() { Object.assign(this, POD); } },
  Ad: class { constructor() { Object.assign(this, AD); } },
  CompanionAd: class { getAdSlotId() { return ""; } getContent() { return ""; } getContentType() { return ""; } getHeight() { return 1; } getWidth() { return 1; } },
  UniversalAdIdInfo: class { getAdIdRegistry() { return ""; } getAdIdValue() { return ""; } },
  OmidAccessMode: { DOMAIN: "domain", FULL: "full", LIMITED: "limited" },
  OmidVerificationVendor: { OTHER: 1, GOOGLE: 9 },
  UiElements: { AD_ATTRIBUTION: "adAttribution", COUNTDOWN: "countdown" },
  ViewMode: { FULLSCREEN: "fullscreen", NORMAL: "normal" },
  secureSignals: { clearAllCache: nothing },
  dai: { api: { StreamManager, StreamRequest, StreamEvent, LiveStreamRequest: StreamRequest, VODStreamRequest: StreamRequest, DaiSdkSettings: ImaSdkSettings, UiSettings: class { getLocale() { return "en"; } setLocale() {} } } },
  VERSION: "3.700.0"
});
(window.google ??= {}).ima = ima;
},
"google-publisher-tag"() {

/* Google Publisher Tag: https://developers.google.com/publisher-tag/reference. Every place for an ad stays empty, and the page is told so. */

const nothing = () => {};
const queue = Array.isArray(window.googletag?.cmd) ? window.googletag.cmd : [];
const slots = [];
const listeners = new Map();

function tell(type, slot) {
  for (const listener of listeners.get(type) || []) {
    try { listener({ slot, serviceName: "publisher_ads", isEmpty: true, size: null }); } catch (error) { console.error(error); }
  }
}
function show(slot) {
  setTimeout(() => ["slotRequested", "slotResponseReceived", "slotRenderEnded"].forEach((type) => tell(type, slot)), 0);
}

/// An object whose methods named here give the object back, so that calls can follow each other.
function chaining(names, others) {
  const object = { ...others };
  for (const name of names) object[name] = () => object;
  return object;
}

function makeSlot(path, id) {
  const targeting = {};
  const slot = chaining(
    ["addService", "clearCategoryExclusions", "defineSizeMapping", "set", "setCategoryExclusion", "setClickUrl", "setCollapseEmptyDiv", "setConfig", "setForceSafeFrame", "setSafeFrameConfig"],
    {
      clearTargeting: (key) => { for (const name of key ? [key] : Object.keys(targeting)) delete targeting[name]; return slot; },
      get: () => null, getAdUnitPath: () => path, getAttributeKeys: () => [], getCategoryExclusions: () => [], getConfig: () => ({}),
      getResponseInformation: () => null, getSlotElementId: () => id, getTargeting: (key) => targeting[key] ?? [],
      getTargetingKeys: () => Object.keys(targeting),
      setTargeting: (key, value) => { targeting[key] = [value].flat().map(String); return slot; },
      updateTargetingFromMap: (map) => { Object.entries(map || {}).forEach(([key, value]) => slot.setTargeting(key, value)); return slot; }
    }
  );
  slots.push(slot);
  return slot;
}

const pageTargeting = makeSlot("", "");
slots.length = 0;
const service = chaining(
  ["clearCategoryExclusions", "set", "setCategoryExclusion", "setCentering", "setForceSafeFrame", "setLocation", "setPrivacySettings", "setPublisherProvidedId", "setRequestNonPersonalizedAds", "setSafeFrameConfig", "setTagForChildDirectedTreatment", "setTagForUnderAgeOfConsent", "setVideoContent"],
  {
    addEventListener: (type, listener) => { listeners.set(type, [...(listeners.get(type) || []), listener]); return service; },
    removeEventListener: (type, listener) => listeners.set(type, (listeners.get(type) || []).filter((other) => other !== listener)),
    clear: () => true, clearTargeting: (key) => { pageTargeting.clearTargeting(key); return service; },
    collapseEmptyDivs: () => true, disableInitialLoad: nothing, display: nothing, enableAsyncRendering: () => true,
    enableLazyLoad: nothing, enableSingleRequest: () => true, enableSyncRendering: () => true, enableVideoAds: nothing,
    get: () => null, getAttributeKeys: () => [], getName: () => "publisher_ads", getSlots: () => [...slots],
    getTargeting: (key) => pageTargeting.getTargeting(key), getTargetingKeys: () => pageTargeting.getTargetingKeys(),
    isInitialLoadDisabled: () => false, refresh: (some) => (some || slots).forEach(show),
    setTargeting: (key, value) => { pageTargeting.setTargeting(key, value); return service; }, updateCorrelator: () => service
  }
);

const googletag = Object.assign(window.googletag || {}, {
  apiReady: true, pubadsReady: true,
  companionAds: () => chaining(["addEventListener", "setRefreshUnfilledSlots"], {}),
  content: () => chaining(["addEventListener", "setContent"], {}),
  defineSlot: (path, size, id) => makeSlot(path, id ?? ""),
  defineOutOfPageSlot: (path, id) => makeSlot(path, typeof id === "string" ? id : ""),
  destroySlots: (some) => { for (const slot of some || [...slots]) slots.splice(slots.indexOf(slot) >>> 0, 1); return true; },
  disablePublisherConsole: nothing, enableServices: nothing, getVersion: () => "1", openConsole: nothing, setAdIframeTitle: nothing, setConfig: nothing,
  getConfig: () => ({}),
  display: (which) => {
    const slot = slots.find((one) => one === which || one.getSlotElementId() === (which?.id ?? which));
    if (slot) show(slot);
  },
  pubads: () => service,
  sizeMapping: () => chaining(["addSize"], { build: () => null }),
  enums: {
    OutOfPageFormat: { TOP_ANCHOR: 2, BOTTOM_ANCHOR: 3, REWARDED: 4, INTERSTITIAL: 5, GAME_MANUAL_INTERSTITIAL: 7, LEFT_SIDE_RAIL: 8, RIGHT_SIDE_RAIL: 9 },
    TrafficSource: { ORGANIC: 1, PURCHASED: 2 }
  },
  cmd: { push: (...commands) => { commands.forEach(run); return commands.length; } }
});
function run(command) {
  try { command?.call?.(googletag); } catch (error) { console.error(error); }
}
window.googletag = googletag;
queue.forEach(run);
},
};

const TEXTS = {
  "": "", json: "{}", "vast-2": '<VAST version="2.0"></VAST>', "vast-3": '<VAST version="3.0"></VAST>', "vast-4": '<VAST version="4.0"></VAST>',
  vmap: '<vmap:VMAP xmlns:vmap="http://www.iab.net/videosuite/vmap" version="1.0"></vmap:VMAP>'
};

/// Calls `replace(element)` instead of telling the page that an element with one of these tags could not load its file. Gives back the
/// listener, for elements that are not in the page: only they hear of their error.
function whenFileFails(tags, pattern, replace) {
  if (typeof document === "undefined") return null;
  const onError = (event) => {
    const element = event.target?.localName === "source" ? event.target.parentNode : event.target;
    if (!tags.includes(element?.localName) || !matchNeedle(pattern, event.target.src)) return;
    event.stopImmediatePropagation();
    replace(element);
  };
  globalThis.addEventListener("error", onError, true);
  return onError;
}

/// Calls `onSet(element, address)` when the page gives an element an address, and uses the address that comes back.
function whenAddressIsSet(prototype, onSet) {
  const { get, set } = _getOwnPropertyDescriptor(prototype, "src") || {};
  if (!set) return false;
  _defineProperty(prototype, "src", {
    configurable: true, enumerable: true, get, set(value) { set.call(this, onSet(this, value)); }
  });
  return true;
}

/// Calls `found(script)` for the scripts in the HTML of the page, each before anything after it runs.
function whenParserAddsScript(pattern, found) {
  const observer = new MutationObserver((changes) => {
    for (const { addedNodes } of changes) {
      for (const node of addedNodes) if (node.localName === "script" && node.src && matchNeedle(pattern, node.src)) found(node);
    }
  });
  observer.observe(document, { childList: true, subtree: true });
  document.addEventListener("DOMContentLoaded", () => observer.disconnect(), { once: true });
}

function standInForScript(pattern, name) {
  let program = name ? PROGRAMS[name] : () => {};
  if (!program) return false;
  const runOnce = () => {
    const run = program;
    program = () => {};
    try { run(); } catch {}
  };
  if (!whenFileFails(["script"], pattern, (script) => { runOnce(); script.dispatchEvent(new Event("load")); })) return false;
  // The error comes only after the next script of the page, which may already need the program.
  if (name) whenParserAddsScript(pattern, runOnce);
  return true;
}

function standInForImage(pattern) {
  // A page can also look at the size of an image. The new one brings its own `load`.
  const onError = whenFileFails(["img"], pattern, (image) => {
    image.removeAttribute("srcset");
    image.src = EMPTY_IMAGE;
  });
  return Boolean(onError) && whenAddressIsSet(HTMLImageElement.prototype, (image, address) => {
    if (!image.isConnected) image.addEventListener("error", onError, true);
    return address;
  });
}

/// Silence instead of an ad. With `always` the page's own address is never asked for, else only after something blocked it.
function standInForMedia(pattern, always) {
  const silence = makeSilence();
  const onError = whenFileFails(["audio", "video"], pattern, (media) => {
    if (media.src === silence) return;
    media.src = silence;
    // Without this, it stays at the sources that failed.
    media.load();
  });
  return Boolean(onError) && whenAddressIsSet(HTMLMediaElement.prototype, (media, address) => {
    if (always && matchNeedle(pattern, fetchDetails([address]).url)) return silence;
    if (!media.isConnected) media.addEventListener("error", onError, true);
    return address;
  });
}

/// Answers a request that failed.
function standInForAnswer(pattern, text) {
  if (typeof XMLHttpRequest === "undefined" || typeof Response === "undefined") return false;
  const requests = rememberXHR();
  const watched = new _WeakMap();
  const sendOK = wrapApply(XMLHttpRequest.prototype, "send", (target, thisArg, callArgs) => {
    const address = () => fetchDetails([requests.get(thisArg)?.url]).url;
    if (matchNeedle(pattern, address()) && !watched.has(thisArg)) {
      watched.set(thisArg, true);
      thisArg.addEventListener("error", (event) => {
        // The page may have opened it again for another address.
        const url = address();
        if (!matchNeedle(pattern, url)) return;
        event.stopImmediatePropagation();
        describeAnswer(thisArg, url, text);
        emitAll(thisArg, ["readystatechange", "load"]);
      }, true);
    }
    return callNative(target, thisArg, callArgs);
  });
  const fetchOK = wrapApply(globalThis, "fetch", (target, thisArg, callArgs) => {
    const answer = callNative(target, thisArg, callArgs);
    const { url } = fetchDetails(callArgs);
    if (!matchNeedle(pattern, url)) return answer;
    // The page itself ended a request that fails with anything but a TypeError.
    return answer.catch((error) => {
      if (error?.name !== "TypeError") throw error;
      const response = new Response(text, { status: 200, statusText: "OK" });
      _defineProperty(response, "url", { value: url, configurable: true });
      return response;
    });
  });
  return sendOK && fetchOK;
}

function runProgram(name) {
  PROGRAMS[name]();
  return true;
}

define({
  // stand-in(kind, pattern, content): what `RedirectRule` in Swift makes of `$redirect` and `$redirect-rule`.
  "stand-in"([kind, pattern, content = ""]) {
    if (!pattern) return false;
    switch (kind) {
      case "script": return standInForScript(pattern, content);
      case "image": return standInForImage(pattern);
      case "media": return standInForMedia(pattern, content === "always");
      case "request": return _hasOwn.call(TEXTS, content) && standInForAnswer(pattern, TEXTS[content]);
      default: return false;
    }
  },
  "google-ima": () => runProgram("google-ima"),
  "fingerprint2": () => runProgram("fingerprint2")
});
}
{

/* Cookies and what a website stores. */

function readCookie(name) {
  for (const pair of String(document.cookie || "").split(";")) {
    const eq = pair.indexOf("=");
    const key = (eq >= 0 ? pair.slice(0, eq) : pair).trim();
    if (key === name) return eq >= 0 ? pair.slice(eq + 1).trim() : "";
  }
  return undefined;
}

// Shared by set-cookie and trusted-set-cookie, as uBlock Origin's `setCookieFn`: values with
// characters a cookie cannot hold are URI-encoded, and `domain` is honoured for trusted cookies only.
function writeCookie(trusted, name, value, expires, path, options) {
  if (typeof document === "undefined" || !name) return false;
  if (!trusted && /[^!#$%&'*+\-.0-9A-Z[\]^_`a-z|~]/.test(name)) name = encodeURIComponent(name);
  if (/[;\r\n=]/.test(name)) return false;
  if (/[^ -:<-[\]-~]/.test(value)) value = encodeURIComponent(value);
  let cookiePath = path;
  if (cookiePath === "") cookiePath = "/";
  else if (cookiePath === "none") cookiePath = "";
  if (cookiePath !== "" && cookiePath !== "/") return false;

  const before = readCookie(name);
  if (before !== undefined && options.dontOverwrite) return true;
  if (before === value && options.reload) return true;

  let cookie = `${name}=${value}`;
  if (expires) cookie += `; expires=${expires}`;
  if (cookiePath === "/") cookie += "; path=/";
  const host = typeof location !== "undefined" ? location.hostname : "";
  const secureContext = typeof location !== "undefined" && location.protocol === "https:";
  if (trusted) {
    let domain = options.domain ? String(options.domain) : "";
    if (/^\/.+\//.test(domain)) {
      try {
        const match = new _RegExp(domain.slice(1, -1)).exec(host);
        domain = match ? match[0] : "";
      } catch {
        domain = "";
      }
    }
    if (domain) cookie += `; domain=${domain}`;
    // uBlock Origin always adds Secure here; on an http page that makes the browser drop the
    // cookie, so Aspis adds it where it can be set.
    if (secureContext) cookie += "; Secure";
  } else if (/^__(Host|Secure)-/.test(name)) {
    cookie += "; Secure";
  }
  try {
    document.cookie = cookie;
  } catch {
    return false;
  }
  if (options.reload && before !== value && readCookie(name) === value) {
    try { location.reload(); } catch {}
  }
  return true;
}

const SAFE_COOKIE_VALUES = [
  "accept", "reject", "accepted", "rejected", "notaccepted", "allow", "disallow", "deny", "allowed",
  "denied", "approved", "disapproved", "checked", "unchecked", "dismiss", "dismissed", "enable",
  "disable", "enabled", "disabled", "essential", "nonessential", "forbidden", "forever", "hide",
  "hidden", "necessary", "required", "ok", "on", "off", "true", "t", "false", "f", "yes", "y", "no",
  "n", "all", "none", "functional", "granted", "done", "decline", "declined", "closed", "next",
  "mandatory", "disagree", "agree"
];

function isSafeValue(value) {
  const lower = value.toLowerCase();
  const unquoted = /^".+"$/.test(lower) ? lower.slice(1, -1) : lower;
  return SAFE_COOKIE_VALUES.includes(unquoted) || (/^-?\d+$/.test(unquoted) && _Math.abs(_Number(unquoted)) <= 0x7FFF);
}

function setSafeCookie(args, reload) {
  const name = String(args[0] ?? "");
  const value = String(args[1] ?? "");
  if (!name) return false;
  if (!isSafeValue(value)) return false;
  const options = extraOptions(args, 3);
  if (reload) options.reload = "1";
  return writeCookie(false, name, value, "", String(args[2] ?? ""), options);
}

/// Fills in uBlock Origin's keywords for the time, which may stand anywhere in a value.
function withCurrentTime(value, time, currentDate) {
  return value.split("$now$").join(String(time.getTime()))
    .split("$currentDate$").join(currentDate)
    .split("$currentISODate$").join(time.toISOString());
}

function setTrustedCookie(args, reload) {
  const name = String(args[0] ?? "");
  let value = String(args[1] ?? "");
  if (!name) return false;
  const time = new _Date();
  value = withCurrentTime(value, time, time.toUTCString());

  const offset = String(args[2] ?? "");
  let expires = "";
  if (offset !== "") {
    if (offset === "1day") time.setDate(time.getDate() + 1);
    else if (offset === "1year") time.setFullYear(time.getFullYear() + 1);
    else if (/^\d+$/.test(offset)) time.setSeconds(time.getSeconds() + _Number(offset));
    else return false;
    expires = time.toUTCString();
  }
  const options = extraOptions(args, 4);
  if (reload) options.reload = "1";
  return writeCookie(true, name, value, expires, String(args[3] ?? ""), options);
}

/// Removes the cookies whose name fits `pattern`, for this website and the ones above it.
function removeCookies(pattern) {
  try {
    const host = (typeof location !== "undefined" && location.hostname) ? location.hostname : "";
    const hostParts = host ? host.split(".") : [];
    const domainCandidates = [""];
    if (host) {
      domainCandidates.push(`; domain=${host}`, `; domain=.${host}`);
      for (let i = 1; i < hostParts.length - 1; i++) {
        const parent = hostParts.slice(i).join(".");
        domainCandidates.push(`; domain=.${parent}`, `; domain=${parent}`);
      }
    }
    const path = (typeof location !== "undefined" && location.pathname) ? location.pathname : "/";
    const paths = path !== "/" ? ["/", path] : ["/"];

    for (const pair of (document.cookie || "").split(";")) {
      const eq = pair.indexOf("=");
      const name = (eq >= 0 ? pair.slice(0, eq) : pair).trim();
      if (name && testAnew(pattern, name)) {
        for (const p of paths) {
          for (const d of domainCandidates) {
            document.cookie = `${name}=; expires=Thu, 01 Jan 1970 00:00:00 GMT; path=${p}${d}`;
          }
        }
      }
    }
    return true;
  } catch {
    return false;
  }
}

function setStorageItem(storageName, args) {
  const storage = globalThis[storageName];
  if (typeof storage === "undefined" || !args[0]) return false;
  try {
    if (args[1] === "$remove$") storage.removeItem(args[0]);
    else storage.setItem(args[0], args[1] ?? "");
    return true;
  } catch {
    return false;
  }
}

/// Only uBlock Origin's safe values, as for cookies, and a few that stand for nothing.
function setSafeStorageItem(storageName, args) {
  const value = args[1] ?? "";
  const isEmpty = ["", '""', "''", "null", "undefined", "{}", "[]", "$remove$"].includes(value);
  return (isEmpty || isSafeValue(value)) && setStorageItem(storageName, [args[0], value === "''" ? "" : value]);
}

function setTrustedStorageItem(storageName, args) {
  if (args.length < 2) return false;
  const time = new _Date();
  return setStorageItem(storageName, [args[0], withCurrentTime(args[1], time, time.toString())]);
}

define({
  // set-cookie(name, value, path): only uBlock Origin's safe values, a session cookie.
  "set-cookie"(args) {
    return setSafeCookie(args, false);
  },

  "set-cookie-reload"(args) {
    return setSafeCookie(args, true);
  },

  // trusted-set-cookie(name, value, offsetExpiresSec, path): trusted lists only (enforced when compiling).
  "trusted-set-cookie"(args) {
    return setTrustedCookie(args, false);
  },

  "trusted-set-cookie-reload"(args) {
    return setTrustedCookie(args, true);
  },

  // remove-cookie(pattern): at once and before the page is left. With `when`, instead half a second after these events.
  "remove-cookie"(args) {
    if (typeof document === "undefined") return false;
    const pattern = toRegex(args[0] || "", true);
    const { when } = extraOptions(args, 1);
    if (when === undefined) {
      globalThis.addEventListener?.("beforeunload", () => removeCookies(pattern));
      return removeCookies(pattern);
    }
    let isWaiting = false;
    const removeSoon = () => {
      if (isWaiting) return;
      isWaiting = true;
      _setTimeout(() => {
        isWaiting = false;
        removeCookies(pattern);
      }, 500);
    };
    for (const type of when.split(/\s+/).filter(Boolean)) document.addEventListener(type, removeSoon, { passive: true });
    return true;
  },

  "set-local-storage-item"(args) {
    return setSafeStorageItem("localStorage", args);
  },

  "set-session-storage-item"(args) {
    return setSafeStorageItem("sessionStorage", args);
  },

  // trusted-set-local-storage-item(key, value): any value, with the keywords for the time.
  "trusted-set-local-storage-item"(args) {
    return setTrustedStorageItem("localStorage", args);
  },

  "trusted-set-session-storage-item"(args) {
    return setTrustedStorageItem("sessionStorage", args);
  }
});
}
{

/* Timers of the page: hold them back or make them run faster. */

function installBooster(prop, args) {
  const needle = args[0] || "";
  const delayArg = args[1] || "";
  let delay = delayArg === "*" ? -1 : parseInt(delayArg, 10);
  if (!_Number.isFinite(delay)) delay = 1000;
  let boost = parseFloat(args[2]);
  boost = _Number.isFinite(boost) ? _Math.min(_Math.max(boost, 0.001), 50) : 0.05;
  return wrapApply(globalThis, prop, (target, thisArg, callArgs) => {
    const [callback, ms] = callArgs;
    if ((delay === -1 || ms === delay) && matchNeedle(needle, callback)) {
      const boosted = Array.prototype.slice.call(callArgs);
      boosted[1] = ms * boost;
      return callNative(target, thisArg, boosted);
    }
    return callNative(target, thisArg, callArgs);
  });
}

define({
  "no-setTimeout-if"(args) {
    return preventTimer("setTimeout", args);
  },

  "no-setInterval-if"(args) {
    return preventTimer("setInterval", args);
  },

  "no-requestAnimationFrame-if"(args) {
    if (!args[0]) return false;
    return wrapApply(globalThis, "requestAnimationFrame", (target, thisArg, callArgs) =>
      callNative(target, thisArg, matchNeedle(args[0], callArgs[0]) ? [() => {}] : callArgs));
  },

  // uBlock Origin defaults: an omitted delay means 1000 ms, `*` any delay; the boost factor is
  // clamped to 0.001–50 and defaults to 0.05.
  "nano-setTimeout-booster"(args) {
    return installBooster("setTimeout", args);
  },

  "nano-setInterval-booster"(args) {
    return installBooster("setInterval", args);
  }
});
}
{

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
}

    const applied = [];
    for (const item of invocations) {
      if (!item || typeof item.name !== "string") continue;
      const fn = SCRIPTLETS[item.name];
      if (typeof fn !== "function") continue;
      const safeArgs = _isArray(item.args) ? item.args.map((a) => String(a ?? "")) : [];
      try {
        if (fn(safeArgs)) {
          applied.push({
            name: item.name,
            args: safeArgs.slice(0, 6).map((a) => a.slice(0, 120))
          });
        }
      } catch {}
    }
    return applied;
  }

  // Service worker export, used by `scripting.executeScript({ func })`. Pages never see it.
  if (typeof importScripts === "function") {
    self.__aspisExecuteScriptlets = executeScriptlets;
  }

  // At document_start: handed to the snapshot shard, which runs right after this file and removes it
  // before any script of the page runs.
  if (typeof document !== "undefined" && typeof importScripts === "undefined") {
    Object.defineProperty(globalThis, "__aspisExecuteScriptlets", { value: executeScriptlets, configurable: true });
  }

  // Headless JavaScriptCore unit-test export (never exposed on live web pages where `document` exists)
  if (typeof document === "undefined" && typeof importScripts === "undefined") {
    globalThis.__aspisTestScriptlets = {
      executeScriptlets,
      runScriptlet(name, args) {
        const res = executeScriptlets([{ name, args: Array.isArray(args) ? args : [] }]);
        return res.length > 0;
      }
    };
  }
})();
