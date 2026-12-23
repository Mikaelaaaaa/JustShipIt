#!/usr/bin/env bash
# review skill：lead 在一次 review 裡多查的四件事，以及寫中間檔不用重導向。
# 驗收：openspec/changes/reflect-skill-rules/subs/review-rules/specs/review-lead-checks/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/review/SKILL.md"
assert_file "$SK"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
section() { awk -v h="## $1" 'index($0,h)==1{on=1;print;next} /^## (Step|Guardrails)/{on=0} on' "$SK"; }
STEP1="$FX/step1"; STEP2="$FX/step2"; STEP3="$FX/step3"; STEP5="$FX/step5"
section "Step 1" > "$STEP1"; section "Step 2" > "$STEP2"; section "Step 3" > "$STEP3"; section "Step 5" > "$STEP5"
for f in "$STEP1" "$STEP2" "$STEP3" "$STEP5"; do [ -s "$f" ] || fail "section missing: $f"; done

# 共用輸入改用 --output（正例）
assert_fixed 'git diff --output=<scratch>/review-<slug>-diff.txt <range>' "$STEP1"
assert_fixed 'git diff --name-only --output=<scratch>/review-<slug>-files.txt <range>' "$STEP1"
assert_fixed 'git log --oneline --output=<scratch>/review-<slug>-commits.txt <range>' "$STEP1"
assert_fixed 'with `git diff -U999999 --output=<scratch>/base-<n>.diff <remote>/main -- <path>`' "$STEP2"
# 不留重導向寫法（反例）：Step 1 的指令區塊沒有任何一行用 > 寫檔
BLOCK="$FX/block"; awk '/^```bash/{on=1;next} /^```/{on=0} on' "$STEP1" > "$BLOCK"
[ -s "$BLOCK" ] || fail "Step 1 少指令區塊"
! grep -qE '[[:space:]]>>?[[:space:]]' "$BLOCK" || fail "Step 1 指令區塊還有 > 重導向"
assert_fixed 'never with `>`, which dontAsk denies in autopilot' "$STEP1"

# D 的前提失效時開 decision gate（正例與反例）
assert_fixed 'Agent A also checks, for each D, whether its 理由 still holds and whether a trigger named in design.md Risks has already happened in this diff' "$STEP2"
assert_fixed 'When a D'"'"'s 理由 no longer holds or its Risks trigger has happened, write a `type: decision` gate that asks whether to change that D; do not only list it in Consider or open a card. While every D'"'"'s 理由 and triggers still hold, no gate is written for it.' "$STEP3"

# 以已接受的取捨駁回要點名那個情況
assert_fixed 'A finding dismissed as an accepted trade-off needs a D or Risks line that names this very situation; when the cited line covers only a broader or different case, the finding goes to Consider.' "$STEP3"

# 共用檔使用者沒查完時 lead 收尾
assert_fixed 'When an `UNCHECKED:` line is a user of a shared file this change modified, check it yourself before writing report.md; when you cannot finish, name that file in your final reply. Other `UNCHECKED:` lines are only copied.' "$STEP3"

# agent 不自己接受 Consider
assert_fixed 'No agent writes `· 接受` on a Consider item, whatever it judges the item to be; only the user'"'"'s answer, written back by `../babysit/SKILL.md` step 1, adds it.' "$STEP5"
