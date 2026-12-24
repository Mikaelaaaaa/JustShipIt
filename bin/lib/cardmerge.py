"""opsx merge-card 的寫入端：先把要寫的內容全部算好、驗過，再依序寫目標的 decisions.tsv（來源的使用者裁示）、tasks.md、inbox.md、workplan，最後才歸檔來源。
歸檔退不回來，所以排最後；前面每一步都認得自己做過了，中途失敗後再跑一次同一個指令會接著做完。specs/card-folding、specs/board-actions「併進既有的卡」。

用法：
    $OPSX_PY -I cardmerge.py <repo 根> <來源> <目標> <ISO 時間> <選項，逗號分隔：folded、in-progress> -- <歸檔指令…>
        退出 0：併完，來源已歸檔。1：沒通過檢查，兩張卡都沒動。3：目標已寫好，來源沒歸檔（已還原），修好後再跑一次。
"""
from __future__ import annotations

import glob
import os
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cardtasks  # noqa: E402
import cardwork  # noqa: E402
import chain  # noqa: E402
import inboxmerge  # noqa: E402
import priority  # noqa: E402
import rulings  # noqa: E402
import safefile  # noqa: E402
import workplanwrite  # noqa: E402

LIB = os.path.dirname(os.path.abspath(__file__))


def read(path: str) -> str:
    with open(path, encoding="utf-8", newline="") as f:
        return f.read()


def to_fold(src_dir: str, has_target_tasks: bool) -> list:
    """來源裡指令搬不了、要 agent 整理進目標的檔，相對於來源的卡目錄。tasks.md 只在目標還沒 propose（沒有地方接）時要整理。"""
    names = ["explore.md", "grill.md", "design.md"] + ([] if has_target_tasks else ["tasks.md"])
    paths = [os.path.join(src_dir, n) for n in names] + sorted(glob.glob(os.path.join(glob.escape(src_dir), "specs", "*", "spec.md")))
    paths += sorted(glob.glob(os.path.join(glob.escape(src_dir), "subs", "*")))
    return [os.path.relpath(p, src_dir) for p in paths if os.path.exists(p)]


def over_limit(into_dir: str, tasks: str) -> str:
    """tasks 當成目標的 tasks.md 時超過的上限，跟 opsx check 同一份判斷（check.sh 的 check_size）。"""
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", suffix=".md") as f:
        f.write(tasks)
        f.flush()
        p = subprocess.run(["bash", "-c", 'source "$1"; check_size "$2" "$3"', "opsx-merge-card", os.path.join(LIB, "check.sh"), into_dir, f.name],
                           capture_output=True, text=True)
    if p.returncode != 0:
        raise ValueError("算不出併完的 task 數：%s" % p.stderr.strip())
    return p.stdout.strip()


def size_enforced(into_dir: str) -> bool:
    """目標是要查大小上限的新卡，跟 opsx check 同一個界線（check.sh 的 SIZE_SINCE）。舊卡超過只提醒。"""
    return subprocess.run(["bash", "-c", 'source "$1"; created_after "$2" "$SIZE_SINCE"', "opsx-merge-card", os.path.join(LIB, "check.sh"), into_dir]).returncode == 0


def unpacked(text: str, slug: str, repo: str, inbox: str) -> tuple:
    """來源自己的併入段拆開：回 (來源沒有這些段時的全文, [(id, 原文, 時間, 拆回獨立卡的全文，沒有 - carried: 的舊段是空字串, 證據行, 原本依賴它的名字)])。
    先拆開再各自併進目標，之後從目標拆走其中一段時，撤掉的才只有那一段帶來的欄位。"""
    inboxmerge.refuse_unreadable(text)
    out = []
    lines = inboxmerge.LINE.findall(text)
    for _, got in inboxmerge.sections(text):
        mid = got["id"]
        a, b = inboxmerge.find(text, mid)
        fields = inboxmerge.parse([x.rstrip("\n") for x in lines[a:b]])
        whole = inboxmerge.card_body(fields) if "carried" in fields else ""
        line = next((x for x in text.split("\n") if x.startswith(marker(repo, mid))), "")
        out.append((mid, "".join(lines[a:b]), fields["when"], whole, line, fields.get("waiting", "")))
    for mid, *_ in out:
        text = inboxmerge.reverted(text, slug, mid, repo, inbox)
    return text, out


