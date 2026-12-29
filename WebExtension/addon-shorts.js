// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Aspis: Extra — the add-on Shorts as Videos on YouTube
 * Registered by the service worker only while the add-on is on. Runs in the isolated world: every Short is also a normal video with the
 * same ID, so this only changes the address. It needs nothing from YouTube but the addresses of its links.
 */
(() => {
  "use strict";

  if (globalThis.__aspisOpensShorts || window !== window.top) return;
  globalThis.__aspisOpensShorts = true;

  /// The address of the same video in the normal player, or null for anything else.
  function videoAddress(address) {
    const { hostname, pathname } = new URL(address, location.href);
    const id = /^\/shorts\/([\w-]{11})(\/|$)/.exec(pathname)?.[1];
    return id && /(^|\.)youtube\.com$/.test(hostname) ? `/watch?v=${id}` : null;
  }

  function leaveShort() {
    const video = videoAddress(location.href);
    if (video) location.replace(video);
  }

  document.addEventListener("click", (event) => {
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    const video = videoAddress(event.target.closest?.("a[href]")?.href || location.origin);
    if (!video) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    location.assign(video);
  }, true);

  // YouTube opens its own tab for Shorts, and the next one, in the same page. A video begins to load there.
  document.addEventListener("loadstart", leaveShort, true);
  leaveShort();
})();
