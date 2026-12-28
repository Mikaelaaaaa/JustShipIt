"""coordinate 自己代跑的白名單指令形狀（主 change design D10）。mechrun 照它決定跑不跑，gateowed 照它把這類代跑題排出協調者的清單（D5）。
不 import 任何 opsx 模組，兩邊都能用而不互相 import。
"""
import hashlib
import os
import re
import shlex
import shutil

SHELL_CHARS = set(";&|<>$`")
# 白名單形狀：固定的前綴，後面接什麼
FILES_AFTER = (("pnpm", "vitest", "run"), ("pnpm", "exec", "vitest", "run"))
RING3 = ("pnpm", "vitest", "run", "--project", "ring3")
TEST_FILE = re.compile(r"\.(test|spec)\.[cm]?[jt]sx?$")
TSC = ("pnpm", "exec", "tsc", "--noEmit")
BUDGET = ("pnpm", "typecheck:budget")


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


def ring3_files(text):
    """建議是 `pnpm vitest run --project ring3 <檔…>` 時回檔的清單，否則回 None。旗標與實際的庫由 coordinate 自己補（db-tests-auto-run D5）。"""
    if not text or SHELL_CHARS & set(text):
        return None
    try:
        argv = shlex.split(text)
    except ValueError:
        return None
    rest = argv[len(RING3):]
    if tuple(argv[:len(RING3)]) == RING3 and rest and all(ring3_file(f) for f in rest):
        return rest
    return None


def ring3_file(p):
    """一支測試檔，寫法正規化（D5）：`.`、目錄、檔名片段會讓 vitest 跑一整批，`./a` 與 `a` 兩種寫法會讓紅燈次數分開算。"""
    return safe_path(p) and os.path.normpath(p) == p and TEST_FILE.search(p) is not None


def auto_ring3(text, worktree):
    """coordinate 自己接手這題 ring3（卡的 worktree 在）時回檔的清單，否則 None。設定不符或紅 3 次時 coordinate 拿掉 by: coordinator 交使用者。"""
    files = ring3_files(text)
    return files if files is not None and worktree and os.path.isdir(worktree) else None


def sandbox():
    """sandbox-exec 的路徑，找不到是 None（D16：沒有沙盒就不代跑）。用系統的絕對路徑，不從 PATH 找：
    launchd 的 PATH 前面有使用者可寫的目錄，放一支同名檔就等於沒套沙盒。OPSX_SANDBOX_EXEC 給測試換成假的。"""
    return shutil.which(os.environ.get("OPSX_SANDBOX_EXEC", "/usr/bin/sandbox-exec"))


def failed_mark(state, label, gate, cmd):
    """這條指令跑完卻答不進 gate 的記號（<state>/mechrun/<名>.failed）；含指令，建議換了就照常代跑。"""
    name = hashlib.sha1(("%s\t%s\t%s" % (label, gate, cmd)).encode("utf-8")).hexdigest()[:16]
    return os.path.join(str(state), "mechrun", name + ".failed")


def runnable(text, worktree, state=None, label=None, gate=None):
    """coordinate 會自己代跑這題時回 argv：建議符合白名單形狀、有 sandbox-exec、卡的 worktree 在，
    而且這條指令沒有答不進去的記號（D21）。否則照一般代跑題交協調者。"""
    argv = command(text)
    if argv is None or not worktree or not os.path.isdir(worktree) or sandbox() is None:
        return None
    if state is not None and os.path.exists(failed_mark(state, label, gate, shlex.join(argv))):
        return None
    return argv
