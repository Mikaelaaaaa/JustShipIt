#!/usr/bin/env bash
# 一次性協調者的 token 量測 script：三種固定情境各起一次 claude -p，每種印步數（模型回合數）、num_turns 與四個 token 欄位，答案印到 stderr；用量大不算失敗，讀不出 usage、is_error、0 token 才非 0 結束。這裡用 fake claude。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/one-shot-judge-wake/specs/coordinator-one-shot/spec.md「token 實測由使用者跑」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fake_oneshot
C="$OPSX_FAKE_CLAUDE_DIR"; rm -f "$C/hold"
SCRIPT="$OPSX_ROOT/scripts/measure-one-shot.sh"
# usage <檔> <input> <output> <cache 寫入> <cache 讀取>：fake claude 印的成功結果，走了 3 步
usage() { printf '{"type":"result","subtype":"success","is_error":false,"num_turns":3,"result":"x","usage":{"input_tokens":%d,"output_tokens":%d,"cache_creation_input_tokens":%d,"cache_read_input_tokens":%d}}\n' "$2" "$3" "$4" "$5" > "$1"; }
fresh() { rm -f "$C/calls" "$C"/stdin.* "$C"/out* "$C/rc"; }
measure() { bash "$SCRIPT" > "$FX/out" 2> "$FX/err"; rc=$?; }
# 步數是模型回合數（stream-json 裡不同 message id 的 assistant 訊息），num_turns 照 claude 印的另列；usage() 的輸出沒有 assistant 訊息，步數 0
USE='num_turns 3	input 10	output 90	cache 寫入 900	cache 讀取 3000'
OK="步數 0	$USE"

# ========== 三種情境都跑完（正例）：步數、num_turns 與四個欄位 ==========
usage "$C/out" 10 90 900 3000
measure
assert_eq "$rc" 0 "都跑完結束碼 0：$(cat "$FX/out")"
assert_eq "$(cat "$FX/out")" "1-judge	$OK
3-judge	$OK
red-report	$OK" "三行，各有步數與四個欄位"
assert_eq "$(grep -c . "$C/calls")" 3 "fake claude 起三次"
# 每種情境的 prompt 帶到該情境的 judge 待辦：3-judge 有三題，red-report 是紅燈那題
assert_eq "$(grep -c '^todo：' "$C/stdin.2")" 3 "3-judge 的 prompt 有三題：$(cat "$C/stdin.2")"
grep -q '^todo：red-report/kb-export	red1	judge	' "$C/stdin.3" || fail "red-report 的 prompt 有紅燈那題：$(cat "$C/stdin.3")"

# ========== 用量再大也不算失敗（正例）==========
fresh; usage "$C/out" 10 990 20000 80000
measure
assert_eq "$rc" 0 "用量大結束碼照樣 0：$(cat "$FX/out")"
assert_eq "$(grep -c 'cache 讀取 80000$' "$FX/out")" 3 "用量照印，不標超過：$(cat "$FX/out")"

# ========== 答案印到 stderr，對規格用（正例）==========
fresh; usage "$C/out" 10 90 900 3000
printf 'bash "%s/bin/opsx" answer kb-export --gate q1 --by coordinator --repo "$PWD" -- "協調者判斷：不帶 owner_email。依據：規格 docs/spec.md——email 是個資" > /dev/null\n' "$OPSX_ROOT" > "$C/answer"
measure
rm -f "$C/answer"
assert_eq "$rc" 0 "結束碼 0：$(cat "$FX/err")"
grep -qF '1-judge/kb-export q1：協調者判斷：不帶 owner_email' "$FX/err" || fail "要印答案：$(cat "$FX/err")"
grep -qF '3-judge/kb-import q1：沒答' "$FX/err" || fail "沒答的要寫沒答：$(cat "$FX/err")"

# ========== 每步做了什麼印到 stderr，看多出來的步數花在哪（正例）==========
# claude -p 的 stream-json：同一則訊息的多個 tool_use 分成多行、帶同一個 message id
fresh
printf '%s\n' \
  '{"type":"system","subtype":"init"}' \
  '{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","name":"Bash","input":{"command":"opsx answer kb-export --gate q1 --by coordinator --repo /r -- \"x\""}}]}}' \
  '{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","name":"Bash","input":{"command":"opsx answer kb-export --gate q2 --by coordinator --repo /r -- \"y\""}}]}}' \
  '{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}' \
  '{"type":"assistant","message":{"id":"m2","content":[{"type":"tool_use","name":"Read","input":{"file_path":"/r/docs/spec.md","offset":3,"limit":9}}]}}' \
  '{"type":"assistant","message":{"id":"m3","content":[{"type":"text","text":"kb-export q1 已答"}]}}' \
  '{"type":"result","subtype":"success","is_error":false,"num_turns":3,"result":"x","usage":{"input_tokens":10,"output_tokens":90,"cache_creation_input_tokens":900,"cache_read_input_tokens":3000}}' > "$C/out"
measure
assert_eq "$rc" 0 "stream 輸出結束碼 0：$(cat "$FX/out") $(cat "$FX/err")"
grep -qxF "1-judge	步數 3	$USE" "$FX/out" || fail "stream 輸出照樣讀得出用量，三則訊息是 3 步：$(cat "$FX/out")"
grep -qxF '1-judge 步驟：1 opsx answer kb-export --gate q1、opsx answer kb-export --gate q2｜2 Read /r/docs/spec.md 3+9｜3 文字' "$FX/err" || fail "要印每步做了什麼：$(cat "$FX/err")"
grep -qF '"--output-format", "stream-json", "--verbose"' "$C/calls" || fail "量測要用 stream-json：$(cat "$C/calls")"

