"""測試執行紀錄的唯一讀寫與判定口：解析測試輸出、算工作樹指紋、寫受保護位置、判定每個檔。specs/test-run-record/spec.md。

用法（經 opsx test-record，見 bin/lib/test-record.sh）：
    $OPSX_PY -I testrecord.py add <主 repo 根> <cwd> <卡> <卡資料夾> <hook|answer> <指令> <gate 標題> <opened_at> <ok|failed>
        輸出從 stdin；failed 是指令以非 0 結束，這次的檔都不算綠；不是測試指令或認不得輸出時退出 3、不寫；answer 的指令是 gate 的建議原文，從中取出測試指令；取不到、有好幾條、建議帶 ::、貼回的答案沒帶跟它一樣的指令、或貼回的 pytest 輸出沒有每檔一行時只記總數，輸出有失敗則列到的檔（或建議裡那個檔）照寫成紅。
        輸出有兩行以上總結行、或 pytest 紀錄裡的檔沒有測試定義（從 SKIPPED 行認出的整檔跳過檔除外，它們只記 skipped）時退出 3、不寫；以失敗結束的執行照寫紅，貼回的答案看得到失敗時也當成失敗的執行照寫紅。
        寫進去的紀錄沒有每檔結果時照樣退出 0，stderr 印含「不算任何檔」的一句；pytest 有檔整檔跳過、沒加 -rs 看不出是哪個時也一樣，那句含「整檔跳過」。gate 標題非空時，現在的內容跟開那個 gate 時記的不同就退出 4、不寫
    $OPSX_PY -I testrecord.py gate <主 repo 根> <cwd> <卡> <gates.md>                        開著的 needs: run gate 各記一次當下的指紋；新記的 gate 建議的 pytest 帶 -q 或 -v 時 stderr 印含「不會算任何檔」的一句
    $OPSX_PY -I testrecord.py verdict <主 repo 根> <cwd> <卡> [<檔>…]                        每檔一行 <檔>\tgreen|red|missing\t<原因>；全綠才退出 0
    $OPSX_PY -I testrecord.py fingerprint <cwd>                                              印 cwd 所在 worktree 的指紋
<cwd> 是指令跑的目錄：指紋取它所在的 worktree，輸出裡的相對路徑從它算。卡是 slug，子殼是 <主>--<子>。
紀錄只追加在 <OPSX_STATE_DIR>-protected/test-runs/<repo>/<卡>.jsonl。
開 gate 時的指紋在同一個資料夾的 <卡>.gates.jsonl。
"""
from __future__ import annotations

import ast
import configparser
import datetime
import fcntl
import fnmatch
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import authz  # noqa: E402
import safefile  # noqa: E402

NOT_RECOGNISED = 3
NOT_SAME_CONTENT = 4

ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
OPERATOR = re.compile(r"^[();<>|&]+$")
CARD = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
PYTEST_PREFIXES = (["pytest"], ["uv", "run", "pytest"])
# python -m pytest 的 python：python、python3、python3.12 都算
PYTHON = re.compile(r"^python[0-9.]*$")

# typecheck 的檔在符號後多一個 TS 標籤，再接 project 名（vitest 3.2.4 getModuleLog）
VITEST_FILE = re.compile(r"^\s*([✓↓×❯])\s+(?:TS\s+)?(?:\|[^|]+\|\s+)?(\S+)\s+\((\d+) tests?((?:\s*\|\s*\d+ [a-z]+)*)\)")
# 檔本身失敗時印的符號（vitest 3.2.4 taskFail、suiteFail），失敗在案例以外時括號裡不會有 failed
VITEST_FAILED = {"×", "❯"}
VITEST_TESTS = re.compile(r"^\s*Tests\s+(.+?)\s*$")
VITEST_TOTAL_SUFFIX = re.compile(r"\s*\(\d+\)$")
# 總結形狀：字認不得也算（Tests  3 weird），Tests 開頭的一般句子（Tests for user module start）不算
VITEST_SUMMARY_SHAPE = re.compile(r"^(\d+ \w|no tests$)")
# todo 沒有真的跑，跟 skipped 一樣不算通過
VITEST_WORDS = {"passed": "passed", "failed": "failed", "skipped": "skipped", "todo": "skipped"}
# pytest subtests 的總結字有兩個詞（2 subtests passed）
COUNT = re.compile(r"^(\d+) ([a-z]+(?: [a-z]+)?)$")

RUNSH_FILE = re.compile(r"^(PASS|FAIL|SKIP) (\S+) \(\d+s\)$")
RUNSH_TOTAL = re.compile(r"^pass=(\d+) fail=(\d+)(?: skip=(\d+))?$")
RUNSH_WORDS = {"PASS": "passed", "FAIL": "failed", "SKIP": "skipped"}
# tests/run.sh 也跑這個資料夾的 test_*.py，紀錄裡只叫 test_<名>
RUNSH_PY_DIR = "herdr-board/tests"

