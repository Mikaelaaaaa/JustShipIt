#!/usr/bin/env bash
# bin/lib/mr.sh：mr_json 五條件逐項 + head_sha + 60 秒快取（鍵是 URL）+ -R project + GitHub 路徑 + error；mr_state 短字串。
# 驗收：specs/board-collect/spec.md「五條件全綠才是可以合併」「少一個條件留在進行中」「外部來源失敗不毀掉整份」（herdr-board 2.1）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr glab gh
export OPSX_FAKE_LOG="$FX/glab.log"; : > "$OPSX_FAKE_LOG"
source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/stage.sh"; source "$OPSX_ROOT/bin/lib/mr.sh"; source "$OPSX_ROOT/bin/lib/python.sh"; opsx_python_load || fail "$OPSX_PY_ERR"

field() { printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
for k in sys.argv[1].split("."): d=d[k]
print(json.dumps(d) if isinstance(d,(dict,list,bool)) or d is None else d)' "$2"; }

C="$FX/repo/openspec/changes/x"; mkdir -p "$C" "$OPSX_STATE_DIR"
GREEN='{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc123","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}'

# --- 沒有 MR ---
assert_eq "$(mr_state "$C")" none "report.md 不存在"
assert_eq "$(field "$(mr_json "$C")" state)" none

# --- 五條件全綠；-R 從 URL 解出來 ---
printf '# r\n\n## MR\nhttps://gitlab.example.com/acmecorp/Acmecorp-CS/-/merge_requests/431\n' > "$C/report.md"
export OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_MR_CACHE_TTL=0
printf '%s' "$GREEN" > "$OPSX_TEST_GLAB_JSON"
j="$(mr_json "$C")"
assert_eq "$(field "$j" state)" ready
assert_eq "$(field "$j" head_sha)" abc123
assert_eq "$(field "$j" conditions)" '{"opened": true, "not_draft": true, "no_conflicts": true, "pipeline": true, "threads": true}'
assert_eq "$(field "$j" blocked_on)" null; assert_eq "$(field "$j" error)" null
assert_eq "$(field "$j" url)" "https://gitlab.example.com/acmecorp/Acmecorp-CS/-/merge_requests/431"
assert_grep '^mr view 431 -R gitlab.example.com/acmecorp/Acmecorp-CS -F json$' "$OPSX_FAKE_LOG"
assert_eq "$(mr_state "$C")" ready
assert_eq "$(field "$j" created_at)" null "樣本沒有時間就是 null"
# GitLab 的開啟與合併時間
printf '{"state":"merged","draft":false,"has_conflicts":false,"sha":"abc123","head_pipeline":{"status":"success"},"unresolved_discussions_count":0,"created_at":"2026-11-05T01:00:00.000Z","merged_at":"2026-11-06T03:00:00.000Z"}' > "$OPSX_TEST_GLAB_JSON"
j="$(mr_json "$C")"
assert_eq "$(field "$j" created_at)" "2026-11-05T01:00:00.000Z"; assert_eq "$(field "$j" merged_at)" "2026-11-06T03:00:00.000Z"
printf '%s' "$GREEN" > "$OPSX_TEST_GLAB_JSON"

# --- pipeline 紅：state 照舊、conditions 指出哪一條、blocked_on ---
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc123","head_pipeline":{"status":"failed"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
j="$(mr_json "$C")"
assert_eq "$(field "$j" state)" "pipeline:failed"; assert_eq "$(field "$j" conditions.pipeline)" false; assert_eq "$(field "$j" blocked_on)" pipeline
assert_eq "$(field "$j" pipeline_status)" failed "pipeline_status 是 CI 本身的狀態"
# draft 排在 pipeline 前面，state 是 draft，pipeline_status 仍看得出 CI 紅
printf '{"state":"opened","draft":true,"has_conflicts":false,"sha":"abc123","head_pipeline":{"status":"failed"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
j="$(mr_json "$C")"; assert_eq "$(field "$j" state)" draft; assert_eq "$(field "$j" pipeline_status)" failed "draft 時 pipeline_status 照給"

# --- 兩個未解 thread ---
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc123","head_pipeline":{"status":"success"},"unresolved_discussions_count":2}' > "$OPSX_TEST_GLAB_JSON"
assert_eq "$(mr_state "$C")" "threads:2"; assert_eq "$(field "$(mr_json "$C")" blocked_on)" threads

# --- glab 讀不到：none、url 留著、error 說是哪條指令 ---
printf '' > "$OPSX_TEST_GLAB_JSON"
j="$(mr_json "$C")"; assert_eq "$(field "$j" state)" none; assert_eq "$(field "$j" conditions)" null
assert_eq "$(field "$j" url)" "https://gitlab.example.com/acmecorp/Acmecorp-CS/-/merge_requests/431"
field "$j" error | grep -q 'glab mr view 431 -R gitlab.example.com/acmecorp/Acmecorp-CS' || fail "error 要說是哪條指令: $(field "$j" error)"
printf 'not json' > "$OPSX_TEST_GLAB_JSON"; field "$(mr_json "$C")" error | grep -q '不是 JSON' || fail "壞 JSON 要有 error"

# --- GitHub：-R owner/repo、欄位是真 gh 有的、checks 還在跑不算過、CHANGES_REQUESTED 算 threads ---
C2="$FX/repo/openspec/changes/gh"; mkdir -p "$C2"
printf '# r\n\n## MR\nhttps://github.com/Mikaelaaaaa/scam-guard/pull/33\n' > "$C2/report.md"
export OPSX_TEST_GH_JSON="$FX/pr.json"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"StatusContext","state":"SUCCESS"}]}' > "$OPSX_TEST_GH_JSON"
: > "$OPSX_FAKE_LOG"; j="$(mr_json "$C2")"
assert_eq "$(field "$j" state)" ready "github ready: $j"; assert_eq "$(field "$j" head_sha)" 9c1f3a
assert_grep '^pr view 33 -R Mikaelaaaaa/scam-guard --json ' "$OPSX_FAKE_LOG"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":null}]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(mr_state "$C2")" "pipeline:pending" "check 還在跑不算過，短字串跟 pipeline_status 同一個值"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" pending "check 還在跑的 pipeline_status 是 pending，不是 failed"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":null},{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE"}]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" pending "還有 check 在跑時，另一個失敗也先是 pending"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"CANCELLED"},{"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":null}]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" pending "一個取消、一個還在跑是 pending"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"StatusContext","state":"PENDING"},{"__typename":"StatusContext","state":"FAILURE"}]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" pending "StatusContext 還在 PENDING 時是 pending"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"CANCELLED"}]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" canceled "CANCELLED 跟 GitLab 一樣報 canceled"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"TIMED_OUT"}]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" timed_out "TIMED_OUT 報 timed_out"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"CANCELLED"},{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE"}]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" failed "同時有失敗與取消時算 failed"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"StatusContext","state":"ERROR"}]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" failed "StatusContext ERROR 是 failed"
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"CHANGES_REQUESTED","statusCheckRollup":[]}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(mr_state "$C2")" "threads:1" "CHANGES_REQUESTED 當未解"
printf '{"state":"MERGED","isDraft":false,"mergeable":"UNKNOWN","mergeStateStatus":"CLEAN","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[],"createdAt":"2026-11-05T02:00:00Z","mergedAt":null}' > "$OPSX_TEST_GH_JSON"
assert_eq "$(mr_state "$C2")" "state:MERGED"
assert_eq "$(field "$(mr_json "$C2")" created_at)" "2026-11-05T02:00:00Z"; assert_eq "$(field "$(mr_json "$C2")" merged_at)" null

