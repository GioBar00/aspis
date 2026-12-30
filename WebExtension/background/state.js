// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* What the extension knows: stored rules and settings, host names, and the way to the app. */
"use strict";

const api = typeof browser !== "undefined" ? browser : chrome;
const NATIVE_APP_ID = "dev.barbiero.aspis";

const STORAGE_KEYS = {
  BUNDLE: "aspisBundle",
  DNR_RULES: "aspisDNRRules",
  BUNDLE_HASH: "aspisBundleHash",
  ALLOWLIST: "aspisAllowlist",
  PARTS_OFF: "aspisPartsOff",
  SETTINGS: "aspisSettings",
  META: "aspisMeta",
  /// How often in a row Safari did not take the rules for requests. 0 once it has them.
  REFUSALS: "aspisRefusals",
  /// What the popup shows about websites, beside the settings: see `website.js`.
  WEBSITES: "aspisWebsites",
  STATIC_SIGNATURES: "aspisStaticSignatures"
};

const DEFAULT_SETTINGS = Object.freeze({
  // While it is off, the app sends all others that block as off too. The add-ons go on.
  isBlockingOn: true,
  enableScriptlets: true,
  enableStandIns: true,
  enableHTMLFilters: true,
  enablePagePolicies: true,
  enableProceduralCosmetics: true,
  enableBannerClicks: true,
  enableTrackingParamStripping: true,
  skipsTrackingPages: true,
  showBadgeCounts: true,
  skipsSponsors: false,
  showsDislikes: false,
  showsBetterTitles: false,
  stopsAutoplay: false,
  usesAppleVideoControls: false,
  allowsCopyAndPaste: false,
  popsOutVideos: false,
  asksNotToSell: false,
  opensShortsAsVideos: false,
  fixesVideoQuality: false,
  quietsYouTube: false,
  searchesWithoutAI: false,
  /// `OwnRedirect` in the app.
  redirects: []
});

/// The scriptlets behind a feature with a switch of its own. All others belong to `enableScriptlets`.
const SETTING_OF_SCRIPTLET = new Map([["stand-in", "enableStandIns"], ["remove-html", "enableHTMLFilters"], ["forbid", "enablePagePolicies"]]);
const SCRIPTLET_SETTINGS = ["enableScriptlets", ...SETTING_OF_SCRIPTLET.values()];
const isScriptletOn = ({ name }, settings) => Boolean(settings[SETTING_OF_SCRIPTLET.get(name) ?? "enableScriptlets"]);

// Ephemeral in-memory SW cache (strictly hydrated from storage.local and invalidated on storage.onChanged)
let memCache = null;

function normalizeHost(raw) {
  return String(raw || "").trim().toLowerCase().replace(/\.$/, "");
}

function extractHostnameFromURL(rawURL) {
  if (!rawURL || typeof rawURL !== "string") return "";
  try {
    const parsed = new URL(rawURL);
    if (parsed.protocol === "http:" || parsed.protocol === "https:") {
      return normalizeHost(parsed.hostname);
    }
  } catch {}
  return "";
}

/// The host and all it is part of, up to the ending: `www.example.pl`, `example.pl`, `pl`.
function domainSuffixes(host) {
  const parts = normalizeHost(host).split(".").filter(Boolean);
  return parts.map((_, i) => parts.slice(i).join("."));
}

function isDomainInList(host, list) {
  const lower = normalizeHost(host);
  if (!Array.isArray(list) || !lower) return false;
  for (const entry of list) {
    const d = normalizeHost(entry);
    if (!d) continue;
    if (lower === d || lower.endsWith("." + d)) return true;
  }
  return false;
}

/// The entities a host belongs to: `www.google.co.uk` gives `www.google.*` and `google.*`, among others.
/// The same as `EntityDomain.keys(ofHost:)` in the app.
function entityKeys(host) {
  const labels = normalizeHost(host).split(".").filter(Boolean);
  const keys = [];
  for (let suffix = 1; suffix <= 2 && labels.length > suffix; suffix++) {
    if (suffix === 2 && (labels.at(-1).length !== 2 || labels.at(-2).length > 3)) break;
    const site = labels.slice(0, -suffix);
    for (let i = 0; i < site.length; i++) keys.push(`${site.slice(i).join(".")}.*`);
  }
  return keys;
}

/// The keys of these rules that are a pattern (`/manga[0-9]+\.net/`) which the host matches. See `DomainPattern` in the app.
function matchingPatterns(host, rulesByKey) {
  return Object.keys(rulesByKey || {}).filter((key) => {
    if (!key.startsWith("/")) return false;
    try {
      return new RegExp(key.slice(1, -1)).test(host);
    } catch {
      return false;
    }
  });
}

function isExcluded(host, excluded) {
  if (!Array.isArray(excluded) || excluded.length === 0) return false;
  return isDomainInList(host, excluded) || entityKeys(host).some((key) => excluded.includes(key));
}

/// The websites on which this part of Aspis does nothing (`WebsitePart` in the app), with the paused ones.
const websitesWithout = (part, { allowlist, partsOff }) => [...allowlist, ...(partsOff?.[part] || [])];

function isPopupSender(sender) {
  if (!sender || sender.tab) return false;
  const extOrigin = api.runtime?.getURL ? api.runtime.getURL("") : "";
  if (!extOrigin || typeof sender.url !== "string") return false;
  return sender.url.startsWith(extOrigin);
}

async function sendNative(payload) {
  return api.runtime.sendNativeMessage(NATIVE_APP_ID, payload);
}

async function loadCachedState() {
  if (memCache) return memCache;
  const stored = await api.storage.local.get([
    STORAGE_KEYS.BUNDLE,
    STORAGE_KEYS.DNR_RULES,
    STORAGE_KEYS.BUNDLE_HASH,
    STORAGE_KEYS.ALLOWLIST,
    STORAGE_KEYS.PARTS_OFF,
    STORAGE_KEYS.SETTINGS,
    STORAGE_KEYS.META,
    STORAGE_KEYS.REFUSALS
  ]);
  memCache = {
    bundle: stored[STORAGE_KEYS.BUNDLE] || null,
    dnrRules: Array.isArray(stored[STORAGE_KEYS.DNR_RULES]) ? stored[STORAGE_KEYS.DNR_RULES] : [],
    bundleHash: stored[STORAGE_KEYS.BUNDLE_HASH] || "",
    allowlist: Array.isArray(stored[STORAGE_KEYS.ALLOWLIST]) ? stored[STORAGE_KEYS.ALLOWLIST] : [],
    partsOff: stored[STORAGE_KEYS.PARTS_OFF] || {},
    settings: stored[STORAGE_KEYS.SETTINGS] || { ...DEFAULT_SETTINGS },
    meta: stored[STORAGE_KEYS.META] || null,
    refusals: stored[STORAGE_KEYS.REFUSALS] || 0
  };
  return memCache;
}

api.storage.onChanged.addListener((_changes, areaName) => {
  if (areaName === "local") memCache = null;
});
