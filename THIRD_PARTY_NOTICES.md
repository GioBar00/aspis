# Third-party notices

The code of Aspis is under the GNU GPL, version 3 or later ([COPYRIGHT.md](COPYRIGHT.md)). This file lists what comes from others. The
same projects are in the app under Settings → Acknowledgements (`Aspis/Features/Settings/Help/HelpView.swift`) and in
`WebExtension/NOTICE.txt`, which ships with Aspis: Extra: change them together.

Aspis uses one library, Sparkle, and only on the Mac outside the App Store. It uses no third-party font or image. Its icons and artwork are its own and not under the GPL: [ARTWORK.md](ARTWORK.md).

## Shipped inside the app

### Sparkle

Installs new versions of Aspis on the Mac ([Sparkle](https://sparkle-project.org) 2.11.1, unchanged, from its own release). Not in the versions for the App
Store and the iPhone. Copyright © 2006-2017 Andy Matuschak, Elgato Systems GmbH, Kornel Lesiński, Mayur Pawashe and others. MIT, with parts under similar
licences: the full text is in `Aspis/Sparkle-LICENSE.txt` and in the app. Source: <https://github.com/sparkle-project/Sparkle>

### uBlock Origin

- **Code**: `WebExtension/page-scriptlets.js`, made from the files in `Scriptlets`, contains functions ported from uBlock Origin's scriptlets, changed for Aspis
  in 2026. The list of safe cookie values there and in
  `Packages/AspisCore/Sources/AspisCore/Engine/Scriptlets/ScriptletGroup+Storage.swift` is uBlock Origin's too. The names, arguments and
  behaviour of all scriptlets follow uBlock Origin's, so that its lists work.
  Copyright © 2019-present Raymond Hill and contributors. GPL-3.0-or-later. Source: <https://github.com/gorhill/uBlock>
- **Rules**: most of `WebExtension/snapshot/` is generated from the uBlock filters; the versions are in `index.json`. The YouTube
  rules in `Packages/AspisCore/Sources/AspisCore/Storage/Resources/BundledLists/starter-extra.txt` and the player parameters in
  `WebExtension/scriptlets-youtube.js` also come from them.
  Copyright © the uBlock Origin contributors. GPL-3.0. Source: <https://github.com/uBlockOrigin/uAssets>

### AdGuard filters: Mobile Ads, and those for eleven languages

Most of their scriptlet rules are in the same snapshot. By the AdGuard team. GPL-3.0.
Source: <https://github.com/AdguardTeam/AdguardFilters>

### EasyList — Cookie Notices, and EasyPrivacy

About 2,500 scriptlet rules of the cookie list and a few of EasyPrivacy are in the same snapshot. EasyList is read too, but had none when we last checked
(2026-12-28).
By the EasyList authors (<https://easylist.to/>). GPL-3.0-or-later or CC BY-SA 3.0 or later, as you choose; Aspis uses them
under the GPL. [Licence](https://easylist.to/pages/licence.html)

The rules from uBlock Origin and AdGuard are under version 3 of the GPL, without "or later". Whoever passes on Aspis: Extra with the
snapshot does so under version 3.

## Downloaded by the app, not shipped

| List | On by default | Licence | Conditions |
|---|---|---|---|
| [uBlock filters](https://github.com/uBlockOrigin/uAssets) | Yes, except Other Annoyances and Local Network | [GPL-3.0](https://github.com/uBlockOrigin/uAssets/blob/master/LICENSE) | |
| [EasyList, EasyPrivacy](https://easylist.to/) and EasyList's lists against annoyances | Yes, of the last only Cookie Notices | [GPL-3.0-or-later or CC BY-SA 3.0 or later](https://easylist.to/pages/licence.html) | Name the EasyList authors |
| [AdGuard filters](https://github.com/AdguardTeam/AdguardFilters): Mobile Ads, and those for eleven languages | Mobile Ads, and those for the languages of the device | [GPL-3.0](https://github.com/AdguardTeam/AdguardFilters/blob/master/LICENSE) | |
| [Peter Lowe's list](https://pgl.yoyo.org/adservers/) | Yes | [McRae General Public License](https://pgl.yoyo.org/license/) | **No use that makes money**: remove it if Aspis ever costs something |
| [HaGeZi's DNS Blocklists](https://github.com/hagezi/dns-blocklists), Multi Light | Yes | [GPL-3.0](https://github.com/hagezi/dns-blocklists/blob/main/LICENSE) | |
| [URLhaus filter](https://gitlab.com/malware-filter/urlhaus-filter) | No | [CC0 and MIT](https://gitlab.com/malware-filter/urlhaus-filter#license), according to that project | Its data is from [URLhaus](https://urlhaus.abuse.ch/). The [terms of abuse.ch](https://abuse.ch/terms-of-use/) may ask commercial users for a paid plan |

## Asked by the app while an add-on is on, not shipped

**Skip Sponsors**:

Uses [SponsorBlock](https://sponsor.ajay.app/) data licensed under
[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). **No use that makes money**: remove Skip Sponsors, or ask
SponsorBlock's author, if Aspis ever costs something. `WebExtension/addon-sponsors.js` and `SponsorParts.swift` are our own code,
written from the [API documentation](https://wiki.sponsor.ajay.app/w/API_Docs).

**Show Dislikes**: uses the estimates of [Return YouTube Dislike](https://returnyoutubedislike.com/), which asks to be named with a link.
`WebExtension/addon-dislikes.js` and `VideoDislikes.swift` are our own code, written from its
[API documentation](https://returnyoutubedislike.com/docs/fetching).

**Better Titles** (in the source, but in no build): made for [DeArrow](https://dearrow.ajay.app/) data licensed under
[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/), so again **no use that makes money**. DeArrow's
[API terms](https://wiki.sponsor.ajay.app/w/API_Docs/DeArrow) do not cover browser extensions: **do not turn it on before its author has
allowed it.** `WebExtension/addon-titles.js` and `VideoTitles.swift` are our own code.

## Logo

`Aspis/Assets.xcassets/GitHub.imageset/github.svg` is GitHub's logo, a trademark of GitHub, Inc., from [Octicons](https://github.com/primer/octicons) (MIT). Aspis shows it
only on the link to its own page there, unchanged and in black or white, as [GitHub allows](https://github.com/logos). GitHub does not endorse Aspis.

## Made for Aspis

The other starter lists in `Storage/Resources/BundledLists` are short lists of well-known servers, written for Aspis.

uBlock Origin, EasyList, SponsorBlock and the other projects named here do not endorse Aspis.
