// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Aspis: Extra — the add-on Skip Sponsors, for YouTube
 * Registered by the service worker only while the add-on is on. Runs in the isolated world and changes nothing of the page:
 * it reads the video's ID from the address, asks the app which parts to skip, marks them on YouTube's bar, and moves the
 * video past them.
 *
 * YouTube plays the next video, and adverts, in the same page and the same player. While an advert plays, the address already
 * names the real video, so only the length tells them apart: parts are asked for with the length of what plays, and used only
 * while something of that length plays.
 */
(() => {
  "use strict";

  if (globalThis.__aspisSkipsSponsors) return;
  const host = String(location.hostname || "").toLowerCase();
  const isOn = (domain) => host === domain || host.endsWith("." + domain);
  if (!isOn("youtube.com") && !isOn("youtube-nocookie.com")) return;
  if (host === "music.youtube.com") return;
  globalThis.__aspisSkipsSponsors = true;

  const api = typeof browser !== "undefined" ? browser : chrome;
  const t = (key) => api.i18n.getMessage(key);
  const LENGTH_TOLERANCE = 2;
  const NOTICE_MS = 5000;
  /// For one video, in case something makes its length change again and again.
  const MAX_QUESTIONS = 8;

  /// For the notice, by SponsorBlock's names.
  const skippedText = {
    sponsor: () => t("sponsor_skipped"),
    selfpromo: () => t("selfpromo_skipped"),
    interaction: () => t("reminder_skipped"),
    intro: () => t("intro_skipped"),
    outro: () => t("outro_skipped")
  };

  /// The video in the address: its ID, the length asked with, how often, its parts, those skipped once, and what to show on
  /// the bar, and the element that plays it.
  const unknownVideo = (id) => ({ id, length: 0, questions: 0, parts: [], done: new Set(), marks: [], element: null });
  let current = unknownVideo("");
  let timer = 0;

  function videoID() {
    const watch = location.pathname === "/watch" ? new URLSearchParams(location.search).get("v") : "";
    return watch || /^\/(?:embed|live)\/([A-Za-z0-9_-]{11})(?:\/|$)/.exec(location.pathname)?.[1] || "";
  }

  const sameLength = (video) => Math.abs(video.duration - current.length) <= LENGTH_TOLERANCE;
  const isAdvert = (video) => Boolean(video.closest?.(".ad-showing"));

  async function ask(video) {
    const question = { ...unknownVideo(current.id), length: video.duration, questions: current.questions + 1, element: video };
    current = question;
    try {
      const answer = await api.runtime.sendMessage({ type: "GET_SPONSOR_PARTS", videoID: question.id, length: question.length });
      // Another video may play by now; its own question is under way then.
      if (current === question && Array.isArray(answer?.parts)) {
        question.parts = answer.parts;
        question.marks = answer.marks || [];
        look(video);
      }
    } catch {
      // Without an answer the video simply plays.
    }
  }

  function look(video) {
    if (video.paused || video.seeking || !Number.isFinite(video.duration) || video.duration <= 0) return;
    // A preview of a suggested video may play beside the real one.
    const main = current.element;
    if (main && main !== video && main.isConnected && !main.paused) return;
    if (isAdvert(video)) return removeMarks();

    const id = videoID();
    // Without an ID in the address the video goes on in YouTube's small player, or it is a preview of another length.
    if (id && id !== current.id) {
      current = unknownVideo(id);
      removeMarks();
      hideNotice(); // Its Undo belongs to the video before.
    }
    if (!current.id) return;
    if (!sameLength(video)) {
      if (id) removeMarks();
      if (id && current.questions < MAX_QUESTIONS) ask(video);
      return;
    }

    showMarks(video);

    const now = video.currentTime;
    for (const part of current.parts) {
      if (current.done.has(part)) continue;
      // A timer may fire a moment early.
      if (now >= part.start - 0.05 && now < part.end - 0.5) return skip(video, part);
      const wait = (part.start - now) / (video.playbackRate || 1);
      // `timeupdate` comes only about four times a second.
      if (wait > 0 && wait <= 1) {
        clearTimeout(timer);
        timer = setTimeout(() => look(video), wait * 1000);
      }
    }
  }

  function skip(video, part) {
    // Once only, so that going back by hand or with Undo plays it.
    current.done.add(part);
    // Not quite to the end: the video then ends by itself, as YouTube expects.
    video.currentTime = Math.min(part.end, video.duration - 0.2);
    showNotice(video, part);
    const clock = (seconds) => `${Math.floor(seconds / 60)}:${String(Math.floor(seconds % 60)).padStart(2, "0")}`;
    const detail = `${clock(part.start)}–${clock(part.end)}`;
    api.runtime.sendMessage({ type: "RECORD_ACTIVITY", entries: [{ kind: "add-on", label: "skip-sponsors", detail }] }).catch(() => {});
  }

  // MARK: - The marks on the bar

  /// The bar of the desktop site and embedded players, and that of the phone site, with and without chapters.
  const PLAYER_BAR = ".ytp-progress-bar";
  const PHONE_BAR = "yt-progress-bar :is(yt-chaptered-progress-bar-line, yt-progress-bar-line)";

  /// Other players on the page, such as the previews of suggested videos, have bars of their own.
  function barsOf(video) {
    return {
      playerBar: video.closest?.(".html5-video-player")?.querySelector(PLAYER_BAR),
      phoneBar: document.querySelector(PHONE_BAR)
    };
  }

  /// Bar → its marks. YouTube builds its bars anew now and then, and the marks go with them.
  const marked = new Map();

  function removeMarks() {
    for (const marks of marked.values()) marks.remove();
    marked.clear();
  }

  function showMarks(video) {
    for (const [bar, marks] of marked) {
      if (marks.video === current && bar.isConnected && marks.element.parentNode === bar) continue;
      marks.remove();
      marked.delete(bar);
    }
    if (current.marks.length === 0) return;
    const { playerBar, phoneBar } = barsOf(video);
    if (playerBar && !marked.has(playerBar)) marked.set(playerBar, drawMarks(playerBar, 40));
    if (phoneBar && !marked.has(phoneBar)) marked.set(phoneBar, drawMarks(phoneBar, "auto"));
  }

  /// `layer` puts them above what is played and loaded, and below the round handle.
  function drawMarks(bar, layer) {
    const element = document.createElement("div");
    element.setAttribute("aria-hidden", "true");
    const root = element.attachShadow({ mode: "closed" });
    const style = document.createElement("style");
    // Never in the way of a press. `all` would show them also while YouTube hides its bar with `visibility`.
    style.textContent = `
      :host { all: initial; visibility: inherit; position: absolute; inset: 0; z-index: ${layer}; pointer-events: none; }
      div { position: absolute; top: 0; bottom: 0; min-width: 2px; }`;
    root.append(style);
    for (const { start, end, color } of current.marks) {
      const mark = document.createElement("div");
      mark.style.left = `${(start / current.length) * 100}%`;
      mark.style.width = `${((end - start) / current.length) * 100}%`;
      mark.style.backgroundColor = color;
      root.append(mark);
    }
    bar.append(element);
    return { element, video: current, remove: () => element.remove() };
  }

  // MARK: - The notice

  let notice = null;
  let noticeTimer = 0;
  let placeTimer = 0;

  function hideNotice() {
    clearTimeout(noticeTimer);
    clearInterval(placeTimer);
    notice?.remove();
    notice = null;
  }

  /// In the lower left corner of the player: above the controls while they show, and down at the edge while they are hidden.
  function placeNotice(video) {
    const player = video.getBoundingClientRect();
    const { playerBar, phoneBar } = barsOf(video);
    // YouTube hides its bar with `visibility`, `display` or `opacity`, on the bar or on something around it.
    const shown = [playerBar, phoneBar].find((bar) => bar?.checkVisibility?.({ visibilityProperty: true, opacityProperty: true }));
    const above = shown ? Math.max(64, player.bottom - shown.getBoundingClientRect().top + 12) : video.controls ? 64 : 12;
    // Never outside the window.
    notice.style.left = `${Math.max(12, player.left + 12)}px`;
    notice.style.bottom = `${Math.max(12, window.innerHeight - player.bottom + above)}px`;
  }

  function showNotice(video, part) {
    hideNotice();
    // In full screen only what is inside the full-screen element shows.
    const parent = document.fullscreenElement || document.body;
    if (!parent) return;
    notice = document.createElement("div");
    notice.setAttribute("data-aspis", "notice"); // For Apple's Video Controls, which hides what lies on a player.
    const root = notice.attachShadow({ mode: "closed" });
    const style = document.createElement("style");
    style.textContent = `
      :host { all: initial; --radius-medium: 14px; position: fixed; z-index: 2147483647; transition: bottom 0.2s ease-out; }
      @media (prefers-reduced-motion: reduce) { :host { transition: none; } }
      div { display: flex; align-items: center; gap: 4px; padding-left: 16px; border-radius: var(--radius-medium); background: rgb(20 20 20 / 0.92);
        color: #fff; font: 14px/1.3 -apple-system, system-ui, sans-serif; box-shadow: 0 2px 12px rgb(0 0 0 / 0.4); }
      button { all: unset; box-sizing: border-box; min-height: 44px; padding: 0 16px; display: flex; align-items: center;
        font-weight: 600; cursor: pointer; border-radius: var(--radius-medium); }
      button:focus-visible { outline: 2px solid #fff; outline-offset: -4px; }`;
    const box = document.createElement("div");
    const text = document.createElement("span");
    text.setAttribute("role", "status");
    const undo = document.createElement("button");
    undo.type = "button";
    undo.textContent = t("undo");
    undo.addEventListener("click", () => {
      video.currentTime = part.start;
      hideNotice();
    });
    box.append(text, undo);
    root.append(style, box);
    // The player must not take a press on the notice, or a key, for one of its own.
    for (const type of ["click", "dblclick", "pointerdown", "pointerup", "mousedown", "mouseup", "touchstart", "touchend", "keydown", "keyup"]) {
      notice.addEventListener(type, (event) => event.stopPropagation());
    }

    placeNotice(video);
    parent.append(notice);
    // Nothing tells when YouTube shows or hides its controls, so look while the notice is there.
    placeTimer = setInterval(() => placeNotice(video), 150);
    // Set after it is in the page, so that VoiceOver reads it.
    text.textContent = (skippedText[part.category] || skippedText.sponsor)();
    noticeTimer = setTimeout(hideNotice, NOTICE_MS);
  }

  // MARK: - Watching

  // Events of the video itself do not bubble, but they can be caught on their way down.
  for (const type of ["playing", "timeupdate", "seeked", "ratechange"]) {
    document.addEventListener(type, (event) => {
      if (event.target instanceof HTMLVideoElement) look(event.target);
    }, true);
  }
  // Played again from the start, its parts are skipped again.
  document.addEventListener("ended", (event) => {
    if (event.target instanceof HTMLVideoElement && sameLength(event.target)) current.done.clear();
  }, true);
})();
