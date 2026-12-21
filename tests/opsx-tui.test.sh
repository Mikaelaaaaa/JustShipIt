#!/usr/bin/env bash
# opsx tui：從任一 agent 的 herdr pane（Claude 或 Codex）開同一個看板 TUI pane；herdr 叫不起來時把原因印出來（specs/board-agent-views「從 Codex 開啟 TUI」）。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr
export OPSX_FAKE_LOG="$FX/herdr.log"; : > "$OPSX_FAKE_LOG"
export HERDR_BIN_PATH="$FX/fakebin/herdr"
printf '{"result":{"panes":[{"agent":"codex","pane_id":"w1:p3","tab_id":"w1:t1","workspace_id":"w1"}]}}\n' > "$FX/panes.json"
export OPSX_TEST_HERDR_PANES="$FX/panes.json"

# Scenario Codex 開啟共用看板：Codex 的 pane 跑 opsx tui，在它右邊開看板 pane
out="$(HERDR_ENV=1 HERDR_PANE_ID=w1:p3 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 opsx tui 2>&1)"; assert_eq "$?" 0 "opsx tui: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
plugin pane open --plugin opsx-board --entrypoint board --placement split --direction right --target-pane w1:p3 --focus" "從 Codex pane 開看板"

# Scenario 已開就 focus：本 tab 有 label 為 opsx、前景行程是看板的 pane，opsx tui 查它的前景行程後只 focus
printf '{"result":{"panes":[{"agent":"codex","pane_id":"w1:p3","tab_id":"w1:t1","workspace_id":"w1"},{"label":"opsx","pane_id":"w1:p7","tab_id":"w1:t1","workspace_id":"w1"}]}}\n' > "$FX/panes.json"
export OPSX_TEST_PROCESS_INFO="$OPSX_ROOT/tests/fakes/herdr-samples/process-info-board.json"
: > "$OPSX_FAKE_LOG"
out="$(HERDR_ENV=1 HERDR_PANE_ID=w1:p3 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 opsx tui 2>&1)"; assert_eq "$?" 0 "opsx tui 已開: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p7
plugin pane focus w1:p7" "已有看板 pane：查前景行程後只 focus"
unset OPSX_TEST_PROCESS_INFO

# specs/board-tui-fixes「看板 pane 改過名（正例）」：本 tab 的看板 pane 改名成 board2，照前景行程認出來，只 focus 不另開
printf '{"result":{"panes":[{"agent":"codex","pane_id":"w1:p3","tab_id":"w1:t1","workspace_id":"w1"},{"label":"board2","pane_id":"w1:p8","tab_id":"w1:t1","workspace_id":"w1"},{"label":"board2","pane_id":"w1:p9","tab_id":"w1:t2","workspace_id":"w1"}]}}\n' > "$FX/panes.json"
export OPSX_TEST_PROCESS_INFO_DIR="$FX/process-info"; mkdir -p "$OPSX_TEST_PROCESS_INFO_DIR"
cp "$OPSX_ROOT/tests/fakes/herdr-samples/process-info-board.json" "$OPSX_TEST_PROCESS_INFO_DIR/w1:p8.json"
: > "$OPSX_FAKE_LOG"
out="$(HERDR_ENV=1 HERDR_PANE_ID=w1:p3 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 opsx tui 2>&1)"; assert_eq "$?" 0 "opsx tui 改過名: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p8
plugin pane focus w1:p8" "改過名的看板 pane：查前景行程後只 focus，不查自己、不查別的 tab"
# 改過名但前景不是看板（shell）：查過後照樣開新的
cp "$OPSX_ROOT/tests/fakes/herdr-samples/process-info-shell.json" "$OPSX_TEST_PROCESS_INFO_DIR/w1:p8.json"
: > "$OPSX_FAKE_LOG"
out="$(HERDR_ENV=1 HERDR_PANE_ID=w1:p3 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 opsx tui 2>&1)"; assert_eq "$?" 0 "opsx tui 改名非看板: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p8
plugin pane open --plugin opsx-board --entrypoint board --placement split --direction right --target-pane w1:p3 --focus" "改過名但不是看板：開新的"
unset OPSX_TEST_PROCESS_INFO_DIR
printf '{"result":{"panes":[{"agent":"codex","pane_id":"w1:p3","tab_id":"w1:t1","workspace_id":"w1"}]}}\n' > "$FX/panes.json"

# 不接受參數
: > "$OPSX_FAKE_LOG"
out="$(HERDR_ENV=1 HERDR_PANE_ID=w1:p3 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 opsx tui x 2>&1)" && fail "opsx tui x 要失敗"
echo "$out" | grep -q "不接受參數" || fail "多給參數要說不接受: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "多給參數不叫 herdr"

# Scenario 不在 herdr pane 裡跑 opsx tui（反例）：HERDR_ENV 沒有值，說要在 herdr pane 裡跑，退出碼 2，不叫 herdr
: > "$OPSX_FAKE_LOG"
out="$(HERDR_PANE_ID=w1:p3 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 opsx tui 2>&1)"; rc=$?
assert_eq "$rc" 2 "不在 herdr pane 退出碼"
assert_eq "$out" "opsx: tui: 不在 herdr pane 裡。先開 herdr，在 herdr pane 裡跑 opsx tui" "不在 herdr pane 的訊息"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "不在 herdr pane 不叫 herdr"

# Scenario herdr 無法啟動 TUI：herdr 本身失敗，印出 herdr 的錯誤
out="$(HERDR_BIN_PATH="$FX/failbin/herdr" HERDR_ENV=1 HERDR_PANE_ID=w1:p3 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 opsx tui 2>&1)" && fail "herdr 失敗要失敗"
echo "$out" | grep -q "herdr: test isolation" || fail "要印出 herdr 的錯誤: $out"

echo ok
