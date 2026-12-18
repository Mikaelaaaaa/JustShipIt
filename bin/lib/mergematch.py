"""哪些未開發的卡提到同一個 repo 檔案。specs/card-folding「開卡列出候選不自動併」。

用法：
    $OPSX_PY -I mergematch.py listed <top> <一句話> <evidence> <開卡者自己的主殼，沒有是空字串>
        新卡 ## 候選 段的內容，一行一張 `- <卡>：<共用檔案，、分隔>`，沒有就不印。共同檔案多的在前，平手照卡名。
    $OPSX_PY -I mergematch.py candidates <top> <卡>
        explore.md 的 ## 會改的檔案 跟別張卡比對，輸出格式見 bin/lib/candidates.sh，排序同上。<卡> 沒有這一段退出 1。
"""
from __future__ import annotations

import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cardwork  # noqa: E402
import chain  # noqa: E402
import priority  # noqa: E402

TOKEN = re.compile(r"/?[A-Za-z0-9_.][A-Za-z0-9_./-]*")
HEAD = re.compile(r"^## (.*)$")
SCANNED = re.compile(r"^(一句話|證據|併入：.*)\s*$")
# ## 會改的檔案 的一行：- <路徑>[:<行號>]：<函式或段落>；路徑可以有反引號，跟後面的字用空白或「的」隔開也收
TOUCHED = re.compile(r"^\s*(?:[-*]\s+)?`?([^\s`：:（，、]+)(?::\d+(?:-\d+)?)?`?[\s：:的]*(.*?)\s*$")


def files_in(top: str, text: str) -> set:
    """text 裡提到、在 <top> 底下真的存在的一般檔案，回相對路徑。行號因為 `:` 不在 token 字元集裡自然切掉。"""
    real_top = os.path.realpath(top)
    worktrees = os.path.join(real_top, ".claude", "worktrees") + os.sep
    out = set()
    for tok in TOKEN.findall(text):
        tok = tok.rstrip(".")
        if "/" not in tok and "." not in tok:
            continue
        if tok.startswith("/"):
            path = os.path.realpath(tok)
            if path.startswith(worktrees):
                rest = path[len(worktrees):].split(os.sep, 1)
                if len(rest) < 2:
                    continue
                tok = rest[1]
            elif path.startswith(real_top + os.sep):
                tok = path[len(real_top) + 1:]
            else:
                continue
        rel = os.path.normpath(tok)
        if rel.startswith("..") or os.path.isabs(rel):
            continue
        if os.path.isfile(os.path.join(real_top, rel)):
            out.add(rel)
    return out


def card_text(inbox: str) -> str:
    """卡 inbox.md 裡會拿來比對的段：frontmatter 的 evidence（opsx new --evidence 寫在這）、一句話、證據、每段併入（含它的一句話與 - evidence:）。"""
    lines = inbox.split("\n")
    keep, out, start = False, [], 0
    if lines and lines[0].startswith("---"):
        for i, line in enumerate(lines[1:], 1):
            if line.startswith("---"):
                start = i + 1
                break
            if line.startswith("evidence:"):
                out.append(line[len("evidence:"):])
    for line in lines[start:]:
        m = HEAD.match(line)
        if m:
            keep = bool(SCANNED.match(m.group(1)))
            continue
        if keep:
            out.append(line)
    return "\n".join(out)


def touched(top: str, explore: str) -> dict:
    """explore.md 的 ## 會改的檔案：{相對於 repo 根的路徑: 要改的函式或段落}。沒有這一段、或段裡沒有路徑是 {}。檔案不必存在，新檔也會撞。"""
    out, on = {}, False
    real_top = os.path.realpath(top)
    for line in re.sub(r"<!--.*?-->", "", explore, flags=re.S).split("\n"):
        head = HEAD.match(line)
        if head:
            on = head.group(1).strip() == "會改的檔案"
            continue
        m = TOUCHED.match(line) if on else None
        if m is None:
            continue
        path = os.path.normpath(m.group(1))
        if not re.search(r"[/.]", path) and not os.path.isfile(os.path.join(top, path)):
            continue   # 「無」這種字不是路徑，兩張卡都寫了會被當成共用
        for root in (top, real_top):
            path = path[len(root) + 1:] if path.startswith(root + os.sep) else path
        out[path] = "、".join(x for x in (out.get(path), m.group(2)) if x)
    return out


