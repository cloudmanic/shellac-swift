<!--
  BRAND.md
  Shellac

  Created on 2026-12-11.
  Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
-->

# Shellac — icon and brand theme

## The concept

The shell prompt `>_`, poured in glossy garnet shellac on a panel of honey-colored maple. The prompt every developer already knows is made out of the finish coat itself: the same shell underneath, finished on top. That is the product promise in one picture: your terminals, French-polished.

Files: `icon.png` is the icon art. `icon-dark.png` is a dark alternative, walnut with a maple inlay. `scripts/make-icon.swift` makes every icon size from `icon.png`.

## Why it works at small size

- **Two shapes, one known symbol.** At 32px the glass detail drops away and what is left is a dark `>_` on a warm tile. People read it as "terminal" before they see the material.
- **High contrast.** The garnet against the honey maple measures about 8:1, so the mark stays crisp at 32px and 16px.
- **It stands out in the Dock.** Terminal icons are black, navy or charcoal, and this is the only warm, light tile among them. On a light background the honey still separates clearly from white and grey.
- **All the important parts sit in the middle.** The mark covers about 22–82% of the width, so the corner mask never touches it.

## Palette

Colors sampled from the icons. Use the first six for the light/brand look and the last two for dark surfaces.

| Name | Hex | Where it comes from / use |
|---|---|---|
| Honey Maple | `#E7A448` | The icon's wood. Main brand color, light hero surfaces. |
| Maple Shade | `#C9812C` | Wood grain and lower panel. Borders and pressed states on honey. |
| Garnet | `#360201` | The core of the mark. Darkest brand color, text on honey (about 8:1). |
| Ruby Coat | `#971C01` | The see-through mid-tone of the shellac. Secondary accent, selection. Large text only on honey (about 3.9:1). |
| Amber Glow | `#E2610A` | The lit rim of the glass. Primary accent: buttons, focus ring, cursor. |
| Gloss | `#F8EFED` | The highlight. Warm white for highlights and light tints. |
| Walnut | `#290E02` | The runner-up's wood. Dark-mode background. Amber Glow on it is about 5:1. |
| Blonde | `#D5A36B` | The maple inlay under amber. Soft text and icons on Walnut (about 8:1). |

The three shellac grades make a natural set of appearance themes: **Blonde** (light), **Amber** (warm), **Garnet** (dark).

## Theme vocabulary

Harbor keeps its core nouns plain (notes, notebooks) and uses the theme for the name, the tagline and the voice ("crew"). Do the same here: keep Projects, Spaces, Tabs and Panes as they are, and use these words for features, themes and copy.

| Term | Where it fits |
|---|---|
| **Workshop** | The whole app, all your machines in one place. "Every shell, one workshop." |
| **Bench** | A machine. "Add a bench" to connect a server, "3 benches online". |
| **Apprentices** | The coding agents working in your terminals. Shellac's version of Harbor's "crew". |
| **Coats** | Appearance themes, named for real shellac grades: Blonde, Amber, Garnet. |
| **Flakes** | Saved commands or snippets. Shellac is sold as flakes and you mix them when you need them. |
| **Joinery** | The split-pane layout system. "Clean joinery: panes that fit." |
| **Clamp** | Pin a tab or pane so it stays put. |
| **Dovetail** | Mac and iPhone working together: handoff and sync. "Your Mac and iPhone, dovetailed." |
| **Cure** | Sessions that keep running while you're away. "Leave it to cure overnight." |
| **French Polish** | First-run setup, and the voice for craft copy. "Terminals, French-polished." |
| **Grain** | The promise that nothing underneath changes. "Works with the grain of your shell." |
| **Tool Chest** | Settings and integrations. |
| **Lac** | A short name for a command-line helper or background service (`lac open`, `lac attach`). |
| **Sawdust** | Friendly empty and cleared states. "Swept clean. Nothing running here yet." |
| **The finish coat** | The positioning line. "The finish coat for your shells." |

A tagline in Harbor's format: **Polished · Persistent · Yours.**
