// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* The Aspis button in Safari. It has the colour of the theme, and is grey while blocking is off and on websites where Aspis is paused. */
"use strict";

/// As in the app in light mode: white has to be readable on them.
const THEME_COLORS = { teal: "#1D6F63", bronze: "#8A4F17", indigo: "#3F48BF", crimson: "#A02327" };

function paintButton({ theme, isBlockingOn }, { isPaused = false, tabId } = {}) {
  if (!Object.hasOwn(THEME_COLORS, theme)) return;
  const name = isBlockingOn === false || isPaused ? "icon" : theme;
  api.action?.setIcon?.({ path: { 48: `icons/${name}-48.png`, 96: `icons/${name}-96.png` }, ...(tabId !== undefined && { tabId }) })?.catch?.(() => {});
}

const greyTabKey = (tabId) => `greyTab_${tabId}`;

/// When a page begins to load. Only here, because Safari asks the person for permission as soon as a script wants to know the address of a tab
/// it may not see. A tab that was never grey keeps following the theme.
async function showPageInButton({ tabId, frameId, url }) {
  if (frameId !== 0) return;
  const { settings, allowlist } = await loadCachedState();
  const key = greyTabKey(tabId);
  const isPaused = isDomainInList(extractHostnameFromURL(url || ""), allowlist);
  if (!isPaused && !(await api.storage.session.get(key))[key]) return;
  await (isPaused ? api.storage.session.set({ [key]: true }) : api.storage.session.remove(key));
  paintButton(settings, { tabId, isPaused });
}

const forgetGreyTab = (tabId) => api.storage.session.remove(greyTabKey(tabId));
