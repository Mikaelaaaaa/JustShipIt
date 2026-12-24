"""卡的 delta spec 歸檔時會掉的 scenario。specs/archive-scenario-drop-check。

用法：
    $OPSX_PY -I scenariocheck.py <repo 根> <slug>
        一行印一個少掉的 scenario，有就退出 1；沒有少什麼都不印，退出 0；規格讀不了 stderr 印原因，退出 2。

MODIFIED 在歸檔時整條換掉主規格的同名 requirement，所以主規格有、delta 沒寫的 scenario 會消失。
同一份 delta 的 RENAMED 先套用，MODIFIED 寫的是新名字，要照 FROM→TO 回到主規格的舊名字比。
"""
from __future__ import annotations

import glob
import os
import re
import sys

SECTION = re.compile(r"^##\s+(ADDED|MODIFIED|REMOVED|RENAMED)\s+Requirements\s*$")
REQUIREMENT = re.compile(r"^###\s+Requirement:\s*(.+?)\s*$")
SCENARIO = re.compile(r"^####\s+Scenario:\s*(.+?)\s*$")
# - FROM: `### Requirement: 舊`；反引號與 ### Requirement: 前綴都可省
RENAME = re.compile(r"^\s*-\s*(FROM|TO):\s*`?\s*(?:###\s+Requirement:\s*)?(.+?)\s*`?\s*$")
FENCE = re.compile(r"^\s*(```|~~~)")


class Unreadable(Exception):
    """規格檔不在或讀不了：比對沒跑成。"""


def read(path: str) -> list:
    try:
        with open(path, encoding="utf-8") as f:
            return f.read().splitlines()
    except (OSError, UnicodeDecodeError) as e:
        raise Unreadable("%s 讀不了：%s" % (path, e)) from e


def unfenced(lines: list):
    """略過 ``` 圍起來的範例：寫規格格式的規格會在範例裡放 ### Requirement:。"""
    inside = False
    for line in lines:
        if FENCE.match(line):
            inside = not inside
            continue
        if not inside:
            yield line


def requirements(lines: list, section: str | None = None) -> dict:
    """{requirement 名: [scenario 標題…]}。給 section 就只收那個 ## <section> Requirements 段裡的。"""
    out, current, name = {}, None, None
    for line in unfenced(lines):
        m = SECTION.match(line)
        if m:
            current, name = m.group(1), None
            continue
        m = REQUIREMENT.match(line)
        if m:
            name = m.group(1) if section is None or current == section else None
            if name is not None:
                out.setdefault(name, [])
            continue
        m = SCENARIO.match(line)
        if m and name is not None:
            out[name].append(m.group(1))
    return out


def renames(lines: list) -> dict:
    """RENAMED 段的 {TO: FROM}。"""
    out, current, pending = {}, None, None
    for line in unfenced(lines):
        m = SECTION.match(line)
        if m:
            current, pending = m.group(1), None
            continue
        if current != "RENAMED":
            continue
        m = RENAME.match(line)
        if not m:
            continue
        if m.group(1) == "FROM":
            pending = m.group(2)
        elif pending is not None:
            out[m.group(2)] = pending
            pending = None
    return out


def check(top: str, slug: str) -> tuple:
    """回 (少掉的 scenario, 主規格找不到同名需求)：兩種是不同的題，後者多半是改名沒寫 RENAMED。"""
    card = os.path.join(top, "openspec", "changes", slug)
    if not os.path.isdir(card):
        raise Unreadable("沒有這張卡：%s" % card)
    dropped, unmatched = [], []
    # 有子 change 的卡，規格寫在 subs/<子>/specs/
    deltas = glob.glob(os.path.join(glob.escape(card), "specs", "*", "spec.md"))
    deltas += glob.glob(os.path.join(glob.escape(card), "subs", "*", "specs", "*", "spec.md"))
    texts = {delta: read(delta) for delta in sorted(deltas)}
    # 另一個子 change ADDED 的 requirement 歸檔後才進主規格，MODIFIED 要跟它比
    added = {}
    for delta, text in texts.items():
        added.setdefault(os.path.basename(os.path.dirname(delta)), {}).update(requirements(text, "ADDED"))
    for delta, text in texts.items():
        modified = requirements(text, "MODIFIED")
        if not modified:
            continue
        cap = os.path.basename(os.path.dirname(delta))
        main_path = os.path.join(top, "openspec", "specs", cap, "spec.md")
        if os.path.exists(main_path) or not added.get(cap):
            main = {**added.get(cap, {}), **requirements(read(main_path))}
        else:
            main = added[cap]
        old_name = renames(text)
        for name, scenarios in modified.items():
            was = old_name.get(name, name)
            if was not in main:
                unmatched.append('"%s" 在主規格 %s 找不到，沒比 scenario' % (name, cap))
                continue
            dropped += ['"%s" 少了 scenario "%s"' % (name, s) for s in main[was] if s not in scenarios]
    # 主殼 specs/ 是子殼規格的聯集（propose 複製過去），同一行只留第一次
    return list(dict.fromkeys(dropped)), list(dict.fromkeys(unmatched))


def missing(top: str, slug: str) -> list:
    """子指令印的全部：少掉的 scenario 加上找不到的需求。"""
    dropped, unmatched = check(top, slug)
    return dropped + unmatched


def main() -> None:
    if len(sys.argv) != 3:
        print("用法：scenariocheck.py <repo 根> <slug>", file=sys.stderr)
        sys.exit(2)
    try:
        lines = missing(sys.argv[1], sys.argv[2])
    except Unreadable as e:
        print("scenario-check: %s" % e, file=sys.stderr)
        sys.exit(2)
    except Exception as e:   # 比對沒跑完：退出 1 會被當成「少了 scenario」只印不擋，要回 2 算缺項
        print("scenario-check: 比對失敗：%s: %s" % (type(e).__name__, e), file=sys.stderr)
        sys.exit(2)
    for line in lines:
        print(line)
    sys.exit(1 if lines else 0)


if __name__ == "__main__":
    main()
