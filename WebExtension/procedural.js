// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Applies uBlock Origin's procedural hiding rules (:has-text, :upward, :remove, :style, :xpath, :matches-css, …), which arrive as steps
 * from `ProceduralSelectorParser`.
 *
 * Runs apart from the page's scripts and leaves no marks on its elements that a page could look for: what is hidden is remembered here.
 */
(() => {
  "use strict";

  const { toRegex, testAnew, elementsByXPath } = globalThis.AspisMatching;
  const hiddenElements = new WeakSet();
  const appliedStyles = new WeakMap();
  const NON_VISUAL = new Set(["head", "link", "meta", "script", "style"]);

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

  /// What a selector finds that follows an element: inside it, beside it with `+` or `~`, or `narrow`, the element itself.
  function follow(el, selector, narrows = false) {
    if (!narrows && !/^[+~]/.test(selector)) return el.querySelectorAll(selector.startsWith(">") ? `:scope ${selector}` : selector);
    const parent = el.parentElement;
    if (!parent) return narrows && el.matches(selector) ? [el] : [];
    const place = Array.prototype.indexOf.call(parent.children, el) + 1;
    return parent.querySelectorAll(`:scope > :nth-child(${place})${selector}`);
  }

  function unquoted(text) {
    return /^(["']).*\1$/s.test(text) ? text.slice(1, -1) : text;
  }

  /// The attribute and its value in `name="value"`, `"name"="value"`, `/pattern/=/pattern/` or `"name=value"`.
  function attributeTest(arg) {
    const [, name, value] = /^("[^"]*"|'[^']*'|\/(?:\\.|[^/\\])+\/|[^=]*)(?:=(.*))?$/s.exec(arg) || [];
    if (name === undefined) return () => false;
    if (value === undefined && unquoted(name).includes("=")) return attributeTest(unquoted(name));
    const nameRx = toRegex(unquoted(name), true);
    const valueRx = value ? toRegex(unquoted(value), true) : null;
    return (el) => el.getAttributeNames().some((attr) => testAnew(nameRx, attr) && (!valueRx || testAnew(valueRx, el.getAttribute(attr))));
  }

  /// The elements beside the ones to keep and beside all around them, up to the whole page.
  function othersThan(kept) {
    const around = new Set();
    for (let el of kept) for (; el && el !== document.body && el !== document.head; el = el.parentElement) around.add(el);
    return collect(around, (el) => [...(el.parentElement?.children || [])].filter((other) => !around.has(other) && !NON_VISUAL.has(other.localName)));
  }

  /// Whether one of the selectors with steps finds something, beginning at the element.
  function matchesAny(el, chains) {
    return chains.some(({ baseSelector, steps }) => {
      let elements = baseSelector ? collect([el], () => follow(el, baseSelector)) : [el];
      for (const step of steps) elements = elements.length > 0 ? evaluateStep(elements, step) : elements;
      return elements.length > 0;
    });
  }

  function evaluateStep(elements, step) {
    const { op, arg, inner } = step;
    switch (op) {
      case "has":
        return elements.filter((el) => matchesAny(el, inner));

      case "not":
        return elements.filter((el) => !matchesAny(el, inner));

      case "has-text": {
        const rx = toRegex(arg);
        return elements.filter((el) => testAnew(rx, el.textContent || ""));
      }

      case "min-text-length": {
        const minLen = Number(arg) || 0;
        return elements.filter((el) => (el.textContent || "").trim().length >= minLen);
      }

      case "matches-path":
        return testAnew(toRegex(arg), location.pathname + location.search) ? elements : [];

      case "matches-media":
        return matchMedia(arg).matches ? elements : [];

      case "matches-attr": {
        const test = attributeTest(arg);
        return elements.filter(test);
      }

      case "matches-css": {
        const [, pseudo, prop, value] = /^(?:(before|after)\s*,)?\s*([^:]*?)\s*:\s*(.*)$/s.exec(arg) || [];
        if (!prop) return [];
        const rx = toRegex(value, true);
        return elements.filter((el) => testAnew(rx, getComputedStyle(el, pseudo ? `::${pseudo}` : null).getPropertyValue(prop)));
      }

      case "select":
        return collect(elements, (el) => follow(el, arg));

      case "narrow":
        return collect(elements, (el) => follow(el, arg, true));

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
        return collect(elements, (el) => elementsByXPath(arg, el));

      case "others":
        return othersThan(elements);

      default:
        // A rule that this version does not know must not hide more than it says.
        return [];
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
      // Without a selector to begin with, the steps start at the whole page.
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
