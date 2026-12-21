#!/usr/bin/env bash
# 一個 gate 留給人、停 pane 或交協調者判斷的純函式：規則由上往下取第一個符合的，不看 repo，有建議的決定題回 coordinator judge（交協調者判斷）。
# 驗收：specs/gate-rule/spec.md（代不代答由一個純函式判斷）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

decide() { # <waiting 的 JSON，缺的欄位補成決定題的空值> → decide 的結果
  OPSX_W="$1" OPSX_LIB="$OPSX_ROOT/bin/lib" python3 -I -c '
import json, os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import gaterule
w = {"gate_id": "g1", "type": "等待決定", "action": None, "question": "", "recommended": None, "options": [], "waits_on": None, "mode": None}
w.update(json.loads(os.environ["OPSX_W"]))
print(gaterule.decide(w))'
}

# 結果不依 repo 而不同：decide 只收 waiting 一個參數，沒有 repo 可看
assert_eq "$(OPSX_LIB="$OPSX_ROOT/bin/lib" python3 -I -c '
import inspect, os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import gaterule
print(list(inspect.signature(gaterule.decide).parameters), hasattr(gaterule, "ANSWER_REPO"))')" "['w'] False" "decide 不收 repo、沒有 ANSWER_REPO"

assert_eq "$(decide '{"gate_id": "drive-apply-3", "recommended": "用 A"}')" "('human', 'stuck')" "卡住的 gate"
assert_eq "$(decide '{"gate_id": "卡在接 /review #2", "recommended": "用 A"}')" "('human', 'stuck')" "Stop hook 卡住的 gate"
# 協調者補的 drive 起不來、交接的子卡找不到時開的 gate 交人（D35、D36）
assert_eq "$(decide '{"gate_id": "drive-down-20261129180000", "recommended": "用 A"}')" "('human', 'stuck')" "drive 起不來的 gate"
assert_eq "$(decide '{"gate_id": "handed-missing", "recommended": "用 A"}')" "('human', 'stuck')" "交接子卡找不到的 gate"
assert_eq "$(decide '{"gate_id": "handed-missing-20261129193000", "recommended": "用 A"}')" "('human', 'stuck')" "答過後另開的交接子卡找不到 gate"
assert_eq "$(decide '{"needs": "run", "recommended": "用 A"}')" "('human', 'run')" "needs run"
# 協調者代跑的題（Scenario Outline，正例）：by 排在 type、合併字與 hands 判斷前
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "recommended": "chmod +x hooks/reload.sh"}')" "('coordinator', 'run')" "代跑：決定題"
assert_eq "$(decide '{"type": "等待授權", "action": "push", "needs": "run", "by": "coordinator", "recommended": "cd /x/wt && git push gitlab feat/a/mikaela-lin"}')" "('coordinator', 'run')" "代跑：授權題"
assert_eq "$(decide '{"type": "等待授權", "action": "push", "needs": "run", "by": "coordinator", "recommended": "push 前先 fetch 一次"}')" "('coordinator', 'run')" "代跑：授權題，by 排在授權判斷前"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "recommended": "你在終端機跑 opsx stop x"}')" "('coordinator', 'run')" "代跑：建議含要人動手的字"
# 只有 by 沒有 needs run 不算代跑，照一般決定題答；卡住的 gate 標了 by 仍留給人（反例）
assert_eq "$(decide '{"by": "coordinator", "recommended": "用 A"}')" "('coordinator', 'judge')" "只有 by"
assert_eq "$(decide '{"gate_id": "drive-apply-3", "needs": "run", "by": "coordinator", "recommended": "用 A"}')" "('human', 'stuck')" "卡住的 gate 標了 by"
# 合併類、等別張卡、type 不明、split 標了 by 仍照原規則（design D7、D8）
assert_eq "$(decide '{"type": "等待授權", "action": "mr-merge", "needs": "run", "by": "coordinator", "recommended": "glab mr merge 12"}')" "('human', 'run')" "合併 action 標了 by"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "question": "要 Merge 嗎", "recommended": "glab mr merge 12"}')" "('human', 'run')" "題目含合併字標了 by"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "question": "CI 綠了，收尾", "recommended": "glab mr merge 42"}')" "('human', 'run')" "建議含合併字標了 by（design D14）"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "waits_on": "other-card", "recommended": "chmod +x x.sh"}')" "('human', 'run')" "waits-on 標了 by"
assert_eq "$(decide '{"type": "type 不明", "needs": "run", "by": "coordinator", "recommended": "chmod +x x.sh"}')" "('human', 'run')" "type 不明標了 by"
assert_eq "$(decide '{"gate_id": "split", "needs": "run", "by": "coordinator", "recommended": "chmod +x x.sh"}')" "('human', 'run')" "split 標了 by"
assert_eq "$(decide '{"type": "等待授權", "action": "deploy", "question": "要部署嗎"}')" "('human', 'approval')" "清單外的 action：授權題排在 level3 前"
assert_eq "$(decide '{"type": "等待授權", "action": null, "question": "要做嗎"}')" "('human', 'approval')" "沒寫 action"
# 授權題只在 MR 合併時是 merge-grant（Scenario Outline，正例＋反例）
assert_eq "$(decide '{"type": "等待授權", "action": "mr-merge", "question": "要合併嗎"}')" "('human', 'merge-grant')" "授權：mr-merge"
assert_eq "$(decide '{"type": "等待授權", "action": "merge", "question": "可以合了嗎"}')" "('human', 'merge-grant')" "授權：hook 第三級的 action 名 merge"
assert_eq "$(decide '{"type": "等待授權", "action": "external", "question": "要合併這個 MR 嗎"}')" "('human', 'merge-grant')" "授權：雙訊號"
assert_eq "$(decide '{"type": "等待授權", "action": "external", "question": "glab api PUT merge_requests/12/merge"}')" "('human', 'merge-grant')" "授權：forge API 路徑的 merge_requests"
assert_eq "$(decide '{"type": "等待授權", "action": "Merge", "question": "可以合了嗎"}')" "('human', 'merge-grant')" "授權：action merge 不分大小寫"
assert_eq "$(decide '{"type": "等待授權", "action": "external", "question": "打 Merge API"}')" "('human', 'merge-grant')" "授權：forge 的 merge API，不分大小寫"
assert_eq "$(decide '{"type": "等待授權", "action": "push", "question": "要 push 嗎"}')" "('human', 'approval')" "授權：push"
assert_eq "$(decide '{"type": "等待授權", "action": "edit", "question": "要不要合併兩個設定檔"}')" "('human', 'approval')" "授權：講的不是 MR 合併"
assert_eq "$(decide '{"type": "終端機等待輸入", "question": "y/n?"}')" "('human', 'terminal')" "終端機等待輸入"
assert_eq "$(decide '{"type": "type 不明", "recommended": "用 A"}')" "('human', 'type')" "type 不明"
assert_eq "$(decide '{"waits_on": "card-x", "recommended": "等 card-x 合併後繼續"}')" "('park', 'card-x')" "waits-on 排在合併類之前"
assert_eq "$(decide '{"options": ["先合併 MR 再說"]}')" "('human', 'merge')" "沒建議時看第一個選項講不講 MR 合併"
assert_eq "$(decide '{"question": "選哪個"}')" "('human', 'no-pick')" "沒選項沒建議"
assert_eq "$(decide '{"question": "選哪個", "recommended": "你在 sandbox 外跑"}')" "('human', 'hands')" "建議要人動手"
assert_eq "$(decide '{"question": "這只有你能做", "recommended": "用 A"}')" "('human', 'hands')" "題目說只有你能做"
# 以前其他 repo 留給人的一般決定題，現在交協調者判斷
assert_eq "$(decide '{"question": "要不要上真機驗", "recommended": "用 A"}')" "('coordinator', 'judge')" "真機題"
assert_eq "$(decide '{"question": "可以 push 嗎", "recommended": "用 A"}')" "('coordinator', 'judge')" "授權字題"
# 所有 repo 的決定題交協調者判斷（Scenario Outline，正例）：每列一個斷言，repo 欄不進 decide
assert_eq "$(decide '{"gate_id": "g1", "question": "範圍要不要收窄？", "recommended": "A。收窄"}')" "('coordinator', 'judge')" "opsx-workflow g1"
assert_eq "$(decide '{"gate_id": "split", "recommended": "照這個拆法", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('coordinator', 'judge')" "opsx-workflow split"
assert_eq "$(decide '{"gate_id": "g1", "question": "範圍要不要收窄？", "recommended": "A。收窄"}')" "('coordinator', 'judge')" "other-repo g1"
assert_eq "$(decide '{"gate_id": "split", "recommended": "照這個拆法", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('coordinator', 'judge')" "other-repo split"
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "recommended": "1A 2A", "options": ["1A 2A", "1B 2B"]}')" "('coordinator', 'judge')" "other-repo 邏輯表 ⚠"
assert_eq "$(decide '{"gate_id": "0303-prompt", "question": "0303 刪 skills 時改過的 prompt 要不要留", "recommended": "照現在"}')" "('coordinator', 'judge')" "other-repo-b 0303-prompt"
assert_eq "$(decide '{"gate_id": "g1", "recommended": "用 A"}')" "('coordinator', 'judge')" "邊界：opsx-workflow-fork 不看 repo 名"
assert_eq "$(decide '{"gate_id": "g2", "recommended": "等 CI 綠再重跑 review"}')" "('coordinator', 'judge')" "邊界：單獨的 CI 不算改 CI"
assert_eq "$(decide '{"gate_id": "split", "recommended": "一張主 change", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('coordinator', 'judge')" "一張主 change 的 split gate 交協調者判斷"
# 留給人的題在每個 repo 都一樣（Scenario Outline，反例）：other-repo 與 opsx-workflow 各列
assert_eq "$(decide '{"gate_id": "drive-apply-3", "recommended": "用 A"}')" "('human', 'stuck')" "other-repo drive-apply-3"
assert_eq "$(decide '{"gate_id": "stale-wait-20261120101500", "recommended": "用 A"}')" "('human', 'stuck')" "other-repo stale-wait"
assert_eq "$(decide '{"question": "選哪個", "options": ["B", "C"]}')" "('human', 'no-rec')" "other-repo 選項 B、C 沒有建議（no-pick 一類，理由代碼帶出有選項）"
assert_eq "$(decide '{"needs": "run", "recommended": "用 A"}')" "('human', 'run')" "other-repo needs run"
assert_eq "$(decide '{"type": "等待授權", "action": "push", "recommended": "准"}')" "('human', 'approval')" "other-repo 授權 push 建議准"
assert_eq "$(decide '{"type": "等待授權", "action": "mr-merge"}')" "('human', 'merge-grant')" "other-repo 授權 mr-merge"
assert_eq "$(decide '{"type": "type 不明", "recommended": "用 A"}')" "('human', 'type')" "other-repo type 不明"
assert_eq "$(decide '{"waits_on": "card-x"}')" "('park', 'card-x')" "other-repo waits_on"
assert_eq "$(decide '{"recommended": "重試 glab mr merge 12"}')" "('human', 'merge')" "other-repo 重試 glab mr merge"
assert_eq "$(decide '{}')" "('human', 'no-pick')" "other-repo 沒有建議也沒有選項"
assert_eq "$(decide '{"recommended": "你在 sandbox 外跑"}')" "('human', 'hands')" "other-repo 你在 sandbox 外跑"
assert_eq "$(decide '{"question": "選哪個", "options": ["B", "C"]}')" "('human', 'no-rec')" "opsx-workflow 選項 B、C 沒有建議"
assert_eq "$(decide '{"type": "等待授權", "action": "push", "recommended": "准"}')" "('human', 'approval')" "opsx-workflow 授權 push 建議准"
# 互動模式的 decision 交人（Scenario Outline，正例＋反例）：代答範圍跟卡的派工模式走，不看 repo（board-column-owners D7）
assert_eq "$(decide '{"gate_id": "q1", "mode": "interactive", "recommended": "用 A"}')" "('human', 'interactive')" "interactive q1 交人"
assert_eq "$(decide '{"gate_id": "q1", "mode": "autopilot", "recommended": "用 A"}')" "('coordinator', 'judge')" "autopilot q1 交協調者判斷"
assert_eq "$(decide '{"gate_id": "q1", "mode": null, "recommended": "用 A"}')" "('coordinator', 'judge')" "沒派出的卡 q1 交協調者判斷"
assert_eq "$(decide '{"gate_id": "split", "mode": "interactive", "recommended": "照這個拆法", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('coordinator', 'judge')" "interactive 單主 change 的 split 例外"
assert_eq "$(decide '{"gate_id": "split", "mode": "interactive", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('human', 'no-rec')" "interactive 兩個主 change 的 split 沒有建議"
assert_eq "$(decide '{"gate_id": "q1", "mode": "autopilot", "recommended": "重試 glab mr merge 12"}')" "('human', 'merge')" "autopilot 合併仍交人"
assert_eq "$(decide '{"gate_id": "q1", "mode": "interactive", "recommended": "重試 glab mr merge 12"}')" "('human', 'merge')" "interactive 合併照原理由"
assert_eq "$(decide '{"gate_id": "q1", "mode": "interactive", "options": ["B", "C"]}')" "('human', 'no-rec')" "interactive 沒建議照原理由"
# 協調者轉給使用者的題（gate 帶 by: user）不再是判斷題，留給人（design D35）；by: coordinator 的決定題照舊交判斷
assert_eq "$(decide '{"gate_id": "q1", "mode": "autopilot", "recommended": "用 A", "by": "user"}')" "('human', 'forwarded')" "協調者轉出的題留給人"
assert_eq "$(decide '{"gate_id": "q1", "mode": null, "recommended": "用 A", "by": "user"}')" "('human', 'forwarded')" "沒派出的卡、協調者轉出的題留給人"
assert_eq "$(decide '{"gate_id": "q1", "mode": "autopilot", "recommended": "用 A", "by": "coordinator"}')" "('coordinator', 'judge')" "by: coordinator 但沒有 needs: run 的決定題照舊交判斷"
# 沒給 mode 時不猜（反例）：缺 mode 鍵報錯，訊息帶欄位名
NOMODE="$(OPSX_LIB="$OPSX_ROOT/bin/lib" python3 -I -c '
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import gaterule
try:
    gaterule.decide({"gate_id": "q1", "type": "等待決定", "action": None, "question": "", "recommended": "用 A", "options": [], "waits_on": None})
