"""coordinate 自動跑的 ring3 run 待辦：每張卡一個本機 _test 庫，跑前建庫與 migrate，跑完照實作答。
規格 openspec/changes/db-tests-auto-run/specs/coordinate-ring3-run/spec.md。

狀態都在 <state>/ring3/：reds.json（「卡、測試檔」的紅燈次數）、dbs.json（建過的庫，歸檔時刪）、
status.json（看板讀的標示）、running（拿著 ring3 鎖的 gate）。這些檔只有 coordinate 與它起的子程序寫。
連線字串只從 <state>/ring3.conf 讀、只放進子程序的 env，答案與 log 先經 scrub。
卡的庫名前綴取設定裡那個庫的名字去掉 _test（設定 <x>_test，卡的庫是 <x>_<卡名>_test），程式裡不寫死任何專案名。
指令形狀寫死成唯一有 ring3 的那個 repo 的（D12）：建庫經 packages/db 的 postgres 套件，migrate 是 pnpm db:migrate。
"""
import fcntl
import functools
import hashlib
import os
import re
import shlex
import subprocess
import sys
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jsonfile  # noqa: E402
import mechrun  # noqa: E402
import mechshape  # noqa: E402
import safefile  # noqa: E402
import testrecord  # noqa: E402

CONF = "ring3.conf"
DIR = "ring3"
LOCK = "ring3.lock"
LOCAL_HOSTS = ("127.0.0.1", "localhost")
SUFFIX, MAX_NAME = "_test", 63
DB_NAME = re.compile(r"^[a-z][a-z0-9_]*_test$")
RED_LIMIT = 3
# 一支 ring3 檔量到單一子程序峰值約 210 MB（24 GB 機器的 0.85%），--maxWorkers=1 時 vitest 主程序加一個 worker 約 1.7%，
# 再加 Postgres 自己的用量；10% 讓跑完後剩餘記憶體仍在系統開始壓縮之前。量法見 db-tests-auto-run design.md「實作要點」
MEM_FLOOR = 10
MEM_LINE = re.compile(r"System-wide memory free percentage:\s*(\d+)\s*%")
RUNNING, QUEUED_MEM, QUEUED_LOCK = "程式在跑", "排隊：記憶體不足", "排隊：等另一張卡跑完"
NICE = ("nice", "-n", "10")
DB_JS = r"""
const r = require("module").createRequire(process.env.OPSX_RING3_PKG);
const pg = r("postgres");
const sql = (pg.default || pg)(process.env.OPSX_RING3_BASE_URL, { max: 1 });
(async () => {
  const n = process.env.OPSX_RING3_DB_NAME;
  if (!/^[a-z][a-z0-9_]*_test$/.test(n)) throw new Error("not a test database name: " + n);
  if (process.env.OPSX_RING3_DB_OP === "drop") {
    await sql.unsafe("drop database if exists " + n + " with (force)");
    console.log("dropped " + n);
  } else {
    const have = await sql`select 1 from pg_database where datname = ${n}`;
    if (!have.length) await sql.unsafe("create database " + n);
    console.log((have.length ? "kept " : "created ") + n);
  }
  await sql.end();
})().catch((e) => { console.error(e.message); process.exit(1); });
"""


def path(state, name):
    return os.path.join(str(state), DIR, name)


def db_name(prefix, card):
    """<prefix><卡名，- 換成 _>_test；超過 63 bytes 時截斷並接卡名 sha1 前 8 碼，同前綴的長卡名不撞庫。"""
    body = card.replace("-", "_")
    room = MAX_NAME - len(prefix) - len(SUFFIX)
    if len(body) > room:
        body = body[:room - 9] + "_" + hashlib.sha1(card.encode("utf-8")).hexdigest()[:8]
    return prefix + body + SUFFIX


def prefix_of(base):
    """設定裡的庫 <x>_test 的前綴 <x>_。"""
    return urllib.parse.urlsplit(base).path.lstrip("/")[:-len(SUFFIX)] + "_"


def base_url(state):
    """回 (基底 URL, None)，設定不能用時回 (None, 原因)。原因不含連線字串。
    基底 URL 要是本機的 postgres，連的庫名要以 _test 結尾：卡的庫名從它算，算出來的也就以 _test 結尾。"""
    try:
        with open(os.path.join(str(state), CONF), encoding="utf-8") as f:
            url = next((s.strip() for s in f if s.strip()), "")
    except FileNotFoundError:
        return None, "沒有 %s" % CONF
    try:
        u = urllib.parse.urlsplit(url)
        host = u.hostname
    except ValueError:
        return None, "%s 不是 URL" % CONF
    if u.scheme not in ("postgres", "postgresql"):
        return None, "%s 不是 postgres URL" % CONF
    if host not in LOCAL_HOSTS:
        return None, "%s 的 host 不是本機（%s）" % (CONF, host or "空的")
    if not DB_NAME.match(u.path.lstrip("/")):
        return None, "%s 連的庫名不是小寫英數加 _test 結尾" % CONF
    return url, None


