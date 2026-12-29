// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* "Website Not Working?": leaves out one part of Aspis after another on a website, until someone says that it works. Then only that
 * part stays off there. The last try is a pause. If that does not help either, Aspis is not the reason, and everything goes on again. */
"use strict";

/// By website: what was off before, and what is left to try, with the current try first. Safari closes the popup when someone
/// touches the page to see whether it works, so it is kept here.
const FIXES_KEY = "aspisFixes";
const EVERYTHING = "everything";

const storedFixes = async () => (await api.storage.session.get(FIXES_KEY))[FIXES_KEY] || {};

async function storeFix(website, fix) {
  const { [website]: _old, ...others } = await storedFixes();
  await api.storage.session.set({ [FIXES_KEY]: fix ? { ...others, [website]: fix } : others });
}

/// `off` is a list of parts, by their names in the app (`WebsitePart`).
const setPartsOff = (website, off, isPaused) =>
  changeInApp({ action: "setPartsOff", domain: website, parts: off.join(","), ...(isPaused !== undefined && { isPaused: String(isPaused) }) });

/// Leaves out the first part that is left, and nothing else but what was off before.
async function tryNext(website, fix) {
  const [step] = fix.left;
  const res = await setPartsOff(website, step === EVERYTHING ? fix.off : [...fix.off, step], step === EVERYTHING);
  if (res?.ok) await storeFix(website, fix);
  return { ...res, step };
}

async function endFix(website, { off }) {
  const res = await setPartsOff(website, off, false);
  if (res?.ok) await storeFix(website, null);
  return res;
}

const fixMessages = {
  async START_FIX(website) {
    const { ok, inUse = [], off = [] } = await sendNative({ action: "website", hostname: website }) || {};
    if (!ok) return { ok: false };
    return tryNext(website, { off, left: [...inUse.filter((part) => !off.includes(part)), EVERYTHING] });
  },

  /// Whether the website works with the current try.
  async ANSWER_FIX(website, { works }) {
    const fix = (await storedFixes())[website];
    if (!fix) return { ok: false };
    if (works) {
      await storeFix(website, null);
      return { ok: true, isFixed: true, found: fix.left[0] };
    }
    const left = fix.left.slice(1);
    return left.length > 0 ? tryNext(website, { ...fix, left }) : { ...await endFix(website, fix), isFixed: false };
  },

  async STOP_FIX(website) {
    const fix = (await storedFixes())[website];
    return fix ? endFix(website, fix) : { ok: true };
  }
};
