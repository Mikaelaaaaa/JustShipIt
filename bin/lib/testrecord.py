"""測試執行紀錄的唯一讀寫與判定口：解析測試輸出、算工作樹指紋、寫受保護位置、判定每個檔。specs/test-run-record/spec.md。

用法（經 opsx test-record，見 bin/lib/test-record.sh）：
    $OPSX_PY -I testrecord.py add <主 repo 根> <cwd> <卡> <卡資料夾> <hook|answer> <指令>    輸出從 stdin；不是測試指令或認不得輸出時退出 3、不寫；answer 的指令可以是空字串
    $OPSX_PY -I testrecord.py verdict <主 repo 根> <cwd> <卡> [<檔>…]                        每檔一行 <檔>\tgreen|red|missing\t<原因>；全綠才退出 0
    $OPSX_PY -I testrecord.py fingerprint <cwd>                                              印 cwd 所在 worktree 的指紋
<cwd> 是指令跑的目錄：指紋取它所在的 worktree，輸出裡的相對路徑從它算。卡是 slug，子殼是 <主>--<子>。
紀錄只追加在 <OPSX_STATE_DIR>-protected/test-runs/<repo>/<卡>.jsonl；卡資料夾的 test-runs.json 是寫入時順手重寫的顯示用摘要，判定不讀。
"""
from __future__ import annotations

import datetime
import fcntl
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import authz  # noqa: E402
import safefile  # noqa: E402

NOT_RECOGNISED = 3

ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
OPERATOR = re.compile(r"^[();<>|&]+$")
CARD = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
PYTEST_PREFIXES = (["pytest"], ["uv", "run", "pytest"])
# python -m pytest 的 python：python、python3、python3.12 都算
PYTHON = re.compile(r"^python[0-9.]*$")

VITEST_FILE = re.compile(r"^\s*[✓↓×❯]\s+(?:\|[^|]+\|\s+)?(\S+)\s+\((\d+) tests?((?:\s*\|\s*\d+ [a-z]+)*)\)")
VITEST_TESTS = re.compile(r"^\s*Tests\s+(.+?)\s*$")
VITEST_TOTAL_SUFFIX = re.compile(r"\s*\(\d+\)$")
# todo 沒有真的跑，跟 skipped 一樣不算通過
VITEST_WORDS = {"passed": "passed", "failed": "failed", "skipped": "skipped", "todo": "skipped"}
COUNT = re.compile(r"^(\d+) ([a-z]+)$")

RUNSH_FILE = re.compile(r"^(PASS|FAIL) (\S+) \(\d+s\)$")
RUNSH_TOTAL = re.compile(r"^pass=(\d+) fail=(\d+)$")

PYTEST_SUMMARY = re.compile(r"^=*\s*(.+?) in [0-9.]+s(?: \([^)]*\))?\s*=*$")
PYTEST_FILE = re.compile(r"^(\S+\.py) ([.sFExX]+)\s*(?:\[\s*\d+%\])?$")
# xfailed 是預期失敗、沒有真的通過，算 skipped；xpassed 是真的跑過且通過
PYTEST_WORDS = {"passed": "passed", "xpassed": "passed", "failed": "failed", "error": "failed", "errors": "failed",
                "skipped": "skipped", "xfailed": "skipped"}
PYTEST_IGNORED = {"deselected", "warning", "warnings", "rerun", "reruns"}
PYTEST_CHARS = {".": "passed", "X": "passed", "F": "failed", "E": "failed", "s": "skipped", "x": "skipped"}


def zero() -> dict:
    return {"passed": 0, "skipped": 0, "failed": 0}


def split_cmd(cmd: str) -> list | None:
    """shell 斷詞；有換行、引號沒關、或任何 shell 運算子（管線、重導、串接、子程序）就回 None：輸出可能被濾掉、目錄可能換掉。"""
    if "\n" in cmd:
        return None
    lex = shlex.shlex(cmd, posix=True, punctuation_chars=True)
    lex.whitespace_split = True
    try:
        toks = list(lex)
    except ValueError:
        return None
    if not toks or any(OPERATOR.match(t) for t in toks):
        return None
    return toks


