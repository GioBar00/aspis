// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Messages from the popup, the picker and the content script. */
"use strict";

/// The popup shows what is stored by itself. This tells it what someone may just have changed in the app.
async function handlePopupStatus(tabId, tabURL) {
  await syncFromNativeApp(false);
  return popupStatus(tabId, tabURL);
}

/// Empty for a page the extension may not see. Not `tabs.get`: Safari would ask the person for that page.
async function hostOfTab(tabId) {
  if (typeof tabId !== "number") return "";
  try {
    return extractHostnameFromURL((await api.webNavigation.getFrame({ tabId, frameId: 0 }))?.url || "");
  } catch {
    return "";
  }
}

/// Whether a frame still shows the website whose page began to load there. Someone may leave a page before its script arrives, and Safari
/// would then ask for the next website. It cannot ask where every website is allowed, so nothing waits for this there.
async function stillShows({ tabId, frameId, url }) {
  if ((await loadCachedState()).meta?.everyWebsite) return true;
  const frame = await api.webNavigation.getFrame({ tabId, frameId }).catch(() => null);
  return extractHostnameFromURL(frame?.url || "") === extractHostnameFromURL(url);
}

/// Changes something in the app, and fetches the rules and settings that follow from it.
async function changeInApp(payload) {
  const res = await sendNative(payload);
  await syncFromNativeApp(false);
  return res;
}

/// Which website is waiting for Safari to load a change, and when to stop believing it. In case this script ends before.
const CHANGE_KEY = "aspisChange";
const CHANGE_LIMIT_MS = 120_000;

/// Makes a change the popup asks for and lets the page in `tabToReload` load again, which shows it. Safari on an iPhone needs up to half a
/// minute before, so the popup does not do this itself: someone may have closed it, or left the website.
async function changeThenReload(change, tabToReload) {
  const website = await hostOfTab(tabToReload);
  await api.storage.session.set({ [CHANGE_KEY]: { website, end: Date.now() + CHANGE_LIMIT_MS } });
  try {
    const res = await change();
    const isOld = !res?.ok || res.reloadFailed || res.isFixed; // Safari kept the old rules, or the page shows them already.
    if (!isOld && await hostOfTab(tabToReload) === website) await api.tabs.reload(tabToReload);
    return res;
  } finally {
    await api.storage.session.remove(CHANGE_KEY);
  }
}

/// Only the popup may send these. With `tabToReload` if they change what the page there shows.
const popupMessages = {
  GET_POPUP_STATUS: (message) => handlePopupStatus(message.tabId, message.tabURL),

  TOGGLE_ALLOWLIST: ({ domain }) => changeInApp({ action: "toggleAllowlist", domain: normalizeHost(domain) }),

  /// For a website where Aspis is paused already. `length` is a name of `PauseLength` in the app.
  SET_PAUSE_LENGTH: ({ domain, length }) => changeInApp({ action: "setPauseLength", domain: normalizeHost(domain), length: String(length || "") }),

  /// The parts of Aspis to leave out on a website, and the steps that find the one to leave out.
  SET_PARTS_OFF: ({ domain, parts }) => setPartsOff(normalizeHost(domain), Array.isArray(parts) ? parts.map(String) : []),
  ...Object.fromEntries(Object.entries(fixMessages).map(([type, run]) => [type, (message) => run(normalizeHost(message.domain), message)])),

  /// Everywhere, after someone switched it off in the app.
  TURN_BLOCKING_ON: () => changeInApp({ action: "turnBlockingOn" }),

  /// On every website, as in the app.
  SET_ADDON: ({ setting, isOn }) => changeInApp({ action: "setAddOn", setting: String(setting || ""), isOn: String(isOn === true) }),

  SHOW_HIDDEN_PART: ({ rule, domain }) =>
    changeInApp({ action: "showHiddenPart", rule: String(rule || ""), hostname: normalizeHost(domain) }),

  CLEAN_LINK: ({ link }) => sendNative({ action: "cleanLink", link: String(link || "") }),

  /// Opens a report on GitHub with what is known already. The person sends it there, or not.
  async OPEN_REPORT({ domain, part }) {
    const res = await sendNative({ action: "reportAddress", domain: normalizeHost(domain), part: String(part || "") });
    if (res?.ok) await api.tabs.create({ url: res.address });
    return res;
  },

  MOVE_PICTURE: ({ tabId }) => movePicture(tabId),

  OPEN_ADVANCED_SETTINGS: () => sendNative({ action: "openAdvancedSettings" }),

  async RUN_AI_SCAN({ tabId, hostname: claimed }) {
    const hostname = typeof tabId === "number" ? await hostOfTab(tabId) || normalizeHost(claimed || "") : "";
    if (!hostname) return { ok: false, error: "No active web tab to scan." };
    const scan = await api.tabs.sendMessage(tabId, { type: "SCAN_DOM_CANDIDATES" });
    const candidates = Array.isArray(scan?.candidates) ? scan.candidates : [];
    if (candidates.length === 0) return { ok: true, findings: [] };
    const res = await sendNative({ action: "classifyElements", hostname, candidatesJSON: JSON.stringify(candidates) });
    return res || { ok: false, error: "No response from native AI classifier." };
  },

  async START_PICKER({ tabId }) {
    if (typeof tabId !== "number") return { ok: false, error: "No active tab." };
    await api.scripting.executeScript({ target: { tabId }, files: ["picker.js"] });
    return { ok: true };
  },

  async FORCE_SYNC() {
    const meta = await syncFromNativeApp(true);
    return { ok: Boolean(meta), meta };
  }
};