# GitHub checks 對到的 CI 狀態（Scenario Outline）：短字串的 pipeline:<狀態> 與 pipeline_status 相同；沒有 check 是 null、條件算過
OK_RUN='{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS"}'
ghpr() { # <checks JSON 陣列內容> [mergeable] [mergeStateStatus]
  printf '{"state":"OPEN","isDraft":false,"mergeable":"%s","mergeStateStatus":"%s","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[%s]}' "${2:-MERGEABLE}" "${3:-CLEAN}" "$1" > "$OPSX_TEST_GH_JSON"
}
ci_row() { # <checks> <pipeline_status> <短字串>
  ghpr "$1"; j="$(mr_json "$C2")"
  assert_eq "$(field "$j" pipeline_status) $(field "$j" state)" "$2 $3" "checks [$1]：$j"
}
ci_row "$OK_RUN,$OK_RUN" success ready
ci_row "$OK_RUN,{\"__typename\":\"CheckRun\",\"status\":\"IN_PROGRESS\",\"conclusion\":null}" pending pipeline:pending
ci_row "$OK_RUN,{\"__typename\":\"CheckRun\",\"status\":\"COMPLETED\",\"conclusion\":\"FAILURE\"}" failed pipeline:failed
ci_row "" null ready
ci_row '{"__typename":"CheckRun","status":"COMPLETED","conclusion":"CANCELLED"}' canceled pipeline:canceled
ci_row '{"__typename":"CheckRun","status":"COMPLETED","conclusion":"TIMED_OUT"}' timed_out pipeline:timed_out
ci_row '{"__typename":"CheckRun","status":"COMPLETED","conclusion":"ACTION_REQUIRED"}' manual pipeline:manual
# CI 在跑時不說紅
ghpr '{"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":null}'; j="$(mr_json "$C2")"
[ "$(field "$j" state)" != pipeline:failed ] || fail "CI 在跑時短字串不是 pipeline:failed：$j"
[ "$(field "$j" stuck)" != "CI 紅" ] || fail "CI 在跑時 stuck 不是 CI 紅：$j"
# mergeable 對到的衝突條件（Scenario Outline）
merge_row() { # <mergeable> <mergeStateStatus> <no_conflicts> <短字串> <stuck>
  ghpr "$OK_RUN" "$1" "$2"; j="$(mr_json "$C2")"
  assert_eq "$(field "$j" conditions.no_conflicts) $(field "$j" state) $(field "$j" stuck)" "$3 $4 $5" "mergeable $1 / $2：$j"
}
merge_row MERGEABLE CLEAN true ready null
merge_row CONFLICTING DIRTY false conflicts 衝突
merge_row UNKNOWN UNKNOWN false mergeable:unknown null
merge_row MERGEABLE DIRTY false conflicts 衝突

