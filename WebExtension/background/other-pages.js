// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* The add-ons that open another page of the same website: Google's tab with nothing but links, and Reddit's old design. */
"use strict";

/// Pages Reddit has no old design for. It sends those back to the new one.
const ONLY_NEW_REDDIT = /^\/(account|answers|appeals?|login|mail|media|mod|notifications|password|poll|register|settings|topics|r\/[^/]+\/s|u(ser)?\/[^/]+\/s)(\/|$)|^\/message\/compose/;

/// `addressFor` gets the address of a page on these websites, and answers with the other one or null.
const OTHER_PAGES = [
  {
    setting: "searchesWithoutAI",
    domains: ["www.google.*"],
    /// Google's other tabs name themselves with `udm` or `tbm`, and someone who presses "All" (`source=lnms`) wants to see all.
    addressFor(page) {
      const asked = page.searchParams;
      if (page.pathname !== "/search" || !asked.get("q") || asked.has("udm") || asked.has("tbm") || asked.get("source") === "lnms") return null;
      page.search += "&udm=14";
      return page.href;
    }
  },
  {
    setting: "opensOldReddit",
    domains: ["reddit.com"],
    addressFor(page) {
      if (!/^((www|new|np|sh)\.)?reddit\.com$/.test(page.hostname) || ONLY_NEW_REDDIT.test(page.pathname)) return null;
      page.hostname = "old.reddit.com";
      page.pathname = page.pathname.replace(/^\/gallery\//, "/comments/");
      return page.href;
    }
  }
];

async function otherAddress(address) {
  const { settings, allowlist } = await loadCachedState();
  const host = extractHostnameFromURL(address);
  const website = OTHER_PAGES.find(({ setting, domains }) => settings[setting] && isExcluded(host, domains));
  return website && !isDomainInList(host, allowlist) ? website.addressFor(new URL(address)) : null;
}

/// `open` is `openInTab` or `replacePage`.
const openOtherPage = (details, open) => leavePage(details, otherAddress, open);
