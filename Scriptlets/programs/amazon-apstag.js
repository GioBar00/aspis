// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Amazon's bidding for ads (apstag): there are never any bids. */

const queue = window.apstag?._Q || [];
const apstag = {
  _Q: queue,
  fetchBids: (options, done) => { if (typeof done === "function") setTimeout(done, 0, []); return Promise.resolve([]); },
  debug() {}, init: (options, done) => { if (typeof done === "function") setTimeout(done, 0); }, setDisplayBids() {}, targetingKeys: () => [],
  punt() {}, rpa() {}, upa() {}, dpa() {}
};
window.apstag = apstag;
for (const [command, values] of queue.splice(0)) {
  if (command === "f") apstag.fetchBids(...values);
  if (command === "i") apstag.init(...values);
}
