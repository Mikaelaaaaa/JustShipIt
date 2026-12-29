"""coordinate 自己跑的機械性 run gate：建議指令切成 argv 比對白名單，在卡的 worktree 背景跑，跑完照實 opsx answer。
vitest 的完整輸出另存在 <state>-protected/mechrun/<名>.out，帶 --cmd、--output-file、--run-dir 交給 answer 寫每檔測試紀錄。

代跑實際執行的是 agent 能改的 package.json script、vitest config 與測試檔，所以信任邊界是 sandbox-exec：
profile 跟 agent pane 同級（主 change design D16），argv 白名單（D10）只是第一道過濾。ring3 不走這裡，走 ring3.py（db-tests-auto-run）。
全機器一個代跑槽（SLOT）：coordinate 拿到槽才起子程序，把鎖的 fd 交給子程序帶著跑；子程序死了 kernel 放掉鎖，下一輪 gate 還 open 就重跑。
每支代跑都要排同一把 vitest 鎖，同時起多支也只是在鎖上排隊，所以一次只跑一題；同一輪的題全交給這支子程序，
一題跑完接著跑下一題，不等下一輪 coordinate（oneshot-load-limits D2）。
子程序經 opsx vitest-queue 取機器共用的 vitest 鎖，作答前重讀 gate：跑的期間被別人答掉就不覆寫。
"""
import datetime
import fcntl
import hashlib
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import authz  # noqa: E402
import gateowed  # noqa: E402
import runtime  # noqa: E402
import safefile  # noqa: E402
from mechshape import runnable  # noqa: E402,F401  coordinate 經 mechrun.runnable 判代不代跑
import mechshape  # noqa: E402
import vitestqueue  # noqa: E402

LOCK_DIR = "mechrun"
SLOT = "slot.lock"
OUT = "mechrun.out"
ANSWER_HEAD = "協調者代跑："
# exit 0 但案例全 skip 是假綠燈（ring3 在代跑環境拿不到 env 就整批 skip）；vitest 把 it.todo 另外計數，
# 同樣沒跑過。只寫看得到的數字，skip 與 todo 各寫各的，對得上 Tests 行：
# 程式分不出 skip 是缺 env 還是刻意 it.skip（oneshot-load-limits D3、D8；mechrun-todo-not-pass D6）
SKIP_NOTE = "有 %s，代跑沒驗到它們，這次不算通過"
NOT_RUN = ((re.compile(r"(\d+) skipped"), "%s 個案例 skip"), (re.compile(r"(\d+) todo"), "%s 個案例 todo"))
# 卡住的子程序一直占著全機器的代跑槽，整台機器都不再代跑；從拿到 vitest 鎖才算
TIMEOUT = int(os.environ.get("OPSX_MECHRUN_TIMEOUT", "1800"))
# 作答也占著槽：opsx answer 等 gates.md 的鎖有自己的時限（ANSWER_BUSY），這裡再擋一層它別處卡住的情況
ANSWER_TIMEOUT = int(os.environ.get("OPSX_MECHRUN_ANSWER_TIMEOUT", "60"))
# opsx answer 拿不到 gates.md 鎖的 exit 碼（bin/lib/answer.sh）
ANSWER_BUSY = 3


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
    """協調者代跑：<指令> → exit <碼>（rc 是 None 時寫逾時幾秒）；<Test Files 行>；<Tests 行>；紅例：<失敗測試標題，以、分隔>；輸出尾段：<最後 3 行>；
    Tests 行有 skipped 或 todo 時最後加 SKIP_NOTE。沒有的段不寫。"""
    lines = [s.strip() for s in output.splitlines()]
    parts = ["%s%s → %s" % (ANSWER_HEAD, cmd, "exit %d" % rc if rc is not None else "逾時 %d 秒，已停掉" % TIMEOUT)]
    not_run = []
    for head in ("Test Files ", "Tests "):
        hit = next((s for s in lines if s.startswith(head)), None)
        if hit:
            parts.append(hit)
            if head == "Tests ":
                not_run = [label % m.group(1) for pat, label in NOT_RUN for m in [pat.search(hit)] if m]
    reds = []
    for s in lines:
        if s.startswith("FAIL "):
            title = s[len("FAIL "):].strip()
            title = title.split(" > ", 1)[1] if " > " in title else title
            if title not in reds:
                reds.append(title)
    if reds:
        parts.append("紅例：" + "、".join(reds))
    # 指令起不來（126、127）或不是 vitest 的輸出時，exit 碼看不出原因，附上最後幾行（D35）
    tail = [s for s in lines if s][-3:]
    if tail and (rc in (126, 127) or not any(s.startswith("Test Files ") for s in lines)):
        parts.append("輸出尾段：" + " / ".join(tail)[-300:])
    if not_run:
        parts.append(SKIP_NOTE % "、".join(not_run))
    return "；".join(parts)