PYTEST_SUMMARY = re.compile(r"^=*\s*(.+?) in [0-9.]+s(?: \([^)]*\))?\s*=*$")
PYTEST_FILE = re.compile(r"^(\S+\.py) ([.sFExXRuy-]+)\s*(?:\[\s*\d+%\])?$")
# 不管進度字元認不認得，以 .py 路徑加空白開頭的就是檔行；-q 的 traceback（.py:5:）、短摘要（FAILED …）
# 與 -v 的案例行（檔::案例，參數 id 裡可能有 .py 加空白）不是
PYTEST_FILE_SHAPE = re.compile(r"^[^\s:]+\.py\s")
# pytest-cov 的表格行：路徑後面是數字欄再接百分比（term-missing 還有 Missing 欄），不是檔行
PYTEST_COV_ROW = re.compile(r"^\S+\.py(?:\s+\d+)+\s+\d+(?:\.\d+)?%(?:\s.*)?$")
PYTEST_CONT = re.compile(r"^([.sFExXRuy-]+)\s*(?:\[\s*\d+%\])?$")
# import 時就整個模組 skip 的檔只在 collected 行留下數字，沒有進度字元
PYTEST_COLLECTED = re.compile(r"^(?:collecting \.\.\. )?collected \d+ items?(.*)$")
PYTEST_MODULE_SKIPPED = re.compile(r"(\d+) skipped")
# -rs／-ra 的 short summary 才印，整檔跳過的檔只有這裡寫得出檔名
PYTEST_SKIPPED_LINE = re.compile(r"^SKIPPED \[(\d+)\] (\S+\.py):(\d+): ")
# SKIPPED 行裡不符合 python_files 的路徑是 helper 或 conftest，不是被跳過的測試檔；設定檔照 pytest 找的順序
PYTEST_DEFAULT_FILES = ["test_*.py", "*_test.py"]
PYTEST_CONFIG_FILES = ("pytest.ini", ".pytest.ini", "pyproject.toml", "tox.ini", "setup.cfg")
# xfailed 是預期失敗、沒有真的通過，算 skipped；xpassed 是真的跑過且通過；deselected 是 -m／-k 篩掉沒跑的
PYTEST_WORDS = {"passed": "passed", "xpassed": "passed", "failed": "failed", "error": "failed", "errors": "failed",
                "skipped": "skipped", "xfailed": "skipped", "deselected": "skipped",
                "subtests failed": "failed", "subtests skipped": "skipped", "subtests xfailed": "skipped"}
PYTEST_IGNORED = {"warning", "warnings", "rerun", "reruns", "subtests passed"}
PYTEST_DESELECTED = re.compile(r"(\d+) deselected")
# R 是 pytest-rerunfailures 重跑前的記號，最後的結果字元跟在後面，R 本身不算案例。
# u 是 subtest，意思隨 verbosity 變（預設是失敗、-q／-v 是通過），不算案例：subtest 失敗時母案例一定印 F。
# - 是 subtest skip，y 是 subtest xfail，跟 s、x 一樣算 skipped
PYTEST_CHARS = {".": "passed", "X": "passed", "F": "failed", "E": "failed", "s": "skipped", "x": "skipped", "R": None,
                "u": None, "-": "skipped", "y": "skipped"}


def zero() -> dict:
    return {"passed": 0, "skipped": 0, "failed": 0}


def breakdown(c: dict) -> str:
    return "、".join("%s %d" % (k, c[k]) for k in ("passed", "skipped", "failed"))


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


def has_test_segment(cmd: str) -> bool:
    """被 shell 運算子切開的某一段是認得的測試指令：整條不記，但 agent 跑的確實是測試。"""
    if "\n" in cmd:
        return False
    lex = shlex.shlex(cmd, posix=True, punctuation_chars=True)
    lex.whitespace_split = True
    try:
        toks = list(lex)
    except ValueError:
        return False
    seg: list = []
    for t in toks + [";"]:
        if OPERATOR.match(t):
            # 2>&1 這類重導把檔案描述子留在前一段尾巴，拿掉才認得出指令
            while seg and seg[-1].isdigit():
                seg.pop()
            if seg and command_kind(shlex.join(seg)) is not None:
                return True
            seg = []
        else:
            seg.append(t)
    return False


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
    if toks[:3] == ["pnpm", "exec", "vitest"]:
        return "vitest", toks[3:]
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
    # 總結形狀的行都數，兩行以上由 add 拒收；以失敗結束的執行不拒收，總數取最後一行讀得出數字的
    totals, summaries = None, 0
    for line in output.splitlines():
        m = VITEST_TESTS.match(line)
        if m is None:
            continue
        body = VITEST_TOTAL_SUFFIX.sub("", m.group(1))
        if VITEST_SUMMARY_SHAPE.match(body):
            summaries += 1
        c = zero() if body == "no tests" else parse_counts(body.split("|"), VITEST_WORDS, set())
        if c is not None:
            totals = c
    if totals is None:
        return None
    files = vitest_files(output, cwd, wt)
    return None if files is None else (files, totals, 0, 0, set(), summaries, False)


def vitest_files(output: str, cwd: str, wt: str) -> dict | None:
    """每檔行加總成 {檔: 計數}；有一行的計數認不得就回 None。"""
    files = {}
    listing = []
    for line in output.splitlines():
        m = VITEST_FILE.match(line)
        if m is None:
            continue
        c = parse_counts([p for p in m.group(4).split("|") if p.strip()], VITEST_WORDS, set())
        if c is None:
            return None
        # 檔本身失敗、括號裡卻沒寫失敗數時，看不出哪幾個案例沒過，整個檔都算失敗；0 個案例也至少算 1 個，檔才會判紅（design D13）
        if m.group(1) in VITEST_FAILED and not c["failed"]:
            c["failed"] = max(1, int(m.group(3)) - c["skipped"])
        c["passed"] = max(0, int(m.group(3)) - c["skipped"] - c["failed"])
        add_counts(files, vitest_key(m.group(2), cwd, wt, listing), c)
    return files


def vitest_key(printed: str, cwd: str, wt: str, listing: list) -> str:
    # vitest 印的路徑相對 project 的 root（root: apps/web 印 components/x.test.tsx）：
    # 相對 cwd 找不到時，換成 cwd 底下結尾相同的唯一一個檔；零個或兩個以上照原樣，交給存在性檢查擋
    k = rel(printed, cwd, wt)
    if os.path.isfile(os.path.join(wt, k)):
        return k
    if not listing:
        out = git(wt, "ls-files", "-z", "--cached", "--others", "--exclude-standard").decode("utf-8", "replace")
        listing.append([p for p in out.split("\0") if p])
    suffix = "/" + os.path.normpath(printed)
    base = rel(".", cwd, wt)
    hits = [p for p in listing[0] if p.endswith(suffix) and under(p, base)]
    return hits[0] if len(hits) == 1 else k


