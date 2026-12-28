// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Something harmless in place of a file that was blocked, for `$redirect` rules. The network rules of Safari can only block, and many
   pages take a file that fails to load for a sign of an ad blocker. */

const EMPTY_IMAGE = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";

/// Turns the news that an element could not load its file into the news that it did.
function standInForFile(tag, pattern) {
  if (typeof document === "undefined") return false;
  const onError = (event) => {
    const element = event.target;
    if (element?.localName !== tag || !matchNeedle(pattern, element.src)) return;
    if (tag === "img") {
      // A page can also look at the size of an image. The new one brings its own `load`.
      if (element.src === EMPTY_IMAGE) return;
      event.stopImmediatePropagation();
      element.removeAttribute("srcset");
      element.src = EMPTY_IMAGE;
    } else {
      event.stopImmediatePropagation();
      element.dispatchEvent(new Event("load"));
    }
  };
  globalThis.addEventListener("error", onError, true);
  // An image loads without being in the page, and then only it hears of the error.
  const { get, set } = (tag === "img" && _getOwnPropertyDescriptor(HTMLImageElement.prototype, "src")) || {};
  if (set) {
    _defineProperty(HTMLImageElement.prototype, "src", {
      configurable: true,
      enumerable: true,
      get,
      set(value) {
        if (!this.isConnected) this.addEventListener("error", onError, true);
        set.call(this, value);
      }
    });
  }
  return true;
}

/// Answers a request that failed with an empty text.
function standInForAnswer(pattern) {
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
        describeAnswer(thisArg, url, "");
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
      const response = new Response("", { status: 200, statusText: "OK" });
      _defineProperty(response, "url", { value: url, configurable: true });
      return response;
    });
  });
  return sendOK && fetchOK;
}

define({
  // stand-in(kind, pattern): what `RedirectRule` in Swift makes of `$redirect` and `$redirect-rule`.
  "stand-in"(args) {
    if (!args[1]) return false;
    switch (args[0]) {
      case "script": return standInForFile("script", args[1]);
      case "image": return standInForFile("img", args[1]);
      case "request": return standInForAnswer(args[1]);
      default: return false;
    }
  }
});
