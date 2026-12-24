#!/usr/bin/env bash
# propose 產子殼並以 opsx check 收尾；review 步驟 0 也跑 opsx check。只證明規則寫在對的段落；agent 守不守由 eval 驗。
# 驗收：openspec/changes/split-plan/specs/subchange-propose/spec.md「propose skill 有子殼段」「review 步驟 0 呼叫 check」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
P="$OPSX_ROOT/skills/propose/SKILL.md"; RV="$OPSX_ROOT/skills/review/SKILL.md"
has() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$(dirname "$2")")/$(basename "$2")"; }
sec() { awk -v h="$2" 'index($0,h)==1{on=1;print;next} on && /^#{2,3} /{on=0} on' "$1"; }

# --- Scenario：propose skill 有子殼段 ---
SUB="$FX/sub"; sec "$P" "### 4c. Sub-change shells" > "$SUB"; [ -s "$SUB" ] || fail "propose 少 4c 子殼段"
has 'one item per sub-change' "$SUB"
for a in proposal.md specs/ design.md tasks.md; do has "$a" "$SUB"; done
has 'D-id' "$SUB"
has 'opsx check <name>' "$SUB"
has 'do not continue to `/opsx-workflow:apply`' "$SUB"
OUT="$FX/out"; sec "$P" "## Output" > "$OUT"; has 'opsx check' "$OUT"

# --- Scenario（me-20261122-1148 specs/work-split）：propose 多個獨立 change 預設收成子 change，不再預設各開 PR ---
B5="$FX/5b"; sec "$P" "### 5b." > "$B5"; [ -s "$B5" ] || fail "propose 少 5b 段"
has 'sub-changes of one main change' "$B5"; has '4c' "$B5"
has 'ships on its own' "$B5"; has 'must be reviewed separately' "$B5"
! grep -qF 'give them separate PRs' "$B5" || fail "5b 不該再預設各開 PR"
# R1.2：5b 要做得出來（4c 只在 subs/ 已存在時適用），標題不再限定 independent；R1.5 釘整句
for k in 'subs/<sub>/' 'parent: <main>' 'changes[]' 'opsx check <main>' 'both ships on its own and must be reviewed separately'; do has "$k" "$B5"; done
# R3.3：不另建主殼（4d／步驟 5 已給這張卡一個 PR，另建會多一個 PR）；這張卡就是主殼，改寫它既有的 PR 與 tasks.md
! grep -qF 'openspec new change <main>' "$B5" || fail "5b 不該另建主殼"
has 'The card you are proposing is the main shell' "$B5"
# R4.2（D14）：加進既有 PR，只拿掉這張卡自己那筆；「換掉」會丟掉同 PR group 別的 change
has 'add the sub-changes to its existing PR' "$B5"
has 'remove only this card'"'"'s own entry' "$B5"
! grep -qF 'replace the `changes[]`' "$B5" || fail "5b 不能換掉整個 changes[]"
grep -F 'own feature and PR named after the slug' "$P" | grep -qF 'when 5b applies, that PR is the main change'"'"'s PR' || fail "4d 要註明 5b 適用時這個 PR 就是主 change 的 PR"
! grep -qF 'unless 5b applies' "$P" || fail "「unless 5b applies」會被讀成 5b 適用時不開 PR"
! head -1 "$B5" | grep -qi 'independent' || fail "5b 標題不該再寫 independent"

# --- new-auto-merge：寫 tasks.md 前，每段 ## 併入 要嘛變成 task，要嘛先 opsx split-out ---
has '## 併入' "$P"; has 'opsx split-out' "$P"

# --- map-once-at-mr specs/card-size-limits：大的段切成子 change；超過 5 段移到新卡並寫 gate；併進來的卡是一段 ---
SIZE="$FX/size"; grep -F -- '**Keep the card within its size limits.**' "$P" > "$SIZE" || fail "propose 少大小上限那一條"
for k in 'at most 6 tasks' 'at most 5 sections' '30 tasks' '`## R<N>.`' 'sub-change in the same PR' 'move the extra sections to a new card' 'gate' 'Each card folded into this one is a section'; do has "$k" "$SIZE"; done
! grep -qF 'more than 6 means the split was wrong' "$P" || fail "子 change 的上限跟段一樣，不再另講拆錯"

