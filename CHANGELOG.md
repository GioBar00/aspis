# Changelog

What changed for people who use Aspis. Version numbers follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

- **Far fewer cookie banners**: Aspis now also uses EasyList's cookie list, with about 28,000 rules, ten times as many as before. For thousands of
  websites it saves an answer before the banner can appear.
- **"Pop-ups" also covers EasyList's lists** against newsletters, requests for notifications, chat windows and other distractions. New in Filters, all
  off at first: share buttons, AI widgets, and more tracking codes in links.
- **Cookie banners on over a thousand more websites are answered**, where hiding them was not enough. If a banner has a button such as "Reject
  all", Aspis: Extra presses that one, as on YouTube. On some websites there is only "Accept".
  "Answer Cookie Banners" in Advanced Mode switches it off.
- **More rules of the filter lists work**, about 770 of the 1,150 that Aspis had to leave out: against pages that detect ad blockers, windows that
  open by themselves, ads inside videos and dialogs in the way. So do those for all websites with one ending, such as `.pl`. What
  is left would mostly run code from a list, which Aspis never does.
- **Rules in AdGuard's own writing work**, and rules with several conditions, for websites that keep changing their name, and for frames inside a website. Of
  almost 12,000 rules that Aspis left out of 70 filter lists, it now uses about 7,000.
- Fixed: some hiding rules with conditions looked in the wrong place of the page, and hid nothing or too much.
- **Fewer websites notice that an ad was blocked**: Aspis: Extra lets the page believe that a blocked script, image or request arrived, where a
  filter list asks for it. It also takes scripts out of a page before they run. "Replace Blocked Files" and "HTML Filters" in Advanced Mode
  switch these off.
- **Videos play on more websites whose player waits for an ad**: about 400 websites need Google's ad program, which the lists block. Aspis: Extra
  now gives the player a stand-in that says the ad is over. There are others for Google's and Amazon's ad scripts, Google Analytics, and blocked
  videos and sounds.
- **"Website Not Working?"** in the Aspis button in Safari. It leaves out one part of Aspis after another on that website and asks whether it works
  now. Only the part that breaks it stays off there. If Aspis is not the reason, everything goes on again.
- **Switches for single websites**: ads, trackers, cookie banners and more can be off on one website and stay on everywhere else.
- **The Aspis button in Safari is grey** on websites where Aspis is paused, and while blocking is off. Safari showed it in blue then.
- **Links that add a filter list**, as on filterlists.com, open Aspis with the list filled in. You decide whether to add it. Filters are part of
  Advanced Mode.
- **Three more add-ons**, all off at first. *Do Not Sell My Data* tells every website not to sell or share your data (Global Privacy Control).
  *Google Without AI* shows only links when you search. *Shorts as Videos* opens YouTube Shorts in the normal player.
- **New add-on: Allow Copy and Paste.** You can select, copy and paste text on websites that try to stop you. It is off at first.
- **New add-on: Quiet YouTube.** Hides Shorts, suggested videos, comments or the videos on the home page, as you choose. It is off at first.
- **New add-on: Fixed Video Quality.** YouTube starts each video in the quality you choose. It is off at first.
- **New add-on: Apple's Video Controls.** Videos on websites get Safari's own buttons instead of the website's. It is off at first.
- **Redirects of your own** in Advanced Mode, under Websites: open another address instead of the one you go to, for example Wikipedia's website for
  computers instead of the one for phones.
- **A pause can end by itself**: after an hour or until tomorrow. In the Aspis button in Safari, under Websites and in Shortcuts.
- **Copy Clean Link** in the Aspis button in Safari copies the page's link without tracking codes. In Shortcuts: Remove Tracking from Link.
- **Report a website**: when "Website Not Working?" has found the part, you can open a report on GitHub that is filled in already. You read it and send it.
- **A filter list from a file**: "Add a List" in Advanced Mode also takes a file. Aspis keeps a copy on the device.
- **New add-on: Stop Autoplay.** Videos on websites start only when you press play. It is off at first, and can be off on single websites.
- **New add-on: Picture in Picture.** The Aspis button in Safari puts the video of a page into a small window. It is off at first.
- **Your rules say what is wrong**: each line without effect has its reason, and a tap selects it. Scriptlets Aspis does not have are found too.
- **Better with very large text and VoiceOver**: names in Filters and buttons under Websites have enough room, and VoiceOver goes to the question of
  "Website Not Working?".
- **Hide several parts of a page in one go**: the panel stays open until you press Done, and Undo brings the last part back.
- **Search in Filters**: finds a filter list by its name, its purpose or its language.
- **Fewer ads on websites in over 50 languages**, from Italian, German and Japanese to Swedish, Korean, Hindi and Arabic. Aspis turns on the list for
  each language of the device. All of them are in Filters, under Languages.