def parse_runsh(output: str, args: list, cwd: str, wt: str) -> tuple | None:
    totals = None
    files = {}
    for line in output.splitlines():
        m = RUNSH_TOTAL.match(line)
        if m is not None:
            totals = {"passed": int(m.group(1)), "skipped": int(m.group(3) or 0), "failed": int(m.group(2))}
            continue
        m = RUNSH_FILE.match(line)
        if m is not None:
            # run.sh 沒有案例數：一個檔算 1 個案例
            add_counts(files, m.group(2), {**zero(), RUNSH_WORDS[m.group(1)]: 1})
    if totals is None:
        return None
    # shortcut: run.sh 的總結行不數（design D9），測試只在失敗或 skip 時被縮排印出，印不出 pass= 開頭的行；背景程序晚印的假行要擋時再數
    return files, totals, 0, 0, set(), 1, False


def picks_cases(args: list) -> bool:
    """pytest 參數帶 :: 是只挑檔裡的幾個案例跑，不代表整個檔。"""
    return any("::" in a for a in args)


def pytest_section(path: str) -> dict | None:
    """一個設定檔裡的 pytest 設定；檔不在、沒有 pytest 的段落或讀不了，回 None（pytest.ini 有檔就算，段落可以是空的）。"""
    name = os.path.basename(path)
    if not os.path.isfile(path):
        return None
    try:
        if name.endswith(".toml"):
            import tomllib
            with open(path, "rb") as f:
                tool = tomllib.load(f).get("tool", {}).get("pytest")
            return None if tool is None else tool.get("ini_options", tool)
        cp = configparser.ConfigParser(interpolation=None)
        cp.read(path, encoding="utf-8")
    except (OSError, ValueError, ImportError, configparser.Error):
        return None
    section = {"setup.cfg": "tool:pytest"}.get(name, "pytest")
    if cp.has_section(section):
        return dict(cp[section])
    return {} if name in ("pytest.ini", ".pytest.ini") else None


def pytest_opt_values(args: list, short: str, long: str) -> list:
    """一個帶值選項的每個值，四種寫法都認：-c x、-cx、--config-file=x、--config-file x。"""
    values = []
    for prev, a in zip([""] + args, args):
        if prev in (short, long):
            values.append(a)
        elif a.startswith(long + "="):
            values.append(a[len(long) + 1:])
        elif a.startswith(short) and a != short and not a.startswith("--"):
            values.append(a[len(short):])
    return values


def python_files_value(section: dict) -> list:
    value = section.get("python_files") or PYTEST_DEFAULT_FILES
    return value.split() if isinstance(value, str) else list(value)


def pytest_python_files(args: list, cwd: str) -> list:
    """照 pytest 找設定的規則（design D6、D9）：-o python_files= 蓋過一切；-c 指定的設定只讀那份；
    否則從參數路徑的共同上層往上，每層依序看 PYTEST_CONFIG_FILES，第一個有 pytest 設定的就是。"""
    overrides = [v.split("=", 1)[1] for v in pytest_opt_values(args, "-o", "--override-ini") if v.startswith("python_files=")]
    if overrides:
        return overrides[-1].split()
    configs = pytest_opt_values(args, "-c", "--config-file")
    if configs:
        return python_files_value(pytest_section(os.path.join(cwd, configs[-1])) or {})
    paths = [os.path.abspath(os.path.join(cwd, a)) for prev, a in zip([""] + args, args)
             if prev not in PYTEST_VALUE_OPTS and not a.startswith("-") and os.path.exists(os.path.join(cwd, a))]
    d = os.path.commonpath(paths) if paths else os.path.abspath(cwd)
    d = d if os.path.isdir(d) else os.path.dirname(d)
    while True:
        for name in PYTEST_CONFIG_FILES:
            section = pytest_section(os.path.join(d, name))
            if section is not None:
                return python_files_value(section)
        if os.path.dirname(d) == d:
            return PYTEST_DEFAULT_FILES
        d = os.path.dirname(d)


def is_test_module(key: str, patterns: list) -> bool:
    # 照 pytest 的 fnmatch_ex（design D10）：樣式不帶 / 時比對檔名；帶 / 時在前面補 */ 比對完整路徑，
    # 前面可以有任意上層資料夾。pytest 比的是絕對路徑，key 是相對路徑，所以 key 前面補 / 才比得到最上層的檔
    return any(fnmatch.fnmatch("/" + key, "*/" + p) if "/" in p else fnmatch.fnmatch(os.path.basename(key), p)
               for p in patterns)


def module_level(path: str, line: int) -> bool:
    """這一行不在任何函式裡：import 時就執行的 skip 才會讓整個檔跳過，函式裡的是呼叫它的案例被跳過。讀不了或解析不了的檔當成不是。"""
    try:
        with open(path, "rb") as f:
            tree = ast.parse(f.read())
    except (OSError, SyntaxError, ValueError):
        return False
    return not any(isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)) and n.lineno <= line <= n.end_lineno
                   for n in ast.walk(tree))


