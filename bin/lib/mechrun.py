"""coordinate 自己跑的機械性 run gate：建議指令切成 argv 比對白名單，在卡的 worktree 背景跑，跑完照實 opsx answer。

代跑實際執行的是 agent 能改的 package.json script、vitest config 與測試檔，所以信任邊界是 sandbox-exec：
profile 跟 agent pane 同級（主 change design D16），argv 白名單（D10）只是第一道過濾。不跑 ring3（D11）。
一個 gate 一個鎖檔：coordinate 拿到鎖才起子程序，把鎖的 fd 交給子程序帶著跑；子程序死了 kernel 放掉鎖，下一輪 gate 還 open 就重跑。
子程序經 opsx vitest-queue 取機器共用的 vitest 鎖，作答前重讀 gate：跑的期間被別人答掉就不覆寫。
"""
import datetime
import fcntl
import hashlib
import os
import shlex
import signal
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gateowed  # noqa: E402
import runtime  # noqa: E402
import safefile  # noqa: E402
from mechshape import runnable  # noqa: E402,F401  coordinate 經 mechrun.runnable 判代不代跑
import mechshape  # noqa: E402

LOCK_DIR = "mechrun"
OUT = "mechrun.out"
ANSWER_HEAD = "協調者代跑："
# 卡住的子程序一直占著鎖，這個 gate 就永遠不再代跑；含排 vitest 鎖的時間
TIMEOUT = int(os.environ.get("OPSX_MECHRUN_TIMEOUT", "1800"))


def run_bounded(cmd, timeout, input=None, merge=False, **kw):
    """跑到結束或逾時，回 (exit 碼，逾時是 None；stdout；stderr)。逾時殺掉整個 process group，子程序起的 vitest、node 一起停。"""
    p = subprocess.Popen(cmd, stdin=subprocess.PIPE if input is not None else subprocess.DEVNULL, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT if merge else subprocess.PIPE, text=True, errors="replace",
                         start_new_session=True, **kw)
    try:
        out, err = p.communicate(input, timeout=timeout)
        return p.returncode, out, err or ""
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        out, err = p.communicate()
        return None, out, err or ""


def summary(cmd, rc, output):
    """協調者代跑：<指令> → exit <碼>（rc 是 None 時寫逾時幾秒）；<Test Files 行>；<Tests 行>；紅例：<失敗測試標題，以、分隔>。沒有的段不寫。"""
    lines = [s.strip() for s in output.splitlines()]
    parts = ["%s%s → %s" % (ANSWER_HEAD, cmd, "exit %d" % rc if rc is not None else "逾時 %d 秒，已停掉" % TIMEOUT)]
    for head in ("Test Files ", "Tests "):
        hit = next((s for s in lines if s.startswith(head)), None)
        if hit:
            parts.append(hit)
    reds = []
    for s in lines:
        if s.startswith("FAIL "):
            title = s[len("FAIL "):].strip()
            title = title.split(" > ", 1)[1] if " > " in title else title
            if title not in reds:
                reds.append(title)
    if reds:
        parts.append("紅例：" + "、".join(reds))
    return "；".join(parts)


