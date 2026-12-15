#!/bin/sh
# Builds a release SourceGit.app into mac/build/.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/SourceGit.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
BIN_PATH="$(swift build -c release --show-bin-path)"
cp "$BIN_PATH/SourceGitMac" "$APP/Contents/MacOS/SourceGit"
cp "$BIN_PATH/sgit" "$APP/Contents/MacOS/sgit"
sed -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" Info.plist.in > "$APP/Contents/Info.plist"
codesign --force --sign - "$APP/Contents/MacOS/sgit"
codesign --force --sign - "$APP"
echo "Built $APP"
