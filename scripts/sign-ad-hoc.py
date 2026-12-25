#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
"""Signs an iPhone app that was built without signing "ad hoc": with nobody's certificate, but with its entitlements.

    scripts/sign-ad-hoc.py CONFIGURATION PATH/TO/Aspis.app

The entitlements say what the app may do: share data with its extensions, filter DNS, use iCloud. Xcode writes them only into a signature,
so without one nobody who signs the app again could tell them from the file. No iPhone opens the app before it is signed again.
"""

import json
import plistlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def run(*command: str | Path) -> bytes:
    done = subprocess.run(command, capture_output=True, cwd=ROOT)
    if done.returncode != 0:
        sys.exit(f"ERROR: {command[0]} failed: {done.stderr.decode(errors='replace').strip()}")
    return done.stdout


def targets(configuration: str) -> dict[str, dict[str, str]]:
    """The build settings of each target, by the name of what it builds, such as "Aspis.app"."""
    settings = run("xcodebuild", "-project", "Aspis.xcodeproj", "-alltargets", "-configuration", configuration,
                   "-sdk", "iphoneos", "-showBuildSettings", "-json")
    return {found["target"]: found["buildSettings"] for found in json.loads(settings)}


def entitlements(bundle: Path, configuration: str, known: dict[str, dict[str, str]]) -> dict:
    """What Xcode would have signed the bundle with: the target's file with the build settings filled in."""
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    # Both variants are called Aspis.app: only one of them has this configuration's file.
    variant = "AspisAppStore" if configuration.endswith("AppStore") else "Aspis"
    target = variant if bundle.suffix == ".app" else bundle.stem
    settings = known[target]
    if settings["PRODUCT_BUNDLE_IDENTIFIER"] != info["CFBundleIdentifier"]:
        sys.exit(f"ERROR: {bundle.name} is {info['CFBundleIdentifier']}, not what the target {target} builds.")
    values = {**settings, "CFBundleIdentifier": info["CFBundleIdentifier"]}

    def filled(value):
        if isinstance(value, dict):
            return {key: filled(item) for key, item in value.items()}
        if isinstance(value, list):
            return [filled(item) for item in value]
        if isinstance(value, str):
            return re.sub(r"\$\((\w+)\)", lambda name: values[name[1]], value)
        return value

    return filled(plistlib.loads((ROOT / settings["CODE_SIGN_ENTITLEMENTS"]).read_bytes()))


def sign(bundle: Path, wanted: dict) -> None:
    with tempfile.NamedTemporaryFile(suffix=".plist") as file:
        file.write(plistlib.dumps(wanted))
        file.flush()
        run("codesign", "--force", "--sign", "-", "--timestamp=none", "--entitlements", file.name, bundle)
    signed = plistlib.loads(run("codesign", "--display", "--entitlements", "-", "--xml", bundle))
    if signed != wanted:
        sys.exit(f"ERROR: {bundle.name} was not signed with its entitlements.")
    print(f"{bundle.name}: {', '.join(sorted(signed))}")


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    configuration, app = sys.argv[1], Path(sys.argv[2]).resolve()
    known = targets(configuration)
    # From the inside out: the app's signature covers those in it.
    for library in sorted((app / "Frameworks").glob("*")):
        run("codesign", "--force", "--sign", "-", "--timestamp=none", library)
    for bundle in [*sorted((app / "PlugIns").glob("*.appex")), app]:
        sign(bundle, entitlements(bundle, configuration, known))
    run("codesign", "--verify", "--deep", "--strict", app)


main()
