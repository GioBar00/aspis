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

/// Like `parseConstantValue`, but also any text, and JSON after `json:` or in `{ "value": … }`. For trusted lists only.
function parseTrustedValue(raw) {
  const known = parseConstantValue(raw);
  if (known !== INVALID) return known;
  try {
    if (raw.startsWith("json:")) return _jsonParse(raw.slice(5));
    if (raw.startsWith("{") && raw.endsWith("}")) return _jsonParse(raw).value;
  } catch {
    return INVALID;
  }
  return raw;
}

/// The getter and setter behind `owner[prop]`, its own or inherited ones such as `document.cookie` has. Undefined for a plain value.
function accessorOf(owner, prop) {
  for (let at = owner; isObjectLike(at); at = _getPrototypeOf(at)) {
    const found = _getOwnPropertyDescriptor(at, prop);
    if (found) return found.get || found.set ? found : undefined;
  }
  return undefined;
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
      // Another trap may watch this property already, such as the YouTube script's, or it is the browser's own, such as
      // `document.body` before there is one: it keeps working.
      const earlier = accessorOf(obj, prop);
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

/// Aborts the script that reads the last name of `chain` while `onRead` returns true, or writes it while `onWrite` does.
function installAbortTrap(chain, onRead, onWrite) {
  installErrorSilencer();
  watchChain(chain, (owner, prop) => {
    const native = accessorOf(owner, prop);
    let value = native ? undefined : owner[prop];
    try {
      _defineProperty(owner, prop, {
        configurable: true,
        get() {
          if (onRead()) abort();
          return native ? native.get?.call(this ?? owner) : value;
        },
        set(next) {
          if (onWrite()) abort();
          if (native) native.set?.call(this ?? owner, next);
          else value = next;
        }
      });
    } catch {}
  });
}
