// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Scripts Safari runs at document_start: the snapshot shards of the default lists, YouTube, and the add-ons that are on. */
"use strict";

const STATIC_SCRIPT_PREFIX = "aspis-static-";
const YOUTUBE_STATIC_SCRIPT_ID = "aspis-static-youtube";
/// Raise when the registration options change, so existing registrations are replaced.
const STATIC_REGISTRATION_VERSION = 4;
const YOUTUBE_DOMAINS = ["youtube.com", "youtube-nocookie.com", "youtubekids.com"];
/// The add-ons with a script for some websites: the setting that turns each on, its script, and where that runs. In the isolated world.
const ADDONS = [
  // SponsorBlock knows no videos of YouTube Kids.
  { id: "aspis-static-sponsors", setting: "skipsSponsors", script: "addon-sponsors.js", domains: ["youtube.com", "youtube-nocookie.com"], allFrames: true },
  // Embedded players show neither the buttons below a video nor lists of videos.
  { id: "aspis-static-dislikes", setting: "showsDislikes", script: "addon-dislikes.js", domains: ["youtube.com"], allFrames: false },
  { id: "aspis-static-titles", setting: "showsBetterTitles", script: "addon-titles.js", domains: ["youtube.com"], allFrames: false },
  { id: "aspis-static-shorts", setting: "opensShortsAsVideos", script: "addon-shorts.js", domains: ["youtube.com"], allFrames: false },
  { id: "aspis-static-quality", setting: "fixesVideoQuality", script: "addon-quality.js", domains: ["youtube.com", "youtube-nocookie.com"], allFrames: true },
  { id: "aspis-static-quiet", setting: "quietsYouTube", script: "addon-quiet.js", domains: ["youtube.com"], allFrames: false }
];
const shardName = (index) => `shard-${String(index).padStart(2, "0")}`;
/// The add-ons for this website, whether they are on or not. Without those for all websites.
const addonsFor = (host) => [...ADDONS, ...OTHER_PAGES].filter(({ domains }) => isExcluded(host, domains));

let staticRegistrationQueue = Promise.resolve();

function invocationKey(name, args, excluded) {
  return JSON.stringify([
    String(name || ""),
    Array.isArray(args) ? args.map((a) => String(a ?? "")) : [],
    Array.isArray(excluded) && excluded.length > 0 ? excluded : null
  ]);
}

function signatureOf(text) {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash ^= text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return `${text.length}:${hash.toString(16)}`;
}

/// Whether `key` is paused itself, lies under a paused site, or is a parent of one. A
/// `*://*.key/*` registration would reach a paused child, and excludeMatches is ignored before Safari 26.
function touchesPausedSite(key, paused) {
  return paused.some((p) => key === p || key.endsWith("." + p) || p.endsWith("." + key));
}

async function loadSnapshotIndex() {
  try {
    const response = await fetch(api.runtime.getURL("snapshot/index.json"));
    if (!response.ok) return null;
    const index = await response.json();
    return index && index.formatVersion === 1 && index.keys ? index : null;
  } catch (err) {
    console.warn("[Aspis] Could not read the scriptlet snapshot:", err);
    return null;
  }
}

/// Which snapshot hosts may run at document_start. A host stays only while every rule the snapshot
/// holds for it is on and in the bundle the app compiled from the user's lists now; otherwise its whole group
/// falls back to executeScript, so a rule a list dropped stops at once.
function planSnapshotRegistration(index, bundle, settings, exempt) {
  const plan = { shards: Array.from({ length: index?.shardCount || 0 }, () => ({ matches: [], keys: [] })), covered: new Map() };
  if (!index || !bundle || !SCRIPTLET_SETTINGS.some((setting) => settings[setting])) return plan;

  const paused = exempt.map(normalizeHost).filter(Boolean);
  const invocationKeys = index.invocations.map(([name, args, excluded]) => invocationKey(name, args, excluded));
  const hosts = Object.entries(index.keys).map(([key, [shard, group, ...ids]]) => ({ key, shard, group, rules: ids.map((id) => invocationKeys[id]) }));
  const dropped = new Set();
  for (const { key, group, rules } of hosts) {
    if (dropped.has(group)) continue;
    const current = bundle.scriptletsByDomain?.[key];
    if (!Array.isArray(current) || touchesPausedSite(key, paused)) {
      dropped.add(group);
      continue;
    }
    const have = new Set(current.filter((inv) => isScriptletOn(inv, settings)).map((inv) => invocationKey(inv.name, inv.args, inv.excludedDomains)));
    if (!rules.every((rule) => have.has(rule))) dropped.add(group);
  }
  for (const { key, shard, group, rules } of hosts) {
    if (dropped.has(group)) continue;
    plan.shards[shard].matches.push(`*://*.${key}/*`);
    plan.shards[shard].keys.push(key);
    plan.covered.set(key, new Set(rules));
  }
  return plan;
}

/// A copy of the bundle whose invocations are marked `atDocumentStart` where a registered shard runs
/// them. The bundle in memory and in storage is never marked in place.
function markDocumentStartInvocations(bundle, covered) {
  if (!bundle?.scriptletsByDomain) return bundle;
  const scriptletsByDomain = {};
  for (const [key, list] of Object.entries(bundle.scriptletsByDomain)) {
    if (!Array.isArray(list)) continue;
    const coveredKeys = covered.get(key);
    scriptletsByDomain[key] = list.map((inv) => {
      const { atDocumentStart: _ignored, ...rest } = inv;
      return coveredKeys?.has(invocationKey(inv.name, inv.args, inv.excludedDomains))
        ? { ...rest, atDocumentStart: true }
        : rest;
    });
  }
  return { ...bundle, scriptletsByDomain };
}

