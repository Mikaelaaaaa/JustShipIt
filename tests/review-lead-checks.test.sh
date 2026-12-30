#!/usr/bin/env bash
# review skill：lead 在一次 review 裡多查的四件事，以及寫中間檔不用重導向。
# 驗收：openspec/changes/reflect-skill-rules/subs/review-rules/specs/review-lead-checks/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/review/SKILL.md"
assert_file "$SK"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
# 同一行裡 $2 在 $3 之前
assert_before() { # assert_before <file> <先> <後> <訊息>
  local r; r="$(awk -v a="$2" -v b="$3" 'BEGIN{r="no"} { i = index($0, a); j = index($0, b); if (i > 0 && j > 0 && i < j) r="yes" } END{print r}' "$1")"
  assert_eq "$r" yes "$4"
}
section() { awk -v h="## $1" 'index($0,h)==1{on=1;print;next} /^## (Step|Guardrails)/{on=0} on' "$SK"; }
STEP1="$FX/step1"; STEP2="$FX/step2"; STEP3="$FX/step3"; STEP5="$FX/step5"
section "Step 1" > "$STEP1"; section "Step 2" > "$STEP2"; section "Step 3" > "$STEP3"; section "Step 5" > "$STEP5"
for f in "$STEP1" "$STEP2" "$STEP3" "$STEP5"; do [ -s "$f" ] || fail "section missing: $f"; done

# 共用輸入改用 --output（正例）
assert_fixed 'git diff --output=<scratch>/review-<slug>-diff.txt <base>..HEAD' "$STEP1"
assert_fixed 'git diff --name-only --output=<scratch>/review-<slug>-files.txt <base>..HEAD' "$STEP1"
assert_fixed 'git log --oneline --output=<scratch>/review-<slug>-commits.txt <base>..HEAD' "$STEP1"
assert_fixed 'with `git diff -U999999 --output=<scratch>/base-<n>.diff <base> -- <path>`' "$STEP2"
# 不留重導向寫法（反例）：Step 1 的指令區塊沒有任何一行用 > 寫檔
BLOCK="$FX/block"; awk '/^```bash/{on=1;next} /^```/{on=0} on' "$STEP1" > "$BLOCK"
[ -s "$BLOCK" ] || fail "Step 1 少指令區塊"
# 先拿掉 <range> 這類佔位符（裡面的 > 不是重導向），剩下的任何 > 都是重導向，有沒有空白都算
has_redir() { sed -E 's/<[^<>]*>//g' "$1" | grep -qE '>'; }
! has_redir "$BLOCK" || fail "Step 1 指令區塊還有 > 重導向"
# 檢查本身抓得到沒空白的寫法，也不把佔位符與 --output= 當成重導向
printf 'git diff <range> >out\n' > "$FX/redir1"; has_redir "$FX/redir1" || fail "重導向檢查抓不到 >out"
printf 'git log>>out\n' > "$FX/redir2"; has_redir "$FX/redir2" || fail "重導向檢查抓不到 >>out"
printf 'git diff --output=<scratch>/a.txt <range>\n' > "$FX/redir3"; ! has_redir "$FX/redir3" || fail "重導向檢查誤抓佔位符或 --output="
assert_fixed 'never with `>`, which dontAsk denies in autopilot' "$STEP1"

# D 的前提失效時開 decision gate（正例與反例）
assert_fixed 'Agent A also checks, for each D, whether its 理由 still holds and whether a trigger named in design.md Risks has already happened in this diff' "$STEP2"
# 前提失效不是 MUST_FIX：Agent A 另列，不回 apply
assert_fixed 'and lists each such D under `D_PREMISE:` with the D-id and the evidence, never as a BUG or MUST_FIX finding.' "$STEP2"
! grep -qF 'reports each such D as a MUST_FIX finding against that D' "$STEP2" || fail "D 前提失效不能再記成 MUST_FIX"
# 已承認的取捨不報，但 Risks 觸發條件已發生的不算
assert_fixed 'Do not flag trade-offs design.md already acknowledges, unless the trigger its Risks line names has already happened in this diff: that one goes under `D_PREMISE:`.' "$STEP2"
assert_fixed 'D_PREMISE:                    # agent A only' "$STEP2"
assert_fixed 'When a D'"'"'s 理由 no longer holds or its Risks trigger has happened, write a `type: decision` gate that asks whether to change that D; do not only list it in Consider or open a card. While every D'"'"'s 理由 and triggers still hold, no gate is written for it.' "$STEP3"
# lead 先查證再開 gate（D43）
assert_fixed 'When Agent A lists a D under `D_PREMISE:`, first read the file:line it cites yourself; when what you read does not confirm that the 理由 no longer holds or that the trigger has happened, put it in Consider and write no gate.' "$STEP3"
assert_before "$STEP3" 'first read the file:line it cites yourself' 'write a `type: decision` gate that asks whether to change that D' "先查證再開 gate"
# gate 交使用者：沒有建議、不回 apply；答了之後寫成新 D，要改程式才加 R task
assert_fixed 'A broken premise is not a MUST_FIX and is not sent back to `/opsx-workflow:apply`: the gate is the only thing written for it.' "$STEP3"
# 只有使用者定的 D 才開沒有建議的題；其他 D 照一般 decision gate（D71）
assert_fixed 'When that D is a user'"'"'s Dn, as `../logic-map/SKILL.md` defines it, only the user can overturn it: write that gate with no `建議:` line and no `(Recommended)` option, so the coordinator does not answer it and it waits for the user. Any other D (agent 自定, decided or judged by the coordinator, or with a `自動採用：` line) gets an ordinary decision gate with a `建議:` line and its first option marked `(Recommended)`, which the coordinator may answer.' "$STEP3"
! grep -qF 'The D was the user'"'"'s call, so the user decides' "$STEP3" || fail "不能再把每條 D 都當成使用者定的"
assert_fixed 'Once it is answered, write the answer into design.md as a new D, in the shape `../babysit/SKILL.md` step 1 writes a ruling, and when the answer asks for a code change, add an R task for it under `## R<N>. review 退回` in tasks.md.' "$STEP3"

# 以已接受的取捨駁回要點名那個情況
assert_fixed 'A finding dismissed as an accepted trade-off needs a D or Risks line that names this very situation; when the cited line covers only a broader or different case, the finding goes to Consider.' "$STEP3"

# 共用檔使用者沒查完時 lead 收尾
assert_fixed 'When an `UNCHECKED:` line is a user of a shared file this change modified, check it yourself before writing report.md; when you cannot finish, name that file in your final reply. Other `UNCHECKED:` lines are only copied.' "$STEP3"
# lead 查完的行不留在沒查完，改寫查的結果（D57）
assert_fixed 'A line you checked to the end does not go under `### 沒查完`: write what you read and found under `## Ledger` instead.' "$STEP3"

# agent 不自己接受 Consider
assert_fixed 'No agent writes `· 接受` on a Consider item, whatever it judges the item to be; only the user'"'"'s answer, written back by `../babysit/SKILL.md` step 1, adds it.' "$STEP5"
