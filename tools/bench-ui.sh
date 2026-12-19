#!/bin/zsh
# UI benchmark: drives a Cairn copy through the debug bridge on a large repository and prints timings.
# Runs behind your windows like tools/e2e-test.sh, with its own store and git config.
#
# Usage: tools/bench-ui.sh [runs] [out.json]
#   CAIRN_APP_BIN=<path to Cairn binary>   default ~/Applications/Cairn.app/Contents/MacOS/Cairn
#   BENCH_REPO=<large repo>                default /tmp/t3code (git clone https://github.com/pingdotgg/t3code /tmp/t3code)
#   BENCH_REPO2=<second repo for tab switching>   default ../sourcegit
set -euo pipefail
here=${0:A:h}
RUNS="${1:-3}"
OUT="${2:-}"
APP_BIN="${CAIRN_APP_BIN:-$HOME/Applications/Cairn.app/Contents/MacOS/Cairn}"
REPO="${BENCH_REPO:-/tmp/t3code}"
REPO2="${BENCH_REPO2:-${here:h:h}/sourcegit}"
[[ -x "$APP_BIN" ]] || { echo "Cairn binary not found: $APP_BIN" >&2; exit 1; }
[[ -d "$REPO/.git" ]] || { echo "Benchmark repo missing: $REPO" >&2; exit 1; }
[[ -d "$REPO2/.git" ]] || REPO2="$here/.."

TMP_ROOT=$(mktemp -d /tmp/cairn-bench-XXXXXX)
trap 'pkill -f "$TMP_ROOT" 2>/dev/null; rm -rf "$TMP_ROOT"' EXIT INT TERM
cat > "$TMP_ROOT/gitconfig" <<'EOF'
[user]
	name = Cairn Bench
	email = bench@cairn.local
[commit]
	gpgsign = false
EOF

# A shared clone with many changed and new files, for Local Changes.
DIRTY="$TMP_ROOT/dirty"
git clone -q --shared "$REPO" "$DIRTY"
(cd "$DIRTY" && git ls-files | grep -E '\.(ts|tsx|md|json)$' | head -3000 | while IFS= read -r f; do echo "// bench" >> "$f"; done
 mkdir -p bench-new && for i in {1..500}; do echo "new $i" > "bench-new/file$i.txt"; done)

python3 - "$APP_BIN" "$TMP_ROOT" "$REPO" "$REPO2" "$DIRTY" "$RUNS" "$OUT" <<'PY'
import json, os, socket, statistics, subprocess, sys, time

app_bin, tmp, repo, repo2, dirty, runs, out = sys.argv[1:8]
runs = int(runs)

def send(sock_path, payload, timeout=120.0):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(sock_path)
        s.sendall((json.dumps(payload) + "\n").encode())
        buf = b""
        while b"\n" not in buf:
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
    resp = json.loads(buf.decode())
    if not resp.get("ok"):
        raise RuntimeError(f"{payload}: {resp.get('error')}")
    return resp

def bench(sock, action, count=None):
    p = {"cmd": "bench", "mode": action}
    if count is not None:
        p["index"] = count
    return json.loads(send(sock, p)["message"])

def timed(sock, payload):
    t = time.perf_counter()
    send(sock, payload)
    rt = (time.perf_counter() - t) * 1000
    return rt + bench(sock, "settle")["settleMs"]

def open_watched(sock, path, fields):
    """Opens `path`; returns ms until each `fields` count in the app state is above zero, and the total."""
    import threading
    t0 = time.perf_counter()
    seen = {}
    th = threading.Thread(target=lambda: send(sock, {"cmd": "open_repo", "path": path}))
    th.start()
    while th.is_alive():
        st = send(sock, {"cmd": "state"})["state"]
        if os.path.realpath(st.get("activeRepoPath") or "") == os.path.realpath(path):
            for f in fields:
                if f not in seen and st.get(f, 0) > 0:
                    seen[f] = (time.perf_counter() - t0) * 1000
        time.sleep(0.005)
    th.join()
    total = (time.perf_counter() - t0) * 1000
    return {f: seen.get(f, total) for f in fields}, total

