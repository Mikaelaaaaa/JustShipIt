"""workplan.yaml 的寫入端：在 `features:`、某 feature 的 `prs:`、某 PR 的 `changes:` 尾端加一項。
只插入新行，原有的行逐字不變（註解、引號、排版都留著）；寫完用 chain.load_workplan 讀回驗證。
fold_card 與 drop_card 是例外：併卡或捨棄時拿掉來源的 PR、改寫依賴它的 depends-on，其他行照樣不動。
寫入期間持 WorkplanLock，coordinate.mark_merged 改 status 時持同一把。

用法：
    sys.path.insert(0, os.environ["OPSX_LIB"]); import workplanwrite
    workplanwrite.add_feature(top, {"name": ..., "status": "active", "depends-on": [], "prs": [{...}]})
    workplanwrite.add_pr(top, <feature 名>, {"name": ..., "branch": ..., "changes": [{...}]})
    workplanwrite.add_change(top, <PR 名>, {"name": ..., "status": "pending"})
    $OPSX_PY -I workplanwrite.py attach <top> <卡> <父卡或空字串> <分支尾巴的名字> <kind 或空字串>   新卡掛進 workplan（common.sh 的 new_shell、dispatch 呼叫）
    $OPSX_PY -I workplanwrite.py names <top>   印 workplan 裡每個 feature、PR 與 change 的名字，一行一個（new_shell 判斷 slug 被占用）；沒有 workplan 不印，讀不了在 stderr 警告、不印、退出 0
item 的值是字串、字串清單、或 mapping 清單（巢狀項目）；照 dict 順序寫出，第一個鍵要是 name。
"""
from __future__ import annotations

import fcntl
import os
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import chain  # noqa: E402
import priority  # noqa: E402
import safefile  # noqa: E402

NAME = re.compile(r"""^ *- name:\s*(?:"([^"]*)"|'([^']*)'|([^\s#]+))""")
# 每一層的子清單鍵與子項目的種類
CHILD = {"feature": ("prs", "PR"), "PR": ("changes", "change"), "change": (None, None)}
# 分支前綴，跟 dispatch.sh 沒有 workplan 時的對照相同；沒列的 kind 是 feat
KIND_PREFIX = {"bug-fix": "fix", "refactoring": "refactor", "ops": "chore", "chore": "chore"}


class WorkplanError(ValueError):
    pass


class WorkplanLock:
    """openspec/workplan.lock 上的獨占 flock。鎖固定鎖檔而不是 workplan.yaml：write_atomic 會換 inode。"""

    def __init__(self, top: str):
        self.path = os.path.join(top, "openspec", "workplan.lock")
        self.f = None

    def __enter__(self) -> "WorkplanLock":
        self.f = safefile.open_lock(self.path)
        fcntl.flock(self.f, fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc) -> None:
        self.f.close()


