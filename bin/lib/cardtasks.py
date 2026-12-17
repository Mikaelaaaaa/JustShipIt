"""在卡的 tasks.md 加 task：opsx new 寫回自己的卡加一個，opsx merge-card 加一整段。specs/card-folding。

用法：
    $OPSX_PY -I cardtasks.py add <卡目錄> <一句話>
        最後一個 `## <N>.` 段的尾端加一個沒勾的 task，編號往下接，印編號。`## R<N>.` 是 review 加的段，不接在那裡。
"""
from __future__ import annotations

import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import safefile  # noqa: E402

HEAD = re.compile(r"^## ")
NUMBERED = re.compile(r"^## (\d+)\.")
TASK = re.compile(r"^(- \[[ xX]\]) (?:(R?\d+(?:\.\d+)+)\s+)?(.*)$")   # 編號一定有點：「2024 年…」是內文
SECTION_MAX = 6   # check.sh 的 check_size 同一個數


def spans(lines: list) -> list:
    """每個 `## <N>.` 段的 (N, 標題行, 段內最後一行有字的下一行)。"""
    heads = [i for i, x in enumerate(lines) if HEAD.match(x)] + [len(lines)]
    out = []
    for a, b in zip(heads, heads[1:]):
        m = NUMBERED.match(lines[a])
        if m:
            while b > a + 1 and not lines[b - 1].strip():
                b -= 1
            out.append((int(m.group(1)), a, b))
    return out


def with_task(text: str, task: str) -> tuple:
    """回 (新全文, 編號)。"""
    lines = text.split("\n")
    got = spans(lines)
    if not got:
        return text.rstrip("\n") + ("\n\n" if text.strip() else "") + "## 1. 寫回\n\n- [ ] 1.1 %s\n" % task, "1.1"
    n, a, b = got[-1]
    if sum(1 for x in lines[a:b] if TASK.match(x)) >= SECTION_MAX:
        n = max(x[0] for x in got) + 1
        lines[b:b] = ["", "## %d. 寫回" % n, "", "- [ ] %d.1 %s" % (n, task)]
        return "\n".join(lines), "%d.1" % n
    used = [int(m.group(1)) for m in (re.match(r"^- \[[ xX]\] %d\.(\d+)\b" % n, x) for x in lines[a:b]) if m]
    tid = "%d.%d" % (n, max(used or [0]) + 1)
    lines[b:b] = ([""] if b == a + 1 else []) + ["- [ ] %s %s" % (tid, task)]
    return "\n".join(lines), tid


def with_section(text: str, source: str, title: str, mid: str) -> str:
    """source（來源的 tasks.md）的每個 task 依序變成 text 的新一段，重新編號、句尾帶 mid；task 底下縮排的行原樣跟著。"""
    lines = text.split("\n")
    got = spans(lines)
    n = max([x[0] for x in got] or [0]) + 1
    body, k, inside = [], 0, False
    for x in source.split("\n"):
        m = TASK.match(x)
        if m:
            k, inside = k + 1, True
            body.append("%s %d.%d %s（%s）" % (m.group(1), n, k, m.group(3).rstrip(), mid))
        elif inside and x[:1] in (" ", "\t") and x.strip():
            body.append(x)
        elif x.strip():
            inside = False
    if not k:
        return text
    # 接在最後一個編號段之後：R 段要留在最後
    at = got[-1][2] if got else len(text.rstrip("\n").split("\n"))
    lines[at:at] = ["", "## %d. %s" % (n, title), ""] + body
    return "\n".join(lines).rstrip("\n") + "\n"


def without(text: str, mid: str, ids: set) -> str:
    """拿掉屬於併入項目 mid 的 task 與它底下縮排的行，拿空的編號段連標題一起拿掉。已經勾掉的丟 ValueError。
    句尾連著幾個（id）時，第一個是卡上併入項目的才是主人：y 帶著 z 併進來，z 的 task 句尾是（z）（y）。"""
    def owner(task: str) -> str:
        tail = re.search(r"(?:（[^（）]*）)+$", task.rstrip())
        return next((x for x in re.findall(r"（([^（）]*)）", tail.group(0)) if x in ids), "") if tail else ""
    out, done, mine, hit = [], [], False, set()
    lines = text.split("\n")
    heads = {a: n for n, a, _ in spans(lines)}
    section = None
    for i, x in enumerate(lines):
        m = TASK.match(x)
        if HEAD.match(x):
            section, mine = heads.get(i), False
        elif m:
            mine = owner(m.group(3)) == mid
            if mine:
                hit.add(section)
                if m.group(1) != "- [ ]":
                    done.append(x[len("- [x] "):])
        elif x.strip() and x[:1] not in (" ", "\t"):
            mine = False
        if not mine or not x.strip():
            out.append(x)
    if done:
        raise ValueError("%s 的 task 已經做了，不拆：%s" % (mid, "；".join(done)))
    for n, a, b in reversed(spans(out)):
        if n in hit and not any(x.strip() for x in out[a + 1:b]):
            del out[a:b]
            while a < len(out) and not out[a].strip() and a and not out[a - 1].strip():
                del out[a]
    return "\n".join(out)


def with_ruling(text: str, task: str) -> str:
    """檔尾多一段 `## R<k>. 使用者裁示`，裡面一個沒勾的 task；k 接在最大的 R 段之後。"""
    k = max([int(n) for n in re.findall(r"(?m)^## R(\d+)\.", text)] or [0]) + 1
    return text.rstrip("\n") + "\n\n## R%d. 使用者裁示\n\n- [ ] R%d.1 %s\n" % (k, k, task)


def add_ruling(card_dir: str, task: str) -> None:
    """同一句已經在就不再加：答案寫到一半失敗時會重跑。"""
    path = os.path.join(card_dir, "tasks.md")
    with safefile.CardLock(card_dir):
        with open(path, encoding="utf-8", newline="") as f:
            text = f.read()
        if task not in text:
            safefile.write_atomic(path, with_ruling(text, task))


def add(card_dir: str, task: str) -> str:
    path = os.path.join(card_dir, "tasks.md")
    with safefile.CardLock(card_dir):
        with open(path, encoding="utf-8", newline="") as f:
            new, tid = with_task(f.read(), task)
        safefile.write_atomic(path, new)
    return tid


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] != "add":
        sys.exit("用法：cardtasks.py add <卡目錄> <一句話>")
    try:
        print(add(*sys.argv[2:]))
    except (ValueError, OSError) as e:
        sys.exit("cardtasks: %s" % e)
