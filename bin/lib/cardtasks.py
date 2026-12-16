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
TASK = re.compile(r"^(- \[[ xX]\]) (?:(R?\d+(?:\.\d+)*)\s+)?(.*)$")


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
