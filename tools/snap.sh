#!/bin/zsh
# Snapshots of every M1 page in light and dark, with a seeded temp git repo and test store.
# Usage: tools/snap.sh
#        APP_SNAPSHOT_PAGES=welcome,working-copy,settings tools/snap.sh
#        tools/snap.sh -AppleShowScrollBars Always
#        CAIRN_APP_BIN=build/Cairn.app/Contents/MacOS/Cairn tools/snap.sh
#            another copy than the installed one
#        CAIRN_SHOTS=/tmp/my-shots tools/snap.sh
#            another folder than /tmp/Cairn-shots
# Exits 1 when a check prints FAIL, sample data fails, a page does not exist or the app quits early. The output is in snap.log there.
set -u
# The seeded repositories have fixed paths in /tmp, so only one run at a time: others wait.
if [[ -z "${CAIRN_SNAP_LOCKED:-}" ]]; then
  lockf -ks -t 0 /tmp/Cairn-snap.lock true || echo "Waiting for another snapshot run to end (/tmp/Cairn-snap.lock)…" >&2
  exec env CAIRN_SNAP_LOCKED=1 lockf -k /tmp/Cairn-snap.lock "$0" "$@"
fi
app=${CAIRN_APP_BIN:-$HOME/Applications/Cairn.app/Contents/MacOS/Cairn}
echo "Testing $app"
store=/tmp/Cairn-test-recent.json
shots=${CAIRN_SHOTS:-/tmp/Cairn-shots}
# With the lock held, any snapshot run is a leftover. The user's own Cairn, e2e and benchmark runs keep running.
pkill -f "^[^ ]*/Cairn -CairnSnapshot" 2>/dev/null || true
sleep 0.3
rm -f "$store" /tmp/Cairn-test-ui-states.json /tmp/Cairn-test-workspaces.json /tmp/Cairn-test-open-tabs.json
rm -rf "$shots" /tmp/Cairn-seed-repo /tmp/Cairn-seed-remote.git /tmp/Cairn-seed-docs
mkdir -p "$shots"
log=$shots/snap.log
CAIRN_GIT_SERVER="${0:A:h}/git-https-server.py" \
APP_STORE="$store" APP_SEED=1 APP_SNAPSHOT="$shots" "$app" -CairnSnapshot YES -ApplePersistenceIgnoreState YES "$@" 2>&1 | tee "$log"
# The app always exits 0.
if grep -E "^SELF .*FAIL|^SEED .*failed|^SNAPSHOT (refused|unknown page|no window)" "$log" >&2 || ! grep -q "^SNAPSHOT done" "$log"; then
  echo "snap.sh: failed, see $log" >&2
  exit 1
fi
