// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Holding back timers of the page. */

function matchDelayFilter(delayFilter, actualDelay) {
  if (delayFilter === undefined || delayFilter === "" || delayFilter === "*") return true;
  const normalized = String(delayFilter).trim();
  const actualNum = _Number(actualDelay) || 0;
  if (normalized.startsWith("!")) {
    const target = _Number(normalized.slice(1));
    return _Number.isFinite(target) ? actualNum !== target : true;
  }
  const target = _Number(normalized);
  if (_Number.isFinite(target)) {
    return actualNum === target;
  }
  return String(actualDelay ?? 0) === normalized;
}

function preventTimer(prop, args) {
  const needle = args[0] || "";
  const delayFilter = args[1] || "";
  return wrapApply(globalThis, prop, (target, thisArg, callArgs) => {
    if (matchDelayFilter(delayFilter, callArgs[1]) && matchNeedle(needle, callArgs[0])) {
      return 0;
    }
    return callNative(target, thisArg, callArgs);
  });
}
