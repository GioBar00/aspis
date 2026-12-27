#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
"""Signs an app that was built without signing "ad hoc": with nobody's certificate, but with its entitlements.

    scripts/sign-ad-hoc.py CONFIGURATION PATH/TO/Aspis.app

The entitlements say what the app may do: share data with its extensions, filter DNS, use iCloud. Xcode writes them only into a signature,
so without one nobody who signs the app again could tell them from the file. No iPhone and no Mac opens the app before it is signed again.

An app for the Mac gets those for a Developer ID, which is what the version outside the App Store is signed with. It has to be built with
DEVELOPMENT_TEAM, because the app and its extensions share a folder whose name starts with the team.
"""

import json
import plistlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# What Xcode adds to a Mac app's entitlements because of a build setting.
SANDBOX = {
    ("ENABLE_APP_SANDBOX", "YES"): "com.apple.security.app-sandbox",
    ("ENABLE_OUTGOING_NETWORK_CONNECTIONS", "YES"): "com.apple.security.network.client",
    ("ENABLE_USER_SELECTED_FILES", "readwrite"): "com.apple.security.files.user-selected.read-write",
}
NETWORK = "com.apple.developer.networking.networkextension"
GROUPS = "com.apple.security.application-groups"


def run(*command: str | Path) -> bytes:
    done = subprocess.run(command, capture_output=True, cwd=ROOT)
    if done.returncode != 0:
        sys.exit(f"ERROR: {command[0]} failed: {done.stderr.decode(errors='replace').strip()}")
    return done.stdout


def targets(configuration: str, sdk: str) -> dict[str, dict[str, str]]:
    """The build settings of each target, by its name."""
    settings = run("xcodebuild", "-project", "Aspis.xcodeproj", "-alltargets", "-configuration", configuration,
                   "-sdk", sdk, "-showBuildSettings", "-json")
    return {found["target"]: found["buildSettings"] for found in json.loads(settings)}


def information(bundle: Path) -> dict:
    inside = bundle / "Contents" if (bundle / "Contents").is_dir() else bundle
    return plistlib.loads((inside / "Info.plist").read_bytes())


def entitlements(bundle: Path, configuration: str, known: dict[str, dict[str, str]]) -> dict:
    """What Xcode would have signed the bundle with: the target's file with the build settings filled in."""
    info = information(bundle)
    # Both variants are called Aspis.app: only one of them has this configuration's file.
    variant = "AspisAppStore" if configuration.endswith("AppStore") else "Aspis"
    target = variant if bundle.suffix == ".app" else next(
        (name for name, its in known.items() if its.get("FULL_PRODUCT_NAME") == bundle.name), bundle.stem)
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

    wanted = filled(plistlib.loads((ROOT / settings["CODE_SIGN_ENTITLEMENTS"]).read_bytes()))
    return for_mac(bundle, wanted, settings) if (bundle / "Contents").is_dir() else wanted


def for_mac(bundle: Path, wanted: dict, settings: dict[str, str]) -> dict:
    for name, value in settings.items():
        if (name, value) in SANDBOX:
            wanted[SANDBOX[name, value]] = True
        elif name.startswith(("ENABLE_RESOURCE_ACCESS_", "ENABLE_INCOMING_NETWORK_", "ENABLE_FILE_ACCESS_")) and value not in ("", "NO"):
            sys.exit(f"ERROR: {name} is {value}, and this script does not know its entitlement.")
    # A Developer ID allows these only to a system extension, under names of their own. Xcode renames them too, when it exports the app.
    if NETWORK in wanted:
        wanted[NETWORK] = [kind.removesuffix("-systemextension") + "-systemextension" for kind in wanted[NETWORK]]
    # What was built into the app: with another name it would look for its data in a folder it may not open.
    built = information(bundle)["AspisAppGroupIdentifier"]
    if not re.match(r"[A-Z0-9]{10}\.group\.", built):
        sys.exit(f"ERROR: {bundle.name} was built without DEVELOPMENT_TEAM: its shared folder is {built}.")
    wanted[GROUPS] = [built]
    return wanted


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
    mac = (app / "Contents").is_dir()
    known = targets(configuration, "macosx" if mac else "iphoneos")
    inside = app / "Contents" if mac else app
    # From the inside out: the app's signature covers those in it.
    for library in sorted((inside / "Frameworks").glob("*")):
        run("codesign", "--force", "--sign", "-", "--timestamp=none", library)
    for bundle in [*sorted((inside / "PlugIns").glob("*.appex")), *sorted((inside / "Library/SystemExtensions").glob("*")), app]:
        sign(bundle, entitlements(bundle, configuration, known))
    run("codesign", "--verify", "--deep", "--strict", app)


main()
