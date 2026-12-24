#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
set -euo pipefail

# Aspis local release packaging script (macOS DMG & iOS IPA)
# Usage:
#   ./scripts/package-release.sh --target macos-dmg [--flavor personal|appstore] [--out dist] [--unsigned] [--sign-identity "Developer ID Application: ..."] [--notarize-profile PROFILE] [--allow-provisioning-updates]
#   ./scripts/package-release.sh --target ios-ipa   [--flavor personal|appstore] [--out dist] [--unsigned]

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="macos-dmg"
FLAVOR="personal"
OUT_DIR="${ROOT_DIR}/dist"
UNSIGNED=false
SIGN_IDENTITY=""
NOTARIZE_PROFILE=""
# Lets Xcode make missing profiles at Apple, and add missing capabilities to the App IDs.
PROVISIONING_FLAGS=()

VERSION="$(grep -E '^ASPIS_MARKETING_VERSION[[:space:]]*=' "${ROOT_DIR}/Config/Version.xcconfig" | head -n1 | awk -F'=' '{print $2}' | tr -d '[:space:]')"
if [[ -z "${VERSION}" ]]; then
  echo "Could not read ASPIS_MARKETING_VERSION from Config/Version.xcconfig" >&2
  exit 1
fi

# macOS keeps the old DNS extension running after an update unless its build number changed.
build_number() { sed -nE 's/^ASPIS_BUILD_NUMBER[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p'; }
BUILD_NUMBER="$(build_number < "${ROOT_DIR}/Config/Version.xcconfig")"
PREVIOUS_TAG="$(git -C "${ROOT_DIR}" tag --list 'v*' --sort=-creatordate --no-contains HEAD --merged HEAD | head -n1)"
if [[ -n "${PREVIOUS_TAG}" ]]; then
  PREVIOUS_BUILD="$(git -C "${ROOT_DIR}" show "${PREVIOUS_TAG}:Config/Version.xcconfig" | build_number)"
  if (( BUILD_NUMBER <= PREVIOUS_BUILD )); then
    echo "ASPIS_BUILD_NUMBER is ${BUILD_NUMBER}, but ${PREVIOUS_TAG} already had ${PREVIOUS_BUILD}. Raise it in Config/Version.xcconfig." >&2
    exit 1
  fi
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      TARGET="$2"
      shift 2
      ;;
    --flavor)
      FLAVOR="$2"
      shift 2
      ;;
    --out)
      OUT_DIR="$2"
      shift 2
      ;;
    --unsigned)
      UNSIGNED=true
      shift
      ;;
    --developer-id-sysext) # Always so by now. Kept for older scripts.
      shift
      ;;
    --sign-identity)
      SIGN_IDENTITY="$2"
      shift 2
      ;;
    --notarize-profile)
      NOTARIZE_PROFILE="$2"
      shift 2
      ;;
    --allow-provisioning-updates)
      PROVISIONING_FLAGS=(-allowProvisioningUpdates)
      shift
      ;;
    -h|--help)
      sed -n '6,10p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

case "${FLAVOR}" in
  personal)
    SCHEME="Aspis-Personal"
    CONFIG="Release-Personal"
    FLAVOR_TAG="Personal"
    ;;
  appstore)
    SCHEME="Aspis-AppStore"
    CONFIG="Release-AppStore"
    FLAVOR_TAG="AppStore"
    ;;
  *)
    echo "Invalid --flavor '${FLAVOR}' (expected 'personal' or 'appstore')." >&2
    exit 1
    ;;
esac

# Always canonicalize OUT_DIR to an absolute path so subshells (`cd`) never break relative paths.
mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aspis-pkg.XXXXXX")"

# Building an app registers it with macOS. A second copy with the same IDs can make Safari switch off the extensions of the
# installed one, so forget these copies before they are deleted.
clean_up() {
  local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  if [ -x "${lsregister}" ]; then
    find "${WORK_DIR}" -name Aspis.app -type d -prune -exec "${lsregister}" -u {} \; >/dev/null 2>&1 || true
  fi
  rm -rf "${WORK_DIR}"
}
trap clean_up EXIT

SUFFIX=""
if [[ "${UNSIGNED}" == "true" ]]; then
  SUFFIX="-unsigned"
fi

case "${TARGET}" in
  macos-dmg)
    # Ask before the long build whether the design of the installer window is there.
    "${ROOT_DIR}/scripts/make-dmg.sh" --check

    echo "==> Building Aspis v${VERSION} (${FLAVOR_TAG}, unsigned=${UNSIGNED}) for macOS…"
    if [[ "${UNSIGNED}" == "true" ]]; then
      xcodebuild \
        -project "${ROOT_DIR}/Aspis.xcodeproj" \
        -scheme "${SCHEME}" \
        -configuration "${CONFIG}" \
        -destination 'platform=macOS' \
        -derivedDataPath "${WORK_DIR}/dd" \
        CODE_SIGNING_ALLOWED=NO \
        CODE_SIGNING_REQUIRED=NO \
        build
      APP_PATH="${WORK_DIR}/dd/Build/Products/${CONFIG}/Aspis.app"
    else
      # Ask before the long build whether Apple's notary service knows this Mac.
      if [[ -n "${NOTARIZE_PROFILE}" ]]; then
        xcrun notarytool history --keychain-profile "${NOTARIZE_PROFILE}" >/dev/null
      fi

      ARCHIVE_PATH="${WORK_DIR}/Aspis.xcarchive"
      EXPORT_PLIST="${WORK_DIR}/ExportOptions.plist"
      EXPORT_METHOD="developer-id"
      if [[ "${FLAVOR}" == "appstore" ]]; then
        EXPORT_METHOD="app-store-connect"
      fi

      cat > "${EXPORT_PLIST}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>${EXPORT_METHOD}</string>
  <key>signingStyle</key>
  <string>automatic</string>
