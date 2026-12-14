#!/bin/sh
#
# release.sh
# Shellac
#
# Created on 2026-12-10.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Builds the signed Release app, has Apple notarize it, and writes the download
# (dist/Shellac.zip) and the update feed (dist/appcast.xml). The "Release Mac app" GitHub
# Action runs this and publishes both files as the GitHub Release mac-v<version>.
#
# Usage: scripts/release.sh [--no-notarize]
# VERSION sets the version (default: project.yml). BUILD_NUMBER sets the build number
# (default: the time now); updates compare build numbers, so each release needs a higher one.
# Notarizing needs an App Store Connect API key, given as NOTARY_KEY (path to the .p8),
# NOTARY_KEY_ID and NOTARY_ISSUER. SPARKLE_KEY_FILE is the update signing key
# (default: ~/.config/shellac/sparkle-update-key).

set -e
cd "$(dirname "$0")/.."
IDENTITY="Developer ID Application: Cloudmanic Labs, LLC (AA76KHYRNV)"
APP="build/Build/Products/Release/Shellac.app"
SPARKLE_BIN="build/SourcePackages/artifacts/sparkle/Sparkle/bin"
ZIP="dist/Shellac.zip"
export BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"

scripts/build.sh Release >/dev/null
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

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

# dist holds only this release, so the feed lists only this version.
rm -rf dist
mkdir -p dist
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
"$SPARKLE_BIN/generate_appcast" --ed-key-file "${SPARKLE_KEY_FILE:-$HOME/.config/shellac/sparkle-update-key}" \
  --download-url-prefix "https://github.com/cloudmanic/shellac-swift/releases/download/mac-v$VERSION/" dist >/dev/null
echo "Ready: $ZIP and dist/appcast.xml for version $VERSION (build $BUILD_NUMBER)"
