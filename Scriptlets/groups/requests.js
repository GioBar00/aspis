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

define({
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