def card_url(base, db):
    return urllib.parse.urlunsplit(urllib.parse.urlsplit(base)._replace(path="/" + db))


def scrub(text, base):
    """拿掉連線字串裡的帳密：URL 裡 @ 前面的 userinfo 換成 ***。只換整段 <帳號>:<密碼>@，短密碼才不會把輸出裡同樣的字母也換掉。"""
    u = urllib.parse.urlsplit(base)
    userinfo = u.netloc.rpartition("@")[0]
    return text.replace(userinfo + "@", "***@") if userinfo else text


def free_percent():
    """memory_pressure -Q 的剩餘百分比；讀不到回 None。OPSX_MEMORY_PRESSURE 給測試換成假的。"""
    try:
        p = subprocess.run([os.environ.get("OPSX_MEMORY_PRESSURE", "/usr/bin/memory_pressure"), "-Q"],
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return None
    m = MEM_LINE.search(p.stdout) if p.returncode == 0 else None
    return int(m.group(1)) if m else None


def mem_floor():
    return int(os.environ.get("OPSX_RING3_MEM_FLOOR", MEM_FLOOR))


def over_limit(state, label, files):
    """這張卡已紅 RED_LIMIT 次的第一個檔；沒有回 None。"""
    reds = jsonfile.load(path(state, "reds.json")).get(label, {})
    return next((f for f in files if reds.get(os.path.normpath(f), 0) >= RED_LIMIT), None)


def _bump(label, files, d):
    card = d.setdefault(label, {})
    for f in files:
        card[f] = card.get(f, 0) + 1


def _forget(key, d):
    for k in [k for k in d if k == key or k.startswith(key + "/")]:
        del d[k]


def red_files(output, files, worktree):
    """這次紅了的檔，只算建議裡的檔：FAIL 行的檔，加上每檔結果有 failed 的檔。"""
    hit = set()
    for line in output.splitlines():
        s = line.strip()
        if s.startswith("FAIL "):
            hit.add(os.path.normpath(s[len("FAIL "):].split(" > ", 1)[0].strip()))
    parsed = testrecord.parse_vitest(output, [], worktree, worktree)
    if parsed is not None:
        hit |= {os.path.normpath(f) for f, c in parsed[0].items() if c["failed"]}
    return [f for f in (os.path.normpath(f) for f in files) if f in hit]


def answer_text(cmd, rc, output):
    """mechrun 的一行摘要，下面接 vitest 的每檔結果與 Tests 行：opsx answer 把原文交給 testrecord 解析成紀錄，gates.md 裡壓成一行。"""
    keep = [s for s in output.splitlines() if testrecord.VITEST_FILE.match(s) or testrecord.VITEST_TESTS.match(s)]
    return "\n".join([mechrun.summary(cmd, rc, output)] + keep)


def hand_to_user(gates_md, gate, why):
    """拿掉這個 gate 的 by: coordinator，問題前面寫明為什麼不自動跑；gate 不在或已不是 open 時不動。"""
    with open(gates_md, encoding="utf-8") as f:
        parts = re.split(r"(?m)^(?=## )", f.read())
    for i, sec in enumerate(parts):
        if sec.startswith("## ") and sec.split("\n", 1)[0][3:].strip() == gate and re.search(r"(?m)^status:\s*open\s*$", sec):
            sec = re.sub(r"(?m)^by:\s*coordinator\s*\n?", "", sec)
            parts[i] = re.sub(r"(?m)^問題:\s*", lambda m: "問題: （coordinate 不自動跑：%s）" % why, sec, count=1)
            safefile.write_atomic(gates_md, "".join(parts))
            return True
    return False


def start(state, top, slug, sub, gate, worktree, label, files):
    """拿 ring3 鎖（不等）就起背景子程序回 RUNNING；鎖在別人手上時回 (誰在跑, None)。"""
    os.makedirs(path(state, ""), exist_ok=True)
    with safefile.open_lock(os.path.join(str(state), LOCK)) as lock, safefile.open_append(os.path.join(str(state), mechrun.OUT)) as out:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            try:
                with open(path(state, "running"), encoding="utf-8") as f:
                    return f.read().strip()
            except FileNotFoundError:
                return ""
        safefile.write_atomic(path(state, "running"), "%s\t%s\n" % (label, gate))
        subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "run", str(state), top, slug, sub, gate, worktree, label, "\n".join(files)],
                         stdin=subprocess.DEVNULL, stdout=out, stderr=out, start_new_session=True, pass_fds=(lock.fileno(),))
    return None


def _step(argv, timeout, worktree, env):
    try:
        return mechrun.run_bounded(list(NICE) + argv, timeout, merge=True, cwd=worktree, env=env)
    except OSError as e:
        return 127, str(e), ""