- **"Pop-ups" also hides Google's sign-in window** and invitations to open an app, with two of AdGuard's lists. New in Filters, all off at first: AdGuard's
  main list, its lists for cookie banners, share buttons and widgets, and lists against malware, phishing, AI features and tracking codes in links.
- **A rule that hides a part only by its place in the page is left out.** Some of the lists emptied whole pages that way.
- **Fewer ads in new windows and hidden workers** on about 40 websites, where a filter list gives a page a content policy.
  "Page Policies" in Advanced Mode switches it off.
- **Websites can be kept out of your home network**: a new list under Filters, Security, stops them from reaching the router, a printer or an app on
  this device. It is off at first, because a few websites need that.
- **Links lead straight to their page**: about 250 kinds of links go through a page that counts clicks, as in many emails and shops. Aspis: Extra
  opens the page behind them instead. "Skip Tracking Pages" in Advanced Mode switches it off.
- **Help, What Is New, Privacy and Acknowledgements are in the settings on the Mac too**, as on iPhone and iPad. The Help menu opens them there.
- **The list of pages stays visible on an iPad held upright**, in Settings, Filters and DNS Shield. Before, it was behind the button at the top left.
- Fixed: if Aspis: Extra was allowed only on some websites, Safari also asked about pages that merely contain a part of one, such as a video.
- Fixed: a blocker that was off in Safari while the rules changed kept its old rules after it was turned on again.
- Fixed, on Apple Vision Pro: the popup of Aspis: Extra in Safari was too narrow to read.

## [1.2.3] - 2026-12-28

- **Explanations stand at the switch they are about**: in the settings for updates, and for Aspis: Extra in Advanced Mode.
- **The licence page** shows Aspis's own notice and additional terms first, and the GPL with its titles and line breaks.
- **The Rule Helper asks for the website** when the description does not name it. Before, even its own examples found no rule without it.
- **The DNS Shield mentions any other VPN that is on**, on iPhone and iPad, with the same words for all of them.
- **Another Service** for DNS gets the tick when it is in use, not while you type its address.
- **Apple's Enhanced Security is on**: iOS and macOS close Aspis rather than let someone misuse a memory fault in it.
- Fixed: with the DNS Shield on, websites could fail to open for a minute after many lookups at once, as when a browser opens many tabs.
- Fixed, on the Mac: after an update, the DNS Shield could be on but out of Aspis's reach, so it showed "On, but Not Working".
- Fixed: the row "Block Ads in Other Apps" had a tick also when the blocking was on but did not work. Now it shows a warning.
- Fixed, on the Mac: the window Add Filter List was cut off at the sides.
- Fixed, on the Mac: the main button could not be read while another app was in front, as during the setup in Safari.
- Fixed, on the Mac: long page titles pushed the tabs aside. The title is now at the top of the page.
- Fixed, on the Mac: two texts said "tap".
- Fixed, on iPhone and iPad: the lines between the rows of Switches in Safari.
- Fixed, on iPhone and iPad: the keyboard covered the answers of the Rule Helper and of Fix a Website.

## [1.2.2] - 2026-12-26

- **Turning Aspis back on** shows the tick only when Safari has loaded the rules, and says "Loading Protection…" until then instead of "Updating Protection…".
- **An update says how far it is**: how many lists are checked, and when the rules are being prepared.
- **The link to Advanced Mode** in Aspis: Extra lights up its switch for a moment.
- **Aspis says when a newer version of itself is available.** Once a day, the version from the App Store asks Apple, and the Mac version from GitHub asks
  GitHub. You can turn it off. An Aspis you built yourself asks nobody.
- **The Mac version from GitHub updates itself**: click Install and Reopen, and Aspis downloads the new version, checks its signature, and opens again.
- **Notify Me When Protection Stops** says what it tells you, and on the Mac that Aspis has to be open for it.
- Fixed, on iPhone and iPad: that notification also comes while automatic updates are off.
- Fixed, on the Mac: the chosen entry of a menu has the colour of your theme. It was always teal.

## [1.2.1] - 2026-12-24

- **Settings, Filters and DNS Shield are laid out like the system's own settings**: one list of pages on iPhone, and on iPad and an open iPhone Duo the page
  beside it. The colours and updates are now in General.
- **The system's own switches and buttons** instead of ones of our own.
- **iPhone Duo**: when it is open and wider than high, the shield and the buttons lie on the crease.
- **Help and Privacy** in the settings has the way to Aspis on GitHub, and the privacy page a link to the privacy policy.
- The version for the Mac App Store has the DNS Shield.
- Fixed: small flaws in the shield's animation, such as marks beside the shield and letters that were not in the middle.

