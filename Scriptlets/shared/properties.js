// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Watching and setting properties of the page, such as `app.ads.enabled`. */

// `set-constant` values, as in uBlock Origin. Free strings need `trusted-set-constant`.
function parseConstantValue(raw) {
  switch (raw) {
    case "undefined": return undefined;
    case "false": return false;
    case "true": return true;
    case "null": return null;
    case "": case "''": case "\"\"": case "emptyStr": return "";
    case "emptyObj": case "{}": return {};
    case "emptyArr": case "[]": return [];
    case "noopFunc": case "()=>{}": return function () {};
    case "trueFunc": return function () { return true; };
    case "falseFunc": return function () { return false; };
    case "throwFunc": return function () { throw new _Error(); };
    case "noopPromiseResolve": return function () { return _Promise.resolve(); };
    case "noopPromiseReject": return function () { return _Promise.reject(); };
    case "yes": case "no": return raw;
    default: {
      if (/^-?\d+$/.test(raw)) {
        const n = _Number(raw);
        if (_Math.abs(n) <= 0x7FFF) return n;
      }
      return INVALID;
    }
  }
}

function isObjectLike(value) {
  return Boolean(value) && (typeof value === "object" || typeof value === "function");
}

/// Calls `install(owner, prop)` for the last name of `chain`, and again whenever the page makes a missing object on the way.
function watchChain(chain, install) {
  const parts = chain.split(".").filter(Boolean);
  if (parts.length === 0) return;

  function walk(obj, idx) {
    if (!isObjectLike(obj)) return;
    const prop = parts[idx];
    if (idx === parts.length - 1) {
      install(obj, prop);
      return;
    }

    let current = obj[prop];
    if (isObjectLike(current)) {
      walk(current, idx + 1);
    } else {
      // Another trap may watch this property already, such as the YouTube script's: it keeps working.
      const earlier = _getOwnPropertyDescriptor(obj, prop);
      try {
        _defineProperty(obj, prop, {
          configurable: true,
          get() { return earlier?.get ? earlier.get.call(this) : current; },
          set(nextVal) {
            if (earlier?.set) earlier.set.call(this, nextVal);
            current = nextVal;
            // An earlier abort trap in the new object throws when it is read here. The page must not see that.
            try { walk(nextVal, idx + 1); } catch {}
          }
        });
      } catch {}
    }
  }

  walk(globalThis, 0);
}

function setConstantChain(chain, constantVal) {
  watchChain(chain, (owner, prop) => {
    try {
      _defineProperty(owner, prop, {
        configurable: true,
        get() { return constantVal; },
        set() {}
      });
    } catch {}
  });
}
