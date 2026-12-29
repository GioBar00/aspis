// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Which rules apply to a frame, and the scriptlets injected when a navigation commits. */
"use strict";

/// Tells the same call of a scriptlet from another.
const callKey = (inv) => `${inv.name}::${JSON.stringify(inv.args || [])}`;

/// The first of the items with the same key.
function uniqueBy(items, keyOf) {
  const seen = new Set();
  return items.filter((item) => {
    const key = keyOf(item);
    return !seen.has(key) && seen.add(key);
  });
}

async function resolveRulesForFrame(frameHostname, topLevelHostname, isTopFrame) {
  let state = await loadCachedState();
  if (!state.bundle) {
    await syncFromNativeApp(false);
    state = await loadCachedState();
  }

  const { bundle, allowlist, settings } = state;
  const host = normalizeHost(frameHostname);
  // Pausing the website of the page pauses all frames in it too.
  const allowlisted = isDomainInList(topLevelHostname, allowlist) || isDomainInList(host, allowlist);
  // `site.com>>` is about the frames inside pages of the website, whatever they show.
  const siteKeys = allowlisted || !bundle ? [] : [
    ...domainSuffixes(host), ...entityKeys(host),
    ...(isTopFrame ? [] : [...domainSuffixes(topLevelHostname), ...entityKeys(topLevelHostname)].map((key) => `${key}>>`))
  ];
  const applying = (rules) => (Array.isArray(rules) ? rules.filter((rule) => !isExcluded(host, rule.excludedDomains)) : []);
  const rulesOf = (rulesByKey) => (siteKeys.length === 0 ? [] : [...siteKeys, ...matchingPatterns(host, rulesByKey)]
    .flatMap((key) => applying(rulesByKey?.[key])));
  const works = (part) => !allowlisted && ![topLevelHostname, host].some((name) => isDomainInList(name, state.partsOff[part]));
  const changesPage = works("page");
  const scriptlets = changesPage ? rulesOf(bundle?.scriptletsByDomain).filter((inv) => isScriptletOn(inv, settings)) : [];
  const procedural = changesPage ? [...rulesOf(bundle?.proceduralByDomain), ...applying(bundle?.globalProcedural)] : [];
  const bannerClicks = settings.enableBannerClicks && works("nuisances") ? rulesOf(bundle?.clicksByDomain) : [];

  return {
    allowlisted,
    enableScriptlets: changesPage && Boolean(settings.enableScriptlets),
    enableProceduralCosmetics: changesPage && Boolean(settings.enableProceduralCosmetics),
    scriptlets: uniqueBy(scriptlets, callKey),
    procedural: uniqueBy(procedural, ({ baseSelector, steps }) => JSON.stringify([baseSelector, steps])),
    bannerClicks: uniqueBy(bannerClicks, ({ conditions, delay, steps }) => JSON.stringify([conditions, delay, steps])),
    // The calls a registered shard runs on this host, in its top-level frame.
    atStartKeys: new Set(scriptlets.filter((inv) => inv.atDocumentStart).map(callKey))
  };
}

/// Starts a background sync when the last one is older than a minute, so changes made in the app
/// reach the extension without a Safari restart. The native side answers cheaply when nothing changed.
/// Also when it was just allowed on every website, because the app waits for that to finish its setup.
async function refreshIfStale(state, host) {
  const limit = addonsFor(host).length > 0 ? ADDON_SYNC_STALE_MS : NAVIGATION_SYNC_STALE_MS;
  // The app's side ends a pause when it is asked after its end.
  const isPauseOver = Date.now() >= (state?.meta?.nextPauseEnd ?? Infinity);
  const isStale = isPauseOver || Date.now() - (state?.meta?.lastSyncedAt || 0) > limit;
  if (!isStale && (state.meta.everyWebsite || !await runsOnEveryWebsite())) return;
  if (runningSync) return;
  syncFromNativeApp(false).catch(() => {});
}

