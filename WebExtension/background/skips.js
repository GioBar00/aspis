// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Skips tracking pages, for `$urlskip` rules: an address that has another one in it is replaced by that one. The app takes the rules
 * apart (`SkipRule.swift`). `link-skips.js` asks before a link is opened, so that the tracker hears nothing. A tracking page that opens in
 * another way, as from an email, is left as soon as it begins to load. */
"use strict";

const SKIP_STEPS = {
  "?": (address, name) => new URL(address).searchParams.get(name),
  "&": (address, position) => [...new URL(address).searchParams.keys()][Number(position) - 1],
  "/": (address, rest) => new RegExp(rest.slice(0, -1)).exec(address)?.[1],
  "#": (address) => new URL(address).hash.slice(1)
};
const decodeBase64 = (text) => new TextDecoder().decode(Uint8Array.from(atob(text), (character) => character.charCodeAt(0)));
const SKIP_CHANGES = {
  "+https": (text) => `https://${text.replace(/^https?:\/\//i, "")}`,
  "-base64": decodeBase64,
  "-safebase64": (text) => decodeBase64(text.replaceAll("-", "+").replaceAll("_", "/")),
  "-uricomponent": decodeURIComponent,
  // uBlock Origin asks for this where another rule blocks the page. Aspis skips before that matters.
  "-blocked": (text) => text
};

/// The address inside another one, or null. Every step has to find something.
function addressInside(address, steps) {
  try {
    let found = address;
    for (const step of steps) {
      found = Object.hasOwn(SKIP_CHANGES, step) ? SKIP_CHANGES[step](found) : SKIP_STEPS[step[0]](found, step.slice(1));
      if (!found) return null;
    }
    const { protocol, hostname, href } = new URL(found);
    return ["http:", "https:"].includes(protocol) && hostname.includes(".") && href !== address ? href : null;
  } catch {
    return null;
  }
}

/// The expressions of the rules, made once.
const skipExpressions = new Map();
function isAbout(rule, address, host) {
  if (!skipExpressions.has(rule.address)) {
    let expression = null;
    try {
      const end = rule.address.lastIndexOf("/");
      expression = rule.address === "*" ? /^/ : new RegExp(rule.address.slice(1, end), rule.address.slice(end + 1));
    } catch {}
    skipExpressions.set(rule.address, expression);
  }
  return Boolean(skipExpressions.get(rule.address)?.test(address)) && (!rule.websites || isExcluded(host, rule.websites));
}

/// Where a tracking page leads, or null for any other address. `from` is the page with the link, if there is one.
async function skippedAddress(address, from) {
  const state = await loadCachedState();
  const { bundle, settings } = state;
  const exempt = websitesWithout("links", state);
  if (!settings.skipsTrackingPages || !bundle?.skipRules?.length || isDomainInList(from, exempt)) return null;
  let current = address;
  // A tracking page can lead to another one.
  for (let count = 0; count < 5; count++) {
    const host = extractHostnameFromURL(current);
    if (!host || isDomainInList(host, exempt)) break;
    const rules = bundle.skipRules.filter((rule) => isAbout(rule, current, host));
    if (rules.some(({ steps }) => steps.length === 0)) break;
    const next = rules.map(({ steps }) => addressInside(current, steps)).find(Boolean);
    if (!next) break;
    current = next;
  }
  return current === address ? null : current;
}

/// When each tab left tracking pages in the last seconds. Safari ends the worker soon after the last page, and this with it.
const timesLeft = new Map();

/// Some websites send people back to the tracking page until they have been there. After a few times, the tab may stay on it.
function goesInCircles(tabId) {
  const now = Date.now();
  const times = [...(timesLeft.get(tabId) || []).filter((time) => now - time < 10_000), now];
  timesLeft.set(tabId, times);
  return times.length > 5;
}

/// If a tab goes to a tracking page, `open` gets the tab, the page behind it, and what Safari said about the tracking page.
async function leaveTrackingPage(details, open) {
  const { tabId, frameId, url } = details;
  const address = frameId === 0 && await skippedAddress(url, "");
  if (address && !goesInCircles(tabId)) await open(tabId, address, details);
}

const openInTab = (tabId, url) => api.tabs.update(tabId, { url });

/// For a tracking page that a server led to: Safari does not say so before the page is there. Replaced, it is not in the way of the back button.
const replacePage = async (tabId, address, details) => await stillShows(details) && api.scripting.executeScript({
  target: { tabId }, injectImmediately: true, func: (page) => location.replace(page), args: [address]
});