def _failed(cmd, rc, out):
    tail = " / ".join([s.strip() for s in out.splitlines() if s.strip()][-5:])[-400:]
    return "%s%s → %s%s" % (mechrun.ANSWER_HEAD, cmd, "exit %d" % rc if rc is not None else "逾時 %d 秒，已停掉" % mechrun.TIMEOUT,
                            "；輸出尾段：" + tail if tail else "")


def db_op(op, db, base, top, sbx, profile):
    """在 top（卡的 worktree 或 repo）以 packages/db 的 postgres 套件建庫或刪庫，回 (rc, 輸出)。"""
    env = {k: v for k, v in os.environ.items() if k not in ("DATABASE_URL", "TEST_DATABASE_URL")}
    env.update(OPSX_RING3_DB_OP=op, OPSX_RING3_DB_NAME=db, OPSX_RING3_BASE_URL=base,
               OPSX_RING3_PKG=os.path.join(top, "packages", "db", "package.json"))
    rc, out, _ = _step([sbx, "-f", profile, "node", "-e", DB_JS], 120, top, env)
    return rc, out


def run(state, top, slug, sub, gate, worktree, label, files_text):
    files = files_text.split("\n")
    cmd = shlex.join(list(mechshape.RING3) + files)
    sbx = mechshape.sandbox()
    base, why = base_url(state)
    if sbx is None or base is None:
        mechrun.log(state, "?? %s gate %s ring3 不跑：%s" % (label, gate, why or "找不到 sandbox-exec"))
        return 1
    db = db_name(prefix_of(base), slug)
    profile = mechrun.write_profile(state, label, gate, worktree)
    rc, out = db_op("create", db, base, worktree, sbx, profile)
    if rc != 0:
        return mechrun.answer(state, top, slug, sub, gate, label, cmd, rc, scrub(_failed("建庫 %s" % db, rc, out), base))
    jsonfile.update(path(state, "dbs.json"), functools.partial(_register, "%s/%s" % (label.split("/")[0], slug), db, top))
    env = {k: v for k, v in os.environ.items() if k not in ("DATABASE_URL", "TEST_DATABASE_URL")}
    url = card_url(base, db)
    rc, out, _ = _step([sbx, "-f", profile, "pnpm", "db:migrate"], mechrun.TIMEOUT, worktree, {**env, "DATABASE_URL": url})
    if rc != 0:
        return mechrun.answer(state, top, slug, sub, gate, label, cmd, rc, scrub(_failed("pnpm db:migrate", rc, out), base))
    argv = list(mechshape.RING3) + ["--maxWorkers=1"] + files
    rc, out, _ = _step([sbx, "-f", profile] + argv, mechrun.TIMEOUT, worktree, {**env, "TEST_DATABASE_URL": url})
    red = red_files(out, files, worktree)
    if red:
        jsonfile.update(path(state, "reds.json"), functools.partial(_bump, label, red))
    return mechrun.answer(state, top, slug, sub, gate, label, cmd, rc, scrub(answer_text(cmd, rc, out), base))


def _register(key, db, top, d):
    d[key] = {"db": db, "top": top}


def drop_archived(state, archived, log):
    """archived(top, slug) 說已歸檔的卡：名稱等於算出的庫名、設定是本機、_test 結尾三條都成立才刪庫，刪掉後清它的紅燈次數。
    任一條不成立寫一行 log 不刪，下一輪再看。"""
    dbs = jsonfile.load(path(state, "dbs.json"))
    for key, rec in sorted(dbs.items()):
        repo, slug = key.split("/", 1)
        if not archived(rec["top"], slug):
            continue
        base, why = base_url(state)
        sbx = mechshape.sandbox()
        if base is None or sbx is None or rec["db"] != db_name(prefix_of(base), slug) or not DB_NAME.match(rec["db"]):
            log("?? %s 已歸檔，測試庫 %s 不刪：%s" % (key, rec["db"], why or ("找不到 sandbox-exec" if sbx is None else "庫名跟卡名算出的不同")))
            continue
        profile = mechrun.write_profile(state, key, "drop-db", rec["top"])
        rc, out = db_op("drop", rec["db"], base, rec["top"], sbx, profile)
        if rc != 0:
            log("?? %s 已歸檔，刪測試庫 %s 失敗（exit %s），下一輪再刪：%s" % (key, rec["db"], rc, scrub(" ".join(out.split())[-200:], base)))
            continue
        jsonfile.update(path(state, "dbs.json"), functools.partial(_forget_exact, key))
        jsonfile.update(path(state, "reds.json"), functools.partial(_forget, key))
        log("ok   %s 已歸檔，刪掉測試庫 %s 與紅燈次數" % (key, rec["db"]))


def _forget_exact(key, d):
    d.pop(key, None)


if __name__ == "__main__":
    if len(sys.argv) != 10 or sys.argv[1] != "run":
        sys.exit("usage: ring3.py run <state> <top> <slug> <sub 或空字串> <gate> <worktree> <label> <檔，換行分隔>")
    sys.exit(run(*sys.argv[2:]))