</dict>
</plist>
PLIST

      xcodebuild \
        -project "${ROOT_DIR}/Aspis.xcodeproj" \
        -scheme "${SCHEME}" \
        -configuration "${CONFIG}" \
        -destination 'generic/platform=macOS' \
        -archivePath "${ARCHIVE_PATH}" \
        -derivedDataPath "${WORK_DIR}/dd" \
        ${PROVISIONING_FLAGS[@]+"${PROVISIONING_FLAGS[@]}"} \
        archive

      xcodebuild \
        -exportArchive \
        -archivePath "${ARCHIVE_PATH}" \
        -exportOptionsPlist "${EXPORT_PLIST}" \
        -exportPath "${WORK_DIR}/export" \
        ${PROVISIONING_FLAGS[@]+"${PROVISIONING_FLAGS[@]}"}
      APP_PATH="${WORK_DIR}/export/Aspis.app"

      # Outside the App Store the DNS extension needs this value. Xcode sets it while exporting; older versions did not.
      if [[ "${FLAVOR}" == "personal" ]] &&
        ! codesign -d --entitlements - --xml "${APP_PATH}" 2>/dev/null | grep -q 'dns-proxy-systemextension'; then
        echo "Xcode exported the app without the entitlement for its DNS extension. Use Xcode 27.3 or later." >&2
        exit 1
      fi
    fi

    if [[ ! -d "${APP_PATH}" ]]; then
      echo "Expected built macOS app at ${APP_PATH}" >&2
      exit 1
    fi

    DMG_NAME="Aspis-${VERSION}-macOS-${FLAVOR_TAG}${SUFFIX}.dmg"
    DMG_PATH="${OUT_DIR}/${DMG_NAME}"
    rm -f "${DMG_PATH}"
    echo "==> Creating compressed DMG ${DMG_PATH}…"
    "${ROOT_DIR}/scripts/make-dmg.sh" "${APP_PATH}" "${DMG_PATH}"

    if [[ "${UNSIGNED}" != "true" ]]; then
      if [[ -n "${SIGN_IDENTITY}" ]]; then
        echo "==> Signing ${DMG_NAME} with ${SIGN_IDENTITY}…"
        codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${DMG_PATH}"
      fi
      if [[ -n "${NOTARIZE_PROFILE}" ]]; then
        echo "==> Submitting ${DMG_NAME} for Apple notarization (profile: ${NOTARIZE_PROFILE})…"
        xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARIZE_PROFILE}" --wait
        xcrun stapler staple "${DMG_PATH}"
        spctl --assess -vv --type open --context context:primary-signature "${DMG_PATH}"
      fi
    fi

    (cd "${OUT_DIR}" && shasum -a 256 "${DMG_NAME}" > "${DMG_NAME}.sha256")
    echo "==> Done: ${DMG_PATH}"
    ;;

  ios-ipa)
    echo "==> Building Aspis v${VERSION} (${FLAVOR_TAG}, unsigned=${UNSIGNED}) for generic iOS device…"
    SIGN_FLAGS=()
    if [[ "${UNSIGNED}" == "true" ]]; then
      SIGN_FLAGS+=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
    fi

    xcodebuild \
      -project "${ROOT_DIR}/Aspis.xcodeproj" \
      -scheme "${SCHEME}" \
      -configuration "${CONFIG}" \
      -destination 'generic/platform=iOS' \
      -derivedDataPath "${WORK_DIR}/dd" \
      ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} \
      build

    APP_PATH="${WORK_DIR}/dd/Build/Products/${CONFIG}-iphoneos/Aspis.app"
    if [[ ! -d "${APP_PATH}" ]]; then
      echo "Expected built iOS app at ${APP_PATH}" >&2
      exit 1
    fi

    PAYLOAD_DIR="${WORK_DIR}/ipa-stage/Payload"
    mkdir -p "${PAYLOAD_DIR}"
    cp -R "${APP_PATH}" "${PAYLOAD_DIR}/Aspis.app"

    IPA_NAME="Aspis-${VERSION}-iOS-${FLAVOR_TAG}${SUFFIX}.ipa"
    IPA_PATH="${OUT_DIR}/${IPA_NAME}"
    rm -f "${IPA_PATH}"
    echo "==> Packaging IPA ${IPA_PATH}…"
    (cd "${WORK_DIR}/ipa-stage" && zip -qry "${IPA_PATH}" Payload)
    (cd "${OUT_DIR}" && shasum -a 256 "${IPA_NAME}" > "${IPA_NAME}.sha256")
    echo "==> Done: ${IPA_PATH}"
    ;;

  *)
    echo "Invalid --target '${TARGET}' (expected 'macos-dmg' or 'ios-ipa')." >&2
    exit 1
    ;;
esac
