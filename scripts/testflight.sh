#!/bin/sh
#
# testflight.sh
# Herdr Plus
#
# Created on 2026-12-11.
# Copyright (c) 2026 Cloudmanic Labs, LLC. All rights reserved.
#
# Builds the iPhone and iPad app for the App Store and uploads it to TestFlight.
#
# Usage: scripts/testflight.sh [--no-upload]
# Needs an App Store Connect API key, given as ASC_KEY (path to the .p8), ASC_KEY_ID and
# ASC_ISSUER. Raise MARKETING_VERSION in project.yml for a new version; the build number is
# the time of the build, so each upload has a new one.

set -e
cd "$(dirname "$0")/.."
ARCHIVE="build-ios/HerdrPlusMobile.xcarchive"
OUT="build-ios/export"
BUILD=$(date +%Y%m%d%H%M)
AUTH="-allowProvisioningUpdates -authenticationKeyPath $ASC_KEY -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER"

xcodegen generate >/dev/null
rm -rf "$ARCHIVE" "$OUT"
xcodebuild -project HerdrPlus.xcodeproj -scheme HerdrPlusMobile -configuration Release \
  -derivedDataPath build-ios -skipPackagePluginValidation -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE" CURRENT_PROJECT_VERSION="$BUILD" $AUTH archive

# "upload" sends the build to App Store Connect; "export" only writes the .ipa into $OUT.
DESTINATION=upload
[ "$1" = "--no-upload" ] && DESTINATION=export
OPTIONS="build-ios/ExportOptions.plist"
cat > "$OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$DESTINATION</string>
  <key>teamID</key><string>AA76KHYRNV</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT" -exportOptionsPlist "$OPTIONS" $AUTH
echo "Done: build $BUILD ($DESTINATION)"
