#!/usr/bin/env bash
# pr 4b：開著的 MR 標題蓋不住分支內容時，用 opsx mr-update --title 同時換標題與描述。
# 驗收：openspec/changes/reflect-skill-rules/subs/archive-pr-todo-rules/specs/mr-description-update/spec.md「開著的 MR 改標題」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/pr/SKILL.md"
assert_file "$SK"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
S4B="$FX/s4b"; grep -E '^4b\. ' "$SK" > "$S4B"
[ -s "$S4B" ] || fail "pr 少步驟 4b"

# 標題蓋不住就帶 --title（正例）
assert_fixed 'When the open MR'"'"'s title no longer covers what the branch holds, run `opsx mr-update <slug> --title "<title>"` instead: it replaces the title and the description together and reads both back.' "$S4B"
# 標題還適用就不帶（反例）：原本不帶 --title 的寫法還在
assert_fixed 'run `opsx mr-update <slug>` without `--title`, on GitLab and GitHub alike' "$S4B"
assert_fixed 'While the title still covers the branch, leave `--title` out.' "$S4B"
