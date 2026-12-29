// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Answers cookie banners by clicking their buttons, for the rules of `trusted-click-element`. They arrive as steps from
 * `ClickRule` in Swift. Written from uBlock Origin's documentation. Where the banner has a button that says no, that one is clicked instead.
 */
(() => {
  "use strict";

  const { toRegex, testAnew, elementsByXPath } = globalThis.AspisMatching;
  const refusals = globalThis.AspisBannerRefusals;
  const INTERVAL = 100;
  /// How often to look for one element: for 10 seconds, not counting the time the page itself loads.
  const TRIES = 100;

  const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  /// Name and value of everything the page stored in `place`.
  function storedItems(place) {
    try {
      if (place === "localStorage") return Object.keys(localStorage).map((name) => [name, localStorage.getItem(name) ?? ""]);
      return document.cookie.split("; ").filter(Boolean).map((pair) => {
        const [name, ...value] = pair.split("=");
        return [name, value.join("=")];
      });
    } catch {
      return []; // The page may not store anything.
    }
  }

  function isMet({ place, key, value, isNegated }) {
    const name = toRegex(key);
    const content = value === undefined ? null : toRegex(value);
    // A regular expression without a value may ask about both, as in /^consent[^=]*=no/.
    const asksAboutBoth = !content && key.startsWith("/");
    const isStored = storedItems(place).some(([itemName, itemValue]) =>
      testAnew(name, asksAboutBoth ? `${itemName}=${itemValue}` : itemName) && (!content || testAnew(content, itemValue)));
    return isStored !== Boolean(isNegated);
  }

  /// The elements of the last selector. Each one before it leads into the shadow roots of what it finds.
  function elementsByPath(path) {
    const search = (roots, selector) => roots.flatMap((root) => [...root.querySelectorAll(selector)]);
    const roots = path.slice(0, -1).reduce((from, host) => search(from, host).map((el) => el.shadowRoot).filter(Boolean), [document]);
    return search(roots, path.at(-1));
  }

  function isVisible(element) {
    const { width, height } = element.getBoundingClientRect();
    return width > 0 && height > 0 && element.checkVisibility({ opacityProperty: true, visibilityProperty: true });
  }

  async function elementFor({ path, xpath, whenVisible }) {
    for (let tries = 0; tries < TRIES;) {
      const elements = path ? elementsByPath(path) : elementsByXPath(xpath, document);
      const element = elements.find((candidate) => !whenVisible || isVisible(candidate));
      if (element) return element;
      if (document.readyState !== "loading") tries += 1;
      await pause(INTERVAL);
    }
    return null;
  }

  function click(element) {
    if (element instanceof HTMLElement) element.click();
    else element.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, composed: true }));
  }

  async function follow({ conditions, delay, steps }, onClick) {
    // Now, before the page can answer them itself.
    if (!conditions.every(isMet)) return;
    await pause(delay);
    for (const step of steps) {
      if (step.wait !== undefined) {
        await pause(step.wait);
        continue;
      }
      const element = await elementFor(step);
      if (!element) return;
      const refusal = refusals.besides(element);
      click(refusal ?? element);
      onClick(step.xpath ?? step.path.join(" >>> "));
      if (refusal) return; // That answers the banner. The steps after it belong to the other way.
      await pause(INTERVAL);
    }
  }

  /// Follows every rule by itself. `onClick` gets what was clicked, as the rule names it.
  function followRules(rules, onClick) {
    // A selector or expression WebKit refuses ends its own rule only: waiting would not help.
    for (const rule of rules) follow(rule, onClick).catch(() => {});
  }

  globalThis.AspisBannerClicks = Object.freeze({ followRules });
})();
