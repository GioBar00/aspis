// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Google's IMA SDK, which video players use for ads: https://developers.google.com/interactive-media-ads/docs/sdks/html5/client-side/reference
 * Every ad is over as soon as it begins, so the player goes on with the video. A player that finds no SDK, or hears of an error, often stops.
 *
 * Parts follow the stand-in of Mozilla Firefox, as changed for uBlock Origin. That one is under the Mozilla Public License 2.0
 * (https://mozilla.org/MPL/2.0/): https://github.com/gorhill/uBlock/blob/master/src/web_accessible_resources/google-ima.js */

const ima = {};
const nothing = () => {};

/// An object with a method for each name, which gives back what stands here.
const answering = (answers) => Object.fromEntries(Object.entries(answers).map(([name, value]) => [name, () => value]));

class Target {
  #listeners = new Map();
  addEventListener(types, listener, options, scope) {
    for (const type of [types].flat()) {
      const listeners = this.#listeners.get(type) || new Map();
      listeners.set(listener, scope ?? this);
      this.#listeners.set(type, listeners);
    }
  }
  removeEventListener(types, listener) {
    for (const type of [types].flat()) this.#listeners.get(type)?.delete(listener);
  }
  tell(event) {
    for (const [listener, scope] of [...(this.#listeners.get(event.type) || [])]) {
      try {
        if (typeof listener === "function") listener.call(scope, event);
        else listener?.handleEvent?.(event);
      } catch (error) {
        console.error(error);
      }
    }
  }
  forget() { this.#listeners.clear(); }
}

const POD = answering({ getAdPosition: 1, getIsBumper: false, getMaxDuration: -1, getPodIndex: 0, getTimeOffset: 0, getTotalAds: 1 });
const AD = {
  ...answering({
    getAdId: "", getAdPodInfo: POD, getAdSystem: "", getAdvertiserName: "", getApiFramework: null, getCompanionAds: [], getContentType: "",
    getCreativeAdId: "", getCreativeId: "", getDealId: "", getDescription: "", getDuration: 0, getHeight: 0, getMediaUrl: null,
    getMinSuggestedDuration: -2, getSkipTimeOffset: -1, getSurveyUrl: null, getTitle: "", getTraffickingParameters: {},
    getTraffickingParametersString: "", getUiElements: [""], getUniversalAdIdRegistry: "unknown", getUniversalAdIdValue: "unknown",
    getUniversalAdIds: [], getVastMediaBitrate: 0, getVastMediaHeight: 0, getVastMediaWidth: 0, getWidth: 0, getWrapperAdIds: [],
    getWrapperAdSystems: [], getWrapperCreativeIds: [], isLinear: true, isSkippable: true, isUiDisabled: false
  })
};

class AdEvent {
  constructor(type, ad = AD, data = {}) {
    this.type = type;
    Object.assign(this, answering({ getAd: ad, getAdData: data }));
  }
  stopPropagation() {}
  preventDefault() {}
}
AdEvent.Type = {
  AD_BREAK_READY: "adBreakReady", AD_BUFFERING: "adBuffering", AD_CAN_PLAY: "adCanPlay", AD_METADATA: "adMetadata", AD_PROGRESS: "adProgress",
  ALL_ADS_COMPLETED: "allAdsCompleted", CLICK: "click", COMPLETE: "complete", CONTENT_PAUSE_REQUESTED: "contentPauseRequested",
  CONTENT_RESUME_REQUESTED: "contentResumeRequested", DURATION_CHANGE: "durationChange", EXPANDED_CHANGED: "expandedChanged",
  FIRST_QUARTILE: "firstQuartile", IMPRESSION: "impression", INTERACTION: "interaction", LINEAR_CHANGED: "linearChanged", LOADED: "loaded",
  LOG: "log", MIDPOINT: "midpoint", PAUSED: "pause", RESUMED: "resume", SKIPPABLE_STATE_CHANGED: "skippableStateChanged", SKIPPED: "skip",
  STARTED: "start", THIRD_QUARTILE: "thirdQuartile", USER_CLOSE: "userClose", VIDEO_CLICKED: "videoClicked",
  VIDEO_ICON_CLICKED: "videoIconClicked", VOLUME_CHANGED: "volumeChange", VOLUME_MUTED: "mute"
};
/// An ad from its beginning to its end.
const COURSE = [
  "LOADED", "CONTENT_PAUSE_REQUESTED", "IMPRESSION", "STARTED", "FIRST_QUARTILE", "MIDPOINT", "THIRD_QUARTILE", "COMPLETE",
  "CONTENT_RESUME_REQUESTED", "ALL_ADS_COMPLETED"
];

class AdError extends Error {
  #type; #code; #vastCode;
  constructor(type, code, vastCode, message, adsRequest, userRequestContext) {
    super(message);
    [this.#type, this.#code, this.#vastCode] = [type, code, vastCode];
    Object.assign(this, { adsRequest, userRequestContext });
  }
  getErrorCode() { return this.#code; }
  getInnerError() { return null; }
  getMessage() { return this.message; }
  getType() { return this.#type; }
  getVastErrorCode() { return this.#vastCode; }
  toString() { return `AdError ${this.#code}: ${this.message}`; }
}
AdError.ErrorCode = {
  ADS_REQUEST_NETWORK_ERROR: 1012, COMPANION_AD_LOADING_FAILED: 603, COMPANION_REQUIRED_ERROR: 602, FAILED_TO_REQUEST_ADS: 1005,
  INVALID_ADX_EXTENSION: 1105, INVALID_ARGUMENTS: 1101, NONLINEAR_DIMENSIONS_ERROR: 501, OVERLAY_AD_LOADING_FAILED: 502,
  OVERLAY_AD_PLAYING_FAILED: 500, STREAM_INITIALIZATION_FAILED: 1020, TRAFFICKING_ERROR: 200, UNKNOWN_AD_RESPONSE: 1010,
  UNKNOWN_ERROR: 900, UNSUPPORTED_LOCALE: 1011, VAST_ASSET_NOT_FOUND: 1007, VAST_EMPTY_RESPONSE: 1009,
  VAST_LINEAR_ASSET_MISMATCH: 403, VAST_LOAD_TIMEOUT: 301, VAST_MALFORMED_RESPONSE: 100, VAST_MEDIA_LOAD_TIMEOUT: 402,
  VAST_NONLINEAR_ASSET_MISMATCH: 503, VAST_NO_ADS_AFTER_WRAPPER: 303, VAST_SCHEMA_VALIDATION_ERROR: 101,
  VAST_TOO_MANY_REDIRECTS: 302, VAST_TRAFFICKING_ERROR: 200, VAST_UNEXPECTED_DURATION_ERROR: 202, VAST_UNEXPECTED_LINEARITY: 201,
  VAST_UNSUPPORTED_VERSION: 102, VAST_WRAPPER_ERROR: 300, VIDEO_PLAY_ERROR: 400, VPAID_ERROR: 901
};
AdError.Type = { AD_LOAD: "adLoadError", AD_PLAY: "adPlayError" };

class AdErrorEvent {
  type = "adError";
  #error; #context;
  constructor(error, context) { [this.#error, this.#context] = [error, context]; }
  getError() { return this.#error; }
  getUserRequestContext() { return this.#context; }
}
AdErrorEvent.Type = { AD_ERROR: "adError" };

class AdsManager extends Target {
  #volume = 1; #isOver = false;
  /// The events one after the other, as with a real ad: a player may end everything in one of them.
  start() {
    const next = (index) => {
      if (this.#isOver || index === COURSE.length) return;
      this.tell(new AdEvent(AdEvent.Type[COURSE[index]]));
      setTimeout(next, 0, index + 1);
    };
    setTimeout(next, 0, 0);
  }
  destroy() { this.#isOver = true; this.forget(); }
  getVolume() { return this.#volume; }
  setVolume(volume) { this.#volume = volume; }
  getCuePoints() { return [0]; }
  getRemainingTime() { return 0; }
  getAdSkippableState() { return false; }
  isCustomClickTrackingUsed() { return false; }
  isCustomPlaybackUsed() { return false; }
}
for (const name of ["clicked", "collapse", "discardAdBreak", "expand", "focus", "init", "pause", "resize", "resume", "skip", "stop", "updateAdsRenderingSettings"]) {
  AdsManager.prototype[name] = nothing;
}

class AdsManagerLoadedEvent {
  type = "adsManagerLoaded";
  #manager; #context;
  constructor(manager, context) { [this.#manager, this.#context] = [manager, context]; }
  getAdsManager() { return this.#manager; }
  getUserRequestContext() { return this.#context; }
}
AdsManagerLoadedEvent.Type = { ADS_MANAGER_LOADED: "adsManagerLoaded" };

class ImaSdkSettings {
  #values = {};
  static {
    const defaults = {
      AutoPlayAdBreaks: true, CompanionBackfill: "always", CookiesEnabled: true, DisableCustomPlaybackForIOS10Plus: false, DisableFlashAds: true,
      FeatureFlags: {}, Locale: "en", NumRedirects: 4, PlayerType: "", PlayerVersion: "", Ppid: "", SessionId: "",
      VpaidAllowed: false, VpaidMode: 1
    };
    for (const [name, value] of Object.entries(defaults)) {
      this.prototype[`get${name}`] = function () { return this.#values[name] ?? value; };
      this.prototype[`set${name}`] = function (newValue) { this.#values[name] = newValue; };
    }
    this.prototype.isAutoPlayAdBreaks = this.prototype.getAutoPlayAdBreaks;
    this.prototype.isCookiesEnabled = this.prototype.getCookiesEnabled;
    this.prototype.isVpaidAdapter = () => false;
  }
}
ImaSdkSettings.CompanionBackfillMode = { ALWAYS: "always", ON_MASTER_AD: "on_master_ad" };
ImaSdkSettings.VpaidMode = { DISABLED: 0, ENABLED: 1, INSECURE: 2 };

const settings = new ImaSdkSettings();

class AdsLoader extends Target {
  requestAds(request, context) {
    setTimeout(() => this.tell(new AdsManagerLoadedEvent(new AdsManager(), context ?? {})), 0);
  }
  contentComplete() {}
  destroy() { this.forget(); }
  getSettings() { return settings; }
  getVersion() { return ima.VERSION; }
}

class AdDisplayContainer {
  // Players look for what the SDK puts there.
  constructor(container) {
    try { container?.appendChild?.(document.createElement("div")); } catch {}
  }
  initialize() {}
  destroy() {}
}

class AdsRequest {
  setAdWillAutoPlay() {}
  setAdWillPlayMuted() {}
  setContinuousPlayback() {}
}

class AdsRenderingSettings {}
class CompanionAdSelectionSettings {}
CompanionAdSelectionSettings.CreativeType = { ALL: "All", FLASH: "Flash", IMAGE: "Image" };
CompanionAdSelectionSettings.ResourceType = { ALL: "All", HTML: "Html", IFRAME: "IFrame", STATIC: "Static" };
CompanionAdSelectionSettings.SizeCriteria = { IGNORE: "IgnoreSize", SELECT_EXACT_MATCH: "SelectExactMatch", SELECT_NEAR_MATCH: "SelectNearMatch", SELECT_FLUID: "SelectFluid" };

/// Streams with ads inside come from Google. Hearing of an error, a player plays the stream it has for this case.
class StreamManager extends Target {
  requestStream() {
    setTimeout(() => this.tell(Object.assign(new AdEvent("error", null), answering({ getStreamData: { errorMessage: "No stream" } }))), 0);
  }
  contentTimeForStreamTime(time) { return time; }
  streamTimeForContentTime(time) { return time; }
  previousCuePointForStreamTime() { return null; }
}
for (const name of ["focus", "loadStreamMetadata", "onTimedMetadata", "processMetadata", "replaceAdTagParameters", "reset", "setClickElement"]) {
  StreamManager.prototype[name] = nothing;
}
class StreamRequest {}
class StreamEvent extends AdEvent {}
StreamEvent.Type = {
  AD_BREAK_ENDED: "adBreakEnded", AD_BREAK_STARTED: "adBreakStarted", AD_PERIOD_ENDED: "adPeriodEnded", AD_PERIOD_STARTED: "adPeriodStarted",
  AD_PROGRESS: "adProgress", CLICK: "click", COMPLETE: "complete", CUEPOINTS_CHANGED: "cuepointsChanged", ERROR: "error",
  FIRST_QUARTILE: "firstQuartile", LOADED: "loaded", MIDPOINT: "midpoint", PAUSED: "paused", RESUMED: "resumed",
  SKIPPABLE_STATE_CHANGED: "skippableStateChanged", SKIPPED: "skip", STARTED: "started", STREAM_INITIALIZED: "streamInitialized",
  THIRD_QUARTILE: "thirdQuartile", VIDEO_CLICKED: "videoClicked"
};

Object.assign(ima, {
  AdDisplayContainer, AdError, AdErrorEvent, AdEvent, AdsLoader, AdsManager, AdsManagerLoadedEvent, AdsRenderingSettings, AdsRequest,
  CompanionAdSelectionSettings, ImaSdkSettings, settings,
  AdCuePoints: class { getCuePoints() { return []; } },
  AdPodInfo: class { constructor() { Object.assign(this, POD); } },
  Ad: class { constructor() { Object.assign(this, AD); } },
  CompanionAd: class { getAdSlotId() { return ""; } getContent() { return ""; } getContentType() { return ""; } getHeight() { return 1; } getWidth() { return 1; } },
  UniversalAdIdInfo: class { getAdIdRegistry() { return ""; } getAdIdValue() { return ""; } },
  OmidAccessMode: { DOMAIN: "domain", FULL: "full", LIMITED: "limited" },
  OmidVerificationVendor: { OTHER: 1, GOOGLE: 9 },
  UiElements: { AD_ATTRIBUTION: "adAttribution", COUNTDOWN: "countdown" },
  ViewMode: { FULLSCREEN: "fullscreen", NORMAL: "normal" },
  secureSignals: { clearAllCache: nothing },
  dai: { api: { StreamManager, StreamRequest, StreamEvent, LiveStreamRequest: StreamRequest, VODStreamRequest: StreamRequest, DaiSdkSettings: ImaSdkSettings, UiSettings: class { getLocale() { return "en"; } setLocale() {} } } },
  VERSION: "3.700.0"
});
(window.google ??= {}).ima = ima;
