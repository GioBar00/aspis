// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Do Not Sell My Data: sends the signal Global Privacy Control (`Sec-GPC: 1`) with every request, as a rule, so that Safari does it itself.
 * Pages can also ask for it with a script: `addon-do-not-sell.js`. */
"use strict";

/// `exempt` are the websites that neither send nor get the signal. Returns whether Safari has the rule.
async function signalNotToSell({ asksNotToSell }, exempt) {
  if (!api.declarativeNetRequest?.updateDynamicRules) return true;
  const exceptions = exempt.length > 0 ? { excludedInitiatorDomains: exempt, excludedRequestDomains: exempt } : {};
  try {
    await replaceRequestRules((id) => id === DO_NOT_SELL_RULE_ID, asksNotToSell ? [{
      id: DO_NOT_SELL_RULE_ID,
      priority: 3, // Above the rules that leave the links of a website alone: they would keep the signal back too.
      action: { type: "modifyHeaders", requestHeaders: [{ header: "Sec-GPC", operation: "set", value: "1" }] },
      condition: { urlFilter: "*", resourceTypes: ["main_frame", "sub_frame", "script", "stylesheet", "image", "font", "media", "xmlhttprequest", "ping", "websocket", "other"], ...exceptions }
    }] : []);
    return true;
  } catch (err) {
    console.warn("[Aspis] Safari refused the rule for Do Not Sell My Data:", err);
    return false;
  }
}
