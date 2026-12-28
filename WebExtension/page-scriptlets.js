/* The scriptlets, which run among the page's own scripts.
 * Only the functions below can run. Filter lists supply a scriptlet
 * name and string arguments; no JavaScript text from a list is ever evaluated.
 *
 * The same `executeScriptlets` function reaches pages two ways:
 * - At `document_start`: the service worker registers this file together with a generated
 *   `snapshot/shard-*.js`, which holds the rules. The shard takes the function over from here.
 * - Later, for rules the snapshot does not cover (newer list rules, custom rules), through
 *   `scripting.executeScript({ world: "MAIN", injectImmediately: true, func: self.__aspisExecuteScriptlets })`.
 * So the function must stay self-contained: no references to anything outside its own body.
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
    const _click = typeof HTMLElement !== "undefined" ? HTMLElement.prototype.click : null;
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

    function randomText(length) {
      let out = "";
      while (out.length < length) {
        out += _Math.random().toString(36).slice(2);
      }
      return out.slice(0, length);
    }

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
        if (typeof requestAnimationFrame === "function") requestAnimationFrame(run);
        else if (_setTimeout) _setTimeout(run, 50);
        else run();
      };
    }

    /// Runs `fn` again, at most once for each picture drawn, after elements were added or what `attributes` names changed.
    function runOnChanges(fn, attributes) {
      if (typeof MutationObserver === "undefined") return;
      new MutationObserver(createThrottledRunner(fn)).observe(document.documentElement || document, {
        ...attributes,
        childList: true,
        subtree: true
      });
    }

    function isObjectLike(value) {
      return Boolean(value) && (typeof value === "object" || typeof value === "function");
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
          // Another trap may watch this property already, such as the YouTube script's: it keeps working.
          const earlier = _getOwnPropertyDescriptor(obj, prop);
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
    // names a function to call, is refused. `AuditedScriptlet.acceptsJSONPath` in Swift must accept the same queries.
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

    // Gives the page `edit(answer)` for the XHR requests that match `props`. The answer is a string or a parsed object.
    function editXHRResponses(props, edit) {
      if (typeof XMLHttpRequest === "undefined") return false;
      const proto = XMLHttpRequest.prototype;
      const requests = new _WeakMap();
      wrapApply(proto, "open", (target, thisArg, callArgs) => {
        requests.set(thisArg, { method: String(callArgs[0] ?? "GET").toUpperCase(), url: String(callArgs[1] ?? "") });
        return callNative(target, thisArg, callArgs);
      });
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

    // Shared by the `json-edit-*` scriptlets: the edited answer, or the same one when the query matches nothing.
    function editJSONAnswer(edit, raw) {
      if (typeof raw !== "string") return typeof raw === "object" ? edit(raw) ?? raw : raw;
      const edited = edit(_jsonParse(raw));
      return edited === undefined ? raw : _jsonStringify(edited);
    }

    // json-edit-xhr-response(query, propsToMatch) and its trusted form
    function jsonEditXHRResponse(args, trusted) {
      const edit = compileJSONPath(args[0] || "", trusted);
      return Boolean(edit) && editXHRResponses(extraPropsToMatch(args, 1), (raw) => editJSONAnswer(edit, raw));
    }

    // json-edit-fetch-response(query, propsToMatch) and its trusted form
    function jsonEditFetchResponse(args, trusted) {
      const edit = compileJSONPath(args[0] || "", trusted);
      return Boolean(edit) && editFetchResponses(extraPropsToMatch(args, 1), (text, response) => {
        const edited = editJSONAnswer(edit, text);
        return edited === text ? response : cloneResponsePreservingMetadata(edited, response);
      });
    }

    // edit-inbound-object(method, argument position, query) and its trusted form
    function editInboundObject(args, trusted) {
      const path = String(args[0] || "").split(".");
      const position = _Number(args[1] || "x");
      const edit = compileJSONPath(args[2] || "", trusted);
      if (!edit || !_Number.isInteger(position)) return false;
      const method = path.pop();
      let owner = globalThis;
      for (const name of path) owner = owner?.[name];
      return wrapApply(owner, method, (target, thisArg, callArgs) => {
        try {
          const index = position < 0 ? callArgs.length + position : position;
          const value = callArgs[index];
          // A copy, because the page keeps using its own object.
          const edited = value && typeof value === "object" ? edit(value, true) : undefined;
          if (edited !== undefined) callArgs[index] = edited;
        } catch {}
        return callNative(target, thisArg, callArgs);
      });
    }

    function readCookie(name) {
      for (const pair of String(document.cookie || "").split(";")) {
        const eq = pair.indexOf("=");
        const key = (eq >= 0 ? pair.slice(0, eq) : pair).trim();
        if (key === name) return eq >= 0 ? pair.slice(eq + 1).trim() : "";
      }
      return undefined;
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

    function extraOptions(args, startIndex) {
      const options = {};
      for (let i = startIndex; i + 1 < args.length; i += 2) {
        const key = String(args[i] ?? "").trim();
        if (key) options[key] = String(args[i + 1] ?? "");
      }
      return options;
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

    function setSafeCookie(args, reload) {
      const name = String(args[0] ?? "");
      const value = String(args[1] ?? "");
      if (!name) return false;
      const lower = value.toLowerCase();
      const unquoted = /^".+"$/.test(lower) ? lower.slice(1, -1) : lower;
      if (!SAFE_COOKIE_VALUES.includes(unquoted)) {
        if (!/^-?\d+$/.test(unquoted) || _Math.abs(_Number(unquoted)) > 0x7FFF) return false;
      }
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

    function setTrustedStorageItem(storageName, args) {
      if (args.length < 2) return false;
      const time = new _Date();
      return setStorageItem(storageName, [args[0], withCurrentTime(args[1], time, time.toString())]);
    }

    /// Splits at the commas outside quotes and brackets, as `SelectorNesting` in Swift does.
    function splitAtCommas(text) {
      const parts = [""];
      let quote = "";
      let depth = 0;
      for (let i = 0; i < text.length; i++) {
        const ch = text[i];
        if (ch === "," && !quote && depth === 0) {
          parts.push("");
          continue;
        }
        parts[parts.length - 1] += ch;
        if (ch === "\\" && i + 1 < text.length) parts[parts.length - 1] += text[++i];
        else if (quote) quote = ch === quote ? "" : quote;
        else if (ch === "\"" || ch === "'") quote = ch;
        else if ("([".includes(ch)) depth += 1;
        else if (")]".includes(ch)) depth = _Math.max(0, depth - 1);
      }
      return parts.map((part) => part.trim());
    }

    /// The elements a selector finds. After `>>>` it goes on in the shadow roots of the elements before it.
    function queryThroughShadows(selector) {
      const parts = selector.split(">>>");
      const last = parts.pop();
      let roots = [document];
      for (const part of parts) {
        roots = roots.flatMap((root) => [...root.querySelectorAll(part)]).map((host) => host.shadowRoot).filter(Boolean);
      }
      return roots.flatMap((root) => [...root.querySelectorAll(last)]);
    }

    function queryXPath(expression) {
      const found = document.evaluate(expression, document, null, 7 /* ORDERED_NODE_SNAPSHOT_TYPE */, null);
      const elements = [];
      for (let i = 0; i < found.snapshotLength; i++) {
        const node = found.snapshotItem(i);
        if (node.nodeType === 1) elements.push(node);
      }
      return elements;
    }

    function isVisible(element) {
      const box = element.getBoundingClientRect();
      if (box.width === 0 || box.height === 0) return false;
      return element.checkVisibility?.({ opacityProperty: true, visibilityProperty: true }) ?? true;
    }

    /// The steps of `trusted-click-element`: milliseconds to wait, or a function that finds the element to click.
    function parseClickSteps(text) {
      const steps = splitAtCommas(text).map((directive) => {
        if (/^\d+$/.test(directive)) return _Number(directive);
        const [, whenVisible, xpath, target] = /^(when-visible:)?(xpath:)?(.*)$/s.exec(directive);
        if (!target.trim()) return null;
        const query = xpath ? queryXPath : queryThroughShadows;
        return () => query(target).find((element) => !whenVisible || isVisible(element));
      });
      return steps.includes(null) || !steps.some((step) => typeof step === "function") ? null : steps;
    }

    /// Whether the cookies and stored items are as `conditions` asks, such as `!cookie:consent, localStorage:/^promo/=yes`.
    /// Null when a condition is not one Aspis knows.
    function meetsConditions(conditions) {
      if (!conditions) return true;
      let all = true;
      for (const condition of splitAtCommas(conditions)) {
        const [, negated, place, pattern] = /^(!?)(cookie|localStorage):(.+)$/s.exec(condition) || [];
        if (!pattern) return null;
        const [, key, value] = /^(\/.+\/[a-z]*|[^=]*)(?:=(.*))?$/s.exec(pattern);
        const entries = [];
        try {
          if (place === "cookie") {
            for (const pair of String(document.cookie || "").split(";")) {
              const [name, ...rest] = pair.split("=");
              if (name.trim()) entries.push([name.trim(), rest.join("=").trim()]);
            }
          } else {
            for (let i = 0; i < localStorage.length; i++) {
              const name = localStorage.key(i);
              entries.push([name, localStorage.getItem(name) ?? ""]);
            }
          }
        } catch {
          // The page may not store anything, so there is nothing.
        }
        // A regular expression without a value may ask about both, as in /^consent[^=]*=no/.
        const isRegex = key.startsWith("/");
        const found = entries.some(([name, content]) => value === undefined
          ? toRegex(key).test(isRegex ? `${name}=${content}` : name)
          : toRegex(key).test(name) && toRegex(value, true).test(content));
        if (found === Boolean(negated)) all = false;
      }
      return all;
    }

    /// Clicks one element after the other. Each may take 10 seconds to appear, not counting the time the page itself loads.
    function clickInOrder(steps, delay) {
      const interval = 100;
      const patience = 100;
      let triesLeft = patience;
      const proceed = () => {
        const step = steps[0];
        if (typeof step === "number") {
          steps.shift();
          if (steps.length > 0) _setTimeout(proceed, step);
          return;
        }
        let element;
        try {
          element = step();
        } catch {
          return; // Not a selector, so waiting does not help.
        }
        if (element) {
          steps.shift();
          triesLeft = patience;
          if (_click && element instanceof HTMLElement) callNative(_click, element, []);
          else element.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, composed: true }));
        } else if (document.readyState !== "loading") {
          triesLeft -= 1;
        }
        if (steps.length > 0 && triesLeft > 0) _setTimeout(proceed, interval);
      };
      if (delay > 0) _setTimeout(proceed, delay);
      else proceed();
    }

    // The names are those of `AuditedScriptlet` in Swift. A test compares them.
    const SCRIPTLETS = Object.freeze({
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
      },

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

      "no-setTimeout-if"(args) {
        return preventTimer("setTimeout", args);
      },

      "no-setInterval-if"(args) {
        return preventTimer("setInterval", args);
      },

      // uBlock Origin defaults: an omitted delay means 1000 ms, `*` any delay; the boost factor is
      // clamped to 0.001–50 and defaults to 0.05.
      "nano-setTimeout-booster"(args) {
        return installBooster("setTimeout", args);
      },

      "nano-setInterval-booster"(args) {
        return installBooster("setInterval", args);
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

      // prevent-xhr(propsToMatch, randomize)
      "no-xhr-if"(args) {
        if (typeof XMLHttpRequest === "undefined") return false;
        const props = parsePropsToMatch(args[0]);
        if (!props) return false;
        const bodyArg = args[1] || "";
        if (bodyArg !== "" && bodyArg !== "true") return false;
        const details = new _WeakMap();
        const proto = XMLHttpRequest.prototype;
        const openOK = wrapApply(proto, "open", (target, thisArg, callArgs) => {
          let url = String(callArgs[1] ?? "");
          try {
            if (typeof location !== "undefined") url = new URL(url, location.href).href;
          } catch {}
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
          const body = bodyArg === "true" ? randomText(30) : "";
          const fields = {
            readyState: 4, status: 200, statusText: "OK", responseText: body, response: body, responseURL: request.url
          };
          for (const key of _keys(fields)) {
            try { _defineProperty(thisArg, key, { value: fields[key], configurable: true }); } catch {}
          }
          const emit = () => {
            for (const type of ["readystatechange", "load", "loadend"]) {
              try {
                if (typeof thisArg.dispatchEvent === "function" && typeof Event === "function") {
                  thisArg.dispatchEvent(new Event(type));
                } else if (typeof thisArg["on" + type] === "function") {
                  thisArg["on" + type]({ type });
                }
              } catch {}
            }
          };
          if (_setTimeout) _setTimeout(emit, 1);
          else emit();
          return undefined;
        });
        return openOK && sendOK;
      },

      // prevent-fetch(propsToMatch, responseBody, responseType)
      "no-fetch-if"(args) {
        if (typeof Response === "undefined") return false;
        const props = parsePropsToMatch(args[0]);
        if (!props) return false;
        const bodyArg = args[1] || "";
        const bodies = { "": "", emptyStr: "", emptyObj: "{}", emptyArr: "[]", true: null };
        if (!_hasOwn.call(bodies, bodyArg)) return false;
        const typeArg = args[2] || "";
        if (!["", "basic", "cors", "default", "error", "opaque"].includes(typeArg)) return false;
        return wrapApply(globalThis, "fetch", (target, thisArg, callArgs) => {
          const details = fetchDetails(callArgs);
          if (!matchProps(props, details)) {
            return callNative(target, thisArg, callArgs);
          }
          const body = bodyArg === "true" ? randomText(30) : bodies[bodyArg];
          const response = new Response(body, { status: 200, statusText: "OK" });
          try {
            _defineProperty(response, "url", { value: details.url || "", configurable: true });
            if (typeArg) _defineProperty(response, "type", { value: typeArg, configurable: true });
          } catch {}
          return _Promise.resolve(response);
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

      "noeval-if"(args) {
        const needle = args[0] || "";
        return wrapApply(globalThis, "eval", (target, thisArg, callArgs) => {
          if (matchNeedle(needle, String(callArgs[0] ?? ""))) {
            return undefined;
          }
          return callNative(target, thisArg, callArgs);
        });
      },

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
      },

      "json-edit-fetch-response"(args) {
        return jsonEditFetchResponse(args, false);
      },

      "trusted-json-edit-fetch-response"(args) {
        return jsonEditFetchResponse(args, true);
      },

      "json-edit-xhr-response"(args) {
        return jsonEditXHRResponse(args, false);
      },

      "trusted-json-edit-xhr-response"(args) {
        return jsonEditXHRResponse(args, true);
      },

      "edit-inbound-object"(args) {
        return editInboundObject(args, false);
      },

      "trusted-edit-inbound-object"(args) {
        return editInboundObject(args, true);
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
      },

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
        runOnChanges(clean, { attributes: true, attributeFilter: attrs });
        clean();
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
        runOnChanges(clean, { attributes: true, attributeFilter: ["class"] });
        clean();
        return true;
      },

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

      "remove-cookie"(args) {
        if (typeof document === "undefined") return false;
        const rx = toRegex(args[0] || "", true);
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
            if (name && testAnew(rx, name)) {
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
      },

      "set-local-storage-item"(args) {
        return setStorageItem("localStorage", args);
      },

      "set-session-storage-item"(args) {
        return setStorageItem("sessionStorage", args);
      },

      // trusted-set-local-storage-item(key, value): any value, with the keywords for the time.
      "trusted-set-local-storage-item"(args) {
        return setTrustedStorageItem("localStorage", args);
      },

      "trusted-set-session-storage-item"(args) {
        return setTrustedStorageItem("sessionStorage", args);
      },

      // trusted-click-element(steps, conditions, delay), written from uBlock Origin's documentation: answers a cookie banner
      // by clicking its buttons in order. The conditions count at the start, so before the page can answer them itself.
      "trusted-click-element"(args) {
        if (typeof document === "undefined" || !_setTimeout) return false;
        const steps = parseClickSteps(args[0] || "");
        const delay = args[2] || "0";
        if (!steps || !/^\d+$/.test(delay) || !meetsConditions(args[1] || "")) return false;
        clickInOrder(steps, _Number(delay));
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

      "bab-defuser"() {
        return SCRIPTLETS["no-setTimeout-if"](["BlockAdBlock"]);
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
