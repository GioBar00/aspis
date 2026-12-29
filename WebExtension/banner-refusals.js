// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Finds the button of a cookie banner that says no. Many rules of the filter lists name the one that says yes, because it also makes the
 * banner go away. `banner-clicks.js` asks here first.
 */
(() => {
  "use strict";

  /// How far around the button of the rule to look, in steps up the page.
  const REACH = 7;
  const BUTTONS = "button, a, input[type=button], input[type=submit], [role=button]";

  /// The button for "no" of the programs many websites take their banner from, whatever the language.
  const KNOWN = [
    "#onetrust-reject-all-handler", ".ot-pc-refuse-all-handler", "#CybotCookiebotDialogBodyButtonDecline", "#didomi-notice-disagree-button",
    ".didomi-continue-without-agreeing", "[data-testid=uc-deny-all-button]", ".iubenda-cs-reject-btn", ".sp_choice_type_13", ".cmplz-deny",
    ".cky-btn-reject", "#cookie_action_close_header_reject", "#tarteaucitronAllDenied2", ".osano-cm-denyAll", ".cn-decline", "#cmpbntnotxt",
    ".cmptxt_btn_no", ".moove-gdpr-infobar-reject-btn", "#cookiescript_reject", "[data-cookiefirst-action=reject]", "#truste-consent-required",
    // YouTube's has no name. It is the one of the two that comes first.
    "ytd-button-renderer.ytd-consent-bump-v2-lightbox:has(+ ytd-button-renderer.ytd-consent-bump-v2-lightbox) button"
  ].join();

  /// What such a button says, in small letters and without punctuation.
  const REFUSALS = new Set([
    "reject all", "reject all cookies", "reject cookies", "reject optional cookies", "reject non-essential cookies", "reject additional cookies",
    "decline all", "decline all cookies", "decline cookies", "decline optional cookies", "deny all", "deny all cookies", "refuse all", "refuse all cookies",
    "refuse cookies", "only necessary", "only necessary cookies", "necessary only", "necessary cookies only", "use necessary cookies only",
    "accept only necessary cookies", "accept necessary cookies only", "only essential cookies", "essential only", "essential cookies only",
    "accept only essential cookies", "only required cookies", "strictly necessary cookies only", "continue without accepting", "continue without agreeing",
    "alle ablehnen", "alles ablehnen", "alle cookies ablehnen", "cookies ablehnen", "nur notwendige", "nur notwendige cookies", "nur erforderliche",
    "nur erforderliche cookies", "nur essenzielle cookies", "nur technisch notwendige cookies", "nur notwendige cookies akzeptieren",
    "nur notwendige akzeptieren", "nur erforderliche cookies akzeptieren", "weiter ohne einwilligung", "ohne einwilligung fortfahren",
    "tout refuser", "tous refuser", "refuser tout", "refuser tous les cookies", "refuser les cookies", "continuer sans accepter", "cookies nécessaires uniquement",
    "rifiuta tutto", "rifiuta tutti", "rifiuta tutti i cookie", "rifiuta i cookie", "rifiuta cookie", "continua senza accettare", "solo necessari",
    "solo i necessari", "solo cookie necessari", "accetta solo i necessari", "solo cookie tecnici",
    "rechazar todo", "rechazar todas", "rechazar todos", "rechazar todas las cookies", "rechazar cookies", "rechazar las cookies", "solo necesarias",
    "solo cookies necesarias", "continuar sin aceptar",
    "rejeitar tudo", "rejeitar todos", "rejeitar todas", "rejeitar todos os cookies", "rejeitar cookies", "recusar tudo", "recusar todos", "recusar cookies",
    "apenas necessários", "somente necessários", "continuar sem aceitar",
    "alles weigeren", "alle cookies weigeren", "cookies weigeren", "alles afwijzen", "alleen noodzakelijk", "alleen noodzakelijke cookies", "doorgaan zonder te accepteren",
    "avvisa alla", "avvisa alla cookies", "neka alla", "endast nödvändiga", "endast nödvändiga cookies", "acceptera endast nödvändiga cookies",
    "afvis alle", "afvis alle cookies", "kun nødvendige", "kun nødvendige cookies", "avvis alle", "avvis alle cookies", "bare nødvendige", "kun nødvendige informasjonskapsler",
    "hylkää kaikki", "vain välttämättömät", "vain välttämättömät evästeet", "hyväksy vain välttämättömät",
    "odrzuć wszystkie", "odrzuć wszystko", "odrzucam wszystkie", "tylko niezbędne", "akceptuj tylko niezbędne", "odmítnout vše", "odmítnout všechny", "zamítnout vše", "zamítnout všechny", "pouze nezbytné",
    "odmietnuť všetko", "odmietnuť všetky", "összes elutasítása", "az összes elutasítása", "respinge tot", "respinge toate", "respingeți toate", "refuz toate", "refuză tot", "zavrni vse", "odbij sve", "отхвърляне на всички", "отхвърли всички",
    "tümünü reddet", "απόρριψη όλων", "отклонить все", "відхилити всі", "すべて拒否", "すべて拒否する", "모두 거부", "全部拒绝", "全部拒絕"
  ]);
  /// These may belong to other questions, so the text around them has to be about cookies.
  const SHORT_REFUSALS = new Set([
    "reject", "decline", "deny", "refuse", "ablehnen", "verweigern", "refuser", "rifiuta", "rechazar", "rejeitar", "recusar", "weigeren", "afwijzen", "avvisa", "neka",
    "afvis", "avvis", "hylkää", "odrzuć", "odmítnout", "zamítnout", "refuz", "respinge", "odbij", "elutasítás", "reddet", "拒否", "拒否する", "거부", "拒绝"
  ]);
  const ABOUT_COOKIES = /cookie|kakor|informasjonskaps|eväste|küpsis|slapuk|sütik|çerez|クッキー|쿠키/i;
  /// Some newspapers put the price where others say no.
  const COSTS = /[€$£¥\d]|abo\b|abonn|subscri|abbon|suscri|assin|prenumer|premium|\b(pay|buy|kaufen|paga|pagar|payer)/i;

  const textOf = (button) => (button.innerText || button.value || button.ariaLabel || "").trim();
  const isShown = (element) => element.checkVisibility({ visibilityProperty: true, opacityProperty: true });

  function refuses(button, box) {
    const text = textOf(button);
    if (COSTS.test(text)) return false;
    if (button.matches(KNOWN)) return true;
    const words = text.toLowerCase().replace(/[.!’'"„“”«»→>×✕]/g, "").replace(/\s+/g, " ").trim();
    return REFUSALS.has(words) || (SHORT_REFUSALS.has(words) && ABOUT_COOKIES.test(box.textContent));
  }

  /// The button that says no in the same banner as `element`, or `null`. The nearest one counts, and only if it can be seen as well as
  /// `element`: a banner may keep it for a second page.
  function besides(element) {
    const shown = isShown(element);
    let box = element.parentNode;
    for (let step = 0; box && step < REACH; step += 1, box = box.parentNode) {
      if (box === document || box === document.documentElement || box === document.body) return null;
      const found = [...box.querySelectorAll(`${BUTTONS}, ${KNOWN}`)].filter((button) => refuses(button, box) && (!shown || isShown(button)));
      // The rule names one itself.
      if (found.some((button) => button.contains(element) || element.contains(button))) return null;
      if (found.length > 0) return found[0];
    }
    return null;
  }

  globalThis.AspisBannerRefusals = Object.freeze({ besides });
})();
