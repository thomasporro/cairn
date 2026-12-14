#!/bin/sh
# Builds a release SourceGit.app into mac/build/.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/SourceGit.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/SourceGitMac" "$APP/Contents/MacOS/SourceGit"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>SourceGit</string>
  <key>CFBundleIdentifier</key><string>com.sourcegit.mac</string>
  <key>CFBundleExecutable</key><string>SourceGit</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$APP"
echo "Built $APP"
