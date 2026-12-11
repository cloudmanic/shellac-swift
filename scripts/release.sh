#!/bin/sh
#
# release.sh
# Herdr Plus
#
# Created on 2026-12-10.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Builds the signed Release app and packs it for download. With a notary profile it also
# has Apple notarize it, which other people's Macs need before they will open the app.
#
# Usage: scripts/release.sh [notary-keychain-profile]
# Make the profile once with: xcrun notarytool store-credentials <name>

set -e
cd "$(dirname "$0")/.."
PROFILE="$1"
APP="build/Build/Products/Release/Herdr Plus.app"
ZIP="dist/HerdrPlus.zip"

scripts/build.sh Release >/dev/null
codesign --verify --deep --strict "$APP"
mkdir -p dist
rm -f "$ZIP"
# ditto keeps the signature intact; plain zip does not.
ditto -c -k --keepParent "$APP" "$ZIP"

if [ -n "$PROFILE" ]; then
  xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo "Notarized: $ZIP"
else
  echo "Signed, not notarized: $ZIP"
fi
