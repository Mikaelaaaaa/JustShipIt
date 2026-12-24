#!/usr/bin/env bash
# 七個 skill 的「Steps in TodoWrite」那段：沒有 TodoWrite 時步驟清單寫在回覆，最後列出每個 skip。
# 驗收：openspec/changes/reflect-skill-rules/subs/archive-pr-todo-rules/specs/todo-list-fallback/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
FALLBACK='When the session has no TodoWrite, keep the list in your reply as `../../references/harness-claude-code.md` says, and end your last reply with every `skip: <reason>`.'
# 每個 skill 只取「Steps in TodoWrite」那段；apply 沒有那個標題，取步驟 3 的段落。退路寫在別段不算
steps_para() { # steps_para <skill> <out>
  local sk="$OPSX_ROOT/skills/$1/SKILL.md"
  assert_file "$sk"
  if [ "$1" = apply ]; then
    awk 'index($0,"### 3. ")==1{on=1;next} on && /^#/{on=0} on' "$sk" > "$2"
  else
    grep -F '**Steps in TodoWrite.**' "$sk" > "$2"
  fi
  [ -s "$2" ] || fail "$1 找不到 Steps in TodoWrite 那段"
}
# Examples 表的每一列
for s in review pr archive apply explore grill propose; do
  steps_para "$s" "$FX/$s.para"
  grep -qF -- "$FALLBACK" "$FX/$s.para" || fail "$s 的 Steps in TodoWrite 那段少沒有 TodoWrite 時的退路"
done
# 有 TodoWrite 時照舊（反例）：原本要放進 TodoWrite、跳過寫 skip 的規定還在同一段
for s in review pr archive explore propose; do
  grep -qF 'put this skill'"'"'s steps into TodoWrite verbatim; a step you will not do stays in the list as `skip: <reason>`, never deleted.' "$FX/$s.para" || fail "$s 的 TodoWrite 原句不見了"
done
grep -qF 'put the numbered steps in `## Steps` into TodoWrite verbatim' "$FX/grill.para" || fail "grill 的 TodoWrite 原句不見了"
grep -qF 'Put the playbook'"'"'s steps into TodoWrite verbatim' "$FX/apply.para" || fail "apply 的 TodoWrite 原句不見了"
# 段落擷取本身要分得出「寫在別段」：把退路句搬到檔尾的 fixture 必須抓不到
printf '**Steps in TodoWrite.** First action after loading: put this skill'"'"'s steps into TodoWrite verbatim.\n\nOther section. %s\n' "$FALLBACK" > "$FX/moved.md"
grep -F '**Steps in TodoWrite.**' "$FX/moved.md" > "$FX/moved.para"
! grep -qF -- "$FALLBACK" "$FX/moved.para" || fail "段落擷取沒分出退路寫在別段"
# 退路指向的 reference 真的有那一列
grep -qF 'Use `TodoWrite` if the session offers it. Otherwise keep the list in your reply' "$OPSX_ROOT/references/harness-claude-code.md" || fail "harness-claude-code.md 少 todolist 那列"
