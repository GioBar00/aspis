# Contributing

Every change goes through a pull request, which becomes one commit. For anything larger, open an issue first. Be friendly and stick to the matter.

## Set up

You need Xcode 26 or later. Most of Aspis is in `Packages/AspisCore` and needs no signing. The tests take about half a minute and also open pages
in a real WebKit view:

```bash
swift test --package-path Packages/AspisCore
xcodebuild test -project Aspis.xcodeproj -scheme Aspis-Personal -destination 'platform=macOS'
```

The second line tests the app's services and view models, in `AspisTests`. It needs no signing either and starts no app.

`scripts/check-build.sh macos|ios personal|appStore` builds one variant without signing and checks it. GitHub runs the tests and all four builds for every
pull request, with Xcode 27. `scripts/launch-test.sh` starts an iPhone build in a simulator, which GitHub does not do: run it if you changed what happens at launch.
In a simulator Safari never says that a switch is on, so Debug builds come with simulated devices, such as one where everything works and one without a
connection. `scripts/try-scenario.sh` starts one and takes a picture. A new state of the app gets one too, in `Aspis/App/Scenario.swift`.

**To run Aspis on your own iPhone or in Safari on your Mac**, sign it with your own team:

1. Put `DEVELOPMENT_TEAM = YOURTEAMID` into `Config/Local.xcconfig`, which Git ignores.
2. Replace `dev.barbiero` with an ID of your own. It is in `Config/`, in Swift, JavaScript, the property lists and the Xcode project.
3. Your team needs the capabilities App Groups, Enhanced Security, iCloud (CloudKit) and, for the DNS Shield, Network Extensions and System Extension.
4. On the Mac, copy the finished app to `/Applications` before you turn on the DNS Shield: macOS loads its extension only from there.

## What to know about the code

- **The logic is in the package**, the app only shows it: no logic in views, and a view model for each page.
- **Nothing leaves the device** except into the user's own iCloud, if they turn sync on: no telemetry, no statistics, no crash reports, no server of ours.
- **Never run code from a filter list.** Lists choose a scriptlet by name and give it values; the code ships with Aspis.
- **Two variants**: `Config/Personal.xcconfig` and `Config/AppStore.xcconfig` say what each includes.
- **Texts are in seven languages**, and English in two spellings: `en` is British, `en-US` American. Give a new one an ID and add it to the catalogue in every language you can write, and say in the pull request which are
  missing.
- **Corners, distances and colours have names** in `Aspis/Shared/Design.swift`. Use the name, not the number.
- **The filter engine has [a repository of its own](https://github.com/GioBar00/aspis-engine)**: the parser, the compilers and the scriptlets. `Packages/AspisCore/Package.swift` names the version.
- **When the compiled rules change**, a test fails. If you meant to change them, raise `ownPart` in `CompiledRulesRevision.swift` (a new engine does it by itself) and copy the new
  values into the test, so that installed copies compile their rules again.
- Write for people: say in `CHANGELOG.md` in a line what a user notices.

**A new filter list** goes into `FilterListCatalog.all`. Check that its licence allows the use, and name it in `THIRD_PARTY_NOTICES.md` and in
`Aspis/Features/Settings/Help/HelpView.swift`.

**A new scriptlet**, or another change to what Aspis understands of a list, goes into [the engine](https://github.com/GioBar00/aspis-engine). Its `CONTRIBUTING.md` says how, and how to try a change here before it
has a version. To use a new version, raise it in `Packages/AspisCore/Package.swift`, let Xcode and `swift build` resolve it (both files `Package.resolved` change), and run `scripts/refresh-scriptlet-snapshot.sh --render-only`, which copies the
scriptlets into `WebExtension/page-scriptlets.js`. Never edit that file itself.

## Licence of contributions

What you contribute is licensed like the rest of the code: GPL-3.0-or-later with the additional terms in [COPYRIGHT.md](COPYRIGHT.md),
including the permission to use app stores. You keep your copyright. There is no agreement to sign.

- Contribute only what you may license this way. If you port code from another project, say so in the file and in
  `THIRD_PARTY_NOTICES.md`. If an AI wrote larger parts, say so in the pull request and check that nothing is copied.
- Start each new source file with the notice that the others have.
- Ask before you draw something. The icons and artwork are not under the GPL ([ARTWORK.md](ARTWORK.md)), so we have to agree on the
  licence of a new picture first.
