// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* The add-ons for all websites that change something in the page: puts their scripts into each page and frame that begins to load. They are
 * not registered like the add-ons for one website, because a registered script would also run in frames on websites with an exception. */
"use strict";

/// `part` is what an exception for a website leaves out (`WebsitePart` in the app). A paused website is always left out.
const PAGE_ADDONS = [
  { setting: "stopsAutoplay", script: "addon-autoplay.js", part: "autoplay" },
  { setting: "usesAppleVideoControls", script: "addon-controls.js", part: "videoControls" },
  { setting: "allowsCopyAndPaste", script: "addon-copy.js", part: "copyAndPaste" },
  { setting: "asksNotToSell", script: "addon-do-not-sell.js", part: "doNotSell" }
];

async function startPageAddons(details) {
  const { tabId, frameId, url } = details;
  const state = await loadCachedState();
  const on = PAGE_ADDONS.filter(({ setting }) => state.settings[setting]);
  if (on.length === 0) return;
  const frame = extractHostnameFromURL(url);
  const page = frameId === 0 ? frame : await hostOfTab(tabId);
  if (!page) return;
  const files = on.filter(({ part }) => {
    const exempt = websitesWithout(part, state);
    return !isDomainInList(page, exempt) && !isDomainInList(frame, exempt);
  }).map(({ script }) => script);
  if (files.length === 0 || !await stillShows(details)) return;
  await api.scripting.executeScript({ target: { tabId, frameIds: [frameId] }, world: "MAIN", injectImmediately: true, files });
}
