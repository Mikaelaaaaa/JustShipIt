"""卡的 delta spec 歸檔時會掉的 scenario。specs/archive-scenario-drop-check。

用法：
    $OPSX_PY -I scenariocheck.py <repo 根> <slug>
        一行印一個少掉的 scenario，有就退出 1；沒有少什麼都不印，退出 0；規格讀不了 stderr 印原因，退出 2。
        子殼 spec 沒抄進主殼 specs/ 的需求與 scenario 也一項一行；gates.md 已對同一份清單答了刻意不收就不印。
    $OPSX_PY -I scenariocheck.py --unsynced <repo 根> <slug>
        只印子殼沒抄進主殼的（opsx check 用），gates.md 已對同一份清單答了刻意不收就不印；退出碼同上。
    $OPSX_PY -I scenariocheck.py --subs-gate <repo 根> <slug>
        印這份沒抄清單的 gate id（沒有漏抄不印），退出 0；archive skill 用它記刻意不收。

MODIFIED 在歸檔時整條換掉主規格的同名 requirement，所以主規格有、delta 沒寫的 scenario 會消失。
同一份 delta 的 RENAMED 先套用，MODIFIED 寫的是新名字，要照 FROM→TO 回到主規格的舊名字比。
"""
from __future__ import annotations

import glob
import hashlib
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import chain  # noqa: E402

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


def sections(lines: list) -> dict:
    """{段: …}：ADDED、MODIFIED 是 {requirement 名: [scenario 標題…]}，REMOVED 是名字的集合，RENAMED 是 {TO: FROM}。"""
    return {"ADDED": requirements(lines, "ADDED"), "MODIFIED": requirements(lines, "MODIFIED"),
            "REMOVED": set(requirements(lines, "REMOVED")), "RENAMED": renames(lines)}


def sub_order(top: str, slug: str, names: list) -> tuple:
    """子殼疊上主殼的順序：workplan 裡 PR <slug> 的 changes[]，跟 opsx stack 疊 commit 的順序一樣。
    回 (順序, 不在 changes[] 的子殼)；不在的照目錄名排在後面。"""
    path = os.path.join(top, "openspec", "workplan.yaml")
    listed = []
    if os.path.exists(path):
        try:
            prs = [pr for f in chain.load_workplan(path).get("features") or [] for pr in f.get("prs") or []]
            pr = next((p for p in prs if p.get("name") == slug), None)
            listed = [c.get("name") for c in (pr or {}).get("changes") or [] if c.get("name") in names]
        except (OSError, ValueError, IndexError, AttributeError, TypeError) as e:
            raise Unreadable("%s 讀不了：%s" % (path, e)) from e
    unlisted = sorted(n for n in names if n not in listed)
    return listed + unlisted, set(unlisted)


def touched(sec: dict) -> set:
    """一份 delta 動到的需求名：四段的名字，RENAMED 的新舊名都算。"""
    return set(sec["ADDED"]) | set(sec["MODIFIED"]) | sec["REMOVED"] | set(sec["RENAMED"]) | set(sec["RENAMED"].values())


def folded(subs: list) -> tuple:
    """把一個 capability 的子殼 delta 依序疊起來，回 (留下的需求, 拿掉的主規格需求, 新增後又拿掉的需求)。

    留下的需求是 {現在的名字: {"orig": 主規格裡的原名（同卡新增的是 None）, "scen": scenario 標題（None 是沒改過）, "src": 最後動它的子殼}}。
    每份 delta 照 openspec archive 的套用順序：RENAMED、REMOVED、MODIFIED、ADDED。"""
    cur, removed, dropped = {}, {}, {}

    def take(name):
        # 同卡還沒動過的名字當作主規格裡就有的那條
        return cur.pop(name, None) or {"orig": name, "scen": None, "src": None}

    for where, sec in subs:
        for to, frm in sec["RENAMED"].items():
            cur[to] = dict(take(frm), src=where)
        for name in sec["REMOVED"]:
            e = take(name)
            if e["orig"] is None:
                dropped[name] = where
            else:
                removed[e["orig"]] = where
        for name, scenarios in sec["MODIFIED"].items():
            cur[name] = dict(take(name), scen=scenarios, src=where)
        for name, scenarios in sec["ADDED"].items():
            cur[name] = {"orig": None, "scen": scenarios, "src": where}
            dropped.pop(name, None)
    return cur, removed, dropped


