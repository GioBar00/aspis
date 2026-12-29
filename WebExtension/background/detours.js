// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Takes a tab to another address than the one it goes to. For tracking pages (`skips.js`) and for the add-ons in `other-pages.js`. */
"use strict";

/// When each tab was taken elsewhere in the last seconds. Safari ends the worker soon after the last page, and this with it.
const timesLeft = new Map();

/// Some websites send people back until they have been there. After a few times, the tab may stay.
function goesInCircles(tabId) {
  const now = Date.now();
  const times = [...(timesLeft.get(tabId) || []).filter((time) => now - time < 10_000), now];
  timesLeft.set(tabId, times);
  return times.length > 5;
}

/// If `destinationOf` names another address for the one a tab goes to, `open` gets the tab, that address, and what Safari said.
async function leavePage(details, destinationOf, open) {
  const { tabId, frameId, url } = details;
  const address = frameId === 0 && await destinationOf(url);
  if (address && !goesInCircles(tabId)) await open(tabId, address, details);
}

const openInTab = (tabId, url) => api.tabs.update(tabId, { url });

/// For an address that a server led to: Safari does not say so before the page is there. Replaced, it is not in the way of the back button.
const replacePage = async (tabId, address, details) => await stillShows(details) && api.scripting.executeScript({
  target: { tabId }, injectImmediately: true, func: (page) => location.replace(page), args: [address]
});
