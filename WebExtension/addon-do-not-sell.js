// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Do Not Sell My Data, for pages that ask with a script. `background/page-addons.js` puts this into the page itself. */
(() => {
  "use strict";
  if (navigator.globalPrivacyControl) return;
  Object.defineProperty(Navigator.prototype, "globalPrivacyControl", { get: () => true, enumerable: true, configurable: true });
})();
