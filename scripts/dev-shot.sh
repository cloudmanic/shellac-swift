#!/bin/sh
#
# dev-shot.sh
# Herdr Plus
#
# Created on 2026-12-10.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Saves a picture of the running debug build's window.
# Usage: scripts/dev-shot.sh <home-folder> <output.png>

HOME_DIR="$1"; OUT="$2"
echo "dump $HOME_DIR/cache/dump.txt" >> "$HOME_DIR/cache/debug-commands"
sleep 0.8
WID=$(grep '^window=' "$HOME_DIR/cache/dump.txt" | cut -d= -f2)
# The display must be awake for a capture to have any pixels.
caffeinate -u -t 2 &
sleep 0.6
screencapture -x -o -l "$WID" "$OUT"
sips -Z 1800 "$OUT" >/dev/null 2>&1
