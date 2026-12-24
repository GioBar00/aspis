// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Aspis: Extra — the add-on Dislikes on YouTube
 * Registered by the service worker only while the add-on is on. Runs in the isolated world: it reads the video's ID from the
 * address, asks the app for the estimated number of dislikes, and shows it in YouTube's thumbs-down button.
 *
 * The number is drawn by a style from an attribute, so nothing is added inside the button, which YouTube keeps changing.
 * YouTube shows the next video in the same page and builds a new button for it. A button without a number has an animation
 * that changes nothing: its start tells that a button appeared, so the page need not be watched for changes.
 *
 * Shorts have no thumbs-down button any more, neither on the desktop site nor on the phone site (December 2026).
 */
(() => {
  "use strict";

  if (globalThis.__aspisShowsDislikes || window !== window.top) return;
  const host = String(location.hostname || "").toLowerCase();
  if (host !== "youtube.com" && !host.endsWith(".youtube.com")) return;
  if (host === "music.youtube.com") return;
  globalThis.__aspisShowsDislikes = true;

  const api = typeof browser !== "undefined" ? browser : chrome;

  /// Under the video on the desktop site and on the phone site. The player and the comments have buttons of their own.
  const PHONE = "ytm-slim-video-metadata-section-renderer";
  const BUTTON = `:is(ytd-watch-metadata, ${PHONE}) dislike-button-view-model button`;
  const NUMBER = "data-aspis-dislikes";
  const APPEARED = "aspis-dislikes-button-appeared";

  const style = document.createElement("style");
  // YouTube gives a button without text a fixed width. The number takes the button's own font and colour.
  style.textContent = `
    @keyframes ${APPEARED} { from { outline-offset: 0; } }
    ${BUTTON}:not([${NUMBER}]) { animation: ${APPEARED} 1ms; }
    ${BUTTON}[${NUMBER}] { width: auto !important; }
    ${BUTTON}[${NUMBER}]::after { content: attr(${NUMBER}); margin-inline-start: 6px; white-space: nowrap; }
    ${PHONE} dislike-button-view-model button[${NUMBER}] { padding-inline: 12px !important; font-size: 14px !important; }`;

  /// The video in the address, whether the app was asked about it, and its number as text.
  let current = { id: "", asked: false, text: "" };

  function videoID() {
    const id = location.pathname === "/watch" ? new URLSearchParams(location.search).get("v") : location.pathname.split("/live/")[1];
    return /^[A-Za-z0-9_-]{11}$/.test(id || "") ? id : "";
  }

  /// Short like YouTube's own numbers, which are never rounded up: 1.2K, 498K.
  function short(number) {
    const options = { notation: "compact", roundingMode: "floor" };
    try {
      return new Intl.NumberFormat(document.documentElement.lang || undefined, options).format(number);
    } catch {
      return new Intl.NumberFormat(undefined, options).format(number);
    }
  }

  async function ask(video) {
    video.asked = true;
    try {
      const answer = await api.runtime.sendMessage({ type: "GET_DISLIKES", videoID: video.id });
      if (!answer?.ok || !Number.isSafeInteger(answer.dislikes) || answer.dislikes < 0) return;
      video.text = short(answer.dislikes);
      // Another video may be open by now. Then this shows the number of that one, if there is one yet.
      look();
    } catch {
      // Without an answer there is no number.
    }
  }

  function look() {
    if (!style.isConnected) (document.head || document.documentElement)?.append(style);
    const id = videoID();
    if (!id) return; // The button is not on the screen then, and the same video may come back.
    if (id !== current.id) current = { id, asked: false, text: "" };

    const buttons = document.querySelectorAll(BUTTON);
    for (const button of buttons) show(button, current.text);
    // Without a place for the number, nobody needs to know which video this is.
    if (buttons.length > 0 && !current.asked) ask(current);
  }

  function show(button, text) {
    if ((button.getAttribute(NUMBER) || "") === text) return;
    if (text) {
      button.setAttribute(NUMBER, text);
      // The button keeps its name, such as "Dislike this video". VoiceOver reads this after it.
      button.setAttribute("aria-description", api.i18n.getMessage("estimated_dislikes", text));
    } else {
      button.removeAttribute(NUMBER);
      button.removeAttribute("aria-description");
    }
  }

  document.addEventListener("animationstart", (event) => {
    if (event.animationName === APPEARED) look();
  }, true);
  // Another video, also where YouTube keeps the button: by the browser, where it can tell, by the player, and by both sites.
  window.navigation?.addEventListener("currententrychange", look);
  document.addEventListener("loadedmetadata", look, true);
  document.addEventListener("yt-navigate-finish", look);
  window.addEventListener("state-navigateend", look);
  look();
})();
