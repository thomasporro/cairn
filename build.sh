#!/bin/zsh
# Builds Cairn and installs it to ~/Applications/Cairn.app.
# Build products live in ~/Library/Developer/Cairn, outside the repo.
#
# Usage: ./build.sh            release build, install
#        ./build.sh --debug    debug build, install
#        ./build.sh --open     install, then quit the running copy and open the new one
#
# CAIRN_APP_DIR=<dir> installs somewhere other than ~/Applications, and CAIRN_SCRATCH=<dir> builds
# somewhere else, so that two checkouts do not overwrite each other.
# CAIRN_FEED_URL and CAIRN_FEED_KEY make a copy that updates itself; tools/release.sh sets them.
# Signed ad hoc unless SIGN_IDENTITY or `git config cairn.signIdentity` names a certificate.
set -euo pipefail
here=${0:A:h}
name="Cairn"
exec_name="CairnMac"
scratch="${CAIRN_SCRATCH:-$HOME/Library/Developer/$name/build}"
config=release
[[ " $* " == *" --debug "* ]] && config=debug

identity="${SIGN_IDENTITY:-$(git -C "$here" config cairn.signIdentity || true)}"
[[ -n "$identity" ]] || identity=-

build_log=$(mktemp)
build_ok=1
# Packages are public. Without --disable-keychain, SwiftPM asks for your keychain password.
swift build --disable-keychain -c "$config" --package-path "$here" --scratch-path "$scratch" > "$build_log" 2>&1 || build_ok=0
grep -E "error|warning|Build complete" "$build_log" | grep -v "^\[" || true
rm -f "$build_log"
[[ "$build_ok" == 1 ]] || { echo "build failed"; exit 1; }
bin="$scratch/$config/$exec_name"
cli_bin="$scratch/$config/cairn"
[[ -x "$bin" ]] || { echo "build failed"; exit 1; }
[[ -x "$cli_bin" ]] || { echo "build failed: cairn binary missing"; exit 1; }
stale=$(find "$here/Sources" -name '*.swift' -newer "$bin" | head -1)
if [[ -n "$stale" ]]; then
  echo "build failed: binary is older than $stale"
  swift build --disable-keychain -c "$config" --package-path "$here" --scratch-path "$scratch" 2>&1 | grep -E "error" | head -20
  exit 1
fi

app_dir="${CAIRN_APP_DIR:-$HOME/Applications}"
app="$app_dir/$name.app"
mkdir -p "$app_dir"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/SharedSupport" "$app/Contents/Frameworks"
cp "$bin" "$app/Contents/MacOS/$name"
cp "$cli_bin" "$app/Contents/SharedSupport/cairn"
cp "$here/LICENSE" "$app/Contents/Resources/LICENSE"
sparkle="$app/Contents/Frameworks/Sparkle.framework"
ditto "$scratch/$config/Sparkle.framework" "$sparkle"
cp "$scratch/artifacts/sparkle/Sparkle/LICENSE" "$app/Contents/Resources/LICENSE-Sparkle"
# Only sandboxed apps need these.
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"
sed -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" "$here/Info.plist.in" > "$app/Contents/Info.plist"
if [[ -n "${CAIRN_FEED_URL:-}" ]]; then
  plutil -insert SUFeedURL -string "$CAIRN_FEED_URL" "$app/Contents/Info.plist"
  plutil -insert SUPublicEDKey -string "${CAIRN_FEED_KEY:?}" "$app/Contents/Info.plist"
fi
if [[ -d "$here/Icon/AppIcon.icon" && -x "$here/tools/make_icon.sh" ]]; then
  car="$here/Resources/Assets.car"
  if [[ ! -f "$car" || -n "$(find "$here/Icon/AppIcon.icon" -newer "$car" | head -1)" ]]; then
    "$here/tools/make_icon.sh"
  fi
  cp -X "$car" "$here/Resources/AppIcon.icns" "$app/Contents/Resources/"
fi
if [[ -d "$here/Icon/AppIcon.icon" && -x "$here/tools/make_icon_variants.sh" ]]; then
  variants_dir="$here/Resources/AppIcons"
  marker="$variants_dir/icon-forest-jade-light.heic"
  if [[ ! -f "$marker" || -n "$(find "$here/Icon/AppIcon.icon" "$here/tools/make_icon_variants.sh" -newer "$marker" | head -1)" ]]; then
    "$here/tools/make_icon_variants.sh"
  fi
  mkdir -p "$app/Contents/Resources/AppIcons"
  cp -X "$variants_dir"/*.heic "$app/Contents/Resources/AppIcons/"
fi
xattr -cr "$app"
for part in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle"; do
  codesign --force --sign "$identity" "$part" 2>&1 | grep -v "replacing existing signature" || true
done
codesign --force --sign "$identity" "$app/Contents/SharedSupport/cairn" 2>&1 | grep -v "replacing existing signature" || true
codesign --force --sign "$identity" "$app" 2>&1 | grep -v "replacing existing signature" || true
echo "installed $app (signed: ${identity})"

if [[ " $* " == *" --open "* ]]; then
  pkill -f "^$app/Contents/MacOS/$name" 2>/dev/null || true
  sleep 0.5
  open "$app"
fi
