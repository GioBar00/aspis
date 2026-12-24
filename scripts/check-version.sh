#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

# Checks that the version is the same wherever it is written.
# Usage: scripts/check-version.sh          the app and the web extension
#        scripts/check-version.sh v1.2.0   also that this tag is the version, and that the changelog has it with its date
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
TAG="${1:-}"

VERSION="$(sed -nE 's/^ASPIS_MARKETING_VERSION[[:space:]]*=[[:space:]]*([^[:space:]]+).*/\1/p' Config/Version.xcconfig | head -n1)"
EXTENSION="$(sed -nE 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' WebExtension/manifest.json | head -n1)"

if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Config/Version.xcconfig has no version like 1.2.0, but \"${VERSION}\"." >&2
  exit 1
fi
if [[ "${EXTENSION}" != "${VERSION}" ]]; then
  echo "Config/Version.xcconfig says ${VERSION}, but WebExtension/manifest.json says \"${EXTENSION}\". Write the same version into both." >&2
  exit 1
fi
if [[ -n "${TAG}" ]]; then
  if [[ "${TAG}" != "v${VERSION}" ]]; then
    echo "The tag is ${TAG}, but this is version ${VERSION}." >&2
    exit 1
  fi
  if ! grep -qE "^## \[${VERSION//./\\.}\] - [0-9]{4}-[0-9]{2}-[0-9]{2}$" CHANGELOG.md; then
    echo "CHANGELOG.md has no line \"## [${VERSION}] - DATE\"." >&2
    exit 1
  fi
fi
echo "${VERSION}"
