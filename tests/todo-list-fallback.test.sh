#!/usr/bin/env bash
# 七個 skill 的「Steps in TodoWrite」那段：沒有 TodoWrite 時步驟清單寫在回覆，最後列出每個 skip。
# 驗收：openspec/changes/reflect-skill-rules/subs/archive-pr-todo-rules/specs/todo-list-fallback/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
FALLBACK='When the session has no TodoWrite, keep the list in your reply as `../../references/harness-claude-code.md` says, and end your last reply with every `skip: <reason>`.'
# Examples 表的每一列
for s in review pr archive apply explore grill propose; do
  sk="$OPSX_ROOT/skills/$s/SKILL.md"
  assert_file "$sk"
  grep -qF -- "$FALLBACK" "$sk" || fail "$s 少沒有 TodoWrite 時的退路"
done
# 有 TodoWrite 時照舊（反例）：原本要放進 TodoWrite、跳過寫 skip 的規定還在
for s in review pr archive explore propose; do
  grep -qF 'put this skill'"'"'s steps into TodoWrite verbatim; a step you will not do stays in the list as `skip: <reason>`, never deleted.' "$OPSX_ROOT/skills/$s/SKILL.md" || fail "$s 的 TodoWrite 原句不見了"
done
grep -qF 'put the numbered steps in `## Steps` into TodoWrite verbatim' "$OPSX_ROOT/skills/grill/SKILL.md" || fail "grill 的 TodoWrite 原句不見了"
grep -qF 'Put the playbook'"'"'s steps into TodoWrite verbatim' "$OPSX_ROOT/skills/apply/SKILL.md" || fail "apply 的 TodoWrite 原句不見了"
# 退路指向的 reference 真的有那一列
grep -qF 'Use `TodoWrite` if the session offers it. Otherwise keep the list in your reply' "$OPSX_ROOT/references/harness-claude-code.md" || fail "harness-claude-code.md 少 todolist 那列"
