#!/usr/bin/env bash
# 單卡重派要看 opsx dispatch 的退出碼：失敗不記 _redispatched、同一輪通知。
# 驗收：openspec/changes/me-20261111-1824/specs/coordinate-redispatch-rc/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"

mkcard u
cards '[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"}]'
# 通知送到協調者（agent prompt）或退回桌面通知（協調者不在時 agent get 就知道，不會先試 prompt）都算一次
NOTIFY='^(agent prompt|notification show) '

# dispatch 失敗：不記 _redispatched，通知一次
OPSX_TEST_FAIL_dispatch='herdr tab create 失敗' round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 1 "要試一次重派"
assert_eq "$(memo_get _redispatched demo/u)" "" "失敗不能記 _redispatched：$(cat "$MEMO" 2>/dev/null)"
assert_eq "$(count "$NOTIFY")" 1 "失敗要通知：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/u' || fail "要記 ??：$(cat "$LOG")"
# 下一輪還是失敗：不重複通知
OPSX_TEST_FAIL_dispatch='herdr tab create 失敗' round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count "$NOTIFY")" 0 "同一件事不重複通知"

# dispatch 成功：記 _redispatched，不通知
rm -f "$MEMO"
round || fail "rc: $(cat "$FX/out")"
[ -n "$(memo_get _redispatched demo/u)" ] || fail "成功要記 _redispatched：$(cat "$MEMO")"
assert_eq "$(count "$NOTIFY")" 0 "成功不通知"

# idle 太久重開（Scenario Outline，coordinate-revive-stuck-in-progress D2）：等協調者滿 10 分鐘重開，重開 2 次後只通知 lead 一次
ago() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()-datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
stuck() { # <分鐘> <已重開> <重派次數> <通知次數>
  rm -f "$MEMO"
  printf '{"_stuck":{"demo/u":"%s"},"_revived":{"demo/u":%s}}' "$(ago "$1")" "$2" > "$MEMO"
  cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$D"',"agent_status":"idle"}]'
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch u ')" "$3" "等協調者 $1 分鐘、重開過 $2 次的重派次數：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count "$NOTIFY")" "$4" "等協調者 $1 分鐘、重開過 $2 次的通知次數：$(cat "$OPSX_FAKE_LOG")"
}
stuck 15 0 1 0
assert_eq "$(memo_get _revived demo/u)" 1 "重開一次記 1：$(cat "$MEMO")"
stuck 15 1 1 0
assert_eq "$(memo_get _revived demo/u)" 2 "再重開記 2：$(cat "$MEMO")"
stuck 5 0 0 0
stuck 10 0 1 0
stuck 9 0 0 0
stuck 15 2 0 1
grep -q '重開 2 次仍卡住' "$OPSX_FAKE_LOG" || fail "通知寫重開 2 次仍卡住：$(cat "$OPSX_FAKE_LOG")"
# 重開 2 次後只通知一次（反例）：上一輪已通知過，這輪不重開也不再通知
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 0 "重開滿 2 次不再重開"
assert_eq "$(count "$NOTIFY")" 0 "已通知過不再通知：$(cat "$OPSX_FAKE_LOG")"
# 第一次看到等協調者：記下時間，不重開
rm -f "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 0 "第一次看到不重開"
[ -n "$(memo_get _stuck demo/u)" ] || fail "要記第一次看到的時間：$(cat "$MEMO")"
# 不再等協調者（agent 又在工作）：清掉計時與次數
cards '[{"slug":"u","section":"進行中","hold":null,"dispatch":'"$D"',"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _stuck demo/u)$(memo_get _revived demo/u)" "" "恢復後清掉：$(cat "$MEMO")"
echo "coordinate-redispatch-rc ok"
