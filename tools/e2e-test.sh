#!/bin/zsh
# Automated end-to-end UI test suite for Cairn using the opt-in Unix socket debug bridge.
#
# Usage:
#   tools/e2e-test.sh
#   CAIRN_APP_BIN=~/Applications/Cairn.app/Contents/MacOS/Cairn tools/e2e-test.sh
set -euo pipefail

APP_BIN="${CAIRN_APP_BIN:-$HOME/Applications/Cairn.app/Contents/MacOS/Cairn}"
if [[ ! -x "$APP_BIN" ]]; then
  if [[ -z "${CAIRN_APP_BIN:-}" && -x "./build/Cairn.app/Contents/MacOS/Cairn" ]]; then
    APP_BIN="./build/Cairn.app/Contents/MacOS/Cairn"
  else
    echo "FAIL: Cairn binary not found at $APP_BIN (run ./build.sh first)" >&2
    exit 1
  fi
fi
echo "Testing $APP_BIN"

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
# S-094: repo-b gets a remote, a branch behind and one ahead of it, two unpushed commits, a tag and a stash.
gb() { GIT_CONFIG_GLOBAL="$GIT_CFG" git -C "$REPO_B" "$@"; }
gcommit() { echo "$1" >> "$REPO_B/notes.txt"; gb commit -q -am "$1"; }
GIT_CONFIG_GLOBAL="$GIT_CFG" git init -q --bare "$TMP_ROOT/remote-b.git"
gb remote add origin "$TMP_ROOT/remote-b.git"
gb push -q -u origin main 2>/dev/null
gb switch -q -c behind; gcommit "behind 1"; gb push -q -u origin behind 2>/dev/null; gb reset -q --hard HEAD~1
gb switch -q main; gb switch -q -c ahead; gb push -q -u origin ahead 2>/dev/null; gcommit "ahead 1"
gb switch -q main; gcommit "local 1"; gcommit "local 2"; gb tag v1
echo "stash me" >> "$REPO_B/notes.txt"; gb stash -q
REPO_B_REAL=$(cd "$REPO_B" && pwd -P)

# 3. Launch Cairn with the opt-in debug bridge
APP_STORE="$APP_STORE_PATH" \
GIT_CONFIG_GLOBAL="$GIT_CFG" \
CAIRN_DEBUG_SOCKET="$SOCK_PATH" \
CAIRN_ALL_BADGE_MENUS=1 \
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

# Each tab has its own History view: the keyboard and the divider must follow to the tab in front.
def history(action, index=None):
    return json.loads(send_cmd({"cmd": "bench", "mode": action} | ({} if index is None else {"index": index}))["message"])

for index in (0, 1):
    send_cmd({"cmd": "switch_tab", "index": index})
    send_cmd({"cmd": "switch_page", "page": "history"})
send_cmd({"cmd": "switch_tab", "index": 0})
history("settle")
check("a click in History selects its first row", history("click_history")["row"] == 0)
moved = history("divider", 260)["position"]
send_cmd({"cmd": "switch_tab", "index": 1})
history("settle")
check("the next tab has the divider where it was left", abs(history("divider")["position"] - moved) <= 1, str(history("divider")))
check("arrow keys move in the next tab's History", history("arrow_down")["row"] >= 0)
send_cmd({"cmd": "switch_tab", "index": 0})
history("settle")

# The button is held for 100 ms: a row is selected on press, not on release.
r = history("press_history", 1)
check("History selects on press", 0 < r["selected"] < 90 and r["commits"] == 1, str(r))
time.sleep(0.6)
r = history("press_history:command", 0)
check("command-click adds a commit", r["commits"] == 2, str(r))

# 2. Local Changes -> Stage -> Unstage -> Stage -> Commit -> History
resp = send_cmd({"cmd": "switch_page", "page": "changes"})
st = resp["state"]
check("switch_page changes", resp["ok"] and st["activePage"] == "changes" and st["unstagedCount"] == 1, str(st))

history("settle")
r = history("press_row", 1000)
check("Local Changes selects on press", 0 < r["selected"] < 90 and r["files"] == 1, str(r))
time.sleep(0.6)
r = history("press_row:command", 1000)
check("command-click still reaches the file list", r["files"] == 0, str(r))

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

# S-094: the History row menu, read from the real NSMenu. `index` is offset * 100 + list, lists left to right;
# offset is points below the first row's middle.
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
# Statistics is a sidebar page since S-110: open_sheet shows it in place of a sheet.
resp = send_cmd({"cmd": "open_sheet", "sheet": "statistics"})
check("open_sheet statistics shows the page", resp["ok"] and resp["state"].get("activePage") == "statistics", str(resp))
send_cmd({"cmd": "switch_page", "page": "history"})

