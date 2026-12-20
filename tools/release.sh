#!/bin/zsh
# Makes a release of the version in Info.plist.in: the zip, the signed update feed and the Homebrew cask.
#
# Usage: tools/release.sh            builds everything into build/release, publishes nothing
#        tools/release.sh --publish  also creates the GitHub release and updates thomasporro/homebrew-tap
#
# See docs/RELEASING.md for the steps before and after.
set -euo pipefail
here=${0:A:h:h}
cd "$here"
repo=thomasporro/cairn
tap=thomasporro/homebrew-tap
out="$here/build/release"
publish=0
[[ "${1:-}" == --publish ]] && publish=1
fail() { echo "FAIL: $1" >&2; exit 1 }

version=$(sed 's/__BUILD__/0/' Info.plist.in | plutil -extract CFBundleShortVersionString raw -)
tag="v$version"
notes=$(awk -v heading="## $version" 'index($0, heading) == 1 { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md)
[[ -n "${notes//[[:space:]]/}" ]] || fail "CHANGELOG.md has no section \"## $version\""

if (( publish )); then
  git fetch -q origin main --tags
  [[ -z "$(git status --porcelain)" ]] || fail "commit your changes first"
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "check out main, up to date with origin"
  [[ -z "$(git tag -l "$tag")" ]] || fail "$tag exists already; raise the version in Info.plist.in"
  [[ "$(gh repo view $repo --json visibility -q .visibility)" == PUBLIC ]] \
    || fail "$repo is private, so nobody could download the update or the cask. Make it public first"
fi

swift package --disable-keychain resolve
sparkle="$here/.build/artifacts/sparkle/Sparkle/bin"
# SPARKLE_KEY_FILE and CAIRN_FEED_KEY: a key pair outside the keychain, for tests.
if [[ -n "${SPARKLE_KEY_FILE:-}" ]]; then
  key=(--ed-key-file "$SPARKLE_KEY_FILE")
else
  key=(--account cairn)
  CAIRN_FEED_KEY=$("$sparkle/generate_keys" --account cairn -p) \
    || fail "no update key in your keychain. Make it once with: $sparkle/generate_keys --account cairn"
fi
export CAIRN_FEED_KEY CAIRN_FEED_URL="https://github.com/$repo/releases/latest/download/appcast.xml"

rm -rf "$out"
mkdir -p "$out"
CAIRN_APP_DIR="$out/app" ./build.sh
codesign --verify --deep --strict "$out/app/Cairn.app"

mkdir "$out/upload"
zip="$out/upload/Cairn-$version.zip"
ditto -c -k --sequesterRsrc --keepParent "$out/app/Cairn.app" "$zip"
print -r -- "$notes" > "$out/upload/Cairn-$version.md"
"$sparkle/generate_appcast" "${key[@]}" --embed-release-notes \
  --download-url-prefix "https://github.com/$repo/releases/download/$tag/" \
  -o "$out/upload/appcast.xml" "$out/upload"
grep -q 'sparkle:edSignature=' "$out/upload/appcast.xml" || fail "the update is not signed"

sha=$(shasum -a 256 "$zip" | cut -d' ' -f1)
sed -e "s/__VERSION__/$version/" -e "s/__SHA256__/$sha/" packaging/cairn.rb.in > "$out/cairn.rb"
echo "ready in $out: $(ls "$out/upload" | tr '\n' ' ')cairn.rb"
(( publish )) || { echo "nothing published; add --publish for that"; exit 0 }

# Not a "prerelease" on GitHub: releases/latest, which the update feed and livecheck use, skips those.
gh release create "$tag" -R $repo --target main --title "Cairn $version" \
  --notes-file "$out/upload/Cairn-$version.md" "$zip" "$out/upload/appcast.xml"

gh repo clone $tap "$out/tap" -- -q
mkdir -p "$out/tap/Casks"
cp "$out/cairn.rb" "$out/tap/Casks/cairn.rb"
row='| `cairn` | [Cairn](https://github.com/thomasporro/cairn): native Git client, with the `cairn` command line |'
grep -q '^| `cairn` ' "$out/tap/README.md" || sed -i '' "s#^| \`mboxer\` .*#&\\
$row#" "$out/tap/README.md"
git -C "$out/tap" add -A
git -C "$out/tap" commit -qm "cairn $version"
git -C "$out/tap" push -q
echo "published $tag. Try it: brew update && brew install --cask thomasporro/tap/cairn"
