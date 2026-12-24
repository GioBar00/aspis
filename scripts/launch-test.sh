#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
# Starts a built Aspis.app in an iPhone simulator and fails if it does not keep running. Unit tests do not
# start the app, so they stay green when it crashes at launch.
#
#   scripts/launch-test.sh PATH/TO/Aspis.app [SIMULATOR_ID]
#
# Without an id it takes the simulator that is on, or else the first iPhone, which it turns on.
set -euo pipefail

APP="${1:?usage: scripts/launch-test.sh PATH/TO/Aspis.app [SIMULATOR_ID]}"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"

first_iphone() { { xcrun simctl list devices available | grep -E "iPhone.*\($1\)" | grep -oE '[0-9A-F-]{36}' | head -n1; } || true; }
DEVICE="${2:-$(first_iphone Booted)}"
DEVICE="${DEVICE:-$(first_iphone Shutdown)}"
[ -n "$DEVICE" ] || { echo "No iPhone simulator is installed." >&2; exit 1; }

xcrun simctl bootstatus "$DEVICE" -b >/dev/null
xcrun simctl install "$DEVICE" "$APP"

# Twice: the first start sets Aspis up, the second reads what the first one saved.
for start in 1 2; do
  PID="$(xcrun simctl launch --terminate-running-process "$DEVICE" "$BUNDLE_ID" | awk '{print $NF}')"
  for _ in $(seq 8); do
    sleep 1
    if ! kill -0 "$PID" 2>/dev/null; then
      echo "Aspis stopped after start $start. Crash reports are in ~/Library/Logs/DiagnosticReports." >&2
      exit 1
    fi
  done
done
echo "Aspis started twice and kept running."
