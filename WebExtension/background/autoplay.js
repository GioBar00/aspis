// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Stop Autoplay: puts `addon-autoplay.js` into each page and frame that begins to load. It is not registered like the add-ons for one
 * website, because Safari before version 26 cannot leave out single websites from a script for all. */
"use strict";

async function stopAutoplay({ tabId, frameId, url }) {
  const state = await loadCachedState();
  if (!state.settings.stopsAutoplay) return;
  const exempt = websitesWithout("autoplay", state);
  const page = frameId === 0 ? extractHostnameFromURL(url) : await hostOfTab(tabId);
  if (!page || isDomainInList(page, exempt) || isDomainInList(extractHostnameFromURL(url), exempt)) return;
  await api.scripting.executeScript({
    target: { tabId, frameIds: [frameId] }, world: "MAIN", injectImmediately: true, files: ["addon-autoplay.js"]
  });
}
