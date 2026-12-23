#!/usr/bin/env bash
# grill 以 grill-me 為核心、非 chore／bug-fix 一律經 grill 的文字契約。只證明規則寫在對的地方且舊規則已移除；agent 守不守由 eval 驗。
# 驗收：openspec/changes/me-20261116-1046/specs/grill-core/spec.md、specs/light-flow/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $2"; }
assert_not_fixed() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $2"; }

CONT="$OPSX_ROOT/references/continue.md"
EXP="$OPSX_ROOT/skills/explore/SKILL.md"
PROP="$OPSX_ROOT/skills/propose/SKILL.md"
HEAD="$OPSX_ROOT/schemas/opsx/artifacts-head.yaml"
REQ="$OPSX_ROOT/docs/rewrite-requirements-pstack-grill.md"

# --- 2.1 接站文字：非 chore／bug-fix 一律經 grill，沒有「待決空就直接 propose」 ---
assert_fixed '| explore | `/opsx-workflow:grill <slug>` | kind is not chore or bug-fix, whether 待決 is empty or not |' "$CONT"
assert_fixed '| explore | `/opsx-workflow:propose <slug>` | kind is chore or bug-fix |' "$CONT"
assert_not_fixed '待決 empty, or kind is chore or bug-fix' "$CONT"
assert_not_fixed 'an empty one straight to /propose' "$EXP"
assert_not_fixed '`/opsx-workflow:propose <slug>` when it is empty' "$EXP"
assert_fixed 'kind is chore or bug-fix' "$EXP"
assert_not_fixed 'If `explore.md` has a non-empty 待決 and no `grill.md`' "$PROP"
assert_fixed 'there is neither `grill.md` nor `proposal.md`' "$PROP"
assert_not_fixed '待決空 → 直接 /propose' "$HEAD"
assert_not_fixed '只在 explore.md 的待決非空時才有' "$HEAD"
assert_not_fixed '回一句「沒有待決」就停' "$REQ"
assert_not_fixed '空 → 回「沒有待決」停' "$REQ"
assert_not_fixed '| 有 explore.md，待決段非空，沒 grill.md |' "$REQ"

GRILL="$OPSX_ROOT/skills/grill/SKILL.md"
section() { awk -v h="## $1" '/^```/{f=!f} !f && /^## /{on=(index($0,h)==1); if(on) print; next} on' "$2"; }
awk '/^---$/{n++; next} n==1' "$GRILL" > "$FX/desc"
section "Steps" "$GRILL" > "$FX/steps"
section "Core" "$GRILL" > "$FX/core"
section "What to read" "$GRILL" > "$FX/read"
section "Reopen 已知 and 不做" "$GRILL" > "$FX/reopen"
section "In autopilot" "$GRILL" > "$FX/auto"

# --- 3.1 grill-me 為核心；待決空不停；chore／bug-fix 照舊不跑 ---
[ -s "$FX/core" ] || fail "grill has no '## Core' section"
assert_fixed 'Interview the user relentlessly about every aspect of their plan until you reach a shared understanding. Walk down each branch of the design tree, resolving dependencies between decisions one-by-one.' "$FX/core"
assert_fixed 'skills-retired-20261110/grill-me/SKILL.md' "$FX/core"
assert_not_fixed 'non-empty 待決' "$FX/desc"
assert_not_fixed 'If 待決 is empty there is nothing to do' "$FX/desc"
assert_fixed 'even when 待決 is empty' "$FX/desc"
assert_fixed 'chore or bug-fix' "$FX/desc"
assert_not_fixed '沒有待決' "$GRILL"
assert_fixed 'read every source in `## What to read`' "$FX/steps"
assert_fixed 'even when 待決 is empty' "$FX/steps"
assert_fixed '不經 grill，直接 /opsx-workflow:propose' "$GRILL"

