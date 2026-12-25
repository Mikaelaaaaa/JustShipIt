#!/usr/bin/env bash
# 合併判斷讀邏輯表的 `### Review Findings`（specs/logic-map-merge-check，主 change design D4、D7）。
# 字串直接餵 mergeready，逐列驗 Examples 表。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

python3 -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "Review Findings 的合併判斷與 spec 不符"
import sys
sys.path.insert(0, sys.argv[1])
import mergeready

HEAD = "abc1234def"
REPORT = "# report\n\n## MR\nhttps://h/g/-/merge_requests/1\n審過：abc1234def 2026-12-16T12:00:00+08:00\n\n## 邏輯表\nopenspec/changes/x/logic-map.md · abc1234\n"
TOP = "# PR Review｜側欄（feat/x/me）\n\n範圍：`origin/main...HEAD` · 讀的檔：2 個 · 功能：1 個\n\n## PR Overview\n\n說明。\n\n| ID | 功能 | 主要變更 |\n|---|---|---|\n| F01 | 側欄 | 改了側欄 |\n\n### Review Findings\n\n"
# Review Findings 之後的表（Business Model、條件表）不算 Review Findings 的列
REST = "\n### Business Model\n\n| 業務維度 | 模型 |\n|---|---|\n| 誰看得到 | 待決定 |\n\n# F01｜側欄\n\n## L3 Logic Review\n\n### 條件表\n\n| Node | HP | Rule | Input | Expression | Output | 位置 |\n|---|---|---|---|---|---|---|\n| D3 是 guest? | U | 3.1 | 角色 | `role = \"guest\"` | 不顯示 | a.py:3 |\n"
HEADER = "| ID | 功能 | 問題 | 影響 | 決定 |\n|---|---|---|---|---|\n"


def table(decision):
    return TOP + HEADER + f"| R01 | F01 D3 | 側欄只看角色是不是 guest。 | 停用的帳號還看得到側欄。 | {decision} |\n" + REST


def card(map_text):
    return mergeready.card_blockers("x", REPORT, map_text, HEAD)


bad = []
if mergeready.UNHANDLED_FIX != "邏輯表有要改的列沒處理":
    bad.append(f"UNHANDLED_FIX 字樣不對：{mergeready.UNHANDLED_FIX!r}")
MAP_REASONS = (mergeready.UNHANDLED_MAP, mergeready.UNHANDLED_FIX)
U, F = mergeready.UNHANDLED_MAP, mergeready.UNHANDLED_FIX
# 「Review Findings 列擋合併」兩張 Examples 表的每一列：決定欄與該記的邏輯表理由
ROWS = [
    ("待決定", U),
    ("要改：違反 design D8", F),
    ("待決定 · gate logic-map-undecided-r2", U),
    ("待決定 · 開卡 agent-20261207-1800", None),
    ("12-07 交給開發 agent，還沒改", U),
    ("要改：違反 design D8 · 開卡 agent-20261207-1800", None),
    ("開卡 agent-20261207-1800 是之後的事", U),
    # 違反規格的列跟違反 design 的列一樣擋（logic-map-spec-sort）
    ("要改：違反規格 spec-F4.r149 AC4-21", F),
    ("要改：違反規格 spec-F4.r149 AC4-21 · 開卡 agent-20261208-1200", None),
    ("要改：違反 design D8 · 已修 abc1234", None),
    ("待決定 · 已裁 D12", None),
    ("待決定 · 已裁 D12 · 已修 abc1234", None),
    ("待決定 · 已裁", U),
    ("要改：違反 design D8 · 已修", F),
]
for decision, want in ROWS:
    got = card(table(decision))
    have = [r for r in got if r in MAP_REASONS]
    if have != ([want] if want else []):
        bad.append(f"決定 {decision!r}：blockers={got}，邏輯表理由應該是 {want!r}")
    if mergeready.MAP_FORMAT in got:
        bad.append(f"決定 {decision!r}：新格式不該報格式錯 {got}")

# 要改列另記理由：要改與待決定都沒開卡時兩條都記
mixed = TOP + HEADER + "| R01 | F01 D3 | 甲。 | 乙。 | 要改：違反 design D8 |\n| R02 | F01 D4 | 丙。 | 丁。 | 待決定 |\n" + REST
got = card(mixed)
if U not in got or F not in got:
    bad.append(f"要改與待決定都沒處理時兩條理由都要有：{got}")

