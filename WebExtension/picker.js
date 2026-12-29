// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Lets the user choose a part of the page to hide (injected on demand in ISOLATED world)
 * The page must not be able to change what is chosen, so:
 * - The bar is in a closed shadow root, and its element has no name a page could look for.
 * - The rule is made once, when a part is chosen. If the page changes the part afterwards, the rule stays as it was shown.
 * - Quotes and backslashes from the page are escaped, or they could end the selector and begin another one.
 */
(() => {
  "use strict";

  const PICKER_ACTIVE_KEY = Symbol.for("aspis.picker.active");
  if (globalThis[PICKER_ACTIVE_KEY]) return;
  globalThis[PICKER_ACTIVE_KEY] = true;

  const api = typeof browser !== "undefined" ? browser : chrome;
  const t = (key) => api.i18n.getMessage(key) || key;
  const hostname = (location.hostname || "").toLowerCase().replace(/\.$/, "").replace(/^www\./, "");

  /// Ends all that listens to the page.
  const listening = new AbortController();
  let currentElement = null;
  let lockedElement = null;
  let lockedRuleText = "";
  /// What the locked part is, in words: its kind and the beginning of its text.
  let lockedWords = null;
  let childHistory = [];
  /// What was hidden since the panel opened, the last one at the end: each rule, and what brings the page back.
  const hidden = [];

  // Frames let everything through while choosing: they would keep the mouse to themselves, and most ads are in
  // frames. Nothing may lie over the page instead, because areas that scroll by themselves would stand still.
  const FRAMES = "iframe, frame, embed, object";
  const frameSheet = new CSSStyleSheet();
  frameSheet.replaceSync(`${FRAMES} { pointer-events: none !important; } * { cursor: crosshair !important; }`);
  const roots = [];
  (function addFrameSheet(root) {
    root.adoptedStyleSheets = [...root.adoptedStyleSheets, frameSheet];
    roots.push(root);
    for (const el of root.querySelectorAll("*")) if (el.shadowRoot) addFrameSheet(el.shadowRoot);
  })(document);

  const host = document.createElement("div");
  host.style.cssText = "all: initial; color-scheme: light dark; position: fixed; inset: 0; z-index: 2147483647; pointer-events: none;";
  const shadow = host.attachShadow({ mode: "closed" });

  const style = document.createElement("style");
  // The radii are those of `Design.swift` in the app.
  style.textContent = `
    :host { --radius-small: 8px; --radius-medium: 14px; --radius-capsule: 999px; }
    .highlight {
      position: fixed;
      border: 2px solid var(--accent);
      background: color-mix(in srgb, var(--accent) 22%, transparent);
      border-radius: var(--radius-small);
      pointer-events: none;
      transition: all 60ms ease-out;
      box-sizing: border-box;
    }
    .hud {
      font: 14px/1.35 -apple-system, system-ui, sans-serif;
      box-sizing: border-box;
      position: fixed;
      bottom: calc(16px + env(safe-area-inset-bottom, 0px));
      right: calc(16px + env(safe-area-inset-right, 0px));
      width: min(380px, calc(100vw - 32px));
      padding: 16px;
      border-radius: var(--radius-medium);
      pointer-events: auto;
      background: Canvas;
      color: CanvasText;
      border: 1px solid color-mix(in srgb, CanvasText 16%, transparent);
      box-shadow: 0 12px 32px rgba(0, 0, 0, 0.28);
      display: flex;
      flex-direction: column;
      gap: 12px;
      max-height: calc(100dvh - 32px);
      overflow-y: auto;
    }
    .hud:focus { outline: none; }
    /* iPhone and iPad: as large as the text size someone chose. */
    @supports (-webkit-touch-callout: none) { .hud { font: -apple-system-body; } }
    @media (prefers-contrast: more) { .hint, .status, summary { opacity: 1 !important; } .hud, button { border-color: CanvasText !important; } }
    .header { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
    .title { font-weight: 700; font-size: 1.07em; margin: 0; }
    .hint { opacity: 0.8; margin: 0; }
    .keys { display: none; }
    @media (hover: hover) { .keys { display: block; } }
    .rule-box {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 0.8em;
      padding: 8px 12px;
      border-radius: var(--radius-small);
      background: color-mix(in srgb, CanvasText 7%, transparent);
      word-break: break-all;
      min-height: 20px;
    }
    .actions { display: flex; gap: 8px; flex-wrap: wrap; }
    button {
      font: inherit;
      font-weight: 600;
      min-height: 44px;
      padding: 8px 16px;
      border-radius: var(--radius-capsule);
      border: 1px solid color-mix(in srgb, CanvasText 18%, transparent);
      background: color-mix(in srgb, CanvasText 6%, transparent);
      color: CanvasText;
      cursor: pointer;
    }
    button:focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
    button:disabled { opacity: 0.4; cursor: default; }
    button.primary {
      background: var(--accent);
      color: Canvas;
      border-color: var(--accent);
    }
    summary { font-size: 0.86em; opacity: 0.8; cursor: pointer; }
    .result { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
    .status { font-size: 0.86em; opacity: 0.85; min-height: 1.2em; }
    [hidden] { display: none; }
  `;

  // The same colours as in `popup.css`.
  const ACCENTS = {
    teal: "light-dark(#1D6F63, #38B29F)",
    bronze: "light-dark(#8A4F17, #D99A50)",
    indigo: "light-dark(#3F48BF, #8C99F5)",
    crimson: "light-dark(#A02327, #F0897E)"
  };
  const accentStyle = document.createElement("style");
  function showTheme(theme) {
    const accent = Object.hasOwn(ACCENTS, theme) ? ACCENTS[theme] : ACCENTS.teal;
    accentStyle.textContent = `.highlight, .hud { --accent: ${accent}; }`;
  }
  showTheme("teal");
  api.storage?.local.get("aspisSettings").then(({ aspisSettings }) => showTheme(aspisSettings?.theme)).catch(() => {});

  function element(tag, { text = "", className = "" } = {}, ...children) {
    const el = document.createElement(tag);
    el.className = className;
    el.append(text, ...children);
    return el;
  }

  function button(key, options) {
    const el = element("button", { text: t(key), ...options });
    el.type = "button";
    return el;
  }

  const highlight = element("div", { className: "highlight" });
  highlight.style.display = "none";

  const closeBtn = button("picker_cancel");
  const header = element("div", { className: "header" },
    element("p", { text: t("picker_title"), className: "title" }), closeBtn);
  const hint = element("p", { text: t("picker_choose"), className: "hint" });

  hint.setAttribute("aria-live", "polite");
  const keys = element("p", { text: t("picker_keys"), className: "hint keys" });

  const widerBtn = button("picker_larger");
  const narrowerBtn = button("picker_smaller");
  const createBtn = button("hide", { className: "primary" });
  widerBtn.disabled = narrowerBtn.disabled = createBtn.disabled = true;
  const actions = element("div", { className: "actions" }, widerBtn, narrowerBtn, createBtn);

  const ruleBox = element("div", { text: `${hostname}##...`, className: "rule-box" });
  const ruleDetails = element("details", {}, element("summary", { text: t("picker_rule") }), ruleBox);

  const status = element("div", { className: "status" });
  status.setAttribute("aria-live", "polite");

  const undoBtn = button("undo");
  undoBtn.hidden = true;
  const result = element("div", { className: "result" }, status, undoBtn);

  const hud = element("div", { className: "hud" }, header, hint, keys, actions, ruleDetails, result);
  hud.setAttribute("role", "dialog");
  hud.setAttribute("aria-label", t("picker_title"));
  hud.tabIndex = -1;
  shadow.append(style, accentStyle, highlight, hud);
  document.documentElement.append(host);
  const focusedBefore = document.activeElement;
  hud.focus({ preventScroll: true }); // For the arrow keys, and so that VoiceOver finds the panel.

  /**
   * Backslash-safe CSS quoted attribute string escaping (prevents `x\"]:upward(99):remove()` breakouts).
   */
  function escapeCSSAttrValue(value) {
    return String(value)
      .replace(/\\/g, "\\\\")
      .replace(/"/g, '\\"')
      .replace(/[\r\n\u0000-\u001F\u007F]/g, " ")
      .trim();
  }

  function deepElementFromPoint(x, y) {
    // Styles are computed again for this, so only where there is a frame.
    const isOverFrame = roots.some((root) => Array.from(root.querySelectorAll(FRAMES)).some((frame) => {
      const rect = frame.getBoundingClientRect();
      return x >= rect.left && x <= rect.right && y >= rect.top && y <= rect.bottom;
    }));
    frameSheet.disabled = isOverFrame;
    const el = innermostElementFromPoint(x, y);
    frameSheet.disabled = false;
    return el;
  }

  function innermostElementFromPoint(x, y) {
    let el = document.elementFromPoint(x, y);
    let depth = 0;
    while (el && el !== host && el.shadowRoot && depth < 12) {
      const inner = el.shadowRoot.elementFromPoint(x, y);
      if (!inner || inner === el) break;
      el = inner;
      depth++;
    }
    return el;
  }

  /// What the page calls the element: its id, classes or a describing attribute. Empty if it has none of them.
  function nameSelector(el) {
    if (el.id && !/^\d/.test(el.id) && el.id.length <= 64) {
      return `#${CSS.escape(el.id)}`;
    }
    const tag = el.tagName.toLowerCase();
    const stableClasses = Array.from(el.classList || [])
      .filter((c) => c.length > 1 && c.length <= 48 && !/^(active|open|show|visible|hover|focus)$/i.test(c))
      .slice(0, 3);
    if (stableClasses.length > 0) {
      return `${tag}.${stableClasses.map((c) => CSS.escape(c)).join(".")}`;
    }
    for (const attr of ["data-testid", "data-ad", "aria-label", "role"]) {
      const val = el.getAttribute(attr);
      if (val && val.length <= 60) {
        const escaped = escapeCSSAttrValue(val);
        if (escaped) {
          return `${tag}[${attr}="${escaped}"]`;
        }
      }
    }
    return "";
  }

  function buildSelector(el) {
    if (!el || el === document.body || el === document.documentElement) return "";
    const name = nameSelector(el);
    if (name) return name;

    // Without a name, the way down to it: from the body, or from the closest element whose name leads only here.
    // A path that starts anywhere, such as `p:nth-of-type(1)`, would hide a part of every block of the website.
    let path = "";
    for (let node = el; node && node !== document.documentElement; node = node.parentElement) {
      if (node === document.body) return `body > ${path}`;
      const ancestorName = node === el ? "" : nameSelector(node);
      if (ancestorName) {
        const selector = `${ancestorName} > ${path}`;
        if (el.getRootNode().querySelectorAll(selector).length === 1) return selector;
      }
      const tag = node.tagName.toLowerCase();
      const siblings = Array.from(node.parentNode?.children || []).filter((s) => s.tagName === node.tagName);
      const step = siblings.length > 1 ? `${tag}:nth-of-type(${siblings.indexOf(node) + 1})` : tag;
      path = path ? `${step} > ${path}` : step;
    }
    return /^[a-z]+$/i.test(path) ? "" : path;
  }

  function computeRuleForElement(target) {
    const selector = buildSelector(target);
    return selector ? `${hostname}##${selector}` : "";
  }

  const KINDS = {
    image: "img, picture, svg, canvas", video: "video, audio", frame: FRAMES, button: "a, button, [role=button], [role=link]",
    text: "p, span, h1, h2, h3, h4, h5, h6, li, blockquote"
  };
  /// Where people type. Nothing of them is read, not even from a part around them.
  const FIELDS = "input, textarea, select, [contenteditable]:not([contenteditable=false]), [role=textbox]";
  const NOT_READ = `${FIELDS}, script, style, noscript, template`;
  /// The app cuts it shorter.
  const LONGEST_TEXT = 200;

  /// So that the app can say later what was hidden (`HiddenPartNote` in the app).
  function describe(el) {
    const seen = visibleText(el), text = seen || labelIn(el);
    const own = Object.keys(KINDS).find((kind) => el.matches(KINDS[kind]));
    // A box with nothing but an ad in it is that ad.
    const inside = seen ? null : ["video", "frame", "image"].find((kind) => el.querySelector(KINDS[kind]));
    const kind = own || inside || (el.childElementCount === 0 && text ? "text" : "area");
    return { kind, text: Array.from(text).slice(0, LONGEST_TEXT).join("") };
  }

  function visibleText(el) {
    if (el.closest(NOT_READ) || el.isContentEditable) return "";
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, (node) =>
      (node.nodeType === Node.ELEMENT_NODE && (node.matches(NOT_READ) || !node.checkVisibility()) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT));
    let text = "";
    while (text.length < LONGEST_TEXT && walker.nextNode()) {
      if (walker.currentNode.nodeType === Node.TEXT_NODE) text = `${text} ${walker.currentNode.data.slice(0, 2 * LONGEST_TEXT)}`.replace(/\s+/g, " ").trimStart();
    }
    return text.trim();
  }

  /// What the website tells people who cannot see the part, or a picture in it.
  function labelIn(el) {
    if (el.closest(NOT_READ) || el.isContentEditable) return "";
    for (const part of [el, ...el.querySelectorAll("img[alt], [aria-label], iframe[title]")].slice(0, 20)) {
      if (part.closest(NOT_READ)) continue;
      const label = (part.getAttribute("aria-label") || part.getAttribute("alt") || part.getAttribute("title") || "").trim();
      if (label) return label;
    }
    return "";
  }

  function positionHighlight(el) {
    if (!el || el === host || el === document.documentElement || el === document.body || el.getClientRects().length === 0) {
      highlight.style.display = "none";
      return;
    }
    const rect = el.getBoundingClientRect();
    highlight.style.display = "block";
    highlight.style.left = `${rect.left}px`;
    highlight.style.top = `${rect.top}px`;
    highlight.style.width = `${rect.width}px`;
    highlight.style.height = `${rect.height}px`;
  }

  function updateOverlay(el, snapshotLock) {
    if (!el || el === host || el === document.documentElement || el === document.body) {
      highlight.style.display = "none";
      return;
    }
    positionHighlight(el);

    const rule = computeRuleForElement(el);
    if (snapshotLock) {
      lockedRuleText = rule;
      lockedWords = describe(el);
    }
    ruleBox.textContent = rule || `${hostname}##...`;
    createBtn.disabled = !lockedRuleText;
    widerBtn.disabled = !(lockedElement && lockedElement.parentElement && lockedElement.parentElement !== document.body);
    narrowerBtn.disabled = childHistory.length === 0;
  }

  function onMouseMove(ev) {
    if (lockedElement) return;
    const target = deepElementFromPoint(ev.clientX, ev.clientY);
    if (!target || target === host) return;
    currentElement = target;
    updateOverlay(target, false);
  }

  function onClick(ev) {
    if (ev.composedPath().includes(host)) return;
    choose(ev, ev.clientX, ev.clientY);
  }

  // iOS sends no click for the parts of a page that are not links or buttons, so taps are recognised here.
  let touchStart = null;

  function onTouchStart(ev) {
    if (ev.composedPath().includes(host)) return;
    ev.stopImmediatePropagation();
    const touch = ev.touches.length === 1 ? ev.touches[0] : null;
    touchStart = touch && { x: touch.clientX, y: touch.clientY };
  }

  function onTouchEnd(ev) {
    const start = touchStart;
    touchStart = null;
    if (ev.composedPath().includes(host)) return;
    ev.stopImmediatePropagation();
    if (!start) return;
    const { clientX, clientY } = ev.changedTouches[0];
    const isTap = Math.hypot(clientX - start.x, clientY - start.y) < 10;
    if (isTap) choose(ev, clientX, clientY);
  }

  function choose(ev, x, y) {
    ev.preventDefault(); // Also keeps a tap on a link from opening it.
    ev.stopImmediatePropagation();
    const target = deepElementFromPoint(x, y);
    // An empty spot of the page keeps what was chosen before.
    if (isPart(target)) lock(target);
  }

  const isPart = (el) => Boolean(el) && ![host, document.body, document.documentElement].includes(el);

  function lock(target, history = []) {
    lockedElement = target;
    childHistory = history;
    updateOverlay(lockedElement, true);
    hint.textContent = t(lockedRuleText ? "picker_adjust" : "picker_choose");
  }

  /// The parts beside or inside another one that take up room on the page.
  const visible = (elements) => Array.from(elements).filter((el) => isPart(el) && el.getClientRects().length > 0);

  /// The arrow keys, for whoever has no pointer: up to what is around a part, down into it, and to its neighbours.
  function move(key) {
    if (!lockedElement) {
      const middle = deepElementFromPoint(innerWidth / 2, innerHeight / 3);
      const first = [currentElement, middle, ...visible(document.body?.children ?? [])].find(isPart);
      if (first) lock(first);
    } else if (key === "ArrowUp") {
      widerBtn.click();
    } else if (key === "ArrowDown") {
      const inside = childHistory.length > 0 ? null : visible(lockedElement.children)[0];
      if (inside) lock(inside); else narrowerBtn.click();
    } else {
      const beside = visible(lockedElement.parentElement?.children ?? []);
      const next = beside[beside.indexOf(lockedElement) + (key === "ArrowRight" ? 1 : -1)];
      if (next) lock(next);
    }
    lockedElement?.scrollIntoView({ block: "nearest" });
    positionHighlight(lockedElement);
  }

  /// Keeps the page from reacting to the press itself, as pop-up ads do.
  function onPress(ev) {
    if (ev.composedPath().includes(host)) return;
    ev.preventDefault();
    ev.stopImmediatePropagation();
  }

  function onViewportChange() {
    const target = lockedElement || currentElement;
    if (target) positionHighlight(target);
  }

  function onKeyDown(ev) {
    if (ev.key === "Escape") {
      ev.preventDefault();
      cleanup();
    } else if (ev.composedPath().includes(host) && ["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight"].includes(ev.key)) {
      ev.preventDefault();
      ev.stopImmediatePropagation();
      move(ev.key);
    }
  }

  function cleanup() {
    listening.abort();
    for (const root of roots) root.adoptedStyleSheets = root.adoptedStyleSheets.filter((sheet) => sheet !== frameSheet);
    host.remove();
    focusedBefore?.focus?.({ preventScroll: true });
    delete globalThis[PICKER_ACTIVE_KEY];
  }

  closeBtn.addEventListener("click", cleanup);

  widerBtn.addEventListener("click", () => {
    if (!lockedElement?.parentElement || lockedElement.parentElement === document.body) return;
    childHistory.push(lockedElement);
    lockedElement = lockedElement.parentElement;
    updateOverlay(lockedElement, true);
  });

  narrowerBtn.addEventListener("click", () => {
    const prev = childHistory.pop();
    if (!prev) return;
    lockedElement = prev;
    updateOverlay(lockedElement, true);
  });

  /// Hides what the rule hides once Safari has it, and returns what undoes that.
  function hideInPage(root, selector) {
    const styles = Array.from(root.querySelectorAll(selector), ({ style }) => [style, style.getPropertyValue("display"), style.getPropertyPriority("display")]);
    for (const [style] of styles) style.setProperty("display", "none", "important");
    return () => styles.forEach(([style, value, priority]) => style.setProperty("display", value, priority));
  }

  /// Sends a change to the app. Returns whether it was made, and says so.
  async function change(message, done) {
    createBtn.disabled = undoBtn.disabled = true;
    status.textContent = t("picker_saving");
    let response;
    try {
      response = await api.runtime.sendMessage(message);
    } catch (err) {
      response = { error: err };
    }
    undoBtn.disabled = false;
    if (!response?.ok) {
      console.error("Aspis:", response?.error);
      status.textContent = t(response?.refused ? "refused" : "failed");
      return false;
    }
    status.textContent = response.reloadFailed ? t("old_rules") : done;
    return true;
  }

  /// Ready for the next part.
  function startOver() {
    lockedElement = currentElement = null;
    lockedRuleText = "";
    lockedWords = null;
    childHistory = [];
    ruleBox.textContent = `${hostname}##...`;
    widerBtn.disabled = narrowerBtn.disabled = createBtn.disabled = true;
    positionHighlight(null);
    undoBtn.hidden = hidden.length === 0;
    closeBtn.textContent = t(hidden.length === 0 ? "picker_cancel" : "done");
    hint.textContent = t(hidden.length === 0 ? "picker_choose" : "picker_next");
    hud.focus({ preventScroll: true });
  }

  createBtn.addEventListener("click", async () => {
    // The rule as it was shown, not a new one: the page may have changed since.
    const rule = lockedRuleText, words = lockedWords, root = lockedElement?.getRootNode();
    if (!rule) return;
    if (await change({ type: "ADD_CUSTOM_RULE", rule, ...words }, t("hidden"))) {
      hidden.push({ rule, showInPage: hideInPage(root, rule.slice(hostname.length + 2)) });
      startOver();
    } else {
      createBtn.disabled = !lockedRuleText;
    }
  });

  undoBtn.addEventListener("click", async () => {
    const { rule, showInPage } = hidden.at(-1);
    if (!await change({ type: "UNDO_HIDDEN_PART", rule }, "")) return;
    hidden.pop();
    showInPage();
    startOver();
  });

  const listen = (type, handler, options) =>
    window.addEventListener(type, handler, { capture: true, signal: listening.signal, ...options });
  for (const type of ["pointerdown", "pointerup", "mousedown", "mouseup"]) listen(type, onPress);
  listen("mousemove", onMouseMove);
  listen("click", onClick);
  listen("touchstart", onTouchStart, { passive: true });
  listen("touchend", onTouchEnd, { passive: false });
  listen("keydown", onKeyDown);
  listen("scroll", onViewportChange);
  listen("resize", onViewportChange);
})();
