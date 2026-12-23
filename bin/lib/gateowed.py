"""gates.md 的解析與「歸協調者的 gate」清單；collect 與協調者的 Stop hook（hooks/opsx-coordinator-stop.sh）共用。
哪題歸協調者只認 gaterule.decide：開著、判給協調者判斷的題，加上卡有活著派工條目的代跑題。人停掉的卡不算，
coordinate 會自己代跑的題（mechshape.runnable：白名單形狀、有 sandbox-exec、卡的 worktree 在、沒有答不進去的記號）與自己接手的 ring3 題（mechshape.auto_ring3）也不算。

命令列：gateowed.py <code root> <state dir>，每個歸協調者的代跑題印一行 `<repo>/<slug> <gate id>`，判斷題由一次性 claude 答、不列；
讀不到判斷要的資料時原因寫 stderr、以 2 結束。specs/coordinator-stop-gate/spec.md。
"""
import glob
import json
import os
import pathlib
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gaterule  # noqa: E402
import gatetype  # noqa: E402
import grantactions  # noqa: E402
import mcpgrant  # noqa: E402
import mechshape  # noqa: E402
import priority  # noqa: E402
import sync  # noqa: E402

FIELD = re.compile(r"^(type|needs|by|waits-on|blocks-from|action|status|opened_at|answered_at|問題|建議|選項|證據|風險|預設|已確認|判斷|answer):\s*(.*)$")
# explore 的 split gate 在 `拆法:`（全形冒號也收）底下每個 PR 寫一行 `- main change`（或 `- 主 change`）；兩行以上要人看拆的理由。
# 證據、問題這些欄位引用到同樣字樣的行不算
SPLIT_HEAD = re.compile(r"^拆法[:：]")
SPLIT_MAIN = re.compile(r"^\s*- (main|主) change ")
# 邏輯表 ⚠ gate 在 `選項:` 底下逐項寫「<題號> … A … | B …」，題號後接空白、.、) 或 、
OPTION_ITEM = re.compile(r"^\s*[0-9]+[\s.)、]")
# 跟 stage.sh 的 collect_is_legacy 同一條：.openspec.yaml 沒有 schema: opsx、inbox.md 不存在或只有空白的是舊卡
OPSX_SCHEMA = re.compile(r"^schema:[ \t]*opsx[ \t]*$", re.M)
JUDGE = ("coordinator", "judge")
RUN = ("coordinator", "run")


def read(path, default=""):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        return default


def parse_gates(text):
    gates, cur, key = [], None, None
    for line in text.split("\n"):
        if line.startswith("## "):
            cur = {"id": line[3:].strip(), "main_changes": 0, "items": []}
            gates.append(cur)
            key = None
            continue
        if cur is None:
            continue
        m = FIELD.match(line)
        if m:
            key = m.group(1)
            cur[key] = m.group(2).strip()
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
    if os.path.exists(os.path.join(d, "tasks.md")):
        return gates
    return [g for g in gates if g.get("blocks-from") != "apply"]


def gate_waiting(card, g):
    """一個開著的 gate 的 waiting（collect 輸出的 waiting 欄、gaterule.decide 的輸入）。card 要有 mode 與 mcp_card。"""
    base = {"gate_id": g["id"], "question": g.get("問題"), "recommended": g.get("建議"), "items": g["items"], "evidence": g.get("證據"),
            "risk": g.get("風險"), "default_if_unanswered": g.get("預設"), "confirmed": g.get("已確認"),
            "needs": "run" if g.get("needs") == "run" else None,
            "by": g.get("by") if g.get("by") in ("coordinator", "user") else None,
            "waits_on": g.get("waits-on") or None, "mode": card["mode"]}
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
        elif mcp and not card["mcp_card"]:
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
            if not many_mains:
                rec = rec or o
        cleaned.append(o)
    return {"type": "等待決定", "action": None, "options": cleaned, **{**base, "recommended": rec}}


def waits_for_review(card, entry):
    """卡在等使用者審 MR，pane 沒有事要做，可以收、也不佔名額。互動模式的 pane 使用者可能正拿來看 MR，
    卡上還有 open gate 的 pane 要接答案，都不算。card 要有 stage 與 open_gates，entry 是它的 dispatch.json 條目。"""
    return card["stage"] == "wait" and not card["open_gates"] and entry.get("mode") != "interactive"


def live_entry(dispatch, key):
    """卡還在派著的條目；人停的、放掉的、被 reap 收掉 pane 的（reap 只記 reaped_at，不改 mode）都不算"""
    e = dispatch.get(key)
    return None if not e or e.get("mode") == "stopped" or e.get("released_at") or e.get("reaped_at") else e


def human_stopped(dispatch, parked, key):
    """條目是人停的：opsx stop 預設記 stopped_by human，coordinate 自己停的記 coordinate。
    沒記 stopped_by 的舊條目：在協調者 memo 的 _parked 裡是協調者停的，其餘多數是人在看板停的。"""
    e = dispatch.get(key)
    if not e or e.get("mode") != "stopped" or e.get("released_at"):
        return False
    if "stopped_by" in e:
        return e["stopped_by"] != "coordinate"
    return key not in parked