# 多列時只要一列沒處理就擋，全部行尾開卡才不擋
two = TOP + HEADER + "| R01 | F01 D3 | 甲。 | 乙。 | 待決定 · 開卡 a-1 |\n| R02 | F01 D4 | 丙。 | 丁。 | 待決定 |\n" + REST
if mergeready.UNHANDLED_MAP not in card(two):
    bad.append("兩列有一列沒處理要擋")
both = TOP + HEADER + "| R01 | F01 D3 | 甲。 | 乙。 | 待決定 · 開卡 a-1 |\n| R02 | F01 D4 | 丙。 | 丁。 | 要改：違反 design D2 · 開卡 a-2 |\n" + REST
if mergeready.UNHANDLED_MAP in card(both):
    bad.append("每一列都開卡了不該擋")

# 沒有待改的項目不擋
got = card(TOP + "沒有待改的項目\n" + REST)
if mergeready.UNHANDLED_MAP in got or mergeready.MAP_FORMAT in got:
    bad.append(f"沒有待改的項目不該擋：{got}")

# 表頭與分隔列不算一列
got = card(TOP + HEADER + REST)
if mergeready.UNHANDLED_MAP in got or mergeready.MAP_FORMAT in got:
    bad.append(f"只有表頭與分隔列不該擋：{got}")

# 舊格式邏輯表擋合併：有 ⚠ 要看的地方，沒有 Review Findings
old = "# 邏輯表：側欄\n\n## F01 側欄\n\n### ⚠ 要看的地方\n\n- 沒經過決定：側欄只看 guest · 開卡 a-1\n"
got = card(old)
if mergeready.MAP_FORMAT not in got:
    bad.append(f"舊格式要報格式錯：{got}")
if mergeready.MAP_FORMAT != "邏輯表格式不對，要重產":
    bad.append(f"MAP_FORMAT 字樣不對：{mergeready.MAP_FORMAT!r}")
if mergeready.MAP_FORMAT not in mergeready.blockers("x", {"state": "ready", "head_sha": HEAD}, False, "idle", REPORT, old):
    bad.append("blockers 也要帶出格式錯")

# 段在但讀不出「表頭＋分隔列」的表、或只寫一半：格式不對，不能讀成零列放行
DRIFT = [
    ("條列", "- R01 F01 D3 側欄只看 guest：待決定\n"),
    ("沒有行首 |", "ID | 功能 | 問題 | 影響 | 決定\n---|---|---|---|---\nR01 | F01 D3 | 甲。 | 乙。 | 待決定\n"),
    ("段內多一個子標題", "#### 表\n\n" + HEADER + "| R01 | F01 D3 | 甲。 | 乙。 | 待決定 |\n"),
    ("段落空白", ""),
    ("表後多一行字", HEADER + "| R01 | F01 D3 | 甲。 | 乙。 | 待決定 · 開卡 a-1 |\n說明：R01 已開卡。\n"),
    ("沒有分隔列", "| ID | 功能 | 問題 | 影響 | 決定 |\n| R01 | F01 D3 | 甲。 | 乙。 | 待決定 · 開卡 a-1 |\n"),
]
for name, body in DRIFT:
    got = card(TOP + body + REST)
    if mergeready.MAP_FORMAT not in got:
        bad.append(f"{name}：要報格式錯，blockers={got}")

# 沒有邏輯表檔不報格式錯
got = card(None)
if mergeready.MAP_NOT_READY not in got or mergeready.MAP_FORMAT in got:
    bad.append(f"沒有邏輯表檔只報還沒產好：{got}")

# post-review-babysit「能不能合併」兩張 Examples 表：MR head 是 def5678，其他條件都成立
CLEAN = TOP + "沒有待改的項目\n" + REST
M = "openspec/changes/m/logic-map.md · abc1234"
NO_MAP, NOT_APPROVED, CHANGED = mergeready.MAP_NOT_READY, mergeready.NOT_APPROVED, mergeready.CHANGED_AFTER
MERGE_ROWS = [
    (M, "def5678", None, []),
    (M, "abc1234", "def5678 · 沒變", []),
    (M, "abc1234", "def5678 · 已問", []),
    (M, "abc1234", "def5678 · 照裁示", []),
    (M, None, None, [NOT_APPROVED]),
    (M, "abc1234", None, [CHANGED]),
    (M, "abc1234", "9999999 · 沒變", [CHANGED]),
    (M, "abc1234", "def5678 · 還在看", [CHANGED]),
    ("openspec/changes/other/logic-map.md · abc1234", "def5678", None, [NO_MAP]),
    ("skip：使用者放行（logic-map-failed-1）", "def5678", None, []),
    ("產表失敗：fetch 失敗", "def5678", None, [NO_MAP]),
    (M, "def56", None, [NOT_APPROVED]),
]
READY = {"state": "ready", "head_sha": "def5678"}
for map_line, approved, after, want in MERGE_ROWS:
    rep = "# report\n\n## MR\nhttps://h/g/-/merge_requests/1\n" + (f"審過：{approved} 2026-12-16T12:00:00+08:00\n" if approved else "") \
        + (f"審後：{after}\n" if after else "") + f"\n## 邏輯表\n{map_line}\n"
    got = mergeready.blockers("m", READY, False, "idle", rep, None if map_line.startswith(("skip", "產表失敗")) else CLEAN)
    if got != want:
        bad.append(f"邏輯表 {map_line!r}、審過 {approved!r}、審後 {after!r}：blockers={got}，應該是 {want}")

