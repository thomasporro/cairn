#!/bin/zsh
# Snapshots of every M1 page in light and dark, with a seeded temp git repo and test store.
# Usage: tools/snap.sh
#        APP_SNAPSHOT_PAGES=welcome,working-copy,settings tools/snap.sh
#        tools/snap.sh -AppleShowScrollBars Always
#        CAIRN_APP_BIN=build/Cairn.app/Contents/MacOS/Cairn tools/snap.sh
#            another copy, so an installed Cairn that is running is not quit
set -u
app=${CAIRN_APP_BIN:-$HOME/Applications/Cairn.app/Contents/MacOS/Cairn}
store=/tmp/Cairn-test-recent.json
shots=/tmp/Cairn-shots
pkill -f "^$app" 2>/dev/null || true
sleep 0.3
[[ -n "${CAIRN_APP_BIN:-}" ]] || rm -rf ~/Library/Saved\ Application\ State/it.thomasporro.cairn.savedState
rm -f "$store" /tmp/Cairn-test-ui-states.json /tmp/Cairn-test-workspaces.json /tmp/Cairn-test-open-tabs.json
rm -rf "$shots" /tmp/Cairn-seed-repo /tmp/Cairn-seed-remote.git /tmp/Cairn-seed-docs
APP_STORE="$store" APP_SEED=1 APP_SNAPSHOT="$shots" "$app" -ApplePersistenceIgnoreState YES "$@"
