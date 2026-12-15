#!/bin/sh
# Builds a release Cairn.app into build/.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/Cairn.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/SharedSupport"
BIN_PATH="$(swift build -c release --show-bin-path)"
cp "$BIN_PATH/CairnMac" "$APP/Contents/MacOS/Cairn"
cp "$BIN_PATH/cairn" "$APP/Contents/SharedSupport/cairn"
sed -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" Info.plist.in > "$APP/Contents/Info.plist"
codesign --force --sign - "$APP/Contents/SharedSupport/cairn"
codesign --force --sign - "$APP"
echo "Built $APP"
