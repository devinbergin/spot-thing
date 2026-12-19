#!/bin/bash
# Builds a copy of spot-thing that anyone can open, ready to attach to a GitHub
# release. Needs two things, once (see "Release" in the README):
#   - a "Developer ID Application" certificate
#   - a saved notarization login called "spot-thing"
set -euo pipefail
cd "$(dirname "$0")/.."

team=$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' Local.xcconfig 2>/dev/null || true)
[ -n "$team" ] || { echo "Set DEVELOPMENT_TEAM in Local.xcconfig first. Signing.xcconfig explains how."; exit 1; }
if ! security find-identity -v -p codesigning | grep -q "Developer ID Application.*($team)"; then
  echo "No Developer ID Application certificate for team $team."
  echo "Create one in Xcode > Settings > Accounts > Manage Certificates > + ."
  exit 1
fi
if ! xcrun notarytool history --keychain-profile spot-thing >/dev/null 2>&1; then
  echo "Can't use the notarization login. Save it with:"
  echo "  xcrun notarytool store-credentials spot-thing --team-id $team"
  exit 1
fi

out=build/release
app=$out/spot-thing.app
rm -rf "$out"
mkdir -p "$out"

echo "Testing..."
xcodebuild -quiet -scheme spot-thing -derivedDataPath build -destination 'platform=macOS' test

echo "Building..."
xcodebuild -quiet -scheme spot-thing -configuration Release -derivedDataPath build \
  -destination 'generic/platform=macOS' -archivePath "$out/spot-thing.xcarchive" \
  CODE_SIGN_IDENTITY="Developer ID Application" DEVELOPMENT_TEAM="$team" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS=--timestamp archive
ditto "$out/spot-thing.xcarchive/Products/Applications/spot-thing.app" "$app"
codesign --verify --strict --deep "$app"

echo "Asking Apple to notarize it. This usually takes a few minutes..."
ditto -c -k --keepParent "$app" "$out/upload.zip"
xcrun notarytool submit "$out/upload.zip" --keychain-profile spot-thing --wait
xcrun stapler staple "$app"
spctl --assess --type execute --verbose "$app"
rm "$out/upload.zip"

version=$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)
ditto -c -k --keepParent "$app" "$out/spot-thing-$version.zip"
echo "Done: $out/spot-thing-$version.zip"
