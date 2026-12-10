"""協調者待辦：每張沒歸檔、沒被人停下的卡（含子 change）的每個 open gate 照 gaterule.decide 分類，分到協調者的一件一項。
coordinate 拿本輪的 collect JSON 呼叫 items()；opsx todo 把 collect JSON 從 stdin 餵給這支，一項印一行：
<repo>/<slug>[/<子 change>]<TAB><gate id><TAB><run|judge><TAB><停在哪>。run 的停在哪是建議指令，judge 的是問題。
看板資料的 open_gates 只有 id 與時間，所以這裡自己讀每個殼的 gates.md。
"""
import glob
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gatefile  # noqa: E402
import gaterule  # noqa: E402

# collect 的 hold：人停下的卡，gate 等重新派工時再處理
DEFERRED = "使用者往後排"
# 處置對到待辦類別與「停在哪」取 waiting 的哪個欄位；不在表內的處置不歸協調者
KINDS = {("coordinator", "run"): ("run", "recommended"), ("coordinator", "judge"): ("judge", "question")}
FIELD_BREAK = re.compile(r"[\t\r\n]+")


def shells(card):
    """卡自己與它每個子 change 的（標籤, 目錄）。"""
    key = "%s/%s" % (card["repo"], card["slug"])
    subs = sorted(os.path.dirname(p) for p in glob.glob(os.path.join(card["path"], "subs", "*", "gates.md")))
    return [(key, card["path"])] + [("%s/%s" % (key, os.path.basename(d)), d) for d in subs]


def open_gates(d):
    try:
        with open(os.path.join(d, "gates.md"), encoding="utf-8") as f:
            text = f.read()
    except FileNotFoundError:
        return []
    return [g for g in gatefile.gates_in_force(gatefile.parse_gates(text), d) if g.get("status", "").strip() == "open"]


def items(data):
    """[(卡標籤, gate id, run|judge, 停在哪)]。子 change 的派工模式與派工狀態跟主卡。"""
    out = []
    for c in data["cards"]:
        if c["archived"] or c["hold"] == DEFERRED:
            continue
        for label, d in shells(c):
            for g in open_gates(d):
                # mcp_card 只影響 approval 的授權選項，分類不看它
                w = gatefile.waiting(g, c["mode"], False)
                kind = KINDS.get(gaterule.decide(w))
                # run 要在卡的 worktree 跑，沒派出就沒有 worktree
                if kind is None or (kind[0] == "run" and not c["dispatch"]):
                    continue
                out.append((label, g["id"], kind[0], FIELD_BREAK.sub(" ", w[kind[1]] or "")))
    return out


def main():
    for item in items(json.load(sys.stdin)):
        print("\t".join(item))


if __name__ == "__main__":
    main()