# --- stuck：MR 合不了的第一個原因；ready、CI 還在跑、查不到是 null（agent-20261117-1122）---
stuck_is() { # <MR JSON> <卡片目錄> <預期> <說明>
  local f="$OPSX_TEST_GLAB_JSON"; [ "$2" = "$C2" ] && f="$OPSX_TEST_GH_JSON"
  printf '%s' "$1" > "$f"; assert_eq "$(field "$(mr_json "$2")" stuck)" "$3" "stuck: $4"
}
stuck_is "$GREEN" "$C" null "GitLab ready"
stuck_is "${GREEN/\"success\"/\"failed\"}" "$C" "CI 紅" "GitLab pipeline failed"
stuck_is "${GREEN/\"success\"/\"canceled\"}" "$C" canceled "GitLab pipeline canceled 用原值"
stuck_is "${GREEN/\"success\"/\"running\"}" "$C" null "GitLab CI 還在跑"
stuck_is "${GREEN/\"success\"/\"waiting_for_resource\"}" "$C" null "GitLab CI 等資源也算在跑"
stuck_is "${GREEN/\"has_conflicts\":false/\"has_conflicts\":true}" "$C" "衝突" "GitLab 衝突"
stuck_is "${GREEN/\"draft\":false/\"draft\":true}" "$C" draft "GitLab draft"
DRAFT_RED="${GREEN/\"draft\":false/\"draft\":true}"
stuck_is "${DRAFT_RED/\"success\"/\"failed\"}" "$C" "CI 紅" "GitLab draft 不遮住 CI 紅"
stuck_is "${GREEN/\"unresolved_discussions_count\":0/\"unresolved_discussions_count\":2}" "$C" "要求修改" "GitLab 有沒解的討論"
stuck_is "${GREEN/\"state\":\"opened\"/\"state\":\"closed\"}" "$C" "已關閉" "GitLab 關掉沒合併"
CLOSED_RED="${GREEN/\"state\":\"opened\"/\"state\":\"closed\"}"
stuck_is "${CLOSED_RED/\"success\"/\"failed\"}" "$C" "已關閉" "GitLab 關掉沒合併且 pipeline failed：已關閉排第一"
stuck_is "${GREEN/\"success\"/\"canceling\"}" "$C" null "GitLab pipeline 取消中還沒有結果"
stuck_is "${GREEN/\"state\":\"opened\"/\"state\":\"locked\"}" "$C" null "GitLab MR 合併中"
LOCKED="${GREEN/\"state\":\"opened\"/\"state\":\"locked\"}"
stuck_is "${LOCKED/\"has_conflicts\":false/\"has_conflicts\":true}" "$C" "衝突" "GitLab MR 合併中仍報衝突"
stuck_is "${GREEN/\"success\"/\"waiting_for_callback\"}" "$C" null "GitLab 不認得的 pipeline 狀態不算卡住"
stuck_is "${GREEN/\"success\"/\"skipped\"}" "$C" skipped "GitLab pipeline skipped 用原值"
stuck_is "${GREEN/\"success\"/\"manual\"}" "$C" manual "GitLab pipeline manual 用原值"
stuck_is "${GREEN/,\"head_pipeline\":{\"status\":\"success\"}/}" "$C" null "GitLab 沒有 pipeline（pipeline_status 是 null）"
assert_eq "$(field "$(mr_json "$C")" pipeline_status)" null "沒有 head_pipeline 時 pipeline_status 是 null"
stuck_is "" "$C" null "GitLab 查不到"
assert_eq "$(field "$(mr_json "$FX/repo/openspec/changes/nomr")" stuck)" null "stuck: 沒有 MR"
GH_RUN='{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":null}]}'
stuck_is "$GH_RUN" "$C2" null "GitHub check 還是 IN_PROGRESS"
stuck_is "${GH_RUN/\"IN_PROGRESS\",\"conclusion\":null/\"COMPLETED\",\"conclusion\":\"FAILURE\"}" "$C2" "CI 紅" "GitHub check 跑完是 FAILURE"
stuck_is "${GH_RUN/\"MERGEABLE\"/\"CONFLICTING\"}" "$C2" "衝突" "GitHub CI 還在跑不遮住衝突"
stuck_is "${GH_RUN/\"IN_PROGRESS\",\"conclusion\":null/\"COMPLETED\",\"conclusion\":\"CANCELLED\"}" "$C2" canceled "GitHub check 被取消報 canceled"
GH_CANCEL_FAIL='{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"CANCELLED"},{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE"}]}'
stuck_is "$GH_CANCEL_FAIL" "$C2" "CI 紅" "GitHub 一個取消一個失敗時報 CI 紅"
stuck_is "${GH_RUN/\"IN_PROGRESS\",\"conclusion\":null/\"COMPLETED\",\"conclusion\":\"ACTION_REQUIRED\"}" "$C2" manual "GitHub check 要人核准報 manual"
stuck_is "${GH_CANCEL_FAIL/\"FAILURE\"/\"ACTION_REQUIRED\"}" "$C2" canceled "GitHub 一個取消一個要核准時報 canceled"
stuck_is "${GH_CANCEL_FAIL/\"COMPLETED\",\"conclusion\":\"FAILURE\"/\"IN_PROGRESS\",\"conclusion\":null}" "$C2" null "GitHub 一個取消一個還在跑時不算卡住"
stuck_is "${GH_RUN/\"IN_PROGRESS\",\"conclusion\":null/\"COMPLETED\",\"conclusion\":\"TIMED_OUT\"}" "$C2" timed_out "GitHub check 逾時報 timed_out"
assert_eq "$(field "$(mr_json "$C2")" pipeline_status)" timed_out "逾時的 pipeline_status 是 timed_out"
stuck_is "${GH_CANCEL_FAIL/\"FAILURE\"/\"TIMED_OUT\"}" "$C2" timed_out "GitHub 一個取消一個逾時時報 timed_out"

# --- 快取：鍵是 URL；TTL 60 內第二次不打；兩個 repo 同 slug 不同 MR 不互串；TTL 0 一定打；讀不到時不寫 ---
: > "$OPSX_FAKE_LOG"; export OPSX_MR_CACHE_TTL=60
printf '%s' "$GREEN" > "$OPSX_TEST_GLAB_JSON"
mr_json "$C" >/dev/null; mr_json "$C" >/dev/null
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 1 "60 秒內只打一次 glab"
[ "$(ls "$OPSX_STATE_DIR/cache/" | grep -c '^mr-.*\.json$')" -ge 1 ] || fail "要有快取檔"
C3="$FX/other/openspec/changes/x"; mkdir -p "$C3"   # 另一個 repo、同 slug x、不同 MR
printf '# r\n\n## MR\nhttps://gitlab.example.com/acmecorp/Other/-/merge_requests/8\n' > "$C3/report.md"
export OPSX_TEST_GLAB_JSON_BY_IID="$FX/mr-"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"fff999","head_pipeline":{"status":"failed"},"unresolved_discussions_count":0}' > "$FX/mr-8.json"
assert_eq "$(mr_state "$C3")" "pipeline:failed" "同 slug 不同 repo 不能吃到 x 的快取"
assert_eq "$(mr_state "$C")" ready "原來那張還是快取的 ready"
unset OPSX_TEST_GLAB_JSON_BY_IID
printf '{"state":"merged","sha":"abc123"}' > "$OPSX_TEST_GLAB_JSON"
assert_eq "$(mr_state "$C")" ready "TTL 內讀快取，不看新值"
export OPSX_MR_CACHE_TTL=0
assert_eq "$(mr_state "$C")" "state:merged" "TTL 0 重抓"
rm -f "$OPSX_STATE_DIR"/cache/mr-*.json; printf '' > "$OPSX_TEST_GLAB_JSON"
OPSX_MR_CACHE_TTL=60 mr_json "$C" >/dev/null; [ -z "$(ls "$OPSX_STATE_DIR/cache/" 2>/dev/null)" ] || fail "讀不到時不該寫快取"
# 並行寫同一個快取：都要成功（固定 tmp 檔名會讓第二個 mv 失敗）
printf '%s' "$GREEN" > "$OPSX_TEST_GLAB_JSON"
( OPSX_MR_CACHE_TTL=60 mr_json "$C" >/dev/null ) & ( OPSX_MR_CACHE_TTL=60 mr_json "$C" >/dev/null ) & wait
[ "$(ls "$OPSX_STATE_DIR/cache/" | grep -c '^mr-.*\.json$')" = 1 ] || fail "並行後應只有一個快取檔：$(ls "$OPSX_STATE_DIR/cache/")"

