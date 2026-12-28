// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* FuckAdBlock and BlockAdBlock, with which a page asks whether ads are blocked: never. */

class FuckAdBlock {
  setOption() { return this; }
  check() { return true; }
  clearEvent() {}
  emitEvent() { return this; }
  onDetected() { return this; }
  onNotDetected(then) { setTimeout(then, 0); return this; }
  on(isDetected, then) { return isDetected ? this : this.onNotDetected(then); }
}
window.FuckAdBlock = window.BlockAdBlock = FuckAdBlock;
window.fuckAdBlock = window.blockAdBlock = window.sniffAdBlock = new FuckAdBlock();
