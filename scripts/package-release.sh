#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
set -euo pipefail

# Aspis local release packaging script (macOS DMG & iOS IPA)
# Usage:
#   ./scripts/package-release.sh --target macos-dmg [--flavor personal|appstore] [--out dist] [--unsigned] [--sign-identity "Developer ID Application: ..."] [--notarize-profile PROFILE] [--allow-provisioning-updates] [--update-address https://...] [--update-feed https://... --update-key PUBLIC_KEY]
#   ./scripts/package-release.sh --target macos-dmg --unsigned --team TEAM_ID …   Makes no image but Aspis-…-to-sign.tar.gz: the app with its entitlements, for a machine that signs it
#   ./scripts/package-release.sh --target ios-ipa   [--flavor personal|appstore] [--out dist] [--unsigned] [--update-address https://...]

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="macos-dmg"
FLAVOR="personal"
OUT_DIR="${ROOT_DIR}/dist"
UNSIGNED=false
SIGN_IDENTITY=""
NOTARIZE_PROFILE=""
# Lets Xcode make missing profiles at Apple, and add missing capabilities to the App IDs.
PROVISIONING_FLAGS=()
# Where the app asks for new versions of itself (ASPIS_UPDATE_ADDRESS in Config/App.xcconfig). Without it, it asks nobody.
UPDATE_ADDRESS=""
# The same for Sparkle on the Mac, which also installs them (ASPIS_UPDATE_FEED and ASPIS_UPDATE_KEY).
UPDATE_FEED="" UPDATE_KEY=""
# The team whose certificate will sign an unsigned Mac app later: the folder the app shares with its extensions is named after it.
TEAM=""

VERSION="$("${ROOT_DIR}/scripts/check-version.sh")"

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
    --update-address)
      UPDATE_ADDRESS="$2"
      shift 2
      ;;
    --update-feed)
      UPDATE_FEED="$2"
      shift 2
      ;;
    --update-key)
      UPDATE_KEY="$2"
      shift 2
      ;;
    --team)
      TEAM="$2"
      shift 2
      ;;
    -h|--help)
      sed -n '6,11p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

# With only one of the two, Sparkle would not start or would install nothing.
if [[ -n "${UPDATE_FEED}" && -z "${UPDATE_KEY}" || -z "${UPDATE_FEED}" && -n "${UPDATE_KEY}" ]]; then
  echo "--update-feed and --update-key belong together." >&2
  exit 1
fi
if [[ -n "${UPDATE_FEED}" && ( "${TARGET}" != "macos-dmg" || "${FLAVOR}" != "personal" ) ]]; then
  echo "Only the Mac app outside the App Store has Sparkle." >&2
  exit 1
fi

if [[ -n "${TEAM}" ]] && [[ ! "${TEAM}" =~ ^[A-Z0-9]{10}$ || "${TARGET}" != "macos-dmg" || "${FLAVOR}" != "personal" || "${UNSIGNED}" != "true" ]]; then
  echo "--team needs a team ID, and is for the unsigned Mac app outside the App Store." >&2
  exit 1
fi

# Only what people install needs a new build number. Unsigned files are also built to try something between two releases.
if [[ "${UNSIGNED}" != "true" ]]; then
  "${ROOT_DIR}/scripts/check-version.sh" --new-build >/dev/null
fi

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

