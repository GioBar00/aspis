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
