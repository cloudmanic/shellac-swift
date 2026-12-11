#!/bin/sh
#
# release.sh
# Herdr Plus
#
# Created on 2026-12-10.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Builds the signed Release app, has Apple notarize it, and writes the download and the
# update feed into dist/. Upload both files in dist/ to the website to publish a version.
#
# Usage: scripts/release.sh [--no-notarize]
# Notarizing needs an App Store Connect API key, given as NOTARY_KEY (path to the .p8),
# NOTARY_KEY_ID and NOTARY_ISSUER.

set -e
cd "$(dirname "$0")/.."
IDENTITY="Developer ID Application: Cloudmanic Labs, LLC (AA76KHYRNV)"
APP="build/Build/Products/Release/Herdr Plus.app"
SPARKLE_BIN="build/SourcePackages/artifacts/sparkle/Sparkle/bin"

scripts/build.sh Release >/dev/null
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
ZIP="dist/HerdrPlus-$VERSION.zip"

# The update library ships helper programs with its own signature. Apple only accepts
# them signed by us, with the hardened runtime, innermost first.
FW="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign -f -s "$IDENTITY" -o runtime --timestamp "$FW/XPCServices/Installer.xpc"
codesign -f -s "$IDENTITY" -o runtime --timestamp --preserve-metadata=entitlements "$FW/XPCServices/Downloader.xpc"
codesign -f -s "$IDENTITY" -o runtime --timestamp "$FW/Autoupdate"
codesign -f -s "$IDENTITY" -o runtime --timestamp "$FW/Updater.app"
codesign -f -s "$IDENTITY" -o runtime --timestamp "$APP/Contents/Frameworks/Sparkle.framework"
codesign -f -s "$IDENTITY" -o runtime --timestamp --preserve-metadata=entitlements "$APP"
codesign --verify --deep --strict "$APP"

mkdir -p dist
rm -f "$ZIP"
# ditto keeps the signature intact; plain zip does not.
ditto -c -k --keepParent "$APP" "$ZIP"

if [ "$1" != "--no-notarize" ]; then
  xcrun notarytool submit "$ZIP" --key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait
  xcrun stapler staple "$APP"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
fi

# Writes dist/appcast.xml, signed with the update key. The key is read from a file, because
# reading it from the keychain stops to ask a person.
"$SPARKLE_BIN/generate_appcast" --ed-key-file "$HOME/.config/herdr-plus/sparkle-update-key" --download-url-prefix "https://herdrplus.com/downloads/" dist >/dev/null
echo "Ready: $ZIP and dist/appcast.xml"
