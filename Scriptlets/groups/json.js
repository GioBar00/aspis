// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* JSON and other objects of the page: remove what is an ad from them. */

// Port of uBlock Origin's `objectFindOwnerFn`. Path segments:
// `*` or `{}` every own value, `[]` every array item, `[-]` / `{-}` remove the array items /
// object values in which the rest of the path exists.
function findOwner(root, path, prune) {
  let owner = root;
  let chain = path;
  for (;;) {
    if (typeof owner !== "object" || owner === null) return false;
    const pos = chain.indexOf(".");
    if (pos === -1) {
      if (!prune) return _hasOwn.call(owner, chain);
      let modified = false;
      if (chain === "*") {
        for (const key of _keys(owner)) {
          delete owner[key];
          modified = true;
        }
      } else if (_hasOwn.call(owner, chain)) {
        delete owner[chain];
        modified = true;
      }
      return modified;
    }
    const prop = chain.slice(0, pos);
    const next = chain.slice(pos + 1);
    let found = false;
    if (prop === "[-]" && _isArray(owner)) {
      let i = owner.length;
      while (i--) {
        if (!findOwner(owner[i], next, false)) continue;
        owner.splice(i, 1);
        found = true;
      }
      return found;
    }
    if (prop === "{-}" && owner instanceof Object) {
      for (const key of _keys(owner)) {
        if (!findOwner(owner[key], next, false)) continue;
        delete owner[key];
        found = true;
      }
      return found;
    }
    if ((prop === "[]" && _isArray(owner)) || ((prop === "{}" || prop === "*") && owner instanceof Object)) {
      for (const key of _keys(owner)) {
        if (findOwner(owner[key], next, prune)) found = true;
      }
      return found;
    }
    if (!_hasOwn.call(owner, prop)) return false;
    owner = owner[prop];
    chain = next;
  }
}

function pruneObjectByPaths(obj, pathsStr, needlePathsStr) {
  if (!obj || typeof obj !== "object") return obj;
  const paths = String(pathsStr || "").split(/ +/).filter(Boolean);
  if (paths.length === 0) return obj;
  const needles = String(needlePathsStr || "").split(/ +/).filter(Boolean);
  for (const needle of needles) {
    if (!findOwner(obj, needle, false)) return obj;
  }
  for (const path of paths) {
    findOwner(obj, path, true);
  }
  return obj;
}

