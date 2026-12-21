#!/usr/bin/env bash
# skills/explore/SKILL.md 的拆工規則：D5 對照、拆法 gate、確認後建殼。只證明規則寫在對的段落且舊句子已移除；agent 守不守由 eval 驗。
# 驗收：openspec/changes/split-plan/specs/work-split/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/explore/SKILL.md"
assert_file "$SK"
has() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
section() { awk -v h="## $1" '/^```/{fence=!fence} index($0,h)==1{on=1;print;next} !fence && /^## /{on=0} on' "$SK"; }
ENDING="$FX/ending"; SPLIT="$FX/split"; ENGAGE="$FX/engage"
section "Ending: explore.md" > "$ENDING"; section "Splitting a big card" > "$SPLIT"; section "How to Engage" > "$ENGAGE"
for f in "$ENDING" "$SPLIT" "$ENGAGE"; do [ -s "$f" ] || fail "section missing: $f"; done

# --- new-auto-merge：拆卡前先處理原卡的 ## 併入 段（拆出或帶進主 change），不留在 split 的卡上 ---
has '## 併入' "$SPLIT"

# --- held-branch-guard：opsx chain 沒續接時寫 gate 請人派。coordinate 只派有 tasks.md 的卡，剛拆的主 change 不會被它派到 ---
! grep -qF 'opsx chain <original>' "$SPLIT" || fail "原卡留在原 pane 往下做，拆卡段不再跑 opsx chain <original>（split-keep-original-main D7）"
! grep -qF 'left for the coordinator to dispatch' "$SPLIT" || fail "不能寫交給 coordinator 派：剛拆的主 change 沒有 tasks.md"
has 'opsx chain --unclaimed <original>' "$SPLIT"
# unclaimed-skip-not-in-workplan：不在 workplan 的主 change 照印；split_into 名字寫錯時指令失敗，要先修
has 'One not in the workplan is still printed' "$SPLIT"
has 'exit non-zero and print nothing' "$SPLIT"
has 'A name in `split_into` or `split_off` that has no card directory and no archive, whether or not it is in the workplan' "$SPLIT"
has 'fix that field and run it again' "$SPLIT"
GATE="$FX/dispatch-gate"; awk '/^## dispatch-<main>/{on=1} on && /^```/{exit} on' "$SPLIT" > "$GATE"
[ -s "$GATE" ] || fail "拆卡段要有 dispatch-<main> gate 範本"
has 'status: open' "$GATE"; has 'waits-on:' "$GATE"
! grep -qF 'needs: run' "$GATE" || fail "從看板派不是要人跑的指令，dispatch gate 不寫 needs: run"

# --- Scenario：explore skill 有 D5 對照段 ---
has 'D5 check' "$ENDING"
has 'more than one subsystem' "$ENDING"
has 'different risk' "$ENDING"
has 'one section of tasks.md would hold more than 6 tasks, or the card more than 5 sections' "$ENDING"
! grep -qF 'one shell would hold more than 6 tasks' "$SK" || fail "不再用一個殼超過 6 個 task 當判準（card-size-limits）"
has 'never triggers ①' "$ENDING"
# map-once-at-mr specs/card-folding：## 會改的檔案 一行一個路徑，結束前跑 opsx candidates
has '**會改的檔案**' "$ENDING"
has 'opsx candidates <slug>' "$ENDING"
has '改成依賴它' "$ENDING"
has 'any one' "$ENDING"

# --- Scenario：拆法 gate 段存在 ---
has 'type: decision' "$SPLIT"
for k in session 'main change' 'sub-change' 'depends-on'; do has "$k" "$SPLIT"; done
has 'Until the gate is answered, create no shell and do not touch the workplan' "$SPLIT"

# --- Scenario（me-20261122-1148 specs/work-split）：split gate 預設一張主 change；多張要寫不能當子 change 的理由；風險不同不再另開 ---
has 'one main change with sub-changes' "$SPLIT"
has 'ships on its own' "$SPLIT"; has 'must be reviewed separately' "$SPLIT"
SGATE="$FX/split-gate"; awk '/^## split$/{on=1} on && /^```/{exit} on' "$SPLIT" > "$SGATE"
[ -s "$SGATE" ] || fail "拆卡段要有 split gate 範本"
has '不當子 change：' "$SGATE"
! grep -qF 'different risks get their own main change' "$SK" || fail "風險不同另開主 change 的提示要移除"