def _indent(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def _header(lines: list, key: str, start: int, end: int, indent: int):
    pat = re.compile(r"^ {%d}%s:\s*(#.*)?$" % (indent, re.escape(key)))
    return next((i for i in range(start, end) if pat.match(lines[i])), None)


def _items(lines: list, h: int) -> list:
    """lines[h] 是清單頭，回每一項的 (第一行, 結束後一行, 縮排, 名字)；底下沒有項目回空清單。
    最後一項結束在清單最後一行內容之後，所以清單後面接的註解與空行不算進去。"""
    hind = _indent(lines[h])
    ind, starts, last = None, [], None
    for j in range(h + 1, len(lines)):
        if not lines[j].strip() or lines[j].lstrip().startswith("#"):
            continue
        k, dash = _indent(lines[j]), lines[j].lstrip().startswith("- ")
        if ind is None:
            if k < hind or not dash:
                break
            ind = k
        if k < ind or (k == ind and not dash):
            break
        if k == ind:
            starts.append(j)
        last = j
    return [(s, e, ind, _name(lines[s])) for s, e in zip(starts, starts[1:] + [last + 1])] if starts else []


def _name(line: str):
    m = NAME.match(line)
    return next(g for g in m.groups() if g is not None) if m else None


def _children(lines: list, item: tuple, kind: str):
    """項目底下的子清單項目；沒有子清單頭是 None。"""
    key = CHILD[kind][0]
    h = _header(lines, key, item[0], item[1], item[2] + 2)
    return None if h is None else _items(lines, h)


def _open_empty(lines: list, key: str, start: int, end: int, indent: int):
    """`<key>: []` 那一行改成 `<key>:`（之後插入第一項），回它的 index；沒有這種行回 None。"""
    pat = re.compile(r"^ {%d}%s:\s*\[\]\s*(#.*)?$" % (indent, re.escape(key)))
    i = next((i for i in range(start, end) if pat.match(lines[i])), None)
    if i is not None:
        lines[i] = re.sub(r"\[\]\s*", "", lines[i], count=1).rstrip()
    return i


def _target(lines: list, path: str, kind: str, owner):
    """新項目要插入的 (行 index, 縮排)：目標清單最後一項的最後一行之後；清單是 `[]` 或底下沒有項目時就在清單頭之後。
    清單是 `[]` 時會先把 lines 裡那一行改成區塊清單的頭。"""
    h = _header(lines, "features", 0, len(lines), 0)
    if h is None:
        e = _open_empty(lines, "features", 0, len(lines), 0) if kind == "feature" else None
        if e is None:
            raise WorkplanError("%s 沒有 features:" % path)
        return e + 1, 2
    features = _items(lines, h)
    if kind == "feature":
        return (features[-1][1], features[-1][2]) if features else (h + 1, 2)
    parent = "feature" if kind == "PR" else "PR"
    owners = features if kind == "PR" else [p for f in features for p in _children(lines, f, "feature") or []]
    for item in owners:
        if item[3] != owner:
            continue
        e = _open_empty(lines, CHILD[parent][0], item[0], item[1], item[2] + 2)
        if e is not None:
            return e + 1, item[2] + 4
        ch = _header(lines, CHILD[parent][0], item[0], item[1], item[2] + 2)
        if ch is None:
            raise WorkplanError("workplan 的 %s %s 沒有 %s:" % (parent, owner, CHILD[parent][0]))
        sibs = _items(lines, ch)
        return (sibs[-1][1], sibs[-1][2]) if sibs else (ch + 1, item[2] + 4)
    raise WorkplanError("workplan 沒有 %s %s" % (parent, owner))


def _quote(field: str, v) -> str:
    if not isinstance(v, str) or '"' in v or "\\" in v or "\n" in v:
        raise WorkplanError("workplan 欄位 %s 的值 %r 不能寫成雙引號字串" % (field, v))
    return '"%s"' % v


def _render(item: dict, ind: int) -> list:
    out = []
    for n, (k, v) in enumerate(item.items()):
        lead = " " * ind + "- " if n == 0 else " " * (ind + 2)
        if isinstance(v, list) and v and all(isinstance(x, dict) for x in v):
            out.append("%s%s:" % (lead, k))
            for sub in v:
                out += _render(sub, ind + 4)
        elif isinstance(v, list):
            out.append("%s%s: [%s]" % (lead, k, ", ".join(_quote(k, x) for x in v)))
        else:
            out.append("%s%s: %s" % (lead, k, _quote(k, v)))
    return out


def _new_names(item: dict, kind: str) -> list:
    """新項目與它底下巢狀項目的 (種類, 名字)。"""
    if next(iter(item), None) != "name" or not item["name"]:
        raise WorkplanError("新 %s 的第一個欄位要是非空的 name，拿到 %r" % (kind, item))
    key, sub = CHILD[kind]
    out = [(kind, item["name"])]
    for x in (item.get(key) or []) if key else []:
        out += _new_names(x, sub)
    return out


def _existing(wp: dict) -> set:
    features = wp.get("features") or []
    prs = [p for f in features for p in f.get("prs") or []]
    changes = [c for p in prs for c in p.get("changes") or []]
    return ({("feature", x.get("name")) for x in features} | {("PR", x.get("name")) for x in prs}
            | {("change", x.get("name")) for x in changes})


def _found(wp: dict, kind: str, owner, name: str) -> bool:
    features = wp.get("features") or []
    if kind == "feature":
        return any(f.get("name") == name for f in features)
    if kind == "PR":
        return any(p.get("name") == name for f in features if f.get("name") == owner for p in f.get("prs") or [])
    prs = [p for f in features for p in f.get("prs") or [] if p.get("name") == owner]
    return any(c.get("name") == name for p in prs for c in p.get("changes") or [])


def _add(top: str, kind: str, owner, item: dict) -> None:
    path = os.path.join(top, "openspec", "workplan.yaml")
    names = _new_names(item, kind)
    with WorkplanLock(top):
        taken = [n for n in names if n in _existing(chain.load_workplan(path))]
        if taken:
            raise WorkplanError("workplan 已經有 %s" % "、".join("%s %s" % n for n in taken))
        with open(path, encoding="utf-8") as f:
            old = f.read()
        lines = old.split("\n")
        at, ind = _target(lines, path, kind, owner)
        lines[at:at] = _render(item, ind)
        safefile.write_atomic(path, "\n".join(lines))
        if not _found(chain.load_workplan(path), kind, owner, item["name"]):
            safefile.write_atomic(path, old)
            raise WorkplanError("寫入後讀回 %s 找不到 %s %s，已還原" % (path, kind, item["name"]))


def add_feature(top: str, item: dict) -> None:
    _add(top, "feature", None, item)


def add_pr(top: str, feature: str, item: dict) -> None:
    _add(top, "PR", feature, item)


def add_change(top: str, pr: str, item: dict) -> None:
    _add(top, "change", pr, item)


def _rebranch(top: str, slug: str, kind: str) -> None:
    """卡的 PR branch 是建卡時照 type 寫的（`feat|fix/<slug>/<尾巴>`）、而且還沒建出來，就改成 kind 的前綴（workplan-attach D14）。
    其他形式的 branch 是人寫的，不動。"""
    path = os.path.join(top, "openspec", "workplan.yaml")
    with WorkplanLock(top):
        with open(path, encoding="utf-8") as f:
            old = f.read()
        lines = old.split("\n")
        h = _header(lines, "features", 0, len(lines), 0)
        prs = [p for f in (_items(lines, h) if h is not None else []) for p in _children(lines, f, "feature") or []]
        pr = next((p for p in prs if p[3] == slug), None)
        if pr is None:
            return
        pat = re.compile(r"""^ {%d}branch:\s*["']?(feat|fix)/%s/([^"'\s/]+)["']?\s*$""" % (pr[2] + 2, re.escape(slug)))
        at = next((i for i in range(pr[0], pr[1]) if pat.match(lines[i])), None)
        if at is None:
            return
        m = pat.match(lines[at])
        was, new = "%s/%s/%s" % (m[1], slug, m[2]), "%s/%s/%s" % (KIND_PREFIX.get(kind, "feat"), slug, m[2])
        if new == was or subprocess.run(["git", "-C", top, "show-ref", "--verify", "--quiet", "refs/heads/" + was]).returncode == 0:
            return
        lines[at] = '%sbranch: "%s"' % (" " * (pr[2] + 2), new)
        safefile.write_atomic(path, "\n".join(lines))
        got = priority.owners(chain.load_workplan(path).get("features") or []).get(slug)
        if got is None or got[1].get("branch") != new:
            safefile.write_atomic(path, old)
            raise WorkplanError("改寫後讀回 %s 的 %s branch 不是 %s，已還原" % (path, slug, new))


def _dep_list(lines: list, item: tuple):
    """項目的 depends-on 寫在哪：(第一行, 結束後一行, 值的清單, 區塊寫法時每個值的行號、一行寫法是 None)；沒有這個鍵回 None。"""
    ind = item[2] + 2
    pat = re.compile(r"^ {%d}depends-on:(.*)$" % ind)
    i = next((i for i in range(item[0], item[1]) if pat.match(lines[i])), None)
    if i is None:
        return None
    bare = lambda s: re.sub(r"(^|\s+)#.*$", "", s).strip()
    rest, j = bare(pat.match(lines[i]).group(1)), i + 1
    if rest:
        while j < item[1] and lines[j].strip() and _indent(lines[j]) > ind:   # 折行的清單
            rest, j = rest + " " + bare(lines[j]), j + 1
        got = chain._scalar(rest)
        return i, j, got if isinstance(got, list) else [got], None
    rows = []
    while j < item[1]:
        s = lines[j].strip()
        if s.startswith("- ") and _indent(lines[j]) >= ind:
            rows.append(j)
        elif s and not s.startswith("#"):
            break
        j += 1
    return i, rows[-1] + 1 if rows else i + 1, [chain._scalar(bare(lines[r].strip()[2:])) for r in rows], rows


def _redirect(lines: list, item: tuple, names: set, to, own: set):
    """item 的 depends-on 裡 names 換成 to（一個名字，或一串名字），回 (起, 迄, 新行)；to 是 None、已經在清單裡或是 own（自己）就只拿掉。
    沒提到 names 回 None。"""
    got = _dep_list(lines, item)
    if got is None or not names & set(got[2]):
        return None
    start, end, old, rows = got
    tos = to if isinstance(to, list) else [to]
    new = list(dict.fromkeys(v for d in old for v in (tos if d in names else [d]) if v is not None and v not in own))
    head, ind = lines[start], " " * (item[2] + 2)
    if rows is None or not new:
        raw = "\n".join(lines[start:end])
        q = '"' if '"' in raw else "'" if "'" in raw else ""
        note = re.search(r"\s+#.*$", head)
        return start, end, ["%sdepends-on: [%s]%s" % (ind, ", ".join(q + v + q for v in new), note.group(0) if note else "")]
    line_of = {}
    for v, r in zip(old, rows):
        if v not in names:
            line_of.setdefault(v, lines[r])
        else:
            for t in tos:
                if t is not None:
                    line_of.setdefault(t, lines[r].replace(v, t, 1))
    return start, end, [head] + [line_of[v] for v in new]


def _cut(lines: list, item: tuple) -> None:
    """刪掉項目；項目後面接的註解與空行是下一項的，留著。"""
    end = item[1]
    while end > item[0] + 1 and (not lines[end - 1].strip() or lines[end - 1].lstrip().startswith("#")):
        end -= 1
    del lines[item[0]:end]


def _gone(prs: list, src: str, into: str) -> tuple:
    """src 併進 into 時 workplan 少掉什麼，回 (整個 PR 拿掉嗎, 不再存在的名字)；PR 底下還有別的 change 就只少 src 這個名字。"""
    mine = chain.find_pr(prs, src)
    changes = [c.get("name") for c in mine.get("changes") or []] if mine is not None else []
    whole = mine is not None and mine is not chain.find_pr(prs, into) and (mine["name"] == src or changes == [src])
    return whole, {src, mine["name"], *changes} if whole else {src}


def _waiting(features: list, names: set) -> list:
    """depends-on 提到 names 的 feature、PR、change 名，照檔案順序、不重複；names 自己不算。"""
    prs = [p for f in features for p in f.get("prs") or []]
    items = [x for p in prs for x in [p, *(p.get("changes") or [])]] + features
    return list(dict.fromkeys(x["name"] for x in items if x.get("name") not in names and names & set(x.get("depends-on") or [])))


def _features(top: str) -> list:
    path = os.path.join(top, "openspec", "workplan.yaml")
    return (chain.load_workplan(path).get("features") or []) if os.path.exists(path) else []


def waiting_for(top: str, src: str, into: str) -> list:
    """src 併進 into 之前依賴 src 的名字，fold_card 會把它們改成依賴 into（into 自己的那一條是拿掉）。"""
    features = _features(top)
    return _waiting(features, _gone([p for f in features for p in f.get("prs") or []], src, into)[1])


def still_waiting(top: str, card: str, names: list) -> list:
    """names 裡現在還依賴 card 的；card 自己留著，它對來源的依賴在併的時候拿掉了。"""
    features = _features(top)
    pr = chain.find_pr([p for f in features for p in f.get("prs") or []], card)
    own = {card} | ({pr["name"]} if pr is not None else set())
    now = _waiting(features, own)
    return [n for n in names if n in own or n in now]


def _folded(text: str, src: str, into, plan: dict, inherit=None) -> str:
    """workplan 全文拿掉 src 的 PR（PR 底下還有別的 change 就只拿掉它那一個），依賴它的改成依賴 into；into 是 None 時只拿掉依賴。
    inherit 給了（捨棄時 src 還沒合的依賴）就讓依賴 src 的 PR 與 feature 改依賴這些名字。"""
    prs = [p for f in plan.get("features") or [] for p in f.get("prs") or []]
    mine, theirs = chain.find_pr(prs, src), chain.find_pr(prs, into)
    to = theirs["name"] if theirs is not None else into
    if inherit:
        to = list(inherit)
    # 捨棄的是子 change 時，同 PR 依賴它的兄弟改等它還沒做完的兄弟依賴；PR 層的依賴兄弟已經透過 PR 在等，不寫進子 change
    sibs = None
    if into is None and mine is not None:
        kids = mine.get("changes") or []
        own = next((c for c in kids if c.get("name") == src), {})
        finished = {c.get("name") for c in kids if c.get("status") in ("done", "skipped")}
        sibs = [d for d in own.get("depends-on") or [] if d != src and d not in finished] or None
    (whole, names), lines = _gone(prs, src, into), text.split("\n")
    # 捨棄的子 change 所屬 PR 還在時，PR 外依賴它的改等那支 PR 合併：它的兄弟與上游都還在那支 PR 裡（使用者 2026-12-23 R02→A）
    if into is None and mine is not None and not whole:
        to = [mine["name"]]
    walk = lambda: [(f, _children(lines, f, "feature") or []) for f in _items(lines, _header(lines, "features", 0, len(lines), 0))]
    if mine is not None:
        feature, pr = next((f, p) for f, ps in walk() for p in ps if p[3] == mine["name"])
        doomed = pr if whole else next((c for c in _children(lines, pr, "PR") or [] if c[3] == src), None)
        # attach 替單張卡開的 feature 跟卡同名，PR 拿掉就空了，一起拿掉；人取名的 feature 留著
        if whole and feature[3] == mine["name"] and len(_children(lines, feature, "feature")) == 1:
            doomed, key, owner = feature, "features", None
        else:
            key, owner = ("prs", feature) if whole else ("changes", pr)
        if doomed is not None:
            h = _header(lines, key, 0 if owner is None else owner[0], len(lines) if owner is None else owner[1], 0 if owner is None else owner[2] + 2)
            _cut(lines, doomed)
            if not _items(lines, h):
                lines[h] = re.sub(r":", ": []", lines[h], count=1)
    edits = []
    h = _header(lines, "features", 0, len(lines), 0)
    for f, ps in (walk() if h is not None else []):
        edits.append(_redirect(lines, f, names, to, {p[3] for p in ps}))
        for p in ps:
            edits.append(_redirect(lines, p, names, to, {p[3]}))
            kid_to = into if into is not None else (sibs if mine is not None and p[3] == mine["name"] else to)
            edits += [_redirect(lines, c, names, kid_to, {c[3]}) for c in _children(lines, p, "PR") or []]
    for start, end, new in sorted((e for e in edits if e), reverse=True):
        lines[start:end] = new
    return "\n".join(lines)


def _parsed(text: str) -> dict:
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", suffix=".yaml") as f:
        f.write(text)
        f.flush()
        return chain.load_workplan(f.name)


def fold_card(top: str, src: str, into: str, dry: bool = False) -> list:
    """src 併進 into：workplan 照 _folded 改寫，回 src 原本依賴、into 沒有依賴到的卡名。dry 只算不寫。改完讀不回或會多出依賴環就 raise，不寫。"""
    path = os.path.join(top, "openspec", "workplan.yaml")
    if not os.path.exists(path):
        return []
    with WorkplanLock(top):
        with open(path, encoding="utf-8") as f:
            old = f.read()
        was = chain.load_workplan(path)
        new = _folded(old, src, into, was)
        if new == old:
            return []
        features, got = was.get("features") or [], _parsed(new).get("features") or []
        prs, now = [p for f in features for p in f.get("prs") or []], [p for f in got for p in f.get("prs") or []]
        items = got + now + [c for p in now for c in p.get("changes") or []]
        if chain.find_pr(now, src) is not None or any(src in (x.get("depends-on") or []) for x in items):
            raise WorkplanError("%s 裡的 %s 改不乾淨，沒寫；手動把它的 PR 拿掉、依賴它的改成 %s" % (path, src, into))
        ring = chain.dep_cycle(top, now, got, into)
        if ring and not chain.dep_cycle(top, prs, features, into):
            raise WorkplanError("併完 workplan 會依賴成環：%s" % " → ".join(ring))
        if not dry:
            safefile.write_atomic(path, new)
        have = {into, src, *chain.card_deps(now, got, into)}
        return [d for d in chain.card_deps(prs, features, src) if d not in have and not chain.dep_met(top, prs, d)]


def _check_shape(path: str, plan, then: str) -> None:
    """workplan 每層都要是 drop_card 讀得懂的形狀，不然丟 WorkplanError 點出哪一層、哪個名字，後面接 then 說卡現在的狀況。
    depends-on 是字串時 `src in` 會變子字串比對，所以也算形狀錯，不替它猜成單一元素。"""
    def bad(where: str, what: str):
        raise WorkplanError("%s 的 %s 不是 %s，%s" % (path, where, what, then))

    def items(node: dict, key: str, where: str) -> list:
        got = node.get(key)
        if got is None:
            return []
        if not isinstance(got, list) or not all(isinstance(x, dict) for x in got):
            bad("%s 的 %s" % (where, key), "每個元素都是 mapping 的 list")
        return got

    def deps(node: dict, where: str) -> None:
        got = node.get("depends-on")
        if got is not None and not isinstance(got, list):
            bad("%s 的 depends-on" % where, "list（寫成 [名字]）")

    if not isinstance(plan, dict):
        bad("workplan 最上層", "mapping")
    for f in items(plan, "features", "workplan"):
        fw = "feature %s" % f.get("name")
        deps(f, fw)
        for p in items(f, "prs", fw):
            pw = "PR %s" % p.get("name")
            deps(p, pw)
            for c in items(p, "changes", pw):
                deps(c, "change %s" % c.get("name"))


def drop_card(top: str, src: str, dry: bool = False) -> bool:
    """捨棄 src：workplan 拿掉它的 PR（同 _folded），依賴 src 的改成依賴 src 還沒合的依賴（含所屬 feature 上的），沒有就直接拿掉。
    不然依賴 src 的卡會在 src 的依賴合進來之前就被派出去。不在 workplan 回 False、不寫；形狀不對、改完讀不回或還留著 src 就 raise，不寫。
    dry 只驗形狀、算改寫，不寫檔。"""
    path = os.path.join(top, "openspec", "workplan.yaml")
    if not os.path.exists(path):
        return False
    with WorkplanLock(top):
        with open(path, encoding="utf-8") as f:
            old = f.read()
        plan = chain.load_workplan(path)
        # 不帶 dry 的這次只在卡歸檔之後跑（inboxmerge.drop），試算之後才被改壞時不能再說沒有動卡
        _check_shape(path, plan, "沒有動卡；改好 workplan 再捨棄" if dry
                     else "卡已歸檔；手動從 workplan 拿掉 %s 的 PR 與依賴它的 depends-on" % src)
        prs = [p for f in plan.get("features") or [] for p in f.get("prs") or []]
        inherit = [d for d in chain.card_deps(prs, plan.get("features") or [], src) if chain.dep_state(top, prs, d) == "open"]
        new = _folded(old, src, None, plan, inherit)
        if new == old:
            return False
        got = _parsed(new).get("features") or []
        now = [p for f in got for p in f.get("prs") or []]
        if chain.find_pr(now, src) is not None or any(src in (x.get("depends-on") or []) for x in got + now + [c for p in now for c in p.get("changes") or []]):
            raise WorkplanError("%s 裡的 %s 改不乾淨，沒寫；手動把它的 PR 拿掉、依賴它的 depends-on 刪掉它" % (path, src))
        if not dry:
            safefile.write_atomic(path, new)
        return True


def placement(features: list, level: str, parent: str, orphan_milestone):
    """卡該掛在哪，回 (父 feature 名, None) 或 (None, 新 feature 的 milestone)。只讀 features，不寫檔。
    父卡名先當 PR／change 名找，找不到再當 feature 名找（feature session 的 agent，D18），都找不到當成沒有父卡。
    卡是 P2、父 feature 不是 complete 才掛進去（D9、D16）；否則自成 feature，milestone 沿用父 feature 的，沒有父卡用 orphan_milestone。"""
    own = priority.owners(features)
    owner = own[parent][0] if parent in own else {f.get("name"): f for f in features}.get(parent)
    if owner is not None and owner.get("status") != "complete" and level == "P2":
        return owner["name"], None
    return None, (owner.get("milestone") if owner is not None else orphan_milestone)


def attach(top: str, slug: str, parent: str, user: str, kind: str, branch: str = "", orphan_milestone=None) -> None:
    """把已建殼的卡掛進 workplan（workplan-attach D1、D2、D7–D9、D16、D18；母卡 me-20261118-1113 D7–D9）。
    repo 沒有 workplan 就不動；卡已在 workplan 時，有給 kind（dispatch）只做 _rebranch。parent 空字串時取卡的 source: agent:<卡>，<主>--<子> 取主殼。
    歸屬照 placement。掛入前是 P2 就先寫自動的 P2 覆寫再寫 workplan，中間不會有一刻卡變成 P1 被協調者派走。
    branch 給了就照用（backfill 沿用卡已在用的）；沒給時 kind 空字串讀卡的 .openspec.yaml，還沒有 kind 就照 type 定前綴。
    orphan_milestone 是沒有父卡時新 feature 的 milestone：None 用 current_milestone，空字串不寫（backfill，workplan-backfill D9）。"""
    if not os.path.exists(os.path.join(top, "openspec", "workplan.yaml")):
        return
    plan = priority.load_plan(top)
    if slug in priority.owners(plan["features"]):
        if kind:
            _rebranch(top, slug, kind)
        return
    if not branch and not user:
        raise WorkplanError("分支尾巴沒有名字：OPSX_USER 沒設，git config user.name 是空的或占位字「Your Name」")
    inbox = os.path.join(top, "openspec", "changes", slug, "inbox.md")
    fm, _ = priority.frontmatter(priority.read_text(inbox))
    if not parent and (fm.get("source") or "").startswith("agent:"):
        parent = fm["source"][len("agent:"):]
    got = priority.levels(top)[slug]
    if "error" in got:
        raise WorkplanError(got["error"])
    into, milestone = placement(plan["features"], got["level"], parent.split("--")[0],
                                plan["current"] if orphan_milestone is None else orphan_milestone)
    # 撞名要在寫覆寫之前擋下：_add 也會擋，但那時 inbox 已經改了，失敗的卡會留著 P2 覆寫
    new = {("PR", slug), ("change", slug)} | ({("feature", slug)} if into is None else set())
    taken = new & _existing(chain.load_workplan(os.path.join(top, "openspec", "workplan.yaml")))
    if taken:
        raise WorkplanError("workplan 已經有 %s" % "、".join("%s %s" % n for n in sorted(taken)))
    if got["level"] == "P2" and not fm.get("priority"):
        priority.set_override(inbox, "P2", "自動掛進 workplan，維持 P2", True)
    if not branch:
        if not kind:
            m = re.search(r"^kind:\s*(\S+)", priority.read_text(os.path.join(top, "openspec", "changes", slug, ".openspec.yaml")), re.M)
            kind = m.group(1) if m else ""
        prefix = KIND_PREFIX.get(kind, "feat") if kind else ("fix" if fm.get("type") == "bug" else "feat")
        branch = "%s/%s/%s" % (prefix, slug, user)
    pr = {"name": slug, "branch": branch,
          "status": "pending", "depends-on": [], "changes": [{"name": slug, "status": "pending"}]}
    if into is not None:
        add_pr(top, into, pr)
        return
    feature = {"name": slug}
    if milestone:
        feature["milestone"] = milestone
    feature.update({"status": "active", "depends-on": [], "prs": [pr]})
    add_feature(top, feature)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "names":
        try:
            plan = priority.load_plan(sys.argv[2])
        except priority.PriorityError as e:
            # 讀不了的 workplan 之後 attach 也掛不進去；卡照建（new_shell「掛不進去只警告」），這裡只說略過了撞名檢查
            print("opsx: workplan 讀不了，略過 workplan 名字的撞名檢查：%s" % e, file=sys.stderr)
            sys.exit(0)
        for _, n in _existing(plan):
            if isinstance(n, str):
                print(n)
        sys.exit(0)
    if len(sys.argv) != 7 or sys.argv[1] != "attach":
        sys.exit("用法：workplanwrite.py attach <top> <卡 slug> <父卡 slug 或空字串> <分支尾巴的名字> <kind 或空字串>")
    try:
        attach(*sys.argv[2:])
    except (WorkplanError, priority.PriorityError) as e:
        sys.exit("workplan: %s" % e)
