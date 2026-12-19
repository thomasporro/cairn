#!/bin/zsh
# Automated end-to-end UI test suite for Cairn using the opt-in Unix socket debug bridge.
#
# Usage:
#   tools/e2e-test.sh
#   CAIRN_APP_BIN=~/Applications/Cairn.app/Contents/MacOS/Cairn tools/e2e-test.sh
set -euo pipefail

APP_BIN="${CAIRN_APP_BIN:-$HOME/Applications/Cairn.app/Contents/MacOS/Cairn}"
if [[ ! -x "$APP_BIN" ]]; then
  if [[ -x "./build/Cairn.app/Contents/MacOS/Cairn" ]]; then
    APP_BIN="./build/Cairn.app/Contents/MacOS/Cairn"
  else
    echo "FAIL: Cairn binary not found at $APP_BIN (run ./build.sh first)" >&2
    exit 1
  fi
fi

TMP_ROOT=$(mktemp -d /tmp/cairn-e2e-XXXXXX)
SOCK_PATH="/tmp/cairn-e2e-$$.sock"
APP_LOG="$TMP_ROOT/app.log"
APP_PID=""

cleanup() {
  local exit_code=$?
  if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
    kill "$APP_PID" 2>/dev/null || true
    for _ in {1..20}; do
      kill -0 "$APP_PID" 2>/dev/null || break
      sleep 0.1
    done
    kill -9 "$APP_PID" 2>/dev/null || true
  fi
  rm -f "$SOCK_PATH"
  rm -rf "$TMP_ROOT"
  exit "$exit_code"
}
trap cleanup EXIT INT TERM

# 1. Isolated git config & app store
GIT_CFG="$TMP_ROOT/gitconfig"
cat > "$GIT_CFG" <<'EOF'
[user]
	name = Cairn E2E
	email = e2e@cairn.local
[init]
	defaultBranch = main
[commit]
	gpgsign = false
EOF

mkdir -p "$TMP_ROOT/store"
APP_STORE_PATH="$TMP_ROOT/store/recent.json"

# 2. Isolated temp repositories
REPO_A="$TMP_ROOT/repo-a"
REPO_B="$TMP_ROOT/repo-b"
mkdir -p "$REPO_A" "$REPO_B"

GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_A" init -q
echo "hello world" > "$REPO_A/README.md"
GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_A" add README.md
GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_A" commit -q -m "chore: initial commit"
FIRST_SHA=$(GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_A" rev-parse HEAD)

echo "second line" >> "$REPO_A/README.md"
GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_A" add README.md
GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_A" commit -q -m "feat: add second line"

# Unstaged modification for Local Changes flow
echo "pending change" >> "$REPO_A/README.md"

GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_B" init -q
echo "repo b" > "$REPO_B/notes.txt"
GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_B" add notes.txt
GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_B" commit -q -m "chore: init repo b"

# Resolve symlinks (/tmp -> /private/tmp) to match Foundation standardizedFileURL
REPO_A_REAL=$(cd "$REPO_A" && pwd -P)
REPO_B_REAL=$(cd "$REPO_B" && pwd -P)

# 3. Launch Cairn with the opt-in debug bridge
APP_STORE="$APP_STORE_PATH" \
GIT_CONFIG_GLOBAL="$GIT_CFG" \
CAIRN_DEBUG_SOCKET="$SOCK_PATH" \
"$APP_BIN" -ApplePersistenceIgnoreState YES >"$APP_LOG" 2>&1 &
APP_PID=$!

# 4. Run Python E2E assertions over the Unix domain socket
python3 - "$SOCK_PATH" "$REPO_A_REAL" "$REPO_B_REAL" "$FIRST_SHA" "$APP_PID" "$APP_LOG" <<'PY'
import json
import os
import socket
import sys
import time
import urllib.parse

sock_path, repo_a, repo_b, first_sha, app_pid_str, app_log = sys.argv[1:7]
app_pid = int(app_pid_str)
passed = 0


def send_cmd(payload, timeout=15.0):
    raw = (json.dumps(payload) + "\n").encode("utf-8")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(sock_path)
        s.sendall(raw)
        chunks = []
        while True:
            chunk = s.recv(65536)
            if not chunk:
                break
            chunks.append(chunk)
            if b"\n" in chunk:
                break
    text = b"".join(chunks).decode("utf-8").strip()
    return json.loads(text)


def check(name, cond, detail=""):
    global passed
    if not cond:
        print(f"FAIL {name}: {detail}", file=sys.stderr)
        if os.path.exists(app_log):
            print("--- app.log ---", file=sys.stderr)
            with open(app_log, "r", encoding="utf-8", errors="replace") as f:
                print(f.read(), file=sys.stderr)
        sys.exit(1)
    passed += 1
    print(f"PASS {name}")


def same_path(a, b):
    return a is not None and b is not None and os.path.realpath(a) == os.path.realpath(b)


# Wait for debug bridge to come up
deadline = time.time() + 15.0
ping_resp = None
while time.time() < deadline:
    try:
        ping_resp = send_cmd({"cmd": "ping"}, timeout=2.0)
        if ping_resp.get("ok"):
            break
    except OSError:
        time.sleep(0.15)

check("bridge ping", ping_resp is not None and ping_resp.get("ok") is True and ping_resp.get("message") == "pong", str(ping_resp))

# 1. Open repo-a by path
resp = send_cmd({"cmd": "open_repo", "path": repo_a})
st = resp["state"]
check("open repo-a by path", resp["ok"] and same_path(st["activeRepoPath"], repo_a), str(resp))
check("repo-a initial counts", st["commitCount"] == 2 and st["unstagedCount"] == 1 and st["stagedCount"] == 0 and st["branchCount"] >= 1, str(st))
check("initial page is history", st["activePage"] == "history", str(st))

# Open repo-b via cairn:// URL
url_b = "cairn://open?path=" + urllib.parse.quote(repo_b, safe="")
resp = send_cmd({"cmd": "open_repo", "url": url_b})
st = resp["state"]
check("open repo-b via cairn:// URL", resp["ok"] and same_path(st["activeRepoPath"], repo_b), str(resp))
check("two tabs open", len(st["tabs"]) == 2 and st["activeTabIndex"] == 1, str(st["tabs"]))

# Switch tabs by index and direction
resp = send_cmd({"cmd": "switch_tab", "index": 0})
st = resp["state"]
check("switch_tab index 0", resp["ok"] and st["activeTabIndex"] == 0 and same_path(st["activeRepoPath"], repo_a), str(st))

resp = send_cmd({"cmd": "switch_tab", "direction": "next"})
st = resp["state"]
check("switch_tab next", resp["ok"] and st["activeTabIndex"] == 1 and same_path(st["activeRepoPath"], repo_b), str(st))

resp = send_cmd({"cmd": "switch_tab", "direction": "previous"})
st = resp["state"]
check("switch_tab previous", resp["ok"] and st["activeTabIndex"] == 0 and same_path(st["activeRepoPath"], repo_a), str(st))

# 2. Local Changes -> Stage -> Unstage -> Stage -> Commit -> History
resp = send_cmd({"cmd": "switch_page", "page": "changes"})
st = resp["state"]
check("switch_page changes", resp["ok"] and st["activePage"] == "changes" and st["unstagedCount"] == 1, str(st))

resp = send_cmd({"cmd": "stage_all"})
st = resp["state"]
check("stage_all moves file to staged", resp["ok"] and st["stagedCount"] == 1 and st["unstagedCount"] == 0, str(st))

resp = send_cmd({"cmd": "unstage_all"})
st = resp["state"]
check("unstage_all moves file back to unstaged", resp["ok"] and st["stagedCount"] == 0 and st["unstagedCount"] == 1, str(st))

resp = send_cmd({"cmd": "stage_all"})
st = resp["state"]
check("re-stage_all before commit", resp["ok"] and st["stagedCount"] == 1, str(st))

resp = send_cmd({"cmd": "commit", "message": "feat: e2e bridge commit"})
st = resp["state"]
check("commit increments history and cleans working copy", resp["ok"] and st["commitCount"] == 3 and st["stagedCount"] == 0 and st["unstagedCount"] == 0, str(st))

resp = send_cmd({"cmd": "switch_page", "page": "history"})
st = resp["state"]
check("switch_page history", resp["ok"] and st["activePage"] == "history" and st["commitCount"] == 3, str(st))

# Select commit & search commits
resp = send_cmd({"cmd": "select_commit", "sha": first_sha[:7]})
st = resp["state"]
check("select_commit by abbreviated SHA", resp["ok"] and st["selectedCommitSHA"] == first_sha, str(st))

resp = send_cmd({"cmd": "search_commits", "query": "e2e bridge", "mode": "message"})
st = resp["state"]
check("search_commits finds new commit", resp["ok"] and st["isSearchingCommits"] is True and st["searchResultCount"] == 1, str(st))

resp = send_cmd({"cmd": "search_commits", "close": True})
st = resp["state"]
check("search_commits close clears search", resp["ok"] and st["isSearchingCommits"] is False, str(st))

# S-094: the History row menu, read from the real NSMenu. `index` is row * 100 + list, lists left to right.
menu_titles = None
for list_index in range(4):
    resp = send_cmd({"cmd": "bench", "mode": "context_menu", "index": list_index})
    titles = (resp.get("message") or "").split("|")
    if resp["ok"] and "Interactive Rebase from Here…" in titles:
        menu_titles = titles
        break
check("History row menu found", menu_titles is not None, str(resp))
menu_titles = menu_titles or []
for title in ("New Branch…", "New Tag…", "Reword…", "Squash into Parent…", "Fixup into Parent…", "Drop…"):
    check(f"History row menu has {title}", title in menu_titles, "|".join(menu_titles))
check("History row menu has no old names", "Create Branch…" not in menu_titles and "Create Tag…" not in menu_titles, "|".join(menu_titles))

# 3. Open & close sheets
for sheet_name in ("reflog", "statistics", "workspaces", "commandPalette", "cleanup", "createBranch"):
    resp = send_cmd({"cmd": "open_sheet", "sheet": sheet_name})
    st = resp["state"]
    check(f"open_sheet {sheet_name}", resp["ok"] and st.get("activeSheet") == sheet_name, str(resp))

    resp = send_cmd({"cmd": "close_sheet"})
    st = resp["state"]
    check(f"close_sheet {sheet_name}", resp["ok"] and st.get("activeSheet") is None, str(resp))

# 4. Real NSApp.mainMenu invocation & Settings-window guard
resp = send_cmd({"cmd": "invoke_menu", "menu": "View", "title": "Local Changes"})
st = resp["state"]
mr = resp.get("menuResult") or {}
check("invoke_menu View > Local Changes", resp["ok"] and mr.get("invoked") is True and st["activePage"] == "changes", str(resp))

resp = send_cmd({"cmd": "invoke_menu", "menu": "Repository", "title": "Reflog…"})
st = resp["state"]
mr = resp.get("menuResult") or {}
check("invoke_menu Repository > Reflog…", resp["ok"] and mr.get("invoked") is True and st.get("activeSheet") == "reflog", str(resp))

resp = send_cmd({"cmd": "close_sheet"})
check("close_sheet after menu Reflog", resp["ok"] and resp["state"].get("activeSheet") is None, str(resp))

# Repository Settings… is a page of the Settings window, not a sheet
resp = send_cmd({"cmd": "invoke_menu", "menu": "Repository", "title": "Repository Settings…"})
time.sleep(1)
st = send_cmd({"cmd": "ping"})["state"]
check("Repository Settings… opens the Settings window", st["isSettingsWindowKey"] is True and st.get("activeSheet") is None, str(st))
resp = send_cmd({"cmd": "close_settings"})

# Open Settings and verify menu guard disables repo/view commands
resp = send_cmd({"cmd": "open_settings"})
st = resp["state"]
check("open_settings makes Settings window key", resp["ok"] and st["isSettingsWindowKey"] is True and st["isMainWindowKey"] is False, str(st))

resp = send_cmd({"cmd": "invoke_menu", "menu": "View", "title": "Stashes"})
st = resp["state"]
mr = resp.get("menuResult") or {}
check("Settings-window guard blocks View > Stashes", resp["ok"] and st["isSettingsWindowKey"] is True and st["activePage"] == "changes", str(resp))

# Close Settings via File > Close Tab (⌘W fallback to keyWindow.performClose)
resp = send_cmd({"cmd": "invoke_menu", "title": "Close Tab"})
st = resp["state"]
check("Close Tab menu closes Settings window", resp["ok"] and st["isSettingsWindowKey"] is False, str(resp))

# Ensure main window is key again and close second tab
resp = send_cmd({"cmd": "close_settings"})
resp = send_cmd({"cmd": "close_tab", "index": 1})
st = resp["state"]
check("close_tab leaves 1 tab", resp["ok"] and len(st["tabs"]) == 1 and same_path(st["activeRepoPath"], repo_a), str(st))

# 5. Clean quit
resp = send_cmd({"cmd": "quit"})
check("quit command acknowledged", resp["ok"] is True, str(resp))

# Wait for process to terminate cleanly
exited = False
for _ in range(50):
    try:
        os.kill(app_pid, 0)
        time.sleep(0.1)
    except OSError:
        exited = True
        break

check("app process exited cleanly", exited, f"PID {app_pid} still running")
check("debug socket removed on exit", not os.path.exists(sock_path), f"{sock_path} still exists")
print(f"\nALL E2E CHECKS PASSED ({passed} assertions)")
PY
