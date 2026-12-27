# Releasing

Homebrew and the update inside the app both download from the GitHub releases of `thomasporro/cairn`. A private repository answers 404 to them, so **the repository must be public before the first release**. `tools/release.sh --publish` refuses until it is.

## Once, before the first release

1. Make the repository public: Settings > General > Danger Zone on GitHub. Everyone then sees the code, the whole history and the email address in the commits.
2. Make the update key. Cairn installs only updates signed with it:

   ```sh
   swift package --disable-keychain resolve
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account cairn
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account cairn -x cairn-update-key   # back this up, then delete the file
   ```

   If the key is lost, nobody who has Cairn can update from inside the app any more.

## Every release

`main` is only ever fast-forwarded to a commit that passed CI. Do not merge a pull request into it: the merge commit would be missing from `develop`.

1. Publish a nightly build (below) and use it for a day or so.
2. In a pull request into `develop`: set the version in `Info.plist.in`, rename "Unreleased" in `CHANGELOG.md` to `## 0.5.0 - 2026-12-31`, and add an empty "Unreleased" above it. The renamed section becomes the release notes. Update the README for what is new.
3. When CI has passed on `develop`, move `main` to it:

   ```sh
   git fetch origin
   git push origin origin/develop:main
   ```

4. On an up-to-date `main`:

   ```sh
   tools/release.sh             # look at build/release first
   tools/release.sh --publish   # GitHub release and Homebrew cask
   ```

## Urgent fixes

If `develop` can be released, fix it there and make a normal release. If not:

1. Branch `hotfix/0.5.2` from `main`. Commit the fix, the version in `Info.plist.in`, and a `## 0.5.2 - <date>` section above the last release in `CHANGELOG.md`. Push it; CI runs on the branch.
2. When CI has passed: `git push origin origin/hotfix/0.5.2:main`, then step 4 above.
3. Open a pull request from `hotfix/0.5.2` into `develop` and merge it with a **merge commit, not squashed**. Otherwise `main` cannot be fast-forwarded at the next release. If it conflicts, merge `develop` into the hotfix branch; in `CHANGELOG.md` keep "Unreleased" on top and the hotfix section below it.
4. Publish a nightly build, so that the people who get those have the fix too.

The build number is the date and time, so a later build is always the newer one.

## Nightly builds

People who turn on Settings > About > Get nightly builds get `develop` as an update. To give them the latest `origin/develop`, from any branch:

```sh
tools/release.sh --nightly             # look at build/nightly first
tools/release.sh --nightly --publish   # replaces the build in the "nightly" prerelease
```

A nightly build has a night sky with stars in its icon and behind its toolbar (`tools/make_icon_nightly.py`, `NightSky.swift`).

It does nothing if the latest commit is published already, and refuses one that has not passed CI. The "Unreleased" section of `CHANGELOG.md` becomes the release notes. The build uses the same update key as releases, so it needs your keychain.

Releases are never marked "nightly" and nightlies never "latest", so everyone else stays on releases. The `nightly` tag stays on the first commit it was made for; the release notes name the commit that was built.

## Signing

Releases are signed ad hoc, without an Apple Developer ID. The cask removes the download quarantine. Whoever downloads the zip by hand must allow Cairn once in System Settings > Privacy & Security. Updates inside the app are checked with the update key.

With a paid Apple Developer account: pass the certificate in `SIGN_IDENTITY`, add the hardened runtime and `notarytool` to `tools/release.sh`, and remove the quarantine step from `packaging/cairn.rb.in`.

Builds are for Apple silicon only.
