# Herdr Plus

A native Mac app for [Herdr Core](https://github.com/herdrdev/herdr-core). It groups your
terminals into projects, spaces, tabs and split panes. The terminals run in Herdr Core, so
they keep running when the app is closed.

## Run it

```sh
scripts/build.sh Release
open "build/Build/Products/Release/Herdr Plus.app"
```

Herdr Core (`hc`) must be installed on this Mac, and on each remote machine.

### iPhone and iPad

```sh
xcodegen generate
xcodebuild -project HerdrPlus.xcodeproj -scheme HerdrPlusMobile -derivedDataPath build-ios \
  -skipPackagePluginValidation -destination "platform=iOS Simulator,name=iPhone 17 Pro" build
```

To send a build to TestFlight, run `scripts/testflight.sh` with `ASC_KEY` (path to the App
Store Connect `.p8`), `ASC_KEY_ID` and `ASC_ISSUER` set.

The app connects to each machine with SSH code of its own. It makes a key on the device, and
a machine lets it in when that key is in the machine's `~/.ssh/authorized_keys`.

## Layout

| Path | What it is |
|---|---|
| `HerdrKit/` | Swift package: Core protocol, connection, SSH, layout, worktrees, chat reader, themes, config. No UI. |
| `App/HerdrPlus/` | The Mac app (SwiftUI + SwiftTerm). |
| `App/HerdrPlusMobile/` | The iPhone and iPad app. |
| `App/Shared/` | Views both apps use: chat messages, the slash command list, theme helpers. |
| `scripts/` | Build, release, icon, license and test-driver scripts. |
| `site/` | The download page. |
| `server/` | The license server (Go). Takes a paid Stripe session and shows the license key. |
| `docs/build-plan-v1.md` | The version 1 plan. |

## Where things are kept

- `~/.herdr-plus/config/` — settings and the machine list. Safe to put in Git.
- `~/.herdr-plus/cache/` — window state. Not for Git.
- `~/.herdr-plus/worktrees/<repo>/<branch>` — worktrees, on the machine that owns the repo.
- The layout of each machine is a document named `herdr-plus` in that machine's Herdr Core.

## Tests

```sh
cd HerdrKit && swift test
```

The live tests start their own Core sessions (`hptest`, `hptest-ssh`) and never touch the
default one. The SSH test is skipped when `ssh localhost` does not work by key.

## Test driver

A Debug build can be driven from a file, which is how the UI is checked without a person:

```sh
scripts/dev-run.sh /some/empty/folder      # starts the app with its own settings folder
echo "space Demo|Web|/tmp" >> /some/empty/folder/cache/debug-commands
scripts/dev-shot.sh /some/empty/folder /tmp/shot.png
```

The commands are listed in `App/HerdrPlus/Support/DebugBridge.swift`. Release builds do not
contain the driver.

## Release

```sh
scripts/release.sh                 # signed, notarized zip and update feed in dist/
scripts/release.sh --no-notarize   # the same, without Apple's check
swift scripts/make-license.swift <email>   # makes a license key
```

Notarizing needs `NOTARY_KEY` (path to the App Store Connect `.p8`), `NOTARY_KEY_ID` and
`NOTARY_ISSUER`. Raise the version in `project.yml` first. To publish, upload the zip to
`https://herdrplus.com/downloads/` and `dist/appcast.xml` to `https://herdrplus.com/appcast.xml`.

The signing keys are in `~/.config/herdr-plus/` and are not in this repo.