def command_kind(cmd: str) -> tuple | None:
    """認得的測試指令回 (格式, 參數)，格式是 vitest、runsh、pytest；其他回 None。"""
    toks = split_cmd(cmd)
    if toks is None:
        return None
    if toks[:2] == ["opsx", "vitest-queue"]:
        if len(toks) != 3:
            return None
        toks = split_cmd(toks[2])
        if toks is None:
            return None
    # vitest-queue 認的 TEST_DATABASE_URL=… 前綴
    while toks and ASSIGN.match(toks[0]):
        toks = toks[1:]
    if toks[:2] in (["pnpm", "vitest"], ["pnpm", "test"]):
        return "vitest", toks[2:]
    if toks[:2] == ["bash", "tests/run.sh"]:
        return "runsh", toks[2:]
    for prefix in PYTEST_PREFIXES:
        if toks[:len(prefix)] == prefix:
            return "pytest", toks[len(prefix):]
    if toks and PYTHON.match(toks[0]) and toks[1:3] == ["-m", "pytest"]:
        return "pytest", toks[3:]
    return None


def rel(path: str, cwd: str, wt: str) -> str:
    return os.path.normpath(os.path.relpath(os.path.join(cwd, path), wt))


def add_counts(files: dict, key: str, counts: dict) -> None:
    c = files.setdefault(key, zero())
    for k in c:
        c[k] += counts[k]


def parse_counts(parts: list, words: dict, ignored: set) -> dict | None:
    """「3 passed」這類片段加總成 passed/skipped/failed；有不認得的字就回 None。"""
    c = zero()
    for part in parts:
        m = COUNT.match(part.strip())
        if m is None:
            return None
        n, word = int(m.group(1)), m.group(2)
        if word in ignored:
            continue
        if word not in words:
            return None
        c[words[word]] += n
    return c


def parse_vitest(output: str, args: list, cwd: str, wt: str) -> tuple | None:
    totals = None
    for line in output.splitlines():
        m = VITEST_TESTS.match(line)
        if m is not None:
            body = VITEST_TOTAL_SUFFIX.sub("", m.group(1))
            totals = zero() if body == "no tests" else parse_counts(body.split("|"), VITEST_WORDS, set())
    if totals is None:
        return None
    files = {}
    for line in output.splitlines():
        m = VITEST_FILE.match(line)
        if m is None:
            continue
        c = parse_counts([p for p in m.group(3).split("|") if p.strip()], VITEST_WORDS, set())
        if c is None:
            return None
        c["passed"] = int(m.group(2)) - c["skipped"] - c["failed"]
        add_counts(files, rel(m.group(1), cwd, wt), c)
    return files, totals


def parse_runsh(output: str, args: list, cwd: str, wt: str) -> tuple | None:
    totals = None
    files = {}
    for line in output.splitlines():
        m = RUNSH_TOTAL.match(line)
        if m is not None:
            totals = {"passed": int(m.group(1)), "skipped": 0, "failed": int(m.group(2))}
            continue
        m = RUNSH_FILE.match(line)
        if m is not None:
            # run.sh 沒有案例數：一個檔通過算 passed 1，失敗算 failed 1
            add_counts(files, m.group(2), {"passed": int(m.group(1) == "PASS"), "skipped": 0, "failed": int(m.group(1) == "FAIL")})
    if totals is None:
        return None
    return files, totals


