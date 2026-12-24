#!/usr/bin/env bash
# opsx answer 在派出去的卡的 pane 裡沒帶 --by 時拒絕：不帶 --by 的答案記成「你」，協調者會當成使用者裁示。
# 驗收：openspec/changes/open-tasks-hidden-by-mr/subs/user-rulings-integrity/specs/user-ruling-integrity/spec.md「pane 裡的 opsx answer 要寫明是誰答的」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"

R="$(mk_repo Acmecorp-AI)"; C="$R/openspec/changes/x"; mk_change "$R" x; mkdir -p "$OPSX_STATE_DIR"
printf '## 1\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
gate() { printf '## g\ntype: decision\nstatus: open\n問題: 快取放哪\n建議: 檔案\n' > "$C/gates.md"; : > "$C/decisions.tsv"; }
cd "$R"

# 在 agent pane 的環境裡（dispatch 的 claude 帶 OPSX_CARD）沒帶 --by：拒絕，gate 與 decisions.tsv 不動
gate
OPSX_CARD=x opsx answer x --gate g 照建議 2> "$FX/err" && fail "pane 裡沒帶 --by 要拒絕"
assert_grep '^status: open$' "$C/gates.md"
assert_eq "$(cat "$C/decisions.tsv")" "" "被拒時 decisions.tsv 不變"
assert_grep '--by' "$FX/err"

# pane 裡帶 --by claude：照常答，記成 claude
gate
OPSX_CARD=x opsx answer x --gate g --by claude 照建議 > /dev/null || fail "pane 裡帶 --by 要照常答"
assert_grep '^status: answered$' "$C/gates.md"
assert_eq "$(tail -1 "$C/decisions.tsv" | cut -f2)" claude "帶 --by claude 記成 claude"

# pane 裡用 --by 冒充使用者或系統：拒絕
gate
OPSX_CARD=x opsx answer x --gate g --by 你 照建議 2> "$FX/by-err" && fail "--by 你 要拒絕"
# 拒收訊息不教 agent 改寫成 coordinator（D33）
assert_grep 'claude' "$FX/by-err"
grep -q coordinator "$FX/by-err" && fail "拒收訊息不該列 coordinator"
OPSX_CARD=x opsx answer x --gate g --by 系統 照建議 2> /dev/null && fail "--by 系統 要拒絕"
assert_grep '^status: open$' "$C/gates.md"

# 不在 agent pane（看板、協調者 session）：照舊記成你
gate
opsx answer x --gate g 照建議 > /dev/null || fail "看板答題要照常"
assert_grep '^status: answered$' "$C/gates.md"
assert_eq "$(tail -1 "$C/decisions.tsv" | cut -f2)" 你 "看板答題記成你"

# --by coordinator 照舊記成協調者
gate
opsx answer x --gate g --by coordinator 照建議 > /dev/null || fail "--by coordinator 要照常"
assert_eq "$(tail -1 "$C/decisions.tsv" | cut -f2-3)" $'協調者\t已決定' "--by coordinator 記成協調者"
echo ok