# ========== 同一回合答三題算一步（正例，12-21 實跑的 3-judge：num_turns 4、模型回合 2）==========
fresh
printf '%s\n' \
  '{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","name":"Bash","input":{"command":"opsx answer kb-export --gate q1"}}]}}' \
  '{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","name":"Bash","input":{"command":"opsx answer kb-export --gate q2"}}]}}' \
  '{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","name":"Bash","input":{"command":"opsx answer kb-import --gate q1"}}]}}' \
  '{"type":"assistant","message":{"id":"m2","content":[{"type":"text","text":"三題已答"}]}}' \
  '{"type":"result","subtype":"success","is_error":false,"num_turns":4,"result":"x","usage":{"input_tokens":10,"output_tokens":90,"cache_creation_input_tokens":900,"cache_read_input_tokens":3000}}' > "$C/out"
measure
grep -qxF '3-judge	步數 2	num_turns 4	input 10	output 90	cache 寫入 900	cache 讀取 3000' "$FX/out" || fail "一回合三個工具呼叫算一步：$(cat "$FX/out")"

# ========== 跑到一半失敗：照樣印用掉的欄位與原因，後面的情境照跑（反例）==========
# 步數用完的結果沒有 result 欄位，只有 subtype 與 errors
fresh; usage "$C/out" 10 90 900 3000
printf '%s\n' '{"type":"result","subtype":"error_max_turns","is_error":true,"num_turns":9,"errors":["Reached maximum number of turns (8)"],"usage":{"input_tokens":1,"output_tokens":2,"cache_creation_input_tokens":3,"cache_read_input_tokens":4}}' > "$C/out.2"
measure
[ "$rc" -ne 0 ] || fail "跑到一半失敗要非 0 結束：$(cat "$FX/out")"
grep -qxF '3-judge	步數 0	num_turns 9	input 1	output 2	cache 寫入 3	cache 讀取 4	失敗（exit 0，error_max_turns）：Reached maximum number of turns (8)' "$FX/out" || fail "要印欄位與原因：$(cat "$FX/out")"
grep -qxF "red-report	$OK" "$FX/out" || fail "後面的情境照跑：$(cat "$FX/out")"

# ========== 輸出不是 JSON（claude 自己掛了）：印 exit code 與輸出（反例）==========
fresh; echo 'API Error: overloaded' > "$C/out"; echo 7 > "$C/rc"
measure
[ "$rc" -ne 0 ] || fail "不是 JSON 要非 0 結束：$(cat "$FX/out")"
assert_eq "$(grep -cE '^(1-judge|3-judge|red-report)	讀不出 usage（exit 7）：.*API Error: overloaded' "$FX/out")" 3 "三種情境都印 exit code 與輸出：$(cat "$FX/out")"

# ========== 沒登入：is_error 且 usage 全 0 要失敗，印 result 與 exit code（反例）==========
fresh
printf '%s\n' '{"type":"result","subtype":"success","is_error":true,"num_turns":1,"result":"Not logged in · Please run /login","usage":{"input_tokens":0,"output_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}' > "$C/out"
echo 1 > "$C/rc"
measure
[ "$rc" -ne 0 ] || fail "is_error 要非 0 結束：$(cat "$FX/out")"
assert_eq "$(grep -c 'cache 讀取 0	失敗（exit 1，success）：Not logged in' "$FX/out")" 3 "三種情境都印 exit code 與 result：$(cat "$FX/out")"

# ========== is_error 為假但 usage 加總 0 也失敗（反例）==========
fresh; usage "$C/out" 0 0 0 0
measure
[ "$rc" -ne 0 ] || fail "0 token 要非 0 結束：$(cat "$FX/out")"
assert_eq "$(grep -c 'cache 讀取 0	失敗（' "$FX/out")" 3 "三種情境都算失敗：$(cat "$FX/out")"

# ========== 超過題數上限的題印「沒放進這次」，不印成沒答（D10，反例）==========
# 6 題的情境：3-judge 加上 kb-import 的 q2–q4；一次性只拿前 4 題
fresh; usage "$C/out" 10 90 900 3000
mkdir -p "$FX/six"; cp -R "$OPSX_ROOT/tests/fixtures/one-shot/3-judge" "$FX/six/6-judge"
for q in q2 q3 q4; do
  printf '\n## %s\ntype: decision\nstatus: open\nopened_at: 2026-12-10T11:00:00+08:00\n問題: 第 %s 題？\n選項: 甲 (Recommended) | 乙\n建議: 甲\n' "$q" "$q" >> "$FX/six/6-judge/openspec/changes/kb-import/gates.md"
done
python3 -I "$OPSX_ROOT/bin/lib/oneshot.py" measure "$FX/six" > "$FX/out" 2> "$FX/err"
assert_eq "$(grep -c '^todo：' "$C/stdin.1")" 4 "prompt 只放 4 題：$(cat "$C/stdin.1")"
assert_eq "$(grep -c '^6-judge/.*：沒放進這次$' "$FX/err")" 2 "第 5、6 題印沒放進這次：$(cat "$FX/err")"
assert_eq "$(grep -c '^6-judge/.*：沒答$' "$FX/err")" 4 "放進去的 4 題沒答就印沒答：$(cat "$FX/err")"

echo "one-shot-measure ok"
