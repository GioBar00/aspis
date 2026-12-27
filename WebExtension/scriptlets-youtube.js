// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
// The player parameters (`KNOWN_MARKERS` and `builtInWays`) come from the uBlock filters, https://github.com/uBlockOrigin/uAssets:
// Copyright (C) the uBlock Origin contributors, GPL-3.0. See NOTICE.txt.

/* Takes the ads out of YouTube's answers, among the page's own scripts and before them.
 * Registered by the service worker with `scripting.registerContentScripts` for the YouTube domains
 * that are not paused, when scriptlets are on. It runs before YouTube's inline scripts set
 * `ytInitialPlayerResponse`, and strips ad fields from the player, watch, next and Shorts responses.
 *
 * Removing the ad is not enough: when YouTube reserves an ad slot, its video server also tells the player to
 * wait for most of the ad's length (a spinner of 4 to 20 seconds), and enforces it. So player requests ask for
 * playback without an ad slot, and a page that arrives with one makes the player ask again. How to ask comes from the
 * filter lists (`editedByRules`), so that a new way needs no new version of Aspis.
 *
 * YouTube also tests its own page for ad blockers, and stops the video for an account that fails. It parses samples
 * of ad data with `JSON.parse` and `Response.json()`, and fetches one from a `data:` URL whose request claims to be a
 * player request; all must come back whole. So only real responses of YouTube's own endpoints are edited, never what
 * passes through a general function. The message for the user is part of the signed player response: removing it is
 * noticed as well.
 */