# --- Scenario：review 步驟 0 呼叫 check ---
S0="$FX/s0"; sec "$RV" "## Step 0: the gate" > "$S0"; [ -s "$S0" ] || fail "review 少 Step 0"
has 'opsx check <slug>' "$S0"

# --- me-20261111-1326：worktree 沒有 openspec/，openspec 指令走主 checkout；測試一律 bash tests/run.sh，不帶前綴環境變數 ---
has '主 checkout' "$P"
has 'bash tests/run.sh' "$P"
has 'cd <worktree root>' "$P"
! grep -qE '^[[:space:]]*(`)?OPSX_ROOT=' "$P" || fail "propose SKILL.md 不能有 OPSX_ROOT= 開頭的測試指令範例"
# agent-20261116-1405 Scenario：skill 的測試步驟依 repo；skill 不再無條件規定 bash tests/run.sh
has 'When the repo has `tests/run.sh` (only the file name counts, not its content), run tests only as `bash tests/run.sh' "$P"
has "use the repo's own test command" "$P"
! grep -qF 'Run tests only as `bash tests/run.sh' "$P" || fail "propose SKILL.md 不能無條件寫 bash tests/run.sh"
# test-run-rule-edges Scenario：propose 在沒有 tests/run.sh 時給退路指令；退路排在 repo 自己的指令之後
has '(CLAUDE.md first, then package.json / pyproject, then the usual `pnpm test`, `pytest`, `go test ./...`)' "$P"
# D1：skill 文字也寫明只認 tests/run.sh 這個檔名
has 'only the file name counts, not its content' "$P"
has 'only the file name counts, not its content' "$OPSX_ROOT/skills/apply/SKILL.md"
# Scenario：START 的說明只在有 tests/run.sh 時適用；全套改由 babysit 6b 跑，說明跟著在那裡，review 不再跑全套
has 'when the repo has `tests/run.sh` (it prints `START <name>`' "$OPSX_ROOT/skills/babysit/SKILL.md"
! grep -qF 'START <name>' "$S0" || fail "review Step 0 不再跑全套，不該有 START 說明"
! grep -qF 'and `tests/run.sh` prints `START <name>`' "$RV" || fail "review SKILL.md 不能無條件說 tests/run.sh 會印 START"

# 驗收：openspec/changes/propose-gherkin/subs/propose-specs-rewrite/specs/propose-spec-guidance/spec.md 五個 Scenario
hasnt() { ! grep -qE -- "$1" "$2" || fail "'$1' should not be in $(basename "$2"): $(grep -nE -- "$1" "$2")"; }
RULES="$FX/rules"; sec "$P" "   Rules specific to opsx:" > "$RULES"; [ -s "$RULES" ] || fail "propose 少 Rules specific to opsx 段"
SPEC="$FX/spec-rule"; grep -F -- '**Specs follow' "$RULES" > "$SPEC"; [ -s "$SPEC" ] || fail "Rules 段少寫 spec 的那一條"
TASKS="$FX/tasks-rule"; awk '/tasks\.md: every task carries/{on=1;print;next} on && /^   - /{exit} on' "$RULES" > "$TASKS"; [ -s "$TASKS" ] || fail "Rules 段少 tasks.md 規則"

# --- Scenario：段落指向 instruction 與 reference（正例）---
has 'references/gherkin.md' "$SPEC"
has 'openspec instructions specs' "$SPEC"
has 'Examples table' "$SPEC"
has 'review can match each row to a test' "$SPEC"
# Examples 表只是 instruction 決策樹「多組測資」那一支的理由，不另立無條件規則（artifacts-specs.yaml 單組測資維持 Scenario）
has 'Scenario Outline' "$SPEC"
hasnt 'rather than into prose' "$SPEC"

# --- Scenario：段落不放範例也不留 WHEN/THEN 規則（反例）---
hasnt 'WHEN / THEN' "$RULES"
hasnt '^[[:space:]]*- \*\*(GIVEN|WHEN|THEN)\*\*' "$RULES"

