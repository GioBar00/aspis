// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Cookies and what a website stores. */

function readCookie(name) {
  for (const pair of String(document.cookie || "").split(";")) {
    const eq = pair.indexOf("=");
    const key = (eq >= 0 ? pair.slice(0, eq) : pair).trim();
    if (key === name) return eq >= 0 ? pair.slice(eq + 1).trim() : "";
  }
  return undefined;
}

// Shared by set-cookie and trusted-set-cookie, as uBlock Origin's `setCookieFn`: values with
// characters a cookie cannot hold are URI-encoded, and `domain` is honoured for trusted cookies only.
function writeCookie(trusted, name, value, expires, path, options) {
  if (typeof document === "undefined" || !name) return false;
  if (!trusted && /[^!#$%&'*+\-.0-9A-Z[\]^_`a-z|~]/.test(name)) name = encodeURIComponent(name);
  if (/[;\r\n=]/.test(name)) return false;
  if (/[^ -:<-[\]-~]/.test(value)) value = encodeURIComponent(value);
  let cookiePath = path;
  if (cookiePath === "") cookiePath = "/";
  else if (cookiePath === "none") cookiePath = "";
  if (cookiePath !== "" && cookiePath !== "/") return false;

  const before = readCookie(name);
  if (before !== undefined && options.dontOverwrite) return true;
  if (before === value && options.reload) return true;

  let cookie = `${name}=${value}`;
  if (expires) cookie += `; expires=${expires}`;
  if (cookiePath === "/") cookie += "; path=/";
  const host = typeof location !== "undefined" ? location.hostname : "";
  const secureContext = typeof location !== "undefined" && location.protocol === "https:";
  if (trusted) {
    let domain = options.domain ? String(options.domain) : "";
    if (/^\/.+\//.test(domain)) {
      try {
        const match = new _RegExp(domain.slice(1, -1)).exec(host);
        domain = match ? match[0] : "";
      } catch {
        domain = "";
      }
    }
    if (domain) cookie += `; domain=${domain}`;
    // uBlock Origin always adds Secure here; on an http page that makes the browser drop the
    // cookie, so Aspis adds it where it can be set.
    if (secureContext) cookie += "; Secure";
  } else if (/^__(Host|Secure)-/.test(name)) {
    cookie += "; Secure";
  }
  try {
    document.cookie = cookie;
  } catch {
    return false;
  }
  if (options.reload && before !== value && readCookie(name) === value) {
    try { location.reload(); } catch {}
  }
  return true;
}

const SAFE_COOKIE_VALUES = [
  "accept", "reject", "accepted", "rejected", "notaccepted", "allow", "disallow", "deny", "allowed",
  "denied", "approved", "disapproved", "checked", "unchecked", "dismiss", "dismissed", "enable",
  "disable", "enabled", "disabled", "essential", "nonessential", "forbidden", "forever", "hide",
  "hidden", "necessary", "required", "ok", "on", "off", "true", "t", "false", "f", "yes", "y", "no",
  "n", "all", "none", "functional", "granted", "done", "decline", "declined", "closed", "next",
  "mandatory", "disagree", "agree"
];

function isSafeValue(value) {
  const lower = value.toLowerCase();
  const unquoted = /^".+"$/.test(lower) ? lower.slice(1, -1) : lower;
  return SAFE_COOKIE_VALUES.includes(unquoted) || (/^-?\d+$/.test(unquoted) && _Math.abs(_Number(unquoted)) <= 0x7FFF);
}

function setSafeCookie(args, reload) {
  const name = String(args[0] ?? "");
  const value = String(args[1] ?? "");
  if (!name) return false;
  if (!isSafeValue(value)) return false;
  const options = extraOptions(args, 3);
  if (reload) options.reload = "1";
  return writeCookie(false, name, value, "", String(args[2] ?? ""), options);
}

/// Fills in uBlock Origin's keywords for the time, which may stand anywhere in a value.
function withCurrentTime(value, time, currentDate) {
  return value.split("$now$").join(String(time.getTime()))
    .split("$currentDate$").join(currentDate)
    .split("$currentISODate$").join(time.toISOString());
}

function setTrustedCookie(args, reload) {
  const name = String(args[0] ?? "");
  let value = String(args[1] ?? "");
  if (!name) return false;
  const time = new _Date();
  value = withCurrentTime(value, time, time.toUTCString());

  const offset = String(args[2] ?? "");
  let expires = "";
  if (offset !== "") {
    if (offset === "1day") time.setDate(time.getDate() + 1);
    else if (offset === "1year") time.setFullYear(time.getFullYear() + 1);
    else if (/^\d+$/.test(offset)) time.setSeconds(time.getSeconds() + _Number(offset));
    else return false;
    expires = time.toUTCString();
  }
  const options = extraOptions(args, 4);
  if (reload) options.reload = "1";
  return writeCookie(true, name, value, expires, String(args[3] ?? ""), options);
}

/// Removes the cookies whose name fits `pattern`, for this website and the ones above it.
function removeCookies(pattern) {
  try {
    const host = (typeof location !== "undefined" && location.hostname) ? location.hostname : "";
    const hostParts = host ? host.split(".") : [];
    const domainCandidates = [""];
    if (host) {
      domainCandidates.push(`; domain=${host}`, `; domain=.${host}`);
      for (let i = 1; i < hostParts.length - 1; i++) {
        const parent = hostParts.slice(i).join(".");
        domainCandidates.push(`; domain=.${parent}`, `; domain=${parent}`);
      }
    }
    const path = (typeof location !== "undefined" && location.pathname) ? location.pathname : "/";
    const paths = path !== "/" ? ["/", path] : ["/"];

    for (const pair of (document.cookie || "").split(";")) {
      const eq = pair.indexOf("=");
      const name = (eq >= 0 ? pair.slice(0, eq) : pair).trim();
      if (name && testAnew(pattern, name)) {
        for (const p of paths) {
          for (const d of domainCandidates) {
            document.cookie = `${name}=; expires=Thu, 01 Jan 1970 00:00:00 GMT; path=${p}${d}`;
          }
        }
      }
    }
    return true;
  } catch {
    return false;
  }
}

function setStorageItem(storageName, args) {
  const storage = globalThis[storageName];
  if (typeof storage === "undefined" || !args[0]) return false;
  try {
    if (args[1] === "$remove$") storage.removeItem(args[0]);
    else storage.setItem(args[0], args[1] ?? "");
    return true;
  } catch {
    return false;
  }
}

/// Only uBlock Origin's safe values, as for cookies, and a few that stand for nothing.
function setSafeStorageItem(storageName, args) {
  const value = args[1] ?? "";
  const isEmpty = ["", '""', "''", "null", "undefined", "{}", "[]", "$remove$"].includes(value);
  return (isEmpty || isSafeValue(value)) && setStorageItem(storageName, [args[0], value === "''" ? "" : value]);
}

function setTrustedStorageItem(storageName, args) {
  if (args.length < 2) return false;
  const time = new _Date();
  return setStorageItem(storageName, [args[0], withCurrentTime(args[1], time, time.toString())]);
}

define({
  // set-cookie(name, value, path): only uBlock Origin's safe values, a session cookie.
  "set-cookie"(args) {
    return setSafeCookie(args, false);
  },

  "set-cookie-reload"(args) {
    return setSafeCookie(args, true);
  },

  // trusted-set-cookie(name, value, offsetExpiresSec, path): trusted lists only (enforced when compiling).
  "trusted-set-cookie"(args) {
    return setTrustedCookie(args, false);
  },

  "trusted-set-cookie-reload"(args) {
    return setTrustedCookie(args, true);
  },

  // remove-cookie(pattern): at once and before the page is left. With `when`, instead half a second after these events.
  "remove-cookie"(args) {
    if (typeof document === "undefined") return false;
    const pattern = toRegex(args[0] || "", true);
    const { when } = extraOptions(args, 1);
    if (when === undefined) {
      globalThis.addEventListener?.("beforeunload", () => removeCookies(pattern));
      return removeCookies(pattern);
    }
    let isWaiting = false;
    const removeSoon = () => {
      if (isWaiting) return;
      isWaiting = true;
      _setTimeout(() => {
        isWaiting = false;
        removeCookies(pattern);
      }, 500);
    };
    for (const type of when.split(/\s+/).filter(Boolean)) document.addEventListener(type, removeSoon, { passive: true });
    return true;
  },

  "set-local-storage-item"(args) {
    return setSafeStorageItem("localStorage", args);
  },

  "set-session-storage-item"(args) {
    return setSafeStorageItem("sessionStorage", args);
  },

  // trusted-set-local-storage-item(key, value): any value, with the keywords for the time.
  "trusted-set-local-storage-item"(args) {
    return setTrustedStorageItem("localStorage", args);
  },

  "trusted-set-session-storage-item"(args) {
    return setTrustedStorageItem("sessionStorage", args);
  }
});
