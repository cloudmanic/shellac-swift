#!/bin/sh
#
# build.sh
# Shellac
#
# Created on 2026-12-10.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Builds the Mac app. Usage: scripts/build.sh [Debug|Release]
# The app lands in build/Build/Products/<configuration>/Shellac.app
# VERSION and BUILD_NUMBER, when set, replace the version and build number in project.yml.
#
# The build is signed with the Developer ID certificate, because iCloud works only in an
# app that Apple's profile covers. SIGN=0 builds without the certificate; that app keeps its
# key in a file and does not share its machine list.

set -e
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"
xcodegen generate >/dev/null

# Xcode finds a profile only in its own folder, under the profile's id.
PROFILE="signing/ShellacMacDirect.provisionprofile"
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
ID=$(security cms -D -i "$PROFILE" 2>/dev/null | plutil -extract UUID raw -o - -)
mkdir -p "$PROFILES"
cmp -s "$PROFILE" "$PROFILES/$ID.provisionprofile" || cp "$PROFILE" "$PROFILES/$ID.provisionprofile"

UNSIGNED=""
[ "${SIGN:-1}" = "0" ] && UNSIGNED="CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CODE_SIGN_ENTITLEMENTS="
# The terminal library ships a build plug-in; the flag lets it run without a click in Xcode.
xcodebuild -project Shellac.xcodeproj -scheme Shellac -configuration "$CONFIG" \
  -derivedDataPath build -skipPackagePluginValidation build $UNSIGNED \
  ${VERSION:+MARKETING_VERSION=$VERSION} ${BUILD_NUMBER:+CURRENT_PROJECT_VERSION=$BUILD_NUMBER}
