# Third-party notices

The code of Aspis is under the GNU GPL, version 3 or later ([COPYRIGHT.md](COPYRIGHT.md)). This file lists what comes from others. The
same projects are in the app under Settings → Acknowledgements (`Aspis/Features/Settings/Help/HelpView.swift`) and in
`WebExtension/NOTICE.txt`, which ships with Aspis: Extra: change them together.

Aspis uses one library of others, Sparkle, and only on the Mac outside the App Store. Its filter engine is [a repository of its own](https://github.com/GioBar00/aspis-engine), under the same terms. It uses no third-party font or image. Its icons and artwork are its own and not under the GPL: [ARTWORK.md](ARTWORK.md).

## Shipped inside the app

### Sparkle

Installs new versions of Aspis on the Mac ([Sparkle](https://sparkle-project.org) 2.11.1, unchanged, from its own release). Not in the versions for the App
Store and the iPhone. Copyright © 2006-2017 Andy Matuschak, Elgato Systems GmbH, Kornel Lesiński, Mayur Pawashe and others. MIT, with parts under similar
licences: the full text is in `Aspis/Sparkle-LICENSE.txt` and in the app. Source: <https://github.com/sparkle-project/Sparkle>

### uBlock Origin

- **Code**: `WebExtension/page-scriptlets.js`, made from the files in `Scriptlets` of [the engine](https://github.com/GioBar00/aspis-engine), contains functions ported from uBlock Origin's
  scriptlets, changed for Aspis in 2026. The list of safe cookie values there and in the engine's `ScriptletGroup+Storage.swift` is uBlock Origin's too. The names, arguments and
  behaviour of all scriptlets follow uBlock Origin's, so that its lists work.
  Copyright © 2019-present Raymond Hill and contributors. GPL-3.0-or-later. Source: <https://github.com/gorhill/uBlock>
- **Rules**: most of `WebExtension/snapshot/` is generated from the uBlock filters; the versions are in `index.json`. The YouTube
  rules in `Packages/AspisCore/Sources/AspisCore/Storage/Resources/BundledLists/starter-extra.txt` and the player parameters in
  `WebExtension/scriptlets-youtube.js` also come from them.
  Copyright © the uBlock Origin contributors. GPL-3.0. Source: <https://github.com/uBlockOrigin/uAssets>

### Mozilla Firefox

`google-ima.js` of the engine, which is also in `WebExtension/page-scriptlets.js`, stands in for Google's program for video ads. Parts of it follow Firefox's stand-in,
as changed for uBlock Origin. By Mozilla and contributors. [MPL-2.0](https://mozilla.org/MPL/2.0/), which allows its use in a work under the GPL.
Source: <https://github.com/gorhill/uBlock/blob/master/src/web_accessible_resources/google-ima.js>

### AdGuard filters: Base, Mobile Ads, Social Media, annoyances, and those for eleven languages

Most of their scriptlet rules are in the same snapshot. By the AdGuard team. GPL-3.0.
Source: <https://github.com/AdguardTeam/AdguardFilters>

### EasyList, EasyPrivacy, and EasyList's lists against annoyances

About 2,500 scriptlet rules of the cookie list and a few of the others are in the same snapshot.
By the EasyList authors (<https://easylist.to/>). GPL-3.0-or-later or CC BY-SA 3.0 or later, as you choose; Aspis uses them
under the GPL. [Licence](https://easylist.to/pages/licence.html)

The rules from uBlock Origin and AdGuard are under version 3 of the GPL, without "or later". Whoever passes on Aspis: Extra with the
snapshot does so under version 3.

## Downloaded by the app, not shipped

| List | On by default | Licence | Conditions |
|---|---|---|---|
| [uBlock filters](https://github.com/uBlockOrigin/uAssets) | Yes, except Other Annoyances and Local Network | [GPL-3.0](https://github.com/uBlockOrigin/uAssets/blob/master/LICENSE) | |
| [EasyList, EasyPrivacy](https://easylist.to/) and EasyList's lists against annoyances | Yes, of the last only Cookie Notices | [GPL-3.0-or-later or CC BY-SA 3.0 or later](https://easylist.to/pages/licence.html) | Name the EasyList authors |
| [AdGuard filters](https://github.com/AdguardTeam/AdguardFilters): Base, Mobile Ads, Social Media, annoyances, and eleven languages | Mobile Ads, and those for the languages of the device | [GPL-3.0](https://github.com/AdguardTeam/AdguardFilters/blob/master/LICENSE) | |
| [Peter Lowe's list](https://pgl.yoyo.org/adservers/) | Yes | [McRae General Public License](https://pgl.yoyo.org/license/) | **No use that makes money**: remove it if Aspis ever costs something |
| [HaGeZi's DNS Blocklists](https://github.com/hagezi/dns-blocklists), Multi Light | Yes | [GPL-3.0](https://github.com/hagezi/dns-blocklists/blob/main/LICENSE) | |
| [URLhaus filter](https://gitlab.com/malware-filter/urlhaus-filter) | No | [CC0 and MIT](https://gitlab.com/malware-filter/urlhaus-filter#license), according to that project | Its data is from [URLhaus](https://urlhaus.abuse.ch/). The [terms of abuse.ch](https://abuse.ch/terms-of-use/) may ask commercial users for a paid plan |

### Lists of single authors

All off by default. Those for a language are turned on where the device uses it. Aspis: Extra contains no rules of them. Most are downloaded as
[AdGuard's copies](https://github.com/AdguardTeam/FiltersRegistry), in uBlock Origin's syntax.

| List | Licence |
|---|---|
| [ABPindo](https://github.com/ABPindo/indonesianadblockrules) | [GPL-3.0-or-later or CC BY-SA 3.0 or later](https://github.com/ABPindo/indonesianadblockrules/blob/master/LICENSE) |
| [ABPVN List](https://abpvn.com/) | [GPL-3.0](https://github.com/abpvn/abpvn/blob/master/LICENSE) |
| [AdBlockID](https://github.com/realodix/AdBlockID) | [GPL-3.0](https://github.com/realodix/AdBlockID/blob/main/LICENSE) |
| [Adblock List for Albania and Kosovo](https://github.com/AnXh3L0/blocklist) | [Unlicense](https://unlicense.org/) |
| [Bulgarian List](https://stanev.org/abp) | None named |
| [Dandelion Sprout's Nordic Filters](https://github.com/DandelionSprout/adfilt) | [Dandelicence](https://github.com/DandelionSprout/adfilt/blob/master/LICENSE.md) |
| [Dandelion Sprout's Serbo-Croatian Filters](https://github.com/DandelionSprout/adfilt) | [Dandelicence](https://github.com/DandelionSprout/adfilt/blob/master/LICENSE.md) |
| [EasyList Czech and Slovak](https://github.com/tomasko126/easylistczechandslovak) | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| [EasyList Hebrew](https://github.com/easylist/EasyListHebrew) | [GPL-3.0-or-later or CC BY-SA 3.0 or later](https://easylist.to/pages/licence.html) |
| [EasyList Lithuania](https://github.com/EasyList-Lithuania/easylist_lithuania) | [GPL-3.0](https://www.gnu.org/licenses/gpl-3.0.html) |
| [EasyList Thailand](https://github.com/easylist-thailand/easylist-thailand) | [Apache-2.0](https://github.com/easylist-thailand/easylist-thailand/blob/master/LICENSE) |
| [Estonian List](https://github.com/sander85/uBO-et) | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| [Adblock List for Finland](https://github.com/finnish-easylist-addition/finnish-easylist-addition) | [Unlicense](https://unlicense.org/) |
| [Frellwit's Swedish Filter](https://github.com/lassekongo83/Frellwits-filter-lists) | [GPL-3.0](https://github.com/lassekongo83/Frellwits-filter-lists/blob/master/LICENSE) |
| [Greek AdBlock Filter](https://github.com/kargig/greek-adblockplus-filter) | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| [Hufilter](https://hufilter.hu) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| [Icelandic ABP List](https://adblock.gardar.net) | None named |
| [IndianList](https://github.com/mediumkreation/IndianList) | [GPL-3.0-or-later or CC BY-SA 3.0 or later](https://easylist.to/pages/licence.html) |
| [List-KR and Others](https://github.com/FilteringDev/filterslists-KO) | [GPL-3.0](https://github.com/FilteringDev/filterslists-KO/blob/master/LICENSE) |
| [Latvian List](https://github.com/Latvian-List/adblock-latvian) | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| [Liste AR](https://github.com/easylist/listear) | [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) |
| [Macedonian adBlock Filters](https://github.com/DeepSpaceHarbor/Macedonian-adBlock-Filters) | [MIT](https://github.com/DeepSpaceHarbor/Macedonian-adBlock-Filters/blob/master/LICENSE) |
| [Persian Blocker](https://github.com/MasterKia/PersianBlocker) | [AGPL-3.0](https://github.com/MasterKia/PersianBlocker/blob/main/LICENSE) |
| [Raajje AdList](https://github.com/lonum1rus/Raajje-AdList) | [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/) |
| [ROad-Block Light](https://github.com/tcptomato/ROad-Block) | [MIT](https://github.com/tcptomato/ROad-Block/blob/master/LICENSE) |
| [Slovenian List](https://github.com/betterwebleon/slovenian-list) | [Unlicense](https://unlicense.org/) |
| [Legitimate URL Shortener](https://github.com/DandelionSprout/adfilt) | [Dandelicence](https://github.com/DandelionSprout/adfilt/blob/master/LICENSE.md) |
| [Dandelion Sprout's Anti-Malware List](https://github.com/DandelionSprout/adfilt) | [Dandelicence](https://github.com/DandelionSprout/adfilt/blob/master/LICENSE.md) |
| [Phishing URL Blocklist](https://gitlab.com/malware-filter/phishing-filter) | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Its [data](https://gitlab.com/malware-filter/phishing-filter#license) is from PhishTank, OpenPhish and IPThreat |
| [KAD — Anti-Scam](https://kadantiscam.netlify.app) | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |
| [Stevo's AI Blocklist](https://github.com/Stevoisiak/Stevos-AI-Blocklist) | [MIT](https://github.com/Stevoisiak/Stevos-AI-Blocklist/blob/main/LICENSE.txt) |

Two lists name no licence. Their authors publish them for ad blockers to subscribe to, and Aspis only does that: it passes no copy on.

Raajje AdList and the data of OpenPhish in the phishing list ([terms](https://openphish.com/terms.html)) allow **no use that makes money**: remove both lists if Aspis ever costs something.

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