# --- Scenario（me-20261122-1148）：PR level 段用兩個條件，不再按風險／關注點／reviewer 分 PR ---
PRL="$FX/pr-level"; awk '/^### PR level/{on=1;next} on && /^#{2,3} /{exit} on' "$SK" > "$PRL"
[ -s "$PRL" ] || fail "section missing: PR level"
has 'ships on its own' "$PRL"; has 'must be reviewed separately' "$PRL"
for k in 'Different risk' 'Different concern' 'Different reviewer'; do ! grep -qF -- "$k" "$PRL" || fail "PR level 段還有 $k"; done

# --- R1.5：兩條同時成立要釘整句，且要在範本外的說明文字（範本本身不算） ---
PROSE="$FX/split-prose"; awk '/^```/{exit} {print}' "$SPLIT" > "$PROSE"
has 'both ships on its own and must be reviewed separately' "$PROSE"
has 'different risk alone is not enough' "$PROSE"
has 'both ships on its own and must be reviewed separately' "$PRL"
! grep -qF 'or must be reviewed separately' "$SK" || fail "條件是「且」，不能寫成 or"

# --- R1.1：已經有 subs/ 的主 change 不再拆（不然整張原卡的範圍會在主 change 再觸發 D5） ---
has 'already has `subs/`' "$ENDING"; has 'does not split again' "$ENDING"
has 'already has `subs/`' "$PROSE"

# --- R1.3：workplan 範例不再按風險拆兩個 PR ---
! grep -qF 'low risk, merge first' "$SK" || fail "workplan 範例不該再按風險拆 PR"
! grep -qF 'eval-core' "$SK" || fail "workplan 範例應是一個 PR"

# --- R1.4：範本佔位不夾指示；PR level 寫明理由寫在哪 ---
! grep -qF 'only when there is a second main change' "$SGATE" || fail "範本佔位不能夾給 agent 的指示"
has '`main change` line' "$PRL"

# --- R2.1（D9）：有第二張主 change 時 選項 不標 Recommended，交使用者看理由 ---
has 'without `(Recommended)`' "$PROSE"

# --- R3.1（D9）：板子先拿 建議 當推薦（collect.sh），所以第二張主 change 時連 建議 行也不寫；範本後那段也要分一張／兩張 ---
has 'leave out the `建議:` line' "$PROSE"
! grep -qF 'leave that line out of the template' "$SK" || fail "「leave that line out」會被讀成拿掉唯一的 main change 行"
has 'has no recommendation, so it goes to the user' "$SPLIT"

# --- R3.2：不再拆的條件三處一致（subs/ 或 split_into），不留做不到的「D5 改看子 change」 ---
has 'or is listed in a parent card'"'"'s `split_into` or `split_off`' "$ENDING"
has 'or is listed in a parent card'"'"'s `split_into` or `split_off`' "$PROSE"
! grep -qF 'Judge D5 per sub-change' "$SK" || fail "沒有步驟會對子 change 跑 D5"
! grep -qF 'judge each sub-change instead' "$SK" || fail "沒有步驟會對子 change 跑 D5"

# --- R4.1（D11）：範本第二張主 change 那行自己註明刪 Recommended 與 建議，照抄範本也不會被協調者代答 ---
grep -F 'main change <pr2>' "$SGATE" | grep -qF 'drop `(Recommended)` and the `建議:` line' || fail "範本 pr2 行要註明刪 Recommended 與 建議"

# --- Scenario：移除 autopilot 不確認的句子 ---
! grep -qF 'written without the confirmation step' "$SK" || fail "autopilot 不確認的句子要移除"
has 'Splitting a big card' "$ENGAGE"

