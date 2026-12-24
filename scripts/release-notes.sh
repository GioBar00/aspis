#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

# Prints the text of a release on GitHub: how to install it, and what the changelog says about it.
# Usage: scripts/release-notes.sh 1.2.0
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
VERSION="${1:?Usage: scripts/release-notes.sh VERSION}"
PAGE="https://github.com/GioBar00/aspis/blob/v${VERSION}"

# GitHub shows every line break of a release text, so the lines of one entry are joined.
CHANGES="$(awk -v heading="## [${VERSION}]" '
  /^## \[/ { inside = (index($0, heading) == 1); next }
  !inside { next }
  /^[[:space:]]*$/ { if (line != "") print line; line = ""; if (started) print ""; next }
  /^(- |#)/ { if (line != "") print line; line = $0; started = 1; next }
  { sub(/^[[:space:]]+/, ""); line = (line == "" ? $0 : line " " $0); started = 1 }
  END { if (line != "") print line }
' CHANGELOG.md)"
if [[ -z "${CHANGES}" ]]; then
  echo "CHANGELOG.md says nothing about ${VERSION}." >&2
  exit 1
fi

cat <<TEXT
**Mac** (macOS 15 or later): download \`Aspis-${VERSION}-macOS-Personal.dmg\`, drag Aspis into Applications and open it. It is signed and notarised by Apple. Aspis then shows what is left to turn on in Safari.

**iPhone and iPad** (iOS and iPadOS 18 or later): the \`.ipa\` is **not signed** and does not install as it is. The surest way is to [build Aspis with your own team](${PAGE}/CONTRIBUTING.md#set-up).

## What is new

${CHANGES}

Earlier versions are in the [changelog](${PAGE}/CHANGELOG.md). \`SHA256SUMS.txt\` has the checksums of both files.
TEXT