def parse_pytest(output: str, args: list, cwd: str, wt: str) -> tuple | None:
    """最後一項為真表示檔是從參數補出來的（-q 輸出沒有每檔一行），不是從輸出讀到的。"""
    # 讀得出數字的總結行都數，兩行以上由 add 拒收；以失敗結束的執行不拒收，總數取最後一行
    totals, body, summaries = None, "", 0
    for line in output.splitlines():
        m = PYTEST_SUMMARY.match(line)
        if m is None:
            continue
        c = zero() if m.group(1) == "no tests ran" else parse_counts(m.group(1).split(","), PYTEST_WORDS, PYTEST_IGNORED)
        if c is not None:
            totals, body, summaries = c, m.group(1), summaries + 1
    if totals is None:
        return None
    files = {}
    # 一個檔的進度字元太多時 pytest 會換行，接續行只有進度字元、沒有檔名，算給緊接在上面的檔；
    # 同一個檔也可能在好幾行帶著檔名出現，加總
    current, module_skipped, skipped_lines = None, 0, []
    for line in output.splitlines():
        m = PYTEST_COLLECTED.match(line)
        if m is not None:
            s = PYTEST_MODULE_SKIPPED.search(m.group(1))
            module_skipped = int(s.group(1)) if s else 0
        m = PYTEST_SKIPPED_LINE.match(line)
        if m is not None:
            skipped_lines.append((rel(m.group(2), cwd, wt), int(m.group(3)), int(m.group(1))))
            continue
        m = PYTEST_FILE.match(line)
        if m is not None:
            current, chars = rel(m.group(1), cwd, wt), m.group(2)
        else:
            m = PYTEST_CONT.match(line)
            if m is None or current is None:
                # -q 的進度行前面沒有檔行，不屬於任何檔
                current = None
                continue
            chars = m.group(1)
        c = zero()
        for ch in chars:
            if PYTEST_CHARS[ch] is not None:
                c[PYTEST_CHARS[ch]] += 1
        add_counts(files, current, c)
    m = PYTEST_DESELECTED.search(body)
    deselected = int(m.group(1)) if m else 0
    # 路徑在檔行裡的是案例層級的 skip，已經算過。skip 由 helper 模組觸發時 pytest 印的是 helper 的路徑，
    # 所以只有照專案設定算是測試檔、在指令範圍內、skip 又寫在函式外的，才是整檔跳過的檔。
    # 它們加起來超過標頭的 K 表示認錯了，一個都不記成檔
    in_scope, patterns, whole = pytest_in_scope(args, cwd, wt), pytest_python_files(args, cwd), {}
    for k, line, n in skipped_lines:
        if k not in files and is_test_module(k, patterns) and in_scope(k) and module_level(os.path.join(wt, k), line):
            whole[k] = whole.get(k, 0) + n
    if sum(whole.values()) > module_skipped:
        whole = {}
    # 沒有檔行（-v、-q）時，補進來的檔加篩掉的數要正好是總數，才不會有案例分不出屬於哪個檔
    if not files and sum(whole.values()) + deselected != sum(totals.values()):
        whole = {}
    module_skipped -= sum(whole.values())
    if files or whole:
        return {**files, **{k: {**zero(), "skipped": n} for k, n in whole.items()}}, totals, \
            deselected, module_skipped, set(whole), summaries, False
    # -q 沒有每檔一行，只有整次的總計：參數只有一個測試檔時總計就是它的，有別的檔或資料夾時分不出來，不寫每檔紀錄。
    # 輸出裡有檔行形狀的行卻解析不出檔時，那是字元認不得的檔行或測試印出的字，不是 -q 格式，通過的不補（design D3）；
    # 有失敗的照樣補，補出來只會判紅，不讓同內容較舊的綠留下（design D2）
    paths = {a for a in args if os.path.exists(os.path.join(cwd, a))}
    shaped = any(PYTEST_FILE_SHAPE.match(line) and not PYTEST_COV_ROW.match(line) for line in output.splitlines())
    if len(paths) == 1 and next(iter(paths)).endswith(".py") and (totals["failed"] or not shaped):
        files[rel(next(iter(paths)), cwd, wt)] = dict(totals)
    return files, totals, 0, 0 if files else module_skipped, set(), summaries, bool(files)


PARSERS = {"vitest": parse_vitest, "runsh": parse_runsh, "pytest": parse_pytest}


def under(key: str, root: str) -> bool:
    r = os.path.relpath(key, root)
    return r != ".." and not r.startswith("../")


# 每種格式一個：給指令參數，回「紀錄裡這個檔存在、且在這次指令的範圍內」的判斷。
# 範圍猜不準時一律往放寬的方向猜，合法的跑法不能被擋。
PYTEST_VALUE_OPTS = {"--ignore", "--ignore-glob", "--deselect", "--cov", "--rootdir", "--confcutdir",
                     "--basetemp", "-c", "--config-file", "--junitxml", "--junit-xml", "--cov-config",
                     "--cache-dir", "--log-file", "-k", "-m", "-p", "-o", "--override-ini", "--tb", "-n", "--durations"}


def pytest_in_scope(args: list, cwd: str, wt: str):
    # 設定檔（-c pyproject.toml）也是存在的路徑，只認 .py 檔與資料夾；
    # 帶值選項（--ignore tests/slow、-m e2e）後面那個剛好是資料夾也不算，不然範圍會縮成那個資料夾
    roots = [rel(a, cwd, wt) for prev, a in zip([""] + args, args)
             if prev not in PYTEST_VALUE_OPTS
             and (os.path.isdir(os.path.join(cwd, a)) or (a.endswith(".py") and os.path.isfile(os.path.join(cwd, a))))]
    roots = roots or [rel(".", cwd, wt)]
    return lambda k: os.path.isfile(os.path.join(wt, k)) and any(under(k, r) for r in roots)


def vitest_in_scope(args: list, cwd: str, wt: str):
    # 緊跟在不帶 = 的選項後面的可能是選項的值（--config vitest.config.ts），不當篩選字
    filters = [vitest_filter(a, cwd, wt) for prev, a in zip([""] + args, args)
               if not a.startswith("-") and ("." in a or "/" in a) and not (prev.startswith("-") and "=" not in prev)]
    base = rel(".", cwd, wt)
    return lambda k: (os.path.isfile(os.path.join(wt, k)) and under(k, base)
                      and (not filters or any(f in k.lower() for f in filters)))