def entry_mode(dispatch, key):
    """條目的派工模式：opsx stop 停掉的取停之前記的 stopped_mode，舊條目沒記就是模式不明，當 interactive（D43）；沒條目或已放掉是 None"""
    e = dispatch.get(key)
    if not e or e.get("released_at"):
        return None
    if e.get("mode") != "stopped":
        return e["mode"]
    return e["stopped_mode"] if "stopped_mode" in e else "interactive"


def mode_of(dispatch, plans, repo, slug):
    """卡的派工模式（interactive | autopilot），沒派出或已放掉是 None；卡自己沒有條目時看它所屬 feature 的 session 條目 <repo>/@<feature>。gaterule 照它決定 decision 交不交人"""
    m = entry_mode(dispatch, "%s/%s" % (repo, slug))
    if m:
        return m
    plan = plans.get(repo)
    for f in (plan["features"] if plan else []):
        if any(pr.get("name") == slug for pr in f.get("prs") or []):
            return entry_mode(dispatch, "%s/@%s" % (repo, f["name"]))
    return None


def owed(cards, dispatch, parked, plans, state):
    """cards 是 (repo, slug, 卡目錄) 的清單，只放沒歸檔的卡。回 (repo, slug, gate id, verdict)：開著、decide 判給協調者判斷的題，
    以及卡有活著派工條目時的代跑題（沒派出的卡沒有 worktree 可跑）。人停的卡跳過；子 change 的 gate 用主卡的派工模式。
    state 是 opsx 狀態目錄，看代跑答不進去的記號（D21）。"""
    out = []
    for repo, slug, d in cards:
        key = "%s/%s" % (repo, slug)
        if human_stopped(dispatch, parked, key):
            continue
        card = {"mode": mode_of(dispatch, plans, repo, slug), "mcp_card": False}
        entry = live_entry(dispatch, key)
        dispatched = entry is not None
        worktree = (entry or {}).get("worktree")
        for gd in [d] + sorted(os.path.dirname(p) for p in glob.glob(os.path.join(d, "subs", "*", "gates.md"))):
            label = key if gd == d else "%s/%s" % (key, os.path.basename(gd))
            for g in gates_in_force(parse_gates(read(os.path.join(gd, "gates.md"))), gd):
                if g.get("status", "").strip() != "open":
                    continue
                verdict = gaterule.decide(gate_waiting(card, g))
                # coordinate 會自己代跑的題（D5、D16、D19、D21）不歸協調者 session
                if verdict == RUN and (mechshape.runnable(g.get("建議"), worktree, state, label, g["id"]) is not None
                                       or mechshape.auto_ring3(g.get("建議"), worktree) is not None):
                    continue
                if verdict == JUDGE or (verdict == RUN and dispatched):
                    out.append((repo, slug, g["id"], verdict))
    return out


def is_legacy(d):
    if OPSX_SCHEMA.search(read(os.path.join(d, ".openspec.yaml"))):
        return False
    return not read(os.path.join(d, "inbox.md")).replace("　", "").replace("\xa0", "").strip()


def live_cards(repos):
    """每個 repo 的 openspec/changes/*/，不含 archive 與舊卡"""
    cards = []
    for repo, top in sorted(repos.items()):
        for d in sorted(glob.glob(os.path.join(str(top), "openspec", "changes", "*", ""))):
            d = d.rstrip("/")
            if os.path.basename(d) == "archive" or is_legacy(d):
                continue
            cards.append((repo, os.path.basename(d), d))
    return cards


def load_json(path):
    text = read(path)
    return json.loads(text) if text.strip() else {}


def plans_of(repos):
    """workplan 壞了的 repo 跟 collect 一樣當沒有 workplan（mode_of 只用它找 feature session 條目）"""
    plans = {}
    for repo, top in repos.items():
        try:
            plans[repo] = priority.load_plan(str(top))
        except priority.PriorityError:
            plans[repo] = None
    return plans


def main(argv):
    root, state = pathlib.Path(argv[1]).resolve(), pathlib.Path(argv[2])
    try:
        sources = sync.source_paths(state)
    except ValueError as e:
        print(sync.sources_message(e), file=sys.stderr)
        return 2
    repos, conflicts, _, unread = sync.scan_repos(root, sources)
    # 同名與讀不了的 repo 只缺那幾個，其餘照掃。unread 也收沒有 .git 的資料夾，那不算 repo，不印
    skipped = [sync.conflict_message(n, p) for n, p in conflicts.items()] + [m for m in unread.values() if "讀不了" in m]
    for m in skipped:
        print("這個 repo 沒檢查：%s" % m, file=sys.stderr)
    try:
        dispatch = load_json(state / "dispatch.json")
        parked = load_json(state / "coordinator-memo.json").get("_parked", {})
    except json.JSONDecodeError as e:
        print("dispatch.json 或 coordinator-memo.json 讀不懂：%s" % e, file=sys.stderr)
        return 2
    try:
        found = owed(live_cards(repos), dispatch, parked, plans_of(repos), state)
    except (OSError, UnicodeDecodeError) as e:
        print("讀不了卡的檔案：%s" % e, file=sys.stderr)
        return 2
    except KeyError as e:
        print("gaterule.decide 判不了：%s" % e, file=sys.stderr)
        return 2
    for repo, slug, gate_id, verdict in found:
        if verdict == RUN:
            print("%s/%s %s" % (repo, slug, gate_id))
    return 3 if skipped else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