# --- Scenario（split-keep-original-main specs/work-split）：建殼步驟完整，依序是原卡底下的子殼、新主卡、workplan、原卡的 split_off ---
line() { grep -nF -- "$1" "$SPLIT" | head -1 | cut -d: -f1; }
a="$(line 'openspec/changes/<original>/subs/<sub>/')"; b="$(line 'openspec new change')"; c="$(line 'openspec/workplan.yaml')"; d="$(line 'split_off:')"
for v in "$a" "$b" "$c" "$d"; do [ -n "$v" ] || fail "建殼四步缺一步: $a $b $c $d"; done
[ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ] || fail "四步順序：原卡子殼 $a < 新主卡 $b < workplan $c < split_off $d"
has 'parent: <original>' "$SPLIT"
has 'The original card is the main change' "$SPLIT"

# --- Scenario：原卡留作主 change（反例）：不寫 split_into、不變 split ---
! grep -qF 'gets `split_into: <main1>, <main2>`' "$SK" || fail "原卡不再寫 split_into"
! grep -qF 'Its stage becomes `split` and the flow stops there' "$SK" || fail "原卡不再停在 split"
has 'Never write `split_into`' "$SPLIT"

# --- Scenario：新主卡的 explore.md 有內容／不准只放連結 ---
has 'write its `explore.md` now' "$SPLIT"
has 'never only a link to the original card' "$SPLIT"
has 'all nine `## 步驟` lines' "$SPLIT"
has 'It starts at grill' "$SPLIT"
has '（依母卡 <original>）' "$SPLIT"

# --- R1.1：拆到新主卡那塊從原卡 explore.md 移走，只留一條不做，原卡 grill 不再問 ---
has 'move that part out of the original card'"'"'s `explore.md`' "$SPLIT"
has '`<part> 拆到 <pr2>`' "$SPLIT"

# --- R1.2：自己有 split_into 或 split_off 的卡也不再拆（只拆出新主卡、沒有 subs/ 的原卡，與舊的已拆卡） ---
has 'has a non-empty `split_into` or `split_off` of its own' "$PROSE"
has 'has a non-empty `split_into` or `split_off` of its own' "$ENDING"

# --- R1.4：propose 5b 只指子殼那一步，不指到開新主卡 ---
PROPOSE="$OPSX_ROOT/skills/propose/SKILL.md"
has '"Splitting a big card" step 1.' "$PROPOSE"
! grep -qF '"Splitting a big card" steps 1–2' "$PROPOSE" || fail "propose 5b 不能指到開新主卡那一步"

# --- R3.2：新主卡把事實抄進自己的已知段，步驟行指自己的段、註明出處；母卡那塊會被刪，不指向它 ---
has 'copy those facts into its own 已知 blocks' "$SPLIT"
has '`- 3 影響範圍：已知「影響範圍」（取自母卡 <original> 的 explore）`' "$SPLIT"
! grep -qF '已知「來源」（母卡 <original> explore.md「<段落>」）' "$SPLIT" || fail "新主卡不能引用母卡會被刪掉的段（R3.2）"

# --- R3.3：母卡自己 skip 的步驟照抄 skip 與原因，不改寫成引用 ---
has '`skip：<原因>（母卡 <original>）`' "$SPLIT"
! grep -qF 'never `skip`' "$SPLIT" || fail "母卡 skip 的步驟要照抄 skip，不能一律禁止（R3.3）"

# --- R2.1（D9）：dispatch gate 建議依 kind 寫 grill 或 propose ---
has '它從 grill 接著做（kind 是 chore／bug-fix 時從 propose）' "$GATE"

# --- R3.1（D10）：屬於新主卡的 ## 併入 段用工具搬，carry 的撤回與記錄才跟著走；新主卡 inbox.md 要有 ## 證據 ---
has 'opsx split-out <original> <id>' "$SPLIT"
has 'opsx merge-card <printed slug> --into <pr2> --repo <top>' "$SPLIT"
has 'with a `## 證據` section' "$SPLIT"
! grep -qF 'move that section into the new main change'"'"'s `inbox.md`' "$SPLIT" || fail "併入段不能手搬，會漏掉 carry 撤回（R3.1）"

# --- R3.4：拆完原卡照 Ending 接下一站，不寫死 grill ---
has 'continue the original card as "Ending: explore.md" says' "$SPLIT"
! grep -qF 'continue the original card to grill' "$SPLIT" || fail "chore／bug-fix 原卡走 propose，不能寫死 grill（R3.4）"