# --- OPSX_MR_STALE_OK=1（只有 collect 帶）：過期快取先回舊的、背景重抓一次；其他呼叫端照舊同步抓（collect-background / mr-fetch-off-path）---
ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
wait_unlock() { # 背景重抓結束時會拿掉 lock 目錄；最多等 5 秒
  local i
  for i in $(seq 50); do [ -d "$1" ] || return 0; sleep 0.1; done
  fail "背景重抓 5 秒內沒放掉 $1"
}
wait_detached() { # <lock> <呼叫端的 pgid>：lock/pid 寫好時背景重抓可能還沒 setsid；等到它自己當 group leader、又不是呼叫端那組；最多等 5 秒
  local i pid lock_seen="" seen="" pgid=""
  for i in $(seq 50); do
    [ -d "$1" ] && lock_seen=1
    pid="$(cat "$1/pid" 2>/dev/null)" || pid=""
    if [ -n "$pid" ]; then
      seen="$pid"; pgid="$(perl -e 'print getpgrp($ARGV[0])' "$pid")"
      [ "$pgid" = "$pid" ] && [ "$pid" != "$2" ] && return 0
    fi
    sleep 0.1
  done
  # 背景重抓做完會刪掉 lock，所以照最後一次看到的狀態報原因；getpgrp 對已經不在的 pid 回 -1
  [ -n "$lock_seen" ] || fail "5 秒內 $1 一直沒出現：呼叫端沒開出背景重抓"
  [ -n "$seen" ] || fail "lock 在，但 5 秒內 $1/pid 一直沒寫：mr_refresh_bg 沒寫 pid"
  [ "$pgid" != -1 ] || fail "背景重抓 pid=${seen} 已經不在、lock 卻沒放掉：背景重抓提早結束"
  fail "背景重抓 5 秒內沒離開呼叫端的 process group：pid=${seen} 最後一次讀到的 pgid=${pgid}，呼叫端的是 ${2}"
}
CACHE="$OPSX_STATE_DIR/cache/mr-$(printf '%s' "https://gitlab.example.com/acmecorp/Acmecorp-CS/-/merge_requests/431" | shasum | cut -c1-12).json"
OLD='{"url": "x", "state": "ready", "head_sha": "old111"}'
SLOWBIN="$FX/slow-glab"; mkdir -p "$SLOWBIN"
printf '#!/usr/bin/env bash\n[ "$1 $2" = "mr view" ] && sleep 2\nexec bash "%s/tests/fakes/glab" "$@"\n' "$OPSX_ROOT" > "$SLOWBIN/glab"; chmod +x "$SLOWBIN/glab"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"new222","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
aged() { perl -e 'my $t = time - $ARGV[0]; utime($t, $t, $ARGV[1]) or die' "$1" "$2"; } # <秒> <檔>
# 過期但還沒到 10 倍 TTL：回的內容就是快取原文
stale_cache() { printf '%s\n' "$OLD" > "$CACHE"; aged 120 "$CACHE"; : > "$OPSX_FAKE_LOG"; }

# 過期：1 秒內回舊內容；連叫兩次只重抓一次；重抓完快取換成新的
stale_cache
t0="$(ms)"; j="$(PATH="$SLOWBIN:$PATH" OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C")"; elapsed=$(( $(ms) - t0 ))
assert_eq "$j" "$OLD" "過期快取要先回舊內容"
[ "$elapsed" -lt 1000 ] || fail "STALE_OK 不該等 glab，花了 ${elapsed} ms"
assert_eq "$(PATH="$SLOWBIN:$PATH" OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C")" "$OLD" "重抓還沒完成，第二次也回舊內容"
wait_unlock "$CACHE.lock"
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 1 "同一個 MR 只重抓一次"
assert_eq "$(field "$(cat "$CACHE")" head_sha)" new222 "背景重抓要寫回快取"
# 背景重抓不在呼叫端的 process group 裡（server.py 逾時會 killpg collect）
stale_cache
PATH="$SLOWBIN:$PATH" perl -e 'setpgrp(0, 0); exec @ARGV' bash -c '
  source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/stage.sh"; source "$OPSX_ROOT/bin/lib/mr.sh"; source "$OPSX_ROOT/bin/lib/python.sh"; opsx_python_load
  sleep 1 # 機器忙：呼叫端過了一秒才開出背景重抓
  OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$1" >/dev/null; sleep 5' _ "$C" &