def parse_pytest(output: str, args: list, cwd: str, wt: str) -> tuple | None:
    totals = None
    for line in reversed(output.splitlines()):
        m = PYTEST_SUMMARY.match(line)
        if m is None:
            continue
        body = m.group(1)
        totals = zero() if body == "no tests ran" else parse_counts(body.split(","), PYTEST_WORDS, PYTEST_IGNORED)
        if totals is not None:
            break
    if totals is None:
        return None
    files = {}
    # 檔名一行太長時 pytest 會換行、重印檔名，所以同一個檔可能出現好幾行，加總
    for line in output.splitlines():
        m = PYTEST_FILE.match(line)
        if m is None:
            continue
        c = zero()
        for ch in m.group(2):
            c[PYTEST_CHARS[ch]] += 1
        add_counts(files, rel(m.group(1), cwd, wt), c)
    if not files:
        # -q 沒有每檔一行：檔名取參數裡存在的測試檔，每個檔記這次的總計
        for a in args:
            path = a.split("::", 1)[0]
            if path.endswith(".py") and os.path.isfile(os.path.join(cwd, path)):
                files[rel(path, cwd, wt)] = dict(totals)
    return files, totals


PARSERS = {"vitest": parse_vitest, "runsh": parse_runsh, "pytest": parse_pytest}


def git(cwd: str, *args: str) -> bytes:
    p = subprocess.run(["git", "-C", cwd, *args], capture_output=True)
    if p.returncode != 0:
        raise SystemExit("opsx test-record: git %s 在 %s 失敗：%s" % (" ".join(args), cwd, p.stderr.decode("utf-8", "replace").strip()))
    return p.stdout


def worktree_top(cwd: str) -> str:
    return git(cwd, "rev-parse", "--show-toplevel").decode("utf-8").strip()


def fingerprint(wt: str) -> str:
    """HEAD 的 tree、git diff HEAD、未追蹤且沒被 ignore 的檔。openspec/ 被 exclude，不算進去，勾 tasks.md 不會讓紀錄失效。"""
    h = hashlib.sha256()
    h.update(git(wt, "rev-parse", "HEAD^{tree}"))
    h.update(b"\0")
    h.update(git(wt, "diff", "HEAD", "--binary", "--no-ext-diff"))
    for name in sorted(git(wt, "ls-files", "--others", "--exclude-standard", "-z").split(b"\0")):
        if not name:
            continue
        path = os.path.join(wt, os.fsdecode(name))
        h.update(b"\0" + name + b"\0")
        if os.path.islink(path):
            h.update(os.fsencode(os.readlink(path)))
        elif os.path.isdir(path):
            # 未追蹤的巢狀 repo 列成 <dir>/，git 自己也不往裡看
            continue
        else:
            with open(path, "rb") as f:
                h.update(hashlib.sha256(f.read()).digest())
    return h.hexdigest()


def store_path(main_top: str, card: str) -> str:
    if not CARD.match(card):
        raise SystemExit("opsx test-record: 卡名 %r 不合格（只能是英數、點、底線、連字號，不能以符號開頭）" % card)
    return os.path.join(authz.protected_dir(os.environ["OPSX_STATE_DIR"]), "test-runs", os.path.basename(main_top), card + ".jsonl")


def load_records(path: str) -> list:
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        return []
    records = []
    for i, line in enumerate(lines, 1):
        try:
            records.append(json.loads(line))
        except json.JSONDecodeError as e:
            raise SystemExit("opsx test-record: %s 第 %d 行不是合法 JSON（%s）" % (path, i, e)) from e
    return records


