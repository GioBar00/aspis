#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
set -euo pipefail

# Checks a Mac version that was signed on another machine, with Apple's own tools.
# Usage, from a checkout of the version's tag:
#   ./scripts/check-mac-release.sh app PATH/TO/Aspis.app            Signed, not yet notarised
#   ./scripts/check-mac-release.sh image FILE.dmg APPCAST.xml       Finished: also asks whether a Mac would open it, and whether an installed Aspis would take it
# Needs: SIGNING_TEAM (whose signature it must be), UPDATE_FEED and UPDATE_KEY (what the app was built with), and for an image RELEASE_TAG.
# With BUILT_APP, the app before it was signed, also checks that only the signatures are new.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
: "${SIGNING_TEAM:?}" "${UPDATE_FEED:?}" "${UPDATE_KEY:?}"
VERSION="$("${ROOT_DIR}/scripts/check-version.sh")"
BUILD="$(sed -nE 's/^ASPIS_BUILD_NUMBER[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p' "${ROOT_DIR}/Config/Version.xcconfig")"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
DEVELOPER_ID="anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"${SIGNING_TEAM}\""

fail() { echo "ERROR: $1" >&2; exit 1; }
info() { plutil -extract "$2" raw "$1/Contents/Info.plist" 2>/dev/null || true; }

check_app() {
  local app="$1" bundle group its manifest arch
  if [ -n "${BUILT_APP:-}" ]; then "${ROOT_DIR}/scripts/check-same-code.py" "${BUILT_APP}" "${app}"; fi
  for arch in arm64 x86_64; do
    codesign --verify --deep --strict --arch "${arch}" -R "=${DEVELOPER_ID}" "${app}" || fail "The ${arch} part of the app is not signed by the team, or was changed afterwards."
  done
  its="$(info "${app}" CFBundleShortVersionString) ($(info "${app}" CFBundleVersion))"
  [ "${its}" = "${VERSION} (${BUILD})" ] || fail "The app is ${its}, not ${VERSION} (${BUILD})."
  [ "$(info "${app}" CFBundleIdentifier)" = dev.barbiero.aspis ] || fail "This is another app."
  [ "$(info "${app}" SUFeedURL)" = "${UPDATE_FEED}" ] || fail "The app looks for newer versions at another address."
  [ "$(info "${app}" SUPublicEDKey)" = "${UPDATE_KEY}" ] || fail "The app has another key for updates."
  manifest="$(find "${app}/Contents/PlugIns" -name manifest.json -path '*WebExtension*' | head -n1)"
  [ "$(plutil -extract version raw "${manifest}")" = "${VERSION}" ] || fail "The web extension has another version."
  # The app and its extensions share a folder. Each has to look for it under the name it is allowed to open.
  group="${SIGNING_TEAM}.group.dev.barbiero.aspis"
  for bundle in "${app}" "${app}"/Contents/PlugIns/*.appex "${app}"/Contents/Library/SystemExtensions/*.systemextension; do
    [ -d "${bundle}" ] || fail "The app has no ${bundle##*/}."
    [ "$(info "${bundle}" AspisAppGroupIdentifier)" = "${group}" ] || fail "${bundle##*/} was built for another shared folder."
    its="$(codesign --display --entitlements - --xml "${bundle}" 2>/dev/null | plutil -extract 'com\.apple\.security\.application-groups.0' raw - 2>/dev/null || true)"
    [ "${its}" = "${group}" ] || fail "${bundle##*/} may not open the shared folder."
  done
  for bundle in "${app}" "${app}"/Contents/Library/SystemExtensions/*.systemextension; do
    [ -s "${bundle}/Contents/embedded.provisionprofile" ] || fail "${bundle##*/} has no profile, and macOS would not start it."
  done
}

case "${1:-}" in
  app)
    check_app "${2%/}"
    echo "The app is ${VERSION} (${BUILD}), signed by the team."
    ;;
  image)
    IMAGE="$2" CAST="$3"
    [[ "${RELEASE_TAG:?}" == "v${VERSION}" ]] || fail "This checkout is ${VERSION}, not ${RELEASE_TAG}."
    codesign --verify --strict -R "=${DEVELOPER_ID}" "${IMAGE}" || fail "The image is not signed by the team."
    xcrun stapler validate -q "${IMAGE}" || fail "The image is not notarised."
    spctl --assess --type open --context context:primary-signature "${IMAGE}" || fail "macOS would not open the image."
    MOUNT="$(mktemp -d "${TMPDIR:-/tmp}/aspis-check.XXXXXX")"
    clean_up() {
      # macOS notes every app it sees. A second Aspis can make Safari switch off the extensions of the installed one.
      "${LSREGISTER}" -u "${MOUNT}/Aspis.app" >/dev/null 2>&1 || true
      hdiutil detach -quiet "${MOUNT}" 2>/dev/null || hdiutil detach -quiet -force "${MOUNT}" 2>/dev/null || true
      rmdir "${MOUNT}" 2>/dev/null || true
    }
    trap clean_up EXIT
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "${MOUNT}" "${IMAGE}"
    spctl --assess --type execute "${MOUNT}/Aspis.app" || fail "macOS would not open the app."
    check_app "${MOUNT}/Aspis.app"
    swift "${ROOT_DIR}/scripts/check-update-feed.swift" "${CAST}" "${IMAGE}" "${UPDATE_KEY}" "${VERSION}" "${BUILD}" \
      "${UPDATE_FEED%/latest/download/*}/download/${RELEASE_TAG}/Aspis-${VERSION}-macOS-Personal.dmg"
    echo "The image is ${VERSION} (${BUILD}), signed and notarised, and an installed Aspis would take it."
    ;;
  *)
    sed -n '7,12p' "$0" >&2
    exit 2
    ;;
esac