# --- 3.2 讀全部來源，母卡兩種找法，沒有母卡不問 ---
[ -s "$FX/read" ] || fail "grill has no '## What to read' section"
for k in 'inbox.md' '## 派工指示' '## 已知' '## 待決' '## 不做' 'CONTEXT.md' 'docs/adr/' 'openspec/workplan.yaml' 'split_into:' 'parent:' 'grill.md'; do
  assert_fixed "$k" "$FX/read"
done
assert_fixed 'A D the parent card already decided is not asked again' "$FX/read"
assert_fixed 'No parent card: do not look further and do not ask about it' "$FX/read"

# --- 3.3 已知裡藏著選擇的條目與每條不做當分支，純事實不問 ---
[ -s "$FX/reopen" ] || fail "grill has no '## Reopen 已知 and 不做' section"
assert_not_fixed 'It does not reopen things explore already put in 已知 or 不做' "$GRILL"
assert_fixed 'Every 不做 item is a branch' "$FX/reopen"
assert_fixed 'hides a choice' "$FX/reopen"
assert_fixed 'pure fact' "$FX/reopen"
while IFS= read -r row; do assert_fixed "$row" "$FX/reopen"; done <<'ROWS'
| 不做 | LINE 與自動草稿的工具組不動 | yes |
| 已知 | role_gate 沒有任何執行期讀取端 | yes |
| 已知 | getUserAppRoles 回三個模組的角色 slug | yes |
| 已知 | stage.sh 的 stage_of 依 kind 與 grill.md 決定下一站 | no: pure fact |
| 已知 | 母卡 grill.md 已定 D3：不改 role_gate | no: the user answered it on the parent card |
| 不做 | 不改 eval fixture 的 schema 複本 | yes: every 不做 is confirmed |
ROWS
assert_not_fixed 'stage.sh 第 182 行' "$GRILL"

# --- Scenario（split-keep-original-main specs/grill-core）：從 split_off 找母卡（沒有母卡不問由 3.2 釘） ---
assert_fixed 'split_off:' "$FX/read"

# --- Scenario：母卡帶過來的不做預設不問（Examples 兩表每列）；autopilot 也不開 gate ---
assert_fixed '**A 不做 item carried over from the parent card is not asked.**' "$FX/reopen"
assert_fixed '（依母卡 <parent>）' "$FX/reopen"
assert_fixed '依母卡不做' "$FX/reopen"
for k in 'it has a logic problem' 'it contradicts how the system works now' 'it conflicts with a rule the user set or an earlier decision'; do
  assert_fixed "$k" "$FX/reopen"
done
while IFS= read -r row; do assert_fixed "$row" "$FX/reopen"; done <<'ROWS'
| 不做 | 不給舊見習卡留相容的按下路徑（依母卡 trust-level） | no: carried over from the parent card; written as a D, decisions.tsv 依母卡不做 |
| 不做 | 不動 LINE 工具組（依母卡 trust-level） | yes, as a gate: the code already wires LINE in, so it contradicts how the system works now |
| 不做 | 不寫 migration（依母卡 trust-level） | yes, as a gate: it conflicts with a D the user decided earlier |
ROWS
assert_fixed 'except a 不做 item carried over from the parent card' "$FX/auto"

# --- R2.3（D11）：依母卡標記的 slug 要等於找到的母卡才不問 ---
assert_fixed 'only when its `<parent>` is the parent card you found' "$FX/reopen"
assert_fixed '| 不做 | 不寫 eval 報表（依母卡 other-card） | yes: the mark names a card that is not this card'"'"'s parent |' "$FX/reopen"

# --- R1.1：原卡 explore.md 裡「拆到新主卡」的不做不是分支 ---
assert_fixed 'A 不做 line `<part> 拆到 <new main change>` is not a branch' "$FX/reopen"

# --- R3.5：「拆到」行只在 <new main change> 是本卡 split_off 的整項時才不算分支 ---
assert_fixed 'only when `<new main change>` is a whole item of this card'"'"'s own `split_off:`' "$FX/reopen"
assert_fixed '| 不做 | 匯出格式 拆到 之後再說 | yes: 之後再說 is not in this card'"'"'s `split_off:` |' "$FX/reopen"

