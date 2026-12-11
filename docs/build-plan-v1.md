<!--
  build-plan-v1.md
  Created: 2026-12-10
  Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
-->

# Herdr Plus — Version 1 Build Plan

Herdr Plus is a native Mac app. It is a client for Herdr Core (`hc`), which runs on each machine and keeps the terminals alive. Version 1 is Mac only. iPhone and iPad come later and reuse the same core code.

## 1. Decisions already made

| Topic | Decision |
|---|---|
| Platform for v1 | macOS only. Native Swift. |
| How it is sold | Direct from a website, one-time purchase. Not in the Mac App Store. |
| Connection | The app runs the Mac's own `ssh` program. No helper program. No Mosh. No app-installed key. |
| Reconnect | The app reconnects by itself. It shows a loading indicator. It never asks for a password or passphrase. |
| Structure | Project > Space > Tab > Panels. A worktree is a child space. |
| Projects across machines | Yes. A project is a name. Spaces on different machines with the same project name show together. |
| Where the layout is saved | In each machine's Core storage box (a Core "document"), in our own format. |
| Our folder | `~/.herdr-plus/`, always with subfolders. |
| Chat mode | Version 2. |
| Themes | Light, dark, and system in v1. Every visual value comes from a theme, so custom themes are possible later. |

## 2. What version 1 does

**In:**
- Add machines and connect to them over SSH. The local Mac is also a machine.
- Real terminals: type, paste, scroll back, resize, copy, click links, paste images.
- Projects, spaces, tabs, and split panels.
- Worktrees: create, open, remove.
- Agent status (working, blocked, done, idle, error) and Mac notifications.
- Light, dark, and system themes.
- Settings, keyboard shortcuts, command palette.
- Signed download, automatic updates, license key.

**Out (later versions):**
- Chat mode.
- iPhone and iPad.
- Mosh, app-installed key, background helper.
- Theme editor and custom themes.
- Herdr's own device network (not released, not documented).

## 3. How it is built

The app is split into small Swift packages. Everything except the last two has no Mac-only code, so the iPhone app can reuse it.

| Package | Job |
|---|---|
| `HerdrProtocol` | Speaks Core's language: JSON-RPC messages and the binary frames for terminal streams. Generated and checked against `hc schema`. |
| `HerdrTransport` | Carries the bytes. v1 has one carrier: a child process. `ssh <host> hc connect` for remote, `hc connect` for local. The iPhone later adds a second carrier. |
| `HerdrSession` | One live connection per machine. Handshake, event subscription, reconnect with back-off, connection state. |
| `HerdrLayout` | The Project > Space > Tab > Panel model. Reads and writes the Core document. Merges all machines into one tree. |
| `HerdrWorktrees` | Runs the git commands on the remote machine through Core. |
| `HerdrTheme` | Design tokens: colors, fonts, spacing, corner sizes, terminal palette. Nothing in the UI uses a fixed value. |
| `HerdrTerminalView` (Mac) | The terminal display. Wraps the terminal engine chosen in Milestone 0. |
| `HerdrPlusApp` (Mac) | The app itself: windows, sidebar, tabs, settings. SwiftUI, with AppKit where SwiftUI is weak (split panels, key handling). |

### Connection rules

- The app starts `/usr/bin/ssh` with `BatchMode=yes`. In this mode SSH never asks a question. A machine that needs a password or passphrase shows a "needs login" state with clear instructions. The app does not show a password box.
- The app reads the person's own `~/.ssh/config`. Key files, key agents, 1Password, and jump hosts all work without changes.
- Keep-alive settings find a dead line quickly. Back-off after failures: fast at first, slower after repeated failures.
- On Mac wake and on network change, the app reconnects immediately. It does not wait for a timer.
- After a reconnect the app asks Core for a fresh snapshot and re-attaches each visible terminal. Core repaints the screen. Nothing is lost, because Core kept the terminals alive.
- If `hc` is not on the remote machine, the app says so and shows the install command.

### Layout rules

