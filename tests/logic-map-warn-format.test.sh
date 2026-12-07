#!/usr/bin/env bash
# logic-map skill 寫出來的 Review Findings 列（五欄、決定欄在最後、標記加在決定欄行尾）合併判斷照樣認得
# （specs/logic-map-merge-check「Review Findings 列擋合併」，主 change design D4）。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

python3 -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "Review Findings 列與合併判斷的解析不符"
import sys
sys.path.insert(0, sys.argv[1])
import mergeready

ROW = "| R01 | F01 D3 | 分享卡片時，系統把公司區文件判斷成讀不到。 | 在職正式員工 B 收到 A 分享的卡片，打開卻看不到來源文件。 | 待決定{mark} |\n"
MAP = (
    "# PR Review｜分享卡片（feat/share/me）\n\n範圍：`origin/main...HEAD` · 讀的檔：1 個 · 功能：1 個\n\n"
    "## PR Overview\n\n說明。\n\n| ID | 功能 | 主要變更 |\n|---|---|---|\n| F01 | 分享 | 卡片可以分享 |\n\n"
    "### Review Findings\n\n| ID | 功能 | 問題 | 影響 | 決定 |\n|---|---|---|---|---|\n" + ROW +
    "\n### Business Model\n\n| 業務維度 | 模型 |\n|---|---|\n| 誰讀得到 | 公司成員 |\n"
)
GATES = "## logic-map-undecided-r1\ntype: decision\nstatus: open\n"
bad = []

got = mergeready.unhandled_map_items(MAP.format(mark=" · gate logic-map-undecided-r1"), GATES)
if len(got) != 1:
    bad.append("決定欄行尾是 gate 也要擋（design D4）：%r" % got)

got = mergeready.unhandled_map_items(MAP.format(mark=" · 開卡 share-fix"), "")
if got:
    bad.append("決定欄行尾有開卡標記，卻被當成沒處理：%r" % got)

got = mergeready.unhandled_map_items(MAP.format(mark=""), GATES)
if len(got) != 1 or not got[0].startswith("| R01 | F01 D3 |"):
    bad.append("沒標記的列應該只回那一列，表頭、分隔列與其他表不算：%r" % got)

got = mergeready.unhandled_map_items(MAP.format(mark=" · gate logic-map-undecided-r2"), GATES)
if len(got) != 1:
    bad.append("標記指向不存在的 gate 應該擋：%r" % got)

print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
