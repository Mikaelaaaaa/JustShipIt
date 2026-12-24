#!/usr/bin/env bash
# pr 4b：標題先單獨判斷，蓋不住分支內容時用 opsx mr-update --title 同時換標題與描述，保留 Draft: 與票號開頭。
# 驗收：openspec/changes/reflect-skill-rules/subs/archive-pr-todo-rules/specs/mr-description-update/spec.md「開著的 MR 改標題」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/pr/SKILL.md"
assert_file "$SK"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
S4B="$FX/s4b"; grep -E '^4b\. ' "$SK" > "$S4B"
[ -s "$S4B" ] || fail "pr 少步驟 4b"

TITLE_RULE='When the open MR'"'"'s title no longer covers what the branch holds, run `opsx mr-update <slug> --title "<title>"`: it replaces the title and the description together and reads both back.'
PAIRS='compare the (編號, 對應測試) pairs of its `## Changes` rows'

# 標題蓋不住就帶 --title（正例）：標題的判斷在配對比對之前，配對一樣也照帶
assert_fixed "$TITLE_RULE" "$S4B"
assert_fixed 'Decide the title first, on its own, before comparing anything:' "$S4B"
assert_fixed 'This holds even when the (編號, 對應測試) pairs below are the same.' "$S4B"
before="$(awk -v a="$TITLE_RULE" -v b="$PAIRS" '{ i = index($0, a); j = index($0, b); print (i > 0 && j > 0 && i < j) ? "yes" : "no" }' "$S4B")"
assert_eq "$before" yes "標題的判斷要寫在配對比對之前"
# 換標題時保留目前標題開頭的 Draft: 與票號
assert_fixed 'Keep the `Draft:` and the `[XXX-n]` ticket number that start the current title at the start of the new one, in the same order.' "$S4B"
# 標題還適用就不帶（反例）：原本不帶 --title 的寫法還在
assert_fixed 'run `opsx mr-update <slug>` without `--title`, on GitLab and GitHub alike' "$S4B"
assert_fixed 'While the title still covers the branch, leave `--title` out' "$S4B"
# 舊的「配對一樣就沒事」不能擋住標題：不留「instead」那種只在配對不同時才走的寫法
! grep -qF 'reads it back. When the open MR'"'"'s title no longer covers what the branch holds, run `opsx mr-update <slug> --title "<title>"` instead' "$S4B" || fail "標題的判斷還藏在配對比對之後"