def unsynced(top: str, slug: str) -> list:
    """子殼 spec 沒抄進主殼 specs/ 的需求與 scenario 標題：openspec archive 只同步主殼，沒抄的進不了主規格。只比名稱與標題。

    子殼照 workplan 的順序疊成一份淨結果（folded），再拿主殼對它比：同卡新增的要在主殼 ADDED，主規格原有的改了要在
    MODIFIED、改名要在 RENAMED、拿掉要在 REMOVED；主規格原有的拿掉又重新加，主殼要寫 MODIFIED，或 REMOVED 加 ADDED。"""
    card = os.path.join(top, "openspec", "changes", slug)
    found = {}
    for path in glob.glob(os.path.join(glob.escape(card), "subs", "*", "specs", "*", "spec.md")):
        cap = os.path.basename(os.path.dirname(path))
        sub = os.path.basename(os.path.dirname(os.path.dirname(os.path.dirname(path))))
        found.setdefault(sub, {})[cap] = path
    if not found:
        # 沒有子殼用不到疊的順序，不讀 workplan.yaml（design D18）
        return []
    caps, guessed = {}, {}
    order, unlisted = sub_order(top, slug, list(found))
    for sub in order:
        for cap, path in sorted(found[sub].items()):
            sec = sections(read(path))
            caps.setdefault(cap, []).append(("subs/%s/specs/%s" % (sub, cap), sec))
            if sub in unlisted:
                for name in touched(sec):
                    guessed.setdefault((cap, name), []).append("subs/" + sub)
    out = []
    # 兩個以上不在 workplan 的子殼改同一條需求，疊的順序只能照目錄名猜（design D12）
    for (cap, name), subs in sorted(guessed.items()):
        if len(subs) > 1:
            out.append('%s: 都改了 "%s"（%s），不在 workplan 的 changes[]，疊的順序照目錄名猜；寫進 workplan 的 changes[] 再比'
                       % ("、".join(subs), name, cap))
    for cap in sorted(caps):
        shell = os.path.join(card, "specs", cap, "spec.md")
        main = sections(read(shell) if os.path.exists(shell) else [])
        cur, removed, dropped = folded(caps[cap])

        def compare(where, name, scenarios, have):
            if name not in have:
                out.append('%s: "%s" 沒抄進主殼 specs/%s' % (where, name, cap))
                return
            out.extend('%s: "%s" 的 scenario "%s" 沒抄進主殼 specs/%s' % (where, name, s, cap)
                       for s in scenarios or [] if s not in have[name])

        for name, e in cur.items():
            if e["orig"] is None and name in removed:
                # 主規格原本就有的 R 拿掉又加回：歸檔時只收得下 MODIFIED R，或 REMOVED R 加 ADDED R（design D17）
                if name in main["ADDED"] and name not in main["REMOVED"] and name not in main["MODIFIED"]:
                    out.append('%s: "%s" 主規格原本就有，主殼 specs/%s 只寫了 ADDED；寫成 MODIFIED，或 REMOVED 加 ADDED'
                               % (e["src"], name, cap))
                    continue
                compare(e["src"], name, e["scen"], dict(main["MODIFIED"], **main["ADDED"]))
                continue
            if e["orig"] is None:
                compare(e["src"], name, e["scen"], main["ADDED"])
                continue
            if e["orig"] != name and main["RENAMED"].get(name) != e["orig"]:
                out.append('%s: "%s" 沒抄進主殼 specs/%s' % (e["src"], name, cap))
            if e["scen"] is not None:
                compare(e["src"], name, e["scen"], main["MODIFIED"])
        for orig, where in removed.items():
            if orig not in cur:
                compare(where, orig, [], dict.fromkeys(main["REMOVED"]))
        for name, where in dropped.items():
            if name not in cur and (name in main["ADDED"] or name in main["MODIFIED"]):
                out.append('%s: "%s" 子殼拿掉了，主殼 specs/%s 還留著' % (where, name, cap))
    return out


SUBS_GATE = "scenario-subs-"
SUBS_OK = "刻意不收進主規格：照樣歸檔"


def subs_gate(lines: list) -> str:
    """這份沒抄清單的 gate id；清單一變 id 就變，舊答案不再算數。"""
    return SUBS_GATE + hashlib.sha1("\n".join(lines).encode("utf-8")).hexdigest()[:8]


def waived(top: str, slug: str, lines: list) -> bool:
    """gates.md 裡這份清單的 gate（含 -r2、-r3… 各輪）有一輪答了刻意不收。"""
    path = os.path.join(top, "openspec", "changes", slug, "gates.md")
    if not lines or not os.path.exists(path):
        return False
    gate = re.compile(r"^## %s(-r\d+)?\s*$" % re.escape(subs_gate(lines)))
    for part in re.split(r"(?m)^(?=## )", "\n".join(read(path))):
        answer = re.search(r"(?m)^answer:\s*(.*)$", part)
        if gate.match(part.split("\n", 1)[0]) and answer and answer.group(1).strip().startswith(SUBS_OK):
            return True
    return False


def unsynced_open(top: str, slug: str) -> list:
    """opsx check 用：沒抄的清單，答過刻意不收的那份不算。"""
    lines = unsynced(top, slug)
    return [] if waived(top, slug, lines) else lines


def missing(top: str, slug: str) -> list:
    """子指令印的全部：少掉的 scenario、找不到的需求、子殼沒抄進主殼的（答過刻意不收的那份不算）。"""
    dropped, unmatched = check(top, slug)
    return dropped + unmatched + unsynced_open(top, slug)


def gate_id(top: str, slug: str) -> list:
    """--subs-gate：這份沒抄清單的 gate id，沒有漏抄回空的。"""
    lines = unsynced(top, slug)
    return [subs_gate(lines)] if lines else []


def main() -> None:
    args, compare = sys.argv[1:], missing
    if args[:1] == ["--unsynced"]:
        args, compare = args[1:], unsynced_open
    elif args[:1] == ["--subs-gate"]:
        args, compare = args[1:], gate_id
    if len(args) != 2:
        print("用法：scenariocheck.py [--unsynced|--subs-gate] <repo 根> <slug>", file=sys.stderr)
        sys.exit(2)
    try:
        lines = compare(*args)
    except Unreadable as e:
        print("scenario-check: %s" % e, file=sys.stderr)
        sys.exit(2)
    except Exception as e:   # 比對沒跑完：退出 1 會被當成「少了 scenario」只印不擋，要回 2 算缺項
        print("scenario-check: 比對失敗：%s: %s" % (type(e).__name__, e), file=sys.stderr)
        sys.exit(2)
    for line in lines:
        print(line)
    # 印 gate id 不算查到問題
    sys.exit(1 if lines and compare is not gate_id else 0)


if __name__ == "__main__":
    main()
