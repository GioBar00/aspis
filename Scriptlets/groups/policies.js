// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* What a page may not do, for `$csp` rules. Each fails as it does in WebKit under such a policy. */

const refusal = () => new DOMException("The operation is insecure.", "SecurityError");

function forbidWorkers() {
  const refuse = () => { throw refusal(); };
  const names = ["Worker", "SharedWorker"].filter((name) => typeof globalThis[name] === "function");
  for (const name of names) wrapApply(globalThis, name, refuse, refuse);
  if (typeof ServiceWorkerContainer !== "undefined") {
    wrapApply(ServiceWorkerContainer.prototype, "register", () => _Promise.reject(refusal()));
  }
  return names.length > 0;
}

/// Also those of links and forms.
function forbidWindows() {
  if (typeof document === "undefined") return false;
  const opensWindow = (target) => Boolean(target) && !["_self", "_top", "_parent"].includes(target.toLowerCase());
  const stop = (event, element) => {
    if (opensWindow(element?.target)) event.preventDefault();
  };
  globalThis.addEventListener("click", (event) => stop(event, event.target?.closest?.("a[target], area[target]")), true);
  globalThis.addEventListener("submit", (event) => stop(event, event.target), true);
  return wrapApply(globalThis, "open", () => null);
}

define({
  // forbid(what): what `ContentPolicyRule` in Swift makes of `$csp`.
  forbid([what]) {
    switch (what) {
      case "workers": return forbidWorkers();
      case "windows": return forbidWindows();
      default: return false;
    }
  }
});