// uBlock Origin's JSONPath, written from its documentation (wiki page "uBO-flavored JSONPath") and the rules in use.
// Returns `edit(value, isShared)`, or null for a query Aspis does not support. `edit` gives undefined when nothing
// matched; it edits a copy when `isShared`. Queries only choose properties and plain values: `=call(...)`, which
// names a function to call, is refused. `JSONPathSyntax` in Swift must accept the same queries.
function compileJSONPath(source, trusted) {
  const isRFC = source.startsWith("v2:");
  const text = isRFC ? source.slice(3) : source;
  let at = 0;
  const take = (rx) => {
    rx.lastIndex = at;
    const match = rx.exec(text);
    if (match) at = rx.lastIndex;
    return match;
  };
  const refuse = () => { throw new _Error("unsupported query"); };
  const need = (rx) => take(rx) || refuse();
  const STRING = /"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'/y;
  const REGEX = /\/((?:[^\/\\\[]|\\.|\[(?:[^\]\\]|\\.)*\])+)\/([imsu]*)/y;
  const string = (raw) => raw[0] === "\"" ? _jsonParse(raw) : raw.slice(1, -1).replace(/\\(.)/g, "$1");
  const pattern = (match) => new _RegExp(match[1], match[2]);

  // Selectors give the keys they choose in an object or array.
  const everyKey = (value) => _keys(value);
  const named = (names) => (value) => names.filter((n) => _hasOwn.call(value, n) && (!_isArray(value) || /^\d+$/.test(n)));
  const matching = (rx) => (value) => _isArray(value) ? [] : _keys(value).filter((key) => rx.test(key));
  const indexed = (index) => (value) => {
    const i = index < 0 && _isArray(value) ? value.length + index : index;
    return _isArray(value) && i >= 0 && i < value.length ? [String(i)] : [];
  };

  function readFilter() {
    const negated = Boolean(take(/!/y));
    // `[?@.a]` chooses children, as in RFC 9535. The older `[?.a]` tests the node itself.
    const ofChildren = Boolean(take(/@/y));
    if (!ofChildren && isRFC) refuse();
    const path = readSteps(true);
    if (!ofChildren && path.length === 0) refuse();
    let test = null;
    const operator = take(/==|!=|<=|>=|\^=|\$=|\*=|<|>/y)?.[0];
    if (operator) {
      if (operator === "!=" && !ofChildren) refuse();
      const raw = need(/"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|-?\d+(?:\.\d+)?|true|false|null/y)[0];
      const wanted = /^["']/.test(raw) ? string(raw) : _jsonParse(raw);
      const isText = typeof wanted === "string";
      test = {
        "==": (v) => v === wanted,
        "!=": (v) => v === wanted,
        "<": (v) => typeof v === typeof wanted && v < wanted,
        ">": (v) => typeof v === typeof wanted && v > wanted,
        "<=": (v) => typeof v === typeof wanted && v <= wanted,
        ">=": (v) => typeof v === typeof wanted && v >= wanted,
        "^=": (v) => isText && typeof v === "string" && v.startsWith(wanted),
        "$=": (v) => isText && typeof v === "string" && v.endsWith(wanted),
        "*=": (v) => isText && typeof v === "string" && v.includes(wanted)
      }[operator];
    } else if (take(/=/y)) {
      const rx = pattern(need(REGEX));
      test = (v) => typeof v === "string" && rx.test(v);
    }
    const expected = negated === (operator === "!=");
    const passes = (node) => select(node, path).some((n) => !test || test(n.owner[n.key])) === expected;
    return { passes, ofChildren };
  }

  function readSteps(insideFilter) {
    const steps = [];
    while (at < text.length) {
      const dots = take(/\.\.?/y)?.[0] || "";
      const deep = dots === "..";
      let match;
      if (take(/\[/y)) {
        if (!insideFilter && take(/\?/y)) {
          const filter = readFilter();
          if (dots && !(deep && filter.ofChildren)) refuse();
          steps.push({ deep, choose: filter.ofChildren ? everyKey : null, passes: filter.passes });
        } else if (take(/\*/y)) {
          steps.push({ deep, choose: everyKey });
        } else if ((match = take(/-?\d+/y))) {
          steps.push({ deep, choose: indexed(_Number(match[0])) });
        } else if ((match = take(REGEX))) {
          steps.push({ deep, choose: matching(pattern(match)) });
        } else {
          const names = [string(need(STRING)[0])];
          while (take(/,/y)) names.push(string(need(STRING)[0]));
          steps.push({ deep, choose: named(names) });
        }
        need(/\]/y);
      } else if (!dots) {
        break;
      } else if (take(/\*(?!=)/y)) {
        steps.push({ deep, choose: everyKey });
      } else if ((match = take(REGEX))) {
        steps.push({ deep, choose: matching(pattern(match)) });
      } else {
        steps.push({ deep, choose: named([need(/(?:[\p{L}\p{N}_-]|\$(?!=))+/uy)[0]]) });
      }
    }
    return steps;
  }

  // A node is a property of its owner, so that it can be removed or replaced.
  function children(node, choose) {
    const value = node.owner[node.key];
    if (!value || typeof value !== "object") return [];
    return choose(value).map((key) => ({ owner: value, key }));
  }

  function withDescendants(nodes) {
    const all = [];
    const seen = new Set();
    const visit = (node) => {
      const value = node.owner[node.key];
      if (!value || typeof value !== "object" || seen.has(value)) return;
      seen.add(value);
      all.push(node);
      for (const child of children(node, everyKey)) visit(child);
    };
    for (const node of nodes) visit(node);
    return all;
  }

  function select(start, steps) {
    let nodes = [start];
    for (const { deep, choose, passes } of steps) {
      if (deep) nodes = withDescendants(nodes);
      if (choose) nodes = nodes.flatMap((node) => children(node, choose));
      if (passes) nodes = nodes.filter(passes);
      if (nodes.length === 0) break;
    }
    return nodes;
  }

  // What happens to each chosen property: undefined removes it.
  function readChange() {
    const raw = text.slice(at);
    if (raw === "") return undefined;
    if (!trusted) refuse();
    if (raw.startsWith("+=")) {
      const added = raw.slice(2);
      const probe = _jsonParse(added);
      if (!probe || typeof probe !== "object" || _isArray(probe)) refuse();
      return (value) => value && typeof value === "object" && !_isArray(value)
        ? Object.assign(value, _jsonParse(added)) : value;
    }
    const replace = /^=repl\((\{.*\})\)$/s.exec(raw);
    if (replace) {
      const { pattern: plain, regex, replacement } = _jsonParse(replace[1]);
      if (typeof replacement !== "string" || (typeof plain === "string") === (typeof regex === "string")) refuse();
      const literal = /^\/(.+)\/([dgimsuvy]*)$/s.exec(regex ?? "");
      const find = regex === undefined ? plain : literal ? new _RegExp(literal[1], literal[2]) : new _RegExp(regex);
      return (value) => typeof value === "string" ? value.replace(find, replacement) : value;
    }
    if (!raw.startsWith("=")) refuse();
    _jsonParse(raw.slice(1));
    return () => _jsonParse(raw.slice(1));
  }

  let steps, change;
  try {
    take(/\$/y);
    steps = readSteps(false);
    change = readChange();
  } catch {
    return null;
  }
  // Without a change, a query must choose something inside the object: the object itself cannot be removed.
  if (!change && !steps.some((step) => step.choose)) return null;

  return (value, isShared) => {
    let root = { owner: { value }, key: "value" };
    if (select(root, steps).length === 0) return undefined;
    if (isShared) root = { owner: { value: _jsonParse(_jsonStringify(value)) }, key: "value" };
    const chosen = new Map();
    for (const { owner, key } of select(root, steps)) {
      if (!chosen.has(owner)) chosen.set(owner, new Set());
      chosen.get(owner).add(key);
    }
    for (const [owner, keys] of chosen) {
      // Last first, so that removing an array item does not move the ones still to come.
      const ordered = _isArray(owner) ? [...keys].sort((a, b) => b - a) : [...keys];
      for (const key of ordered) {
        if (change) owner[key] = change(owner[key]);
        else if (_isArray(owner)) owner.splice(_Number(key), 1);
        else delete owner[key];
      }
    }
    return root.owner.value;
  };
}

// Shared by the `json-edit-*` scriptlets: the edited answer, or the same one when the query matches nothing.
function editJSONAnswer(edit, raw) {
  if (typeof raw !== "string") return typeof raw === "object" ? edit(raw) ?? raw : raw;
  const next = edit(_jsonParse(raw));
  return next === undefined ? raw : _jsonStringify(next);
}

// The same for JSONL: one JSON text in each line.
function editJSONLines(edit, raw) {
  if (typeof raw !== "string") return raw;
  return raw.split("\n").map((line) => {
    try {
      return editJSONAnswer(edit, line);
    } catch {
      return line;
    }
  }).join("\n");
}

// Each scriptlet below has a trusted form, whose query may also write values.

// json-edit(query): what `JSON.parse` returns. With `matches`, only if that pattern fits the JSON text.
function jsonEdit(args, trusted) {
  const edit = compileJSONPath(args[0] || "", trusted);
  const { matches } = extraOptions(args, 1);
  return Boolean(edit) && wrapApply(JSON, "parse", (target, thisArg, callArgs) => {
    const parsed = callNative(target, thisArg, callArgs);
    try {
      return matchNeedle(matches, callArgs[0]) ? edited(edit, parsed) : parsed;
    } catch {
      return parsed;
    }
  });
}

function edited(edit, value, isShared) {
  if (!value || typeof value !== "object") return value;
  const next = edit(value, isShared);
  return next === undefined ? value : next;
}

// json-edit-xhr-response(query, propsToMatch), and with `editJSONLines` jsonl-edit-xhr-response
function jsonEditXHRResponse(args, trusted, editText = editJSONAnswer) {
  const edit = compileJSONPath(args[0] || "", trusted);
  return Boolean(edit) && editXHRResponses(extraPropsToMatch(args, 1), (raw) => editText(edit, raw));
}

// json-edit-fetch-response(query, propsToMatch), and with `editJSONLines` jsonl-edit-fetch-response
function jsonEditFetchResponse(args, trusted, editText = editJSONAnswer) {
  const edit = compileJSONPath(args[0] || "", trusted);
  return Boolean(edit) && editFetchResponses(extraPropsToMatch(args, 1), (text, response) => {
    const next = editText(edit, text);
    return next === text ? response : cloneResponsePreservingMetadata(next, response);
  });
}

// json-edit-fetch-request(query, propsToMatch): the text the page sends.
function jsonEditFetchRequest(args, trusted) {
  const edit = compileJSONPath(args[0] || "", trusted);
  const props = extraPropsToMatch(args, 1);
  return Boolean(edit) && wrapApply(globalThis, "fetch", (target, thisArg, callArgs) => {
    try {
      const init = callArgs[1];
      if (typeof init?.body === "string" && matchProps(props, fetchDetails(callArgs))) {
        callArgs[1] = { ...init, body: editJSONAnswer(edit, init.body) };
      }
    } catch {}
    return callNative(target, thisArg, callArgs);
  });
}

// json-edit-xhr-request(query, propsToMatch)
function jsonEditXHRRequest(args, trusted) {
  const edit = compileJSONPath(args[0] || "", trusted);
  const props = extraPropsToMatch(args, 1);
  if (!edit || typeof XMLHttpRequest === "undefined") return false;
  const requests = rememberXHR();
  return wrapApply(XMLHttpRequest.prototype, "send", (target, thisArg, callArgs) => {
    try {
      const request = requests.get(thisArg);
      if (typeof callArgs[0] === "string" && request && matchProps(props, request)) callArgs[0] = editJSONAnswer(edit, callArgs[0]);
    } catch {}
    return callNative(target, thisArg, callArgs);
  });
}

// edit-inbound-object(method, argument position, query)
function editInboundObject(args, trusted) {
  const position = _Number(args[1] || "x");
  const edit = compileJSONPath(args[2] || "", trusted);
  if (!edit || !_Number.isInteger(position)) return false;
  return wrapCalls(args[0], (call) => {
    try {
      const index = position < 0 ? call.args.length + position : position;
      // A copy, because the page keeps using its own object.
      if (index in call.args) call.args[index] = edited(edit, call.args[index], true);
    } catch {}
    return call.run();
  });
}

// edit-outbound-object(method, query)
function editOutboundObject(args, trusted) {
  const edit = compileJSONPath(args[1] || "", trusted);
  return Boolean(edit) && wrapCalls(args[0], (call) => {
    const result = call.run();
    try {
      return edited(edit, result);
    } catch {
      return result;
    }
  });
}

// edit-this-object(method, query)
function editThisObject(args, trusted) {
  const edit = compileJSONPath(args[1] || "", trusted);
  return Boolean(edit) && wrapCalls(args[0], (call) => {
    try { edited(edit, call.self); } catch {}
    return call.run();
  });
}

// edit-object-on-setter(property, query): each object the page puts there.
function editObjectOnSetter(args, trusted) {
  const edit = compileJSONPath(args[1] || "", trusted);
  if (!args[0] || !edit) return false;
  const clean = (value) => {
    try {
      return edited(edit, value);
    } catch {
      return value;
    }
  };
  watchChain(args[0], (owner, prop) => {
    const native = accessorOf(owner, prop);
    let value = native ? undefined : clean(owner[prop]);
    try {
      _defineProperty(owner, prop, {
        configurable: true,
        get() { return native ? native.get?.call(this ?? owner) : value; },
        set(next) {
          if (native) native.set?.call(this ?? owner, clean(next));
          else value = clean(next);
        }
      });
    } catch {}
  });
  return true;
}

define({
  "json-prune"(args) {
    let paths = args[0] || "";
    // YouTube parses samples of ad data to find ad blockers, so its ad fields must survive `JSON.parse`.
    // scriptlets-youtube.js removes them from the real responses instead.
    if (/(?:^|\.)(?:youtube|youtube-nocookie|youtubekids)\.com$/.test(String(location.hostname || "").toLowerCase())) {
      paths = paths.split(/ +/).filter((path) => !/(?:^|\.)(?:adPlacements|playerAds|adSlots|isAd|important|legacyImportant)$/.test(path)).join(" ");
    }
    const needlePaths = args[1] || "";
    if (!paths) return false;
    return wrapApply(JSON, "parse", (target, thisArg, callArgs) => {
      const parsed = callNative(target, thisArg, callArgs);
      try {
        return pruneObjectByPaths(parsed, paths, needlePaths);
      } catch {
        return parsed;
      }
    });
  },

  "json-prune-fetch-response"(args) {
    const paths = args[0] || "";
    const needlePaths = args[1] || "";
    if (!paths) return false;
    return editFetchResponses(extraPropsToMatch(args, 2), (text, response) =>
      cloneResponsePreservingMetadata(_jsonStringify(pruneObjectByPaths(_jsonParse(text), paths, needlePaths)), response));
  },

  "json-prune-xhr-response"(args) {
    const paths = args[0] || "";
    const needlePaths = args[1] || "";
    if (!paths) return false;
    return editXHRResponses(extraPropsToMatch(args, 2), (raw) => typeof raw === "string"
      ? _jsonStringify(pruneObjectByPaths(_jsonParse(raw), paths, needlePaths))
      : pruneObjectByPaths(raw, paths, needlePaths));
  }
});

const EDITS = {
  "json-edit": jsonEdit,
  "json-edit-xhr-response": jsonEditXHRResponse,
  "json-edit-xhr-request": jsonEditXHRRequest,
  "json-edit-fetch-response": jsonEditFetchResponse,
  "json-edit-fetch-request": jsonEditFetchRequest,
  "jsonl-edit-xhr-response": (args, trusted) => jsonEditXHRResponse(args, trusted, editJSONLines),
  "jsonl-edit-fetch-response": (args, trusted) => jsonEditFetchResponse(args, trusted, editJSONLines),
  "edit-inbound-object": editInboundObject,
  "edit-outbound-object": editOutboundObject,
  "edit-this-object": editThisObject,
  "edit-object-on-setter": editObjectOnSetter
};
for (const name of _keys(EDITS)) {
  define({
    [name]: (args) => EDITS[name](args, false),
    ["trusted-" + name]: (args) => EDITS[name](args, true)
  });
}