def log(state, msg):
    with safefile.open_append(os.path.join(state, "coordinator.log")) as f:
        f.write("%s %s\n" % (datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"), msg))


# 代跑的程式讀不到的憑證，相對 HOME：至少是 agent pane 沙盒擋讀的那些，加上 forge CLI 與套件 registry 的 token。
# opsx 的 state 目錄另外擋（有看板 token 與 GitLab token）
SECRETS = (".ssh", ".aws", ".config/gcloud", ".azure", ".okta", ".vault-token", ".terraform.d", ".terraformrc", ".gnupg",
           ".claude/.credentials.json", ".claude/.credentials.json.sealed", ".claude/.device-keys.json",
           ".claude-work/.credentials.json", ".claude-work/.credentials.json.sealed",
           ".config/gh", ".config/glab-cli", ".npmrc", ".kube", ".docker", ".netrc", ".git-credentials")
# node、pnpm 起得來要的 mach 服務：查使用者與群組、log、通知、DNS、憑證鏈驗證。
# 不放 launchd（launchctl submit 能起一支沒沙盒的 job）與 securityd（keychain）
MACH_SERVICES = ("com.apple.system.opendirectoryd.libinfo", "com.apple.system.opendirectoryd.membership",
                 "com.apple.system.logger", "com.apple.logd", "com.apple.diagnosticd", "com.apple.system.notification_center",
                 "com.apple.dnssd.service", "com.apple.trustd.agent", "com.apple.bsd.dirhelper", "com.apple.lsd.mapdb")
# 寫得進的裝置檔：標準輸出入與終端機，其餘 /dev 不放
DEVICES = ("/dev/null", "/dev/zero", "/dev/tty", "/dev/stdout", "/dev/stderr", "/dev/dtracehelper", "/dev/random", "/dev/urandom")


def sb_path(p):
    return '"%s"' % os.path.realpath(p).replace("\\", "\\\\").replace('"', '\\"')


def profile_text(worktree, state, home, tmpdir):
    """sandbox-exec 的 profile，跟 agent pane 同級（D16）：預設全擋；讀檔全放行再擋憑證與 state；
    寫入只放行卡的 worktree 與 TMPDIR；網路只放 loopback，unix socket 一支都不放；mach 服務只放 MACH_SERVICES。"""
    return "\n".join([
        "(version 1)",
        "(deny default)",
        "(allow process-exec process-fork)",
        "(allow signal (target same-sandbox))",
        "(allow process-info* (target same-sandbox))",
        "(allow sysctl-read)",
        "(allow ipc-posix-shm* ipc-posix-sem*)",
        "(allow pseudo-tty)",
        "(allow file-read*)",
        "(deny file-read* %s)" % " ".join("(subpath %s)" % sb_path(p) for p in [os.path.join(home, s) for s in SECRETS] + [state, authz.protected_dir(state)]),
        "(allow file-write* %s)" % " ".join("(subpath %s)" % sb_path(p) for p in (worktree, tmpdir)),
        "(allow file-write* file-ioctl %s)" % " ".join('(literal "%s")' % d for d in DEVICES),
        "(allow mach-lookup %s)" % " ".join('(global-name "%s")' % s for s in MACH_SERVICES),
        "(deny network*)",
        '(allow network* (remote ip "localhost:*") (local ip "localhost:*"))',
    ]) + "\n"


def gate_name(label, gate):
    """這個 gate 在 <state>-protected/mechrun/ 底下的輸出檔名（不含副檔名）。"""
    return hashlib.sha1(("%s\t%s" % (label, gate)).encode("utf-8")).hexdigest()[:16]


failed_mark = mechshape.failed_mark


def start(state, jobs):
    """jobs 是 [(top, slug, sub, gate, worktree, label, cmd), …]。沒有任何代跑子程序在跑就起一個（不等它），
    由它照順序一題跑完接著跑下一題，回 True；已有在跑的（哪個 gate 都算）回 False。"""
    d = os.path.join(state, LOCK_DIR)
    os.makedirs(d, exist_ok=True)
    with safefile.open_lock(os.path.join(d, SLOT)) as lock, safefile.open_append(os.path.join(state, OUT)) as out:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return False
        subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "queue", state, json.dumps([list(j) for j in jobs])],
                         stdin=subprocess.DEVNULL, stdout=out, stderr=out, start_new_session=True, pass_fds=(lock.fileno(),))
    return True


