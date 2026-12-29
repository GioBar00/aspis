// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Allow Copy and Paste, on websites that forbid it. Editors and other apps in the browser do their own copying and pasting, and must go on doing it:
 * so the website still gets every event, and this only fills in what it leaves out.
 */
(() => {
  "use strict";

  const TEXT = "p, h1, h2, h3, h4, h5, h6, li, dt, dd, td, th, blockquote, pre, code, figcaption, article, main";
  const INSIDE_TEXT = "span, a, b, i, em, strong, u, mark, small, q, cite, time, font";
  // What is pressed or dragged. Text that can be selected would be in the way there.
  const CONTROLS = "button, nav, menu, canvas, [draggable='true'], [contenteditable], [role='button'], [role='tab'], [role='menuitem'], [role='option'], [role='slider'], [role='toolbar']";

  // Unlike a <style>, this also works where the website's policy allows no styles of others.
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`
    body, :is(${TEXT}, :is(${TEXT}) :is(${INSIDE_TEXT})):not(:is(${CONTROLS}), :is(${CONTROLS}) *) { -webkit-user-select: text !important; }
    a, img { -webkit-touch-callout: default !important; }
  `);
  document.adoptedStyleSheets.push(sheet);

  /// The element an event is about, also inside a shadow tree. A selection begins at the text itself.
  function elementOf(event) {
    const [target] = event.composedPath();
    return target instanceof Element ? target : target?.parentElement;
  }

  function selectedText(element) {
    if (!(element instanceof HTMLInputElement || element instanceof HTMLTextAreaElement)) return String(getSelection());
    // Kinds of fields without a selection give null.
    return element.type === "password" ? "" : element.value.slice(element.selectionStart ?? 0, element.selectionEnd ?? 0);
  }

  // Safari takes what lies in the event only if the website stops it. So this is there if the website puts nothing of its own in its place.
  for (const type of ["copy", "cut"]) {
    addEventListener(type, (event) => {
      const text = selectedText(elementOf(event));
      if (text) event.clipboardData?.setData("text/plain", text);
    }, true);
  }

  const values = () => Array.from(document.querySelectorAll("input"), (field) => field.value).join("\n");

  // Websites that forbid pasting do so in fields for passwords, addresses and account numbers. Some take the text and spread it over several fields.
  addEventListener("paste", (event) => {
    const field = elementOf(event), text = event.clipboardData?.getData("text/plain"), before = values();
    if (!(field instanceof HTMLInputElement) || !text || field.readOnly || field.disabled) return;
    setTimeout(() => {
      if (event.defaultPrevented && values() === before && field.getRootNode().activeElement === field) document.execCommand("insertText", false, text.trim());
    }, 100);
  }, true);

  addEventListener("selectstart", (event) => {
    if (!elementOf(event)?.closest(CONTROLS)) event.stopImmediatePropagation();
  }, true);

  // ⌘C, ⌘X and ⌘V, which some websites stop before they become an event of their own.
  addEventListener("keydown", (event) => {
    if (!event.metaKey || event.altKey || event.ctrlKey || event.shiftKey) return;
    const element = elementOf(event), key = event.key.toLowerCase();
    const isWanted = key === "v" ? element instanceof HTMLInputElement : (key === "c" || key === "x") && selectedText(element) !== "";
    if (isWanted) event.stopImmediatePropagation();
  }, true);
})();
