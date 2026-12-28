// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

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
    let response = body;
    if (thisArg.responseType === "json") {
      try { response = _jsonParse(body); } catch { response = null; }
    }
    const fields = {
      readyState: 4, status: 200, statusText: "OK", responseText: body, response, responseURL: request.url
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
