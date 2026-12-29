// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Picture in Picture: the popup's button puts the video of a page into a small window above everything else, and back. Nothing runs
 * in a page before someone opens the popup. */
"use strict";

/// Runs in a page or frame. Without `moves`, it says how much its video matters and where that is. With it, the video moves.
async function pictureInFrame(moves) {
  const mode = "picture-in-picture";
  const videosIn = (root) => [...root.querySelectorAll("*")].flatMap((element) => [
    ...(element.localName === "video" ? [element] : []), ...(element.shadowRoot ? videosIn(element.shadowRoot) : [])
  ]);
  const weight = (video) => {
    if (video.webkitPresentationMode === mode) return Number.MAX_SAFE_INTEGER;
    const { width, height } = video.getBoundingClientRect();
    return width * height * (video.paused ? 1 : 100); // An advert that waits beside the film may be the larger one.
  };
  const [best] = videosIn(document)
    .filter((video) => video.webkitSupportsPresentationMode?.(mode)).map((video) => ({ video, weight: weight(video) }))
    .filter(({ weight }) => weight > 0).sort((a, b) => b.weight - a.weight);
  if (!best) return null;
  const { video } = best;
  const isOut = () => video.webkitPresentationMode === mode;
  if (!moves) return { weight: best.weight, isOut: isOut() };

  const wasOut = isOut();
  video.disablePictureInPicture = false; // Some websites forbid it. Whoever presses the button wants it.
  video.webkitSetPresentationMode(wasOut ? "inline" : mode);
  for (let wait = 0; wait < 20 && isOut() === wasOut; wait += 1) await new Promise((resolve) => setTimeout(resolve, 50));
  return { hasMoved: isOut() !== wasOut, isOut: isOut() };
}

const runPictureInFrame = (target, moves) => api.scripting.executeScript({ target, func: pictureInFrame, args: [moves] });

/// The frame with the video that matters most in a tab. `null` without a video that can move, or while the add-on is off.
async function pictureOf(tabId) {
  const { settings } = await loadCachedState();
  if (!settings.popsOutVideos || typeof tabId !== "number") return null;
  try {
    const frames = (await runPictureInFrame({ tabId, allFrames: true }, false)).filter(({ result }) => result?.weight > 0);
    const [best] = frames.sort((a, b) => b.result.weight - a.result.weight);
    return best ? { frameId: best.frameId ?? 0, isOut: best.result.isOut } : null;
  } catch {
    return null; // Safari's own pages, and websites the extension may not run on
  }
}

async function movePicture(tabId) {
  const picture = await pictureOf(tabId);
  if (!picture) return { ok: true, hasMoved: false };
  const [answer] = await runPictureInFrame({ tabId, frameIds: [picture.frameId] }, true);
  return { ok: true, hasMoved: Boolean(answer?.result?.hasMoved), isOut: Boolean(answer?.result?.isOut) };
}
