// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Aspis: Extra's button in Safari: pauses Aspis on a website and hides parts of a page. It shows what is stored (`background/website.js`),
 * and then what someone may just have changed in the app. */
(() => {
  "use strict";

  const t = (key, ...values) => api.i18n.getMessage(key, values.map(String)) || key;
  const byId = (id) => document.getElementById(id);

  const hostEl = byId("site-host");
  const stateEl = byId("site-state");
  const toggleBtn = byId("site-toggle");
  const turnOnBtn = byId("turn-on-btn");
  const pickerBtn = byId("picker-btn");
  const scanBtn = byId("ai-scan-btn");
  const syncBtn = byId("sync-btn");
  const fixBtn = byId("fix-btn");
  const pictureBtn = byId("picture-btn");
  const pauseBtns = [...document.querySelectorAll("[data-length]")];
  const linkBtn = byId("link-btn");
  const statusEl = byId("status-banner");

  let tab = null;
  let hostname = "";
  /// Whether this build has reports, and what "Website Not Working?" just found.
  let offersReports = false;
  let partToReport = "";
  /// The parts of Aspis that are off on this website now.
  let partsOffNow = new Set();
  /// How often something was pressed. An answer to an earlier question must not undo what that shows.
  let presses = 0;
  /// Whether Safari was still loading a change from before this window opened.
  let wasChanging = false;

  function element(tag, { text, className } = {}, ...children) {
    const el = document.createElement(tag);
    if (className) el.className = className;
    if (text) el.textContent = text;
    el.append(...children);
    return el;
  }

  /// How much is in a group, or how much of it is off, on the line that opens it.
  function setValue(section, text) {
    byId(section).querySelector(".value").textContent = text;
  }

  const smallButton = (key) => element("button", { text: t(key), className: "small" });

  /// Remembered here too, so that the panel does not open in teal first.
  function showTheme(theme) {
    if (!["teal", "bronze", "indigo", "crimson"].includes(theme)) return;
    document.documentElement.dataset.theme = localStorage.theme = theme;
    showLogo(true);
  }

  /// Grey where nothing is blocked, as the button in Safari.
  function showLogo(isBlocking) {
    byId("logo").src = `icons/${isBlocking ? localStorage.theme ?? "teal" : "icon"}-96.png`;
  }
  showTheme(localStorage.theme);

  function setStatus(text) {
    statusEl.textContent = text || "";
  }

  /// Runs a step that asks the background script, and shows what went wrong if it fails.
  async function run(button, message, onSuccess) {
    const hadFocus = document.activeElement === button;
    presses += 1;
    button.disabled = true;
    button.setAttribute("aria-busy", "true");
    try {
      const res = await api.runtime.sendMessage(message);
      if (res?.ok) await onSuccess(res);
      else {
        console.error("Aspis:", res?.error);
        setStatus(t(res?.refused ? "refused" : "failed"));
      }
      return Boolean(res?.ok);
    } catch (err) {
      console.error("Aspis:", err);
      setStatus(t("failed"));
      return false;
    } finally {
      button.disabled = false;
      button.removeAttribute("aria-busy");
      if (hadFocus && document.activeElement === document.body) button.focus(); // A disabled button loses it.
    }
  }

  /// Short, and broken after a dot if it needs two lines.
  function showHost(host) {
    hostEl.replaceChildren(...host.replace(/^www\./, "").split(/(?<=\.)/).flatMap((part) => [part, document.createElement("wbr")]));
  }

  /// `end` is when a pause ends by itself, in milliseconds since 1970.
  function renderState(isPaused, end) {
    toggleBtn.setAttribute("aria-checked", String(!isPaused));
    byId("site-card").classList.toggle("is-on", !isPaused);
    stateEl.textContent = end ? t("state_paused_until", clockTime(end)) : t(isPaused ? "state_paused" : "state_on");
    showLogo(!isPaused);
    byId("pause-section").hidden = !isPaused;
    pauseBtns.find(({ dataset }) => dataset.length === "always").hidden = !end;
  }

  /// With the day if it is another one.
  function clockTime(when) {
    const date = new Date(when);
    const day = date.toDateString() === new Date().toDateString() ? {} : { weekday: "long" };
    return date.toLocaleString(api.i18n.getUILanguage(), { ...day, hour: "numeric", minute: "2-digit" });
  }

  function renderFindings(findings) {
    byId("ai-results-section").hidden = false;
    byId("ai-findings-list").replaceChildren(...findings.map((finding) => {
      const hideBtn = smallButton("hide");
      hideBtn.addEventListener("click", async () => {
        const hidden = await run(hideBtn, {
          type: "ADD_CUSTOM_RULE",
          rule: finding.suggestedRule,
          tabId: tab?.id,
          selector: finding.selector
        }, (res) => {
          hideBtn.textContent = t("hidden");
          setStatus(res.reloadFailed ? t("old_rules") : "");
        });
        hideBtn.disabled = hidden;
      });
      return element("li", {},
        element("div", { className: "item-head" },
          element("span", { text: finding.categoryLabel || finding.category }), hideBtn),
        element("div", { text: finding.rationale, className: "muted" }),
        element("code", { text: finding.suggestedRule }));
    }));
  }

  /// In the app's words. The selector says more only to those who write rules.
  function renderHiddenParts(parts, isAdvanced) {
    byId("hidden-section").hidden = parts.length === 0;
    setValue("hidden-section", String(parts.length));
    byId("hidden-list").replaceChildren(...parts.map(({ rule, selector, title, detail }) => {
      const showBtn = smallButton("show_again");
      showBtn.setAttribute("aria-label", t("show_again_label", title));
      showBtn.addEventListener("click", () => {
        setStatus(t("switching"));
        run(showBtn, { type: "SHOW_HIDDEN_PART", rule, domain: hostname, tabToReload: tab.id }, (res) => {
          renderHiddenParts(parts.filter((part) => part.rule !== rule), isAdvanced);
          showChange(res);
        });
      });
      return element("li", {},
        element("div", { className: "item-head" }, element("span", { text: title }), showBtn),
        element("div", { text: detail, className: "muted" }),
        ...(isAdvanced ? [element("code", { text: selector })] : []));
    }));
  }

  /// The background script lets the website load again, unless Safari still has the old rules.
  const showChange = (res) => setStatus(res.reloadFailed ? t("old_rules") : "");

  /// Fills a group with switches, and hides one without any.
  function renderSwitches(section, list, rows) {
    byId(section).hidden = rows.length === 0;
    byId(list).replaceChildren(...rows);
    countSwitches(section);
  }

  function countSwitches(section) {
    const states = Array.from(byId(section).querySelectorAll("[role=switch]"), (row) => row.getAttribute("aria-checked"));
    const off = states.filter((state) => state === "false").length;
    setValue(section, off > 0 ? t("count_off", off) : String(states.length));
  }

  /// A switch in a list, which moves at once and back if it fails. `message` gives what to send to switch it on or off.
  function switchRow(title, isOnNow, message) {
    const button = element("button", { className: "row" }, element("span", { text: title }), element("span", { className: "switch" }));
    button.setAttribute("role", "switch");
    button.setAttribute("aria-checked", String(isOnNow));
    button.lastChild.setAttribute("aria-hidden", "true");
    const show = (isOn) => {
      button.setAttribute("aria-checked", String(isOn));
      countSwitches(button.closest("details").id);
    };
    button.addEventListener("click", async () => {
      const isOn = button.getAttribute("aria-checked") !== "true";
      show(isOn);
      setStatus(t("switching"));
      if (!await run(button, { ...message(isOn), tabToReload: tab.id }, showChange)) show(!isOn);
    });
    return button;
  }

  /// By their settings. Those for all websites are in `partTitles`.
  const addonTitles = {
    skipsSponsors: t("addon_sponsors"), showsDislikes: t("addon_dislikes"), showsBetterTitles: t("addon_titles"),
    opensShortsAsVideos: t("addon_shorts"), fixesVideoQuality: t("addon_quality"), quietsYouTube: t("addon_quiet"),
    searchesWithoutAI: t("addon_search")
  };

  /// The add-ons that run on this website: those made for it, by their settings, and those for all websites, as parts that can be off
  /// here alone. One that is switched off here stays in the list until the popup closes.
  function renderAddons(settings, parts = []) {
    renderSwitches("addons-section", "addons-list", [
      ...settings.map((setting) => switchRow(addonTitles[setting] || setting, true, (isOn) => ({ type: "SET_ADDON", setting, isOn }))),
      ...parts.map(partRow)
    ]);
  }

  /// By their names in the app (`WebsitePart`).
  const partTitles = {
    page: t("part_page"), nuisances: t("part_nuisances"), trackers: t("part_trackers"), ads: t("part_ads"), links: t("part_links"),
    autoplay: t("part_autoplay"), videoControls: t("part_video_controls"), copyAndPaste: t("part_copy_and_paste"),
    doNotSell: t("part_do_not_sell"), ownRules: t("part_own_rules"), everything: t("part_everything")
  };

  /// A switch for a part of Aspis on this website only.
  const partRow = (part) => switchRow(partTitles[part] || part, !partsOffNow.has(part), (isOn) => {
    if (isOn) partsOffNow.delete(part);
    else partsOffNow.add(part);
    return { type: "SET_PARTS_OFF", domain: hostname, parts: [...partsOffNow] };
  });

  const renderParts = (parts) => renderSwitches("parts-section", "parts-list", parts.map(partRow));

  /// Asks whether the website works with the part that is left out now, or offers to look for that part.
  function renderFix(step, canStart) {
    fixBtn.hidden = Boolean(step) || !canStart;
    byId("fix-section").hidden = !step;
    byId("groups").hidden = Boolean(step);
    if (step) toggleBtn.hidden = byId("pause-section").hidden = pickerBtn.hidden = pictureBtn.hidden = linkBtn.hidden = true; // The question first.
    byId("fix-step").textContent = step ? t("fix_step", partTitles[step] || step) : "";
  }

  /// Sends an answer about the fix, then shows the next step or how it ended.
  function runFix(button, message) {
    byId("report-section").hidden = true;
    setStatus(t("switching"));
    run(button, { ...message, domain: hostname, tabToReload: tab.id }, async (res) => {
      if (res.step) {
        renderState(res.step === "everything");
        renderFix(res.step);
        byId("fix-section").focus(); // VoiceOver reads the question. The button that was pressed may be gone.
        return showChange(res);
      }
      await refresh();
      if (res.isFixed) {
        partToReport = res.found;
        byId("report-section").hidden = !offersReports;
        return setStatus(t("fix_found", partTitles[res.found] || res.found));
      }
      showChange(res);
      if (res.isFixed === false && !res.reloadFailed) setStatus(t("fix_not_aspis"));
    });
  }

  /// For the page's video, if it has one that can move.
  function renderPicture(picture) {
    pictureBtn.hidden = !picture;
    pictureBtn.lastElementChild.textContent = t(picture?.isOut ? "picture_back" : "picture");
  }

  function renderActivity(logs) {
    setValue("advanced-section", String(logs.length));
    byId("activity-list").replaceChildren(...(logs.length === 0
      ? [element("li", { text: t("no_activity"), className: "muted" })]
      : logs.map((entry) => element("li", {},
        element("div", { className: "item-head" },
          element("span", { text: entry.kind }),
          element("span", { text: entry.hostname, className: "muted" })),
        element("code", { text: entry.detail || entry.label })))));
  }

  function renderMeta(meta) {
    const count = (value) => Number(value || 0).toLocaleString();
    byId("rules-stat").textContent = t("rules", count(meta?.totalNativeRules), count(meta?.activeScriptletRules));
  }

  /// How long the background script may take before the window says that it does not answer. Starting it takes about half a second.
  const ANSWER_LIMIT = 4000;

  function showReady() {
    document.body.offsetWidth; // What is there now has its place. Only what changes later moves.
    document.body.classList.add("is-ready");
  }

  function showNoAnswer() {
    setStatus(t("no_answer"));
    toggleBtn.disabled = pickerBtn.disabled = true;
    showReady();
  }

  async function refresh() {
    document.documentElement.lang = api.i18n.getUILanguage();
    for (const el of document.querySelectorAll("[data-i18n]")) el.textContent = t(el.dataset.i18n);
    let hasNoAnswer = false;
    const limit = setTimeout(() => {
      hasNoAnswer = true;
      showNoAnswer();
    }, ANSWER_LIMIT);
    try {
      [tab = null] = await api.tabs.query({ active: true, currentWindow: true });
      const stored = await popupStatus(tab?.id, tab?.url);
      if (stored.meta) show(stored);
      showReady();

      const pressesBefore = presses;
      const status = await api.runtime.sendMessage({ type: "GET_POPUP_STATUS", tabId: tab?.id, tabURL: tab?.url || "" });
      if (!status?.settings) return showNoAnswer();
      if (hasNoAnswer) setStatus("");
      const isNew = JSON.stringify({ ...status, meta: null }) !== JSON.stringify({ ...stored, meta: null });
      if (presses === pressesBefore && (isNew || hasNoAnswer || !stored.meta)) show(status);
    } catch (err) {
      console.error("Aspis:", err);
      showNoAnswer();
    } finally {
      clearTimeout(limit);
    }
  }

  function show(status) {
    const { settings, isWebPage, isAllowlisted, fixStep, addons, addonParts, partsInUse, partsOff } = status;
    hostname = status.hostname;
    wasChanging = status.isChanging && presses === 0;
    if (wasChanging) setStatus(t("switching"));
    showTheme(settings.theme);
    offersReports = settings.offersReports === true;
    byId("advanced-section").hidden = !settings.isAdvanced;
    byId("advanced-hint").hidden = Boolean(settings.isAdvanced);
    renderActivity(status.logs);
    renderMeta(status.meta);

    partsOffNow = new Set(partsOff);
    const isAddon = (part) => addonParts.includes(part);
    // They go on while blocking is off, but not on a website where Aspis is paused.
    renderAddons(isAllowlisted ? [] : addons, isAllowlisted ? [] : partsInUse.filter(isAddon));
    showPicture(isWebPage && settings.popsOutVideos);
    linkBtn.hidden = !isWebPage;

    const isOff = settings.isBlockingOn === false;
    turnOnBtn.hidden = !isOff;
    toggleBtn.hidden = pickerBtn.hidden = isOff || !isWebPage;
    toggleBtn.disabled = pickerBtn.disabled = false;
    scanBtn.hidden = isOff || !isWebPage || settings.allowWebExtensionPageScan !== true;
    if (isOff) {
      showLogo(false);
      showHost(hostname || "Aspis");
      stateEl.textContent = t("state_off");
      return;
    }
    if (!isWebPage) {
      stateEl.textContent = t("no_website");
      return;
    }
    showHost(hostname);
    renderState(isAllowlisted, status.pauseEnd);
    renderHiddenParts(status.hiddenParts, settings.isAdvanced === true);
    renderFix(fixStep, !isAllowlisted);
    // The parts of blocking are for Advanced Mode, except those that are off here.
    const shown = new Set([...(settings.isAdvanced ? partsInUse : []), ...partsOff]);
    renderParts(isAllowlisted ? [] : [...shown].filter((part) => !isAddon(part)));
  }

  /// The page has to be asked for its video, which nothing else waits for.
  async function showPicture(isOn) {
    const picture = isOn ? await pictureOf(tab.id) : null;
    if (byId("fix-section").hidden) renderPicture(picture);
  }

  /// Shows the change at once, while Safari is still loading it, and takes it back if it fails.
  toggleBtn.addEventListener("click", async () => {
    const isPaused = toggleBtn.getAttribute("aria-checked") === "true";
    renderState(isPaused);
    setStatus(t("switching"));
    const hasChanged = await run(toggleBtn, { type: "TOGGLE_ALLOWLIST", domain: hostname, tabToReload: tab.id }, (res) => {
      renderState(res.isAllowlisted);
      renderFix(null, !res.isAllowlisted);
      if (res.isAllowlisted) {
        renderAddons([]);
        renderParts([]);
      }
      showChange(res);
    });
    if (!hasChanged) renderState(!isPaused);
  });

  /// A change that was still loading when this window opened has ended.
  api.storage.onChanged.addListener((changes, area) => {
    if (area === "session" && wasChanging && changes.aspisChange && !changes.aspisChange.newValue) {
      setStatus("");
      refresh();
    }
  });

  for (const button of pauseBtns) {
    button.addEventListener("click", () => run(button, { type: "SET_PAUSE_LENGTH", domain: hostname, length: button.dataset.length }, (res) => {
      renderState(true, res.pauseEnd);
    }));
  }

  turnOnBtn.addEventListener("click", () => {
    setStatus(t("switching"));
    run(turnOnBtn, { type: "TURN_BLOCKING_ON", ...(hostname && { tabToReload: tab.id }) }, async (res) => {
      showChange(res);
      await refresh();
    });
  });

  fixBtn.addEventListener("click", () => runFix(fixBtn, { type: "START_FIX" }));
  byId("fix-yes").addEventListener("click", ({ currentTarget }) => runFix(currentTarget, { type: "ANSWER_FIX", works: true }));
  byId("fix-no").addEventListener("click", ({ currentTarget }) => runFix(currentTarget, { type: "ANSWER_FIX", works: false }));
  byId("fix-stop").addEventListener("click", ({ currentTarget }) => runFix(currentTarget, { type: "STOP_FIX" }));

  byId("report-btn").addEventListener("click", ({ currentTarget }) =>
    run(currentTarget, { type: "OPEN_REPORT", domain: hostname, part: partToReport }, () => window.close()));

  pictureBtn.addEventListener("click", () => {
    run(pictureBtn, { type: "MOVE_PICTURE", tabId: tab?.id }, (res) => {
      if (res.hasMoved) return window.close();
      setStatus(t("picture_refused")); // Safari lets a video move only after someone has started it.
    });
  });

  /// Safari lets a page copy only at once after a press, so it gets the promise of a text.
  linkBtn.addEventListener("click", async () => {
    const cleaned = api.runtime.sendMessage({ type: "CLEAN_LINK", link: tab.url }).then((res) => {
      if (!res?.ok) throw new Error(res?.error);
      return new Blob([res.link], { type: "text/plain" });
    });
    try {
      await navigator.clipboard.write([new ClipboardItem({ "text/plain": cleaned })]);
      setStatus(t("link_copied"));
    } catch (err) {
      console.error("Aspis:", err);
      setStatus(t("failed"));
    }
  });

  pickerBtn.addEventListener("click", () => {
    run(pickerBtn, { type: "START_PICKER", tabId: tab?.id }, () => window.close());
  });

  scanBtn.addEventListener("click", () => {
    setStatus(t("scanning"));
    run(scanBtn, { type: "RUN_AI_SCAN", tabId: tab?.id, hostname }, (res) => {
      const findings = Array.isArray(res.findings) ? res.findings : [];
      setStatus(findings.length === 0 ? t("scan_nothing") : "");
      if (findings.length > 0) renderFindings(findings);
    });
  });

  syncBtn.addEventListener("click", () => {
    setStatus(t("syncing"));
    run(syncBtn, { type: "FORCE_SYNC" }, (res) => {
      renderMeta(res.meta);
      setStatus(t("synced"));
    });
  });

  /// On the Mac, the app's side opens Aspis at once. Safari on iPhone and iPad follows the link, after asking.
  byId("advanced-link").addEventListener("click", async (event) => {
    if (navigator.maxTouchPoints > 0) return;
    event.preventDefault();
    const res = await api.runtime.sendMessage({ type: "OPEN_ADVANCED_SETTINGS" }).catch(() => null);
    if (res?.ok) window.close();
    else setStatus(t("failed"));
  });

  document.addEventListener("keydown", () => document.body.classList.add("uses-keys"), { once: true, capture: true });
  document.addEventListener("DOMContentLoaded", refresh);
})();
