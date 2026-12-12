#!/bin/sh
#
# dev-run.sh
# Shellac
#
# Created on 2026-12-10.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Runs the debug build against a throwaway home folder and a private Core session, so
# development never touches real settings or real terminals.
# Usage: scripts/dev-run.sh <home-folder>
# Drive it by appending commands to <home-folder>/cache/debug-commands (see DebugBridge.swift).

set -e
cd "$(dirname "$0")/.."
HOME_DIR="${1:?usage: dev-run.sh <home-folder>}"
mkdir -p "$HOME_DIR/config" "$HOME_DIR/cache"
[ -f "$HOME_DIR/config/machines.json" ] || echo '[{"id":"local","name":"This Mac","session":"shellac-dev"}]' > "$HOME_DIR/config/machines.json"
pkill -f "Debug/Shellac.app/Contents/MacOS/Shellac" 2>/dev/null || true
sleep 0.5
: > "$HOME_DIR/cache/debug-commands"
SHELLAC_HOME="$HOME_DIR" SHELLAC_DEBUG_BRIDGE=1 SHELLAC_SSH_OPTIONS="${SHELLAC_SSH_OPTIONS:-}" nohup "build/Build/Products/Debug/Shellac.app/Contents/MacOS/Shellac" > "$HOME_DIR/cache/app.log" 2>&1 &