pg=$!; wait_detached "$CACHE.lock" "$pg"; kill -TERM -- "-$pg"; wait "$pg"
wait_unlock "$CACHE.lock"
assert_eq "$(field "$(cat "$CACHE")" head_sha)" new222 "呼叫端的 process group 被殺，背景重抓仍要寫完快取"
# 抓不到不寫快取，lock 照樣放掉
stale_cache; printf '' > "$OPSX_TEST_GLAB_JSON"
OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null
wait_unlock "$CACHE.lock"
assert_eq "$(cat "$CACHE")" "$OLD" "抓不到時保留舊快取"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"new222","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
# 別支還拿著 lock：不重抓；lock 超過 120 秒當死鎖，接手重抓
stale_cache; mkdir "$CACHE.lock"
OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null; sleep 0.5
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 0 "lock 被拿著時不重抓"
touch -t 202601010000 "$CACHE.lock"
OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null
wait_unlock "$CACHE.lock"
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 1 "死鎖接手後要重抓"
# lock 裡記了持有者 pid：pid 已經不在就立即接手（不等 120 秒）；pid 還活著就不接手
stale_cache; mkdir "$CACHE.lock"; ( : ) & DEAD=$!; wait "$DEAD"; printf '%s\n' "$DEAD" > "$CACHE.lock/pid"
OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null
wait_unlock "$CACHE.lock"
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 1 "持有者 pid 已死要立即接手重抓"
stale_cache; mkdir "$CACHE.lock"; sleep 30 & LIVE=$!; printf '%s\n' "$LIVE" > "$CACHE.lock/pid"
OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null; sleep 0.5
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 0 "持有者 pid 還活著不能接手"
kill "$LIVE"; rm -f "$CACHE.lock/pid"; rmdir "$CACHE.lock"
# pid 還活著但 lock 已超過 120 秒（pid 被別的行程重用、或持有者掛住）：當死鎖接手
stale_cache; mkdir "$CACHE.lock"; sleep 30 & LIVE=$!; printf '%s\n' "$LIVE" > "$CACHE.lock/pid"; touch -t 202601010000 "$CACHE.lock"
OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null
wait_unlock "$CACHE.lock"
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 1 "pid 活著但鎖超過 120 秒要接手重抓"
kill "$LIVE"
# 背景重抓開起來後 lock 裡有它的 pid
stale_cache
PATH="$SLOWBIN:$PATH" OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null
[ -s "$CACHE.lock/pid" ] || fail "背景重抓要把 pid 寫進 lock 目錄"
wait_unlock "$CACHE.lock"
# 快取年紀對到的錯誤欄位（Scenario Outline）：超過 10 倍 TTL 時 error 寫秒數與重抓一直沒成功，其餘欄位照快取
# 599 那列用 598：設 mtime 到 mr_age 讀之間可能跨過一秒；同樣原因，error 裡的秒數容許多 2 秒
age_secs_ok() { # <error 文字> <期待秒數>
  printf '%s\n' "$1" | grep -qE "(^|[^0-9])($2|$(( $2 + 1 ))|$(( $2 + 2 ))) 秒"
}
# 多出前導數字的秒數不算符合（Scenario Outline 反例）
age_secs_ok "MR 狀態是 1600 秒前的快取，重抓一直沒成功" 600 && fail "1600 秒不該符合期待的 600 秒"
age_secs_ok "MR 狀態是 13600 秒前的快取，重抓一直沒成功" 3600 && fail "13600 秒不該符合期待的 3600 秒"
age_secs_ok "MR 狀態是 1602 秒前的快取，重抓一直沒成功" 600 && fail "1602 秒不該符合期待的 600 秒"
# 容許多 1 到 2 秒不靠跑測試時剛好跨秒，直接比對
age_secs_ok "MR 狀態是 3601 秒前的快取，重抓一直沒成功" 3600 || fail "3601 秒要符合期待的 3600 秒"
age_secs_ok "MR 狀態是 602 秒前的快取，重抓一直沒成功" 600 || fail "602 秒要符合期待的 600 秒"
age_row() { # <秒> <error 要不要有>
  wait_unlock "$CACHE.lock"
  printf '%s\n' '{"url": "x", "state": "ready", "head_sha": "old111", "error": null}' > "$CACHE"; aged "$1" "$CACHE"
  j="$(OPSX_TEST_VIEW_FAIL=down OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C")"
  assert_eq "$(field "$j" head_sha)" old111 "$1 秒的快取照回 head_sha：$j"
  if [ "$2" = null ]; then assert_eq "$(field "$j" error)" null "$1 秒還沒到 10 倍 TTL：$j"
  else age_secs_ok "$(field "$j" error)" "$1" || fail "$1 秒的 error 要寫秒數：$j"
    field "$j" error | grep -q '重抓一直沒成功' || fail "$1 秒的 error 要說重抓一直沒成功：$j"; fi
}
age_row 30 null; age_row 120 null; age_row 540 null; age_row 598 null; age_row 600 err; age_row 3600 err
# 逾期倍數是有名字的常數，值是 10；改它判斷就跟著變（不是另外寫死的 10）
assert_eq "${MR_STALE_FACTOR:-}" 10 "逾期倍數常數 MR_STALE_FACTOR"
MR_STALE_FACTOR=2; age_row 120 err; age_row 60 null; MR_STALE_FACTOR=10
# 重抓一直失敗時錯誤不會消失：連跑兩次都帶 error
wait_unlock "$CACHE.lock"
printf '%s\n' '{"url": "x", "state": "ready", "head_sha": "old111", "error": null}' > "$CACHE"; aged 3600 "$CACHE"
OPSX_TEST_VIEW_FAIL=down OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null; wait_unlock "$CACHE.lock"
j="$(OPSX_TEST_VIEW_FAIL=down OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C")"
field "$j" error | grep -q '重抓一直沒成功' || fail "重抓失敗後第二次也要帶 error：$j"
wait_unlock "$CACHE.lock"
# 沒帶 STALE_OK：過期照舊同步抓、回新內容
stale_cache
j="$(PATH="$SLOWBIN:$PATH" OPSX_MR_CACHE_TTL=60 mr_json "$C")"
assert_eq "$(field "$j" head_sha)" new222 "其他呼叫端同步抓"
assert_no_file "$CACHE.lock"
# 沒有快取：STALE_OK 也同步抓
rm -f "$CACHE"; : > "$OPSX_FAKE_LOG"
assert_eq "$(field "$(OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C")" head_sha)" new222 "沒快取時同步抓"
assert_file "$CACHE"
# 除錯用的子命令：opsx mr <card dir> 印 mr_json
assert_eq "$(field "$(OPSX_MR_CACHE_TTL=60 opsx mr "$C")" head_sha)" new222
# 手動 --refresh 沒拿鎖：正常結束，也不刪別支拿著的鎖
rm -f "$CACHE"; rm -rf "$CACHE.lock"
OPSX_MR_CACHE_TTL=60 opsx mr "$C" --refresh || fail "沒有鎖時手動 --refresh 要退出 0"
assert_file "$CACHE"
mkdir "$CACHE.lock"
OPSX_MR_CACHE_TTL=60 opsx mr "$C" --refresh || fail "別支拿著鎖時手動 --refresh 要退出 0"
[ -d "$CACHE.lock" ] || fail "手動 --refresh 不該刪別支拿著的鎖"
rmdir "$CACHE.lock"
# 背景重抓的 forge 呼叫要有時間上限，而且比 120 秒的死鎖上限短，接手死鎖時舊的那支已經被殺了
ENVBIN="$FX/env-glab"; mkdir -p "$ENVBIN"
printf '#!/usr/bin/env bash\n[ "$1 $2" = "mr view" ] && echo "timeout=${OPSX_MR_TIMEOUT:-}" >> "%s/refresh-env"\nexec bash "%s/tests/fakes/glab" "$@"\n' "$FX" "$OPSX_ROOT" > "$ENVBIN/glab"; chmod +x "$ENVBIN/glab"
stale_cache; rm -f "$FX/refresh-env"
# 呼叫端沒設 OPSX_MR_TIMEOUT：上限要是 mr.sh 自己帶的，不是從呼叫端繼承來的
(unset OPSX_MR_TIMEOUT; PATH="$ENVBIN:$PATH" OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" >/dev/null)
wait_unlock "$CACHE.lock"
t="$(sed -n 's/^timeout=//p' "$FX/refresh-env")"
[ -n "$t" ] && [ "$t" -gt 0 ] && [ "$t" -lt 120 ] || fail "背景重抓的 OPSX_MR_TIMEOUT 要介於 0 和 120 秒之間，實際是「${t}」"
# 帶著鎖的 --refresh 碰上掛住的 forge：時限內殺掉、放掉鎖、快取不動
stale_cache; mkdir "$CACHE.lock"
t0="$(date +%s)"
OPSX_TEST_GLAB_SLEEP=30 OPSX_MR_TIMEOUT=1 OPSX_MR_CACHE_TTL=60 opsx mr "$C" --refresh "$CACHE.lock" || fail "逾時的 --refresh 要退出 0"
elapsed=$(( $(date +%s) - t0 ))
[ "$elapsed" -lt 5 ] || fail "掛住的 forge 要在時限內被殺，花了 ${elapsed} 秒"
assert_no_file "$CACHE.lock"
assert_eq "$(cat "$CACHE")" "$OLD" "逾時抓不到時保留舊快取"
printf '%s' "$GREEN" > "$OPSX_TEST_GLAB_JSON"

# --- forge 查詢的時間上限：OPSX_MR_TIMEOUT 沒設就不限時，設了逾時要殺掉、錯誤文字說逾時 ---
unset OPSX_MR_TIMEOUT
assert_eq "$(mr_forge sh -c 'sleep 2; echo ok')" ok "沒設 OPSX_MR_TIMEOUT 不限時"
t0="$(date +%s)"; OPSX_MR_TIMEOUT=1 mr_forge sleep 6 >/dev/null; rc=$?; elapsed=$(( $(date +%s) - t0 ))
assert_eq "$rc" 124 "逾時退出碼 124"; [ "$elapsed" -lt 4 ] || fail "要在時限內殺掉，花了 ${elapsed} 秒"
printf '%s' "$GREEN" > "$OPSX_TEST_GLAB_JSON"
t0="$(date +%s)"; j="$(OPSX_TEST_GLAB_SLEEP=6 OPSX_MR_TIMEOUT=1 mr_json "$C")"; elapsed=$(( $(date +%s) - t0 ))
[ "$elapsed" -lt 4 ] || fail "忽略 SIGALRM 的 CLI 也要在時限內殺掉，花了 ${elapsed} 秒"
assert_eq "$(field "$j" state)" none
field "$j" error | grep -q '逾時' || fail "error 要說逾時: $(field "$j" error)"
field "$j" error | grep -q '沒登入' && fail "逾時不該說沒登入: $(field "$j" error)"
mkdir -p "$FX/noperl"; printf '#!/bin/sh\nexit 127\n' > "$FX/noperl/perl"; chmod +x "$FX/noperl/perl"
j="$(PATH="$FX/noperl:$PATH" OPSX_MR_TIMEOUT=1 mr_json "$C")"
field "$j" error | grep -q 'perl' || fail "找不到 perl 要點名: $(field "$j" error)"
field "$j" error | grep -q '沒登入' && fail "找不到 perl 不該說沒登入: $(field "$j" error)"

# --- 快取檔或 lock 在讀年齡的當下不在：當成沒有快取，不印 stat 的錯誤（mr-age-stat-fallback）---
printf 'x\n' > "$FX/aged60"; aged 60 "$FX/aged60"
a="$(mr_age "$FX/aged60")"; [ "$a" -ge 60 ] && [ "$a" -le 62 ] || fail "60 秒前寫的檔年齡要約 60，實際 $a"
a="$(mr_age "$FX/no-such-file" 2>"$FX/age.err")" && fail "檔不在時 mr_age 要回非 0"
assert_eq "$a" "" "檔不在時 mr_age 什麼都不印"
assert_eq "$(cat "$FX/age.err")" "" "檔不在時不印 stat 的錯誤"
# 快取檔不在：重新查 MR，stderr 沒有 stat 的錯誤
rm -f "$CACHE"; : > "$OPSX_FAKE_LOG"; printf '%s' "$GREEN" > "$OPSX_TEST_GLAB_JSON"
j="$(OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C" 2>"$FX/json.err")"
assert_eq "$(field "$j" state)" ready "沒有快取時照查：$j"
assert_eq "$(cat "$FX/json.err")" "" "沒有快取時不印錯誤"
# lock 在拿 lock 失敗後、讀年齡前被別的行程刪掉：重新拿 lock，不失敗
wait_unlock "$CACHE.lock"; stale_cache; mkdir "$CACHE.lock"
( mkdir() { if [ ! -f "$FX/mkdir-once" ]; then : > "$FX/mkdir-once"; command rmdir "$CACHE.lock"; return 1; fi; command mkdir "$@"; }
  OPSX_MR_CACHE_TTL=60 mr_refresh_bg "$C" "$CACHE" ) 2>"$FX/lock.err" || fail "lock 消失時 mr_refresh_bg 要成功"