# post-review-babysit「還有沒處理的列」：report.md 的確認時看到的其他 bug
for tail, want in (("", [mergeready.OPEN_REVIEW]), (" · 接受", []), (" · 開卡 foo", [])):
    got = mergeready.card_blockers("x", REPORT + f"\n### 確認時看到的其他 bug\n- b.ts:4 沒擋空字串{tail}\n", CLEAN, HEAD)
    if got != want:
        bad.append(f"其他 bug 行尾 {tail!r}：blockers={got}，應該是 {want}")

# specs/board-collect「標記帶括號備註算處理過」「標記後面接括號以外的字不算處理過」
CONSIDER_ROWS = [
    ("- a.ts:3 測試沒蓋到空字串 · 接受（在本卡修，見 R5.1）", []),
    ("- a.ts:3 測試沒蓋到空字串 · 接受（照規格字面）", []),
    ("- a.ts:3 測試沒蓋到空字串 · 開卡 me-20261112-1015-3（併入，id agent-20261112-1143）", []),
    ("- a.ts:3 測試沒蓋到空字串 · 接受（照規格字面）   ", []),
    ("- a.ts:3 測試沒蓋到空字串 · 接受（使用者 12-23 回 gate r3） · 接受", []),
    ("- a.ts:3 測試沒蓋到空字串 · 接受 在本卡修", [mergeready.OPEN_REVIEW]),
    ("- a.ts:3 測試沒蓋到空字串 · 接受（在本卡修）之後再看", [mergeready.OPEN_REVIEW]),
    ("- a.ts:3 測試沒蓋到空字串 · 接受(在本卡修)", [mergeready.OPEN_REVIEW]),
    ("- a.ts:3 使用者不 · 接受度低（見 D2）", [mergeready.OPEN_REVIEW]),
    ("- a.ts:3 測試沒蓋到空字串 · 開卡 foo（併入）之後再看", [mergeready.OPEN_REVIEW]),
    # 只容許一段：兩段備註、括號後面還有括號都不算
    ("- a.ts:3 測試沒蓋到空字串 · 接受（a）（b）", [mergeready.OPEN_REVIEW]),
    ("- a.ts:3 測試沒蓋到空字串 · 接受（a）之後（b）", [mergeready.OPEN_REVIEW]),
    ("- a.ts:3 測試沒蓋到空字串 · 開卡 foo（a）（b）", [mergeready.OPEN_REVIEW]),
    # 標記與（之間可以有空白，括號裡可以再一層括號（design D1、D2）
    ("- a.ts:3 測試沒蓋到空字串 · 接受 （照規格字面）", []),
    ("- a.ts:3 測試沒蓋到空字串 · 開卡 me-20261112-1015-3   （併入）", []),
    ("- a.ts:3 測試沒蓋到空字串 · 接受（含 main（#386））", []),
    ("- a.ts:3 測試沒蓋到空字串 · 接受 （見（R1）與（R2））", []),
    ("- a.ts:3 測試沒蓋到空字串 · 接受 （a） （b）", [mergeready.OPEN_REVIEW]),
    ("- a.ts:3 測試沒蓋到空字串 · 接受（a（b（c）））", [mergeready.OPEN_REVIEW]),
    ("- a.ts:3 測試沒蓋到空字串 · 接受（含 main（#386）", [mergeready.OPEN_REVIEW]),
]
for item, want in CONSIDER_ROWS:
    for heading in ("### Consider", "### 確認時看到的其他 bug"):
        got = mergeready.card_blockers("x", REPORT + f"\n{heading}\n{item}\n", CLEAN, HEAD)
        if got != want:
            bad.append(f"{heading} {item!r}：blockers={got}，應該是 {want}")

print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
echo ok