def vitest_filter(a: str, cwd: str, wt: str) -> str:
    # vitest 認得 a.test.ts:12、./a.test.ts、絕對路徑，比對不分大小寫：換成跟紀錄的鍵同一種寫法
    a = re.sub(r":\d+$", "", a)
    # .integration.test 這種點開頭的是子字串，不是路徑
    if a.startswith(("./", "../")) or os.path.isabs(a):
        a = rel(a, cwd, wt)
    return a.lower()


def runsh_in_scope(args: list, cwd: str, wt: str):
    # run.sh 跑的是 cwd 的 tests/*.test.sh 與 herdr-board/tests/test_*.py，判法跟 run.sh 的 picked 一樣：
    # .test.sh 結尾的過濾字只看最後一段、要整個檔名相同；其他過濾字是「/檔名」（含副檔名）含它就算（開頭加 / 錨定檔名開頭）；沒給過濾字全部都算
    filters = [os.path.basename(a) if a.endswith(".test.sh") else a for a in args]

    def picked(name: str) -> bool:
        return not filters or any(name == f if f.endswith(".test.sh") else f in "/" + name for f in filters)

    return lambda k: any(picked(os.path.basename(p)) and os.path.isfile(p)
                         for p in (os.path.join(cwd, "tests", k + ".test.sh"), os.path.join(cwd, RUNSH_PY_DIR, k + ".py")))


IN_SCOPE = {"vitest": vitest_in_scope, "runsh": runsh_in_scope, "pytest": pytest_in_scope}


def git(cwd: str, *args: str, env: dict | None = None) -> bytes:
    p = subprocess.run(["git", "-C", cwd, *args], capture_output=True, env=env)
    if p.returncode != 0:
        raise SystemExit("opsx test-record: git %s 在 %s 失敗：%s" % (" ".join(args), cwd, p.stderr.decode("utf-8", "replace").strip()))
    return p.stdout


def worktree_top(cwd: str) -> str:
    return git(cwd, "rev-parse", "--show-toplevel").decode("utf-8").strip()


def fingerprint(wt: str) -> str:
    """工作樹內容的 tree id：已追蹤檔的現況加上未追蹤且沒被 ignore 的檔，用一份暫存 index 跑 git add -A 再 write-tree。
    只看內容，所以跑完測試再 stage 或 commit 同一份內容，指紋不變；openspec/ 被 exclude，勾 tasks.md 也不變。"""
    index = os.path.join(wt, git(wt, "rev-parse", "--git-path", "index").decode("utf-8").strip())
    fd, tmp = tempfile.mkstemp(prefix="opsx-fingerprint-")
    os.close(fd)
    try:
        # 從真的 index 起步，git add 才能用它的 stat 快取，不用把每個檔重讀一次。
        # copy2 留住 mtime：git 靠 index 的 mtime 找出同一秒寫入的檔來重讀，mtime 變新就會漏看大小相同的改動
        if os.path.exists(index):
            shutil.copy2(index, tmp)
        else:
            os.unlink(tmp)
        env = dict(os.environ, GIT_INDEX_FILE=tmp)
        git(wt, "add", "-A", env=env)
        return git(wt, "write-tree", env=env).decode("utf-8").strip()
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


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


def append_record(path: str, rec: dict) -> None:
    """在受保護位置的 jsonl 接一行。"""
    protected = authz.protected_dir(os.environ["OPSX_STATE_DIR"])
    try:
        os.makedirs(protected, mode=0o700, exist_ok=True)
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        with safefile.open_lock(path + ".lock") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            with safefile.open_append(path) as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
    except PermissionError as e:
        raise SystemExit("opsx: 受保護位置 %s 寫不進去（%s）；這個動作要在沙盒外跑（hook 或 opsx answer），不能在 agent 的沙盒裡跑" % (protected, e)) from e


def now_iso() -> str:
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def gates_path(main_top: str, card: str) -> str:
    return store_path(main_top, card)[:-len(".jsonl")] + ".gates.jsonl"


def opened_fingerprint(path: str, gate: str, opened_at: str):
    """開這個 gate 時記的指紋；同名的 gate 重開過，所以認標題加 opened_at。沒記到回 None。"""
    return next((r["fingerprint"] for r in load_records(path) if (r["gate"], r["opened_at"]) == (gate, opened_at)), None)


def gate(main_top: str, cwd: str, card: str, gates_md: str) -> int:
    """開著的 needs: run gate 各記一次當下的指紋；記過的不動，之後改了內容才比得出來。"""
    import gateowed  # 只有這個動作要讀 gates.md，add 與 verdict 每次跑測試都用，不多載一串模組
    path = gates_path(main_top, card)
    with open(gates_md, encoding="utf-8") as f:
        waiting = [g for g in gateowed.parse_gates(f.read()) if g.get("status") == "open" and g.get("needs") == "run"]
    new = [g for g in waiting if opened_fingerprint(path, g["id"], g.get("opened_at", "")) is None]
    if new:
        fp = fingerprint(worktree_top(cwd))
        for g in new:
            append_record(path, {"gate": g["id"], "opened_at": g.get("opened_at", ""), "fingerprint": fp, "at": now_iso()})
            # 趁 agent 還能改建議時告訴它，不擋 gate：目標 repo 的 addopts = -q 本來就抓不到（design D7、D8）
            if suggests_no_file_lines(g.get("建議", "")):
                print("opsx test-record: gate %s 建議的 pytest 指令改了輸出格式，貼回的輸出沒有每檔一行，不會算任何檔；改成預設格式（不帶 -q、-v）的指令" % g["id"], file=sys.stderr)
    return 0


# 短旗標組合從頭讀到第一個帶值的字母（r、k、m、p、n、o、W、c）為止，後面是那個選項的值：-vrA、-qrf、-vk 算，-kquery、-rA 不算
PYTEST_VERBOSITY_SHORT = re.compile(r"^-[sxl]*[qv]")
PYTEST_VERBOSITY_LONG = re.compile(r"^--verbosity(?:=(.*))?$")