def new_inbox(top: str, src: str, into: str, when: str, cur: str, source: str, where: str, waiting: list) -> tuple:
    """目標 inbox.md 併完的全文與來源那段的 id、被改名的併入 id {舊: 新}。"""
    repo = os.path.basename(top)
    inboxmerge.summary_check(source, src)
    own, nested = unpacked(source, src, repo, os.path.join(top, "openspec", "changes", src, "inbox.md"))
    text, mid = inboxmerge.merged_in(cur, own, src, when, into, where)
    text = inboxmerge.with_waiting(text, mid, "、".join(waiting))
    renamed = {}
    for old, block, at, whole, line, waited in nested:
        if whole:
            text, new = inboxmerge.merged_in(text, whole, old, at, into, where)
            text = inboxmerge.with_waiting(text, new, waited)
        else:
            text, new = inboxmerge.moved_in(text, block, old)
        if new != old:
            renamed[old] = new
        if line:
            text = inboxmerge.with_evidence(text, line.replace("/" + old + " · ", "/" + new + " · ", 1), where)
    fm, _ = priority.frontmatter(source)
    line = "%ssource: %s" % (marker(repo, src), fm["source"])
    if fm.get("upstream_url"):
        line += " · " + fm["upstream_url"]
    return inboxmerge.with_evidence(text, line, where), mid, renamed


def marker(repo: str, src: str) -> str:
    return "- 併進：%s/%s · " % (repo, src)


def new_tasks(cur: str, source: str, src: str, mid: str, renamed: dict) -> str:
    # 併入 id 換了名字時，來源 task 裡寫的是舊 id；新 id 寫進段標題，opsx check 才認得它有去處
    also = "、".join(new for old, new in renamed.items() if old in source)
    return cardtasks.with_section(cur, source, "併自 %s%s" % (src, "（含 %s）" % also if also else ""), mid)


def tasks_from_inbox(cur: str, text: str, mid: str, tasks: str) -> str:
    """來源沒有 tasks.md 時代替它的內容：text 比 cur 多出來的併入段一段一個 task，tasks 裡已經有句尾帶它 id 的就不再加。"""
    had = set(inboxmerge.merged_ids(cur))
    new = [g for _, g in inboxmerge.sections(text) if isinstance(g, dict) and g["id"] not in had and "（%s）" % g["id"] not in tasks]
    return "\n".join("- [ ] %s%s" % (g["text"], "" if g["id"] == mid else "（%s）" % g["id"]) for g in new)


def refuse_developing(top: str, prs: list, slugs: tuple) -> None:
    busy = [s for s in slugs if cardwork.own_commits(top, prs, s)]
    if busy:
        raise ValueError("%s 的分支已有自己的 commit，開發中的卡不併；使用者說要併才帶 --in-progress（由使用者或協調者跑）" % "、".join(busy))


def carry_rulings(src_dir: str, src: str, into_dir: str) -> int:
    """來源的使用者裁示（rulings.py carry）補進目標的 decisions.tsv，跳過目標已有的列；回傳這次補了幾列。"""
    path = os.path.join(into_dir, "decisions.tsv")
    have = set(read(path).split("\n")) if os.path.exists(path) else set()
    rows = [r for r in rulings.carry(src_dir, src) if r not in have]
    if rows:
        with safefile.open_append(path) as f:
            f.write("".join(r + "\n" for r in rows))
    return len(rows)