function matchesUnlessPaused(domains, allowlist) {
  const paused = allowlist.map(normalizeHost).filter(Boolean);
  return domains
    .filter((domain) => !touchesPausedSite(domain, paused))
    .map((domain) => `*://*.${domain}/*`);
}

function sameList(a, b) {
  return Array.isArray(a) && Array.isArray(b) && a.length === b.length && a.every((v, i) => v === b[i]);
}

/// The scripts that should be registered, by ID. `keys` are the snapshot hosts whose rules a script runs.
///
/// Shards run in top-level frames only: a frame inside a paused site must not get them, and only the
/// late path in rules.js knows the top-level site. The YouTube and add-on scripts also run in embedded players.
function wantedStaticScripts(plan, settings, websites) {
  const wanted = new Map();
  const youTube = settings.enableScriptlets ? matchesUnlessPaused(YOUTUBE_DOMAINS, websitesWithout("page", websites)) : [];
  if (youTube.length > 0) {
    wanted.set(YOUTUBE_STATIC_SCRIPT_ID, { matches: youTube, js: ["scriptlets-youtube.js"], world: "MAIN", allFrames: true, keys: [] });
  }
  for (const { id, setting, script, domains, allFrames } of ADDONS) {
    const matches = settings[setting] ? matchesUnlessPaused(domains, websites.allowlist) : [];
    if (matches.length > 0) wanted.set(id, { matches, js: [script], world: "ISOLATED", allFrames, keys: [] });
  }
  plan.shards.forEach(({ matches, keys }, i) => {
    if (matches.length === 0) return;
    wanted.set(STATIC_SCRIPT_PREFIX + shardName(i), {
      matches, js: ["page-scriptlets.js", `snapshot/${shardName(i)}.js`], world: "MAIN", allFrames: false, keys
    });
  });
  return wanted;
}

/// Brings the registered document_start scripts in line with the bundle, the settings and where Aspis or a part of it is off,
/// comparing with what Safari reports as registered. Resolves to a copy of the bundle marked with what
/// the scripts registered now cover. Before a script is changed or removed, `onInterim` gets a copy
/// marked without it, so a page loading meanwhile may run a rule twice but never loses one.
/// Runs one at a time.
function refreshStaticScripts({ bundle, settings, ...websites }, onInterim) {
  const run = async () => {
    const index = bundle ? await loadSnapshotIndex() : null;
    const plan = planSnapshotRegistration(index, bundle, settings, websitesWithout("page", websites));
    const desired = wantedStaticScripts(plan, settings, websites);
    const markedFor = (ids) => markDocumentStartInvocations(
      bundle, new Map(ids.flatMap((id) => desired.get(id).keys).map((key) => [key, plan.covered.get(key)]))
    );

    // What Safari has registered now (after an update or a crash it may have none of it). Options it
    // does not report are covered by a signature stored with each registration.
    let registered = null;
    try {
      registered = (await api.scripting.getRegisteredContentScripts()) || [];
    } catch {}
    const stored = (await api.storage.local.get(STORAGE_KEYS.STATIC_SIGNATURES))[STORAGE_KEYS.STATIC_SIGNATURES] || {};
    const signatureFor = (id) => {
      const want = desired.get(id);
      return signatureOf(JSON.stringify([STATIC_REGISTRATION_VERSION, index?.generatedAt || "", want.js, want.matches, want.world, want.allFrames]));
    };
    const ours = new Map((registered || []).filter((s) => s.id?.startsWith(STATIC_SCRIPT_PREFIX)).map((s) => [s.id, s]));
    const kept = [...desired].filter(([id, want]) => {
      const have = ours.get(id);
      return Boolean(have) && sameList(have.matches, want.matches) && sameList(have.js, want.js)
        && stored[id] === signatureFor(id);
    }).map(([id]) => id);
    const candidates = registered
      ? [...ours.keys()]
      : [YOUTUBE_STATIC_SCRIPT_ID, ...ADDONS.map((addon) => addon.id), ...Array.from({ length: Math.max(index?.shardCount || 0, 16) },
          (_, i) => STATIC_SCRIPT_PREFIX + shardName(i))];
    const stale = candidates.filter((id) => !kept.includes(id));

    const signatures = Object.fromEntries(kept.map((id) => [id, stored[id]]));
    if (stale.length > 0) {
      await onInterim(markedFor(kept));
      try {
        await api.scripting.unregisterContentScripts({ ids: stale });
      } catch {
        // Some may not exist (unknown state); remove one at a time.
        for (const id of stale) {
          try { await api.scripting.unregisterContentScripts({ ids: [id] }); } catch {}
        }
      }
    }

    for (const [id, want] of desired) {
      if (kept.includes(id)) continue;
      try {
        await api.scripting.registerContentScripts([{
          id,
          matches: want.matches,
          js: want.js,
          runAt: "document_start",
          world: want.world,
          allFrames: want.allFrames,
          persistAcrossSessions: true
        }]);
        signatures[id] = signatureFor(id);
      } catch (err) {
        // Its rules stay unmarked, so navigation injects them late.
        console.warn(`[Aspis] Could not register ${id}:`, err);
      }
    }
    await api.storage.local.set({ [STORAGE_KEYS.STATIC_SIGNATURES]: signatures });
    // Every script that runs now has a signature.
    return markedFor(Object.keys(signatures));
  };
  const next = staticRegistrationQueue.then(run, run);
  staticRegistrationQueue = next.catch(() => {});
  return next;
}
