#!/usr/bin/env bash
# coordinate 每輪用這輪開頭讀到的看板資料算協調者待辦、一件記一行 todo，不為它多跑一次 collect；沒有待辦什麼都不送。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/coordinator-todo/specs/coordinator-todo/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"

printf '{}' > "$DISP"
export OPSX_TEST_COORDINATOR_UP=1
fake_channel "$FX/chan.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
cp "$FX/chan.json" "$OPSX_STATE_DIR/coordinator-channel.json"
mkcard a
A="$R/openspec/changes/a"
collects() { grep -c '^opsx collect' "$OPSX_FAKE_LOG" || true; }

# ========== 一輪只跑一次 collect（正例）==========
printf '## g1\ntype: decision\nstatus: open\n問題: 用哪個欄位\n建議: A\n' > "$A/gates.md"
cards '[{"slug":"a","section":"等待中","waiting":{"type":"等待決定","gate_id":"g1","question":"用哪個欄位","recommended":"A","options":[],"items":[],"needs":null,"by":null,"waits_on":null,"action":null}}]'
round || fail "rc：$(cat "$FX/out")"
assert_eq "$(collects)" 1 "一輪只跑一次 collect：$(cat "$OPSX_FAKE_LOG")"
grep -qE ' todo demo/a g1 judge$' "$LOG" || fail "log 要有 todo demo/a g1：$(cat "$LOG")"

# ========== 沒有待辦不叫任何人（反例）==========
rm "$A/gates.md"
cards '[{"slug":"a","section":"等待中"}]'
round || fail "rc：$(cat "$FX/out")"
assert_eq "$(collects)" 1 "沒有待辦也只跑一次 collect"
! grep -qE '^[0-9-]+ [0-9:]+ todo ' "$LOG" || fail "沒有待辦不記 todo：$(cat "$LOG")"
# 協調者開著時照樣探測頻道，探測行的內文是空的
! grep -qE '^channel [^ ]+ .' "$OPSX_FAKE_LOG" || fail "沒有待辦不送 channel：$(cat "$OPSX_FAKE_LOG")"

echo "coordinate-todo ok"