/// The rules of the trusted lists that edit YouTube's marked player requests (see scriptlets-youtube.js), and their
/// markers in the order of the rules. The lists write them for www.youtube.com, but the phone site and embedded
/// players need them as well. They do nothing to a request without a marker.
function youTubeRequestRules(bundle) {
  const rules = [];
  const markers = new Set();
  for (const [key, invocations] of Object.entries(bundle?.scriptletsByDomain || {})) {
    if (!isDomainInList(key, YOUTUBE_DOMAINS)) continue;
    for (const inv of invocations) {
      if (inv.name !== "trusted-edit-inbound-object" || inv.args?.[0] !== "JSON.stringify") continue;
      const marker = /\.userAgent\*="([A-Za-z0-9_-]{2,32})"\]/.exec(inv.args[2] || "")?.[1];
      if (marker) markers.add(marker);
      if (/\.userAgent\*?=/.test(inv.args[2] || "")) rules.push(inv);
    }
  }
  return { rules, markers: [...markers] };
}

/// Tells the YouTube script the markers of the current lists. It recognises the object by its key and takes only
/// short plain values from it, so a page that does the same changes nothing but its own requests.
function sendYouTubeMarkers(tabId, frameId, markers) {
  if (markers.length === 0) return;
  api.scripting.executeScript({
    target: { tabId, frameIds: [frameId] },
    world: "MAIN",
    injectImmediately: true,
    func: (values) => { JSON.stringify({ aspisPlayerMarkers: values }); },
    args: [markers]
  }).catch(() => {});
}

async function injectScriptletsForNavigation(details) {
  const { tabId, frameId, url } = details || {};
  if (typeof tabId !== "number" || tabId < 0) return;
  const frameHost = extractHostnameFromURL(url);
  if (!frameHost) return;

  if (frameId === 0) {
    // Queued, not awaited: the injection below must not wait for storage.
    clearTabActivity(tabId);
  }

  const topHost = frameId === 0 ? frameHost : await hostOfTab(tabId);
  if (!topHost) return; // A frame in a page the extension may not see. Safari would ask the person for that page, and run nothing.

  const resolved = await resolveRulesForFrame(frameHost, topHost, frameId === 0);
  if (frameId === 0) refreshIfStale(memCache, frameHost);
  if (resolved.allowlisted || !await stillShows(details)) return;

  // Invocations a registered snapshot shard already ran at document_start are not injected again.
  // Shards run in top-level frames only, and Safari's `*.host` patterns may not match a host
  // written with a trailing dot.
  const shardRan = frameId === 0 && !new URL(url).hostname.endsWith(".") ? resolved.atStartKeys : new Set();
  if (resolved.enableScriptlets && isDomainInList(frameHost, YOUTUBE_DOMAINS)) {
    const { rules, markers } = youTubeRequestRules(memCache?.bundle);
    sendYouTubeMarkers(tabId, frameId, markers);
    const known = new Set(resolved.scriptlets.map(callKey));
    resolved.scriptlets.push(...rules.filter((inv) => !known.has(callKey(inv)) && !isExcluded(frameHost, inv.excludedDomains)));
  }
  const late = resolved.scriptlets.filter((inv) => !shardRan.has(callKey(inv)));
  const atStartCount = resolved.scriptlets.length - late.length;
  const entries = [];
  const addEntry = (label, detail) => entries.push({ kind: "scriptlet", label, detail });

  if (atStartCount > 0) addEntry("document-start", `${atStartCount} scriptlet rule(s) registered at document start`);

  if (late.length > 0) {
    try {
      const results = await api.scripting.executeScript({
        target: { tabId, frameIds: [frameId] },
        world: "MAIN",
        injectImmediately: true,
        func: self.__aspisExecuteScriptlets,
        args: [late.map((inv) => ({ name: inv.name, args: inv.args }))]
      });
      const applied = Array.isArray(results?.[0]?.result) ? results[0].result : [];
      for (const { name, args } of applied) addEntry(name, `${name}(${args.join(", ")})`);
    } catch {
      // Frame may have navigated away or been restricted; ignore cleanly.
    }
  }

  await recordTabActivities(tabId, entries, frameHost);
}
