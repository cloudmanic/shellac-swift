#!/bin/sh
#
# build.sh
# Herdr Plus
#
# Created on 2026-12-10.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Builds the Mac app. Usage: scripts/build.sh [Debug|Release]
# The app lands in build/Build/Products/<configuration>/Herdr Plus.app

set -e
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"
xcodegen generate >/dev/null
# The terminal library ships a build plug-in; the flag lets it run without a click in Xcode.
xcodebuild -project HerdrPlus.xcodeproj -scheme HerdrPlus -configuration "$CONFIG" \
  -derivedDataPath build -skipPackagePluginValidation build
