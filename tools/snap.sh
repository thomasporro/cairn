#!/bin/zsh
# Snapshots of every M1 page in light and dark, with a seeded temp git repo and test store.
# Usage: tools/snap.sh
#        APP_SNAPSHOT_PAGES=welcome,working-copy,settings tools/snap.sh
#        tools/snap.sh -AppleShowScrollBars Always
set -u
app=~/Applications/SourceGit.app/Contents/MacOS/SourceGit
store=/tmp/SourceGit-test-recent.json
shots=/tmp/SourceGit-shots
pkill -f "^$app" 2>/dev/null || true
sleep 0.3
rm -rf ~/Library/Saved\ Application\ State/com.sourcegit.mac.savedState
rm -f "$store" /tmp/SourceGit-test-ui-states.json /tmp/SourceGit-test-workspaces.json /tmp/SourceGit-test-open-tabs.json
rm -rf "$shots" /tmp/SourceGit-seed-repo /tmp/SourceGit-seed-remote.git /tmp/SourceGit-seed-docs
APP_STORE="$store" APP_SEED=1 APP_SNAPSHOT="$shots" "$app" -ApplePersistenceIgnoreState YES "$@"