- One Core document per machine, named `herdr-plus`. It holds that machine's spaces, tabs, and panel splits.
- Each space has a `project` name. The app groups spaces from all machines by this name.
- Each terminal gets labels `herdr-plus.space=<id>` and `herdr-plus.tab=<id>`. A terminal with no labels (for example one made by the official app or by `hc run`) shows in an "Unsorted" list. The person can move it into a space.
- Core tells every connected client when the document changes. Two Macs, or later a Mac and an iPhone, stay the same.
- Saves use Core's version check. If two clients save at the same time, the app reloads, merges, and saves again.
- Things that are personal to one device stay on that device: which tab is in front, window size, sidebar width.

### Worktree rules

- A worktree is a space with a link to its parent space. It shows indented under the parent, the same as the TUI.
- Checkout path on the remote machine: `~/.herdr-plus/worktrees/<repo>/<branch-slug>`.
- Create: use the branch if it exists, else make it from a base branch or `HEAD`.
- Remove: `git worktree remove`. The branch is never deleted. The app refuses if there are unsaved changes, unless the person confirms.

### Folders

On the Mac:

```
~/.herdr-plus/
  config/        settings.json, machines.json, keys.json   (safe to put in Git)
  themes/        reserved for custom themes later           (safe to put in Git)
  cache/         never in Git
  logs/          never in Git
```

On each remote machine:

```
~/.herdr-plus/
  worktrees/<repo>/<branch-slug>/
```

No secrets go in `config/`. The license key goes in the Mac Keychain.

## 4. Milestones

Each milestone ends with something you can use. The risky work is first.

### Milestone 0 — Prove the hard parts

Small test programs, not the real app.

1. **Connect.** From Swift, run `ssh <host> hc connect`, do the handshake, list terminals.
2. **Terminal engine.** Attach to one terminal. Type, resize, scroll. Run Claude Code in it and check that it draws correctly. Try both engines and choose one:
   - **libghostty** — the same engine Core uses, so it matches best. Its interface still changes.
   - **SwiftTerm** — stable and simple. Lower risk, slightly less exact.
3. **Status.** Confirm that Claude Code and Codex report working / blocked / done through Core, with no extra setup.
4. **Reconnect.** Sleep the Mac, change Wi-Fi, kill the line. Confirm the app comes back with no prompt.

**Done when:** all four work, and the engine is chosen.

### Milestone 1 — Connection layer

`HerdrProtocol`, `HerdrTransport`, `HerdrSession`. Add, rename, and remove machines. Connection states: connecting, connected, reconnecting, needs login, Core not installed, unreachable.

**Done when:** the app shows all your machines and their live terminal lists, and survives sleep and Wi-Fi changes.

### Milestone 2 — The terminal

Full terminal view. Keyboard input including special keys. Paste, image paste, scroll back, selection, copy, links, font and size. Flow control so a noisy terminal cannot freeze the app. Size control, so two viewers of one terminal do not fight.

**Done when:** you can do a full day of Claude Code work in one terminal and not miss your current tool.

### Milestone 3 — Projects, spaces, tabs, panels

Sidebar with projects and spaces. Tab bar. Split panels with drag to resize and drag to rearrange. New, rename, move, close. Layout saved in Core and shared between clients. "Unsorted" list.

**Done when:** your Harbor example works: one project, three spaces, tabs and splits in each, across more than one machine. Quit and reopen and everything is back.

### Milestone 4 — Worktrees

Create, open, and remove worktrees from the sidebar and the command palette.

**Done when:** it does what the TUI does, in the new folder.

### Milestone 5 — Agent status and notifications

Status marks on panels, tabs, spaces, and projects. A "needs you" list across all machines. Mac notifications when an agent is blocked or done. Click a notification to jump to that terminal. Seen / not seen tracking.

**Done when:** you can run agents on six machines and always know which one waits for you.

### Milestone 6 — Design and themes

This runs alongside Milestones 2–5, then gets a dedicated pass at the end.

Theme tokens, with light, dark, and system. Settings window. Full keyboard control. Command palette. Empty states, loading states, error states. Animation. Accessibility: VoiceOver, larger text, reduced motion, contrast.

**Done when:** it looks and feels like Apple made it.

### Milestone 7 — Ready to sell

Code signing and Apple notarization. Automatic updates. License key check for the one-time purchase. Crash reports, with the person's permission. First-run welcome and add-machine flow. Download page.

**Done when:** a stranger can buy it, install it, add a machine, and start work with no help.

## 5. Risks