# --- Scenario：段落不堆全大寫命令（反例）---
hasnt '(ALWAYS|NEVER|MUST)' "$SPEC"

# --- Scenario：tasks 規則提到 Examples 每一列（正例）---
has 'Examples' "$TASKS"
has 'covers every row' "$TASKS"

# --- Scenario：不重抄 instruction 的關鍵字表（反例）---
hasnt '\| Scenario Outline \| 參數化場景' "$P"
hasnt '正確的、適當的、合理的' "$P"

# --- propose-done-to-queue specs/dispatch-release「skill 寫明討論卡一律放掉」：做到 propose 完成就停的卡不分等級 propose 完跑 opsx release 就停 ---
C6="$FX/6b"; sec "$P" "### 6b." > "$C6"; [ -s "$C6" ] || fail "propose 少 6 之後的 6b 段"
[ "$(grep -n '^### 6\. ' "$P" | cut -d: -f1)" -lt "$(grep -n '^### 6b\.' "$P" | cut -d: -f1)" ] || fail "6b 要在 6 之後"
for k in '做到 propose 完成就停' 'opsx release <name>' '不接 apply' 'opsx check <name>' 'whatever its priority' 'including a card the coordinator filled'; do has "$k" "$C6"; done
# 沒有限定 P2 或「協調者補卡」
hasnt 'P2' "$C6"
hasnt 'Only a card whose `## 派工指示` contains 「協調者補卡」' "$C6"
has 'A card without that note continues to apply as usual.' "$C6"
# 6b 跟第 4 步、Output 用同一條放行規則：gate 行與 decisions.tsv 第 N 列不擋放 pane（design D36）
has '`opsx check <name>` prints no line other than the gate lines and `decisions.tsv 第 N 列` lines step 4 lets through' "$C6"
hasnt '`opsx check <name>` prints nothing' "$C6"
[ -z "$(grep '^### 6c\.' "$P")" ] || fail "6b 併進 6c 之後不能再有 6c 段"
# --- 「不再開要派 apply 嗎 gate」（反例）：整份檔沒有這題，也沒有叫 propose 寫 dispatch-<name> gate ---
hasnt '要派 apply 嗎' "$P"
hasnt 'dispatch-<name>' "$P"
CONT="$OPSX_ROOT/references/continue.md"
hasnt 'still opens its gate for a P2 card' "$CONT"
grep -F '做到 propose 完成就停' "$CONT" | grep -F 'whatever its priority' | grep -qF 'opsx release' || fail "continue.md 要有一句說做到 propose 完成就停的卡不分等級 propose 完跑 opsx release 就停"

# --- Scenario（propose-done-to-queue/subs/dedup-merged-scope specs/merged-overlap-check）：propose 第 6 步跑 opsx overlap ---
S6="$FX/s6"; sec "$P" "### 6. " > "$S6"; [ -s "$S6" ] || fail "propose 少第 6 步"
for k in 'opsx overlap <name> --repo' 'type: decision'; do has "$k" "$S6"; done
# D30：overlap 非 0 退出不是「沒輸出」，要開 gate、貼 stderr
has 'exits non-zero' "$S6"; has 'stderr' "$S6"
# 反例：沒有輸出照常往下，不開 gate
has 'prints nothing: carry on, no gate' "$S6"

# --- board-driven-automation/subs/plan-skill-text specs/propose-spec-guidance ---
PSK="$OPSX_ROOT/skills/propose/SKILL.md"
grep -F '**proposal.md uses the opsx template' "$PSK" > "$FX/prop-rule"
grep -F '**Specs follow the Gherkin rules' "$PSK" > "$FX/specs-rule"
# Scenario：Acceptance 規則寫明斷言現在的內容；不再允許以沒有輸出當驗收
has 'asserts what the file says now' "$FX/prop-rule"
has 'not that a grep for the old text prints nothing' "$FX/prop-rule"
# Scenario：instruction 與範例都有這條（Examples 每一列）
for f in schemas/opsx/artifacts-specs.yaml skills/propose/references/gherkin.md; do
  has '每個 THEN 只寫它的 測試： 檔會斷言的事，並寫出斷言的值' "$OPSX_ROOT/$f"
