// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/* Playlists of videos: remove the parts that are advertisements. */

/// Edits every text the page loads from an address that fits `address`, with `edit(text)`.
function editTexts(address, edit) {
  const props = address ? new Map([["url", address]]) : null;
  const viaFetch = editFetchResponses(props, (text, response) => {
    const edited = edit(text);
    return edited === text ? response : cloneResponsePreservingMetadata(edited, response);
  });
  const viaXHR = editXHRResponses(props, (raw) => {
    if (typeof raw === "string") return edit(raw);
    if (!(raw instanceof ArrayBuffer)) return raw;
    const text = new TextDecoder().decode(raw);
    const edited = edit(text);
    return edited === text ? raw : new TextEncoder().encode(edited).buffer;
  });
  return viaFetch || viaXHR;
}

// m3u-prune(pattern, address). A pattern with the flag `m` is looked for in the whole playlist, and what it finds is removed if it is
// whole lines. Any other one is compared with the address of each piece of the video.
function prunePlaylist(text, pattern) {
  if (!text.trimStart().startsWith("#EXTM3U")) return text;
  if (pattern.multiline) {
    return text.replace(pattern, (found, ...rest) => {
      const start = rest.find((value) => typeof value === "number");
      const end = start + found.length;
      const isWhole = (start === 0 || text[start - 1] === "\n") && (found.endsWith("\n") || end === text.length || /[\r\n]/.test(text[end]));
      return isWhole ? "" : found;
    });
  }
  const kept = [];
  let hasRemoved = false;
  for (const line of text.split("\n")) {
    const isAddress = line.trim() !== "" && !line.startsWith("#");
    if (isAddress && testAnew(pattern, line)) {
      const start = kept.findLastIndex((earlier) => earlier.startsWith("#EXTINF"));
      if (start >= 0 && kept.slice(start).every((earlier) => earlier.startsWith("#"))) kept.length = start;
      hasRemoved = true;
      continue;
    }
    // The mark of the change back from the advertisement.
    if (hasRemoved && line.startsWith("#EXT-X-DISCONTINUITY") && !line.startsWith("#EXT-X-DISCONTINUITY-")) {
      hasRemoved = false;
      continue;
    }
    if (isAddress) hasRemoved = false;
    kept.push(line);
  }
  return kept.join("\n");
}

/// The elements or attributes of an XML document that a selector or `xpath(…)` finds.
function selectNodes(xml, selector) {
  const xpath = /^xpath\((.+)\)$/s.exec(selector);
  if (!xpath) return [...xml.querySelectorAll(selector)];
  const found = xml.evaluate(xpath[1], xml, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE);
  return Array.from({ length: found.snapshotLength }, (_, index) => found.snapshotItem(index));
}

// xml-prune(selector, selector that must find something, address)
function pruneXML(text, selector, condition) {
  if (!text.trimStart().startsWith("<")) return text;
  const xml = new DOMParser().parseFromString(text, "text/xml");
  if (xml.querySelector("parsererror") || (condition && selectNodes(xml, condition).length === 0)) return text;
  const nodes = selectNodes(xml, selector);
  if (nodes.length === 0) return text;
  for (const node of nodes) {
    if (node.nodeType === 2) node.ownerElement?.removeAttributeNode(node);
    else node.remove();
  }
  return new XMLSerializer().serializeToString(xml);
}

define({
  "m3u-prune"(args) {
    if (!args[0]) return false;
    const pattern = toRegex(args[0]);
    return editTexts(args[1], (text) => prunePlaylist(text, pattern));
  },

  "xml-prune"(args) {
    if (!args[0]) return false;
    return editTexts(args[2], (text) => pruneXML(text, args[0], args[1]));
  }
});
