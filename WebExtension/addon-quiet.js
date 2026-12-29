// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Quiet YouTube. Hides what leads from one video to the next, on the site for computers (`ytd-…`) and the one for phones (`ytm-…`). Only with
 * CSS: everything is still there, so a page that YouTube has changed shows a part again and nothing breaks.
 */
(async () => {
  "use strict";

  /// By the names of `YouTubePart` in the app. "Shorts" is written the same in all languages but Japanese.
  const PARTS = {
    shorts: [
      "ytd-reel-shelf-renderer", "ytm-reel-shelf-renderer", "ytd-rich-shelf-renderer[is-shorts]",
      ":is(grid-shelf-view-model, ytd-rich-section-renderer, ytm-rich-section-renderer):has(ytm-shorts-lockup-view-model)",
      ":is(ytd-video-renderer, ytd-grid-video-renderer, ytd-rich-item-renderer, yt-lockup-view-model, ytm-video-with-context-renderer, ytm-compact-video-renderer):has(a[href^='/shorts/'])",
      ":is(ytd-guide-entry-renderer, ytd-mini-guide-entry-renderer):has(a:is([title='Shorts'], [title='ショート'], [href^='/shorts/']))",
      "yt-tab-shape:is([tab-title='Shorts'], [tab-title='ショート'])", "ytm-pivot-bar-item-renderer:has(.pivot-shorts)"
    ],
    suggestions: [
      "ytd-watch-flexy #related", "ytm-watch .related-items-container", "ytm-watch [section-identifier='related-items']",
      ".videowall-endscreen", ".ytp-fullscreen-grid"
    ],
    comments: [
      "ytd-comments", "ytm-comments-entry-point-header-renderer", "yt-video-metadata-carousel-view-model:has(yt-comment-teaser-carousel-item-view-model)"
    ],
    home: ["ytd-browse[page-subtype='home'] ytd-rich-grid-renderer", "[tab-identifier='FEwhat_to_watch'] ytm-rich-grid-renderer"]
  };

  const api = typeof browser !== "undefined" ? browser : chrome;
  const { aspisSettings } = await api.storage.local.get("aspisSettings");
  if (!aspisSettings?.quietsYouTube) return;

  const style = document.createElement("style");
  // One rule for each, so that one Safari does not understand takes none of the others along.
  style.textContent = (aspisSettings.hiddenOnYouTube || []).flatMap((part) => PARTS[part] || [])
    .map((selector) => `${selector} { display: none !important; }`).join("\n");
  document.documentElement.append(style);
})();
