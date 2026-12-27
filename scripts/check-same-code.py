#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Giovanni Barbiero
# SPDX-License-Identifier: GPL-3.0-or-later
# Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
"""Checks that a signed Mac app is the app GitHub built, with nothing changed but its signatures.

Usage: scripts/check-same-code.py BUILT.app SIGNED.app

The signature is made on another machine. This is what keeps that machine from putting anything else into a release: every file has to be the same,
and every program the same up to its signature.
"""
import os
import struct
import sys
from pathlib import Path

FAT, MACHO64 = 0xCAFEBABE, 0xFEEDFACF
SEGMENT, SIGNATURE = 0x19, 0x1D
# What signing adds or writes anew.
PROFILE = "Contents/embedded.provisionprofile"


def parts(data: bytes) -> dict[tuple[int, int], bytes]:
    """The program for each processor, without its signature and without the numbers that say how long that is."""
    if len(data) >= 8 and struct.unpack_from(">I", data)[0] == FAT:
        count = struct.unpack_from(">I", data, 4)[0]
        if not 0 < count <= 8:
            return {}  # A Java class starts with the same four bytes.
        found = {}
        for index in range(count):
            cpu, subtype, offset, size, _ = struct.unpack_from(">5I", data, 8 + 20 * index)
            found[cpu, subtype] = without_signature(data[offset:offset + size])
        return found
    if len(data) >= 32 and struct.unpack_from("<I", data)[0] == MACHO64:
        return {struct.unpack_from("<2I", data, 4): without_signature(data)}
    return {}


def without_signature(program: bytes) -> bytes:
    if struct.unpack_from("<I", program)[0] != MACHO64:
        raise ValueError("a program of a kind this script does not know")
    commands, end, at, linked = struct.unpack_from("<I", program, 16)[0], None, 32, None
    changed = bytearray(program)
    for _ in range(commands):
        command, size = struct.unpack_from("<2I", program, at)
        if command == SEGMENT and program[at + 8:at + 24].rstrip(b"\0") == b"__LINKEDIT":
            linked = at
        elif command == SIGNATURE:
            end = struct.unpack_from("<I", program, at + 8)[0]
            struct.pack_into("<I", changed, at + 12, 0)
        at += size
    if end is None or linked is None:
        raise ValueError("a program without a signature")
    # The last segment holds the signature, so its two sizes grow with it.
    struct.pack_into("<Q", changed, linked + 32, 0)
    struct.pack_into("<Q", changed, linked + 48, 0)
    return bytes(changed[:end])


def files(app: Path) -> dict[str, Path]:
    found = {}
    for folder, names, others in os.walk(app):
        names[:] = [name for name in names if name != "_CodeSignature"]
        for name in [*others, *(name for name in names if (Path(folder) / name).is_symlink())]:
            path = Path(folder) / name
            inside = path.relative_to(app).as_posix()
            if not (inside == PROFILE or inside.endswith(f"/{PROFILE}")):
                found[inside] = path
    return found


def differs(built: Path, signed: Path) -> str:
    if built.is_symlink() or signed.is_symlink():
        same = built.is_symlink() and signed.is_symlink() and os.readlink(built) == os.readlink(signed)
        return "" if same else "is another link"
    if os.access(built, os.X_OK) != os.access(signed, os.X_OK):
        return "may be started in only one of them"
    one, other = built.read_bytes(), signed.read_bytes()
    if one == other:
        return ""
    try:
        programs = parts(one)
        return "" if programs and programs == parts(other) else "is different"
    except (ValueError, struct.error) as error:
        return str(error)


def main() -> None:
    if len(sys.argv) != 3 or not all(Path(app, "Contents").is_dir() for app in sys.argv[1:]):
        sys.exit("Usage: scripts/check-same-code.py BUILT.app SIGNED.app")
    built, signed = (files(Path(app)) for app in sys.argv[1:])
    wrong = [f"{name}: is only in the app that was built" for name in sorted(built.keys() - signed.keys())]
    wrong += [f"{name}: is only in the signed app" for name in sorted(signed.keys() - built.keys())]
    wrong += [f"{name}: {why}" for name in sorted(built.keys() & signed.keys()) if (why := differs(built[name], signed[name]))]
    if wrong:
        sys.exit("ERROR: The signed app is not the one that was built here.\n  " + "\n  ".join(wrong[:20]))
    print(f"The signed app has the same {len(built)} files as the one built here, apart from the signatures.")


main()
