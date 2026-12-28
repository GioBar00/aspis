// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Known scripts that look for ad blockers: stand-ins that find none. */

define({
  "bab-defuser"() {
    return preventTimer("setTimeout", ["BlockAdBlock"]);
  },

  "fuckadblock-defuser"() {
    const noopFab = function () {};
    noopFab.prototype = {
      check() { return false; },
      clearEvent() {},
      emitEvent() { return this; },
      on(detected, fn) { if (!detected && typeof fn === "function") fn(); return this; },
      onDetected() { return this; },
      onNotDetected(fn) { if (typeof fn === "function") fn(); return this; },
      setOption() { return this; }
    };
    const instance = new noopFab();
    setConstantChain("FuckAdBlock", noopFab);
    setConstantChain("BlockAdBlock", noopFab);
    setConstantChain("fuckAdBlock", instance);
    setConstantChain("blockAdBlock", instance);
    return true;
  },

  // For pages that ask whether the script of PopAds has run.
  "popads-dummy"() {
    setConstantChain("PopAds", {});
    setConstantChain("popns", {});
    return true;
  },

  "popads.net"() {
    installAbortTrap("PopAds", () => false, () => true);
    installAbortTrap("popns", () => false, () => true);
    return true;
  }
});
