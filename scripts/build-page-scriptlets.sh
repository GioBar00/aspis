#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
# Puts the scriptlets together: `Scriptlets/page-scriptlets.js` with `shared` and `groups` in the places marked in it.
#
#   scripts/build-page-scriptlets.sh                  write WebExtension/page-scriptlets.js
#   scripts/build-page-scriptlets.sh --print [GROUP]  print it instead, with all groups or only one
#
# Each group is in a block of its own, so two groups can use the same name for a function and none can use another's.
set -euo pipefail
cd "$(dirname "$0")/../Scriptlets"

# Without the three lines about the licence: the result has its own.
content() { sed -e '/^\/\/ SPDX-/d' -e '/^\/\/ Part of Aspis\. /d' "$1"; }

shared() {
  content shared/basics.js # First: the others need what it takes from the browser.
  for file in shared/*.js; do
    if [ "$file" != shared/basics.js ]; then content "$file"; fi
  done
}

groups() {
  for file in groups/${1:-*}.js; do
    echo "{"
    content "$file" | expand
    echo "}"
  done
}

# What takes the place of a blocked program, as functions with the name of the file.
programs() {
  for file in programs/*.js; do
    echo "\"$(basename "$file" .js)\"() {"
    content "$file"
    echo "},"
  done
}

# Puts the parts in the places marked in the input.
expand() {
  while IFS= read -r line; do
    case "$line" in
      *"// @shared") shared ;;
      *"// @groups") groups "${1:-}" ;;
      *"// @programs") programs ;;
      *) printf '%s\n' "$line" ;;
    esac
  done
}

build() { expand "${1:-}" < page-scriptlets.js; }

if [ "${1:-}" = --print ]; then
  build "${2:-}"
else
  build > ../WebExtension/page-scriptlets.js
fi