def suggests_no_file_lines(text: str) -> bool:
    """建議裡的測試指令是 pytest 且改了 verbosity（-q、-v、--quiet、--verbose、--verbosity 非 0，或從頭有 q、v 的短旗標組合），輸出就不會有每檔一行（design D8、D9）。"""
    cmd, _ = suggested_command(text)
    kind = command_kind(cmd) if cmd else None
    if kind is None or kind[0] != "pytest":
        return False
    args = kind[1]
    for i, a in enumerate(args):
        if a in ("--quiet", "--verbose") or PYTEST_VERBOSITY_SHORT.match(a):
            return True
        m = PYTEST_VERBOSITY_LONG.match(a)
        if m:
            value = m.group(1) if m.group(1) is not None else (args[i + 1] if i + 1 < len(args) else "0")
            if value.strip() not in ("0", "+0", "-0"):
                return True
    return False


def suggested_command(text: str) -> tuple:
    """gate 建議裡的測試指令，與只記總數時的原因（空字串是可以寫每檔紀錄）。
    反引號片段與整行裡認得的測試指令剛好一條才用它；建議原文帶 :: 時用它判格式，但只記總數（design D12）。"""
    found = []
    for cand in re.findall(r"`([^`]+)`", text) + [text.strip()]:
        if command_kind(cand) is not None and cand not in found:
            found.append(cand)
    if not found:
        return "", "gate 的建議裡取不到測試指令，看不出貼回的輸出跑了哪些檔"
    if len(found) > 1:
        return "", "gate 的建議裡有好幾條測試指令，看不出貼回的是哪一條的輸出"
    if "::" in text and command_kind(found[0])[0] == "pytest":
        return found[0], "gate 的建議帶 ::，只挑了案例跑"
    return found[0], ""


ANSWER_PROMPTS = ("$ ", "% ", "協調者代跑：")


def answered_command(text: str) -> str | None:
    """答案第一個非空行認得的測試指令，行首的提示字元與「協調者代跑：」拿掉，代跑那行只取 → 之前。
    只看第一行：後面是測試輸出，測試印得出跟建議一樣的指令行。"""
    s = next((line.strip() for line in text.splitlines() if line.strip()), "")
    prompt = next((p for p in ANSWER_PROMPTS if s.startswith(p)), "")
    s = s[len(prompt):]
    if prompt == "協調者代跑：":
        s = s.split(" → ", 1)[0]
    return s if command_kind(s) is not None else None


def answer_uncounted(suggested: str, output: str) -> str:
    """答案帶的指令跟建議的斷詞後一樣才回空字串；沒帶或不一樣回只記總數的原因（design D6）。"""
    ran = answered_command(output)
    if ran is None:
        return "貼回的答案第一行沒帶實際跑的指令，看不出跑了哪些檔；要算數就用 gate 建議的指令跑整個檔，連那行指令一起貼回"
    if split_cmd(ran) != split_cmd(suggested):
        return "貼回的答案跑的指令（%s）跟 gate 建議的（%s）不一樣" % (ran, suggested)
    return ""


def is_test_function(n: ast.AST) -> bool:
    return isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef)) and n.name.startswith("test")


def is_test_name(name: str) -> bool:
    return name.startswith(("test", "Test"))


def is_test_class(n: ast.ClassDef) -> bool:
    """有 object 以外基底的類別可能從基底繼承案例，算有；沒有基底的要 Test 開頭，自己或巢狀類別裡有 test 方法。"""
    if any(not (isinstance(b, ast.Name) and b.id == "object") for b in n.bases):
        return True
    return n.name.startswith("Test") and any(
        is_test_function(m) or isinstance(m, ast.ClassDef) and is_test_class(m) for m in n.body)


def top_level(body: list) -> list:
    """頂層敘述，含頂層 if／try／with 區塊裡的；不進函式與類別內部。"""
    out = []
    for n in body:
        out.append(n)
        if isinstance(n, (ast.If, ast.With, ast.Try)):
            children = n.body + getattr(n, "orelse", []) + getattr(n, "finalbody", [])
            for h in getattr(n, "handlers", []):
                children += h.body
            out.extend(top_level(children))
    return out


def defines_test(n: ast.AST) -> bool:
    if is_test_function(n):
        return True
    if isinstance(n, ast.ClassDef):
        return is_test_class(n)
    if isinstance(n, ast.ImportFrom):
        return any(is_test_name(a.asname or a.name) for a in n.names)
    if isinstance(n, ast.Assign) and not isinstance(n.value, ast.Constant):
        return any(isinstance(t, ast.Name) and is_test_name(t.id) for t in n.targets)
    return False


def no_test_reason(path: str) -> str:
    """pytest 檔確定沒有案例時回原因，看不出沒有就回空字串；只讀語法樹，不 import（design D13）。
    shortcut: 只認 pytest 預設的命名，也不看 __test__，改了 python_functions／python_classes 的 repo 會被誤擋，要支援時改讀 pytest 設定。"""
    try:
        with open(path, "rb") as f:
            tree = ast.parse(f.read())
    except (SyntaxError, ValueError) as e:
        return "解析不了（opsx 用的 python %d.%d 讀不懂這個檔：%s）" % (sys.version_info[0], sys.version_info[1], e)
    except OSError as e:
        return "讀不了（%s）" % e
    if any(defines_test(n) for n in top_level(tree.body)):
        return ""
    return "沒有測試定義（沒有 test 開頭的函式、收得到的測試類別或匯入的 test 名字，輸出裡可能有測試印出的假檔行）"


def guess_format(output: str, cwd: str) -> tuple | None:
    """不知道是哪條指令的輸出：照總結行認格式，先認到的算，回 ((格式, []), 解析結果)；都認不得回 None。"""
    wt = worktree_top(cwd)
    for fmt in ("vitest", "runsh", "pytest"):
        parsed = PARSERS[fmt](output, [], cwd, wt)
        if parsed is not None:
            return (fmt, []), parsed
    return None


