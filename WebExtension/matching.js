// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* How the rules find text and elements, for the scripts that run apart from the page's own. `page-scriptlets.js` cannot use this: it is
 * put into the page as one function that brings all it needs.
 */
(() => {
  "use strict";

  /// The pattern of a rule: `/regular expression/flags`, or text to look for, or if `isWhole`, the text itself.
  function toRegex(pattern, isWhole = false) {
    const literal = /^\/(.+)\/([dgimsuvy]*)$/.exec(pattern);
    try {
      if (literal) return new RegExp(literal[1], literal[2]);
      const text = pattern.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      return new RegExp(isWhole ? `^${text}$` : text);
    } catch {
      return /^\b$/;
    }
  }

  /// With the flag `g` or `y`, a pattern would go on where the last match ended, in the text of another element.
  function testAnew(rx, text) {
    rx.lastIndex = 0;
    return rx.test(text);
  }

  function elementsByXPath(expression, start) {
    const found = document.evaluate(expression, start, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE, null);
    return Array.from({ length: found.snapshotLength }, (_, i) => found.snapshotItem(i)).filter((node) => node.nodeType === 1);
  }

  globalThis.AspisMatching = Object.freeze({ toRegex, testAnew, elementsByXPath });
})();
