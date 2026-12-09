#!/usr/bin/env bash
# 合併判斷讀邏輯表的 `### Review Findings`（specs/logic-map-merge-check，主 change design D4、D7）。
# 字串直接餵 mergeready，逐列驗 Examples 表。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

python3 -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "Review Findings 的合併判斷與 spec 不符"
import sys
sys.path.insert(0, sys.argv[1])
import mergeready

HEAD = "abc1234def"
REPORT = "# report\n\n## 邏輯表\nopenspec/changes/x/logic-map.md · abc1234\n"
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
if mergeready.STALE_MAP not in got or mergeready.MAP_FORMAT in got:
    bad.append(f"沒有邏輯表檔只報表過期：{got}")

print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
echo ok
