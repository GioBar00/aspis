#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
# Builds one variant of Aspis without signing it, and checks that it contains what it should and nothing else.
#
#   scripts/check-build.sh macos|ios personal|appStore [DERIVED_DATA]
#
# The last line it prints is the path of the app.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() { sed -n '7s/^# *//p' "$0" >&2; exit 2; }
fail() { echo "ERROR: $1" >&2; exit 1; }

PLATFORM="${1:-}"
FLAVOR="${2:-}"
DERIVED_DATA="${3:-build/dd}"

case "$FLAVOR" in
  personal) SCHEME=Aspis-Personal CONFIGURATION=Debug-Personal ;;
  appStore) SCHEME=Aspis-AppStore CONFIGURATION=Release-AppStore ;;
  *) usage ;;
esac
PRODUCTS="$DERIVED_DATA/Build/Products/$CONFIGURATION"
case "$PLATFORM" in
  macos) DESTINATION="platform=macOS" APP="$PRODUCTS/Aspis.app" CONTENTS="$PRODUCTS/Aspis.app/Contents" ;;
  ios) DESTINATION="generic/platform=iOS Simulator" APP="$PRODUCTS-iphonesimulator/Aspis.app" CONTENTS="$APP" ;;
  *) usage ;;
esac
scripts/check-version.sh >/dev/null

xcodebuild -project Aspis.xcodeproj -scheme "$SCHEME" -configuration "$CONFIGURATION" \
  -destination "$DESTINATION" -derivedDataPath "$DERIVED_DATA" CODE_SIGNING_ALLOWED=NO build

value() { /usr/libexec/PlistBuddy -c "Print :$1" "$CONTENTS/Info.plist"; }
# Into a variable first: a tool that fails must not look like one that found nothing.
must_not_link() {
  local linked
  linked="$(otool -L "$1")"
  if grep -E "$2" <<<"$linked"; then fail "$1 links frameworks it must not load."; fi
}

[ "$(value AspisBuildFlavor)" = "$FLAVOR" ] || fail "This is not the $FLAVOR variant."
FEATURES="$(value AspisFeatures)"
echo "Features: $FEATURES"
if grep -q betterTitles <<<"$FEATURES"; then fail "DeArrow's author has not allowed Better Titles yet."; fi

# The simulated devices of `Scenario.swift` are for Debug builds only. This looks for them where they would be in a Release build.
if [ "$FLAVOR" = appStore ]; then
  EXECUTABLE="$CONTENTS/Aspis"
  if [ "$PLATFORM" = macos ]; then EXECUTABLE="$CONTENTS/MacOS/Aspis"; fi
  [ -f "$EXECUTABLE" ] || fail "There is no $EXECUTABLE."
  if grep -qa AspisScenario "$EXECUTABLE"; then fail "The App Store variant contains the simulated devices."; fi
fi

# The licence page shows them.
for file in COPYRIGHT.md LICENSE.txt; do
  [ -n "$(find "$CONTENTS" -maxdepth 2 -name "$file" -print -quit)" ] || fail "$file is missing."
done

# Sparkle installs new versions on the Mac outside the App Store. Apple allows no other installer in the App Store, not even one that never starts.
SPARKLE="$CONTENTS/Frameworks/Sparkle.framework"
if [ "$PLATFORM" = macos ] && [ "$FLAVOR" = personal ]; then
  [ -d "$SPARKLE" ] || fail "Sparkle is missing."
  [ -f "$CONTENTS/Resources/Sparkle-LICENSE.txt" ] || fail "Sparkle's licence has to be in the app."
  for key in SURequireSignedFeed SUVerifyUpdateBeforeExtraction; do
    [ "$(value "$key")" = true ] || fail "Sparkle would install what nobody signed ($key)."
  done
  [ -z "$(value SUFeedURL)" ] || fail "A build of one's own must not look for new versions."