def merge(top: str, src: str, into: str, when: str, flags: set, argv: list) -> int:
    changes = os.path.join(top, "openspec", "changes")
    src_dir, into_dir = os.path.join(changes, src), os.path.join(changes, into)
    inbox, tasks = os.path.join(into_dir, "inbox.md"), os.path.join(into_dir, "tasks.md")
    first, second = sorted([src_dir, into_dir])   # 兩張卡互相併時，兩邊拿鎖的順序要一樣才不會互等
    with safefile.CardLock(first), safefile.CardLock(second):
        cur, source = read(inbox), read(os.path.join(src_dir, "inbox.md"))
        if inboxmerge.split_into(cur):
            raise ValueError("目標 %s 已拆（split_into: %s），不收併入" % (into, inboxmerge.split_into(cur)))
        _, prs = cardwork.plan_of(top)
        pr = chain.find_pr(prs, into)
        if pr is not None and pr.get("status") == "merged":
            raise ValueError("目標 %s 已合併，不收併入" % into)
        old_tasks = read(tasks) if os.path.exists(tasks) else None
        done_inbox = any(x.startswith(marker(os.path.basename(top), src)) for x in cur.split("\n"))
        done_tasks = old_tasks is not None and re.search(r"(?m)^## \d+\. 併自 %s(（|$)" % re.escape(src), old_tasks) is not None
        writes, remind = [], ""
        if not done_inbox:
            text, mid, renamed = new_inbox(top, src, into, when, cur, source, inbox, workplanwrite.waiting_for(top, src, into))
            if not done_tasks:
                if "in-progress" not in flags:
                    refuse_developing(top, prs, (src, into))
                fold = to_fold(src_dir, old_tasks is not None)
                if fold and "folded" not in flags:
                    raise ValueError("來源 %s 還有要整理進 %s 的檔：%s。整理完再帶 --folded 跑一次" % (src, into, "、".join(fold)))
                source_tasks = os.path.join(src_dir, "tasks.md")
                if old_tasks is not None:
                    todo = read(source_tasks) if os.path.exists(source_tasks) else tasks_from_inbox(cur, text, mid, old_tasks)
                    grown = new_tasks(old_tasks, todo, src, mid, renamed)
                    over = over_limit(into_dir, grown) if grown != old_tasks else ""
                    if over:
                        over = "（一張卡上限 5 段、共 30 個 task，一段上限 6 個）：%s" % over.replace("\n", "；")
                        if size_enforced(into_dir):
                            raise ValueError("併完會超過上限" + over)
                        remind = "目標 %s 是舊卡，照併，但會超過上限%s" % (into, over)
                    writes.append((tasks, grown))
            # 證據行是「併過了」的記號，inbox.md 排在 tasks.md 後面寫，記號在就代表兩個檔都寫完
            writes.append((inbox, text))
        workplanwrite.fold_card(top, src, into, dry=True)
        # 裁示列在驗完、動任何一張卡之前寫：寫不進去就照「兩張卡都沒動」退出，重跑時已在目標的列不再寫
        carried = carry_rulings(src_dir, src, into_dir)
        if remind:
            print("opsx: merge-card: %s" % remind, file=sys.stderr)

        try:
            for path, new in writes:
                safefile.write_atomic(path, new)
            lost = workplanwrite.fold_card(top, src, into)
            if lost:
                print("opsx: merge-card: %s 原本依賴 %s，%s 的 depends-on 沒有；還要等它們的話自己加進 workplan" % (src, "、".join(lost), into), file=sys.stderr)
            return inboxmerge.close_card(src_dir, "outcome: merged-into\nmerged_into: %s\n" % into,
                                         "\n## 收掉理由\n\n併到 %s/%s\n" % (os.path.basename(top), into), argv)
        except (ValueError, OSError) as e:
            print("opsx: merge-card: %s" % e, file=sys.stderr)
            if carried:   # D34：裁示已先寫進目標，失敗時要看得到
                print("opsx: merge-card: %s 的 decisions.tsv 已補 %d 列 %s 的使用者裁示；重跑同一個指令會跳過已寫的列" % (into, carried, src), file=sys.stderr)
            return 3


def main() -> None:
    a = sys.argv[1:]
    if len(a) < 7 or a[5] != "--":
        sys.exit("用法：cardmerge.py <repo 根> <來源> <目標> <ISO 時間> <選項> -- <歸檔指令…>")
    try:
        code = merge(a[0], a[1], a[2], a[3], set(a[4].split(",")), a[6:])
    except (ValueError, OSError, subprocess.SubprocessError) as e:
        sys.exit("opsx: merge-card: %s" % e)
    sys.exit(code)


if __name__ == "__main__":
    main()