def add(main_top: str, cwd: str, card: str, card_dir: str, source: str, cmd: str, gate_id: str, opened_at: str, outcome: str, output: str) -> int:
    if source not in ("hook", "answer"):
        raise SystemExit("opsx test-record: source 只能是 hook 或 answer，拿到 %r" % source)
    # 非空時這筆只記總數、不算任何檔，值是原因
    uncounted = ""
    # 判斷依據取自 gate 自己寫的建議，不是人貼回的輸出（D5）
    if source == "answer":
        cmd, uncounted = suggested_command(cmd)
        if cmd and not uncounted:
            uncounted = answer_uncounted(cmd, output)
    if source == "answer" and not cmd:
        wt = worktree_top(cwd)
        guessed = guess_format(output, cwd)
        if guessed is None:
            print("opsx test-record: 貼回的答案裡沒有認得的測試輸出，不寫紀錄", file=sys.stderr)
            return NOT_RECOGNISED
        kind, parsed = guessed
    else:
        kind = command_kind(cmd)
        if kind is None:
            if split_cmd(cmd) is None and has_test_segment(cmd):
                print("opsx test-record: 測試指令帶了 shell 運算子（管線、重導、串接），不寫紀錄：%s" % cmd, file=sys.stderr)
                return NOT_RECOGNISED
            print("opsx test-record: 不是測試指令，不寫紀錄：%s" % cmd, file=sys.stderr)
            return NOT_RECOGNISED
        if not uncounted and kind[0] == "pytest" and picks_cases(kind[1]):
            uncounted = "pytest 用 :: 只挑了檔裡的案例跑"
        wt = worktree_top(cwd)
        parsed = PARSERS[kind[0]](output, kind[1], cwd, wt)
        if parsed is None and outcome == "failed" and kind[0] == "vitest":
            # 逾時被殺的 vitest 印了每檔行、還沒印總數行：整次失敗，列到的檔都判紅，總數就是每檔加總
            files = vitest_files(output, cwd, wt)
            if files:
                parsed = files, {k: sum(c[k] for c in files.values()) for k in zero()}, 0, 0, set(), 0, False
        # 人貼回的不一定是建議那條指令的輸出：格式對不上時照總結行認，只記總數（D15）
        if parsed is None and source == "answer":
            guessed = guess_format(output, cwd)
            if guessed is not None:
                kind, parsed = guessed
                uncounted = "貼回的輸出不是 gate 建議那條指令（%s）的格式，看不出跑了哪些檔" % cmd
        if parsed is None:
            print("opsx test-record: 不認得的 %s 輸出（找不到總結行），不寫紀錄：%s" % (kind[0], cmd), file=sys.stderr)
            return NOT_RECOGNISED
    # unlisted 是整個模組在 import 時 skip 掉、又對不到檔名的數目，只在比對總數時補上，不算到列出的檔；
    # whole 是對到檔名的整檔跳過的檔，它們沒有收進任何案例，篩掉的案例不會在裡面
    files, totals, unattributed, unlisted, whole, summaries, from_args = parsed
    # 貼回的輸出沒列出檔（-q、-v），看不出人跑的是整個檔還是單一案例，總數不算給建議裡的檔（design D1、D2、D8）
    if source == "answer" and from_args and not uncounted:
        uncounted = "貼回的輸出沒有每檔一行，看不出跑了整個檔；改用預設格式（不帶 -q、-v）重跑"
    # 檔行的失敗符號（vitest ❯／×）可能是總數沒算到的失敗，也算這次有失敗
    failed_seen = totals["failed"] > 0 or any(c["failed"] for c in files.values())
    # 只記總數的紀錄看不出跑的範圍，不能讓檔變綠；但輸出有失敗時列到的檔照寫成紅，不讓同內容較舊的綠繼續算數
    if uncounted:
        if failed_seen:
            outcome = "failed"
        else:
            files = {}
    # 分不出哪行是真的總結時哪行都不能拿來判綠；失敗的執行照寫紅，蓋掉同內容較舊的綠（design D7）。
    # 貼回的輸出沒有結束碼，看得到失敗就整筆當成失敗的執行，假行做不出綠；hook 帶得到結束碼，exit 0 照舊拒收（design D10）
    if summaries > 1 and outcome != "failed":
        if not (source == "answer" and failed_seen):
            print("opsx test-record: 輸出裡有 %d 行總結行，分不出哪行是真的（測試可能印了假的總結行；monorepo 要每個 package 單獨跑），不寫紀錄：%s"
                  % (summaries, cmd), file=sys.stderr)
            return NOT_RECOGNISED
        outcome = "failed"
    # 整次的案例全是對不到檔名的整檔跳過：要的是把被跳過的檔認出來，不是換輸出格式
    if not files and unlisted and sum(totals.values()) == unlisted and not uncounted:
        print("opsx test-record: 輸出沒有每檔結果：%s，不寫紀錄" % module_skip_note(unlisted, output), file=sys.stderr)
        return NOT_RECOGNISED
    # 有案例卻沒有每檔結果時，寫下去的紀錄判不了任何檔；全 0 的紀錄照寫，只挑案例跑或取不到指令的本來就只記總數
    if not files and sum(totals.values()) > 0 and not uncounted:
        print("opsx test-record: 輸出沒有每檔結果，換成會印每檔一行的輸出格式（pytest 去掉 -q、vitest 用預設 reporter），或帶上測試檔路徑重跑，不寫紀錄", file=sys.stderr)
        return NOT_RECOGNISED
    if files:
        summed = {k: sum(c[k] for c in files.values()) for k in totals}
        summed["skipped"] += unattributed + unlisted
        # 失敗的執行對不上也照寫：run_failed 讓列到的檔都算紅，蓋掉同內容較舊的綠紀錄
        if summed != totals and outcome != "failed" and not failed_seen:
            print("opsx test-record: 每檔加總 %d 個案例（%s），總數 %d 個（%s），對不上（輸出裡可能有測試印出的假檔行），不寫紀錄：%s"
                  % (sum(summed.values()), breakdown(summed), sum(totals.values()), breakdown(totals), cmd), file=sys.stderr)
            return NOT_RECOGNISED
        if summed != totals:
            outcome = "failed"
    # 真行不在或被切斷時，假檔行補上的數字對照擋不住，要看檔本身；失敗的執行列到的檔一律判紅，假檔讓不出綠，照寫
    if outcome != "failed":
        in_scope = IN_SCOPE[kind[0]](kind[1], cwd, wt)
        bad = [f for f in files if not in_scope(f)]
        if bad:
            print("opsx test-record: 紀錄裡的檔 %s 不存在或不在這次指令的範圍內（輸出裡可能有測試印出的假檔行），不寫紀錄：%s"
                  % ("、".join(bad), cmd), file=sys.stderr)
            return NOT_RECOGNISED
        # -q -s 下測試印的假檔名會黏上 pytest 的進度字元，存在且在範圍內的檔也要真的有案例（design D8、D13）。
        # whole 的檔來自 SKIPPED 行，解析時已驗過，只記 skipped、判紅，本來就沒有測試定義，不在這裡查
        if kind[0] == "pytest":
            for f in files:
                if f in whole:
                    continue
                why = no_test_reason(os.path.join(wt, f))
                if why:
                    print("opsx test-record: 紀錄裡的檔 %s %s；確認這個檔真的有測試，或從指令拿掉它後重跑，不寫紀錄：%s" % (f, why, cmd), file=sys.stderr)
                    return NOT_RECOGNISED
    # 篩掉的案例只在總結行有數字，看不出屬於哪個檔，所以每個檔都算有案例沒跑
    for k, c in files.items():
        if k not in whole:
            c["skipped"] += unattributed
    fp = fingerprint(wt)
    if gate_id:
        was = opened_fingerprint(gates_path(main_top, card), gate_id, opened_at)
        if was != fp:
            print("開 gate 之後內容變了，貼回的輸出測的不是現在的內容，要在現在的內容上重跑" if was else
                  "沒有記到開 gate 時的內容，不知道貼回的輸出測的是不是現在的內容，要重開 gate 再跑一次", file=sys.stderr)
            return NOT_SAME_CONTENT
    rec = {"at": now_iso(), "source": source, "cmd": cmd, "fingerprint": fp, "files": files, "totals": totals}
    if outcome == "failed":
        rec["run_failed"] = True
    append_record(store_path(main_top, card), rec)
    # 照寫，但 agent 要當下知道這筆用不到，不能到 commit 才被擋（D4）
    if not files:
        print("opsx test-record: 已記下總數，但這筆不算任何檔（%s），commit 閘門認不到；要算數就用跑整個測試檔的指令重跑"
              % (uncounted or "這次一個案例都沒跑"), file=sys.stderr)
    # 只記總數的紀錄加了 -rs 重跑也記不上被跳過的檔，上面那句已經說了怎麼重跑才算數（D8）
    if unlisted and not uncounted:
        print("opsx test-record: %s" % module_skip_note(unlisted, output), file=sys.stderr)
    return 0


