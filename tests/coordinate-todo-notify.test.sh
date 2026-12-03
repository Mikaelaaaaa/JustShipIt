#!/usr/bin/env bash
# coordinate 待處理集合變了就發桌面通知給使用者，沒變不發；送失敗下一輪再送，--dry 不發不記。
# 驗收：openspec/changes/propose-done-to-queue/subs/todo-change-notify/specs/todo-change-notify/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"

# memo_todo <卡名…|none>：上一輪記下的待處理；none 是沒有紀錄（第一次跑）
memo_todo() {
  if [ "$1" = none ]; then rm -f "$MEMO"; return; fi
  python3 -I -c 'import json,sys; json.dump({"_todo": sorted("demo/" + s for s in sys.argv[2:])}, open(sys.argv[1], "w"))' "$MEMO" "$@"
}
# todo <卡名…>：這一輪待處理的卡，其餘欄位用 fixture 預設
todo() { local s out=""; for s in "$@"; do out="$out${out:+,}{\"slug\":\"$s\",\"section\":\"待處理\"}"; done; cards "[$out]"; }
notes() { grep -E '^notification show (待處理 [0-9]+ 張|待處理清空)' "$OPSX_FAKE_LOG" || true; }
# keys <卡名…>：memo 裡的寫法，卡名照字母序給
keys() { local s out=""; for s in "$@"; do out="$out${out:+ }demo/$s"; done; printf '%s' "$out"; }
saved() { python3 -I -c 'import json,sys; print(" ".join(json.load(open(sys.argv[1]))["_todo"]))' "$MEMO"; }
printf '{}' > "$DISP"

# ========== 集合有變化才發（Scenario Outline）==========
# 上一輪|這一輪|次數|通知要含的字（空格分開，- 是無）
for row in "a|a b|1|待處理_2_張 新增：demo/b" \
           "a b|a|1|待處理_1_張 移除：demo/b" \
           "a b|a b|0|-" \
           "a||1|待處理清空 移除：demo/a" \
           "none|a|1|待處理_1_張 新增：demo/a" \
           "none||0|-" \
           "a|b|1|待處理_1_張 新增：demo/b 移除：demo/a"; do
  IFS='|' read -r before now n want <<< "$row"
  memo_todo $before
  todo $now
  round || fail "[$row] rc: $(cat "$FX/out")"
  assert_eq "$(notes | grep -c . || true)" "$n" "[$row] 通知次數：$(cat "$OPSX_FAKE_LOG")"
  [ "$want" = - ] || for w in $want; do
    notes | grep -qF -- "${w//_/ }" || fail "[$row] 通知要含 ${w//_/ }：$(notes)"
  done
  # 第一次跑且空：沒有東西要記
  [ "$before" = none ] && [ -z "$now" ] && continue
  assert_eq "$(saved)" "$(keys $now)" "[$row] memo 記下這一輪的集合"
done

# 發過一次後同一個集合下一輪不再發
memo_todo a
todo a b
round || fail "第一輪 rc: $(cat "$FX/out")"
round || fail "第二輪 rc: $(cat "$FX/out")"
assert_eq "$(notes | grep -c . || true)" 0 "集合沒變的第二輪不發：$(cat "$OPSX_FAKE_LOG")"

# ========== 送失敗下一輪再送（反例）==========
memo_todo a
todo a b
printf 'notification_failed\n' > "$FX/nerr"
OPSX_TEST_NOTIFY_ERR="$FX/nerr" round || fail "失敗輪 rc: $(cat "$FX/out")"
grep -q '?? 待處理' "$LOG" || fail "送失敗要記 ??：$(cat "$LOG")"
assert_eq "$(saved)" "demo/a" "送失敗不更新 memo"
OPSX_TEST_NOTIFY_ERR="$FX/nerr" round || fail "第二輪 rc: $(cat "$FX/out")"
assert_eq "$(notes | grep -c . || true)" 1 "第二輪再送一次：$(cat "$OPSX_FAKE_LOG")"
notes | grep -qF '新增：demo/b' || fail "第二輪的通知含新增 b：$(notes)"
assert_eq "$(saved)" "demo/a demo/b" "送成功才更新 memo"

# ========== --dry 不發不記（反例）==========
memo_todo a
todo a b
round --dry || fail "dry rc: $(cat "$FX/out")"
assert_eq "$(notes | grep -c . || true)" 0 "--dry 不發：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(saved)" "demo/a" "--dry 不更新 memo"

echo "coordinate-todo-notify ok"
