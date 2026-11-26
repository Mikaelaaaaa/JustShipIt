#!/usr/bin/env bash
# 一個 gate 留給人、停 pane 或照建議答的純函式：十一條規則由上往下取第一個符合的，只有 opsx-workflow 的 decision 與有建議的 split 回 answer。
# 驗收：specs/gate-rule/spec.md（代不代答由一個純函式判斷）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

decide_in() { # <repo> <waiting 的 JSON，缺的欄位補成決定題的空值> → decide 的結果
  OPSX_REPO="$1" OPSX_W="$2" OPSX_LIB="$OPSX_ROOT/bin/lib" python3 -I -c '
import json, os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import gaterule
w = {"gate_id": "g1", "type": "等待決定", "action": None, "question": "", "recommended": None, "options": [], "waits_on": None}
w.update(json.loads(os.environ["OPSX_W"]))
print(gaterule.decide(w, os.environ["OPSX_REPO"]))'
}
decide() { decide_in other-repo "$1"; }

assert_eq "$(decide '{"gate_id": "drive-apply-3", "recommended": "用 A"}')" "('human', 'stuck')" "卡住的 gate"
assert_eq "$(decide '{"gate_id": "卡在接 /review #2", "recommended": "用 A"}')" "('human', 'stuck')" "Stop hook 卡住的 gate"
assert_eq "$(decide '{"needs": "run", "recommended": "用 A"}')" "('human', 'run')" "needs run"
# 協調者代跑的題（Scenario Outline，正例）：by 排在 type、合併字與 hands 判斷前
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "recommended": "chmod +x hooks/reload.sh"}')" "('coordinator', 'run')" "代跑：決定題"
assert_eq "$(decide '{"type": "等待授權", "action": "push", "needs": "run", "by": "coordinator", "recommended": "cd /x/wt && git push gitlab feat/a/mikaela-lin"}')" "('coordinator', 'run')" "代跑：授權題"
assert_eq "$(decide '{"type": "等待授權", "action": "push", "needs": "run", "by": "coordinator", "recommended": "push 前先 fetch 一次"}')" "('coordinator', 'run')" "代跑：授權題，by 排在授權判斷前"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "recommended": "你在終端機跑 opsx stop x"}')" "('coordinator', 'run')" "代跑：建議含要人動手的字"
# 只有 by 沒有 needs run 不算代跑；卡住的 gate 標了 by 仍留給人（反例）
assert_eq "$(decide '{"by": "coordinator", "recommended": "用 A"}')" "('human', 'decision')" "只有 by"
assert_eq "$(decide '{"gate_id": "drive-apply-3", "needs": "run", "by": "coordinator", "recommended": "用 A"}')" "('human', 'stuck')" "卡住的 gate 標了 by"
# 合併類、等別張卡、type 不明、split 標了 by 仍照原規則（design D7、D8）
assert_eq "$(decide '{"type": "等待授權", "action": "mr-merge", "needs": "run", "by": "coordinator", "recommended": "glab mr merge 12"}')" "('human', 'run')" "合併 action 標了 by"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "question": "要 Merge 嗎", "recommended": "glab mr merge 12"}')" "('human', 'run')" "題目含合併字標了 by"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "question": "CI 綠了，收尾", "recommended": "glab mr merge 42"}')" "('human', 'run')" "建議含合併字標了 by（design D14）"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "waits_on": "other-card", "recommended": "chmod +x x.sh"}')" "('human', 'run')" "waits-on 標了 by"
assert_eq "$(decide '{"type": "type 不明", "needs": "run", "by": "coordinator", "recommended": "chmod +x x.sh"}')" "('human', 'run')" "type 不明標了 by"
assert_eq "$(decide '{"gate_id": "split", "needs": "run", "by": "coordinator", "recommended": "chmod +x x.sh"}')" "('human', 'run')" "split 標了 by"
assert_eq "$(decide '{"type": "等待授權", "action": "mr-merge", "question": "要合併嗎"}')" "('human', 'merge-grant')" "合併授權"
assert_eq "$(decide '{"type": "等待授權", "action": "external", "question": "打 Merge API"}')" "('human', 'merge-grant')" "題目講 forge 的 merge API，不分大小寫"
assert_eq "$(decide '{"type": "等待授權", "action": "edit", "question": "要不要合併兩個設定檔"}')" "('human', 'approval')" "授權題講的不是 MR 合併"
assert_eq "$(decide '{"type": "等待授權", "action": "merge", "question": "可以合了嗎"}')" "('human', 'merge-grant')" "hook 第三級的 action 名 merge"
assert_eq "$(decide '{"type": "等待授權", "action": "external", "question": "要合併這個 MR 嗎"}')" "('human', 'merge-grant')" "授權題的雙訊號"
assert_eq "$(decide '{"type": "等待授權", "action": "external", "question": "glab api PUT merge_requests/12/merge"}')" "('human', 'merge-grant')" "forge API 路徑的 merge_requests"
assert_eq "$(decide '{"type": "等待授權", "action": "Merge", "question": "可以合了嗎"}')" "('human', 'merge-grant')" "action merge 不分大小寫"
# 原本會代答的 gate 都留給人（Scenario Outline，正例）
assert_eq "$(decide '{"type": "等待授權", "action": "push", "question": "要 push 嗎"}')" "('human', 'approval')" "長期授權清單內的授權題"
assert_eq "$(decide '{"type": "等待授權", "action": "deploy", "question": "要部署嗎"}')" "('human', 'approval')" "清單外的 action"
assert_eq "$(decide '{"type": "等待授權", "action": null, "question": "要做嗎"}')" "('human', 'approval')" "沒寫 action"
assert_eq "$(decide '{"type": "終端機等待輸入", "question": "y/n?"}')" "('human', 'terminal')" "終端機等待輸入"
assert_eq "$(decide '{"type": "type 不明", "recommended": "用 A"}')" "('human', 'type')" "type 不明"
assert_eq "$(decide '{"gate_id": "split", "recommended": "拆兩張"}')" "('answer', '拆兩張')" "拆法確認"
# 任何 repo 的拆法確認照建議答（Scenario Outline，正例）
SPLIT_OPTS='"options": ["照這個拆法", "改拆法", "不拆"]'
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split", "recommended": "照這個拆法", '"$SPLIT_OPTS"'}')" "('answer', '照這個拆法')" "Agentory 的 split 照建議答"
assert_eq "$(decide_in opsx-workflow '{"gate_id": "split", "recommended": "照這個拆法", '"$SPLIT_OPTS"'}')" "('answer', '照這個拆法')" "opsx 的 split 照建議答"
assert_eq "$(decide_in demo '{"gate_id": "split", "recommended": "一張主 change", '"$SPLIT_OPTS"'}')" "('answer', '一張主 change')" "demo 的 split 照建議答"
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split", "recommended": "照這個拆法，forge session 等 grant-gate-levels 合併後再開", '"$SPLIT_OPTS"'}')" "('answer', '照這個拆法，forge session 等 grant-gate-levels 合併後再開')" "邊界：有合併字沒 MR 錨點"
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split", "recommended": "照這個拆法，forge session 等 grant-gate-levels 進 main 再開", '"$SPLIT_OPTS"'}')" "('answer', '照這個拆法，forge session 等 grant-gate-levels 進 main 再開')" "邊界：不含合併字"
assert_eq "$(decide_in opsx-workflow-fork '{"gate_id": "split", "recommended": "照這個拆法", '"$SPLIT_OPTS"'}')" "('answer', '照這個拆法')" "邊界：split 不看 repo 名"
# 拆法確認仍留給人的情況（Scenario Outline，反例）
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split", '"$SPLIT_OPTS"'}')" "('human', 'no-rec')" "Agentory 沒建議的 split"
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split", "needs": "run", "by": "coordinator", "recommended": "chmod +x x.sh"}')" "('human', 'run')" "Agentory split 標了 by"
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split", "waits_on": "card-x", "recommended": "照這個拆法"}')" "('park', 'card-x')" "Agentory split 有 waits-on"
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split", "recommended": "照這個拆法，等 !12 合併後再建殼", '"$SPLIT_OPTS"'}')" "('human', 'merge')" "邊界：合併類排在 split 前"
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split", "recommended": "使用者確認後再拆", '"$SPLIT_OPTS"'}')" "('human', 'hands')" "邊界：要人動手排在 split 前"
assert_eq "$(decide_in Agentory-AI '{"gate_id": "split"}')" "('human', 'no-pick')" "邊界：split 沒建議沒選項"
# 拆卡留下的派工題不是 split（D3）
assert_eq "$(decide_in Agentory-AI '{"gate_id": "dispatch-m1", "question": "派 m1？", "recommended": "從看板派 m1"}')" "('human', 'decision')" "邊界：dispatch-<main> 在其他 repo 留給人"
assert_eq "$(decide '{"waits_on": "card-x", "recommended": "等 card-x 合併後繼續"}')" "('park', 'card-x')" "waits-on 排在合併類之前"
assert_eq "$(decide '{"recommended": "重試 glab mr merge 12"}')" "('human', 'merge')" "MR 合併的決定題"
assert_eq "$(decide '{"options": ["先合併 MR 再說"]}')" "('human', 'merge')" "沒建議時看第一個選項講不講 MR 合併"
assert_eq "$(decide '{"question": "要不要上真機驗", "recommended": "用 A"}')" "('human', 'decision')" "真機題"
assert_eq "$(decide '{"question": "可以 push 嗎", "recommended": "用 A"}')" "('human', 'decision')" "授權字題"
assert_eq "$(decide '{"question": "0303 刪 skills 時改過的 prompt 要不要留", "recommended": "照現在"}')" "('human', 'decision')" "migration-edited-prompts 重現"
assert_eq "$(decide '{"question": "範圍要不要收窄？", "recommended": "A。收窄"}')" "('human', 'decision')" "orca-allow-scope 重現"
assert_eq "$(decide '{"question": "選哪個", "options": ["B", "C"]}')" "('human', 'decision')" "沒有建議、只有選項"
assert_eq "$(decide '{"question": "選哪個"}')" "('human', 'no-pick')" "沒選項沒建議"
assert_eq "$(decide '{"question": "選哪個", "recommended": "你在 sandbox 外跑"}')" "('human', 'hands')" "建議要人動手"
assert_eq "$(decide '{"question": "這只有你能做", "recommended": "用 A"}')" "('human', 'hands')" "題目說只有你能做"
# opsx repo 的決定題照建議答（Scenario Outline，正例）
assert_eq "$(decide_in opsx-workflow '{"question": "範圍要不要收窄？", "recommended": "A。收窄"}')" "('answer', 'A。收窄')" "opsx 的決定題帶建議"
assert_eq "$(decide_in opsx-workflow '{"gate_id": "split", "recommended": "照這個拆法", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('answer', '照這個拆法')" "opsx 的 split 也照建議答"
# opsx repo 裡留給人的題不變（Scenario Outline，反例）
assert_eq "$(decide_in opsx-workflow '{"gate_id": "drive-apply-3", "recommended": "用 A"}')" "('human', 'stuck')" "opsx 卡住的 gate"
assert_eq "$(decide_in opsx-workflow '{"gate_id": "stale-wait-20261120101500", "recommended": "用 A"}')" "('human', 'stuck')" "opsx 協調者自己的 stale-wait gate"
assert_eq "$(decide_in opsx-workflow '{"question": "選哪個", "options": ["B", "C"]}')" "('human', 'no-rec')" "opsx 沒有建議、只有選項"
assert_eq "$(decide_in opsx-workflow '{"needs": "run", "recommended": "用 A"}')" "('human', 'run')" "opsx needs run"
assert_eq "$(decide_in opsx-workflow '{"type": "等待授權", "action": "push", "question": "要 push 嗎"}')" "('human', 'approval')" "opsx 授權題"
assert_eq "$(decide_in opsx-workflow '{"type": "等待授權", "action": "mr-merge", "question": "要合併嗎"}')" "('human', 'merge-grant')" "opsx 合併授權"
assert_eq "$(decide_in opsx-workflow '{"type": "type 不明", "recommended": "用 A"}')" "('human', 'type')" "opsx type 不明"
assert_eq "$(decide_in opsx-workflow '{"waits_on": "card-x", "recommended": "用 A"}')" "('park', 'card-x')" "opsx waits-on"
assert_eq "$(decide_in opsx-workflow '{"recommended": "重試 glab mr merge 12"}')" "('human', 'merge')" "opsx MR 合併的決定題"
assert_eq "$(decide_in opsx-workflow '{"question": "選哪個"}')" "('human', 'no-pick')" "opsx 沒選項沒建議"
assert_eq "$(decide_in opsx-workflow '{"question": "選哪個", "recommended": "你在 sandbox 外跑"}')" "('human', 'hands')" "opsx 建議要人動手"
# 要人動手看片語（Scenario Outline，正例）：建議取自真實 gate
hands() { assert_eq "$(decide_in opsx-workflow "{\"question\": \"下一步？\", \"recommended\": \"$1\"}")" "('human', 'hands')" "要人動手片語：$1"; }
hands '你自己 rebase，rebase 完重跑 tests/new.test.sh'
hands '你在 sandbox 外用 `!` 跑'
hands '在你平常的 pane 起 claude --settings 再貼輸出'
hands '訊息與指令都已備好，你一條命令就完成'
hands '你在終端機跑上面那行並貼結果'
hands '開 DevTools 錄一次回答 gate，連同機器型號貼回來'
hands '你在 sandbox 外合併，合完我跑 /archive board-inbox'
hands '你在沙盒外跑一次全套'
hands '在你的終端機跑 opsx init --global'
hands '這一步要你做，我做不到'
hands '這題要你跑一次指令才知道'
hands '五分鐘內可以錄完'
hands '錄下畫面再回這題'
hands '重新錄下畫面'
hands '手動錄完再貼'
# 單字「你」「錄」不算要人動手（Scenario Outline，反例）
not_hands() { assert_eq "$(decide_in opsx-workflow "{\"question\": \"選哪個？\", \"recommended\": \"$1\"}")" "('answer', '$1')" "單字你錄不算：$1"; }
not_hands 'A，照你上一題說的最小改動'
not_hands 'A：跟你在 D6 的選擇一致，只影響錯誤訊息'
not_hands '留在待指派：照派工指示，由你決定何時派'
not_hands '不改。沒有 codex 撞到這問題的紀錄'
not_hands '照記錄撤回'
not_hands '1A。用相對路徑起 drive 只有在 bin/ 目錄裡手打才會發生'
not_hands '錄影第一格就是看板，跟主圖重複'
not_hands '建議你確認第一項'
not_hands '照派工指示停，所以開這題請你決定'
not_hands '開新卡。改 skill 要再跑 eval，又是一輪你跑的指令'
not_hands 'A。記錄完整的 log 就好'
not_hands '照記錄下方的 D3'
not_hands '請記錄一次失敗原因'
not_hands '紀錄完再回報'
not_hands '放在 bin/ 目錄下就好'
not_hands '收錄完再發'
not_hands '附錄下方表格'
assert_eq "$(decide_in other-repo '{"question": "選哪個？", "recommended": "A，照你上一題說的最小改動"}')" "('human', 'decision')" "其他 repo 不再判要人動手時仍留給人"
# MR 合併的決定題留給人（Scenario Outline，正例）
assert_eq "$(decide_in opsx-workflow '{"question": "CI 綠了，下一步？", "recommended": "重試 glab mr merge 12"}')" "('human', 'merge')" "MR 合併：glab 指令"
assert_eq "$(decide_in opsx-workflow '{"question": "要不要先合併 MR？", "recommended": "先合併 MR 再說"}')" "('human', 'merge')" "MR 合併：合併 MR"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "合進 main"}')" "('human', 'merge')" "MR 合併：合進 main"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "去板上按合併"}')" "('human', 'merge')" "MR 合併：按合併"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "Merge PR !12"}')" "('human', 'merge')" "MR 合併邊界：大小寫與 !號碼"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "gh pr merge 7 --squash"}')" "('human', 'merge')" "MR 合併邊界：gh 指令"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "merge into main"}')" "('human', 'merge')" "MR 合併邊界：英文寫法"
assert_eq "$(decide_in opsx-workflow '{"question": "要合併這個 MR 嗎？", "recommended": "合併"}')" "('human', 'merge')" "雙訊號：合併字與 MR 中間隔字"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "合併到 main"}')" "('human', 'merge')" "雙訊號：合併到 main"
assert_eq "$(decide_in opsx-workflow '{"question": "PR #12 要 merge 嗎", "recommended": "要"}')" "('human', 'merge')" "雙訊號：#號碼"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "merge the MR"}')" "('human', 'merge')" "雙訊號：merge the MR"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "merge pull request 12"}')" "('human', 'merge')" "雙訊號：pull request"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "merge into master"}')" "('human', 'merge')" "雙訊號：master"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "merge the PRs"}')" "('human', 'merge')" "雙訊號：複數 PRs"
# 不是 MR 合併的合併字不擋（Scenario Outline，反例）
assert_eq "$(decide_in opsx-workflow '{"question": "要不要把兩個 helper 合併？", "recommended": "合併成一個 helper"}')" "('answer', '合併成一個 helper')" "程式碼合併照建議答"
assert_eq "$(decide_in opsx-workflow '{"question": "照這個拆法建殼？", "recommended": "相近的主題合併到同一個 session"}')" "('answer', '相近的主題合併到同一個 session')" "session 分組照建議答"
assert_eq "$(decide_in opsx-workflow '{"question": "下一步？", "recommended": "重試 merge"}')" "('answer', '重試 merge')" "沒有 MR 語境的 merge 照建議答"
assert_eq "$(decide_in opsx-workflow '{"question": "兩張卡要不要合併？", "recommended": "合併卡片"}')" "('answer', '合併卡片')" "卡片合併照建議答"
assert_eq "$(decide_in opsx-workflow '{"question": "衝突怎麼處理？", "recommended": "git merge origin/main 再解衝突"}')" "('answer', 'git merge origin/main 再解衝突')" "分支合併照建議答"
# 其他 repo 的決定題留給人（邊界：名字只是開頭相同）
assert_eq "$(decide_in opsx-workflow-fork '{"question": "選哪個", "recommended": "用 A"}')" "('human', 'decision')" "opsx-workflow-fork 不算"
# 有第二張主 change 的 split gate 不寫 建議、選項不標 Recommended（explore 拆卡段，me-20261122-1148 D9），協調者不代答
assert_eq "$(decide_in opsx-workflow '{"gate_id": "split", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('human', 'no-rec')" "兩張主 change 的 split gate 交人"
# 要人動手的字只比建議：沒有建議時第一個選項不是建議（D4）
assert_eq "$(decide_in opsx-workflow '{"question": "怎麼拆", "options": ["你自己拆", "照 A 拆"]}')" "('human', 'no-rec')" "opsx 沒建議、第一個選項含你，不算要你動手"
assert_eq "$(decide '{"question": "怎麼拆", "options": ["你自己拆", "照 A 拆"]}')" "('human', 'decision')" "其他 repo 沒建議、第一個選項含你，留在 decision"
assert_eq "$(decide_in opsx-workflow '{"gate_id": "split", "recommended": "一張主 change", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('answer', '一張主 change')" "一張主 change 的 split gate 照建議答"
# 要人動手只看建議與題目，沒建議時選項裡的字不算（Scenario Outline，正例＋反例）
assert_eq "$(decide_in opsx-workflow '{"question": "要不要寫 log", "options": ["加記錄", "不加"]}')" "('human', 'no-rec')" "選項含「錄」不算要人動手"
assert_eq "$(decide_in opsx-workflow '{"question": "選哪個", "options": ["照你說的", "B"]}')" "('human', 'no-rec')" "選項含「你」不算要人動手"
assert_eq "$(decide_in other-repo '{"question": "要不要寫 log", "options": ["加記錄", "不加"]}')" "('human', 'decision')" "其他 repo 選項含「錄」是要你決定"
assert_eq "$(decide_in opsx-workflow '{"question": "這段怎麼驗", "recommended": "你在 sandbox 外跑", "options": ["你在 sandbox 外跑", "略過"]}')" "('human', 'hands')" "建議含「你」要人動手"
assert_eq "$(decide_in opsx-workflow '{"question": "選哪個", "recommended": "先錄一段畫面", "options": ["先錄一段畫面", "略過"]}')" "('human', 'hands')" "建議含「錄」要人動手"
assert_eq "$(decide_in opsx-workflow '{"question": "這只有你能做", "options": ["A", "B"]}')" "('human', 'hands')" "邊界：題目端命中，沒建議也算"
assert_eq "$(decide_in other-repo '{"question": "選哪個", "options": ["先合併 MR 再說"]}')" "('human', 'merge')" "邊界：合併檢查沒建議時仍看第一個選項"
assert_eq "$(decide_in opsx-workflow '{"question": "選哪個", "recommended": "用 A", "options": ["照你說的", "用 A"]}')" "('answer', '用 A')" "邊界：有建議時不看選項"
# decide 回的每個 human 理由代碼都要在 coordinate.py 的 GATE_HUMAN 有文字，漏了 handle_gate 會拋 KeyError、整輪失敗。
# terminal 由 handle_gate 在查表前自己處理，不查 GATE_HUMAN
missing_human_text() { # <gaterule.py> <coordinate.py> → 沒有文字的理由代碼，空白分隔；全有時印空行
  python3 -I -c '
import ast, sys
rule, coord = (ast.parse(open(p, encoding="utf-8").read()) for p in sys.argv[1:3])
codes = {n.elts[1].value for n in ast.walk(rule)
         if isinstance(n, ast.Tuple) and len(n.elts) == 2
         and all(isinstance(e, ast.Constant) and isinstance(e.value, str) for e in n.elts) and n.elts[0].value == "human"}
table = next(n.value for n in coord.body if isinstance(n, ast.Assign) and any(getattr(t, "id", None) == "GATE_HUMAN" for t in n.targets))
keys = {k.value for k in table.keys}
print(" ".join(sorted(codes - keys - {"terminal"})))' "$1" "$2"
}
assert_eq "$(missing_human_text "$OPSX_ROOT/bin/lib/gaterule.py" "$OPSX_ROOT/bin/lib/coordinate.py")" "" "每個 human 理由代碼在 GATE_HUMAN 都有文字"
# 自檢：GATE_HUMAN 少了 no-rec 時要抓得到
NO_TEXT="$FX/coordinate-no-rec.py"
grep -v '"no-rec":' "$OPSX_ROOT/bin/lib/coordinate.py" > "$NO_TEXT"
assert_eq "$(missing_human_text "$OPSX_ROOT/bin/lib/gaterule.py" "$NO_TEXT")" "no-rec" "GATE_HUMAN 漏 no-rec 時要抓到"
# import 全在檔頂（~/.claude/CLAUDE.md §5）：docstring 之後，第一個非 import 敘述之前
assert_eq "$(python3 -I -c '
import ast, sys
body = ast.parse(open(sys.argv[1], encoding="utf-8").read()).body
if isinstance(body[0], ast.Expr): body = body[1:]
kinds = [isinstance(n, (ast.Import, ast.ImportFrom)) for n in body]
print(kinds.count(True) == kinds[:kinds.index(False)].count(True))' "$OPSX_ROOT/bin/lib/gaterule.py")" True "gaterule.py 的 import 要在檔頂"
echo ok
