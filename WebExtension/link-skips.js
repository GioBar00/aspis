// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Changes a link to a tracking page into one to the page behind it, when it is pressed. The rules are in the worker (`background/skips.js`). */
(() => {
  "use strict";

  const api = globalThis.browser ?? globalThis.chrome;
  // `http` or `www`, also in Base64, after the beginning. All other links cannot lead on, or have to wait for the worker's look at the new page.
  const HAS_ADDRESS_INSIDE = /^.+(?:https?(?::|%)|aHR0c|www\.)/i;

  document.addEventListener("pointerdown", async (event) => {
    if (!event.isTrusted) return;
    const link = event.composedPath().find((node) => node.localName === "a" && typeof node.href === "string");
    if (!/^https?:$/.test(link?.protocol) || !HAS_ADDRESS_INSIDE.test(link.href.slice(12))) return;
    const asked = link.href;
    try {
      const { address } = await api.runtime.sendMessage({ type: "GET_SKIPPED_ADDRESS", address: asked }) ?? {};
      if (address && link.href === asked) link.href = address;
    } catch {}
  }, { capture: true, passive: true });
})();