| Risk | What we do |
|---|---|
| Core is young (version 0.1, one maintainer, many releases). Its rule is "the API only grows". | Check Core's version and feature list at connect. Show a clear message if Core is too old. Test against each new Core release. |
| The terminal is the hardest part to get perfect. | Milestone 0 decides the engine before any real app work. |
| Agent status depends on each agent program reporting it. | Milestone 0 checks the common agents. An agent that reports nothing shows no status, with no error. |
| A person's SSH key needs a passphrase and no agent holds it. | The app shows "needs login" and explains the fix. It does not ask for the passphrase. |
| Core has no password of its own. SSH is the only lock. | The app never opens a network port and never shares the Core connection. |
| Herdr could ship the same features in its own app. | Our difference is design quality, projects, and a real native iPhone app later. |
| The name. "Herdr" is their brand. | Decide before any public release. See section 6. |

## 6. Things to decide later

None of these block the start.

1. **Product name.** "Herdr Plus" uses their brand name. For a product we sell, a different name is safer.
2. **Oldest macOS version to support.** Suggested: the current version and the one before it.
3. **Payment and license service** for the one-time purchase.
4. **Price.**

## 7. After version 1

1. Chat mode for Claude Code (read the conversation files on the remote machine through Core).
2. iPhone and iPad app (reuses the first five packages; adds its own SSH code and key).
3. Custom themes and a theme editor.
4. Optional app key and optional background helper, for zero prompts and instant open.
5. Herdr's device network, if they release and document it.


## Status on 2026-12-10

Milestones 0 to 7 are built and checked.

- **Notarization.** Apple accepted version 0.1.0. The download is `dist/HerdrPlus-0.1.0.zip`.
- **Automatic updates.** The app reads `https://herdrplus.com/appcast.xml`. A test on this Mac updated 0.1.0 to 0.1.1 by itself.
- **Crash reports.** After a crash, the app offers to send the report macOS wrote. It goes through the person's own mail program to `support@cloudmanic.com` (set in `CrashReporter.swift`). Nothing is sent without a click.
- **Download page.** `site/index.html`. It is not on the web yet.
- **License.** The app checks keys, `scripts/make-license.swift` makes them, and Settings has a "Buy a License…" button that opens `https://herdrplus.com/buy`.

To put it on the web: upload `site/` to the website, the zip to `/downloads/`, and `dist/appcast.xml` to the top folder.

- **Payment and license service.** `server/` is a small Go server. It sends the buyer to a Stripe payment page, checks the payment with Stripe, and shows the license key. Its tests pass against a stand-in for Stripe, and the real app accepts a key it makes. Decisions made: Stripe, 29 USD, one-time.

Paused. The owner set selling aside to focus on features. These steps are not part of version 1 and wait until the owner asks for them:

1. Pick the Stripe account. The keys in 1Password belong to Harbor and Feasible, not to this product.
2. Run `server/setup-stripe.sh` with that account's key.
3. Host `server/` (it has a Dockerfile) and send `/buy` and `/buy/thanks` on the website to it.
4. Upload `site/`, the zip, and `dist/appcast.xml`.

Decided: the name stays "Herdr Plus". The owner already publishes a product under this name at herdrplus.com, so the app follows it. The download page says that Herdr Core is a separate project.

Keys kept outside the repo, in `~/.config/herdr-plus/`: `license-signing-key` and `sparkle-update-key`. Back them up. Without them, no new license and no new update can be signed.

## Chat view (added 2026-12-11)

A pane can show its agent as a chat. `⌘/` switches the focused pane between the terminal and the chat. Both show the same agent, which still runs in its terminal.

How it works:

