// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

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
