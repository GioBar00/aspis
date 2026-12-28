/* The scriptlets, which run among the page's own scripts.
 * `scripts/build-page-scriptlets.sh` makes `WebExtension/page-scriptlets.js` from this file, `shared` and `groups`: a page
 * gets one function, but each group stands alone. Change the files in `Scriptlets`, never the result.
 *
 * Only the functions below can run. Filter lists supply a scriptlet
 * name and string arguments; no JavaScript text from a list is ever evaluated.
 *
 * The same `executeScriptlets` function reaches pages two ways:
 * - At `document_start`: the service worker registers this file together with a generated
 *   `snapshot/shard-*.js`, which holds the rules. The shard takes the function over from here.
 * - Later, for rules the snapshot does not cover (newer list rules, custom rules), through
 *   `scripting.executeScript({ world: "MAIN", injectImmediately: true, func: self.__aspisExecuteScriptlets })`.
 * So the function must stay self-contained: no references to anything outside its own body.
 * A group may use what is in `shared`, but nothing of another group.
 *
 * Wrapped natives are replaced with `Proxy` objects, as uBlock Origin does, so `toString()` still
 * reports native code. A determined page can still detect changes to the objects it inspects.
 *
 * Copyright (C) 2026 Giovanni Barbiero. GPL-3.0-or-later, with the additional terms in COPYRIGHT.md.
 * Contains functions ported from uBlock Origin (https://github.com/gorhill/uBlock) and changed for Aspis in 2026:
 * Copyright (C) 2019-present Raymond Hill and contributors, GPL-3.0-or-later. See NOTICE.txt.
 */
(() => {
  "use strict";

  function executeScriptlets(invocations) {
    "use strict";

    if (!Array.isArray(invocations) || invocations.length === 0) {
      return [];
    }

    // @shared

    // The names are those of `AuditedScriptlet` in Swift. A test compares them.
    const SCRIPTLETS = Object.create(null);
    const define = (scriptlets) => {
      for (const name of _keys(scriptlets)) SCRIPTLETS[name] = scriptlets[name];
    };

    // @groups

    const applied = [];
    for (const item of invocations) {
      if (!item || typeof item.name !== "string") continue;
      const fn = SCRIPTLETS[item.name];
      if (typeof fn !== "function") continue;
      const safeArgs = _isArray(item.args) ? item.args.map((a) => String(a ?? "")) : [];
      try {
        if (fn(safeArgs)) {
          applied.push({
            name: item.name,
            args: safeArgs.slice(0, 6).map((a) => a.slice(0, 120))
          });
        }
      } catch {}
    }
    return applied;
  }

  // Service worker export, used by `scripting.executeScript({ func })`. Pages never see it.
  if (typeof importScripts === "function") {
    self.__aspisExecuteScriptlets = executeScriptlets;
  }

  // At document_start: handed to the snapshot shard, which runs right after this file and removes it
  // before any script of the page runs.
  if (typeof document !== "undefined" && typeof importScripts === "undefined") {
    Object.defineProperty(globalThis, "__aspisExecuteScriptlets", { value: executeScriptlets, configurable: true });
  }

  // Headless JavaScriptCore unit-test export (never exposed on live web pages where `document` exists)
  if (typeof document === "undefined" && typeof importScripts === "undefined") {
    globalThis.__aspisTestScriptlets = {
      executeScriptlets,
      runScriptlet(name, args) {
        const res = executeScriptlets([{ name, args: Array.isArray(args) ? args : [] }]);
        return res.length > 0;
      }
    };
  }
})();
