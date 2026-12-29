// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Fixed Video Quality. YouTube's player remembers the last quality someone chose, and starts the next video in it, or in the best one below.
 * This writes the chosen one there before the player reads it. Whoever then chooses another in the player gets that, until the next page.
 */
(async () => {
  "use strict";

  const api = typeof browser !== "undefined" ? browser : chrome;
  const { aspisSettings } = await api.storage.local.get("aspisSettings");
  const quality = aspisSettings?.videoQuality;
  if (!aspisSettings?.fixesVideoQuality || !Number.isInteger(quality)) return;

  // YouTube forgets it after an hour, so little of it is left once the add-on is off.
  const now = Date.now();
  const choice = { data: JSON.stringify({ quality, previousQuality: quality }), creation: now, expiration: now + 60 * 60 * 1000 };
  try { localStorage.setItem("yt-player-quality", JSON.stringify(choice)); } catch {} // A frame may be refused its storage.
})();