def others(top: str, prs: list, own: str):
    """可能是候選的卡：own 以外、有 inbox.md、沒合併、沒拆的。歸檔的卡不在 changes/ 底下。"""
    changes = os.path.join(top, "openspec", "changes")
    for slug in sorted(os.listdir(changes)):
        if slug == own or not os.path.isfile(os.path.join(changes, slug, "inbox.md")):
            continue
        pr = chain.find_pr(prs, slug)
        try:
            if (pr is None or pr.get("status") != "merged") and not chain.split_into(top, slug):
                yield slug, os.path.join(changes, slug)
        except ValueError as e:
            unknown(slug, e)


def unknown(slug: str, e: Exception) -> None:
    # 候選只是提醒：別張卡讀不了就不列，不擋這張卡
    print("opsx: 看不出 %s 是不是候選，不列：%s" % (slug, e), file=sys.stderr)


def listed(top: str, text: str, evidence: str, own: str) -> list:
    mine = files_in(top, text + "\n" + evidence)
    if not mine:
        return []
    _, prs = cardwork.plan_of(top)
    ranked = []
    for slug, card in others(top, prs, own):
        try:
            shared = mine & files_in(top, card_text(priority.read_text(os.path.join(card, "inbox.md"))))
            if shared and cardwork.own_commits(top, prs, slug) == 0:
                ranked.append((-len(shared), slug, sorted(shared)))
        except ValueError as e:   # UnicodeDecodeError 也是 ValueError
            unknown(slug, e)
    return ["- %s：%s" % (slug, "、".join(files)) for _, slug, files in sorted(ranked)]


def candidates(top: str, own: str) -> list:
    mine = touched(top, priority.read_text(os.path.join(top, "openspec", "changes", own, "explore.md")))
    if not mine:
        sys.exit("opsx: candidates: %s 的 explore.md 沒有 ## 會改的檔案（一行一個路徑），先寫好再比對" % own)
    _, prs = cardwork.plan_of(top)
    ranked = []
    for slug, card in others(top, prs, own):
        try:
            theirs, notes = touched(top, priority.read_text(os.path.join(card, "explore.md"))), []
            if not theirs:
                theirs = dict.fromkeys(files_in(top, card_text(priority.read_text(os.path.join(card, "inbox.md")))), "")
                notes.append("只從 inbox.md 比對")
            shared = sorted(set(mine) & set(theirs))
            if not shared:
                continue
            if cardwork.own_commits(top, prs, slug):
                notes.append("開發中，改成依賴它")
        except ValueError as e:
            unknown(slug, e)
            continue
        files = ["%s（本卡 %s；%s %s）" % (f, mine[f] or "沒寫", slug, theirs[f] or "沒寫") for f in shared]
        ranked.append((-len(shared), slug, "- %s：%s%s" % (slug, "、".join(files), "".join("；" + n for n in notes))))
    return [line for _, _, line in sorted(ranked)]


def main() -> None:
    args = sys.argv[1:]
    if len(args) == 5 and args[0] == "listed":
        lines = listed(*args[1:])
    elif len(args) == 3 and args[0] == "candidates":
        lines = candidates(*args[1:])
    else:
        sys.exit("用法：mergematch.py listed <top> <一句話> <evidence> <開卡者自己的主殼> | candidates <top> <卡>")
    for line in lines:
        print(line)


if __name__ == "__main__":
    main()
