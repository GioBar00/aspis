// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Aspis: Extra's service worker. Its parts are in background/.
 * - Scriptlets of the default lists run at `document_start`, before the page's own scripts, from the
 *   generated `snapshot/shard-*.js` files. This worker registers them with
 *   `scripting.registerContentScripts` for the hosts whose rules still match what the app compiled from
 *   the user's lists (see ScriptletSnapshot.swift), and drops hosts the user paused.
 * - The hand-written `scriptlets-youtube.js` is registered the same way for YouTube.
 * - Rules the snapshot does not cover (newer list rules, custom rules) are injected on
 *   `webNavigation.onCommitted` with `scripting.executeScript({ world: "MAIN", injectImmediately: true })`.
 *   They run after the page's first inline scripts.
 * - Checks the sender of every message action.
 * - Keeps the bundle in memory, coalesces native syncs, and refreshes from the app when a navigation
 *   finds the last sync older than a minute, or when the macOS app says its rules changed.
 */
"use strict";

importScripts(
  "page-scriptlets.js",
  "background/state.js",
  "background/registration.js",
  "background/button.js",
  "background/sync.js",
  "background/activity.js",
  "background/rules.js",
  "background/detours.js",
  "background/skips.js",
  "background/redirects.js",
  "background/other-pages.js",
  "background/do-not-sell.js",
  "background/page-addons.js",
  "background/fix.js",
  "background/website.js",
  "background/picture.js",
  "background/messages.js"
);

/// Registers the document_start scripts even when the app does not answer, from the last state this
/// extension stored (or the defaults), because Safari drops registered scripts on an extension update.
async function startUp(force) {
  if (await syncFromNativeApp(force, true)) return;
  const { bundle, settings, allowlist, partsOff } = await loadCachedState();
  const store = async (marked) => {
    if (marked) await api.storage.local.set({ [STORAGE_KEYS.BUNDLE]: marked });
  };
  await store(await refreshStaticScripts({ bundle, settings, allowlist, partsOff }, store));
}

api.runtime.onInstalled.addListener(() => startUp(true));
api.runtime.onStartup.addListener(() => startUp(false));

// macOS: the app calls SFSafariApplication.dispatchMessage after it compiles new rules. The message
// arrives on a port opened with connectNative while this worker runs; otherwise the next navigation's
// staleness check picks the change up.
function listenForAppMessages() {
  if (typeof api.runtime?.connectNative !== "function") return;
  try {
    const port = api.runtime.connectNative(NATIVE_APP_ID);
    port.onMessage.addListener(() => {
      syncFromNativeApp(false).catch(() => {});
    });
  } catch {}
}
listenForAppMessages();

// Safari forgets the button's colour when it quits, and the app may take a while to answer.
loadCachedState().then(({ settings }) => paintButton(settings)).catch(() => {});

if (api.webNavigation?.onCommitted) {
  api.webNavigation.onCommitted.addListener(injectScriptletsForNavigation);
  api.webNavigation.onCommitted.addListener((details) => showPageInButton(details).catch(() => {}));
  api.webNavigation.onCommitted.addListener((details) => startPageAddons(details).catch(() => {}));
  api.webNavigation.onCommitted.addListener((details) => leaveTrackingPage(details, replacePage).catch(() => {}));
  api.webNavigation.onCommitted.addListener((details) => openOtherPage(details, replacePage).catch(() => {}));
}

if (api.webNavigation?.onBeforeNavigate) {
  api.webNavigation.onBeforeNavigate.addListener((details) => leaveTrackingPage(details, openInTab).catch(() => {}));
  api.webNavigation.onBeforeNavigate.addListener((details) => openOtherPage(details, openInTab).catch(() => {}));
}

api.tabs.onRemoved.addListener((tabId) => clearTabActivity(tabId));
api.tabs.onRemoved.addListener((tabId) => forgetGreyTab(tabId));

api.tabs.onUpdated.addListener((tabId, changeInfo) => {
  if (changeInfo.status === "loading") return clearTabActivity(tabId);
});
