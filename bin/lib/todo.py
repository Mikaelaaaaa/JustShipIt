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
import gateowed  # noqa: E402
import gaterule  # noqa: E402
import mechshape  # noqa: E402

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
    text = gateowed.read(os.path.join(d, "gates.md"))
    return [g for g in gateowed.gates_in_force(gateowed.parse_gates(text), d) if g.get("status", "").strip() == "open"]


def items(data):
    """[(卡標籤, gate id, run|judge, 停在哪)]。子 change 的派工模式與派工狀態跟主卡。"""
    out = []
    for c in data["cards"]:
        if c["archived"] or c["hold"] == DEFERRED:
            continue
        for label, d in shells(c):
            for g in open_gates(d):
                # mcp_card 只影響 approval 的授權選項，分類不看它
                w = gateowed.gate_waiting({"mode": c["mode"], "mcp_card": False}, g)
                kind = KINDS.get(gaterule.decide(w))
                # run 要在卡的 worktree 跑，沒派出就沒有 worktree
                if kind is None or (kind[0] == "run" and not c["dispatch"]):
                    continue
                out.append((label, g["id"], kind[0], FIELD_BREAK.sub(" ", w[kind[1]] or "")))
    return out


def for_coordinator(data, state):
    """items 去掉 coordinate 會自己代跑的白名單題（mechshape.runnable 成立）與自己接手的 ring3 題，跟協調者的 Stop hook 用同一個判斷（D29）。
    coordinate 自己用 items：它要從裡面挑出代跑的題。子 change 的題看主卡的 worktree。"""
    worktree = {"%s/%s" % (c["repo"], c["slug"]): (c["dispatch"] or {}).get("worktree") for c in data["cards"]}
    def mine(i):
        wt = worktree.get("/".join(i[0].split("/")[:2]))
        return mechshape.runnable(i[3], wt, state, i[0], i[1]) is not None or mechshape.auto_ring3(i[3], wt) is not None
    return [i for i in items(data) if i[2] != "run" or not mine(i)]


def main(argv):
    for item in for_coordinator(json.load(sys.stdin), argv[1]):
        print("\t".join(item))


if __name__ == "__main__":
    main(sys.argv)
