<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset=".github/images/header-still.webp">
    <img src=".github/images/header.webp" alt="Ads, trackers and cookie banners rush onto a web page. Aspis steps in with its shield, and just the page is left." width="100%">
  </picture>
</p>

<h1 align="center">
  <img src="Aspis/Assets.xcassets/IconPreview-Teal.imageset/teal-light.png" alt="" width="48" align="absmiddle">
  Aspis
</h1>

<p align="center">
  <strong>Blocks ads and trackers in Safari on iPhone, iPad and Mac.</strong><br>
  Everything happens on your device: no account, no statistics, no server of ours.
</p>

<p align="center">
  <a href="https://github.com/GioBar00/aspis/releases/latest"><img src="https://img.shields.io/github/v/release/GioBar00/aspis?label=release&color=1D6F63" alt="Newest release"></a>
  <a href="#get-it"><img src="https://img.shields.io/badge/iOS%20%7C%20iPadOS-18%2B-1D6F63" alt="iOS and iPadOS 18 or later"></a>
  <a href="#get-it"><img src="https://img.shields.io/badge/macOS-15%2B-1D6F63" alt="macOS 15 or later"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-GPL--3.0--or--later-1D6F63" alt="Licence: GPL 3.0 or later"></a>
</p>

<p align="center">
  <a href="https://github.com/GioBar00/aspis/releases/latest">Download for Mac</a> ·
  <a href="#get-it">Get it on iPhone</a> ·
  <a href="https://aspis.barbiero.dev/privacy">Privacy</a> ·
  <a href="CHANGELOG.md">What's new</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center">
  <img src=".github/images/iphone-2-switches.webp" alt="Five pests. Five switches. Ads, trackers, dangerous websites, cookie banners and pop-ups." width="23%">
  <img src=".github/images/iphone-3-websites.webp" alt="Site acting up? One tap in Safari turns Aspis off for that website." width="23%">
  <img src=".github/images/iphone-4-privacy.webp" alt="We know nothing about you. The app's page about privacy." width="23%">
  <img src=".github/images/iphone-5-colors.webp" alt="Pick your shield. Four colours, with matching app icons." width="23%">
</p>

## What it does

- **Blocks ads, trackers and annoyances** in Safari with five content blockers, from public filter lists such as EasyList and uBlock Origin's.
- **Aspis: Extra**, a Safari extension, handles what plain blocking cannot, for example ads in YouTube videos, and lets you hide parts of a page.
- **DNS Shield** blocks ad servers in other apps too.
- **"Website Not Working?"** finds the part of Aspis that breaks a website and turns off only that part, only there.
- **Add-ons**, off until you turn them on: stop videos from starting by themselves, search Google without AI, skip sponsored parts on YouTube and more.
  Two of those for YouTube ask a public service about the video.
- **Sync through your own iCloud**, off until you turn it on.
- **Seven languages**: English, French, German, Italian, Japanese, Portuguese (Brazil) and Spanish.

The app lists every connection it makes under Settings → Privacy. The [privacy policy](https://aspis.barbiero.dev/privacy) is online.

<p align="center">
  <img src=".github/images/mac-2-apps.webp" alt="Other apps? One click. Aspis on the Mac with the switch Block Ads in Other Apps." width="80%">
</p>

## Get it

Aspis is a hobby project and free of charge. It is not in the App Store.

| | Needs | How |
|---|---|---|
| **Mac** | macOS 15 or later | Open the image under [Releases](https://github.com/GioBar00/aspis/releases/latest), which is signed and notarised, and drag Aspis into Applications |
| **iPhone and iPad** | iOS or iPadOS 18 or later | [Build Aspis](#build-it) with your own team. The file under Releases is not signed, so it does not install as it is |

**Then turn it on in Safari.** Aspis shows what is left to do:

- **Mac**: Safari → Settings → Extensions. Turn on every Aspis switch.
- **iPhone and iPad**: Settings → Apps → Safari → Extensions. Turn on every Aspis switch.

From version 1.2.2 on, the Mac app says when there is a newer version and installs it when you click.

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

A website is broken: open the Aspis button in Safari there and choose "Website Not Working?". It can also fill in the report for you. A website shows an ad:
tap Update Now first, then [open an issue](https://github.com/GioBar00/aspis/issues/new/choose). Security problems: [SECURITY.md](SECURITY.md), not an issue.

## Licence

Copyright © 2026 Giovanni Barbiero. The code of Aspis is free software under the [GNU GPL](LICENSE), version 3 or later. You may
use, change and share it if you pass on the source under the same licence and credit the original:

> Based on Aspis by Giovanni Barbiero, https://github.com/GioBar00/aspis

**Aspis is free of charge, and so should be what you make from it.** Versions of it may be in app stores only if they make no money, and the
name, the icons and the artwork are not included. The exact terms: [COPYRIGHT.md](COPYRIGHT.md) and [ARTWORK.md](ARTWORK.md).

Aspis contains code and rules from uBlock Origin and rules from other filter lists. Some lists and services it uses forbid any use that
makes money: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). None of them endorses Aspis.