## [1.2.0] - 2026-12-24

- **The source code is public**, under the GPL as before. The name, the icons and the artwork are not included, and versions of Aspis may be in
  app stores only if they make no money: see `COPYRIGHT.md` and `ARTWORK.md`.
- **Better Titles is off in every build** until DeArrow's author has allowed it for browser extensions.
- Fixed: the privacy page in the app says that Aspis: Extra sends something for each add-on that is on, not only for Skip Sponsors.
- Fixed: the connections Aspis shows to Little Snitch name HaGeZi's list.
- **Sync your settings with iCloud**, if you turn it on. Paused websites and the colour have switches of their own, and earlier settings can be brought back.
- **Reset all settings**, or only those of Advanced Mode. A short line below the switch says when changes from Advanced Mode still apply while it is off.
- **A notification when protection stops**, if you turn it on: when Safari has switched off a part of Aspis. There are no others.
- **Turn Aspis on and off** with Siri and in the Shortcuts app. **What Is New** is shown once after an update, and stays in the settings.
- In Advanced Mode, **Use My Own Rules and Lists** shows quickly whether one of them breaks a website, technical details can be copied for a message
  about a fault, and Aspis suggests the domain of your home or company network.
- **Cancel an update** that takes long, and see how far it is. Slow connections get more time, and changes no longer wait for a running update.
- While rules are updated, the main page says so instead of "You're Protected", and that Safari keeps blocking meanwhile.
- **Add a rule without knowing how rules are written**: Your Rules has a form to block, allow or hide something. It also names the lines that have no effect,
  and shows Safari's version of your rules in full, like code.
- In the DNS Shield, a `*` in a domain stands for any characters, as in `ads*.example.com`. Its page says when your network uses a domain of its own.
- Cloudflare is now the DNS Shield's default service, and Quad9 fills in for it. If you already use Aspis, your service stays as it is.
- Mac: the settings window is wide enough for the titles in its sidebar and shows the version there, and buttons that delete something are red.
- **A much larger shield** on the main page, a livelier colour behind it in light mode, and the time of the last update below its button.
- **English (US)** is a language of its own.
- **Tidier pages**: the Ads tile uses its whole row, setup names the switches that are still off, and Your Rules can discard changes.
- **Clearer texts**: warnings now call blocking in other apps by the name of its switch, and less is written in technical words.
- **Easier to use** with VoiceOver, Switch Control, very large text and the keyboard, also when hiding part of a page.
- The Filters page has no update button of its own any more. Update Now on the main page does the same.
- **Use Cellular Data** replaces Prefer Wi-Fi on iPhone and iPad. Automatic updates now always respect Low Data Mode.
- Fixed: the DNS Shield uses its backup service when the chosen one refuses to answer, as some do in whole countries.
- Fixed: Download All Lists Again really downloads them, and so repairs a damaged list.
- Fixed: a change made during an update or while other rules were being prepared could get lost until Aspis was opened again.
- Fixed: a tap on a tile that is partly on turns all of it on, not off.
- Fixed: Aspis no longer calls every other VPN Tailscale.
- Fixed: a rule or list you add counts at once, even if you had turned off your own rules.
- The number on the button in Safari has the colour you chose for Aspis.

## [1.1.0] - 2026-12-23

- **Add-ons for YouTube in Safari**, off until you turn them on: Skip Sponsors and Show Dislikes.
- **A switch for all blocking**, in the app, in the Mac's menu bar and behind the Aspis button in Safari. On a foldable iPhone, close it a
  little and open it again.
- **A new main page**, with a tile for each thing Aspis blocks and a large card for ads in other apps. The settings are tidier.
- **Two more filter lists** against ads in apps and on websites made for phones.
- **Fixes for YouTube arrive with the filter lists**, mostly without a new version of Aspis.
- **Updates are more than twice as fast**, and Update Now always looks for new rules.
- Aspis notices when Safari switches off its extensions, and says so.
- Many fixes, among them: Google's cookie page no longer stays empty, and the Mac's DNS Shield starts reliably after an update.

## [1.0.2] - 2026-12-22

- Fixed: the Mac's DNS Shield could stay off after an update. Small fixes for iOS 18.

## [1.0.1] - 2026-12-22

- **A simpler app**, with an advanced mode for filter lists, your own rules and technical details.
- **Seven languages**, four colour themes, a new icon, a moving shield, Siri and Shortcuts, and help and privacy pages.
- Mac: tabs, a settings window and a panel in the menu bar.

## [1.0.0] - 2026-12-14

- The first version: five content blockers and Aspis: Extra for Safari, the DNS Shield for other apps, the Rule Helper, and filter lists that
  update by themselves.