# Building an app for the Mac registers it with macOS, and no setting prevents that. The new copy has the IDs of the installed Aspis and a higher version, so
# Safari turns to it. When archiving, Xcode moves the copy away a second later: Safari does not find it and switches off the extension of the installed
# Aspis too. So forget each copy as soon as Xcode has written down that it registered it, and all of them again at the end.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
WATCHER=""
forget_copies_while_building() {
  local record app
  while [ -d "${WORK_DIR}" ]; do
    while IFS= read -r record; do
      while IFS= read -r app; do "${LSREGISTER}" -u "${app}" >/dev/null 2>&1 || true; done <"${record}"
      rm -f "${record}"
    done < <(find "${WORK_DIR}/dd/Build" "${WORK_DIR}/dd/Build/Intermediates.noindex/ArchiveIntermediates" -maxdepth 5 \
      -name registered-launchservices.txt -size +0 2>/dev/null)
    sleep 0.05
  done
}
clean_up() {
  if [ -n "${WATCHER}" ]; then
    kill "${WATCHER}" 2>/dev/null || true
    wait "${WATCHER}" 2>/dev/null || true
  fi
  find "${WORK_DIR}" -name Aspis.app -type d -prune -exec "${LSREGISTER}" -u {} \; >/dev/null 2>&1 || true
  rm -rf "${WORK_DIR}"
}
trap clean_up EXIT
if [ "${TARGET}" = macos-dmg ]; then
  forget_copies_while_building &
  WATCHER=$!
fi

SUFFIX=""
if [[ "${UNSIGNED}" == "true" ]]; then
  SUFFIX="-unsigned"
fi

# Apple's protections against memory faults are on only if the signature asks for them.
check_enhanced_security() {
  local entitlements
  entitlements="$(codesign -d --entitlements - --xml "$1" 2>/dev/null)"
  if [[ "${entitlements}" != *com.apple.security.hardened-process* ]]; then
    echo "$1 is signed without Enhanced Security." >&2
    exit 1
  fi
}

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
        "ASPIS_UPDATE_ADDRESS=${UPDATE_ADDRESS}" \
        "ASPIS_UPDATE_FEED=${UPDATE_FEED}" \
        "ASPIS_UPDATE_KEY=${UPDATE_KEY}" \
        ${TEAM:+"DEVELOPMENT_TEAM=${TEAM}"} \
        CODE_SIGNING_ALLOWED=NO \
        CODE_SIGNING_REQUIRED=NO \
        build
      APP_PATH="${WORK_DIR}/dd/Build/Products/${CONFIG}/Aspis.app"
      if [[ -n "${TEAM}" ]]; then
        echo "==> Signing ad hoc, to keep the entitlements…"
        "${ROOT_DIR}/scripts/sign-ad-hoc.py" "${CONFIG}" "${APP_PATH}"
        check_enhanced_security "${APP_PATH}"
        ARCHIVE="${OUT_DIR}/Aspis-${VERSION}-macOS-${FLAVOR_TAG}-to-sign.tar.gz"
        # Without the attributes of the Mac's files, which other systems would unpack as files of their own.
        COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -C "$(dirname "${APP_PATH}")" -czf "${ARCHIVE}" Aspis.app
        echo "==> Done: ${ARCHIVE}"
        exit 0
      fi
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
        "ASPIS_UPDATE_ADDRESS=${UPDATE_ADDRESS}" \
        "ASPIS_UPDATE_FEED=${UPDATE_FEED}" \
        "ASPIS_UPDATE_KEY=${UPDATE_KEY}" \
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
      check_enhanced_security "${APP_PATH}"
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
      "ASPIS_UPDATE_ADDRESS=${UPDATE_ADDRESS}" \
      ENABLE_POINTER_AUTHENTICATION=YES \
      ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} \
      build

    APP_PATH="${WORK_DIR}/dd/Build/Products/${CONFIG}-iphoneos/Aspis.app"
    if [[ ! -d "${APP_PATH}" ]]; then
      echo "Expected built iOS app at ${APP_PATH}" >&2
      exit 1
    fi

    # With nobody's certificate, but with the entitlements: whoever signs the app again needs them.
    if [[ "${UNSIGNED}" == "true" ]]; then
      echo "==> Signing ad hoc, to keep the entitlements…"
      "${ROOT_DIR}/scripts/sign-ad-hoc.py" "${CONFIG}" "${APP_PATH}"
    fi
    check_enhanced_security "${APP_PATH}"
    if [[ " $(lipo -archs "${APP_PATH}/Aspis") " != *" arm64e "* ]]; then
      echo "The iPhone app has no signed pointers (arm64e)." >&2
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
