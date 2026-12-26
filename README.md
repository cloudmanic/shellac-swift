# Shellac

**The finish coat for your shells.** Website and download: **[shellacapp.com](https://shellacapp.com)**

A native Mac, iPhone and iPad app for [Herdr Core](https://github.com/herdrdev/herdr-core). It
groups your terminals into projects, spaces, tabs and split panes. The terminals run in Herdr
Core, so they keep running when the app is closed.

## Sponsored by Harbor

Shellac is sponsored by [Harbor](https://harbor.my). Harbor makes Shellac possible, and is the
reason it is free and open source.

## Run it

```sh
scripts/build.sh Release
open "build/Build/Products/Release/Shellac.app"
```

The build is signed with the Developer ID certificate and the profile in `signing/`, because
iCloud works only in an app that Apple's profile covers. `SIGN=0 scripts/build.sh` builds
without the certificate; that app keeps its key in a file and does not share its machine list.

### iPhone and iPad

```sh
xcodegen generate
xcodebuild -project Shellac.xcodeproj -scheme ShellacMobile -derivedDataPath build-ios \
  -skipPackagePluginValidation -destination "platform=iOS Simulator,name=iPhone 17 Pro" build
```

To send a build to TestFlight, run `scripts/testflight.sh` with `ASC_KEY` (path to the App
Store Connect `.p8`), `ASC_KEY_ID` and `ASC_ISSUER` set.

## Name and icon

Shellac is the glossy last coat on wood, and the word "shell" is in it: the app is the finish
coat for your shells. `design/BRAND.md` holds the icon idea, the colors and the words of the
theme. `design/icon.png` is the icon art; `swift scripts/make-icon.swift` makes every icon
size from it.

## Keys and machines

The Mac, iPhone and iPad apps sign in to each machine with one SSH key of their own. The key
is kept in the person's iCloud Keychain, so every device holds the same one. A machine lets
the apps in when the key is in its `~/.ssh/authorized_keys`.

The first time, the app adds the key to the machine. The Mac app signs in with the Mac's own
`ssh` to do it. When that does not work, and on iPhone and iPad, the app asks for the
account's password, uses it for that one sign-in, and does not keep it.

The machine list is shared through iCloud too: a machine added, changed or removed on one
device is the same on the others. So are the order of the projects and the projects that
have no spaces yet.

For a test run of a debug build, `SHELLAC_CLOUD_FILE` names a file that stands in for
iCloud, and `SHELLAC_KEY_FILE` names a file that holds the key. A run with
`SHELLAC_HOME` set uses neither iCloud nor the keychain.

## Answer buttons and the Shellac skill

An agent can show buttons, such as "Merge", or "Yes" and "No". A press sends the button's text
to the agent as the person's next message. The buttons are a label named `shellac.buttons` on
the terminal in Herdr Core, a JSON list of texts, so every device that shows the terminal shows
them. There are 4 buttons at most, with 30 letters at most in each. The apps take the buttons
away when one is pressed, when the person sends a message, and when the agent starts a new turn.

Claude Code learns this from the skill in `skills/shellac`. When a machine does not have the
skill, or has an old version, the apps ask the person and then put these on the machine:

- `~/.claude/skills/shellac/` has the skill and its script, `buttons.sh`.
- `~/.claude/rules/shellac.md` is `rule.md`, a short text that Claude Code reads in every
  session. Without it, Claude Code uses the skill rarely, because it leaves out skill
  descriptions when there are many skills.

The script does nothing in a terminal that is not in Shellac. After a change to the skill, raise
`version` in `SKILL.md`, or no machine gets the change.

For a test run of a debug build, `SHELLAC_SKILL_HOME` names a folder that stands in for the home
folder the skill goes in.

## Layout

| Path | What it is |
|---|---|
| `ShellacKit/` | Swift package: Core protocol, connection, SSH, layout, worktrees, chat reader, themes, config. No UI. |
| `App/Shellac/` | The Mac app (SwiftUI + SwiftTerm). |
| `App/ShellacMobile/` | The iPhone and iPad app. |
| `App/Shared/` | Views both apps use: chat messages, the slash command list, theme helpers. |
| `skills/shellac/` | The skill that tells Claude Code what it can do in Shellac. The apps carry it. |
| `scripts/` | Build, release, icon and test-driver scripts. |
| `site/` | The download page. |
| `docs/build-plan-v1.md` | The version 1 plan. |

## Where things are kept

- `~/.shellac/config/` — settings and the machine list. Safe to put in Git.
- `~/.shellac/cache/` — window state. Not for Git.
- `~/.shellac/worktrees/<repo>/<branch>` — worktrees, on the machine that owns the repo.
- The layout of each machine is a document named `shellac` in that machine's Herdr Core.

## Tests

```sh
cd ShellacKit && swift test
```

The live tests start their own Core sessions (`shellac-test`, `shellac-test-ssh`) and never touch the
default one. The SSH test is skipped when `ssh localhost` does not work by key.

## Test driver

A Debug build can be driven from a file, which is how the UI is checked without a person:

```sh
scripts/dev-run.sh /some/empty/folder      # starts the app with its own settings folder
echo "space Demo|Web|/tmp" >> /some/empty/folder/cache/debug-commands
scripts/dev-shot.sh /some/empty/folder /tmp/shot.png
```

The commands are listed in `App/Shellac/Support/DebugBridge.swift`. Release builds do not
contain the driver.

## Release

To release the Mac app, run the **Release Mac app** action on GitHub (Actions → Release Mac
app → Run workflow) with the new version, such as `1.0.2`. It builds, signs and notarizes the
app, and publishes `Shellac.zip` and the update feed as the public release `mac-v<version>`,
which also makes the tag. Turn off "Publish" to build and notarize only, as a test.

- Download link for the website: <https://github.com/cloudmanic/shellac-swift/releases/latest/download/Shellac.zip>
- Update feed the app reads: <https://github.com/cloudmanic/shellac-swift/releases/latest/download/appcast.xml>

Both links follow GitHub's "latest" release, so make any other release (such as an iPhone
one) with "latest" turned off: `gh release create … --latest=false`.

The action needs these repository secrets: `MAC_CERTIFICATE_P12` (the Developer ID
Application certificate and key, base64), `MAC_CERTIFICATE_PASSWORD`, `NOTARY_KEY_P8`,
`NOTARY_KEY_ID`, `NOTARY_ISSUER` (an App Store Connect API key) and `SPARKLE_UPDATE_KEY`.

To build a release on this Mac instead:

```sh
VERSION=1.0.2 scripts/release.sh                 # signed, notarized zip and update feed in dist/
VERSION=1.0.2 scripts/release.sh --no-notarize   # the same, without Apple's check
```

Notarizing needs `NOTARY_KEY` (path to the App Store Connect `.p8`), `NOTARY_KEY_ID` and
`NOTARY_ISSUER`. The signing keys are in `~/.config/shellac/` and are not in this repo.

## License

Shellac is under the MIT License. See [LICENSE](LICENSE). Highlight.js, in
`App/Shared/Resources/`, keeps its own BSD license, in `highlight.js-LICENSE.txt`.
