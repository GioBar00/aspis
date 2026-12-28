// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Runs in each page, but apart from the page's own scripts, which can neither see it nor talk to it.
 * It applies the procedural hiding rules, answers cookie banners, reports both, and looks for ads when someone asks for it.
 * The scriptlets do not pass through here: the service worker puts them into the page itself.
 */
(() => {
  "use strict";

  const api = typeof browser !== "undefined" ? browser : chrome;

  function resolveEffectiveHostname() {
    const clean = (host) => String(host || "").toLowerCase().replace(/\.$/, "");
    const direct = clean(location.hostname);
    if (direct) return direct;
    // Fallback for `about:blank` / `srcdoc` iframes using parent or referrer origin
    try {
      const parentHost = window.parent !== window && clean(window.parent.location.hostname);
      if (parentHost) return parentHost;
    } catch {}
    try {
      const referrer = new URL(document.referrer);
      if (/^https?:$/.test(referrer.protocol)) return clean(referrer.hostname);
    } catch {}
    return "";
  }

  const hostname = resolveEffectiveHostname();
  if (!hostname) return;

  function reportActivity(entries) {
    api.runtime.sendMessage({ type: "RECORD_ACTIVITY", entries: entries.slice(0, 20) }).catch(() => {});
  }

  function runProceduralPass(rules) {
    const matches = globalThis.AspisProcedural.applyProceduralRules(rules);
    if (matches.length === 0) return;
    reportActivity(matches.map((m) => ({
      kind: "procedural",
      label: "Procedural hide/remove",
      detail: `${String(m.raw || "").slice(0, 180)} (${m.count})`,
      hostname
    })));
  }

  /// Applies the rules now, or once the page is read, and again at most every 150 ms while elements are added.
  function keepApplying(rules) {
    let timer = null;
    new MutationObserver(() => {
      timer ??= setTimeout(() => {
        timer = null;
        runProceduralPass(rules);
      }, 150);
    }).observe(document.documentElement || document, { childList: true, subtree: true });

    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", () => runProceduralPass(rules), { once: true });
    } else {
      runProceduralPass(rules);
    }
  }

  async function bootstrap() {
    try {
      const response = await api.runtime.sendMessage({
        type: "GET_SITE_RULES",
        hostname
      });
      if (!response || response.allowlisted) return;

      if (response.enableProceduralCosmetics && Array.isArray(response.procedural) && response.procedural.length > 0) {
        keepApplying(response.procedural);
      }
      globalThis.AspisBannerClicks.followRules(response.bannerClicks || [], (clicked) =>
        reportActivity([{ kind: "click", label: "Cookie banner", detail: clicked, hostname }]));
    } catch {
      // Service worker may still be waking; skip cleanly without affecting host page.
    }
  }

  const AI_SCAN_KEYWORDS = /\b(ad|ads|advert|advertisement|sponsor|sponsored|promoted|promo|cookie|consent|cmp|onetrust|didomi|cookiebot|gdpr|privacy|newsletter|subscribe|signup|paywall|adblock|anti[-_]?adblock|modal|overlay|popup|popover|sticky|floating|banner|outbrain|taboola)\b/i;
  const SAFE_IDENT = /^[A-Za-z_][A-Za-z0-9_-]{1,42}$/;
  const BARE_TAG_RE = /^[a-z]+$/i;

  /// The ID and classes that need no escaping in a selector.
  function safeNames(el) {
    const id = typeof el.id === "string" ? el.id.trim() : "";
    return { id: SAFE_IDENT.test(id) ? id : "", classes: Array.from(el.classList).filter((c) => SAFE_IDENT.test(c)) };
  }

  function buildCleanSelector(el, { id, classes }) {
    if (id) return `#${id}`;
    const tag = el.tagName.toLowerCase();
    if (classes.length > 0) return `${tag}.${classes.slice(0, 2).join(".")}`;
    const role = el.getAttribute("role") || "";
    if (SAFE_IDENT.test(role)) return `${tag}[role="${role}"]`;
    // Never return a bare HTML tag (`div`, `section`, `aside`, `article`, `header`, `form`)
    return "";
  }

  function extractSanitizedTextSnippet(el) {
    // Avoid scraping sensitive input/form fields
    if (el.querySelector("input[type='password'], input[type='email'], input[name*='card' i]")) {
      return "";
    }
    const rawText = (el.innerText || "").replace(/\s+/g, " ").trim();
    return rawText.slice(0, 200);
  }

  function collectDOMCandidates() {
    const vw = Math.max(window.innerWidth || 1, 1);
    const vh = Math.max(window.innerHeight || 1, 1);
    const viewportArea = vw * vh;
    // Deliberately exclude `<form>` elements from Smart AI Scan scraping
    const nodes = document.querySelectorAll("div, section, aside, dialog, article, header, footer, nav");
    const scored = [];
    const seenSelectors = new Set();
    const limit = Math.min(nodes.length, 400);

    for (let i = 0; i < limit; i++) {
      const el = nodes[i];
      if (el.closest("form")) continue;
      const rect = el.getBoundingClientRect();
      if (rect.width < 24 || rect.height < 20) continue;

      const style = window.getComputedStyle(el);
      if (style.display === "none" || style.visibility === "hidden" || style.opacity === "0") continue;

      const names = safeNames(el);
      const selector = buildCleanSelector(el, names);
      if (!selector || BARE_TAG_RE.test(selector) || seenSelectors.has(selector)) continue;

      const isFixedOrSticky = style.position === "fixed" || style.position === "sticky";
      const zIndex = Number.parseInt(style.zIndex, 10) || 0;
      const ariaRole = (el.getAttribute("role") || "").toLowerCase();
      const idAttr = names.id;
      const classNames = names.classes.slice(0, 12);
      const textSnippet = extractSanitizedTextSnippet(el);
      const coverage = Math.min(100, Math.round(((rect.width * rect.height) / viewportArea) * 100));

      const metadataSignal = `${idAttr} ${classNames.join(" ")} ${ariaRole} ${textSnippet}`;
      const keywordHit = AI_SCAN_KEYWORDS.test(metadataSignal);
      const dialogLike = ariaRole === "dialog" || ariaRole === "alertdialog" || el.tagName === "DIALOG";

      if (!isFixedOrSticky && !keywordHit && !dialogLike && zIndex < 50) {
        continue;
      }

      seenSelectors.add(selector);

      let priority = 0;
      if (isFixedOrSticky) priority += 3;
      if (keywordHit) priority += 4;
      if (dialogLike) priority += 3;
      if (zIndex >= 50) priority += 2;
      if (coverage >= 8 && coverage <= 95) priority += 1;

      scored.push({
        priority,
        candidate: {
          selector,
          tagName: el.tagName.toLowerCase(),
          idAttr,
          classNames,
          textSnippet,
          ariaRole,
          isFixedOrSticky,
          zIndex,
          viewportCoveragePercent: coverage
        }
      });
    }

    scored.sort((a, b) => b.priority - a.priority);
    return scored.slice(0, 12).map((item) => item.candidate);
  }

  if (window === window.top) {
    api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
      if (message?.type === "SCAN_DOM_CANDIDATES") {
        try {
          const candidates = collectDOMCandidates();
          sendResponse({ ok: true, hostname, candidates });
        } catch (err) {
          sendResponse({ ok: false, error: String(err?.message || err), candidates: [] });
        }
        return false;
      }

      if (message?.type === "HIDE_SELECTOR_PREVIEW") {
        const selector = typeof message.selector === "string" ? message.selector.trim() : "";
        if (!selector || BARE_TAG_RE.test(selector)) {
          sendResponse({ ok: false });
          return false;
        }
        try {
          const matched = document.querySelectorAll(selector);
          for (const el of matched) {
            if (el !== document.documentElement && el !== document.body) {
              el.style.setProperty("display", "none", "important");
            }
          }
          if (matched.length > 0) {
            reportActivity([{
              kind: "ai",
              label: "Smart AI Hide",
              detail: `${selector.slice(0, 160)} (${matched.length})`,
              hostname
            }]);
          }
          sendResponse({ ok: true, hiddenCount: matched.length });
        } catch {
          sendResponse({ ok: false });
        }
        return false;
      }

      return undefined;
    });
  }

  bootstrap();
})();