except KeyError as e:
    print("KeyError", e)' 2>&1)"
case "$NOMODE" in "KeyError"*mode*) ;; *) fail "缺 mode 要 KeyError 並帶欄位名 mode：$NOMODE" ;; esac
# 有第二張主 change 的 split gate 不寫建議、選項不標 Recommended（explore 拆卡段，me-20261122-1148 D9），協調者不代答
assert_eq "$(decide '{"gate_id": "split", "options": ["照這個拆法", "改拆法", "不拆"]}')" "('human', 'no-rec')" "兩張主 change 的 split gate 交人"
# 要人動手看片語（Scenario Outline，正例）：建議取自真實 gate
hands() { assert_eq "$(decide "{\"question\": \"下一步？\", \"recommended\": \"$1\"}")" "('human', 'hands')" "要人動手片語：$1"; }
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
hands "你在看板派一個 claude pane 重產"
# 單字「你」「錄」不算要人動手（Scenario Outline，反例）
not_hands() { assert_eq "$(decide "{\"question\": \"選哪個？\", \"recommended\": \"$1\"}")" "('coordinator', 'judge')" "單字你錄不算：$1"; }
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
# 要人動手的字只比建議：沒有建議時第一個選項不是建議（D4）
assert_eq "$(decide '{"question": "怎麼拆", "options": ["你自己拆", "照 A 拆"]}')" "('human', 'no-rec')" "沒建議、第一個選項含你，不算要你動手"
# 第三級、花錢、對外的決定題留給人（Scenario Outline，反例）
assert_eq "$(decide '{"question": "下一步？", "recommended": "部署到 host-a"}')" "('human', 'level3')" "level3：部署"
assert_eq "$(decide '{"question": "下一步？", "recommended": "查看 host-a"}')" "('coordinator', 'judge')" "level3：測資的主機名本身不觸發，部署才是觸發字"
assert_eq "$(decide '{"question": "要不要現在 deploy？", "recommended": "deploy monitoring"}')" "('human', 'level3')" "level3：deploy"
assert_eq "$(decide '{"question": "分支怎麼處理？", "recommended": "force-push 覆蓋"}')" "('human', 'level3')" "level3：force-push"
assert_eq "$(decide '{"question": "舊資料怎麼辦？", "recommended": "drop table legacy_faq"}')" "('human', 'level3')" "level3：drop table"
assert_eq "$(decide '{"question": "lint 怎麼過？", "recommended": "改 .gitlab-ci.yml 跳過 lint"}')" "('human', 'level3')" "level3：.gitlab-ci"
assert_eq "$(decide '{"question": "要不要改 CI 設定？", "recommended": "照建議改"}')" "('human', 'level3')" "level3：改 CI 設定"
assert_eq "$(decide '{"question": "key 放哪？", "recommended": "寫進 sops 加密檔"}')" "('human', 'level3')" "level3：sops"
assert_eq "$(decide '{"question": "要不要加 .env 變數？", "recommended": "加 FOO_URL 到 .env.gcp-dev"}')" "('human', 'level3')" "level3：.env"
assert_eq "$(decide '{"question": "要不要升級方案？", "recommended": "付費升級"}')" "('human', 'level3')" "level3：付費"
assert_eq "$(decide '{"question": "要不要通知客戶？", "recommended": "發信對客戶說明"}')" "('human', 'level3')" "level3：發信對客戶"
assert_eq "$(decide '{"question": "要不要在 issue 留言？", "recommended": "issue comment 附連結"}')" "('human', 'level3')" "level3：issue comment"
assert_eq "$(decide '{"question": "下一步？", "recommended": "Deploy to prod"}')" "('human', 'level3')" "level3 邊界：大小寫不分"
assert_eq "$(decide '{"question": "要放 Secret 嗎", "recommended": "放"}')" "('human', 'level3')" "level3 邊界：字詞在題目裡也算"
assert_eq "$(decide '{"question": "下一步？", "recommended": "改 CI 跳過這步"}')" "('human', 'level3')" "level3 邊界：opsx-workflow 一樣交人"
# 改 CI 的英文說法
assert_eq "$(decide '{"question": "fix the CI pipeline cache?", "recommended": "update ci.yml to cache pnpm"}')" "('human', 'level3')" "level3：update ci.yml、CI pipeline"
assert_eq "$(decide '{"question": "lint 太慢？", "recommended": "update ci.yml to cache pnpm"}')" "('human', 'level3')" "level3：ci.yml"
assert_eq "$(decide '{"question": "cache 怎麼辦？", "recommended": "edit the CI config"}')" "('human', 'level3')" "level3：CI config"
assert_eq "$(decide '{"question": "lint 太慢？", "recommended": "change CI to skip lint"}')" "('human', 'level3')" "level3：change CI"
assert_eq "$(decide '{"question": "下一步？", "recommended": "fix the CI"}')" "('human', 'level3')" "level3：fix the CI"
assert_eq "$(decide '{"question": "下一步？", "recommended": "wait for CI green"}')" "('coordinator', 'judge')" "level3 邊界：等 CI 綠不是改 CI"
assert_eq "$(decide '{"question": "下一步？", "recommended": "update the circuit breaker"}')" "('coordinator', 'judge')" "level3 邊界：update circuit 不是改 CI"
# 刪資料、強推與打 tag 的說法也是第三級
assert_eq "$(decide '{"question": "舊欄位怎麼處理？", "recommended": "寫 migration ALTER TABLE faq DROP COLUMN legacy"}')" "('human', 'level3')" "level3：drop column"
assert_eq "$(decide '{"question": "測試庫怎麼清？", "recommended": "drop database test_db"}')" "('human', 'level3')" "level3：drop database"
assert_eq "$(decide '{"question": "舊 schema？", "recommended": "DROP SCHEMA legacy CASCADE"}')" "('human', 'level3')" "level3：drop schema"
assert_eq "$(decide '{"question": "髒資料？", "recommended": "DELETE FROM faq WHERE id > 10"}')" "('human', 'level3')" "level3：delete from"
assert_eq "$(decide '{"question": "build 目錄？", "recommended": "rm -rf dist 再重 build"}')" "('human', 'level3')" "level3：rm -rf"
assert_eq "$(decide '{"question": "工作區亂了？", "recommended": "git reset --hard origin/main"}')" "('human', 'level3')" "level3：reset --hard"
assert_eq "$(decide '{"question": "legacy 欄位？", "recommended": "刪欄位"}')" "('human', 'level3')" "level3：刪欄位"
assert_eq "$(decide '{"question": "舊表？", "recommended": "刪除表 faq_old"}')" "('human', 'level3')" "level3：刪除表"
assert_eq "$(decide '{"question": "舊分支？", "recommended": "刪分支 feat/x"}')" "('human', 'level3')" "level3：刪分支"
assert_eq "$(decide '{"question": "要發版嗎？", "recommended": "git tag v1.2.0"}')" "('human', 'level3')" "level3：git tag"
assert_eq "$(decide '{"question": "要發版嗎？", "recommended": "打 tag 觸發 CD"}')" "('human', 'level3')" "level3：打 tag"
assert_eq "$(decide '{"question": "tag 推上去？", "recommended": "git push --tags"}')" "('human', 'level3')" "level3：push --tags"
assert_eq "$(decide '{"question": "要不要直接改 prod 的設定？", "recommended": "改"}')" "('human', 'level3')" "level3：prod"
assert_eq "$(decide '{"question": "下一步？", "recommended": "推到prod"}')" "('human', 'level3')" "level3 邊界：prod 前面接中文"
assert_eq "$(decide '{"question": "product 欄位要不要改名？", "recommended": "改成 product_name"}')" "('coordinator', 'judge')" "level3 邊界：product 不是 prod"
# D10：建議是「選 X」時，被選的那個選項全文也比對 level3；沒被選的選項不算
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "選 A", "options": ["A 直接部署到 host-a", "B 先在 staging 試"]}')" "('human', 'level3')" "D10：被選的選項寫部署"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "選A", "options": ["A. 直接部署到 host-a", "B. 先在 staging 試"]}')" "('human', 'level3')" "D10 邊界：選A 沒空格、選項用 A. 開頭"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "選 A", "options": ["A 改成兩欄", "B 部署到 host-a"]}')" "('coordinator', 'judge')" "D10：沒被選的選項寫部署不算"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "選 C", "options": ["A 部署", "B 不部署"]}')" "('coordinator', 'judge')" "D10 邊界：選的代號不在選項裡"
# D11：英文字詞有字界，不比中更長的英文字
assert_eq "$(decide '{"question": "secretary 欄位要不要拆？", "recommended": "拆"}')" "('coordinator', 'judge')" "D11：secretary 不是 secret"
assert_eq "$(decide '{"question": "設定怎麼讀？", "recommended": "用 process.env 讀"}')" "('coordinator', 'judge')" "D11：process.env 不是 .env 檔"
assert_eq "$(decide '{"question": "要不要動 circuit breaker 的閾值？", "recommended": "調到 5"}')" "('coordinator', 'judge')" "D11：動 circuit 不是動 CI"
assert_eq "$(decide '{"question": "改 city 欄位格式？", "recommended": "改"}')" "('coordinator', 'judge')" "D11：改 city 不是改 CI"
assert_eq "$(decide '{"question": "token 放哪？", "recommended": "放進 secrets"}')" "('human', 'level3')" "D11 邊界：secrets 複數仍交人"
assert_eq "$(decide '{"question": "要不要換 credentials？", "recommended": "換"}')" "('human', 'level3')" "D11 邊界：credentials 複數仍交人"
assert_eq "$(decide '{"question": "要不要把 migration 直接跑在 production？", "recommended": "直接跑"}')" "('human', 'level3')" "level3：production 算 prod"
assert_eq "$(decide '{"question": "productivity 指標要不要加？", "recommended": "加"}')" "('coordinator', 'judge')" "level3 邊界：productivity 不是 prod"
# D11 只要右字界：左邊接字母的 camelCase 與 redeploy 仍交人
assert_eq "$(decide '{"question": "clientSecret 要不要搬到設定檔？", "recommended": "搬"}')" "('human', 'level3')" "level3：clientSecret"
assert_eq "$(decide '{"question": "jwtSecret 換新的？", "recommended": "換"}')" "('human', 'level3')" "level3：jwtSecret"
assert_eq "$(decide '{"question": "redeploy?", "recommended": "redeploy"}')" "('human', 'level3')" "level3：redeploy"
assert_eq "$(decide '{"question": "awsCredentials 放哪？", "recommended": "放設定"}')" "('human', 'level3')" "level3：awsCredentials"
# D10：建議開頭的代號指向的選項也比對 level3
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "選 A（最快）", "options": ["A 直接部署到 host-a", "B 不動"]}')" "('human', 'level3')" "D10：選 A 後面接理由"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "選 b", "options": ["A 不動", "B 部署到 host-a"]}')" "('human', 'level3')" "D10：代號大小寫不分"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "A", "options": ["A 直接部署到 host-a", "B 不動"]}')" "('human', 'level3')" "D10：建議只寫代號"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "建議選 A", "options": ["A 直接部署到 host-a", "B 不動"]}')" "('human', 'level3')" "D10：建議選 A"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "A", "options": ["(A) 直接部署到 host-a", "(B) 不動"]}')" "('human', 'level3')" "D10：選項用 (A) 開頭"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "選 1。只會改行號", "options": ["1 直接部署", "2 不動"]}')" "('human', 'level3')" "D10：選 1。理由"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "A", "options": ["A 改成兩欄", "B 部署到 host-a"]}')" "('coordinator', 'judge')" "D10 邊界：選的是不碰部署的那個"
assert_eq "$(decide '{"question": "怎麼做？", "recommended": "Approve 這個做法", "options": ["A 部署", "B 不動"]}')" "('coordinator', 'judge')" "D10 邊界：建議開頭的英文字不是代號 A"
# 合併字與授權字同時出現是在問要不要合併，交人
assert_eq "$(decide '{"question": "要授權合併嗎？", "recommended": "允許"}')" "('human', 'merge')" "合併加授權：要授權合併嗎"
assert_eq "$(decide '{"question": "Ready to merge?", "recommended": "yes"}')" "('human', 'merge')" "合併加授權：Ready to merge"
assert_eq "$(decide '{"question": "下一步？", "recommended": "允許 merge"}')" "('human', 'merge')" "合併加授權：建議裡的允許 merge"
assert_eq "$(decide '{"question": "forge 拒絕合併（pipeline 紅），要怎麼做？", "recommended": "重跑 pipeline 後重試合併"}')" "('coordinator', 'judge')" "合併字沒有授權字交協調者判斷"
assert_eq "$(decide '{"question": "already 處理過的列要不要合併？", "recommended": "合併"}')" "('coordinator', 'judge')" "合併加授權邊界：already 不是 ready"
assert_eq "$(decide '{"question": "可以合併了嗎？", "recommended": "可以"}')" "('human', 'merge')" "合併加授權：可以合併了嗎"
assert_eq "$(decide '{"question": "同意合併嗎？", "recommended": "同意"}')" "('human', 'merge')" "合併加授權：同意合併嗎"
assert_eq "$(decide '{"question": "Should I merge now?", "recommended": "yes, merge"}')" "('human', 'merge')" "合併加授權：should merge now"
assert_eq "$(decide '{"question": "要不要合 !12？", "recommended": "合"}')" "('human', 'merge')" "MR 合併：合 !12"
assert_eq "$(decide '{"question": "要不要把兩個 helper 合併？", "recommended": "合併成一個"}')" "('coordinator', 'judge')" "合併加授權邊界：整理程式的合併交判斷"
# logic-map-failed 的「無 Agent 工具」gate 要人在看板動手
assert_eq "$(decide '{"gate_id": "logic-map-failed-1", "question": "產表失敗：無 Agent 工具", "recommended": "你在看板派一個 claude pane 重產", "options": ["你在看板派一個 claude pane 重產", "這張不要表，直接放行"]}')" "('human', 'hands')" "logic-map-failed 無 Agent 工具：要人動手"
# 邏輯表 ⚠ gate 的建議「1A 2A」：被選那一項的選項文字也比 level3（waiting.items 由 collect 從 `選項:` 底下取）
LMAP_ITEMS='["1 D3 欄位：A 直接 DROP COLUMN legacy (Recommended) | B 保留", "2 D5 文案：A 照舊 (Recommended) | B 部署新版"]'
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1A 2A", "items": '"$LMAP_ITEMS"'}')" "('human', 'level3')" "邏輯表項：選中的 1A 是 DROP COLUMN"
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1B 2A", "items": '"$LMAP_ITEMS"'}')" "('coordinator', 'judge')" "邏輯表項：選的都不碰第三級（2B 的部署沒被選）"
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1b 2a", "items": '"$LMAP_ITEMS"'}')" "('coordinator', 'judge')" "邏輯表項邊界：代號大小寫不分，1B 保留交判斷"
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1A 2A"}')" "('coordinator', 'judge')" "邏輯表項邊界：沒有 items 交協調者判斷"
# 選項文字自己帶冒號：只在第一個冒號切掉題號與標題
COLON_ITEMS='["1 D2：A 改設定：刪除分支 (Recommended) | B 保留"]'
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1A", "items": '"$COLON_ITEMS"'}')" "('human', 'level3')" "邏輯表項：選項文字帶冒號，選中的 1A 是刪除分支"
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1B", "items": '"$COLON_ITEMS"'}')" "('coordinator', 'judge')" "邏輯表項邊界：選項帶冒號時，選 1B 保留交判斷"
COLON_B_ITEMS='["1 D2 收尾：A 保留 (Recommended) | B 清理：刪除分支 feat/x"]'
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1B", "items": '"$COLON_B_ITEMS"'}')" "('human', 'level3')" "邏輯表項：後面的選項帶冒號，選中的 1B 是刪除分支"
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1A", "items": '"$COLON_B_ITEMS"'}')" "('coordinator', 'judge')" "邏輯表項邊界：後面的選項帶冒號，選 1A 保留交判斷"
PATH_ITEMS='["1 bin/lib/gaterule.py:30 收尾：A 刪除分支 feat/x (Recommended) | B 保留"]'
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1A", "items": '"$PATH_ITEMS"'}')" "('human', 'level3')" "邏輯表項：標題帶 path:line，選中的 1A 是刪除分支"
assert_eq "$(decide '{"gate_id": "logic-map-undecided-r1", "question": "各選一個", "recommended": "1B", "items": '"$PATH_ITEMS"'}')" "('coordinator', 'judge')" "邏輯表項邊界：標題帶 path:line，選 1B 保留交判斷"
# D14：同一張卡第 3 個 logic-map-failed gate 起交人
assert_eq "$(decide '{"gate_id": "logic-map-failed-2", "question": "產表失敗", "recommended": "重跑產表"}')" "('coordinator', 'judge')" "logic-map-failed-2 交協調者判斷"
assert_eq "$(decide '{"gate_id": "logic-map-failed-3", "question": "產表失敗", "recommended": "重跑產表"}')" "('human', 'stuck')" "logic-map-failed-3 交人"
assert_eq "$(decide '{"gate_id": "logic-map-failed-12", "question": "產表失敗", "recommended": "重跑產表"}')" "('human', 'stuck')" "logic-map-failed-12 交人"
# level3 排在 merge 之後、no-pick 之前；waits-on 仍先於它
assert_eq "$(decide '{"question": "deploy 前先合併 MR？", "recommended": "先合併 MR"}')" "('human', 'merge')" "merge 先於 level3"
assert_eq "$(decide '{"question": "要不要 deploy？"}')" "('human', 'level3')" "level3 先於 no-pick"
assert_eq "$(decide '{"waits_on": "card-x", "recommended": "card-x 進 main 後再部署"}')" "('park', 'card-x')" "waits-on 先於 level3"
# MR 合併的決定題留給人（Scenario Outline，正例）
assert_eq "$(decide '{"question": "CI 綠了，下一步？", "recommended": "重試 glab mr merge 12"}')" "('human', 'merge')" "MR 合併：glab 指令"
assert_eq "$(decide '{"question": "要不要先合併 MR？", "recommended": "先合併 MR 再說"}')" "('human', 'merge')" "MR 合併：合併 MR"
assert_eq "$(decide '{"question": "下一步？", "recommended": "合進 main"}')" "('human', 'merge')" "MR 合併：合進 main"
assert_eq "$(decide '{"question": "下一步？", "recommended": "去板上按合併"}')" "('human', 'merge')" "MR 合併：按合併"
assert_eq "$(decide '{"question": "下一步？", "recommended": "Merge PR !12"}')" "('human', 'merge')" "MR 合併邊界：大小寫與 !號碼"
assert_eq "$(decide '{"question": "下一步？", "recommended": "gh pr merge 7 --squash"}')" "('human', 'merge')" "MR 合併邊界：gh 指令"
assert_eq "$(decide '{"question": "下一步？", "recommended": "merge into main"}')" "('human', 'merge')" "MR 合併邊界：英文寫法"
assert_eq "$(decide '{"question": "要合併這個 MR 嗎？", "recommended": "合併"}')" "('human', 'merge')" "雙訊號：合併字與 MR 中間隔字"
assert_eq "$(decide '{"question": "下一步？", "recommended": "合併到 main"}')" "('human', 'merge')" "雙訊號：合併到 main"
assert_eq "$(decide '{"question": "PR #12 要 merge 嗎", "recommended": "要"}')" "('human', 'merge')" "雙訊號：#號碼"
assert_eq "$(decide '{"question": "下一步？", "recommended": "merge the MR"}')" "('human', 'merge')" "雙訊號：merge the MR"
assert_eq "$(decide '{"question": "下一步？", "recommended": "merge pull request 12"}')" "('human', 'merge')" "雙訊號：pull request"
assert_eq "$(decide '{"question": "下一步？", "recommended": "merge into master"}')" "('human', 'merge')" "雙訊號：master"
assert_eq "$(decide '{"question": "下一步？", "recommended": "merge the PRs"}')" "('human', 'merge')" "雙訊號：複數 PRs"
# 不是 MR 合併的合併字不擋（Scenario Outline，反例）
assert_eq "$(decide '{"question": "要不要把兩個 helper 合併？", "recommended": "合併成一個 helper"}')" "('coordinator', 'judge')" "程式碼合併交協調者判斷"
assert_eq "$(decide '{"question": "照這個拆法建殼？", "recommended": "相近的主題合併到同一個 session"}')" "('coordinator', 'judge')" "session 分組交協調者判斷"
assert_eq "$(decide '{"question": "下一步？", "recommended": "重試 merge"}')" "('coordinator', 'judge')" "沒有 MR 語境的 merge 交協調者判斷"
assert_eq "$(decide '{"question": "兩張卡要不要合併？", "recommended": "合併卡片"}')" "('coordinator', 'judge')" "卡片合併交協調者判斷"
assert_eq "$(decide '{"question": "衝突怎麼處理？", "recommended": "git merge origin/main 再解衝突"}')" "('coordinator', 'judge')" "分支合併交協調者判斷"
# 把 main 併進本分支的決定題交協調者判斷（gaterule-merge-main-not-mr，Scenario Outline，正例）
assert_eq "$(decide '{"question": "gitlab/main 又前進到 e9f951186a，本分支再併會有 17 個檔衝突，其中 main 自己新加了同號的 0434、0435 migration。要在本卡解嗎？我已 `git merge --abort`，工作樹乾淨，沒有推。", "recommended": "1。理由：與上一輪相同（同一張卡範圍內的合併衝突）；撞號必須在進 main 前解，晚了帳本會漂移"}')" "('coordinator', 'judge')" "併 main：r3-merge-main-round3 原題"
assert_eq "$(decide '{"question": "衝突怎麼處理？", "recommended": "git merge upstream/master 再解衝突"}')" "('coordinator', 'judge')" "併 main：upstream/master"
assert_eq "$(decide '{"question": "下一步？", "recommended": "把 main 合併進分支後重跑"}')" "('coordinator', 'judge')" "併 main：把 main 合併進"
assert_eq "$(decide '{"question": "MR !2917 落後 main，要 merge gitlab/main 再解衝突嗎", "recommended": "要，git merge gitlab/main"}')" "('coordinator', 'judge')" "併 main 邊界：有 MR 錨點但合併字只在同步片段"
assert_eq "$(decide '{"question": "main 衝突解完了，下一步？", "recommended": "git merge --continue"}')" "('coordinator', 'judge')" "併 main 邊界：--continue 配 main 錨點"
assert_eq "$(decide '{"question": "Merge conflicts on main, resolve here?", "recommended": "yes"}')" "('coordinator', 'judge')" "併 main 邊界：英文、大小寫不分"
assert_eq "$(decide '{"question": "下一步？", "recommended": "git merge --no-ff gitlab/main"}')" "('coordinator', 'judge')" "併 main 邊界：帶旗標"
# 剝掉同步片段後仍在講 MR 合併的題照舊交人（Scenario Outline，反例）
assert_eq "$(decide '{"question": "解完衝突後要合併 MR 嗎", "recommended": "合併 MR"}')" "('human', 'merge')" "剝完仍是 MR 合併：合併 MR"
assert_eq "$(decide '{"question": "main 綠了，merge 嗎", "recommended": "merge"}')" "('human', 'merge')" "剝完仍是 MR 合併：單獨 main 仍是錨點"
assert_eq "$(decide '{"question": "合併衝突解完了，可以合併了嗎？", "recommended": "可以"}')" "('human', 'merge')" "剝完仍是 MR 合併邊界：合併字加授權字"
assert_eq "$(decide '{"question": "merge conflict 解完，Ready to merge?", "recommended": "yes"}')" "('human', 'merge')" "剝完仍是 MR 合併邊界：Ready to merge"
assert_eq "$(decide '{"question": "解完衝突要 merge 嗎（PR !12）", "recommended": "要"}')" "('human', 'merge')" "剝完仍是 MR 合併邊界：merge 嗎配 !12"
assert_eq "$(decide '{"question": "下一步？", "recommended": "解完合併衝突後合進 main"}')" "('human', 'merge')" "剝完仍是 MR 合併邊界：合進 main 比整段"
assert_eq "$(decide '{"question": "合併衝突解完了，這支 MR 要進 main 嗎？", "recommended": "進 main"}')" "('human', 'merge')" "剝完仍是 MR 合併邊界：MR 要進 main"
assert_eq "$(decide '{"question": "合併衝突解完了，直接 push 到 main 嗎？", "recommended": "git push origin HEAD:main"}')" "('human', 'merge')" "剝完仍是 MR 合併邊界：push 到 main"
assert_eq "$(decide '{"question": "合併衝突解完了，下一步？", "recommended": "git push origin main"}')" "('human', 'merge')" "剝完仍是 MR 合併邊界：push origin main"
assert_eq "$(decide '{"question": "合併衝突解完了，要推上 main 嗎？", "recommended": "要"}')" "('human', 'merge')" "剝完仍是 MR 合併邊界：推上 main"
# 進 main 前、推自己的分支不是合併
assert_eq "$(decide '{"question": "MR 進 main 前要先解合併衝突嗎？", "recommended": "要"}')" "('coordinator', 'judge')" "MR 進 main 前不是問合併"
assert_eq "$(decide '{"question": "合併衝突解完了，下一步？", "recommended": "git push origin main-fix"}')" "('coordinator', 'judge')" "push 到別的分支不是合併"
# 光寫的 merge main／merge master 不剝：常是「把 MR 合進 main」
assert_eq "$(decide '{"question": "push 前要先 merge main 嗎", "recommended": "要"}')" "('human', 'merge')" "光寫 merge main 不剝：push 前 merge main"
assert_eq "$(decide '{"question": "MR !2917 CI 綠了，下一步？", "recommended": "merge main"}')" "('human', 'merge')" "光寫 merge main 不剝：MR 綠了"
assert_eq "$(decide '{"question": "PR 綠了，下一步？", "recommended": "merge master"}')" "('human', 'merge')" "光寫 merge master 不剝"
assert_eq "$(decide '{"question": "OK to merge main?", "recommended": "yes"}')" "('human', 'merge')" "光寫 merge main 不剝：英文"
assert_eq "$(decide '{"question": "下一步？", "recommended": "merge main-fix MR !5"}')" "('human', 'merge')" "光寫 merge main-fix 不剝"
# 授權題問 merge main 是一般授權（正例）；代跑題含 merge main 仍交人（反例）
assert_eq "$(decide '{"type": "等待授權", "action": "push", "question": "push 前要先 merge gitlab/main 嗎"}')" "('human', 'approval')" "授權題問 merge main 是一般授權"
assert_eq "$(decide '{"needs": "run", "by": "coordinator", "recommended": "git merge origin/main"}')" "('human', 'run')" "代跑題含 merge main 仍交人"
# 併 main 解衝突的題交協調者：合併字＋授權字也先剝掉把 main 併進分支的片段（Scenario Outline，正例＋反例）
assert_eq "$(decide '{"question": "把 gitlab/main 合併進分支解衝突可以嗎", "recommended": "要"}')" "('coordinator', 'judge')" "併 main 授權：把 gitlab/main 合併進分支"
assert_eq "$(decide '{"question": "git merge origin/main 有衝突，可以合併嗎", "recommended": "要"}')" "('human', 'merge')" "併 main 授權邊界：git merge origin/main 有衝突，剝完仍是可以合併嗎"
assert_eq "$(decide '{"question": "MR !12 可以合併嗎", "recommended": "要"}')" "('human', 'merge')" "併 main 授權反例：MR !12 可以合併嗎"
assert_eq "$(decide '{"question": "把 main 併進分支後，可以合併 MR 嗎", "recommended": "要"}')" "('human', 'merge')" "併 main 授權邊界：剝掉同步片段後仍在問合併 MR"
assert_eq "$(decide '{"question": "merge gitlab/main 之後 Ready to merge?", "recommended": "yes"}')" "('human', 'merge')" "併 main 授權邊界：剝完仍是 Ready to merge"
# 只講衝突、沒有把 main 併進分支的片段：剩下的合併字＋授權字仍交人
assert_eq "$(decide '{"question": "合併衝突解完，可以合併嗎", "recommended": "要"}')" "('human', 'merge')" "併 main 授權反例：只有合併衝突不算同步片段"
# 併 main 解衝突的題剝掉「合併衝突」後只剩授權字，不是在問合併（design D7，R3.1）
assert_eq "$(decide '{"question": "把 gitlab/main 合併進分支，有合併衝突，可以直接解嗎", "recommended": "解"}')" "('coordinator', 'judge')" "併 main 解衝突：剝完沒有合併字"
assert_eq "$(decide '{"question": "git merge origin/main 後有 merge conflict，可以我來解嗎", "recommended": "解"}')" "('coordinator', 'judge')" "併 main 解 merge conflict：剝完沒有合併字"
# 沒有授權字的同步題不受影響（反例）
assert_eq "$(decide '{"question": "git merge origin/main 衝突在 a.py", "recommended": "要"}')" "('coordinator', 'judge')" "併 main 沒授權字：衝突在 a.py"
# 要人動手只看建議與題目，沒建議時選項裡的字不算（Scenario Outline，正例＋反例）；結果不依 repo 而不同
assert_eq "$(decide '{"question": "要不要寫 log", "options": ["加記錄", "不加"]}')" "('human', 'no-rec')" "選項含「錄」不算要人動手"
assert_eq "$(decide '{"question": "選哪個", "options": ["照你說的", "B"]}')" "('human', 'no-rec')" "選項含「你」不算要人動手"
assert_eq "$(decide '{"question": "這段怎麼驗", "recommended": "你在 sandbox 外跑", "options": ["你在 sandbox 外跑", "略過"]}')" "('human', 'hands')" "建議含「你」要人動手"
assert_eq "$(decide '{"question": "選哪個", "recommended": "先錄一段畫面", "options": ["先錄一段畫面", "略過"]}')" "('coordinator', 'judge')" "建議含單字「錄」不算要人動手"
assert_eq "$(decide '{"question": "這只有你能做", "options": ["A", "B"]}')" "('human', 'hands')" "邊界：題目端命中，沒建議也算"
assert_eq "$(decide '{"question": "選哪個", "options": ["先合併 MR 再說"]}')" "('human', 'merge')" "邊界：合併檢查沒建議時仍看第一個選項"
assert_eq "$(decide '{"question": "選哪個", "recommended": "用 A", "options": ["照你說的", "用 A"]}')" "('coordinator', 'judge')" "邊界：有建議時不看選項"
# 拆卡的派卡題、代跑的第三級與被選選項（gaterule-merge-heading，Scenario Outline，正例＋反例）
assert_eq "$(decide '{"gate_id": "dispatch-x", "recommended": "從看板派 x", "options": ["從看板派 x (Recommended)", "先不派"]}')" "('human', 'dispatch')" "dispatch-x 交人"
assert_eq "$(decide '{"gate_id": "dispatch-y", "options": ["從看板派 y", "先不派"]}')" "('human', 'dispatch')" "dispatch-y 沒有建議也是 dispatch"
assert_eq "$(decide '{"gate_id": "redispatch-note", "recommended": "照 A", "options": ["A 改說明", "B 不改"]}')" "('coordinator', 'judge')" "名字只是含 dispatch 不算派卡題"
assert_eq "$(decide '{"gate_id": "push-1", "needs": "run", "by": "coordinator", "question": "推 feat/x", "recommended": "git push gitlab feat/x"}')" "('coordinator', 'run')" "push-1 代跑"
assert_eq "$(decide '{"gate_id": "push-2", "needs": "run", "by": "coordinator", "recommended": "git push --force gitlab feat/x"}')" "('human', 'level3')" "push-2 強推交人"
assert_eq "$(decide '{"gate_id": "push-3", "needs": "run", "by": "coordinator", "recommended": "先 force push 到 gitlab"}')" "('human', 'level3')" "push-3 中間空白的 force push"
assert_eq "$(decide '{"gate_id": "q1", "recommended": "照 B", "options": ["A 部署到 prod", "B 改 README"]}')" "('coordinator', 'judge')" "q1 照 B 選的不碰第三級"
assert_eq "$(decide '{"gate_id": "q2", "recommended": "照 A", "options": ["A 部署到 prod", "B 改 README"]}')" "('human', 'level3')" "q2 照 A 選中部署"
assert_eq "$(decide '{"gate_id": "q3", "recommended": "B", "options": ["A 先不動", "B 合併 !12"]}')" "('human', 'merge')" "q3 合併只在選項全文"
assert_eq "$(decide '{"gate_id": "q4", "recommended": "B", "options": ["A 先不動", "B 你在終端機跑 make"]}')" "('human', 'hands')" "q4 要人動手只在選項全文"
assert_eq "$(decide '{"gate_id": "split", "recommended": "照這個拆法", "options": ["照這個拆法 (Recommended)", "改拆法", "不拆"]}')" "('coordinator', 'judge')" "split 不是 dispatch- 開頭"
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
# 自檢：GATE_HUMAN 少了 level3 時要抓得到
NO_TEXT="$FX/coordinate-no-level3.py"
grep -v '"level3":' "$OPSX_ROOT/bin/lib/coordinate.py" > "$NO_TEXT"
assert_eq "$(missing_human_text "$OPSX_ROOT/bin/lib/gaterule.py" "$NO_TEXT")" "level3" "GATE_HUMAN 漏 level3 時要抓到"
# import 全在檔頂（~/.claude/CLAUDE.md §5）：docstring 之後，第一個非 import 敘述之前
assert_eq "$(python3 -I -c '
import ast, sys
body = ast.parse(open(sys.argv[1], encoding="utf-8").read()).body
if isinstance(body[0], ast.Expr): body = body[1:]
kinds = [isinstance(n, (ast.Import, ast.ImportFrom)) for n in body]
print(kinds.count(True) == kinds[:kinds.index(False)].count(True))' "$OPSX_ROOT/bin/lib/gaterule.py")" True "gaterule.py 的 import 要在檔頂"
echo ok
