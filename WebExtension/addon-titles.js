// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Aspis: Extra — the add-on Better Titles, for YouTube
 * Registered by the service worker only while the add-on is on. Runs in the isolated world: it reads the video's ID from each
 * title's link, asks the app for the titles people voted for, and writes them in the place of the original ones.
 *
 * YouTube reuses the items of its lists for other videos, and the page of one video for the next. So before anything is
 * written, and whenever YouTube changes a title or its link, `update` compares what is shown with the video the link names now.
 * It writes into YouTube's own text nodes instead of replacing them, because YouTube keeps using them.
 */
(() => {
  "use strict";

  if (globalThis.__aspisShowsBetterTitles) return;
  // Not YouTube Music, and not YouTube Studio, where people edit their own titles.
  if (!["www.youtube.com", "m.youtube.com", "youtube.com"].includes(location.hostname) || window.top !== window) return;
  globalThis.__aspisShowsBetterTitles = true;

  const api = typeof browser !== "undefined" ? browser : chrome;
  /// The app looks up no more at once.
  const MAX_VIDEOS = 20;
  /// If something else keeps writing the same title within a second, let it have its way.
  const MAX_REWRITES = 10;
  const NEAR = "600px";

  /// Titles in lists. Their link is around them or in them.
  const LISTED = [
    "yt-lockup-metadata-view-model h3", // most lists of both sites
    "ytm-shorts-lockup-view-model h3",
    "#video-title", // the desktop site's older lists: search results, playlists
    "ytd-channel-video-player-renderer #title",
    ":is(ytm-media-item, ytm-compact-video-renderer, ytm-playlist-panel-video-renderer, ytm-playlist-video-renderer) :is(h3, h4)"
  ].join();
  /// The title of the video in the address, on the desktop and the phone site.
  const WATCHED = "ytd-watch-metadata #title > h1, ytm-slim-video-metadata-section-renderer h2";

  /// Video → its better title, or "" when there is none or the answer is on its way.
  const answers = new Map();
  /// The titles on the screen or close to it.
  const near = new Set();
  /// Title → what was changed there, to undo it.
  const changed = new WeakMap();
  /// Title → for which video it was written, how often, and since when.
  const rewrites = new WeakMap();
  /// The link around a title, or the title itself → the title.
  const observed = new WeakMap();
  const found = new WeakSet();

  // MARK: - Which video

  function videoIn(address) {
    let url;
    try {
      url = new URL(address, location.origin);
    } catch {
      return "";
    }
    if (url.hostname !== location.hostname && !url.hostname.endsWith(".youtube.com")) return "";
    const id = url.pathname === "/watch" ? url.searchParams.get("v") : /^\/(?:shorts|live)\/([^/]+)/.exec(url.pathname)?.[1];
    return /^[A-Za-z0-9_-]{11}$/.test(id || "") ? id : "";
  }

  function videoOf(title) {
    if (title.matches(WATCHED)) return videoIn(location.href);
    const address = (title.closest("a") || title.querySelector("a"))?.getAttribute("href");
    if (!address) return "";
    const id = videoIn(address);
    const list = /[?&]list=([^&]*)/.exec(address)?.[1];
    // A playlist or mix links to its first video, but its title is its own. Videos in a playlist have a number.
    if (list && !/[?&]index=/.test(address)) {
      // Music videos link to a mix that starts with them. Only the picture tells them from the mix itself, which has a stack.
      const item = title.closest("yt-lockup-view-model, ytm-media-item");
      if (list !== `RD${id}` || !item?.querySelector("yt-thumbnail-view-model, ytm-thumbnail-cover")) return "";
      if (item.querySelector("yt-collections-stack")) return "";
    }
    return id;
  }

  // MARK: - Writing

  function textsOf(title) {
    const texts = [];
    const walker = document.createTreeWalker(title, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const text = walker.currentNode;
      if (!text.data.trim()) continue;
      const unseen = text.parentElement.closest("[hidden], svg, style, script");
      if (!unseen || !title.contains(unseen)) texts.push(text);
    }
    return texts;
  }

  function update(title) {
    const id = videoOf(title);
    const now = changed.get(title);
    if (now) {
      const texts = textsOf(title);
      if (now.id === id && texts.length === 1 && texts[0] === now.text && now.text.data === now.better) return;
      undo(title, now);
    }
    if (!id) return;
    if (!answers.has(id)) return askSoon();
    const better = answers.get(id);
    if (better) write(title, id, better);
  }

  function write(title, id, better) {
    const texts = textsOf(title);
    const original = texts.map((text) => text.data).join("").trim();
    // A title on the video's page may start with a link to a hashtag. That is no place for ours.
    const text = texts.find((text) => {
      const link = text.parentElement.closest("a");
      return !link || link.contains(title) || !title.matches(WATCHED);
    });
    if (!text || original === better) return;
    const time = performance.now();
    const last = rewrites.get(title);
    const { count, since } = last?.id === id && time - last.since < 1000 ? last : { count: 0, since: time };
    if (count === MAX_REWRITES) return;
    rewrites.set(title, { id, count: count + 1, since });

    const data = [];
    for (const other of texts) {
      const ours = other === text ? better : "";
      data.push({ node: other, before: other.data, ours });
      other.data = ours;
    }
    // VoiceOver reads the labels: they hold the title and more, such as the length.
    const attributes = [];
    const set = (element, name, ours) => {
      attributes.push({ element, name, before: element.getAttribute(name), ours });
      element.setAttribute(name, ours);
    };
    const outermost = title.closest("a") || title;
    for (let element = text.parentElement; element; element = element === outermost ? null : element.parentElement) {
      const label = element.getAttribute("aria-label");
      if (label?.includes(original)) set(element, "aria-label", label.replace(original, () => better));
    }
    set(title, "title", original);
    changed.set(title, { id, original, better, text, data, attributes });
  }

  /// Puts back what is still ours. The rest YouTube has already written anew.
  function undo(title, { data, attributes }) {
    changed.delete(title);
    for (const { node, before, ours } of data) {
      if (node.data === ours) node.data = before;
    }
    for (const { element, name, before, ours } of attributes) {
      if (element.getAttribute(name) !== ours) continue;
      if (before === null) element.removeAttribute(name);
      else element.setAttribute(name, before);
    }
  }

  /// The name of the tab follows the title on the video's page.
  let tab = null;
  const inTab = (text) => text.replace(/\s+/g, " "); // As browsers do with names of tabs.
  function updateTab() {
    const now = [...document.querySelectorAll(WATCHED)].map((title) => changed.get(title)).find(Boolean);
    if (tab && tab !== now && document.title.includes(inTab(tab.better))) {
      document.title = document.title.replace(inTab(tab.better), () => tab.original);
    }
    tab = now;
    if (now && document.title.includes(inTab(now.original)) && !document.title.includes(inTab(now.better))) {
      document.title = document.title.replace(inTab(now.original), () => now.better);
    }
  }

  // MARK: - Asking

  let askTimer = 0;
  let asking = false;

  function askSoon() {
    if (!askTimer && !asking) askTimer = setTimeout(ask, 200);
  }

  /// Asks for what is near the screen by now, so that titles that only flew by are left out.
  async function ask() {
    askTimer = 0;
    const videoIDs = [...new Set([...near].map(videoOf))].filter((id) => id && !answers.has(id)).slice(0, MAX_VIDEOS);
    if (videoIDs.length === 0) return;
    asking = true;
    // Once for each video, whatever comes back.
    for (const id of videoIDs) answers.set(id, "");
    try {
      const answer = await api.runtime.sendMessage({ type: "GET_VIDEO_TITLES", videoIDs });
      for (const id of videoIDs) {
        const better = answer?.titles?.[id];
        if (typeof better === "string") answers.set(id, better.trim());
      }
    } catch {
      // Without an answer the original titles stay.
    }
    asking = false;
    near.forEach(update); // Also asks for the next ones.
    updateTab();
  }

  // MARK: - Watching

  const screen = new IntersectionObserver((entries) => {
    for (const { target: title, isIntersecting } of entries) {
      if (!isIntersecting) {
        near.delete(title);
        continue;
      }
      near.add(title);
      const outermost = title.closest("a") || title;
      if (observed.get(outermost) !== title) {
        observed.set(outermost, title);
        changes.observe(outermost, { childList: true, characterData: true, subtree: true, attributes: true, attributeFilter: ["href"] });
      }
      update(title);
    }
  }, { rootMargin: NEAR });

  /// Runs before the next picture is drawn, so nobody sees a title on the wrong video.
  const changes = new MutationObserver((records) => {
    const titles = new Set();
    for (const { target } of records) {
      let node = target;
      while (node && !observed.has(node)) node = node.parentNode;
      if (node) titles.add(observed.get(node));
    }
    titles.forEach(update);
  });

  let scanTimer = 0;

  function scan() {
    scanTimer = 0;
    for (const title of document.querySelectorAll(`${LISTED}, ${WATCHED}`)) {
      if (found.has(title)) continue;
      found.add(title);
      screen.observe(title);
    }
    // What tells the video may have changed after the title did: the address, or the picture of an item.
    near.forEach(update);
    document.querySelectorAll(WATCHED).forEach(update);
    updateTab();
  }

  new MutationObserver((records) => {
    // The player changes its clock and subtitles all the time.
    if (!scanTimer && records.some(({ target, addedNodes }) => addedNodes.length > 0 && !target.closest?.(".html5-video-player"))) {
      scanTimer = setTimeout(scan, 100);
    }
  }).observe(document, { childList: true, subtree: true });
  scan();
})();