done
# Scenario：propose 的 spec 規則那行不重抄
grep -qF '每個 THEN 只寫' "$FX/specs-rule" && fail "propose 的 Specs follow 那行不重抄 THEN 規則"
has 'references/gherkin.md' "$FX/specs-rule"

# 驗收 subs/basis-check/specs/decision-basis-check/spec.md「grill 與 propose 寫明依據行」「只寫最小改動不算」「兩支 skill 都呼叫」
GR="$OPSX_ROOT/skills/grill/SKILL.md"
has '  - 依據：<principle file name, or 規格 <path or section>>' "$GR"
has '**Every D has a 依據 line.**' "$GR"
has '依據不能只寫「最小改動」' "$GR"
has '  - 依據：' "$OPSX_ROOT/schemas/opsx/templates/grill.md"
has 'with their 理由 / 否決 / 依據 lines and any `已被 D<n> 取代` line; every D has a `依據：` line' "$P"
has 'After writing design.md, run `opsx check <name>` and fill in every D it lists as 缺依據' "$P"
has 'After answering, run `opsx check <card>`' "$OPSX_ROOT/skills/lead/SKILL.md"
# design D19：gate 的依據行 propose 補不了，列成提示照常接 apply
# design D32：讀不出 D 的提示不是協調者的，propose 改寫成兩種認得的寫法之一，再跑 check，沒清掉不往下
has 'A `找不到「- D<數字>」或「### D<數字>」寫法的決定` line means the check could not read any D in that file: rewrite each D as `- D<n>` or a `### D<n>` heading, then run the check again; do not go on while it prints.' "$P"
has 'A line about a gate (缺依據 or 依據沒點名原則檔或規格 after a gate id, or 照建議代答，沒有判斷) or a `decisions.tsv 第 N 列` line is the coordinator'"'"'s to clear: list it in your reply as a hint and go on' "$P"
has '`opsx check <name>` still prints lines other than the gate lines step 4 lets through' "$P"
has 'except the gate lines step 4 lets through' "$P"
# design D6：lead 的依據寫法跟檢查一致
has '依據：規格 <路徑或「段名」>——<一句理由>' "$OPSX_ROOT/skills/lead/SKILL.md"
has 'so 「規格沒寫」, 「規格 第三段」 and a bare path are not a 依據' "$OPSX_ROOT/skills/lead/SKILL.md"
# design D10：規格後接含 / 或 .md 的路徑，或「」括起的段名；grill 與模板寫法一致
has '(`規格 <path with / or .md>` or `規格「<section>」`)' "$GR"
has '「規格 <含 / 或 .md 的路徑>」或「規格「<段名>」」' "$OPSX_ROOT/schemas/opsx/templates/grill.md"

# --- open-tasks-hidden-by-mr D8：light flow 的假設不可與使用者裁示相反（文字契約；agent 守不守由 eval 驗）---
LF="$(grep -F 'write each open 待決 item as one 假設 sentence' "$P")"
[ -n "$LF" ] || fail "propose 少 light flow 的假設句"
printf '%s\n' "$LF" > "$FX/lf"
has 'Before you write a 假設, read the user'"'"'s rulings' "$FX/lf"
# D20：哪些列算裁示照 rulings.py，不只看 who 與 tag
has 'the decisions.tsv rows the plugin'"'"'s `bin/lib/rulings.py` counts as user rulings' "$FX/lf"
has 'not a row with 代跑結果, 依使用者裁示： or 使用者既定規則 in it, not a 併進： row, and not the answer to a gate with `needs: run` or `by: coordinator`' "$FX/lf"
grep -qF 'whose who is 你 and whose tag is 已決定' "$FX/lf" && fail "propose 不能只看 who 與 tag"
has 'A 假設 never contradicts a ruling; where it would, write the 假設 the way the ruling says.' "$FX/lf"
echo ok
