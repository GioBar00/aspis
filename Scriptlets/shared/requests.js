// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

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
