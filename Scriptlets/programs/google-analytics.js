// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Google Analytics, Tag Manager and gtag.js: nothing is measured, but what a page wants to do after a measurement happens. */

/// The page can wait in several ways: https://developers.google.com/analytics/devguides/collection/analyticsjs
function goOn(fields) {
  for (const name of ["hitCallback", "eventCallback", "event_callback"]) {
    if (typeof fields?.[name] === "function") setTimeout(fields[name], 0);
  }
}

const makeTracker = (name) => ({ get: (field) => (field === "name" ? name : undefined), set() {}, send: (...values) => values.forEach(goOn) });
const trackers = [];
const queueName = typeof window.GoogleAnalyticsObject === "string" ? window.GoogleAnalyticsObject : "ga";
const before = window[queueName]?.q;
const ga = (...values) => {
  const [command] = values;
  if (typeof command === "function") return void setTimeout(command, 0, trackers[0] ?? makeTracker("t0"));
  if (command === "create") trackers.push(makeTracker(values.find((value) => value?.name)?.name ?? "t0"));
  values.forEach(goOn);
};
Object.assign(ga, {
  create: (...values) => { ga("create", ...values); return trackers.at(-1); }, getAll: () => [...trackers], loaded: true, remove() {},
  getByName: (name) => trackers.find((tracker) => tracker.get("name") === name) ?? null
});
window[queueName] = ga;
for (const values of before || []) ga(...values);

/// `gtag` and Tag Manager both pass everything on through `dataLayer`, as an object or as arguments.
const handle = (entry) => (entry && typeof entry === "object" && "length" in entry ? Array.from(entry).forEach(goOn) : goOn(entry));
const layer = Array.isArray(window.dataLayer) ? window.dataLayer : (window.dataLayer = []);
const push = layer.push;
layer.push = (...entries) => { const length = push.apply(layer, entries); entries.forEach(handle); return length; };
[...layer].forEach(handle);
// Hides the page until an experiment has begun, or for four seconds.
try { layer.hide?.end?.(); } catch {}
