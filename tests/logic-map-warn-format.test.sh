#!/usr/bin/env bash
# 新格式的 ⚠ 項（第一行標籤加粗體標題、縮排子行、標記在第一行行尾）合併 gate 照舊認得
# （specs/logic-map「⚠ 項的寫法」：新格式不破壞合併 gate、沒標記的新格式項照樣被擋）。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

python3 -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "新格式 ⚠ 項與合併 gate 的解析不符"
import sys
sys.path.insert(0, sys.argv[1])
import mergeready

ITEM = (
    "- 沒經過決定。D3。**分享卡片時，系統把公司區文件判斷成讀不到**{mark}\n"
    "  - 情境：A、B 都是在職正式員工。A 把一張卡分享給 B。\n"
    "  - 現在：系統沒查 B 是不是公司成員，判斷 B 讀不到來源文件。\n"
    "  - 規格：沒寫。\n"
    "  - 選項：A（建議）補查；B 維持現狀。\n"
    "  - 位置：apps/web/server/lib/issue-share.ts:83\n"
)
MAP = "# 邏輯表：x\n\n## 功能 1：分享\n\n### ⚠ 要看的地方\n" + ITEM + "\n## 功能 2：空\n\n### ⚠ 要看的地方\n- 無\n"
GATES = "## logic-map-undecided-r1\ntype: decision\nstatus: open\n"
bad = []

got = mergeready.unhandled_map_items(MAP.format(mark=" · gate logic-map-undecided-r1"), GATES)
if got:
    bad.append("行尾有 gate 標記且 gate 開著，卻被當成沒處理：%r" % got)

got = mergeready.unhandled_map_items(MAP.format(mark=" · 開卡 share-fix"), "")
if got:
    bad.append("行尾有開卡標記，卻被當成沒處理：%r" % got)

got = mergeready.unhandled_map_items(MAP.format(mark=""), GATES)
if len(got) != 1 or not got[0].startswith("- 沒經過決定。D3。**分享卡片時"):
    bad.append("沒標記的項應該只回第一行，子行不算獨立的項：%r" % got)

got = mergeready.unhandled_map_items(MAP.format(mark=" · gate logic-map-undecided-r2"), GATES)
if len(got) != 1:
    bad.append("標記指向不存在的 gate 應該擋：%r" % got)

print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
