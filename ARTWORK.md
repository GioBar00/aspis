# Icons and artwork

Copyright © 2026 Giovanni Barbiero. All rights reserved, except for what is allowed below.

The files in this list are **not** under the GNU GPL. They are separate works that Aspis only shows: its code also works with
other pictures in their place.

| Files | What they are |
|---|---|
| `Aspis/AppIcon.icon/`, `Aspis/AppIcon-Bronze.icon/`, `Aspis/AppIcon-Indigo.icon/`, `Aspis/AppIcon-Crimson.icon/` | The app icon in four colours |
| `Aspis/Assets.xcassets/IconPreview-Teal.imageset/`, `IconPreview-Bronze.imageset/`, `IconPreview-Indigo.imageset/`, `IconPreview-Crimson.imageset/` (same folder) | The icons in the settings |
| `Aspis/Assets.xcassets/DockIcon-Bronze-Light.imageset/`, `DockIcon-Bronze-Dark.imageset/`, `DockIcon-Indigo-Light.imageset/`, `DockIcon-Indigo-Dark.imageset/`, `DockIcon-Crimson-Light.imageset/`, `DockIcon-Crimson-Dark.imageset/` (same folder) | The icons in the Mac's Dock |
| `Aspis/Assets.xcassets/aspis.symbolset/` | The logo as a symbol |
| `WebExtension/icons/` | The icons of Aspis: Extra |
| `scripts/dmg/background.tiff` | The picture in the Mac installer's window |
| `.github/images/` | The pictures in the README |
| `scripts/generate-app-icon.swift` | The script that contains the drawing of the icon |
| `Aspis/ShieldLaurel.json` | The laurel on the moving shield. Without this file the shield is plain |

GitHub's logo in `Aspis/Assets.xcassets/GitHub.imageset/` belongs to GitHub ([THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).

Everything else in this repository, also the colours and the code that draws and moves the shield, is under the GPL
([COPYRIGHT.md](COPYRIGHT.md)).

## What you may do

Free of charge and without asking:

1. **Build Aspis for yourself**, changed or not, and use it on your own devices.
2. **Keep the files unchanged in a complete copy of the source**, such as a fork, a mirror or an archive.
3. **Change them to suggest a change to Aspis.**
4. **Pass on unmodified Aspis free of charge**, as source or as a finished app. Signing it again, with the IDs that needs, is not a
   modification.
5. **Show them in articles, reviews, lessons and videos about Aspis**, also if these earn money. Do not suggest that we endorse them.

**Not for money.** You may not sell these files or anything that contains them, such as an app with this icon, and not use them to
advertise something that is sold.

For anything else, such as another app, a modified version you give to others, a logo or merchandise, ask first. Rights you have
by law or by GitHub's terms stay as they are.

## If you give a modified version to others

1. Put your own pictures in place of these files. If you keep the file names, no code has to change.
2. Give your app its own name and IDs. Search the source for `dev.barbiero`: the IDs are in `Config/`, but also in Swift, JavaScript and the
   Xcode project. The name also appears in `Aspis/Localizable.xcstrings` and `WebExtension/_locales/`.
3. Publish your source under the GPL, show the credit from [COPYRIGHT.md](COPYRIGHT.md) and say that your version is changed.