/// Passes a question of an add-on's script on to the app, which asks the server if the add-on is on. Only from a page or frame
/// where the add-on runs, and not where Aspis is paused.
async function askForAddon(setting, sender, question) {
  const { allowlist } = await loadCachedState();
  const frameHost = extractHostnameFromURL(sender?.url || "");
  const topHost = extractHostnameFromURL(sender?.tab?.url || "");
  const { domains } = ADDONS.find((addon) => addon.setting === setting);
  if (!sender?.tab || !isDomainInList(frameHost, domains)) return { ok: false, error: "Unauthorized sender." };
  if (isDomainInList(frameHost, allowlist) || isDomainInList(topHost, allowlist)) return { ok: true };
  return sendNative(question);
}

/// The picker runs in the page's top frame.
const isPicker = (sender) => Boolean(sender?.tab) && sender.frameId === 0;
const hostOfPicker = (sender) => extractHostnameFromURL(sender.tab.url || sender.url || "");

/// Pages' content scripts send these. The host comes from the sender, which a page cannot fake.
const pageMessages = {
  async GET_SITE_RULES(message, sender) {
    const topHost = extractHostnameFromURL(sender?.tab?.url || "");
    const frameHost = extractHostnameFromURL(sender?.url || "") || normalizeHost(message.hostname || "") || topHost;
    const { allowlisted, enableProceduralCosmetics, procedural, bannerClicks } = await resolveRulesForFrame(frameHost, topHost || frameHost, sender?.frameId === 0);
    return { allowlisted, enableProceduralCosmetics, procedural, bannerClicks };
  },

  /// From a page whose link was pressed.
  async GET_SKIPPED_ADDRESS(message, sender) {
    return { address: await skippedAddress(String(message.address || ""), extractHostnameFromURL(sender?.tab?.url || sender?.url || "")) };
  },

  /// From Skip Sponsors in a YouTube page or an embedded player. The app asks SponsorBlock, if the add-on is on.
  async GET_SPONSOR_PARTS(message, sender) {
    const res = await askForAddon("skipsSponsors", sender,
      { action: "sponsorParts", videoID: String(message.videoID || ""), length: String(message.length || "") });
    const list = (value) => (Array.isArray(value) ? value : []);
    return { ok: Boolean(res?.ok), parts: list(res?.parts), marks: list(res?.marks) };
  },

  /// From Show Dislikes. The app asks Return YouTube Dislike, if the add-on is on.
  async GET_DISLIKES(message, sender) {
    const res = await askForAddon("showsDislikes", sender, { action: "dislikes", videoID: String(message.videoID || "") });
    return { ok: Boolean(res?.ok), dislikes: Number.isSafeInteger(res?.dislikes) ? res.dislikes : null };
  },

  /// From Better Titles, for videos on or near the screen. The app asks DeArrow, if the add-on is on.
  async GET_VIDEO_TITLES(message, sender) {
    const videoIDs = (Array.isArray(message.videoIDs) ? message.videoIDs : []).slice(0, 20).map(String).join(",");
    const res = await askForAddon("showsBetterTitles", sender, { action: "videoTitles", videoIDs });
    return { ok: Boolean(res?.ok), titles: res?.titles && typeof res.titles === "object" ? res.titles : {} };
  },

  async RECORD_ACTIVITY(message, sender) {
    await recordTabActivities(sender?.tab?.id, message.entries, extractHostnameFromURL(sender?.url || sender?.tab?.url || ""));
    return { ok: true };
  },

  /// From the popup, or from the picker in the page's top frame.
  async ADD_CUSTOM_RULE(message, sender) {
    const fromPopup = isPopupSender(sender);
    if (!fromPopup && !isPicker(sender)) return { ok: false, error: "Unauthorized sender." };

    const hostname = fromPopup ? await hostOfTab(message.tabId) : hostOfPicker(sender);
    const rule = String(message.rule || "").trim();
    const words = fromPopup ? {} : { kind: String(message.kind || ""), text: String(message.text || "") };
    const res = await changeInApp({ action: "addCustomRule", rule, ...(hostname && { hostname }), ...words });

    if (res?.ok && fromPopup && typeof message.tabId === "number" && typeof message.selector === "string" && message.selector) {
      try {
        await api.tabs.sendMessage(message.tabId, { type: "HIDE_SELECTOR_PREVIEW", selector: message.selector });
      } catch {}
    }
    return res;
  },

  /// From the picker, for a part it has hidden. The app shows only parts of that website again.
  UNDO_HIDDEN_PART: async ({ rule }, sender) => (isPicker(sender)
    ? changeInApp({ action: "showHiddenPart", rule: String(rule || ""), hostname: hostOfPicker(sender) })
    : { ok: false, error: "Unauthorized sender." })
};

async function answer(message, sender) {
  const type = String(message?.type);
  if (Object.hasOwn(popupMessages, type)) {
    if (!isPopupSender(sender)) return { ok: false, error: "Unauthorized sender." };
    const run = () => popupMessages[type](message);
    return typeof message.tabToReload === "number" ? changeThenReload(run, message.tabToReload) : run();
  }
  if (Object.hasOwn(pageMessages, type)) return pageMessages[type](message, sender);
  return { ok: false, error: "Unknown message type." };
}

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  answer(message, sender)
    .catch((err) => ({ ok: false, error: String(err?.message || err) }))
    .then(sendResponse);
  return true;
});
