#!/usr/bin/env bash
# 主流程每一站結尾自己接下一站：六個 SKILL.md 指向 references/continue.md，continue.md 列齊銜接與停下規則。
# 只證明規則寫在對的地方、沒被反向改寫；agent 守不守由 eval 驗。對應 openspec/changes/skill-chain/specs/skill-chain。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
CONT="$OPSX_ROOT/references/continue.md"
assert_file "$CONT"

assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$(dirname "$2")")/$(basename "$2")"; }

check_node() { # check_node <skill> <next-command>
  local sk="$OPSX_ROOT/skills/$1/SKILL.md"
  assert_file "$sk"
  grep -F -- '../../references/continue.md' "$sk" | grep -qF -- "$2" \
    || fail "no single line in $1/SKILL.md has both continue.md and '$2'"
}
check_node explore '/opsx-workflow:grill <slug>'
check_node explore '/opsx-workflow:propose <slug>'
check_node grill '/opsx-workflow:propose <slug>'
check_node propose '/opsx-workflow:apply <name>'
check_node apply '/opsx-workflow:review <slug>'
check_node review '/opsx-workflow:pr <slug>'
check_node pr '/opsx-workflow:babysit <slug>'

assert_not_grep 'Do not run the review yourself' "$OPSX_ROOT/skills/apply/SKILL.md"

# feature session：babysit 停在等合併時先跑 opsx next，印出指令就接著做（apply-fanout session-dispatch）
awk '/^\| babysit /{f=1} f' "$CONT" | grep -qF 'opsx next' || fail "continue.md 的 babysit 列之後要寫 feature session 跑 opsx next"
# 停在等你審也一樣：沒人會再叫這個 pane
grep -F "A feature session (" "$CONT" | grep -qF "stops at 等你審 after pr, or at \"waiting for merge\" after babysit, run \`opsx next\`" || fail "continue.md 要寫 feature session 停在等你審時也跑 opsx next"
# feature session 收到 [<slug>] stop：未 commit 的改動先在那張的 branch 做 wip: commit，worktree 乾淨才切 branch，跑 opsx next 接下一張
stop_line="$(awk '/^\| babysit /{f=1} f' "$CONT" | grep -F '`[<slug>] stop`')"
[ -n "$stop_line" ] || fail "continue.md 的 feature session 段要寫收到 [<slug>] stop 怎麼做"
printf '%s' "$stop_line" | grep -qF 'leave it in the worktree' && fail "半成品留在 worktree 會被帶到下一張的 branch：$stop_line"
for w in '`wip:` commit' '[no-change]' 'clean' 'opsx next' 'opsx dispatch <slug>' 'git reset --soft HEAD^'; do
  printf '%s' "$stop_line" | grep -qF -- "$w" || fail "收到 [<slug>] stop 那段要提到 ${w}：$stop_line"
done

for row in '| explore | `/opsx-workflow:grill <slug>`' '| explore | `/opsx-workflow:propose <slug>`' '| grill | `/opsx-workflow:propose <slug>`' \
           '| propose | `/opsx-workflow:apply <slug>`' '| apply | `/opsx-workflow:review <slug>`' '| review | `/opsx-workflow:pr <slug>`' \
           '| pr | `/opsx-workflow:apply <slug>`' '| pr | stop（等你審）' '| 等你審 | `/opsx-workflow:babysit <slug>`' '| babysit | stop'; do
  assert_fixed "$row" "$CONT"
done
assert_fixed 'status: open' "$CONT"
assert_fixed 'condition in the table is not met' "$CONT"
assert_fixed 'Merging is never part of this chain' "$CONT"
# 等你審不是 gate，也不會自己接 babysit
assert_fixed '等你審 is not a gate.' "$CONT"
! grep -qF '| pr | `/opsx-workflow:babysit' "$CONT" || fail "pr 做完不能直接接 babysit"

# Stop hook 強制下一站（stop-hook-chain）：規則寫在 continue.md，babysit 每次 pass 留標記讓 hook 放行
assert_fixed '要不要接' "$CONT"
assert_fixed 'Stop hook' "$CONT"
assert_fixed 'babysit: <ISO time>' "$OPSX_ROOT/skills/babysit/SKILL.md"
