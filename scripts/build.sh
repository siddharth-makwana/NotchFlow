#!/bin/sh
# Tests, builds and packages NotchFlow into dist/. Needs Xcode 16 or later.
set -eu
cd "$(dirname "$0")/.."
unset SDKROOT
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

echo "== Unit tests"
xcrun --sdk macosx swift test

echo "== Release build (arm64)"
xcodebuild -project NotchFlow.xcodeproj -scheme NotchFlow -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build -quiet build

echo "== Package"
rm -rf dist/NotchFlow.app dist/NotchFlow.dmg dist/NotchFlow.zip build/dmg
mkdir -p dist build/dmg
ditto build/Build/Products/Release/NotchFlow.app dist/NotchFlow.app
# Neither signature is notarised. With a certificate of this name in your keychain, macOS
# keeps the permissions you granted across rebuilds; an ad-hoc signature loses them each time.
identity="${SIGN_IDENTITY:-NotchFlow Local Signing}"
security find-identity -p codesigning | grep -qF "\"$identity\"" || identity=-
echo "Signing with: $identity"
codesign --force --options runtime --entitlements Config/NotchFlow.entitlements --sign "$identity" dist/NotchFlow.app
codesign --verify --strict dist/NotchFlow.app

ditto dist/NotchFlow.app build/dmg/NotchFlow.app
ln -s /Applications build/dmg/Applications
hdiutil create -quiet -volname NotchFlow -srcfolder build/dmg -ov -format UDZO dist/NotchFlow.dmg
ditto -c -k --keepParent dist/NotchFlow.app dist/NotchFlow.zip
echo "== Done"
ls -lh dist
