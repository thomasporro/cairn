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

1. On `develop`: set the version in `Info.plist.in`, and rename "Unreleased" in `CHANGELOG.md` to `## 0.5.0 - 2026-12-31`. That section becomes the release notes.
2. Open a pull request from `develop` into `main` and merge it with a merge commit, not squashed, so the two branches stay in step.
3. On an up-to-date `main`:

   ```sh
   tools/release.sh             # look at build/release first
   tools/release.sh --publish   # GitHub release and Homebrew cask
   ```

The build number is the date and time, so a later build is always the newer one.

## Nightly builds

People who turn on Settings > About > Get nightly builds get `develop` as an update. To give them the latest `origin/develop`, from any branch:

```sh
tools/release.sh --nightly             # look at build/nightly first
tools/release.sh --nightly --publish   # replaces the build in the "nightly" prerelease
```

A nightly build has a night sky with stars in its icon and behind its toolbar (`tools/make_icon_nightly.py`, `NightSky.swift`).

It does nothing if the latest commit is published already. The "Unreleased" section of `CHANGELOG.md` becomes the release notes. The build uses the same update key as releases, so it needs your keychain.

Releases are never marked "nightly" and nightlies never "latest", so everyone else stays on releases. The `nightly` tag stays on the first commit it was made for; the release notes name the commit that was built.

## Signing

Releases are signed ad hoc, without an Apple Developer ID. The cask removes the download quarantine. Whoever downloads the zip by hand must allow Cairn once in System Settings > Privacy & Security. Updates inside the app are checked with the update key.

With a paid Apple Developer account: pass the certificate in `SIGN_IDENTITY`, add the hardened runtime and `notarytool` to `tools/release.sh`, and remove the quarantine step from `packaging/cairn.rb.in`.

Builds are for Apple silicon only.