# --- R1.2 沒有要問的分支也一定寫 grill.md ---
assert_fixed 'Always write grill.md' "$GRILL"
assert_fixed '- 無：所有分支由 已知 解決' "$GRILL"

# --- R1.3 openspec/ 底下的檔從主 checkout 讀；母卡比對整項 ---
assert_fixed 'from the main checkout' "$FX/read"
assert_fixed 'a whole item of the `split_into:` or `split_off:` list' "$FX/read"

# --- R1.4 Step 1 先看 kind；autopilot 下不做與藏著選擇的已知一律是使用者題 ---
grep -m1 -E '^1\. ' "$FX/steps" | grep -q '^1\. Kind chore or bug-fix: reply' || fail "Step 1 要先看 kind"
assert_fixed 'Every 不做 item and every 已知 entry that hides a choice is a product choice' "$FX/auto"

# --- R2.2 等前題的題用 router 認得的標記；重進 grill 讀自己的 grill.md 與 gates.md，D 接著編號 ---
assert_fixed '  - waits on gate: <gate id>' "$FX/auto"
assert_fixed "The card's own \`grill.md\` and \`gates.md\`" "$FX/read"
assert_fixed 'continue numbering after the last D' "$FX/read"
assert_fixed 'If `grill.md` exists but an item in 待決 still carries `waits on gate:`' "$PROP"
assert_fixed 'If there is no `grill.md` but `proposal.md` exists and 待決 still lists an item, stop the same way' "$PROP"
assert_fixed 'if 2b changes it to anything else while there is neither `grill.md` nor `proposal.md`' "$PROP"

# --- R2.3 explore 模板的待決註解 ---
assert_not_fixed '空的話直接 /propose' "$OPSX_ROOT/schemas/opsx/templates/explore.md"
assert_fixed 'kind 不是 chore 或 bug-fix 時，空的也接 /grill' "$OPSX_ROOT/schemas/opsx/templates/explore.md"

# --- R2.4 autopilot 下使用者答不做或藏著選擇的已知，答案都寫成 D ---
assert_fixed "the user's answer becomes a D whether it keeps the item as it is or changes it" "$FX/auto"

# --- R1.5 舊規則殘句 ---
for s in '待決為空 → 直接 propose' 'explore 做完待決非空' '改為待決段為空即跳過' '只在 explore.md 待決非空時有事'; do assert_not_fixed "$s" "$REQ"; done
assert_not_fixed '待決非空就 `/grill`' "$OPSX_ROOT/docs/HANDOFF.md"

# --- 3.4 autopilot：不相依的一次全開，相依的等；有 open gate 不接 propose ---
assert_fixed 'Open every bucket-3 gate that does not depend on another at once, each as its own gate' "$FX/auto"
assert_fixed 'waits on' "$FX/auto"
assert_fixed 'While any gate is open, except a gate that quotes a user ruling (`## What to read`), do not continue to /opsx-workflow:propose' "$FX/auto"
assert_not_fixed 'Once 待決 is empty, propose comes next as usual' "$GRILL"

# --- 已定規則（board-column-owners settled-rules-list）：What to read 列 rules.md，規則推得出的直接成 D，沒有檔當作沒規則 ---
assert_fixed '`openspec/rules.md`' "$FX/read"
assert_fixed '依使用者既定規則' "$FX/read"
assert_fixed 'When the file does not exist, there are no settled rules' "$FX/read"
section "Classify before you ask" "$GRILL" > "$FX/classify"
assert_fixed 'A branch `openspec/rules.md` answers' "$FX/classify"
# 互動模式派的卡不套規則，跟 lead 一致（D20）
assert_fixed 'On an interactive card (dispatch mode `interactive`) the rules do not apply' "$FX/read"
# 第三級與合併類的分支不經規則，一律問使用者（D38）
assert_fixed 'Nor do the rules answer a branch that deploys, changes CI, touches secrets, spends money, speaks outside the team or merges' "$FX/read"

