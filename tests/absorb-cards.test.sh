#!/usr/bin/env bash
# references/absorb-cards.md：把進行中的卡併成一張的步驟，以及讀它的兩個入口。
# 驗收：openspec/changes/reflect-skill-rules/subs/absorb-cards/specs/absorb-cards/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
REF="$OPSX_ROOT/references/absorb-cards.md"
assert_file "$REF"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }

# 五個步驟依序寫出（正例）
prev=0
for h in '## 1. 決定併入順序' '## 2. 先套測試再套程式' '## 3. 併 design 與 spec' '## 4. 證明來源分支是目標分支的祖先' '## 5. 檢查一張卡寫、另一張卡讀的狀態'; do
  n="$(grep -nF -- "$h" "$REF" | head -1 | cut -d: -f1)"
  [ -n "$n" ] || fail "absorb-cards.md 少「$h」"
  [ "$n" -gt "$prev" ] || fail "「$h」順序不對"
  prev="$n"
done
assert_fixed 'git merge-base --is-ancestor <來源 sha> <目標分支>' "$REF"
assert_fixed '各卡自己的測試都綠，缺陷仍可能在卡與卡之間' "$REF"

# 不是新 skill（反例）
[ ! -e "$OPSX_ROOT/skills/absorb-cards" ] || fail "absorb-cards 不該是 skill"

# 帶 --in-progress 要讀（正例）
READ_LINE='Before running `opsx merge-card --in-progress`, Read `../../references/absorb-cards.md` and follow it.'
assert_fixed "$READ_LINE" "$OPSX_ROOT/skills/apply/SKILL.md"
assert_fixed "$READ_LINE" "$OPSX_ROOT/skills/lead/SKILL.md"
# apply 那段要在「When the main change has subs/」之前
a="$(grep -nF -- "$READ_LINE" "$OPSX_ROOT/skills/apply/SKILL.md" | head -1 | cut -d: -f1)"
b="$(grep -nF '## When the main change has subs/' "$OPSX_ROOT/skills/apply/SKILL.md" | head -1 | cut -d: -f1)"
[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || fail "apply 的 Read 要在 When the main change has subs/ 之前"

# 一般併卡不用讀（反例）：explore 步驟 1 併重複卡那段不提這份檔
STEP1="$FX/step1"; grep -F 'Step 1 also checks for a duplicate' "$OPSX_ROOT/skills/explore/SKILL.md" > "$STEP1"
[ -s "$STEP1" ] || fail "explore 少步驟 1 的重複卡段"
! grep -qF 'absorb-cards.md' "$STEP1" || fail "explore 步驟 1 不該要求讀 absorb-cards.md"