wait_unlock "$CACHE.lock"
assert_eq "$(cat "$FX/lock.err")" "" "lock 消失時不印 stat 的錯誤"
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 1 "lock 消失後要重新拿 lock 重抓"

# --- gh／glab 失敗時錯誤訊息帶它的 stderr 第一行；成功時 stderr 照舊是空的（opsx-tool-gaps）---
printf '{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[]}' > "$OPSX_TEST_GH_JSON"
j="$(OPSX_TEST_VIEW_FAIL='x509: certificate signed by unknown authority' OPSX_MR_CACHE_TTL=0 mr_json "$C2")"
field "$j" error | grep -qF 'x509: certificate signed by unknown authority' || fail "gh 失敗要印它的 stderr：$j"
j="$(OPSX_TEST_VIEW_FAIL='401 Unauthorized' OPSX_MR_CACHE_TTL=0 mr_json "$C")"
field "$j" error | grep -qF '401 Unauthorized' || fail "glab 失敗要印它的 stderr：$j"
j="$(OPSX_TEST_VIEW_STDERR='A new release of gh is available' OPSX_MR_CACHE_TTL=0 mr_json "$C2" 2>"$FX/gh.err")"
assert_eq "$(field "$j" error)" null "gh 成功時沒有 error：$j"
assert_eq "$(cat "$FX/gh.err")" "" "gh 成功時 stderr 是空的"

