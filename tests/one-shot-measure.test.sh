#!/usr/bin/env bash
# 一次性協調者的 token 量測 script：三種固定情境各起一次 claude -p，印 usage 加總，任一超過 10000 非 0 結束。這裡用 fake claude。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/one-shot-judge-wake/specs/coordinator-one-shot/spec.md「token 實測由使用者跑」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fake_oneshot
C="$OPSX_FAKE_CLAUDE_DIR"; rm -f "$C/hold"
SCRIPT="$OPSX_ROOT/scripts/measure-one-shot.sh"
# usage <檔> <加總>：fake claude 印的結果
usage() { printf '{"type":"result","is_error":false,"result":"x","usage":{"input_tokens":%d,"output_tokens":100,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}\n' $(($2 - 100)) > "$1"; }

# ========== 三種情境都在上限內（正例）==========
usage "$C/out" 4000
bash "$SCRIPT" > "$FX/out" 2>&1; rc=$?
assert_eq "$rc" 0 "都在上限內結束碼 0：$(cat "$FX/out")"
assert_eq "$(grep -c . "$FX/out")" 3 "印三行：$(cat "$FX/out")"
for s in 1-judge 3-judge red-report; do
  grep -qE "^$s	4000$" "$FX/out" || fail "要有 $s 與 4000：$(cat "$FX/out")"
done
assert_eq "$(grep -c . "$C/calls")" 3 "fake claude 起三次"
# 每種情境的 prompt 帶到該情境的 judge 待辦：3-judge 有三題，red-report 是紅燈那題
assert_eq "$(grep -c '^todo：' "$C/stdin.2")" 3 "3-judge 的 prompt 有三題：$(cat "$C/stdin.2")"
grep -q '^todo：red-report/kb-export	red1	judge	' "$C/stdin.3" || fail "red-report 的 prompt 有紅燈那題：$(cat "$C/stdin.3")"

# ========== 有一種超過就失敗（反例）==========
rm -f "$C/calls" "$C"/stdin.*
usage "$C/out.2" 11000
bash "$SCRIPT" > "$FX/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] || fail "有一種超過要非 0 結束：$(cat "$FX/out")"
grep -qE "^3-judge	11000" "$FX/out" || fail "輸出要有 3-judge 與 11000：$(cat "$FX/out")"

# ========== 沒登入：is_error 且 usage 全 0 要失敗，印 result 與 exit code（反例）==========
rm -f "$C/calls" "$C"/stdin.* "$C/out.2"
printf '%s\n' '{"type":"result","is_error":true,"result":"Not logged in · Please run /login","usage":{"input_tokens":0,"output_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}' > "$C/out"
echo 1 > "$C/rc"
bash "$SCRIPT" > "$FX/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] || fail "is_error 要非 0 結束：$(cat "$FX/out")"
assert_eq "$(grep -c 'Not logged in' "$FX/out")" 3 "三種情境都印 result：$(cat "$FX/out")"
grep -q 'exit 1' "$FX/out" || fail "要印 claude 的 exit code：$(cat "$FX/out")"
grep -qE "^1-judge	0$" "$FX/out" && fail "is_error 不能印成 0 token 的成功行：$(cat "$FX/out")"

# ========== is_error 為假但 usage 加總 0 也失敗（反例）==========
rm -f "$C/calls" "$C"/stdin.* "$C/out" "$C/rc"
bash "$SCRIPT" > "$FX/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] || fail "0 token 要非 0 結束：$(cat "$FX/out")"
assert_eq "$(grep -c '0 token' "$FX/out")" 3 "三種情境都說 0 token：$(cat "$FX/out")"

echo "one-shot-measure ok"
