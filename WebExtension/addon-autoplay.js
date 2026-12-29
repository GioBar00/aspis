// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Stop Autoplay: a video starts only when someone presses something. `background/page-addons.js` puts this into the page itself, because
 * `play()` belongs to the page. The page gets the answer a browser gives that forbids playing, so it shows its own play button.
 * Only videos: Safari decides about sounds. */
(() => {
  "use strict";

  /// Videos someone started, and where in the page: an advert or the film after it often plays in another video at the same place.
  const started = new WeakSet();
  const places = [];
  const stopped = new WeakSet();

  const placeOf = (video) => {
    const { left, top, width, height } = video.getBoundingClientRect();
    return { left: left + scrollX, top: top + scrollY, right: left + scrollX + width, bottom: top + scrollY + height };
  };
  const overlap = (a, b) => a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom;

  function remember(video) {
    started.add(video);
    stopped.delete(video);
    places.push(placeOf(video));
  }

  /// A video call has a stream and no file. It was joined, and must not stop.
  function mayPlay(video) {
    if (!(video instanceof HTMLVideoElement) || video.srcObject || started.has(video)) return true;
    if (!navigator.userActivation.isActive && !places.some((place) => overlap(place, placeOf(video)))) return false;
    remember(video);
    return true;
  }

  HTMLMediaElement.prototype.play = new Proxy(HTMLMediaElement.prototype.play, {
    apply(play, video, args) {
      if (mayPlay(video)) return Reflect.apply(play, video, args);
      stopped.add(video);
      return Promise.reject(new DOMException("The request is not allowed by the user agent or the platform in the current context.", "NotAllowedError"));
    }
  });

  function stop(video) {
    if (mayPlay(video)) return;
    video.pause();
    stopped.add(video);
  }

  /// One with `autoplay` starts without `play()`.
  document.addEventListener("play", ({ target }) => stop(target), true);
  for (const video of document.querySelectorAll("video")) if (!video.paused) stop(video);

  /// A video without buttons, such as a moving picture, could never be started otherwise. The page gets the press first. Not `click`,
  /// which Safari on iPhone and iPad does not send to a part of the page that listens to none.
  document.addEventListener("pointerup", ({ isTrusted, button, target, clientX, clientY }) => {
    if (!isTrusted || button !== 0 || target.closest?.("a, button, input, select, textarea, label, [role=button]")) return;
    const video = document.elementsFromPoint(clientX, clientY).find((element) => stopped.has(element));
    if (!video || video.controls) return;
    setTimeout(() => {
      if (!video.paused || !stopped.has(video)) return;
      remember(video);
      video.play().catch(() => {});
    }, 500);
  }, true);
})();
