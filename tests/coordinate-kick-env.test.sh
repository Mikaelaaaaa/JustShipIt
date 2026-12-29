#!/usr/bin/env bash
# 卡的 pane 的 hook 叫 opsx coordinate --kick 時，背景那輪（與它起的 mechrun）不帶 OPSX_CARD：
# 帶著它，代跑完的 opsx answer 沒有 --by 會被 answer.sh 當成 worker 拒掉，gate 永遠開著。
# 驗收：openspec/changes/open-tasks-hidden-by-mr/tasks.md R1.1（design D12）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
R="$(mk_repo demo)"
mkdir -p "$R/openspec/changes"
use_fakes opsx git openspec gh glab herdr
use_fake_oneshot
use_fake_sandbox
export OPSX_FAKE_LOG="$FX/fake.log" OPSX_TEST_COLLECT_JSON="$FX/collect.json"
printf '{"repo_paths":{"demo":"%s"},"cards":[],"errors":[],"orphans":[]}\n' "$R" > "$OPSX_TEST_COLLECT_JSON"
LOG="$OPSX_STATE_DIR/coordinator.log"
ENVF="$FX/collect.env"
printf 'printf "%%s\\n" "${OPSX_CARD-沒有}" > "%s"\n' "$ENVF" > "$FX/on_collect.sh"
ends() { grep -c '== 結束' "$LOG" 2>/dev/null || true; }
wait_for() { local i=0; until eval "$2"; do i=$((i+1)); [ $i -lt "${3:-100}" ] || fail "等不到$1：$(cat "$LOG" 2>/dev/null) $(cat "$OPSX_STATE_DIR/coordinate.out" 2>/dev/null)"; sleep 0.1; done; }   # <說明> <條件> [<次數，每次 0.1 秒>]

OPSX_CARD=some-card OPSX_TEST_ON_COLLECT="$FX/on_collect.sh" bash "$OPSX_ROOT/bin/opsx" coordinate --kick > "$FX/out" 2>&1 || fail "kick rc: $(cat "$FX/out")"
wait_for " kick 那輪讀到 collect" '[ -s "$ENVF" ]' 300
assert_eq "$(cat "$ENVF")" 沒有 "kick 起的那輪不能帶 OPSX_CARD：$(cat "$LOG" 2>/dev/null)"
wait_for " kick 那輪結束" '[ "$(ends)" -ge 1 ]' 300

echo ok
