// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Timers of the page: hold them back or make them run faster. */

function installBooster(prop, args) {
  const needle = args[0] || "";
  const delayArg = args[1] || "";
  let delay = delayArg === "*" ? -1 : parseInt(delayArg, 10);
  if (!_Number.isFinite(delay)) delay = 1000;
  let boost = parseFloat(args[2]);
  boost = _Number.isFinite(boost) ? _Math.min(_Math.max(boost, 0.001), 50) : 0.05;
  return wrapApply(globalThis, prop, (target, thisArg, callArgs) => {
    const [callback, ms] = callArgs;
    if ((delay === -1 || ms === delay) && matchNeedle(needle, callback)) {
      const boosted = Array.prototype.slice.call(callArgs);
      boosted[1] = ms * boost;
      return callNative(target, thisArg, boosted);
    }
    return callNative(target, thisArg, callArgs);
  });
}

define({
  "no-setTimeout-if"(args) {
    return preventTimer("setTimeout", args);
  },

  "no-setInterval-if"(args) {
    return preventTimer("setInterval", args);
  },

  "no-requestAnimationFrame-if"(args) {
    if (!args[0]) return false;
    return wrapApply(globalThis, "requestAnimationFrame", (target, thisArg, callArgs) =>
      callNative(target, thisArg, matchNeedle(args[0], callArgs[0]) ? [() => {}] : callArgs));
  },

  // uBlock Origin defaults: an omitted delay means 1000 ms, `*` any delay; the boost factor is
  // clamped to 0.001–50 and defaults to 0.05.
  "nano-setTimeout-booster"(args) {
    return installBooster("setTimeout", args);
  },

  "nano-setInterval-booster"(args) {
    return installBooster("setInterval", args);
  }
});