def one_run(n):
    sock = f"{tmp}/bridge-{n}.sock"
    env = dict(os.environ, APP_STORE=f"{tmp}/store-{n}/recent.json", GIT_CONFIG_GLOBAL=f"{tmp}/gitconfig",
               CAIRN_DEBUG_SOCKET=sock)
    os.makedirs(f"{tmp}/store-{n}", exist_ok=True)
    r = {}
    t0 = time.perf_counter()
    proc = subprocess.Popen([app_bin, "-ApplePersistenceIgnoreState", "YES"], env=env,
                            stdout=subprocess.DEVNULL, stderr=open(f"{tmp}/app-{n}.log", "w"))
    try:
        while True:
            try:
                send(sock, {"cmd": "ping"}, timeout=1)
                break
            except OSError:
                if time.perf_counter() - t0 > 30:
                    raise RuntimeError("bridge never came up")
                time.sleep(0.01)
        r["launch_to_bridge_ms"] = (time.perf_counter() - t0) * 1000
        bench(sock, "reset")
        r["launch_settle_ms"] = bench(sock, "settle")["settleMs"]
        r["idle_rss_mb"] = bench(sock, "report")["rssMB"]

        bench(sock, "reset")
        seen, total = open_watched(sock, repo, ["commitCount"])
        r["open_repo_history_ms"] = seen["commitCount"]
        r["open_repo_ms"] = total + bench(sock, "settle")["settleMs"]
        rep = bench(sock, "report")
        r["open_repo_max_stall_ms"] = rep["maxStallMs"]
        r["open_repo_rss_mb"] = rep["rssMB"]

        bench(sock, "reset")
        steps = bench(sock, "step_commits", 40)
        rep = bench(sock, "report")
        r["step_commit_avg_ms"] = steps["avgMs"]
        r["step_commit_p95_ms"] = steps["p95Ms"]
        r["step_commit_max_stall_ms"] = rep["maxStallMs"]

        bench(sock, "reset")
        sc = bench(sock, "scroll_history", 300)
        rep = bench(sock, "report")
        r["scroll_frame_avg_ms"] = sc["avgMs"]
        r["scroll_frame_p95_ms"] = sc["p95Ms"]
        r["scroll_frame_max_ms"] = sc["maxMs"]
        r["scroll_document_height"] = sc["documentHeight"]
        r["after_scroll_rss_mb"] = rep["rssMB"]

        bench(sock, "reset")
        r["search_commits_ms"] = timed(sock, {"cmd": "search_commits", "query": "fix", "mode": "message"})
        send(sock, {"cmd": "search_commits", "close": True})
        r["search_max_stall_ms"] = bench(sock, "report")["maxStallMs"]

        # Idle: nothing on screen changes, so CPU should stay near zero.
        bench(sock, "settle")
        r["idle_cpu_ms_per_10s"] = bench(sock, "idle", 10)["cpuMs"]

        bench(sock, "reset")
        seen, total = open_watched(sock, dirty, ["commitCount", "unstagedCount"])
        r["open_dirty_history_ms"] = seen["commitCount"]
        r["open_dirty_changes_ms"] = seen["unstagedCount"]
        r["open_dirty_repo_ms"] = total + bench(sock, "settle")["settleMs"]
        r["local_changes_page_ms"] = timed(sock, {"cmd": "switch_page", "page": "changes"})
        r["stage_all_ms"] = timed(sock, {"cmd": "stage_all"})
        r["unstage_all_ms"] = timed(sock, {"cmd": "unstage_all"})
        r["local_changes_max_stall_ms"] = bench(sock, "report")["maxStallMs"]

        send(sock, {"cmd": "open_repo", "path": repo2})
        bench(sock, "settle")
        bench(sock, "reset")
        tabs = [timed(sock, {"cmd": "switch_tab", "index": i % 3}) for i in range(12)]
        r["tab_switch_avg_ms"] = statistics.mean(tabs)
        r["tab_switch_max_ms"] = max(tabs)
        rep = bench(sock, "report")
        r["tab_switch_max_stall_ms"] = rep["maxStallMs"]
        r["final_rss_mb"] = rep["rssMB"]
        send(sock, {"cmd": "quit"})
    finally:
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
    return r

results = [one_run(n) for n in range(runs)]
median = {k: statistics.median(r[k] for r in results) for k in results[0]}
width = max(map(len, median))
for k, v in median.items():
    print(f"{k:<{width}}  {v:10.1f}")
if out:
    with open(out, "w") as f:
        json.dump({"median": median, "runs": results}, f, indent=2)
PY
