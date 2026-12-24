# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

"""Writes the layout of the Mac installer's window (scripts/dmg/window-layout) from window.json.

It has the format of Finder's .DS_Store files, and is called .DS_Store in the finished image.

Only needed after a change to window.json; the result is committed, so making a release needs no Python:

    python3 -m venv /tmp/dmg-layout
    /tmp/dmg-layout/bin/pip install --require-hashes -r scripts/dmg/requirements.txt
    /tmp/dmg-layout/bin/python scripts/dmg/make-layout.py

Finder finds the background through an alias. One made from a real file names that one disk image: its creation date
and file numbers. This one has none of them, so macOS goes by the volume's name and the path, and one layout works
for every version as long as the volume keeps its name.
"""

import datetime
import json
import pathlib
import sys

from ds_store import DSStore
from mac_alias import ALIAS_FIXED_DISK, ALIAS_KIND_FILE, Alias, TargetInfo, VolumeInfo

HERE = pathlib.Path(__file__).resolve().parent
FOLDER, PICTURE = ".background", "background.tiff"

window = json.loads((HERE / "window.json").read_text())
volume = window["volume"]
no_date = datetime.datetime(1904, 1, 1, tzinfo=datetime.timezone.utc)

background = Alias(
    volume=VolumeInfo(volume, no_date, b"H+", ALIAS_FIXED_DISK, 0, b"\0\0", posix_path=f"/Volumes/{volume}"),
    target=TargetInfo(ALIAS_KIND_FILE, PICTURE, 0, 0, no_date, b"\0" * 4, b"\0" * 4, folder_name=FOLDER,
                      carbon_path=f"{volume}:{FOLDER}:{PICTURE}", posix_path=f"/{FOLDER}/{PICTURE}"),
)

x, y = window["screenPosition"]
frame = f"{{{{{x}, {y}}}, {{{window['width']}, {window['height'] + window['titleBar']}}}}}"
hidden = dict.fromkeys(
    ["ShowToolbar", "ShowSidebar", "ContainerShowSidebar", "ShowStatusBar", "ShowPathbar", "ShowTabView",
     "PreviewPaneVisibility"], False)

output = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / "window-layout"
output.unlink(missing_ok=True)
with DSStore.open(str(output), "w+") as store:
    store["."]["vSrn"] = ("long", 1)
    store["."]["icvl"] = (b"type", b"icnv")
    store["."]["bwsp"] = {"WindowBounds": frame, "SidebarWidth": 0, **hidden}
    store["."]["icvp"] = {
        "viewOptionsVersion": 1,
        "backgroundType": 2,
        "backgroundImageAlias": background.to_bytes(),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "arrangeBy": "none",
        "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0,
        "iconSize": float(window["iconSize"]), "textSize": float(window["textSize"]), "labelOnBottom": True,
        "showIconPreview": False, "showItemInfo": False,
        "scrollPositionX": 0.0, "scrollPositionY": 0.0,
    }
    store["Aspis.app"]["Iloc"] = tuple(window["app"])
    store["Applications"]["Iloc"] = tuple(window["applications"])
    # Below the edge, for people whose Finder shows hidden files.
    below = window["height"] + 2 * window["iconSize"]
    for index, name in enumerate([".DS_Store", FOLDER, ".VolumeIcon.icns", ".fseventsd"]):
        store[name]["Iloc"] = (90 + 160 * index, below)
print(f"Wrote {output}")