# --- file_mtime：取修改時間不靠 stat 的平台旗標（specs/file-mtime「跨平台取檔案修改時間」）---
MT="$FX/mtime-file"; : > "$MT"; perl -e 'utime(1767225600, 1767225600, $ARGV[0]) or die' "$MT"
assert_eq "$(file_mtime "$MT")" 1767225600 "取存在檔案的修改時間"
out="$(file_mtime "$FX/no-such-file")"; rc=$?
assert_eq "$out" "" "檔案不在時不印"; [ "$rc" -ne 0 ] || fail "檔案不在時要回非 0"
# GNU stat 的 -f 是檔案系統狀態：印多行文字再失敗。PATH 上放一支這樣的假 stat，結果不能變
STATBIN="$FX/gnu-stat"; mkdir -p "$STATBIN"
printf '#!/bin/sh\necho "  File: \\"%%m\\""\necho "    ID: 0 Namelen: 255 Type: apfs"\necho "Block size: 4096"\nexit 1\n' > "$STATBIN/stat"; chmod +x "$STATBIN/stat"
assert_eq "$(PATH="$STATBIN:$PATH" file_mtime "$MT")" 1767225600 "PATH 上的 stat 印多行文字時不受影響"
assert_eq "$(PATH="$STATBIN:$PATH" mr_age "$MT" | wc -l | tr -d ' ')" 1 "mr_age 不受 PATH 上的 stat 影響，只印一行"
# 寫死 /usr/bin/stat 的實作躲得過 PATH 上的假 stat，只能讀原始碼抓
# shortcut: 只看原始碼字面，用變數或 command 拼出的 stat 抓不到；有 Linux CI 時改成實際在 GNU 上跑
calls_flagged_stat() { grep -Eq '(^|[[:space:];&|({])([^[:space:];&|()]*/)?stat[[:space:]]+-[fc]'; }
stat_case() { # <寫法> <通過|不通過>
  local got=通過
  if printf '%s\n' "$1" | calls_flagged_stat; then got=不通過; fi
  assert_eq "$got" "$2" "原始碼檢查：$1"
}
stat_case "perl -e '@s = stat shift or exit 1; print \"\$s[9]\\n\"' \"\$1\"" 通過
stat_case 'stat -f %m "$1"' 不通過
stat_case '/usr/bin/stat -f %m "$1"' 不通過
stat_case 'stat -c %Y "$1"' 不通過
stat_case '/usr/bin/stat -c %Y "$1"' 不通過
stat_case 'stat -f %m "$1" 2>/dev/null || stat -c %Y "$1"' 不通過
declare -f file_mtime | calls_flagged_stat && fail "file_mtime 不能呼叫帶 -f 或 -c 的 stat：$(declare -f file_mtime)"

