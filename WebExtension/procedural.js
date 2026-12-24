// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Aspis Layer 2 — Procedural Cosmetic Filtering Engine (ISOLATED world)
 * Evaluates compiled uBO procedural step chains (:has-text, :upward, :remove, :style,
 * :xpath, :matches-css, :matches-attr, :matches-path, :min-text-length, :remove-attr, :remove-class, select).
 *
 * Security & Stealth:
 * - Zero page-visible DOM markers (tracks hidden elements in an isolated-world WeakSet).
 * - Idempotent `:style(...)` tracking in a WeakMap (never appends styles repeatedly across mutation passes).
 * - Never hides or removes `<html>` / `<body>` from an empty `baseSelector`.
 */
(() => {
  "use strict";

  const hiddenElements = new WeakSet();
  const appliedStyles = new WeakMap();

  function toRegex(pattern) {
    const literal = /^\/(.+)\/([dgimsuvy]*)$/.exec(pattern);
    try {
      if (literal) return new RegExp(literal[1], literal[2]);
      return new RegExp(pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
    } catch {
      return /^\b$/;
    }
  }

  /// With the flag `g` or `y`, a pattern would go on where the last match ended, in the text of another element.
  function testAnew(rx, text) {
    rx.lastIndex = 0;
    return rx.test(text);
  }

  /// What `find` gives for each element, each only once. An element for which it fails, as with a wrong selector, gives nothing.
  function collect(elements, find) {
    const found = new Set();
    for (const el of elements) {
      try {
        for (const match of find(el)) if (match) found.add(match);
      } catch {}
    }
    return [...found];
  }

  function evaluateStep(elements, step) {
    const { op, arg } = step;
    switch (op) {
      case "has-text": {
        const rx = toRegex(arg);
        return elements.filter((el) => testAnew(rx, el.textContent || ""));
      }

      case "min-text-length": {
        const minLen = Number(arg) || 0;
        return elements.filter((el) => (el.textContent || "").trim().length >= minLen);
      }

      case "matches-path": {
        const rx = toRegex(arg);
        return rx.test(location.pathname + location.search) ? elements : [];
      }

      case "matches-attr": {
        const eq = arg.indexOf("=");
        const attrName = (eq >= 0 ? arg.slice(0, eq) : arg).replace(/^["']|["']$/g, "");
        const expected = eq >= 0 ? arg.slice(eq + 1).replace(/^["']|["']$/g, "") : null;
        const rx = expected !== null ? toRegex(expected) : null;
        return elements.filter((el) => el.hasAttribute(attrName) && (!rx || testAnew(rx, el.getAttribute(attrName))));
      }

      case "matches-css": {
        const colon = arg.indexOf(":");
        if (colon < 0) return [];
        const prop = arg.slice(0, colon).trim();
        const rx = toRegex(arg.slice(colon + 1).trim());
        return elements.filter((el) => testAnew(rx, getComputedStyle(el).getPropertyValue(prop)));
      }

      case "select": {
        const selector = arg.trim();
        const query = /^[>+~]/.test(selector) ? `:scope ${selector}` : selector;
        return collect(elements, (el) => el.querySelectorAll(query));
      }

      case "upward": {
        const levels = /^\d+$/.test(arg) ? Number(arg) : null;
        return collect(elements, (el) => {
          if (levels === null) return [el.parentElement?.closest(arg)];
          let target = el;
          for (let i = 0; i < levels && target; i++) target = target.parentElement;
          return [target];
        });
      }

      case "xpath":
        return collect(elements, (el) => {
          const found = document.evaluate(arg, el, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE, null);
          return Array.from({ length: found.snapshotLength }, (_, i) => found.snapshotItem(i)).filter((node) => node.nodeType === 1);
        });

      default:
        return elements;
    }
  }

  function applyStyleIdempotently(el, styleDecl) {
    let applied = appliedStyles.get(el);
    if (!applied) {
      applied = new Set();
      appliedStyles.set(el, applied);
    }
    if (applied.has(styleDecl)) {
      return false;
    }
    applied.add(styleDecl);

    let wroteAny = false;
    for (const decl of styleDecl.split(";")) {
      const colon = decl.indexOf(":");
      if (colon < 0) continue;
      const prop = decl.slice(0, colon).trim();
      const raw = decl.slice(colon + 1).trim();
      const value = raw.replace(/!important$/i, "").trim();
      if (!prop || !value) continue;
      el.style?.setProperty(prop, value, value === raw ? "" : "important");
      wroteAny = true;
    }
    return wroteAny;
  }

  function applyActionToElements(elements, actionStep, hadEmptyBaseSelector) {
    let affected = 0;
    const op = actionStep ? actionStep.op : "hide";
    const arg = actionStep ? actionStep.arg : "";

    for (const el of elements) {
      if (!el || !el.isConnected) continue;
      // Defense-in-depth: never hide or remove <html> or <body> from an empty baseSelector rule
      if (hadEmptyBaseSelector && (op === "hide" || op === "remove") && (el === document.documentElement || el === document.body)) {
        continue;
      }
      switch (op) {
        case "remove":
          el.remove();
          affected++;
          break;
        case "style":
          if (arg && applyStyleIdempotently(el, arg)) {
            affected++;
          }
          break;
        case "remove-attr":
          for (const a of arg.split("|").filter(Boolean)) {
            if (el.hasAttribute(a)) {
              el.removeAttribute(a);
              affected++;
            }
          }
          break;
        case "remove-class":
          for (const c of arg.split("|").filter(Boolean)) {
            if (el.classList?.contains(c)) {
              el.classList.remove(c);
              affected++;
            }
          }
          break;
        default:
          if (!hiddenElements.has(el)) {
            el.style.setProperty("display", "none", "important");
            hiddenElements.add(el);
            affected++;
          }
          break;
      }
    }
    return affected;
  }

  const ACTION_OPS = new Set(["remove", "style", "remove-attr", "remove-class"]);

  function evaluateRule(rule) {
    const steps = Array.isArray(rule.steps) ? rule.steps : [];
    const actionStep = ACTION_OPS.has(steps.at(-1)?.op) ? steps.at(-1) : null;
    const filterSteps = actionStep ? steps.slice(0, -1) : steps;
    const hadEmptyBaseSelector = !rule.baseSelector;

    let elements = [];
    if (rule.baseSelector) {
      try {
        elements = Array.from(document.querySelectorAll(rule.baseSelector));
      } catch {}
    } else if (filterSteps[0]?.op === "xpath" && document.documentElement) {
      elements = [document.documentElement];
    }

    for (const step of filterSteps) {
      if (elements.length === 0) break;
      elements = evaluateStep(elements, step);
    }
    return { elements, actionStep, hadEmptyBaseSelector };
  }

  /// Finds what every rule matches first and changes the page after, so the page is laid out once. Does not wait
  /// for a frame to be drawn: a tab in the background draws none, and would keep its ads until it is opened.
  function applyProceduralRules(rules) {
    if (!Array.isArray(rules)) return [];
    return rules
      .map((rule) => ({ rule, ...evaluateRule(rule) }))
      .map(({ rule, elements, actionStep, hadEmptyBaseSelector }) => ({
        raw: rule.raw, count: applyActionToElements(elements, actionStep, hadEmptyBaseSelector)
      }))
      .filter((match) => match.count > 0);
  }

  globalThis.AspisProcedural = Object.freeze({ applyProceduralRules });
})();
