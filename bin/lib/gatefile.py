"""讀 gates.md：切成一個個 gate，再把一個 open gate 組成看板的 waiting（gaterule.decide 吃的形狀）。collect 與 todo 共用。

gates.md 的格式見 collect.sh 開頭的註解。
"""
import os
import re

import gaterule
import gatetype
import grantactions
import mcpgrant

FIELD = re.compile(r"^(type|needs|by|waits-on|blocks-from|action|status|opened_at|answered_at|問題|建議|選項|證據|風險|預設|已確認|判斷|answer):\s*(.*)$")

# explore 的 split gate 在 `拆法:`（全形冒號也收）底下每個 PR 寫一行 `- main change`（或 `- 主 change`）；兩行以上要人看拆的理由。
# 證據、問題這些欄位引用到同樣字樣的行不算
SPLIT_HEAD = re.compile(r"^拆法[:：]")
SPLIT_MAIN = re.compile(r"^\s*- (main|主) change ")
# 邏輯表 ⚠ gate 在 `選項:` 底下逐項寫「<題號> … A … | B …」，題號後接空白、.、) 或 、
OPTION_ITEM = re.compile(r"^\s*[0-9]+[\s.)、]")


def parse_gates(text):
    gates, cur, key = [], None, None
    for line in text.split("\n"):
        if line.startswith("## "):
            cur = {"id": line[3:].strip(), "main_changes": 0, "items": []}; gates.append(cur); key = None; continue
        if cur is None: continue
        m = FIELD.match(line)
        if m:
            key = m.group(1); cur[key] = m.group(2).strip()
            continue
        if SPLIT_HEAD.match(line):
            key = "拆法"
            continue
        if key == "拆法" and SPLIT_MAIN.match(line):
            cur["main_changes"] += 1
        elif key == "選項" and OPTION_ITEM.match(line):
            cur["items"].append(line.strip())
        if key in ("已確認", "證據", "問題") and line.strip():
            cur[key] = (cur[key] + "\n" + line.strip()).strip()
    return gates


# 跟 stage.sh 的 st_gates_file_count 同一條：blocks-from: apply 的 gate 在卡還沒有 tasks.md 時不算等人
def gates_in_force(gates, d):
    if os.path.exists(os.path.join(d, "tasks.md")): return gates
    return [g for g in gates if g.get("blocks-from") != "apply"]


def waiting(g, mode, mcp_card):
    """一個 open gate 的 waiting。mode 是卡的派工模式（沒派出是 None），mcp_card 是 answer 收不收這張卡的 MCP「這張卡」授權。"""
    base = {"gate_id": g["id"], "question": g.get("問題"), "recommended": g.get("建議"), "items": g["items"], "evidence": g.get("證據"),
            "risk": g.get("風險"), "default_if_unanswered": g.get("預設"), "confirmed": g.get("已確認"),
            "needs": "run" if g.get("needs") == "run" else None,
            "by": g.get("by") if g.get("by") in ("coordinator", "user") else None,
            "waits_on": g.get("waits-on") or None, "mode": mode}
    gtype = gatetype.normalize(g.get("type", ""))
    if gtype is None:
        return {"type": "type 不明", "action": None, "options": [], **base}
    if gtype == gatetype.APPROVAL:
        # action 不在閘門會查的動作內（含 merge、沒寫）時 answer --grant 一定失敗，授權選項就不要給；
        # MCP 工具名清單只有卡層與 repo 層（mcpgrant），不合格的只留拒絕
        action_error = None
        try:
            mcp = mcpgrant.parse(g.get("action") or "")
        except ValueError as e:
            mcp = None
            action_error = "「%s」不是完整的 MCP 工具名 mcp__<server>__<tool>，只能拒絕；請 agent 改寫 action" % e.args[0]
        if g.get("action") in grantactions.ACTIONS:
            opts = ["這次", "這張卡", "這個 repo 永遠", "拒絕"]
        elif mcp and not mcp_card:
            opts = ["這個 repo 永遠", "拒絕"]
        elif mcp:
            opts = ["這張卡", "這個 repo 永遠", "拒絕"]
        else:
            opts = ["拒絕"]
        return {"type": "等待授權", "action": g.get("action"), "action_error": action_error, "options": opts, **base}
    opts = [o.strip() for o in (g.get("選項") or "").split("|") if o.strip()]
    # 兩張以上主 change 的拆法要人看理由：explore 忘了刪的 (Recommended) 或建議都不算建議
    many_mains = g["id"] == gaterule.SPLIT_GATE and g["main_changes"] >= 2
    rec = None if many_mains else base["recommended"]
    cleaned = []
    for o in opts:
        if "(Recommended)" in o:
            o = o.replace("(Recommended)", "").strip()
            if not many_mains: rec = rec or o
        cleaned.append(o)
    return {"type": "等待決定", "action": None, "options": cleaned, **{**base, "recommended": rec}}