else
  [ -z "$(find "$APP" -iname '*sparkle*' -print -quit)" ] || fail "This variant must not contain Sparkle."
  KEYS="$(plutil -p "$CONTENTS/Info.plist")"
  if grep -q '"SU[A-Z]' <<<"$KEYS"; then fail "This variant has settings for Sparkle."; fi
  EXECUTABLE="$CONTENTS/Aspis"
  if [ "$PLATFORM" = macos ]; then EXECUTABLE="$CONTENTS/MacOS/Aspis"; fi
  must_not_link "$EXECUTABLE" "Sparkle"
fi

TUNNEL="$CONTENTS/PlugIns/AspisDNSTunnel.appex"
PROXY="$CONTENTS/Library/SystemExtensions/dev.barbiero.aspis.dns-proxy.systemextension"
if [ "$FLAVOR" = appStore ] && [ "$PLATFORM" = ios ]; then
  # Apple allows no VPN that filters, and on the iPhone the DNS Shield is one.
  if grep -q dnsShield <<<"$FEATURES"; then fail "The App Store variant for iPhone must not include the DNS Shield."; fi
  [ ! -e "$TUNNEL" ] || fail "The App Store variant contains the DNS tunnel."
  [ ! -e "$PROXY" ] || fail "The iPhone app contains the Mac's DNS proxy."
  # Nor its code or texts: Apple's review may take those for a VPN even if they never run.
  for bundle in "$CONTENTS" "$CONTENTS"/PlugIns/*.appex; do
    binary="$bundle/$(plutil -extract CFBundleExecutable raw "$bundle/Info.plist")"
    [ -f "$binary" ] || fail "There is no $binary."
    must_not_link "$binary" "NetworkExtension"
    WORDS="$(strings -a "$binary")"
    if grep -iE "vpn|tunnel|NetworkExtension" <<<"$WORDS"; then fail "$binary contains code of a VPN."; fi
  done
  TEXTS="$(find "$APP" -name '*.strings' -exec plutil -convert json -o - {} \;)"
  [ -n "$TEXTS" ] || fail "The app has no texts."
  if grep -qi "vpn" <<<"$TEXTS"; then fail "The App Store variant for iPhone has texts about a VPN."; fi
elif [ "$PLATFORM" = macos ]; then
  # The Mac's DNS Shield is a system extension, not the iPhone's tunnel.
  grep -q dnsShield <<<"$FEATURES" || fail "The Mac app must include the DNS Shield."
  [ -d "$PROXY" ] || fail "The DNS proxy is missing."
  [ ! -e "$TUNNEL" ] || fail "The Mac app contains the iPhone's DNS tunnel."
  NAME="$(plutil -extract NetworkExtension.NEMachServiceName raw "$PROXY/Contents/Info.plist")"
  [ "$NAME" = "$(value AspisAppGroupIdentifier).dns-proxy.$(value CFBundleVersion)" ] || fail "The app would not find the DNS proxy ($NAME)."
  must_not_link "$CONTENTS/PlugIns/AspisBlockerAds.appex/Contents/MacOS/AspisBlockerAds" "FoundationModels|NetworkExtension|NaturalLanguage"
  must_not_link "$PROXY/Contents/MacOS/dev.barbiero.aspis.dns-proxy" "FoundationModels|SafariServices|NaturalLanguage"
  # Nor the code of it, which Apple's review may take for a VPN even if it never runs.
  for bundle in "$CONTENTS" "$CONTENTS"/PlugIns/*.appex/Contents "$PROXY/Contents"; do
    binary="$bundle/MacOS/$(plutil -extract CFBundleExecutable raw "$bundle/Info.plist")"
    [ -f "$binary" ] || fail "There is no $binary."
    WORDS="$(strings -a "$binary")"
    if grep -E "PacketTunnel|NETunnelProvider|NEVPN" <<<"$WORDS"; then fail "$binary contains code of the iPhone's VPN."; fi
  done
else
  [ -d "$TUNNEL" ] || fail "The DNS tunnel is missing."
  must_not_link "$TUNNEL/AspisDNSTunnel" "FoundationModels|SafariServices|NaturalLanguage"
fi
echo "$APP"
