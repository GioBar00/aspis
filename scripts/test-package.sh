#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
# Runs all tests of the package: those that open a browser with Aspis: Extra after all others. On a machine with few
# processors, such as GitHub's, the browser would otherwise wait for its turn longer than a test may.
set -uo pipefail
cd "$(dirname "$0")/.."

PACKAGE=Packages/AspisCore
swift build --build-tests --package-path "$PACKAGE" || exit 1
status=0
swift test --skip-build --package-path "$PACKAGE" --skip InTheBrowser || status=1
swift test --skip-build --package-path "$PACKAGE" --filter InTheBrowser || status=1
exit "$status"
