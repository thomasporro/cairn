#!/bin/zsh
# What makes Cairn slower over a day: files changing in open tabs, refs moving in tabs you are not
# looking at, and a History scrolled far down. Runs behind your windows in about a minute.
#
# Usage: tools/bench-soak.sh [out.json]
#   CAIRN_APP_BIN and BENCH_REPO as in tools/bench-ui.sh. BENCH_REPO is only read.
set -euo pipefail
OUT="${1:-}"
APP_BIN="${CAIRN_APP_BIN:-$HOME/Applications/Cairn.app/Contents/MacOS/Cairn}"
REPO="${BENCH_REPO:-/tmp/t3code}"
[[ -x "$APP_BIN" ]] || { echo "Cairn binary not found: $APP_BIN" >&2; exit 1; }
[[ -d "$REPO/.git" ]] || { echo "Benchmark repo missing: $REPO" >&2; exit 1; }

TMP_ROOT=$(mktemp -d /tmp/cairn-soak-XXXXXX)
trap 'pkill -f "$TMP_ROOT" 2>/dev/null; rm -rf "$TMP_ROOT"' EXIT INT TERM
printf '[user]\n\tname = Cairn Bench\n\temail = bench@cairn.local\n[commit]\n\tgpgsign = false\n' > "$TMP_ROOT/gitconfig"
git clone -q --shared "$REPO" "$TMP_ROOT/busy"
# A clone has one local branch; the original's remote branches make History and the sidebar as large as they are there.
git -C "$TMP_ROOT/busy" fetch -q "$REPO" '+refs/remotes/origin/*:refs/remotes/origin/*'

python3 - "$APP_BIN" "$TMP_ROOT" "$REPO" "$OUT" <<'PY'
import json, os, socket, subprocess, sys, time

app_bin, tmp, repo, out = sys.argv[1:5]
sock = f"{tmp}/bridge.sock"

def send(payload, timeout=120.0):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(sock)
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

def bench(action, count=None):
    p = {"cmd": "bench", "mode": action}
    if count is not None:
        p["index"] = count
    return json.loads(send(p)["message"])

def git(*args):
    subprocess.run(["git", "-C", f"{tmp}/busy", *args], check=True, stdout=subprocess.DEVNULL)

r = {}

def measured(name, work):
    """Runs `work` and records git processes, app CPU and the longest main-thread stall until things are quiet."""
    bench("settle"); bench("reset")
    c0, u0 = bench("commands"), bench("cpu")["cpuMs"]
    work()
    time.sleep(3)
    bench("settle")
    c1, u1 = bench("commands"), bench("cpu")["cpuMs"]
    r[f"{name}_git_processes"] = c1["count"] - c0["count"]
    r[f"{name}_git_ms"] = c1["ms"] - c0["ms"]
    r[f"{name}_app_cpu_ms"] = u1 - u0
    r[f"{name}_max_stall_ms"] = bench("report")["maxStallMs"]

def write_files():
    # Like a build or an agent: a file every 100 ms for 5 s.
    for i in range(50):
        with open(f"{tmp}/busy/soak-{i % 5}.txt", "a") as f:
            f.write(f"{i}\n")
        time.sleep(0.1)

def move_refs(name):
    for i in range(4):
        git("update-ref", f"refs/heads/{name}-{i}", "HEAD")
        time.sleep(1)

env = dict(os.environ, APP_STORE=f"{tmp}/store/recent.json", GIT_CONFIG_GLOBAL=f"{tmp}/gitconfig", CAIRN_DEBUG_SOCKET=sock)
os.makedirs(f"{tmp}/store", exist_ok=True)
proc = subprocess.Popen([app_bin, "-ApplePersistenceIgnoreState", "YES"], env=env,
                        stdout=subprocess.DEVNULL, stderr=open(f"{tmp}/app.log", "w"))
try:
    t0 = time.perf_counter()
    while True:
        try:
            send({"cmd": "ping"}, timeout=1)
            break
        except OSError:
            if time.perf_counter() - t0 > 30:
                raise RuntimeError("bridge never came up")
            time.sleep(0.05)
    send({"cmd": "open_repo", "path": f"{tmp}/busy"})
    measured("files_front_tab", write_files)
    measured("refs_front_tab", lambda: move_refs("front"))
    send({"cmd": "open_repo", "path": repo})
    measured("files_back_tab", write_files)
    measured("refs_back_tab", lambda: move_refs("back"))
    # The tab that was away must be up to date once it shows.
    refs = subprocess.run(["git", "-C", f"{tmp}/busy", "for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes"],
                          capture_output=True, text=True, check=True).stdout.split()
    want = len([ref for ref in refs if not ref.endswith("/HEAD")])
    send({"cmd": "switch_tab", "index": 0})
    t = time.perf_counter()
    while True:
        st = send({"cmd": "state"})["state"]
        if st["unstagedCount"] == 5 and st["branchCount"] == want:
            break
        if time.perf_counter() - t > 10:
            raise RuntimeError(f"stale tab: {st}")
        time.sleep(0.02)
    r["back_tab_fresh_ms"] = (time.perf_counter() - t) * 1000

    r["reload_2k_ms"] = bench("reload", 3)["p50Ms"]
    bench("reset")
    r["select_unmerged_2k_ms"] = bench("select_unmerged", 10)["p50Ms"]
    r["rss_2k_mb"] = bench("cpu")["rssMB"]
    r["deep_commits"] = bench("load_more", 9)["commits"]
    bench("reset")
    r["reload_deep_ms"] = bench("reload", 3)["p50Ms"]
    r["reload_deep_max_stall_ms"] = bench("report")["maxStallMs"]
    bench("reset")
    r["select_unmerged_deep_ms"] = bench("select_unmerged", 10)["p50Ms"]
    r["select_unmerged_deep_max_stall_ms"] = bench("report")["maxStallMs"]
    r["rss_deep_mb"] = bench("cpu")["rssMB"]
    bench("reload", 5)
    r["rss_after_5_reloads_mb"] = bench("cpu")["rssMB"]
    send({"cmd": "quit"})
finally:
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()

width = max(map(len, r))
for k, v in r.items():
    print(f"{k:<{width}}  {v:10.1f}")
if out:
    with open(out, "w") as f:
        json.dump(r, f, indent=2)
PY
