#!/bin/bash
set -euo pipefail

rm -rf build/
mkdir -p build

echo "Build Started!"
echo

xcodebuild \
  -project UnlockStore.xcodeproj \
  -scheme UnlockStore \
  -configuration Debug \
  -sdk iphoneos \
  -arch arm64e \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="Config/UnlockStore.entitlements" \
  archive \
  -archivePath "$PWD/build/UnlockStore.xcarchive" 2>&1 | tee "$PWD/build/xcodebuild.log"

APP_PATH="$PWD/build/UnlockStore.xcarchive/Products/Applications/UnlockStore.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Missing app at $APP_PATH"
  exit 1
fi
rm -rf "$PWD/build/Payload"
mkdir -p "$PWD/build/Payload"
cp -R "$APP_PATH" "$PWD/build/Payload/"

plutil -replace UIFileSharingEnabled -bool YES "$PWD/build/Payload/UnlockStore.app/Info.plist"

if ! command -v ldid >/dev/null 2>&1; then
  echo "ERROR: ldid not installed. Install with: brew install ldid" >&2
  exit 1
fi
ldid -SConfig/UnlockStore.entitlements "$PWD/build/Payload/UnlockStore.app/UnlockStore"
(cd "$PWD/build" && /usr/bin/zip -qry UnlockStore.ipa Payload)

echo
echo "build successful!"
echo "ipa at: build/UnlockStore.ipa"
exit 0
