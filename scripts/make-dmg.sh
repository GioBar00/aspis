#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
set -euo pipefail

# Makes the Mac disk image of a finished Aspis.app, with the designed window from scripts/dmg/.
# package-release.sh uses it. By itself it is a quick way to try the window without building Aspis.
# Usage:
#   ./scripts/make-dmg.sh PATH/TO/Aspis.app OUTPUT.dmg
#   ./scripts/make-dmg.sh --check     Only checks that the design is there

DESIGN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/dmg"

fail() {
  echo "$1" >&2
  exit 1
}

for file in background.tiff window-layout window.json; do
  [[ -s "${DESIGN}/${file}" ]] ||
    fail "The design of the installer window is incomplete: ${DESIGN}/${file} is missing. scripts/generate-dmg-background.swift and scripts/dmg/make-layout.py make it."
done
# The layout finds its background by this name, so it has no version in it.
VOLUME="$(plutil -extract volume raw "${DESIGN}/window.json")"
[[ "${1:-}" == "--check" ]] && exit 0

[[ $# -eq 2 ]] || fail "Usage: $0 PATH/TO/Aspis.app OUTPUT.dmg"
APP_PATH="${1%/}"
DMG_PATH="$2"
[[ "$(basename "${APP_PATH}")" == "Aspis.app" && -d "${APP_PATH}" ]] ||
  fail "Expected a folder called Aspis.app, by which the layout places the icon, not ${APP_PATH}"
ICON="${APP_PATH}/Contents/Resources/$(plutil -extract CFBundleIconFile raw "${APP_PATH}/Contents/Info.plist").icns"
[[ -s "${ICON}" ]] || fail "The app has no icon for the disk image: ${ICON}"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aspis-dmg.XXXXXX")"
MOUNT="${WORK_DIR}/volume"

# macOS may still be looking at a volume it just mounted.
detach() {
  for _ in 1 2 3 4 5; do
    hdiutil detach -quiet "${MOUNT}" 2>/dev/null && return
    sleep 1
  done
  hdiutil detach -quiet -force "${MOUNT}"
}
clean_up() {
  # Not while the volume is still there: rm would then delete inside it.
  if mount | grep -F " on $(cd "${WORK_DIR}" && pwd -P)/volume (" >/dev/null; then detach || return; fi
  rm -rf "${WORK_DIR}"
}
trap clean_up EXIT

STAGING="${WORK_DIR}/dmg-root"
mkdir -p "${STAGING}/.background" "${MOUNT}"
cp -R "${APP_PATH}" "${STAGING}/Aspis.app"
ln -s /Applications "${STAGING}/Applications"
cp "${DESIGN}/background.tiff" "${STAGING}/.background/background.tiff"
# Finder reads the layout from a file with this name.
cp "${DESIGN}/window-layout" "${STAGING}/.DS_Store"
cp "${ICON}" "${STAGING}/.VolumeIcon.icns"

hdiutil create -quiet -volname "${VOLUME}" -srcfolder "${STAGING}" -fs APFS -format UDRW "${WORK_DIR}/writable.dmg"

# Finder shows the volume's own icon only if the volume is marked so, and hdiutil does not copy that mark from a folder.
hdiutil attach -quiet -readwrite -nobrowse -noautoopen -mountpoint "${MOUNT}" "${WORK_DIR}/writable.dmg"
xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "${MOUNT}"
detach

hdiutil convert -quiet -ov -format UDZO -o "${DMG_PATH}" "${WORK_DIR}/writable.dmg"
