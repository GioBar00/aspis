// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* What Aspis did in each tab, for the popup and the badge. Writes to one tab run one after another. */
"use strict";

const MAX_TAB_LOGS = 60;
const ACTIVITY_KINDS = ["scriptlet", "procedural", "click", "ai", "rule", "add-on"];
const tabLogQueues = new Map();

function tabLogKey(tabId) {
  return `tabLog_${tabId}`;
}

function sanitizeActivityEntry(raw, fallbackHostname) {
  if (!raw || typeof raw !== "object") return null;
  const kind = ACTIVITY_KINDS.includes(raw.kind) ? raw.kind : "rule";
  const label = String(raw.label || "").slice(0, 80);
  const detail = String(raw.detail || label).slice(0, 240);
  const hostname = normalizeHost(raw.hostname || fallbackHostname || "").slice(0, 128);
  return { kind, label, detail, hostname };
}

function enqueueTabLogWork(tabId, work) {
  const prev = tabLogQueues.get(tabId) || Promise.resolve();
  const next = prev.then(work, work);
  tabLogQueues.set(tabId, next);
  next.finally(() => {
    if (tabLogQueues.get(tabId) === next) {
      tabLogQueues.delete(tabId);
    }
  });
  return next;
}

async function recordTabActivities(tabId, entries, fallbackHostname = "") {
  if (typeof tabId !== "number" || tabId < 0 || !Array.isArray(entries) || entries.length === 0) return;
  const sanitized = entries
    .slice(0, 20)
    .map((e) => sanitizeActivityEntry(e, fallbackHostname))
    .filter(Boolean);
  if (sanitized.length === 0) return;

  return enqueueTabLogWork(tabId, async () => {
    const key = tabLogKey(tabId);
    const existing = (await api.storage.session.get(key))[key];
    const list = [...sanitized, ...(Array.isArray(existing) ? existing : [])].slice(0, MAX_TAB_LOGS);
    await api.storage.session.set({ [key]: list });

    const { settings } = await loadCachedState();
    if (settings.showBadgeCounts === false) return;
    try {
      await api.action.setBadgeText({ tabId, text: String(list.length) });
      await api.action.setBadgeBackgroundColor({ tabId, color: THEME_COLORS[settings.theme] ?? THEME_COLORS.teal });
    } catch {}
  });
}

async function clearTabActivity(tabId) {
  if (typeof tabId !== "number" || tabId < 0) return;
  return enqueueTabLogWork(tabId, async () => {
    await api.storage.session.remove(tabLogKey(tabId));
    try {
      await api.action.setBadgeText({ tabId, text: "" });
    } catch {}
  });
}