def add(main_top: str, cwd: str, card: str, card_dir: str, source: str, cmd: str, output: str) -> int:
    if source not in ("hook", "answer"):
        raise SystemExit("opsx test-record: source 只能是 hook 或 answer，拿到 %r" % source)
    if source == "answer" and not cmd:
        # 人貼回的輸出沒有指令：照總結行認格式，先認到的算
        wt = worktree_top(cwd)
        parsed = next((p for p in (PARSERS[k](output, [], cwd, wt) for k in ("vitest", "runsh", "pytest")) if p is not None), None)
        if parsed is None:
            print("opsx test-record: 貼回的答案裡沒有認得的測試輸出，不寫紀錄", file=sys.stderr)
            return NOT_RECOGNISED
    else:
        kind = command_kind(cmd)
        if kind is None:
            print("opsx test-record: 不是測試指令，不寫紀錄：%s" % cmd, file=sys.stderr)
            return NOT_RECOGNISED
        wt = worktree_top(cwd)
        parsed = PARSERS[kind[0]](output, kind[1], cwd, wt)
        if parsed is None:
            print("opsx test-record: 不認得的 %s 輸出（找不到總結行），不寫紀錄：%s" % (kind[0], cmd), file=sys.stderr)
            return NOT_RECOGNISED
    files, totals = parsed
    rec = {"at": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "source": source, "cmd": cmd,
           "fingerprint": fingerprint(wt), "files": files, "totals": totals}
    path = store_path(main_top, card)
    protected = authz.protected_dir(os.environ["OPSX_STATE_DIR"])
    try:
        os.makedirs(protected, mode=0o700, exist_ok=True)
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        with safefile.open_lock(path + ".lock") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            with safefile.open_append(path) as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            runs = load_records(path)
    except PermissionError as e:
        raise SystemExit("opsx: 受保護位置 %s 寫不進去（%s）；這個動作要在沙盒外跑（hook 或 opsx answer），不能在 agent 的沙盒裡跑" % (protected, e)) from e
    safefile.write_atomic(os.path.join(card_dir, "test-runs.json"), json.dumps({"card": card, "runs": runs}, ensure_ascii=False, indent=1) + "\n")
    return 0


def match_keys(f: str) -> set:
    """查詢的檔名在紀錄裡可能的寫法：原樣、正規化後；tests/<名>.test.sh 在 tests/run.sh 的紀錄裡只叫 <名>。"""
    keys = {f, os.path.normpath(f)}
    base = os.path.basename(f)
    if base.endswith(".test.sh"):
        keys.add(base[:-len(".test.sh")])
    return keys


def judge(records: list, fp: str, f: str) -> tuple:
    keys = match_keys(f)
    for rec in reversed(records):
        if rec["fingerprint"] != fp:
            continue
        hits = [rec["files"][k] for k in sorted(keys) if k in rec["files"]]
        if hits:
            c = hits[0]
            break
    else:
        return "missing", "沒有跑在目前內容上的紀錄"
    reasons = []
    if c["failed"]:
        reasons.append("failed %d" % c["failed"])
    if c["skipped"]:
        reasons.append("skipped %d" % c["skipped"])
    if not reasons and c["passed"] < 1:
        reasons.append("0 cases")
    if reasons:
        return "red", ", ".join(reasons)
    return "green", "passed %d" % c["passed"]


def verdict(main_top: str, cwd: str, card: str, files: list) -> int:
    records = load_records(store_path(main_top, card))
    fp = fingerprint(worktree_top(cwd))
    all_green = True
    for f in files:
        result, reason = judge(records, fp, f)
        all_green = all_green and result == "green"
        print("%s\t%s\t%s" % (f, result, reason))
    return 0 if all_green else 1


USAGE = ("usage: testrecord.py add <主 repo 根> <cwd> <卡> <卡資料夾> <hook|answer> <指令>（輸出從 stdin）"
         " · verdict <主 repo 根> <cwd> <卡> [<檔>…] · fingerprint <cwd>")


def main(argv: list) -> int:
    verb = argv[1] if len(argv) > 1 else ""
    if verb == "add" and len(argv) == 8:
        return add(*argv[2:8], sys.stdin.buffer.read().decode("utf-8"))
    if verb == "verdict" and len(argv) >= 5:
        return verdict(argv[2], argv[3], argv[4], argv[5:])
    if verb == "fingerprint" and len(argv) == 3:
        print(fingerprint(worktree_top(argv[2])))
        return 0
    print(USAGE, file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv))