# --- Scenario：explore skill 有步驟表（驗收：openspec/changes/node-steps-text/specs/node-step-text/spec.md「explore skill 有步驟表」） ---
STEPS="$FX/steps"; section "Steps" > "$STEPS"
[ -s "$STEPS" ] || fail "section missing: Steps"
for k in '../how/SKILL.md' '../blast-radius/SKILL.md' '../why/SKILL.md' 'references/prototype.md' '../unslop/SKILL.md' '查資料' 'skip：' '## 步驟'; do has "$k" "$STEPS"; done
! grep -qF 'There are no fixed steps' "$SK" || fail "'no fixed steps' 要移除"
TPL="$OPSX_ROOT/schemas/opsx/templates/explore.md"
has '## 步驟' "$TPL"
# 驗收：node-step-text「模板與 skill 步驟名一致」——步驟名與順序逐行相同
awk -F'|' '/^\| [0-9]+ \|/{gsub(/^ +| +$/,"",$3); print $3}' "$STEPS" > "$FX/skill-names"
awk '/^## /{on=($0=="## 步驟");next} on && /^- [0-9]+ /{sub(/^- [0-9]+ /,""); sub(/：.*/,""); print}' "$TPL" > "$FX/tpl-names"
[ -s "$FX/skill-names" ] || fail "SKILL.md 步驟表沒有步驟列"
cmp -s "$FX/skill-names" "$FX/tpl-names" || fail "步驟名或順序不一致。SKILL.md 步驟表: $(tr '\n' ' ' < "$FX/skill-names")／模板 ## 步驟: $(tr '\n' ' ' < "$FX/tpl-names")"
REQ="$OPSX_ROOT/docs/rewrite-requirements-pstack-grill.md"
! grep -qF '八段固定標題' "$REQ" || fail "需求文件 §8.3 不該再寫八段固定標題"
# 驗收：「模板與 skill 步驟名一致」——§8.3 explore 子表的步驟名與順序也相同，摘要列也有查資料與 unslop
awk '/^### /{on=($0 ~ /^### explore（主流程節點 1/);next} on' "$REQ" > "$FX/req-explore"
awk -F'|' '/^\| [0-9]+ /{gsub(/^ *[0-9]+ *| +$/,"",$2); print $2}' "$FX/req-explore" > "$FX/req-names"
cmp -s "$FX/skill-names" "$FX/req-names" || fail "§8.3 explore 子表與 SKILL.md 步驟名或順序不一致。SKILL.md: $(tr '\n' ' ' < "$FX/skill-names")／§8.3: $(tr '\n' ' ' < "$FX/req-names")"
SUMMARY_ROW="$(grep -F '| **explore** | 讀檔' "$REQ")"
for k in '查資料' 'unslop'; do printf '%s' "$SUMMARY_ROW" | grep -qF -- "$k" || fail "§8.3 主表 explore 摘要列沒有 $k"; done
# --- inbox-owner specs/explore-dedup：第 1 步比對未封存的卡，同一件事就 merge-card 併進較舊的卡並停下；不是就照常往下 ---
has 'unarchived card' "$STEPS"
has 'opsx merge-card <slug> --into <older card> --repo <top>' "$STEPS"
has 'stop: do not run steps 2 to 9' "$STEPS"
has 'not the same thing, carry on with step 2' "$STEPS"
has 'opsx priority <slug> --set' "$STEPS"
# map-once-at-mr specs/card-folding「同一件事就併」「只是同一個檔案就不併」「決策搬過來不重問」「決策矛盾先問」
for k in '## 候選' 'the same feature or the same root cause' 'touch the same file or function' 'depends-on' 'changes a database schema or permissions' '"Folding a card"'; do has "$k" "$STEPS"; done
FOLD="$FX/fold"; section "Folding a card" > "$FOLD"
[ -s "$FOLD" ] || fail "section missing: Folding a card"
for k in '已知, 待決 and 不做' 'names the source card' 'new numbers' 'not asked again' 'contradict' '待決' 'before the source is closed' '--folded' '--in-progress' 'only when the user said' 'tell the user'; do has "$k" "$FOLD"; done
# 建殼帶母卡的規格出處（specs/logic-map 的規格來源）
[ "$(grep -cF '`spec:`' "$SPLIT")" -ge 2 ] || fail "建子殼與新主卡兩步都要帶母卡的 spec:"
# D90 延伸：intake 殼與總說明卡不把自己併進別張卡，反過來把較新的那張併進殼
has '`## 來源` 第一行是 `intake：總說明卡`' "$STEPS"
has 'opsx merge-card <other card> --into <slug> --repo <top>' "$STEPS"
assert_eq "$(wc -l < "$FX/skill-names" | tr -d ' ')" 9 "第 2 步之後的步驟不能被拿掉"
# 步驟 1、8、9 沒有已知區塊可指，要有合法寫法與例子
for k in '- 1 讀卡：done' '- 8 待決：待決' '- 9 unslop：done'; do
  has "$k" "$ENDING"
  has "$k" "$TPL"
