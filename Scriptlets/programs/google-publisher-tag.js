// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Google Publisher Tag: https://developers.google.com/publisher-tag/reference. Every place for an ad stays empty, and the page is told so. */

const nothing = () => {};
const queue = Array.isArray(window.googletag?.cmd) ? window.googletag.cmd : [];
const slots = [];
const listeners = new Map();

function tell(type, slot) {
  for (const listener of listeners.get(type) || []) {
    try { listener({ slot, serviceName: "publisher_ads", isEmpty: true, size: null }); } catch (error) { console.error(error); }
  }
}
function show(slot) {
  setTimeout(() => ["slotRequested", "slotResponseReceived", "slotRenderEnded"].forEach((type) => tell(type, slot)), 0);
}

/// An object whose methods named here give the object back, so that calls can follow each other.
function chaining(names, others) {
  const object = { ...others };
  for (const name of names) object[name] = () => object;
  return object;
}

function makeSlot(path, id) {
  const targeting = {};
  const slot = chaining(
    ["addService", "clearCategoryExclusions", "defineSizeMapping", "set", "setCategoryExclusion", "setClickUrl", "setCollapseEmptyDiv", "setConfig", "setForceSafeFrame", "setSafeFrameConfig"],
    {
      clearTargeting: (key) => { for (const name of key ? [key] : Object.keys(targeting)) delete targeting[name]; return slot; },
      get: () => null, getAdUnitPath: () => path, getAttributeKeys: () => [], getCategoryExclusions: () => [], getConfig: () => ({}),
      getResponseInformation: () => null, getSlotElementId: () => id, getTargeting: (key) => targeting[key] ?? [],
      getTargetingKeys: () => Object.keys(targeting),
      setTargeting: (key, value) => { targeting[key] = [value].flat().map(String); return slot; },
      updateTargetingFromMap: (map) => { Object.entries(map || {}).forEach(([key, value]) => slot.setTargeting(key, value)); return slot; }
    }
  );
  slots.push(slot);
  return slot;
}

const pageTargeting = makeSlot("", "");
slots.length = 0;
const service = chaining(
  ["clearCategoryExclusions", "set", "setCategoryExclusion", "setCentering", "setForceSafeFrame", "setLocation", "setPrivacySettings", "setPublisherProvidedId", "setRequestNonPersonalizedAds", "setSafeFrameConfig", "setTagForChildDirectedTreatment", "setTagForUnderAgeOfConsent", "setVideoContent"],
  {
    addEventListener: (type, listener) => { listeners.set(type, [...(listeners.get(type) || []), listener]); return service; },
    removeEventListener: (type, listener) => listeners.set(type, (listeners.get(type) || []).filter((other) => other !== listener)),
    clear: () => true, clearTargeting: (key) => { pageTargeting.clearTargeting(key); return service; },
    collapseEmptyDivs: () => true, disableInitialLoad: nothing, display: nothing, enableAsyncRendering: () => true,
    enableLazyLoad: nothing, enableSingleRequest: () => true, enableSyncRendering: () => true, enableVideoAds: nothing,
    get: () => null, getAttributeKeys: () => [], getName: () => "publisher_ads", getSlots: () => [...slots],
    getTargeting: (key) => pageTargeting.getTargeting(key), getTargetingKeys: () => pageTargeting.getTargetingKeys(),
    isInitialLoadDisabled: () => false, refresh: (some) => (some || slots).forEach(show),
    setTargeting: (key, value) => { pageTargeting.setTargeting(key, value); return service; }, updateCorrelator: () => service
  }
);

const googletag = Object.assign(window.googletag || {}, {
  apiReady: true, pubadsReady: true,
  companionAds: () => chaining(["addEventListener", "setRefreshUnfilledSlots"], {}),
  content: () => chaining(["addEventListener", "setContent"], {}),
  defineSlot: (path, size, id) => makeSlot(path, id ?? ""),
  defineOutOfPageSlot: (path, id) => makeSlot(path, typeof id === "string" ? id : ""),
  destroySlots: (some) => { for (const slot of some || [...slots]) slots.splice(slots.indexOf(slot) >>> 0, 1); return true; },
  disablePublisherConsole: nothing, enableServices: nothing, getVersion: () => "1", openConsole: nothing, setAdIframeTitle: nothing, setConfig: nothing,
  getConfig: () => ({}),
  display: (which) => {
    const slot = slots.find((one) => one === which || one.getSlotElementId() === (which?.id ?? which));
    if (slot) show(slot);
  },
  pubads: () => service,
  sizeMapping: () => chaining(["addSize"], { build: () => null }),
  enums: {
    OutOfPageFormat: { TOP_ANCHOR: 2, BOTTOM_ANCHOR: 3, REWARDED: 4, INTERSTITIAL: 5, GAME_MANUAL_INTERSTITIAL: 7, LEFT_SIDE_RAIL: 8, RIGHT_SIDE_RAIL: 9 },
    TrafficSource: { ORGANIC: 1, PURCHASED: 2 }
  },
  cmd: { push: (...commands) => { commands.forEach(run); return commands.length; } }
});
function run(command) {
  try { command?.call?.(googletag); } catch (error) { console.error(error); }
}
window.googletag = googletag;
queue.forEach(run);
