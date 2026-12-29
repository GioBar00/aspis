// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Apple's Video Controls. Once a video plays, it gets the browser's own buttons, and what the website lays over it goes. Until then the
 * website's own button starts it, because many load the film only then. `background/page-addons.js` puts this into the page itself: a website
 * must not notice the presses on the new buttons, or it would take each one for a press on the video and stop it again.
 */
(() => {
  "use strict";

  const PLAYER = "data-aspis-player", FILM = "data-aspis-film";
  // Kept: subtitles, adverts (they bring a video, a frame or, on YouTube, a button to skip them).
  const SUBTITLES = `[class*="caption" i], [class*="subtitle" i], .vjs-text-track-display`;
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`
    [${PLAYER}] > :not([${FILM}], video, iframe, :has(video, iframe), .video-ads, [data-aspis], ${SUBTITLES}) { display: none !important; }
    [${PLAYER}] > :is(${SUBTITLES}) { pointer-events: none !important; }
    video[${FILM}] { pointer-events: auto !important; }
  `);

  const changed = new WeakSet();

  /// A film with sound. Not a call, a preview in a list, or one without sound, until someone turns it on. An upright one belongs to a feed of
  /// short videos, whose buttons for the next one lie on it.
  function isFilm(video) {
    if (!(video instanceof HTMLVideoElement) || video.paused || video.muted || video.srcObject || video.closest("a")) return false;
    const { width, height } = video.getBoundingClientRect();
    return width >= 200 && height >= 110 && width >= height;
  }

  const parentOf = (element) => element.parentElement ?? element.getRootNode().host ?? null;

  /// Marks the way from the video up to the outermost part that is about as large, which is the website's player.
  function markPlayer(video) {
    const film = video.getBoundingClientRect();
    for (let part = video, parent = parentOf(part); parent && parent !== document.body; part = parent, parent = parentOf(part)) {
      const { width, height } = parent.getBoundingClientRect();
      if (width > film.width * 1.2 || height > film.height * 1.3) return;
      const root = part.getRootNode();
      if (!root.adoptedStyleSheets.includes(sheet)) root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
      part.setAttribute(FILM, "");
      parent.setAttribute(PLAYER, "");
    }
  }

  function change(video) {
    if (!isFilm(video)) return;
    markPlayer(video);
    video.setAttribute(FILM, "");
    video.controls = true;
    if (changed.has(video)) return;
    changed.add(video);
    keepPresses(video);
    new MutationObserver(() => { if (!video.controls) video.controls = true; }).observe(video, { attributeFilter: ["controls"] });
  }

  const listen = EventTarget.prototype.addEventListener;
  const PRESSES = ["click", "dblclick", "mousedown", "mouseup", "pointerdown", "pointerup", "touchstart", "touchend"];
  const kept = new WeakSet();

  /// Keeps presses on the video from the website. This has to listen before the website does.
  function keepPresses(video) {
    if (kept.has(video)) return;
    kept.add(video);
    for (const type of PRESSES) listen.call(video, type, (event) => { if (changed.has(video)) event.stopImmediatePropagation(); });
  }

  EventTarget.prototype.addEventListener = new Proxy(listen, {
    apply(add, target, args) {
      if (target instanceof HTMLVideoElement) keepPresses(target);
      return Reflect.apply(add, target, args);
    }
  });

  for (const type of ["playing", "volumechange"]) document.addEventListener(type, ({ target }) => change(target), true);
  for (const video of document.querySelectorAll("video")) change(video);
})();
