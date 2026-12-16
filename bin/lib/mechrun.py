"""coordinate 自己跑的機械性 run gate：建議指令切成 argv 比對白名單，在卡的 worktree 背景跑，跑完照實 opsx answer。

coordinate 在沙盒外執行 agent 寫的建議，所以 argv 比對就是信任邊界（主 change design D10）。不跑 ring3（D11）。
一個 gate 一個鎖檔：coordinate 拿到鎖才起子程序，把鎖的 fd 交給子程序帶著跑；子程序死了 kernel 放掉鎖，下一輪 gate 還 open 就重跑。
子程序經 opsx vitest-queue 取機器共用的 vitest 鎖，作答前重讀 gate：跑的期間被別人答掉就不覆寫。
"""
import datetime
import fcntl
import hashlib
import os
import shlex
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gateowed  # noqa: E402
import safefile  # noqa: E402

SHELL_CHARS = set(";&|<>$`")
# 白名單形狀：固定的前綴，後面接什麼
FILES_AFTER = (("pnpm", "vitest", "run"), ("pnpm", "exec", "vitest", "run"))
TSC = ("pnpm", "exec", "tsc", "--noEmit")
BUDGET = ("pnpm", "typecheck:budget")
LOCK_DIR = "mechrun"
OUT = "mechrun.out"
ANSWER_HEAD = "協調者代跑："


def safe_path(p):
    """相對路徑、不含 ..、不是選項（--project ring3 這類旗標一律不收）。"""
    return bool(p) and not p.startswith(("/", "-", "~")) and ".." not in p


def command(text):
    """建議符合白名單形狀時回 argv，否則回 None。"""
    if not text or SHELL_CHARS & set(text):
        return None
    try:
        argv = shlex.split(text)
    except ValueError:
        return None
    for head in FILES_AFTER:
        rest = argv[len(head):]
        if tuple(argv[:len(head)]) == head and rest and all(safe_path(f) for f in rest):
            return argv
    if tuple(argv) in (TSC, BUDGET):
        return argv
    if tuple(argv[:len(TSC)]) == TSC and len(argv) == len(TSC) + 2 and argv[len(TSC)] == "-p" and safe_path(argv[-1]):
        return argv
    return None


def summary(cmd, rc, output):
    """協調者代跑：<指令> → exit <碼>；<Test Files 行>；<Tests 行>；紅例：<失敗測試標題，以、分隔>。沒有的段不寫。"""
    lines = [s.strip() for s in output.splitlines()]
    parts = ["%s%s → exit %d" % (ANSWER_HEAD, cmd, rc)]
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
    p = subprocess.run(["opsx", "vitest-queue", cmd], cwd=worktree, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True, errors="replace", env={**os.environ, "OPSX_CARD": label})
    status = gate_status(top, slug, sub, gate)
    if status != "open":
        log(state, "-- %s gate %s 已答，不覆寫（status: %s）：%s → exit %d" % (label, gate, status, cmd, p.returncode))
        return 0
    text = summary(cmd, p.returncode, p.stdout)
    a = subprocess.run(["opsx", "answer", slug, *(["--sub", sub] if sub else []), "--gate", gate, "--repo", top, "--", text],
                       stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if a.returncode != 0:
        log(state, "?? %s gate %s 代跑完答不進去（rc %d）：%s" % (label, gate, a.returncode, " ".join((a.stderr or a.stdout).split())[:200]))
        return 1
    log(state, "ok   %s gate %s 代跑完作答：%s" % (label, gate, text[:200]))
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 10 or sys.argv[1] != "run":
        sys.exit("usage: mechrun.py run <state> <top> <slug> <sub 或空字串> <gate> <worktree> <label> <指令>")
    sys.exit(run(*sys.argv[2:]))
