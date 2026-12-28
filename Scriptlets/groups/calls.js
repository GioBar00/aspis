// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Calls of the page to any function: refuse some, or change what goes in and what comes out. For trusted lists only.
 * Swift refuses rules that would hand a function text to run as code. */

/// `repl:/pattern/replacement/`, or a value as for `trusted-set-constant`. Null if it is neither.
function argumentChange(raw) {
  if (raw.startsWith("repl:")) {
    const parts = /^\/((?:\\.|[^\\/])+)\/((?:\\.|[^\\/])*)\/([a-z]*)$/s.exec(raw.slice(5));
    if (!parts) return null;
    const pattern = new _RegExp(parts[1], parts[3]);
    const replacement = parts[2].replaceAll("\\/", "/");
    return (value) => typeof value === "string" ? value.replace(pattern, replacement) : value;
  }
  const value = parseTrustedValue(raw);
  return value === INVALID ? null : () => value;
}

/// The arguments a rule of trusted-suppress-native-method means, separated by `|`: text or a pattern, with or without quotes around it,
/// a value such as `null` or `5`, or JSON of which an object must have every part. An empty one fits anything.
function readSignature(text) {
  const parts = text.match(/\s*(?:"(?:\\.|[^"\\])*"|\/(?:\\.|\[(?:\\.|[^\]\\])*\]|[^/\\[])+\/[a-z]*|\{.*?\}(?=\s*(?:\||$))|\[.*?\](?=\s*(?:\||$))|[^|]*)\s*(?:\||$)/gs) ?? [];
  // The pattern above also finds the empty text at the end.
  if (parts.length > 1 && parts.at(-1) === "" && !parts.at(-2).endsWith("|")) parts.pop();
  return parts.map((part) => {
    const raw = part.replace(/\|$/, "").trim();
    if (raw === "") return () => true;
    if (raw === '""') return (value) => value === "";
    if (/^(?:true|false|null|-?\d+(?:\.\d+)?)$/.test(raw)) return (value) => value === _jsonParse(raw);
    if (raw === "undefined") return (value) => value === undefined;
    if (/^[{[]/.test(raw)) {
      const wanted = _jsonParse(raw);
      return (value) => hasParts(value, wanted);
    }
    const pattern = toRegex(/^".*"$/s.test(raw) ? raw.slice(1, -1) : raw);
    return (value) => testAnew(pattern, String(value));
  });
}

function hasParts(value, wanted) {
  if (_isArray(wanted)) return _isArray(value) && wanted.every((item) => value.some((candidate) => hasParts(candidate, item)));
  if (wanted && typeof wanted === "object") return isObjectLike(value) && _keys(wanted).every((key) => hasParts(value[key], wanted[key]));
  return typeof wanted === "string" ? typeof value === "string" && value.includes(wanted) : value === wanted;
}

/// What a refused call gives back. `new` must give an object.
function nothing(call) {
  return call.isNew ? {} : undefined;
}

define({
  // trusted-replace-argument(method, position or `this`, value), and `condition` for what must be there before
  "trusted-replace-argument"(args) {
    const change = argumentChange(args[2] ?? "");
    const { condition } = extraOptions(args, 3);
    const position = _Number(args[1] || "x");
    if (!change || (args[1] !== "this" && !_Number.isInteger(position))) return false;
    return wrapCalls(args[0], (call) => {
      if (args[1] === "this") {
        if (matchNeedle(condition, call.self)) call.self = change(call.self);
      } else {
        const index = position < 0 ? call.args.length + position : position;
        if (index >= 0 && matchNeedle(condition, call.args[index])) call.args[index] = change(call.args[index]);
      }
      return call.run();
    });
  },

  // trusted-replace-outbound-text(method, pattern, replacement), with `condition` and `encoding, base64`
  "trusted-replace-outbound-text"(args) {
    if (!args[1]) return false;
    const pattern = toRegex(args[1]);
    const { condition, encoding } = extraOptions(args, 3);
    let replacement = args[2] ?? "";
    if (replacement.startsWith("json:")) replacement = String(_jsonParse(replacement.slice(5)));
    return wrapCalls(args[0], (call) => {
      const result = call.run();
      if (typeof result !== "string") return result;
      try {
        const text = encoding === "base64" ? atob(result) : result;
        if (!matchNeedle(condition, text)) return result;
        const next = text.replace(pattern, replacement);
        return encoding === "base64" ? btoa(next) : next;
      } catch {
        return result;
      }
    });
  },

  // trusted-suppress-native-method(method, signature, `abort` or `prevent`, pattern for the calls that led there)
  "trusted-suppress-native-method"(args) {
    if (!args[1]) return false;
    const signature = readSignature(args[1]);
    const how = args[2] || "abort";
    if (how !== "abort" && how !== "prevent") return false;
    installErrorSilencer();
    return wrapCalls(args[0], (call) => {
      let fits = false;
      try {
        fits = signature.every((test, index) => test(call.args[index])) && (!args[3] || matchesStack(args[3]));
      } catch {}
      if (!fits) return call.run();
      if (how === "abort") abort();
      return nothing(call);
    });
  },

  // trusted-override-element-method(method, selector, `throw` or a value of set-constant)
  "trusted-override-element-method"(args) {
    const answer = args[2] ? parseConstantValue(args[2]) : undefined;
    if (answer === INVALID && args[2] !== "throw") return false;
    installErrorSilencer();
    return wrapCalls(args[0], (call) => {
      if (args[1] && !isMatch(call.self, args[1])) return call.run();
      if (args[2] === "throw") abort();
      return answer;
    });
  }
});