# --- 4.1 eval：待決空的 dev 卡照樣 grill ---
EV="$OPSX_ROOT/skills/grill/evals/evals.json"
python3 -I - "$EV" <<'PY' || fail "grill eval 1 is not empty-pending-still-grills"
import json, sys
e = {x["id"]: x for x in json.load(open(sys.argv[1]))["evals"]}[1]
assert e["name"] == "empty-pending-still-grills", e["name"]
a = " ".join(e["assertions"])
assert "no 待決" not in a and "No grill.md was written" not in a, a
for k in ("沒有待決", "questions.md", "不做匯入", "不做 CSV", "src/"):
    assert k in a, k
PY
assert_not_fixed 'empty-pending-stops' "$EV"

# --- board-driven-automation/subs/plan-skill-text specs/grill-core ---
section "What to read" "$GRILL" > "$FX/read2"
section "Classify before you ask" "$GRILL" > "$FX/classify2"
section "In autopilot" "$GRILL" > "$FX/auto2"
# Scenario：What to read 寫明重讀原文；跟派工指示衝突時不擇一
assert_fixed 're-read the original' "$FX/read2"
assert_fixed 'conflicts with the card'"'"'s `## 派工指示`' "$FX/read2"
assert_fixed 'do not pick one yourself' "$FX/read2"
# Scenario：第 1 桶要 grep specs 與測試；釘住的行為不自動採用
assert_fixed 'grep `openspec/specs/` and the tests' "$FX/classify2"
assert_fixed 'behavior pinned by `openspec/specs/` or an existing test' "$FX/auto2"

