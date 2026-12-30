// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* What Aspis does on a website, from what is stored. The popup reads it here itself, so that it is right before anybody answers. */
"use strict";

async function aboutWebsite(hostname) {
  const { ALLOWLIST, PARTS_OFF, SETTINGS, META, WEBSITES } = STORAGE_KEYS;
  const stored = await api.storage.local.get([ALLOWLIST, PARTS_OFF, SETTINGS, META, WEBSITES]);
  const { partsInUse = [], hiddenParts = [], pauseEnds = {} } = stored[WEBSITES] || {};
  // One that is over ends with the next answer of the app.
  const pauses = (stored[ALLOWLIST] || []).filter((website) => isDomainInList(hostname, [website]) && !(pauseEnds[website] <= Date.now()));
  const ends = pauses.map((website) => pauseEnds[website]);
  return {
    hostname,
    /// Without it, the app has never answered, and all the rest is only a guess.
    meta: stored[META] || null,
    settings: stored[SETTINGS] || { ...DEFAULT_SETTINGS },
    isAllowlisted: pauses.length > 0,
    /// The last one, if all of them end.
    pauseEnd: ends.length > 0 && ends.every(Boolean) ? Math.max(...ends) : null,
    hiddenParts: hiddenParts.filter(({ website }) => isDomainInList(hostname, [website])),
    partsInUse,
    partsOff: Object.entries(stored[PARTS_OFF] || {}).filter(([, websites]) => isDomainInList(hostname, websites)).map(([part]) => part).sort()
  };
}

/// Everything the popup shows, except the picture, for which it has to look into the page.
async function popupStatus(tabId, tabURL) {
  const website = await aboutWebsite(extractHostnameFromURL(tabURL));
  const { hostname, settings } = website;
  const logKey = tabLogKey(tabId);
  const change = (await api.storage.session.get("aspisChange")).aspisChange;
  const logs = typeof tabId === "number" ? (await api.storage.session.get(logKey))[logKey] : null;
  return {
    ...website,
    isWebPage: Boolean(hostname),
    /// Whether Safari is still loading a change someone made here.
    isChanging: Boolean(hostname) && change?.website === hostname && Date.now() < change.end,
    logs: Array.isArray(logs) ? logs : [],
    fixStep: (await storedFixes())[hostname]?.left[0],
    addons: addonsFor(hostname).map(({ setting }) => setting).filter((setting) => settings[setting]),
    /// Which of the parts are add-ons.
    addonParts: PAGE_ADDONS.map(({ part }) => part)
  };
}