def run_queue(state, jobs):
    """一題一題跑，前一題跑完（或放棄）就跑下一題，不等下一輪 coordinate（oneshot-load-limits D2）。
    排隊的期間被別人答掉、卡被刪掉的題跳過；一題出例外不擋後面的題。"""
    rc = 0
    for top, slug, sub, gate, worktree, label, cmd in jobs:
        try:
            status = gate_status(top, slug, sub, gate)
            if status != "open":
                log(state, "-- %s gate %s 排隊時已答，不代跑（status: %s）：%s" % (label, gate, status, cmd))
                continue
            rc |= run(state, top, slug, sub, gate, worktree, label, cmd)
        except Exception as e:
            log(state, "?? %s gate %s 代跑出錯，跳到下一題：%s" % (label, gate, e))
            rc = 1
    return rc


def gate_status(top, slug, sub, gate):
    d = os.path.join(top, "openspec", "changes", slug, *(["subs", sub] if sub else []))
    with open(os.path.join(d, "gates.md"), encoding="utf-8") as f:
        gates = gateowed.parse_gates(f.read())
    return next((g.get("status", "").strip() for g in gates if g["id"] == gate), None)


def give_up(state, label, gate, cmd, what, body, why):
    """記號、通知一次、記 log。不記號的話 gate 還 open、子程序已死，下一輪又整套重跑；記號留著，通知只發這一次。"""
    safefile.write_atomic(failed_mark(state, label, gate, cmd), why + "\n")
    n = subprocess.run(runtime.notify("[%s] gate %s %s" % (label, gate, what), body, sound="request"),
                       stdin=subprocess.DEVNULL, capture_output=True, text=True)
    log(state, "?? %s gate %s %s，之後不重跑這條指令%s：%s" % (label, gate, what, "，通知發不出去" if n.returncode else "", why))
    return 1


def run(state, top, slug, sub, gate, worktree, label, cmd):
    # vitest 鎖在沙盒外拿（鎖檔在 state，沙盒擋讀寫 state），沙盒只包測試指令本身
    sbx = mechshape.sandbox()
    if sbx is None:
        log(state, "?? %s gate %s 找不到 sandbox-exec，不代跑：%s" % (label, gate, cmd))
        return 1
    # profile 用 -p 直接帶，不寫檔：agent pane 寫得進 state 目錄，寫成檔的話排隊等 vitest 鎖的期間可能被換掉
    profile = profile_text(worktree, state, os.path.expanduser("~"), tempfile.gettempdir())
    # 沙盒套不上、opsx 起不來是環境錯誤：照測試結果作答的話，agent 會去修一個不存在的紅燈
    try:
        rc, out, err = run_bounded([sbx, "-p", profile, "/usr/bin/true"], 30, cwd=worktree)
        if rc != 0:
            why = " ".join((err or out).split())[:200] or ("exit %s" % rc)
            return give_up(state, label, gate, cmd, "代跑起不來", "沙盒套不上：%s" % why, "沙盒套不上：%s" % why)
        boxed = "%s -p %s %s" % (shlex.quote(sbx), shlex.quote(profile), cmd)
        # 拿到鎖才開始計時：排隊不是測試慢（D31）
        lock = vitestqueue.acquire(os.path.join(state, "vitest.lock"), label)
        try:
            rc, out, _ = run_bounded(["bash", "-c", boxed], TIMEOUT, merge=True, cwd=worktree)
        finally:
            os.close(lock)
    except OSError as e:
        return give_up(state, label, gate, cmd, "代跑起不來", str(e), str(e))
    return answer(state, top, slug, sub, gate, label, cmd, rc, summary(cmd, rc, out), out=out, worktree=worktree)


