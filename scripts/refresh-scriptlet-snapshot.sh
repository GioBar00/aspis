#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
# Refreshes the copy of the default lists' scriptlet rules that ships inside the Safari web extension
# (WebExtension/snapshot), and the scriptlets themselves (WebExtension/page-scriptlets.js), which come with the engine.
# Run it before each release and commit the result.
#
#   scripts/refresh-scriptlet-snapshot.sh                 download the default lists and rebuild
#   scripts/refresh-scriptlet-snapshot.sh --lists-dir DIR use DIR/<list id>.txt instead of downloading
#   scripts/refresh-scriptlet-snapshot.sh --render-only                 without the lists: the scriptlets, and the shard files from index.json,
#                                                         after raising the version of the engine
#
# The extension compares this copy with the rules the app compiles, so an outdated copy is never wrong,
# only slower: rules newer than the copy run after the page's first scripts instead of before them.
set -euo pipefail
cd "$(dirname "$0")/.."
swift run --quiet --package-path Packages/AspisCore aspis-scriptlet-snapshot \
  --resources WebExtension "$@"