# --- 並行刪除不讓 collect 失敗（specs/file-mtime「MR 快取與背景重抓遇到並行刪除不讓 collect 失敗」）---
# 跟 bin/opsx 一樣開 set -euo pipefail 跑；刪除由包住 file_mtime 或 cat 的函式在讀取那一刻做，不靠時序
eval "orig_$(declare -f file_mtime)"
# 最後的 wait 等 no_spawn 在背景寫完 spawn 記號，斷言才不會比它早
under_opsx() { ( set -euo pipefail; "$@"; wait ); }
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"new222","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
# 快取還在 TTL 內：直接回快取，不叫 forge
wait_unlock "$CACHE.lock"; printf '%s\n' "$OLD" > "$CACHE"; aged 10 "$CACHE"; : > "$OPSX_FAKE_LOG"
assert_eq "$(OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C")" "$OLD" "快取還在 TTL 內時直接回快取"
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 0 "TTL 內不叫 forge"
# 快取在取年齡前被刪：改走同步抓
cache_gone() { file_mtime() { [ "$1" != "$CACHE" ] || rm -f "$CACHE"; orig_file_mtime "$@"; }; OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C"; }
stale_cache
j="$(under_opsx cache_gone)"; rc=$?
assert_eq "$rc" 0 "快取在取年齡前被刪，collect 不能失敗"
assert_eq "$(field "$j" head_sha)" new222 "快取在取年齡前被刪，改走同步抓"
# 背景重抓不真的開：perl 的 setsid 呼叫留下 spawn 記號、回 0，其他 perl 照跑。有沒有接手只看記號，不看誰寫 pid
no_spawn() { perl() { if [ "${1:-}" = -MPOSIX ]; then touch "$FX/spawned"; return 0; fi; command perl "$@"; }; }
# 這支 collect 刪鎖目錄時記一行；測試自己製造的刪除用 command rmdir，不會被記到
log_lock_rmdir() { rmdir() { [ "${1:-}" != "$CACHE.lock" ] || echo rmdir >> "$FX/lock-ops"; command rmdir "$@"; }; }
# 鎖目錄在取年齡前被持有者刪掉：當已放鎖、接手並開背景重抓，回過期快取
lock_gone() { no_spawn; file_mtime() { [ "$1" != "$CACHE.lock" ] || { touch "$FX/lock-age-read"; command rmdir "$CACHE.lock"; }; orig_file_mtime "$@"; }; OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C"; }
wait_unlock "$CACHE.lock"; stale_cache; mkdir "$CACHE.lock"; rm -f "$FX/lock-age-read" "$FX/spawned"
j="$(under_opsx lock_gone)"; rc=$?
assert_eq "$rc" 0 "鎖目錄在取年齡前被刪，collect 不能失敗"
assert_eq "$j" "$OLD" "鎖目錄被刪時回過期快取"
assert_file "$FX/lock-age-read"
assert_file "$FX/spawned"
rm -f "$CACHE.lock/pid"; rmdir "$CACHE.lock"
# pid 檔在存在檢查之後、讀內容之前被刪：當還沒寫 pid（不是當持有者已死），30 秒的鎖不接手、不開背景重抓
( : ) & DEADPID=$!; wait "$DEADPID"
pid_gone() { no_spawn; log_lock_rmdir; cat() { [ "${1:-}" != "$CACHE.lock/pid" ] || { touch "$FX/pid-read"; rm -f "$1"; }; command cat "$@"; }; OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C"; }
stale_cache; mkdir "$CACHE.lock"; printf '%s\n' "$DEADPID" > "$CACHE.lock/pid"; aged 30 "$CACHE.lock"; rm -f "$FX/pid-read" "$FX/spawned" "$FX/lock-ops"
j="$(under_opsx pid_gone)"; rc=$?
assert_eq "$rc" 0 "pid 檔在讀之前被刪，collect 不能失敗"
assert_eq "$j" "$OLD" "pid 檔被刪時回過期快取"
assert_file "$FX/pid-read"
assert_no_file "$FX/spawned"
assert_no_file "$FX/lock-ops"
[ -d "$CACHE.lock" ] || fail "不接手就不能動別支的鎖"
rm -f "$CACHE.lock/pid"; rmdir "$CACHE.lock"
# 取鎖年齡時舊鎖已放掉、另一支 collect 立刻建了新鎖：這支只試 mkdir，不刪那個新鎖、不開背景重抓
lock_regrab() { no_spawn; log_lock_rmdir; file_mtime() { if [ "$1" = "$CACHE.lock" ]; then command rmdir "$CACHE.lock"; orig_file_mtime "$@" || { mkdir "$CACHE.lock"; return 1; }; else orig_file_mtime "$@"; fi; }; OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C"; }
stale_cache; mkdir "$CACHE.lock"; rm -f "$FX/spawned" "$FX/lock-ops"
j="$(under_opsx lock_regrab)"; rc=$?
assert_eq "$rc" 0 "別支剛建鎖時 collect 不能失敗"
assert_eq "$j" "$OLD" "別支剛建鎖時回過期快取"
[ -d "$CACHE.lock" ] || fail "不能刪掉別支剛建的鎖"
assert_no_file "$FX/spawned"
assert_no_file "$FX/lock-ops"
rm -f "$CACHE.lock/pid"; rmdir "$CACHE.lock"
# 開背景重抓後、寫 pid 前，背景重抓已跑完拿掉鎖：寫不進 pid 不讓 collect 失敗
pid_write_gone() { no_spawn; [() { local r=0; builtin [ "$@" || r=$?; if builtin [ "$r" = 0 ] && builtin [ "${1:-}" = -d ] && builtin [ "${2:-}" = "$CACHE.lock" ]; then touch "$FX/pid-write"; rmdir "$CACHE.lock"; fi; return "$r"; }; OPSX_MR_CACHE_TTL=60 OPSX_MR_STALE_OK=1 mr_json "$C"; }
stale_cache; rm -f "$FX/pid-write"
j="$(under_opsx pid_write_gone)"; rc=$?
assert_eq "$rc" 0 "寫 pid 前鎖被拿掉，collect 不能失敗"
assert_eq "$j" "$OLD" "寫 pid 前鎖被拿掉時回過期快取"
assert_file "$FX/pid-write"
assert_no_file "$CACHE.lock"

# --- drive 仍能用 mr_state（它改成 source mr.sh）---
grep -q 'bin/lib/mr.sh' "$OPSX_ROOT/bin/lib/drive.sh" || fail "drive.sh 要 source mr.sh，不自己留一份 mr_state"
! grep -q '^mr_state()' "$OPSX_ROOT/bin/lib/drive.sh" || fail "drive.sh 裡不該再定義 mr_state"
echo ok
