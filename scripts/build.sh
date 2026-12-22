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
# Ad-hoc signature: runs on this Mac, but is not notarised for distribution.
codesign --force --options runtime --entitlements Config/NotchFlow.entitlements --sign - dist/NotchFlow.app
codesign --verify --strict dist/NotchFlow.app

ditto dist/NotchFlow.app build/dmg/NotchFlow.app
ln -s /Applications build/dmg/Applications
hdiutil create -quiet -volname NotchFlow -srcfolder build/dmg -ov -format UDZO dist/NotchFlow.dmg
ditto -c -k --keepParent dist/NotchFlow.app dist/NotchFlow.zip
echo "== Done"
ls -lh dist