- Claude Code writes its conversation to a file on the machine where it runs. Core gives the app the agent's process id. The app finds the file from that and reads the new part about once a second, through Core (`machine.exec`).
- `HerdrKit/Sources/HerdrChat` holds the reader. `ClaudeTranscript` turns the file's lines into chat entries. `ChatFeed` follows the file.
- A message typed in the chat is pasted into the agent through the terminal's own stream and sent with Return, which is the same as typing it in the terminal. Core's `terminal.send` is not used, because it waits up to a minute when someone typed in the terminal a moment before. The stop button uses `terminal.interrupt`.
- When the agent asks a permission question, the chat shows a banner with a button that opens the terminal.
- A picture can be pasted (`⌘V`) or dropped into the chat box. On send, the app copies it to the agent's machine (`terminal.put`) and pastes its path into the agent alone, which is how Claude Code attaches a picture. The picture then shows in the chat from the conversation file, so it also shows on other devices.
- Herdr Core care: a machine that is added without Herdr Core gets it installed with Herdr's own install line, run over the same `ssh`. The app reads the newest version from `releases.herdr.dev/core/latest.json`. An old Core shows a notice at the bottom of the sidebar, and the Machines settings have the Update button. A Mac shows a note about Full Disk Access for Herdr Core until Core has the access; the note has the steps and a Restart Herdr Core button. The bottom of the sidebar is one line: a Machines button whose menu has an entry per machine with that machine's actions, and a gear that opens Settings.
- New Space sheet: it leaves out what it already knows. Opened from a project, it has no Project field. Opened from a machine, it has no Machine picker. The Folder field has a Browse button that walks the folders on that machine through Core, so a remote machine works the same.
- Tabs and panes: a dragged tab fades in place and a line shows the gap it will land in. Only the front tab keeps room for its close button; the others show it over their edge under the pointer. A right-click in a pane has Copy, Paste, Split Right/Left/Down/Up, Zoom and Close Pane, and a switch that sends right-clicks to the program in the terminal (Control with a right-click still opens the menu). Zoom (`⇧⌘↩`) makes one pane fill its tab; the tab bar shows a "Zoomed" button that puts the panes back. A zoom is not saved.
- Sidebar worktrees: each worktree row hangs from its space by a tree line, and the line ends at the last one. Pictures: a click on a picture in the chat box, in a message or in a tool card shows it large in a sheet, with a button that opens it in Preview.
- Chat status line: under the message box, the agent's model, effort, git branch and how full its context is, read from the conversation file. The model and the effort open a menu that sends `/model` or `/effort`. A pane's right-click menu has Show Chat / Show Terminal when an agent runs in it.
- Git in the sidebar: a space whose folder is in a git checkout shows its branch under its name, after the machine name, with `↓` for commits to pull and `↑` for commits to push. A worktree row shows only the arrows. The app reads this every few seconds and never fetches.
- Tables in chat: a Markdown table in an answer shows as a real table. Short columns keep their width; long ones share the rest and wrap.
- Machine to machine: Herdr Plus tests `ssh` between every pair of machines and adds each machine that can be reached to the other's Herdr Core list (`hc machine add`), so agents can use `hc send machine/t7` with no app in the middle. It checks at start, when a machine connects, and when a machine is added or removed. It removes only the names it added (kept in `~/.herdr-plus/links/` on each machine). Settings > Machines shows each pair that fails and why. Herdr Plus does not set up SSH keys.
- Sidebar order: drag a project or a space to reorder it; a line shows where it lands. A space can be dragged into another project. A worktree moves only among the worktrees of its space. A space's place is saved with the space on its machine (`order`), so every device shows the same order; project order is saved on this device.
- The chat sits in a centered column. A setting, and ⇧⌘F, let it use the full width of its pane.
- A picture that a tool returned shows inside the tool's card when the card is open.
- The file panel (⇧⌘E) is on the right of the window. It shows the folder of the focused terminal and follows `cd` and a change of pane. A click on a file shows it read-only with line numbers and syntax colors (highlight.js, colors from the theme). A button makes the file large, over the panes. The box at the top, also ⌘P, finds a file by name. Folders are listed and files are read through Core, so the panel works the same on a remote machine.
- Typing `/` in the chat box shows a list of slash commands. The list holds Claude Code's own commands and the command, skill and plugin files found on the agent's machine. The arrows move the mark, Tab completes the name, Return runs the command, Escape closes the list. A command is sent as text, the same as typing it in the terminal. When a command opens a screen or asks a question in the terminal, the pane shows the terminal.
- In an empty chat box, the Up and Down arrows go through the messages the person sent, as in the agent's terminal.

Not built yet:

1. Readers for other agents (Codex is next). Each agent needs its own reader behind `TranscriptReader`.
2. Yes and No buttons for permission questions inside the chat.
3. Loading the older part of a long conversation. The chat starts with the last 1.5 MB of the file.