done
# split gate 在每個 repo 交協調者 session 判斷（specs/opsx-autonomy「agent 規則寫明誰答 gate」）
has 'in every repo' "$SPLIT"
has 'not one that needs your hands, a merge, has no recommendation, is a stuck gate or carries `needs: run`' "$SPLIT"
! grep -qF 'in other repos the user answers it' "$SK" || fail "explore SKILL.md 不該再寫其他 repo 的 split gate 交人"
! grep -qF 'in the opsx-workflow repo a split gate' "$SK" || fail "explore SKILL.md 不該再把 split gate 限定在 opsx-workflow"
! grep -qF 'the coordinator never answers any gate' "$SK" || fail "explore SKILL.md 不該再寫協調者不答任何 gate"

# references/work-split.md「確認一次」段含這些句子，建殼四步接在答成照這個拆法之後（me-20261126-1031 D8、D9）
WS="$OPSX_ROOT/references/work-split.md"
assert_file "$WS"
CONFIRM="$FX/work-split-confirm"; awk '/^## /{on=($0=="## 確認一次");next} on' "$WS" > "$CONFIRM"
[ -s "$CONFIRM" ] || fail "work-split.md 缺「## 確認一次」段"
has 'gate 答掉前不建殼' "$CONFIRM"
has '沒有建議的（有第二張主 change）交使用者' "$CONFIRM"
! grep -qF '使用者點頭前' "$WS" || fail "work-split.md 不該再寫使用者點頭前：有建議的拆法 gate 由協調者答"
has 'gate 答掉前不建殼、不寫 workplan；autopilot 也一樣' "$CONFIRM"
has '在任何 repo 都交協調者 session 判斷後作答' "$CONFIRM"
has '例如建議或問題裡提到要人動手、MR 合併、第三級動作、花錢、對外、needs: run' "$CONFIRM"
has '判斷以 `bin/lib/gaterule.py` 的 `decide()` 為準' "$CONFIRM"
! grep -qF '卡住的 gate 除外' "$WS" || fail "work-split.md 例外要寫成舉例、以 decide() 為準，不能再逐條列成完整清單"
has 'Splitting a big card' "$CONFIRM"
has '答成改拆法或不拆時，照答覆改 explore.md，不建殼' "$CONFIRM"
awk '/答成照這個拆法後/{a=NR} /^1\. 原卡就是主 change/{b=NR} END{exit !(a && b && a<b)}' "$CONFIRM" || fail "建殼四步要接在「答成照這個拆法後」之後"

# --- board-driven-automation/subs/plan-skill-text specs/work-split「拆法 gate 的答覆決定建不建殼」---
section "Splitting a big card" > "$FX/split2"
# docs-lead-reflect-text specs/work-split「拆法段列出第三級」「不答清單不再只有五種」
grep -F 'one with a single main change goes to the coordinator session, which judges it' "$FX/split2" > "$FX/split-coord"
[ -s "$FX/split-coord" ] || fail "拆法段找不到拆法 gate 交協調者判斷那一句"
has 'carries `needs: run`' "$FX/split-coord"
has 'deploys, changes CI, touches secrets, spends money or speaks outside the team' "$FX/split-coord"
for k in 'Once confirmed, in this order' 'answered 不拆: record 不拆 in explore.md, create no shell' 'answered 改拆法 or accepts only part of it: create no shell' 'rewrite the same `## split` gate with the revised split'; do
  has "$k" "$FX/split2"
done
echo ok
