// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Redirects of someone's own: another address instead of the ones that begin with `from`. The app has checked them (`OwnRedirect.swift`). */
"use strict";

/// `example.com/a?b` as `["example.com", "/a?b"]`.
const nameAndPath = (address) => [address.split(/[/?#]/, 1)[0], address.slice(address.search(/[/?#]|$/))];
const withoutWWW = (name) => name.replace(/^www\./, "");

/// Where `page` leads with this redirect, or null.
function destination(page, { from, to }) {
  const [name, path] = nameAndPath(from);
  const host = withoutWWW(page.hostname);
  const here = page.pathname + page.search + page.hash;
  const isAnyName = name.startsWith("*.");
  if (!(isAnyName ? host.endsWith(name.slice(1)) : host === name) || !here.startsWith(path)) return null;

  const start = isAnyName ? to.replace("*", () => host.slice(0, 1 - name.length)) : to;
  const [newName, newPath] = nameAndPath(start);
  // Already there, which happens if one address is the beginning of the other.
  if (host === withoutWWW(newName) && here.startsWith(newPath)) return null;
  let rest = here.slice(path.length);
  if (newPath.includes("?")) rest = rest.replace("?", "&");
  if (newPath.endsWith("/") && rest.startsWith("/")) rest = rest.slice(1);
  return new URL(`${page.protocol}//${start}${rest}`).href;
}

function redirectedAddress(page, redirects) {
  for (const redirect of redirects ?? []) {
    const address = destination(page, redirect);
    if (address) return address;
  }
  return null;
}
