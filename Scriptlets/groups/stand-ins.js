// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Something harmless in place of a file that was blocked, for `$redirect` rules. The network rules of Safari can only block, and many
   pages take a file that fails to load for a sign of an ad blocker, or need the program in it. */

const EMPTY_IMAGE = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";

/// A tenth of a second of silence: 800 samples of one byte, after the header of a WAV file.
const makeSilence = () =>
  `data:audio/wav;base64,${btoa(`RIFF\x44\x03\0\0WAVEfmt \x10\0\0\0\x01\0\x01\0\x40\x1f\0\0\x40\x1f\0\0\x01\0\x08\0data\x20\x03\0\0${"\x80".repeat(800)}`)}`;

/// Runs in the page as the blocked file would have.
const PROGRAMS = {
  // @programs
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
