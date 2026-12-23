#!/bin/zsh
# Makes a release of the version in Info.plist.in: the zip, the signed update feed and the Homebrew cask.
#
# Usage: tools/release.sh            builds everything into build/release, publishes nothing
#        tools/release.sh --publish  also creates the GitHub release and updates thomasporro/homebrew-tap
#        tools/release.sh --nightly [--publish]
#            the latest origin/develop instead, for people who get nightly builds; no Homebrew cask
#
# See docs/RELEASING.md for the steps before and after.
set -euo pipefail
here=${0:A:h:h}
cd "$here"
repo=thomasporro/cairn
tap=thomasporro/homebrew-tap
out="$here/build/release"
publish=0 nightly=0
for arg; do
  case "$arg" in
    --publish) publish=1 ;;
    --nightly) nightly=1 ;;
    *) echo "unknown option $arg" >&2; exit 2 ;;
  esac
done
fail() { echo "FAIL: $1" >&2; exit 1 }
require_ci() {
  local passed
  passed=$(gh api "repos/$repo/commits/$1/check-runs?check_name=test" -q 'any(.check_runs[]; .conclusion == "success")') \
    || fail "could not ask GitHub if CI passed on $1"
  [[ "$passed" == true ]] || fail "CI has not passed on $1"
}

source="$here"
if (( nightly )); then
  out="$here/build/nightly"
  git fetch -q origin develop
  # CAIRN_NIGHTLY_REF: another commit, for tests.
  commit=$(git rev-parse --verify "${CAIRN_NIGHTLY_REF:-origin/develop}^{commit}")
  if (( publish )); then
    [[ -z "${CAIRN_NIGHTLY_REF:-}" ]] || fail "only origin/develop can be published"
    published=$(gh release list -R $repo --limit 100 --json tagName -q '.[] | select(.tagName == "nightly") | .tagName')
    if [[ -n "$published" ]]; then
      body=$(gh release view nightly -R $repo --json body -q .body)
      [[ "$body" != *"$commit"* ]] || { echo "$commit is published already"; exit 0 }
    fi
    require_ci "$commit"
  fi
  # Built in a clone that borrows this repository's objects, so your checkout stays as it is.
  # If you move the repository, delete this folder.
  work="$HOME/Library/Developer/Cairn/nightly"
  source="$work/source"
  [[ -d "$source/.git" ]] || git clone -q --shared --no-checkout \
    "$(git rev-parse --path-format=absolute --git-common-dir)" "$source"
  git -C "$source" checkout -q --force --detach "$commit"
  "$source/tools/make_icon_nightly.py" "$source/Icon/AppIcon.icon"
  export CAIRN_SCRATCH="$work/build"
fi

version=$(sed 's/__BUILD__/0/' "$source/Info.plist.in" | plutil -extract CFBundleShortVersionString raw -)
tag="v$version" section="$version"
if (( nightly )); then
  tag=nightly section=Unreleased
  release_version=$version
  version="$version-nightly.${commit[1,7]}"
  sed -i '' "s#<string>$release_version</string>#<string>$version</string>#" "$source/Info.plist.in"
fi
notes=$(awk -v heading="## $section" 'index($0, heading) == 1 { on = 1; next } /^## / { on = 0 } on' "$source/CHANGELOG.md")
if [[ -z "${notes//[[:space:]]/}" ]]; then
  (( nightly )) || fail "CHANGELOG.md has no section \"## $version\""
  notes="No changes that you would notice."
fi

if (( publish && ! nightly )); then
  git fetch -q origin main --tags
  [[ -z "$(git status --porcelain)" ]] || fail "commit your changes first"
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "check out main, up to date with origin"
  require_ci "$(git rev-parse HEAD)"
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
CAIRN_APP_DIR="$out/app" "$source/build.sh"
codesign --verify --deep --strict "$out/app/Cairn.app"

mkdir "$out/upload"
zip="$out/upload/Cairn-$version.zip"
ditto -c -k --sequesterRsrc --keepParent "$out/app/Cairn.app" "$zip"
print -r -- "$notes" > "$out/upload/Cairn-$version.md"
"$sparkle/generate_appcast" "${key[@]}" --embed-release-notes \
  --download-url-prefix "https://github.com/$repo/releases/download/$tag/" \
  -o "$out/upload/appcast.xml" "$out/upload"
grep -q 'sparkle:edSignature=' "$out/upload/appcast.xml" || fail "the update is not signed"

if (( nightly )); then
  echo "ready in $out/upload: $(ls "$out/upload" | tr '\n' ' ')"
  (( publish )) || { echo "nothing published; add --publish for that"; exit 0 }
  # The tag is never moved: git refuses to fetch a tag that moved, in every clone that has it.
  [[ -n "$published" ]] || gh release create nightly -R $repo --prerelease --target "$commit" \
    --title "Nightly build of develop" --notes "The first build is on its way."
  # The zip before the feed that points to it, and the commit last, so a run that fails is repeated.
  gh release upload nightly -R $repo "$zip" --clobber
  gh release upload nightly -R $repo "$out/upload/appcast.xml" --clobber
  gh release edit nightly -R $repo --notes "Cairn $version, built from $commit. To get these builds: Settings > About > Get nightly builds.

$notes"
  gh release view nightly -R $repo --json assets -q '.assets[].name' | while read -r old; do
    [[ "$old" != Cairn-*.zip || "$old" == "${zip:t}" ]] || gh release delete-asset nightly "$old" -R $repo --yes
  done
  echo "published Cairn $version for people who get nightly builds"
  exit 0
fi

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
