// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Fetches the compiled rules from the app, one sync at a time, and installs the tracking-parameter rules. */
"use strict";

/// Someone who switches blocking off in the app wants to see it soon. On iPhone the app cannot tell this.
const NAVIGATION_SYNC_STALE_MS = 60_000;
/// On websites with an add-on: someone may come straight from turning it on in the app, which cannot tell this on iPhone.
const ADDON_SYNC_STALE_MS = 15_000;
const FIRST_LIST_DNR_RULE_ID = 10_000;
/// Safari also refuses good rules, while its storage for them is locked: after an update, for example. If it still does after so many
/// syncs, it is about the rules themselves, and the next ones get their chance.
const MAX_REFUSALS = 5;
/// Above those of all lists, so that each part of Aspis: Extra only touches its own rules.
const DO_NOT_SELL_RULE_ID = 1_000_000;
let runningSync = null;
let queuedSync = null;

/// Replaces the rules whose IDs are `ours`.
async function replaceRequestRules(ours, addRules) {
  const removeRuleIds = (await api.declarativeNetRequest.getDynamicRules()).map(({ id }) => id).filter(ours);
  await api.declarativeNetRequest.updateDynamicRules({ removeRuleIds, addRules });
}

/// Returns whether Safari has all of them.
async function applyDNRRules(dnrRules, enabled) {
  if (!api.declarativeNetRequest?.updateDynamicRules) return true;
  // One place stays free for Do Not Sell My Data.
  const maxRules = (api.declarativeNetRequest.MAX_NUMBER_OF_DYNAMIC_AND_SESSION_RULES || 4_000) - 1;
  const replaceWith = (addRules) => replaceRequestRules((id) => id < DO_NOT_SELL_RULE_ID, addRules);

  const rules = enabled ? dnrRules.slice(0, maxRules) : [];
  try {
    await replaceWith(rules);
    return true;
  } catch (err) {
    console.warn("[Aspis] Safari refused the DNR rules:", err);
  }
  if (rules.length === 0) return false;

  // Error isolation: keep the built-in tracking-parameter rules even if Safari rejects a list rule
  try {
    await replaceWith(rules.filter((r) => r && r.id < FIRST_LIST_DNR_RULE_ID));
  } catch (err) {
    console.warn("[Aspis] Safari refused the built-in DNR rules too:", err);
  }
  return false;
}

// MARK: - Coalesced Native Sync

/// `refreshScripts` re-checks the document_start registrations even when nothing changed, as after an
/// install, an update (Safari drops registered scripts then) or a browser start.
///
/// One sync runs at a time. A call made while one runs gets the next run, which starts when it ends,
/// so a change made meanwhile (a site paused, a compile) is never answered with older data. Calls
/// made during the same run share that next run, with their flags combined.
function syncFromNativeApp(force = false, refreshScripts = false) {
  if (!runningSync) return startSync(force, refreshScripts);
  if (!queuedSync) {
    let resolve;
    const promise = new Promise((r) => { resolve = r; });
    queuedSync = { force, refreshScripts, promise, resolve };
  } else {
    queuedSync.force = queuedSync.force || force;
    queuedSync.refreshScripts = queuedSync.refreshScripts || refreshScripts;
  }
  return queuedSync.promise;
}

function startSync(force, refreshScripts) {
  const run = (async () => {
    try {
      return await runSync(force, refreshScripts);
    } finally {
      runningSync = null;
      const next = queuedSync;
      queuedSync = null;
      if (next) startSync(next.force, next.refreshScripts).then(next.resolve);
    }
  })();
  runningSync = run;
  return run;
}

/// Whether the person allowed Aspis: Extra on every website. The app cannot ask Safari this.
async function runsOnEveryWebsite() {
  try {
    return await api.permissions.contains({ origins: ["http://*/*", "https://*/*"] });
  } catch {
    return false;
  }
}

