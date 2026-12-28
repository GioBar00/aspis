// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* FingerprintJS 2, which recognises a browser by its properties: a new random answer on every page. */

const answer = () => Array.from(crypto.getRandomValues(new Uint8Array(16)), (byte) => byte.toString(16).padStart(2, "0")).join("");
const last = (values) => values.findLast((value) => typeof value === "function");
class Fingerprint2 {
  get(...values) { setTimeout(() => last(values)?.(answer(), []), 0); }
  static get(...values) { setTimeout(() => last(values)?.([]), 0); }
  static getPromise() { return Promise.resolve([]); }
  static getV18(...values) { setTimeout(() => last(values)?.(answer(), []), 0); }
  static x64hash128() { return answer(); }
}
window.Fingerprint2 = Fingerprint2;