# --- grill-honor-inbox-rulings specs/grill-core：inbox 裡的使用者裁示視同父卡的 D ---
# Scenario：inbox 併入段裡的裁示（Examples：證據、併入段、一句話各一種寫法）
assert_fixed 'every `## 併入：` section' "$FX/read"
for k in '使用者裁示 12-10：' '使用者 <日期> 定' '使用者規則：'; do assert_fixed "$k" "$FX/read"; done
assert_fixed 'A ruling is not asked: treat it as a D the parent card already decided. Cite it in a D, never recommend the opposite, never put its opposite in 不做, and log it with `opsx log` tagged 已決定 and the text 「依使用者裁示：<原文>」.' "$FX/read"
assert_not_fixed 'never put it in 不做' "$FX/read"
# 排除型裁示留在不做；與裁示一致的不做不開 gate
assert_fixed 'A ruling that itself leaves something out (「不改 X」) stays in 不做, marked `（依使用者裁示）`, so propose carries it into Out of Scope.' "$FX/read"
assert_fixed '**Every 不做 item is a branch.** Confirm it with the user, even when it looks obvious. Leaving something out is a choice. A 不做 item that repeats a user ruling (`## What to read`) is not asked: it is written as a D that cites the ruling.' "$FX/reopen"
assert_fixed '| 不做 | 不改 bin/lib/log.sh（依使用者裁示） | no: it repeats a user ruling in inbox.md; written as a D that cites it |' "$FX/reopen"
assert_fixed 'except a 不做 item carried over from the parent card or one that repeats a user ruling, which follow `## Reopen 已知 and 不做`' "$FX/auto"
# 使用者維持裁示時不重複寫 D
assert_fixed 'When the user keeps the ruling, write no new D: add the line `  - gate <gate id>：維持` under the D that follows it.' "$FX/read"
assert_fixed 'turn it into its D (an answer that keeps a user ruling adds no D, `## What to read`)' "$FX/auto"
# 互動卡問裁示不標 Recommended：Steps 與 How to ask 也有例外
section "How to ask" "$GRILL" > "$FX/how"
assert_fixed 'the recommended one first, except a question that quotes a user ruling, which marks no option `(Recommended)` (`## What to read`)' "$FX/steps"
assert_fixed 'A question that quotes a user ruling (`## What to read`) marks no option `(Recommended)`.' "$FX/how"
# Scenario：agent 轉述的推測不算裁示
assert_fixed 'An agent'"'"'s guess about what the user wants, such as 「使用者可能希望…」, is not a ruling.' "$FX/read"
# Scenario：根因讓裁示看起來不必要（autopilot 寫 gate；互動卡用 AskUserQuestion，同樣不標建議）
assert_fixed 'In autopilot, open a decision gate whose 問題 quotes the ruling word for word, with no option marked `(Recommended)` and no `建議:` line.' "$FX/read"
assert_fixed 'On an interactive card, ask it with AskUserQuestion instead: quote the ruling word for word and mark no option `(Recommended)`.' "$FX/read"
assert_fixed 'While that gate is open, the ruling stands: write the D that follows it as usual, and the gate'"'"'s `預設:` line says the ruling is followed.' "$FX/read"
# D15：裁示 gate 不擋卡
assert_fixed 'That gate does not hold the card: go on to /opsx-workflow:propose with the D that follows the ruling, and when the user changes the ruling later, write the new D and redo propose from it.' "$FX/read"
assert_fixed 'In autopilot with a gate still open, except a gate that quotes a user ruling, write the Ds you have and stop.' "$FX/steps"
assert_fixed 'When the user changes the ruling, write a new D that names the old D-id it replaces, and add the line `  - 已被 D<n> 取代` under the old D, which keeps its id; never renumber.' "$FX/read"
assert_fixed '| 不做 | 不改 LIVE_AGENT（與 inbox 的使用者裁示相反） | yes, with no `(Recommended)` and no `建議:` (a gate in autopilot): it contradicts a user ruling in inbox.md |' "$FX/reopen"
assert_fixed 'except a gate that quotes a user ruling (`## What to read`): it marks no option `(Recommended)` and has no `建議:` line' "$FX/auto"
# Scenario：兩條裁示有日期／看不出先後；rules.md 規則與裁示相反不比日期、交使用者（D13）
assert_fixed 'When two rulings contradict each other, the later one wins, and the D'"'"'s 理由 line must quote both rulings.' "$FX/read"
assert_fixed 'A ruling'"'"'s date is the date in its sentence; without one, it is the time of the `## 派工指示` entry or the `## 併入：` heading it sits under, and a date without a year takes the latest year that does not put it after that time.' "$FX/read"
assert_not_fixed 'takes that time'"'"'s year' "$FX/read"
assert_fixed 'A rule in `openspec/rules.md` that contradicts a ruling is not settled by date: ask it the same way, with no `(Recommended)` and no `建議:`.' "$FX/read"
assert_not_fixed 'The same holds when a rule in `openspec/rules.md` contradicts a ruling' "$FX/read"
assert_fixed 'When you cannot tell which came later, do not write a D for that branch yet: ask it the same way, with no `(Recommended)` and no `建議:`, and in autopilot the gate'"'"'s `預設:` line says 等使用者選.' "$FX/read"
# Scenario：autopilot 自動採用一題／用自動採用當 tag
assert_fixed 'log it with `opsx log <slug> <your agent name> 自動採用 "<what you picked and why>" "<evidence>"`' "$FX/auto"
assert_not_fixed '`自動採用` is not a tag' "$FX/auto"
grep -E '^OPSX_TAGS=' "$OPSX_ROOT/bin/lib/log.sh" > "$FX/tags-auto"
assert_fixed ' 自動採用 ' "$FX/tags-auto"
assert_not_fixed 'and log one line in decisions.tsv' "$FX/auto"
grep -E '^OPSX_TAGS=' "$OPSX_ROOT/bin/lib/log.sh" > "$FX/tags"
assert_fixed ' 替你決定 ' "$FX/tags"

echo "ok grill-core"