async function runSync(force, refreshScripts) {
  const cached = await loadCachedState();
  const prevSettings = cached.settings;

  try {
    const everyWebsite = await runsOnEveryWebsite();
    const response = await sendNative({
      action: "getBundle",
      currentHash: force ? "" : cached.bundleHash,
      ...(everyWebsite && { everyWebsite: "true" })
    });
    if (!response) return null;

    const settings = response.settings || { ...DEFAULT_SETTINGS };
    paintButton(settings);
    const allowlist = Array.isArray(response.allowlistedDomains) ? response.allowlistedDomains : [];
    const partsOff = response.partsOff || {};
    const meta = {
      totalNativeRules: response.totalNativeRules || 0,
      activeScriptletRules: response.activeScriptletRules || 0,
      everyWebsite,
      nextPauseEnd: response.nextPauseEnd ?? null,
      lastSyncedAt: Date.now()
    };
    const { partsInUse = [], hiddenParts = [], pauseEnds = {} } = response;

    const toStore = {
      [STORAGE_KEYS.ALLOWLIST]: allowlist,
      [STORAGE_KEYS.PARTS_OFF]: partsOff,
      [STORAGE_KEYS.SETTINGS]: settings,
      [STORAGE_KEYS.META]: meta,
      [STORAGE_KEYS.WEBSITES]: { partsInUse, hiddenParts, pauseEnds }
    };

    let { bundle, dnrRules, bundleHash } = cached;
    const bundleChanged = !response.unchanged && Boolean(response.bundle);

    if (bundleChanged) {
      const rawBundle = response.bundle;
      dnrRules = Array.isArray(rawBundle.dnrRemoveParamRules) ? rawBundle.dnrRemoveParamRules : [];
      bundleHash = response.hash || rawBundle.sha256 || "";
      // Without the long list of DNR rules, because this part is read for every page.
      bundle = {
        scriptletsByDomain: rawBundle.scriptletsByDomain || {},
        proceduralByDomain: rawBundle.proceduralByDomain || {},
        clicksByDomain: rawBundle.clicksByDomain || {},
        skipRules: rawBundle.skipRules || [],
        globalProcedural: rawBundle.globalProcedural || []
      };
      toStore[STORAGE_KEYS.DNR_RULES] = dnrRules;
      toStore[STORAGE_KEYS.BUNDLE_HASH] = bundleHash;
    }

    const scriptsChanged = refreshScripts
      || bundleChanged
      || JSON.stringify([allowlist, partsOff.page || []]) !== JSON.stringify([cached.allowlist, cached.partsOff.page || []])
      || [...SCRIPTLET_SETTINGS, ...ADDONS.map((addon) => addon.setting)].some((setting) => Boolean(settings[setting]) !== Boolean(prevSettings[setting]));
    if (scriptsChanged) {
      // A shard about to change stops counting as covered first (`onInterim`), then the result marks
      // what the registered shards run now.
      bundle = await refreshStaticScripts({ bundle, settings, allowlist, partsOff }, async (interim) => {
        if (!interim) return;
        await api.storage.local.set({ [STORAGE_KEYS.BUNDLE]: interim });
        memCache = null;
      });
      if (bundle) toStore[STORAGE_KEYS.BUNDLE] = bundle;
    }

    // Rules for requests go to Safari when they changed, or if it did not take them last time.
    const refusals = bundleChanged ? 0 : cached.refusals;
    const triesAgain = refusals > 0 && refusals < MAX_REFUSALS;
    const stripsLinks = Boolean(settings.enableTrackingParamStripping);
    const linksChange = bundleChanged || triesAgain || !stripsLinks || stripsLinks !== Boolean(prevSettings.enableTrackingParamStripping);
    const withoutSignal = websitesWithout("doNotSell", { allowlist, partsOff });
    const signalChanges = refreshScripts || triesAgain || Boolean(prevSettings.asksNotToSell) !== Boolean(settings.asksNotToSell)
      || (settings.asksNotToSell && JSON.stringify(withoutSignal) !== JSON.stringify(websitesWithout("doNotSell", cached)));

    // Counted before Safari gets them, because it can also end in the middle.
    if (linksChange || signalChanges) toStore[STORAGE_KEYS.REFUSALS] = Math.min(refusals + 1, MAX_REFUSALS);
    await api.storage.local.set(toStore);
    const hasLinks = !linksChange || await applyDNRRules(dnrRules, stripsLinks);
    const hasSignal = !signalChanges || await signalNotToSell(settings, withoutSignal);
    // The signal alone says nothing about rules for links that Safari refused for good.
    const isComplete = hasLinks && hasSignal && (linksChange || refusals < MAX_REFUSALS);
    if ((linksChange || signalChanges) && isComplete) await api.storage.local.set({ [STORAGE_KEYS.REFUSALS]: 0 });

    memCache = {
      bundle, dnrRules, bundleHash, allowlist, partsOff, settings, meta, refusals: isComplete ? 0 : toStore[STORAGE_KEYS.REFUSALS] ?? refusals
    };

    for (const addon of ADDONS) {
      if (settings[addon.setting] && !prevSettings[addon.setting]) startInOpenTabs(addon, allowlist);
    }
    if (response.listsAreDue) updateLists();
    return meta;
  } catch (err) {
    console.warn("[Aspis] Native sync failed:", err);
    return null;
  }
}

/// A registered script runs only in pages opened later. The add-on was just turned on, so start it in those that are open.
async function startInOpenTabs({ script, domains }, allowlist) {
  try {
    const tabs = await api.tabs.query({ url: domains.map((domain) => `*://*.${domain}/*`) });
    for (const tab of tabs) {
      if (isDomainInList(extractHostnameFromURL(tab.url || ""), allowlist)) continue;
      api.scripting.executeScript({ target: { tabId: tab.id }, files: [script] }).catch(() => {});
    }
  } catch (err) {
    console.warn("[Aspis] The add-on starts with the next page:", err);
  }
}

let updatingLists = false;

/// On the Mac, asks the app's side to update the filter lists when they are due: the app itself may be closed.
async function updateLists() {
  if (updatingLists) return;
  updatingLists = true;
  try {
    if ((await sendNative({ action: "updateLists" }))?.updated) await syncFromNativeApp(false);
  } catch (err) {
    console.warn("[Aspis] Updating the filter lists failed:", err);
  } finally {
    updatingLists = false;
  }
}