for sheet_name in ("reflog", "workspaces", "commandPalette", "cleanup", "createBranch"):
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

resp = send_cmd({"cmd": "close_settings"})

# S-094: menus of repo-b, read from the real NSMenu ("~" marks a disabled item).
def menus(lists=range(4), step=28, count=14):
    """Menus top to bottom; `step` 28 is one History row. A menu equal to the one above is the same row again."""
    found = []
    for list_index in lists:
        previous = None
        for n in range(count):
            r = send_cmd({"cmd": "bench", "mode": "context_menu", "index": n * step * 100 + list_index})
            titles = r["message"].split("|") if r["ok"] else None
            if titles and titles != previous:
                found.append((list_index, n, titles))
            previous = titles
    return found

def menu_with(found, title):
    return next((t for _, _, t in found if title in t or "~" + title in t), None)

resp = send_cmd({"cmd": "switch_tab", "index": 1})
check("switch to repo-b for menu checks", resp["ok"] and same_path(resp["state"]["activeRepoPath"], repo_b), str(resp))
send_cmd({"cmd": "switch_page", "page": "history"})
time.sleep(1)
rows = menus(step=28, count=8)
history_list = next((l for l, _, t in rows if "Interactive Rebase from Here…" in t), None)
sidebar_list = next((l for l, _, t in rows if "Copy Name" in t), None)
check("History and sidebar lists found", history_list is not None and sidebar_list is not None, str(rows))
commit_menus = [t for l, _, t in rows if l == history_list]
found = menus(lists=[sidebar_list], step=8, count=60)
all_titles = " / ".join("|".join(t) for _, _, t in found)

behind = menu_with(found, "Fast-Forward to origin/behind")
check("behind branch menu found", behind is not None, all_titles)
for title in ("Fast-Forward to origin/behind", "Fetch origin/behind into behind", "Push…", "Checkout as Worktree…", "Copy Name"):
    check(f"behind branch: {title} enabled", title in behind, "|".join(behind))
ahead = menu_with(found, "Fast-Forward to origin/ahead") or []
check("ahead branch: Fast-Forward disabled", "~Fast-Forward to origin/ahead" in ahead, "|".join(ahead))
check("ahead branch: Fetch into disabled", "~Fetch origin/ahead into ahead" in ahead, "|".join(ahead))
remote_menu = menu_with(found, "Set Push URL…") or []
check("remote menu has Set Push URL…", "Set Push URL…" in remote_menu, all_titles)
tag_menu = menu_with(found, "Merge into main…")
check("a tag or branch menu offers Merge into main…", tag_menu is not None, all_titles)

all_titles = " / ".join("|".join(t) for t in commit_menus)
check("History rows: five commit menus", len(commit_menus) == 5, all_titles)
root_menu = commit_menus[-1]
push_here = [t for t in commit_menus if "Push up to Here…" in t]
check("only the unpushed commit below HEAD has Push up to Here", len(push_here) == 1, all_titles)
check("pushed root commit has no Push up to Here", "Push up to Here…" not in root_menu, "|".join(root_menu))
check("root commit has no quick rebase steps",
      not any(t in root_menu for t in ("Reword…", "Squash into Parent…", "Fixup into Parent…", "Drop…")), "|".join(root_menu))
check("a commit on main has Reword… and Drop…", any("Reword…" in t and "Drop…" in t for t in commit_menus), all_titles)

send_cmd({"cmd": "switch_page", "page": "stashes"})
stash_menu = None
for _ in range(20):  # the stash list loads after the page shows
    stash_menu = menu_with(menus(step=8, count=6), "Save as Patch…")
    if stash_menu:
        break
    time.sleep(0.25)
check("stash menu has Save as Patch…", stash_menu is not None,
      str([{k: v for k, v in send_cmd({"cmd": "bench", "mode": "context_menu", "index": o * 100 + l}).items() if k != "state"} for l in range(4) for o in (0, 30)])
      + str(send_cmd({"cmd": "ping"})["state"]))

import subprocess
head_b = subprocess.run(["git", "-C", repo_b, "branch", "--show-current"], capture_output=True, text=True).stdout.strip()
check("opening menus ran none of their items", head_b == "main", head_b)