def answer(state, top, slug, sub, gate, label, cmd, rc, text, out=None, worktree=None):
    """gate 還 open 就照實 opsx answer；跑的期間被別人答掉就不覆寫。
    帶 out（完整輸出）與 worktree 時，vitest 的輸出另存一份交給 answer 寫每檔紀錄；ring3 不帶，照舊只作答。"""
    status = gate_status(top, slug, sub, gate)
    if status != "open":
        log(state, "-- %s gate %s 已答，不覆寫（status: %s）：%s → exit %s" % (label, gate, status, cmd, rc))
        return 0
    # 一行答案裝不下每檔行：vitest 的完整輸出另存一份交給 answer 寫紀錄；型別檢查不是測試，不寫。
    # 存在受保護目錄：state 是 agent pane 寫得進的地方，放那裡 agent 能在 answer 讀之前換掉輸出
    record = []
    argv = mechshape.command(cmd) or []
    if out is not None and any(tuple(argv[:len(head)]) == head for head in mechshape.FILES_AFTER):
        protected = authz.protected_dir(state)
        path = os.path.join(protected, LOCK_DIR, gate_name(label, gate) + ".out")
        try:
            # makedirs 的 mode 只套最後一層：根目錄先建，第一次由這裡建時才也是 0700
            os.makedirs(protected, mode=0o700, exist_ok=True)
            os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
            safefile.write_atomic(path, out)
            record = ["--cmd", cmd, "--output-file", path, "--run-dir", worktree, *(["--failed"] if rc != 0 else [])]
        except OSError as e:
            log(state, "?? %s gate %s 輸出沒交給紀錄，照常作答：%s" % (label, gate, e))
            record = ["--unrecorded", str(e)]
    try:
        arc, aout, aerr = run_bounded(["opsx", "answer", slug, *(["--sub", sub] if sub else []), "--gate", gate, "--repo", top, *record, "--", text],
                                      ANSWER_TIMEOUT)
        why = " ".join((aerr or aout).split())[:200]
        if arc is None:
            # gates.md 的鎖被別人占著是暫時的：不寫失敗記號、不通知，下一輪 gate 還 open 就重跑（D11）
            log(state, "?? %s gate %s 作答逾時 %d 秒，已停掉，下一輪重跑：%s" % (label, gate, ANSWER_TIMEOUT, cmd))
            return 1
        if arc == ANSWER_BUSY:
            log(state, "?? %s gate %s 作答時 gates.md 的鎖被占著，下一輪重跑：%s" % (label, gate, cmd))
            return 1
    except OSError as e:
        arc, why = None, str(e)
    if arc != 0:
        return give_up(state, label, gate, cmd, "代跑完答不進去", "%s；%s" % (text[:200], why), "rc %s，%s" % (arc, why))
    log(state, "ok   %s gate %s 代跑完作答：%s" % (label, gate, text.split("\n", 1)[0][:200]))
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] != "queue":
        sys.exit("usage: mechrun.py queue <state> <JSON：[[top, slug, sub 或空字串, gate, worktree, label, 指令], …]>")
    sys.exit(run_queue(sys.argv[2], json.loads(sys.argv[3])))
