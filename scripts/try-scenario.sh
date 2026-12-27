#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
# Starts Aspis in an iPhone simulator that is on, with one of the simulated devices in `Aspis/App/Scenario.swift`, and takes a picture.
# Build and install a Debug build first (scripts/check-build.sh ios personal, then scripts/launch-test.sh).
#
#   scripts/try-scenario.sh allOn|setupNeeded|safariSilent|updateFails|updateSlow|syncOn|updated|switchOff|changed|newVersion|shieldSilent PICTURE.png [SECONDS] [ARGUMENT...]
#
# More arguments go to the app, for example: -AspisPage websites -AspisAdvanced YES -AppleLanguages "(it)"
# DEVICE=SIMULATOR_ID chooses the simulator.
set -euo pipefail

if [ $# -lt 2 ]; then sed -n '8,11s/^# *//p' "$0" >&2; exit 2; fi
SCENARIO="$1" PICTURE="$2" SECONDS_TO_WAIT="${3:-6}"
shift $(($# < 3 ? $# : 3))

DEVICE="${DEVICE:-booted}"
xcrun simctl launch --terminate-running-process "$DEVICE" dev.barbiero.aspis -AspisScenario "$SCENARIO" "$@" >/dev/null
sleep "$SECONDS_TO_WAIT"
xcrun simctl io "$DEVICE" screenshot "$PICTURE" >/dev/null 2>&1
echo "$PICTURE"
