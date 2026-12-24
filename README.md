<img src="Aspis/Assets.xcassets/IconPreview-Teal.imageset/teal-light.png" alt="" width="96">

# Aspis

Aspis blocks ads and trackers in Safari on iPhone, iPad and Mac. The blocking happens on your device: no account, no statistics, no server of ours.

## What it does

- **Blocks ads, trackers and annoyances** in Safari with five content blockers, from public filter lists such as EasyList and uBlock Origin's.
- **Aspis: Extra**, a Safari extension, handles what plain blocking cannot, for example ads in YouTube videos, and lets you hide parts of a page.
- **DNS Shield** blocks ad servers in other apps too. The App Store variant of the code has it only on the Mac.
- **Add-ons for YouTube**, off until you turn them on: skip sponsored parts, show dislikes. They ask a public service about the video.
- **Sync through your own iCloud**, off until you turn it on.
- iOS and iPadOS 18, macOS 15 or later. Seven languages, English in its British and American spelling.

The app lists every connection it makes under Settings → Privacy. The [privacy policy](https://aspis.barbiero.dev/privacy) is online.

## Status

Version 1.2.0, a hobby project. It is not in the App Store.

- **Mac**: the image under [Releases](https://github.com/GioBar00/aspis/releases/latest) is signed and notarised. Drag Aspis into Applications and open it.
- **iPhone and iPad**: the file there is not signed, so it does not install as it is. Build Aspis with your own team, as below.

## Build it

You need Xcode 26 or later; every change is built with Xcode 27. Tests and the simulator need no Apple account:

```bash
swift test --package-path Packages/AspisCore

xcodebuild -project Aspis.xcodeproj -scheme Aspis-Personal \
  -configuration Debug-Personal -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

On a real iPhone or in Safari on the Mac, Aspis has to be signed. [CONTRIBUTING.md](CONTRIBUTING.md) says how to do that with your own team.

## Something is wrong

A website is broken or shows an ad: tap Update Now first, then check whether it also happens with blocking turned off. If not, open an issue. Security problems: [SECURITY.md](SECURITY.md), not an issue.

## Licence

Copyright © 2026 Giovanni Barbiero. The code of Aspis is free software under the [GNU GPL](LICENSE), version 3 or later. You may
use, change and share it if you pass on the source under the same licence and credit the original:

> Based on Aspis by Giovanni Barbiero, https://github.com/GioBar00/aspis

**Aspis is free of charge, and so should be what you make from it:**

- **Not for sale in app stores.** We allow versions of Aspis there only if they make no money.
- **The name, the icons and the artwork are not included.** They may not be in a changed version or in anything that is sold:
  [ARTWORK.md](ARTWORK.md) lists the files and says what is allowed.
- Elsewhere the GPL does not let us forbid a price. We ask you not to take one.

The exact terms are in [COPYRIGHT.md](COPYRIGHT.md). Aspis contains code and rules from uBlock Origin and rules from other filter
lists. Some lists and services it uses forbid any use that makes money: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). None of them
endorses Aspis.