def log(state, msg):
    with safefile.open_append(os.path.join(state, "coordinator.log")) as f:
        f.write("%s %s\n" % (datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"), msg))


# 代跑的程式讀不到的憑證，相對 HOME；opsx 的 state 目錄另外擋（有看板 token 與 GitLab token）
SECRETS = (".ssh", ".aws", ".config/gcloud", ".azure", ".gnupg", ".kube", ".docker", ".netrc", ".git-credentials")


def sb_path(p):
    return '"%s"' % os.path.realpath(p).replace("\\", "\\\\").replace('"', '\\"')


def profile_text(worktree, state, home, tmpdir):
    """sandbox-exec 的 profile：寫入只放行卡的 worktree、TMPDIR、/private/tmp 與 /dev，擋讀憑證與 state，網路只放 loopback 與 unix socket。"""
    writable = [worktree, tmpdir, "/private/tmp", "/dev"]
    return "\n".join([
        "(version 1)",
        "(allow default)",
        "(deny file-write*)",
        "(allow file-write* %s)" % " ".join("(subpath %s)" % sb_path(p) for p in writable),
        "(deny file-read* %s)" % " ".join("(subpath %s)" % sb_path(p) for p in [os.path.join(home, s) for s in SECRETS] + [state]),
        "(deny network*)",
        '(allow network* (remote ip "localhost:*") (local ip "localhost:*") (remote unix-socket))',
    ]) + "\n"


def write_profile(state, label, gate, worktree):
    """寫這個 gate 的 profile 到 <state>/mechrun/<名>.sb，回路徑。"""
    name = hashlib.sha1(("%s\t%s" % (label, gate)).encode("utf-8")).hexdigest()[:16]
    path = os.path.join(state, LOCK_DIR, name + ".sb")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    safefile.write_atomic(path, profile_text(worktree, state, os.path.expanduser("~"), os.environ.get("TMPDIR") or "/private/tmp"))
    return path


def failed_mark(state, label, gate, cmd):
    """這條指令跑完卻答不進 gate 的記號；含指令，建議換了就照常代跑。"""
    name = hashlib.sha1(("%s\t%s\t%s" % (label, gate, cmd)).encode("utf-8")).hexdigest()[:16]
    return os.path.join(state, LOCK_DIR, name + ".failed")


def answer_failed(state, label, gate, cmd):
    return os.path.exists(failed_mark(state, label, gate, cmd))


def start(state, top, slug, sub, gate, worktree, label, cmd):
    """這個 gate 沒有子程序在跑就起一個（不等它）回 True；已有在跑的回 False。"""
    d = os.path.join(state, LOCK_DIR)
    os.makedirs(d, exist_ok=True)
    name = hashlib.sha1(("%s\t%s" % (label, gate)).encode("utf-8")).hexdigest()[:16]
    with safefile.open_lock(os.path.join(d, name + ".lock")) as lock, safefile.open_append(os.path.join(state, OUT)) as out:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return False
        subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "run", state, top, slug, sub, gate, worktree, label, cmd],
                         stdin=subprocess.DEVNULL, stdout=out, stderr=out, start_new_session=True, pass_fds=(lock.fileno(),))
    return True


def gate_status(top, slug, sub, gate):
    d = os.path.join(top, "openspec", "changes", slug, *(["subs", sub] if sub else []))
    with open(os.path.join(d, "gates.md"), encoding="utf-8") as f:
        gates = gateowed.parse_gates(f.read())
    return next((g.get("status", "").strip() for g in gates if g["id"] == gate), None)


def run(state, top, slug, sub, gate, worktree, label, cmd):
    # vitest 鎖在沙盒外拿（鎖檔在 state，沙盒擋讀寫 state），沙盒只包測試指令本身
    sbx = mechshape.sandbox()
    if sbx is None:
        log(state, "?? %s gate %s 找不到 sandbox-exec，不代跑：%s" % (label, gate, cmd))
        return 1
    boxed = "%s -f %s %s" % (shlex.quote(sbx), shlex.quote(write_profile(state, label, gate, worktree)), cmd)
    rc, out, _ = run_bounded(["opsx", "vitest-queue", boxed], TIMEOUT, merge=True, cwd=worktree, env={**os.environ, "OPSX_CARD": label})
    status = gate_status(top, slug, sub, gate)
    if status != "open":
        log(state, "-- %s gate %s 已答，不覆寫（status: %s）：%s → exit %s" % (label, gate, status, cmd, rc))
        return 0
    text = summary(cmd, rc, out)
    a = subprocess.run(["opsx", "answer", slug, *(["--sub", sub] if sub else []), "--gate", gate, "--repo", top, "--", text],
                       stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if a.returncode != 0:
        # 不記號的話 gate 還 open、子程序已死，下一輪又整套重跑；記號留著，通知只發這一次
        why = " ".join((a.stderr or a.stdout).split())[:200]
        safefile.write_atomic(failed_mark(state, label, gate, cmd), why + "\n")
        n = subprocess.run(runtime.notify("[%s] gate %s 代跑完答不進去" % (label, gate), "%s；%s" % (text[:200], why), sound="request"),
                           stdin=subprocess.DEVNULL, capture_output=True, text=True)
        log(state, "?? %s gate %s 代跑完答不進去（rc %d），之後不重跑這條指令%s：%s" % (
            label, gate, a.returncode, "，通知發不出去" if n.returncode else "", why))
        return 1
    log(state, "ok   %s gate %s 代跑完作答：%s" % (label, gate, text[:200]))
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 10 or sys.argv[1] != "run":
        sys.exit("usage: mechrun.py run <state> <top> <slug> <sub 或空字串> <gate> <worktree> <label> <指令>")
    sys.exit(run(*sys.argv[2:]))
