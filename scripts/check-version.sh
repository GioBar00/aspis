#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

# Checks that the version is the same wherever it is written.
# Usage: scripts/check-version.sh               the app and the web extension
#        scripts/check-version.sh --new-build   also that the build number is higher than in the release before
#        scripts/check-version.sh v1.2.0        all of this, that the tag is the version, and that the changelog has it with its date
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
NEW_BUILD=false TAG=""
case "${1:-}" in
  "") ;;
  --new-build) NEW_BUILD=true ;;
  *) NEW_BUILD=true TAG="$1" ;;
esac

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
# macOS keeps the old DNS extension running after an update unless its build number changed.
if [[ "${NEW_BUILD}" == true ]]; then
  build_number() { sed -nE 's/^ASPIS_BUILD_NUMBER[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p'; }
  BUILD="$(build_number < Config/Version.xcconfig)"
  PREVIOUS_TAG="$(git tag --list 'v*' --sort=-creatordate --no-contains HEAD --merged HEAD | head -n1)"
  if [[ -n "${PREVIOUS_TAG}" ]]; then
    PREVIOUS_BUILD="$(git show "${PREVIOUS_TAG}:Config/Version.xcconfig" | build_number)"
    if (( BUILD <= PREVIOUS_BUILD )); then
      echo "ASPIS_BUILD_NUMBER is ${BUILD}, but ${PREVIOUS_TAG} already had ${PREVIOUS_BUILD}. Raise it in Config/Version.xcconfig." >&2
      exit 1
    fi
  fi
fi
echo "${VERSION}"