# S-112: a branch or tag of a commit has its own row in the commit's menu, and its own menu on its badge.
# Short names: in a narrow window or with long dates, badges that do not fit hide behind "+N".
for n in range(3):  # commits without a branch or tag yet
    subprocess.run(["git", "-C", repo_b, "-c", "user.name=E2E", "-c", "user.email=e2e@cairn.local", "-c", "commit.gpgsign=false",
                    "commit", "-q", "--allow-empty", "-m", f"m{n}"], check=True)
for args in (["branch", "fa", "HEAD~1"], ["branch", "fb", "HEAD~1"], ["tag", "tm", "HEAD~1"], ["tag", "v0-menu", "HEAD~2"]):
    subprocess.run(["git", "-C", repo_b, *args], check=True)
send_cmd({"cmd": "switch_page", "page": "history"})
def row_menu(x=None, contains="tm"):
    """Menu of the row whose commit menu names `contains`: at `x` points from the list's edge, else in its middle."""
    for n in range(8):
        index = n * 28 * 100 + history_list
        r = send_cmd({"cmd": "bench", "mode": "context_menu", "index": index})
        if r["ok"] and contains in r["message"] and "New Tag…" in r["message"]:
            if x is not None:
                r = send_cmd({"cmd": "bench", "mode": f"context_menu:{x}", "index": index})
            return r.get("message") or ""
    return ""
commit_menu = ""
for _ in range(20):  # the watcher reloads the refs
    commit_menu = row_menu()
    if commit_menu:
        break
    time.sleep(0.25)
top = commit_menu.split("|")
check("commit menu starts with a row for each branch and tag",
      sorted(t.split("[")[0] for t in top[:3]) == ["fa", "fb", "tm"], commit_menu)
check("commit menu copies each name", all(f"Copy “{n}”" in commit_menu for n in ("fa", "fb", "tm")), commit_menu)
check("no single checkout when two branches could be meant",
      not any(t.startswith("Checkout ") and "Detached" not in t for t in top), commit_menu)
badge_menus = [row_menu(x) for x in range(30, 330, 20)]
def is_ref_menu(m):
    return "Copy Name" in m and "Cherry-Pick…" not in m
for name in ("fa", "fb"):
    check(f"the {name} badge opens its own menu", any(is_ref_menu(m) and f"onto {name}…" in m for m in badge_menus), "\n".join(badge_menus))
# On a commit of its own: this window is too narrow for a third badge.
tag_menus = [row_menu(x, contains="v0-menu") for x in range(90, 170, 20)]
check("a tag badge opens the tag's menu", any(is_ref_menu(m) and "Copy SHA" in m for m in tag_menus), "\n".join(tag_menus))
check("one tag has Copy Tag Name", "Copy Tag Name" in row_menu(contains="v0-menu"), row_menu(contains="v0-menu"))
check("beside the badges the commit menu opens again", row_menu() == commit_menu and "Cherry-Pick…" in commit_menu, row_menu())
sidebar_menus = menus(lists=[sidebar_list], step=12, count=30)
check("macOS shows the icons of the commit, branch and tag menus",
      "○" not in "".join([commit_menu, *badge_menus, *tag_menus, *("|".join(t) for _, _, t in sidebar_menus)]), commit_menu)
for n in range(4):
    subprocess.run(["git", "-C", repo_b, "tag", f"v2-menu-{n}", "HEAD~1"], check=True)
for _ in range(20):
    top = row_menu(contains="fa").split("|")
    if "All Branches and Tags…" in top:
        break
    time.sleep(0.25)
check("many refs show five rows, then All Branches and Tags…", top.index("All Branches and Tags…") == 5 if "All Branches and Tags…" in top else False, "|".join(top))

# Zoom: ⌘+ is ⇧= on a US keyboard, and the menu has ⌘=.
zooms = [round(history("press_key:" + key, shift)["zoom"], 2) for key, shift in (("=", 0), ("+", 1), ("-", 0), ("0", 0), ("-", 0), ("0", 0))]
check("⌘= ⌘+ ⌘- and ⌘0 zoom", zooms == [1.1, 1.2, 1.1, 1, 0.9, 1], str(zooms))

# Ensure main window is key again and close second tab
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
# Its output is complete only after the exit. An open menu would take the mouse from whoever works on this Mac.
with open(app_log, encoding="utf-8", errors="replace") as f:
    log = f.read()
check("no menu opened and the focus stayed", "FAIL" not in log, log)
check("debug socket removed on exit", not os.path.exists(sock_path), f"{sock_path} still exists")
print(f"\nALL E2E CHECKS PASSED ({passed} assertions)")
PY
