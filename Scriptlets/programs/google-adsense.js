// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Google AdSense: the page puts an object into `adsbygoogle` for each ad, and looks at the element afterwards. */

const waiting = Array.isArray(window.adsbygoogle) ? window.adsbygoogle : [];
const fill = () => {
  const place = document.querySelector("ins.adsbygoogle:not([data-adsbygoogle-status])");
  place?.setAttribute("data-adsbygoogle-status", "done");
  place?.setAttribute("data-ad-status", "unfilled");
};
window.adsbygoogle = { loaded: true, length: undefined, push: fill };
waiting.forEach(fill);