(() => {
  "use strict";

  // The registration already limits this script to YouTube; this guards against a broader match.
  const host = String((typeof location !== "undefined" && location.hostname) || "").toLowerCase();
  const isYouTube = ["youtube.com", "youtube-nocookie.com", "youtubekids.com"]
    .some((d) => host === d || host.endsWith("." + d));
  if (!isYouTube) return;

  const _defineProperty = Object.defineProperty;
  const _getOwnPropertyDescriptor = Object.getOwnPropertyDescriptor;
  const _hasOwn = Object.prototype.hasOwnProperty;
  const _jsonParse = JSON.parse;
  const _jsonStringify = JSON.stringify;
  const _URL = URL;
  const _WeakMap = WeakMap;

  const AD_KEYS = ["adPlacements", "playerAds", "adSlots"];
  const _isArray = Array.isArray;
  // Player, watch-page, next and Shorts endpoints. `get_watch` answers with an array of parts.
  const AD_ENDPOINT = /^\/youtubei\/v1\/(?:player|get_watch|next|reel\/reel_watch_sequence|reel\/reel_item_watch)(?:\/|$)/;
  const PLAYER_ENDPOINT = /^\/youtubei\/v1\/player$/;

  // The path of a request to YouTube, or "" for any other. The address of a `Request` is read with the browser's own
  // getter, because the object itself may claim another one.
  const requestURL = typeof Request === "function" ? _getOwnPropertyDescriptor(Request.prototype, "url")?.get : undefined;
  function youTubePath(input) {
    try {
      let address = input;
      if (typeof input !== "string") {
        try { address = requestURL.call(input); } catch { address = String(input); }
      }
      const url = new _URL(address, location.href);
      return /^https?:$/.test(url.protocol) && /(?:^|\.)(?:youtube|youtube-nocookie|youtubekids)\.com$/.test(url.hostname) ? url.pathname : "";
    } catch {
      return "";
    }
  }

  function stripAds(obj) {
    if (!obj || typeof obj !== "object") return obj;
    if (_isArray(obj)) {
      for (const part of obj) stripAds(part);
      return obj;
    }
    for (const holder of [obj, obj.playerResponse, obj.response]) {
      if (!holder || typeof holder !== "object") continue;
      for (const k of AD_KEYS) {
        if (_hasOwn.call(holder, k)) delete holder[k];
      }
    }
    // Shorts: drop sequence entries marked as ads
    if (_isArray(obj.entries)) {
      for (let i = obj.entries.length - 1; i >= 0; i--) {
        if (obj.entries[i]?.command?.reelWatchEndpoint?.adClientParams?.isAd) obj.entries.splice(i, 1);
      }
    }
    return obj;
  }

  function trapResponseObject(propName) {
    let current = globalThis[propName];
    // A rule from the lists may watch this property already: it keeps working.
    const earlier = _getOwnPropertyDescriptor(globalThis, propName);
    if (current && typeof current === "object") {
      stripAds(current);
    }
    try {
      _defineProperty(globalThis, propName, {
        configurable: true,
        get() { return earlier?.get ? earlier.get.call(this) : current; },
        set(val) {
          const isObject = val && typeof val === "object";
          const reserved = isObject && propName === "ytInitialPlayerResponse" && (val.adPlacements || val.adSlots);
          if (isObject) stripAds(val);
          earlier?.set?.call(this, val);
          current = val;
          if (reserved && val.videoDetails?.videoId) loadAgain(val.videoDetails.videoId, startTime(val));
        }
      });
    } catch {}
  }

  // uBlock Origin knows several ways to ask for a video without an ad slot, and has a marker for each. Its lists hold
  // a `trusted-edit-inbound-object` rule per marker, which edits the player requests whose user agent contains it.
  // uBlock Origin writes the marker with a script from its lists. Aspis runs no code from a list, so this script does
  // it. A way can stop working at any time: YouTube then refuses the request, reserves an ad slot anyway, or holds the
  // video back. The video is asked for in the next way then, and after refusals in the end with an unchanged request.
  // Signed out in December 2026, "eafg" worked, "oaeb" still got ad slots and "channel" was refused, hence the order.
  const KNOWN_MARKERS = ["eafg", "oaeb", "channel"];
  let markers = KNOWN_MARKERS;
  const _Map = Map;
  const _Set = Set;
  /// The ways that failed, for each video.
  const failures = new _Map();
  /// The way that worked last. It is tried first for the next video.
  let working = null;
  /// The last request: its video, its way (none for an unchanged request), and whether another way is left.
  let asked = null;

  /// The service worker sends the markers of the current lists soon after the page starts. Those this version does not
  /// know come first, because uBlock Origin adds one when the others stop working.
  function takeMarkers(values) {
    const usable = values.filter((v) => typeof v === "string" && /^[A-Za-z0-9_-]{2,32}$/.test(v)).slice(0, 8);
    if (usable.length === 0) return;
    markers = [...usable.filter((m) => !KNOWN_MARKERS.includes(m)), ...KNOWN_MARKERS.filter((m) => usable.includes(m))];
  }

  /// `JSON.stringify` with the rules of the lists, wherever they are in the chain of wrappers, but without this script.
  let applyingRules = false;
  function stringifyWithRules(value) {
    applyingRules = true;
    try {
      return JSON.stringify(value);
    } finally {
      applyingRules = false;
    }
  }

  /// The request as the rules for `marker` want it, without the marker itself, or null when they do not change it.
  function editedByRules(body, marker) {
    const client = body.context?.client;
    const userAgent = client?.userAgent;
    if (typeof userAgent !== "string" || !userAgent.includes(")")) return null;
    // The rules also mark the referer, for uBlock Origin's own script. That alone does not ask for anything.
    const wish = (request) => stringifyWithRules({
      ...request,
      playbackContext: {
        ...request.playbackContext,
        contentPlaybackContext: { ...request.playbackContext?.contentPlaybackContext, referer: null }
      }
    });
    const unmarked = _jsonParse(stringifyWithRules(body));
    let edited;
    client.userAgent = userAgent.replace(")", `; ${marker})`);
    try {
      edited = _jsonParse(stringifyWithRules(body));
    } finally {
      client.userAgent = userAgent;
    }
    if (edited.context?.client) edited.context.client.userAgent = userAgent;
    return wish(edited) === wish(unmarked) ? null : edited;
  }

  /// The same ways as in the lists when this version was made, for pages that have no such rules (yet).
  function builtInWays(body) {
    const client = body.context?.client;
    const ways = [{ way: "eafg", request: { ...body, params: "eAFgAQ" } }];
    if (!body.context?.thirdParty) ways.push({ way: "oaeb", request: { ...body, params: "oAEBogYBLg" } });
    if (["WEB", "WEB_EMBEDDED_PLAYER"].includes(client?.clientName)) {
      const request = { ...body, context: { ...body.context, client: { ...client, clientScreen: "CHANNEL" } } };
      ways.push({ way: "channel", request });
    }
    return ways;
  }

  /// The request to send instead of `body`, or `body` itself.
  function askWithoutAdSlot(body) {
    if (_isArray(body?.aspisPlayerMarkers)) takeMarkers(body.aspisPlayerMarkers);
    if (!body?.playbackContext?.contentPlaybackContext || typeof body.videoId !== "string") return body;
    // Only for a video that is really played: previews and other lookups have parameters of their own.
    if (!body.attestationRequest && !body.context?.thirdParty) return body;
    if (location.pathname.startsWith("/shorts/")) return body;
    let ways = markers.map((way) => ({ way, request: editedByRules(body, way) })).filter(({ request }) => request);
    if (ways.length === 0) ways = builtInWays(body);
    const failed = failures.get(body.videoId);
    ways = ways.filter(({ way }) => !failed?.has(way));
    const next = ways.find(({ way }) => way === working) || ways[0];
    asked = { videoId: body.videoId, way: next?.way, isLast: ways.length <= 1 };
    return next?.request || body;
  }

  function tryNextWay({ videoId, way }, start) {
    if (!failures.has(videoId)) failures.set(videoId, new _Set());
    failures.get(videoId).add(way);
    if (working === way) working = null;
    setTimeout(() => loadAgain(videoId, start), 0);
  }

  /// Whether the last way worked, from YouTube's answer before its ads are removed.
  function judge(response) {
    if (!asked?.way) return;
    const answered = response?.videoDetails?.videoId;
    if (answered && answered !== asked.videoId) return;
    const status = response?.playabilityStatus?.status;
    // Only a slot makes the video wait. The rules of the lists may have renamed it before this script sees the answer.
    const hasAd = [response?.adSlots, response?.no_ads].some((list) => _isArray(list) && list.some((ad) => ad?.adSlotRenderer));
    // The unchanged request brings the ad slot back, so it is only for a refusal.
    if (status === "UNPLAYABLE" || status === "ERROR" || (hasAd && !asked.isLast)) {
      tryNextWay(asked, startTime(response));
    } else if (status === "OK" && !hasAd) {
      working = asked.way;
    }
  }

  // No start time for a live stream: 0 would be the oldest moment YouTube still has, not now.
  const startTime = (response) =>
    Number(response?.playerConfig?.playbackStartConfig?.startSeconds) || (response?.videoDetails?.isLive ? undefined : 0);

  // The page's own player response comes with the HTML, so the ad slot it reserved can only be given back by
  // loading the video again, before it starts. In a background tab this waits until the tab is shown.
  function loadAgain(videoId, start) {
    let attempts = 0;
    const timer = setInterval(() => {
      if (document.hidden) return;
      try {
        const player = document.getElementById("movie_player");
        const current = player?.getVideoData?.()?.video_id;
        if (current && player.loadVideoById) {
          clearInterval(timer);
          // Another video, or one that already plays, is left alone.
          if (current === videoId && !(player.getCurrentTime?.() > (start ?? Infinity) + 1)) {
            player.loadVideoById(videoId, start);
            setTimeout(() => moveOnIfStuck(player, videoId, start), 4000);
          }
        } else if (++attempts > 200) {
          clearInterval(timer);
        }
      } catch {
        clearInterval(timer);
      }
    }, 50);
  }

  // YouTube can answer "OK" and still hold the video back. When nothing of it has arrived after a while, the next
  // way is tried. The unchanged request is no better then, so it is not tried for this.
  function moveOnIfStuck(player, videoId, start) {
    try {
      if (document.hidden || !asked?.way || asked.isLast || asked.videoId !== videoId) return;
      if (player.getVideoData?.()?.video_id !== videoId) return;
      if (player.getPlayerStateObject?.()?.isBuffering !== true || player.getVideoLoadedFraction?.() !== 0) return;
      tryNextWay(asked, start);
    } catch {}
  }

  trapResponseObject("ytInitialPlayerResponse");
  trapResponseObject("playerResponse");

  // Natives are wrapped in Proxy objects so their toString() still reports native code.
  const _Proxy = Proxy;
  const _apply = Reflect.apply;

  // The player reports an "abnormality" when it suspects an ad blocker; the page then stops the video and shows a
  // warning instead. The page starts listening in a `then` callback, which is replaced by one that does nothing.
  const _toString = Function.prototype.toString;
  const _includes = String.prototype.includes;
  const ignore = () => {};
  Promise.prototype.then = new _Proxy(Promise.prototype.then, {
    apply(target, thisArg, args) {
      const callback = args[0];
      try {
        if (typeof callback === "function" && _apply(_includes, _apply(_toString, callback, []), ['"onAbnormalityDetected"'])) args[0] = ignore;
      } catch {}
      return _apply(target, thisArg, args);
    }
  });

  JSON.stringify = new _Proxy(JSON.stringify, {
    apply(target, thisArg, args) {
      if (!applyingRules) {
        try { args[0] = askWithoutAdSlot(args[0]); } catch {}
      }
      return _apply(target, thisArg, args);
    }
  });

  if (typeof globalThis.fetch === "function") {
    globalThis.fetch = new _Proxy(globalThis.fetch, {
      apply(target, thisArg, args) {
        return _apply(target, thisArg, args).then((response) => editPlayerResponse(args[0], response));
      }
    });
    const editPlayerResponse = async function (input, response) {
      const path = youTubePath(input);
      if (!AD_ENDPOINT.test(path)) return response;
      try {
        const text = await response.clone().text();
        const obj = _jsonParse(text);
        if (PLAYER_ENDPOINT.test(path)) judge(obj);
        stripAds(obj);
        const next = new Response(_jsonStringify(obj), {
          status: response.status,
          statusText: response.statusText,
          headers: response.headers
        });
        try {
          if (response.url) _defineProperty(next, "url", { value: response.url, configurable: true });
          if (response.type) _defineProperty(next, "type", { value: response.type, configurable: true });
        } catch {}
        return next;
      } catch {
        return response;
      }
    };
  }

  if (typeof XMLHttpRequest !== "undefined") {
    const paths = new _WeakMap();

    XMLHttpRequest.prototype.open = new _Proxy(XMLHttpRequest.prototype.open, {
      apply(target, thisArg, args) {
        paths.set(thisArg, youTubePath(String(args[1] ?? "")));
        return _apply(target, thisArg, args);
      }
    });

    for (const name of ["responseText", "response"]) {
      const native = _getOwnPropertyDescriptor(XMLHttpRequest.prototype, name)?.get;
      if (!native) continue;
      _defineProperty(XMLHttpRequest.prototype, name, {
        configurable: true,
        get() {
          const raw = native.call(this);
          if (!AD_ENDPOINT.test(paths.get(this) || "")) return raw;
          try {
            return typeof raw === "string" ? _jsonStringify(stripAds(_jsonParse(raw))) : stripAds(raw);
          } catch {
            return raw;
          }
        }
      });
    }
  }
})();
