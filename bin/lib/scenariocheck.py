"""卡的 delta spec 歸檔時會掉的 scenario。specs/archive-scenario-drop-check。

用法：
    $OPSX_PY -I scenariocheck.py <repo 根> <slug>
        一行印一個少掉的 scenario，有就退出 1；沒有少什麼都不印，退出 0；規格讀不了 stderr 印原因，退出 2。
        子殼 spec 沒抄進主殼 specs/ 的需求與 scenario 也一項一行。
    $OPSX_PY -I scenariocheck.py --unsynced <repo 根> <slug>
        只印子殼沒抄進主殼的（opsx check 用），退出碼同上。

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
    for delta in sorted(glob.glob(os.path.join(glob.escape(card), "specs", "*", "spec.md"))):
        text = read(delta)
        modified = requirements(text, "MODIFIED")
        if not modified:
            continue
        cap = os.path.basename(os.path.dirname(delta))
        main = requirements(read(os.path.join(top, "openspec", "specs", cap, "spec.md")))
        old_name = renames(text)
        for name, scenarios in modified.items():
            was = old_name.get(name, name)
            if was not in main:
                unmatched.append('"%s" 在主規格 %s 找不到，沒比 scenario' % (name, cap))
                continue
            dropped += ['"%s" 少了 scenario "%s"' % (name, s) for s in main[was] if s not in scenarios]
    return dropped, unmatched


def sections(lines: list) -> dict:
    """{段: …}：ADDED、MODIFIED 是 {requirement 名: [scenario 標題…]}，REMOVED 是名字的集合，RENAMED 是 {TO: FROM}。"""
    return {"ADDED": requirements(lines, "ADDED"), "MODIFIED": requirements(lines, "MODIFIED"),
            "REMOVED": set(requirements(lines, "REMOVED")), "RENAMED": renames(lines)}


def unsynced(top: str, slug: str) -> list:
    """子殼 spec 沒抄進主殼 specs/ 的需求與 scenario 標題：openspec archive 只同步主殼，沒抄的進不了主規格。只比名稱與標題。

    主規格還沒有、由同卡某個子殼 ADDED 的需求，主殼只能寫成 ADDED，所以別的子殼對它的 MODIFIED、REMOVED、RENAMED
    照最終狀態比：MODIFIED 對主殼 ADDED 的那條比 scenario，REMOVED 要主殼不收，RENAMED 要主殼 ADDED 新名字。"""
    card = os.path.join(top, "openspec", "changes", slug)
    subs = []
    for path in sorted(glob.glob(os.path.join(glob.escape(card), "subs", "*", "specs", "*", "spec.md"))):
        cap = os.path.basename(os.path.dirname(path))
        sub = os.path.basename(os.path.dirname(os.path.dirname(os.path.dirname(path))))
        subs.append(("subs/%s/specs/%s" % (sub, cap), cap, sections(read(path))))
    born = {(cap, n) for _, cap, s in subs for n in s["ADDED"]}
    gone = {(cap, n) for _, cap, s in subs for n in list(s["REMOVED"]) + list(s["RENAMED"].values())}
    replaced = {(cap, n) for _, cap, s in subs for n in s["MODIFIED"]}
    mains, out = {}, []
    for where, cap, sec in subs:
        if cap not in mains:
            shell = os.path.join(card, "specs", cap, "spec.md")
            mains[cap] = sections(read(shell) if os.path.exists(shell) else [])
        main = mains[cap]

        def compare(name, scenarios, have):
            if name not in have:
                out.append('%s: "%s" 沒抄進主殼 specs/%s' % (where, name, cap))
                return
            out.extend('%s: "%s" 的 scenario "%s" 沒抄進主殼 specs/%s' % (where, name, s, cap)
                       for s in scenarios if s not in have[name])

        for name, scenarios in sec["ADDED"].items():
            if (cap, name) in gone:
                continue
            # 別的子殼 MODIFIED 了這條就整條換掉，scenario 照那個子殼比
            compare(name, [] if (cap, name) in replaced else scenarios, main["ADDED"])
        for name, scenarios in sec["MODIFIED"].items():
            if (cap, name) in born and (cap, name) in gone:
                continue
            compare(name, scenarios, main["ADDED"] if (cap, name) in born else main["MODIFIED"])
        for name in sec["REMOVED"]:
            if (cap, name) not in born:
                compare(name, [], dict.fromkeys(main["REMOVED"]))
            elif name in main["ADDED"] or name in main["MODIFIED"]:
                out.append('%s: "%s" 子殼拿掉了，主殼 specs/%s 還留著' % (where, name, cap))
        for to, frm in sec["RENAMED"].items():
            if (cap, frm) in born:
                compare(to, [], main["ADDED"])
            elif main["RENAMED"].get(to) != frm:
                out.append('%s: "%s" 沒抄進主殼 specs/%s' % (where, to, cap))
    return out


def missing(top: str, slug: str) -> list:
    """子指令印的全部：少掉的 scenario、找不到的需求、子殼沒抄進主殼的。"""
    dropped, unmatched = check(top, slug)
    return dropped + unmatched + unsynced(top, slug)


def main() -> None:
    args, compare = sys.argv[1:], missing
    if args[:1] == ["--unsynced"]:
        args, compare = args[1:], unsynced
    if len(args) != 2:
        print("用法：scenariocheck.py [--unsynced] <repo 根> <slug>", file=sys.stderr)
        sys.exit(2)
    try:
        lines = compare(*args)
    except Unreadable as e:
        print("scenario-check: %s" % e, file=sys.stderr)
        sys.exit(2)
    for line in lines:
        print(line)
    sys.exit(1 if lines else 0)


if __name__ == "__main__":
    main()