def module_skip_note(n: int, output: str) -> str:
    """對不到檔名的整檔跳過怎麼說：輸出已有 SKIPPED 行就是 -rs 已生效，再叫人加 -rs 重跑只會得到同一句（design D5、D7）。"""
    if any(PYTEST_SKIPPED_LINE.match(line) for line in output.splitlines()):
        return "有 %d 個檔整檔跳過，SKIPPED 行對不出是哪個檔，它們沒有紀錄" % n
    return "有 %d 個檔在載入時整檔跳過，輸出看不出是哪個，它們沒有紀錄；加 -rs 重跑，被跳過的檔才會記成 skipped" % n


def match_keys(f: str) -> set:
    """查詢的檔名在紀錄裡可能的寫法：原樣、正規化後；tests/<名>.test.sh 與 herdr-board/tests/test_<名>.py 在 tests/run.sh 的紀錄裡只有檔名去掉副檔名。"""
    norm = os.path.normpath(f)
    keys = {f, norm}
    base = os.path.basename(f)
    if base.endswith(".test.sh"):
        keys.add(base[:-len(".test.sh")])
    if os.path.dirname(norm) == RUNSH_PY_DIR and base.endswith(".py"):
        keys.add(base[:-len(".py")])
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
    if not reasons and rec.get("run_failed"):
        reasons.append("整次執行以失敗結束")    # 案例以外的錯誤，或同一次跑的別的檔紅了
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


USAGE = ("usage: testrecord.py add <主 repo 根> <cwd> <卡> <卡資料夾> <hook|answer> <指令> <gate 標題> <opened_at> <ok|failed>（輸出從 stdin）"
         " · gate <主 repo 根> <cwd> <卡> <gates.md>"
         " · verdict <主 repo 根> <cwd> <卡> [<檔>…] · fingerprint <cwd>")


def main(argv: list) -> int:
    verb = argv[1] if len(argv) > 1 else ""
    if verb == "add" and len(argv) == 11:
        return add(*argv[2:11], sys.stdin.buffer.read().decode("utf-8"))
    if verb == "gate" and len(argv) == 6:
        return gate(*argv[2:6])
    if verb == "verdict" and len(argv) >= 5:
        return verdict(argv[2], argv[3], argv[4], argv[5:])
    if verb == "fingerprint" and len(argv) == 3:
        print(fingerprint(worktree_top(argv[2])))
        return 0
    print(USAGE, file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv))
