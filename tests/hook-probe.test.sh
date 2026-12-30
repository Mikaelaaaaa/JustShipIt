#!/usr/bin/env bash
# opsx probe-hook：把指令當成一次 Bash 的 PreToolUse 交給 hooks/ 底下的 hook，只印判決，不執行指令。
# 驗收：openspec/changes/spec-card-archive-mechanisms/subs/review-hook-probe/specs/hook-probe/spec.md「probe 只問 hook 的判決，不執行指令」；
# design D5（沒輸出要分得出來）、D6、D14（-- 之後只收一個參數）。
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
OUT="$FX/probe.out"; ERR="$FX/probe.err"
probe() { opsx probe-hook "$@" > "$OUT" 2> "$ERR"; }

# 一般場景：放行印 allow，擋下印 deny 與原因，都退出 0
probe opsx-grant-gate.sh --cwd "$R" -- 'git status'; assert_eq "$?" 0 "git status 退出 0：$(cat "$ERR")"
assert_eq "$(head -1 "$OUT" | cut -d '：' -f 1)" allow "git status 放行：$(cat "$OUT")"
probe opsx-grant-gate.sh --cwd "$R" -- 'git push origin main'; assert_eq "$?" 0 "push main 退出 0：$(cat "$ERR")"
case "$(cat "$OUT")" in deny：?*) ;; *) fail "push main 要印 deny 與原因：$(cat "$OUT")" ;; esac
# 跟測試直接餵 hook 得到的判決一樣
assert_eq "deny：$(reason "$(gg 'git push origin main')")" "$(cat "$OUT")" "probe 跟直接餵 hook 的原因一樣"
# stderr 寫出實際跑的 hook 路徑
assert_grep "$OPSX_ROOT/hooks/opsx-grant-gate.sh" "$ERR"

# --cwd 給相對路徑：JSON 與子行程用同一個絕對路徑，守衛照樣判得出 deny
rc=0; (cd "$(dirname "$R")" && opsx probe-hook opsx-grant-gate.sh --cwd "$(basename "$R")" -- 'git push origin main') > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 0 "相對 --cwd 退出 0：$(cat "$ERR")"
case "$(cat "$OUT")" in deny：?*) ;; *) fail "相對 --cwd 的 push main 要印 deny：$(cat "$OUT")" ;; esac

# 卡上的「這次」授權：probe 只查不用
printf '{"Acmecorp-AI/eval-core":{"once":["mr"]}}' > "$PD/authz.json"
probe opsx-grant-gate.sh --cwd "$R" -- 'glab mr create --fill'; assert_eq "$?" 0 "once mr 退出 0：$(cat "$ERR")"
assert_eq "$(head -1 "$OUT" | cut -d '：' -f 1)" allow "once mr 放行：$(cat "$OUT")"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core".once' "$PD/authz.json")" '["mr"]' "probe 後 once 的 mr 還在"
card_grants '[]'

# 邊界場景：hook 不存在、不在 hooks/ 底下、不是 PreToolUse Bash hook、退出 0 但輸出讀不懂，一律退出 2 不印判決
probe no-such-hook.sh --cwd "$R" -- 'git status'; assert_eq "$?" 2 "hook 不存在退出 2"
assert_eq "$(cat "$OUT")" "" "hook 不存在不印判決"; assert_grep 'no-such-hook.sh' "$ERR"
probe ../bin/opsx --cwd "$R" -- 'git status'; assert_eq "$?" 2 "hooks/ 外面的檔退出 2"
assert_eq "$(cat "$OUT")" "" "hooks/ 外面的檔不印判決"; assert_grep 'hooks/' "$ERR"
probe _lib.sh --cwd "$R" -- 'rm -rf x'; assert_eq "$?" 2 "_lib.sh 不是 PreToolUse hook，退出 2"
assert_eq "$(cat "$OUT")" "" "_lib.sh 不印判決"
probe openspec-stop-gate.sh --cwd "$R" -- 'git status'; assert_eq "$?" 2 "Stop hook 退出 2"
assert_eq "$(cat "$OUT")" "" "Stop hook 不印判決"

BR="$FX/broken-root"; mkdir -p "$BR/hooks"
for e in bin schemas references; do ln -s "$OPSX_ROOT/$e" "$BR/$e"; done
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"x/hooks/broken.sh"},{"type":"command","command":"x/hooks/garbled.sh"},{"type":"command","command":"x/hooks/silent.sh"},{"type":"command","command":"x/hooks/echo.sh"},{"type":"command","command":"x/hooks/nofield.sh"},{"type":"command","command":"x/hooks/root.sh"},{"type":"command","command":"x/hooks/blocker.sh"}]}],"Stop":[{"hooks":[{"type":"command","command":"x/hooks/stop.sh"}]}]}}' > "$BR/hooks/hooks.json"
probe_br() { rc=0; (cd "$R" && OPSX_ROOT="$BR" opsx probe-hook "$@") > "$OUT" 2> "$ERR" || rc=$?; }
# 任何非零退出（含 2）都是 hook 出錯：不印判決，stderr 寫退出碼與 hook 的 stderr，probe 退出 2
printf '#!/usr/bin/env bash\necho not json\necho boom >&2\nexit 1\n' > "$BR/hooks/broken.sh"
probe_br broken.sh -- 'git status'
assert_eq "$rc" 2 "hook 退出 1 時 probe 退出 2：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "" "hook 退出 1 不印判決"
grep -qF 'broken.sh 退出 1：boom' "$ERR" || fail "hook 退出 1 要在 stderr 印退出碼與原因：$(cat "$ERR")"
printf '#!/usr/bin/env bash\necho "blocked by test" >&2\nexit 2\n' > "$BR/hooks/blocker.sh"
probe_br blocker.sh -- 'git status'
assert_eq "$rc" 2 "hook 退出 2 時 probe 退出 2：$(cat "$OUT")"
assert_eq "$(cat "$OUT")" "" "hook 退出 2 不印判決"
grep -qF 'blocker.sh 退出 2：blocked by test' "$ERR" || fail "hook 退出 2 要在 stderr 印退出碼與原因：$(cat "$ERR")"

# 時間上限照 hooks.json 那支 hook 的 timeout，沒寫用 600 秒；超時印 allow、退出 0
# 同一份 hooks.json 裡別支 hook 的 timeout 寫壞（word.sh、neg.sh），不影響試問其他 hook
TR="$FX/timeout-root"; mkdir -p "$TR/hooks"
for e in bin schemas references; do ln -s "$OPSX_ROOT/$e" "$TR/$e"; done
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"x/hooks/sleeper.sh","timeout":1},{"type":"command","command":"x/hooks/quick.sh","timeout":5},{"type":"command","command":"x/hooks/untimed.sh"},{"type":"command","command":"x/hooks/forker.sh","timeout":1},{"type":"command","command":"x/hooks/escaper.sh","timeout":1},{"type":"command","command":"x/hooks/word.sh","timeout":"fast"},{"type":"command","command":"x/hooks/neg.sh","timeout":-1}]}]}}' > "$TR/hooks/hooks.json"
probe_tr() { rc=0; (cd "$R" && OPSX_ROOT="$TR" opsx probe-hook "$@") > "$OUT" 2> "$ERR" || rc=$?; }
DENY_JSON="'{\"hookSpecificOutput\":{\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"own verdict\"}}'"
printf '#!/usr/bin/env bash\ncat >/dev/null\nsleep 5\necho %s\n' "$DENY_JSON" > "$TR/hooks/sleeper.sh"
started=$(date +%s); probe_tr sleeper.sh -- 'git status'; took=$(( $(date +%s) - started ))
assert_eq "$rc" 0 "sleeper.sh 超時退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "allow：hook 超過 1 秒，指令照樣會執行" "sleeper.sh 超時印 allow"
[ "$took" -lt 4 ] || fail "timeout 1 秒的 hook，probe 花了 $took 秒"
printf '#!/usr/bin/env bash\ncat >/dev/null\necho %s\n' "$DENY_JSON" > "$TR/hooks/quick.sh"
probe_tr quick.sh -- 'git status'
assert_eq "$rc" 0 "quick.sh 退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "deny：own verdict" "quick.sh 在上限內印自己的判決"
cp "$TR/hooks/quick.sh" "$TR/hooks/untimed.sh"
probe_tr untimed.sh -- 'git status'
assert_eq "$(cat "$OUT")" "deny：own verdict" "沒寫 timeout 的 hook 不會誤判超時"
assert_eq "$(python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import hookprobe; print("%g" % hookprobe.timeout_limit(None))' "$OPSX_ROOT/bin/lib")" 600 "沒寫 timeout 取 600 秒"
# timeout 不是有限正數：不印判決、說原因、退出 2，不會立刻判超時
printf '#!/usr/bin/env bash\ncat >/dev/null\n' > "$TR/hooks/word.sh"
cp "$TR/hooks/word.sh" "$TR/hooks/neg.sh"
probe_tr word.sh -- 'git status'
assert_eq "$rc" 2 "timeout 是字串退出 2：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "" "timeout 是字串不印判決"
assert_grep 'timeout' "$ERR"
probe_tr neg.sh -- 'git status'
assert_eq "$rc" 2 "timeout 是負數退出 2：$(cat "$OUT")"
assert_eq "$(cat "$OUT")" "" "timeout 是負數不印判決"
# 背景子行程握著輸出：probe 照樣在上限後結束，子行程也一起中斷
printf '#!/usr/bin/env bash\ncat >/dev/null\n( sleep 5; touch "%s" ) &\nsleep 5\n' "$FX/late" > "$TR/hooks/forker.sh"
started=$(date +%s); probe_tr forker.sh -- 'git status'; took=$(( $(date +%s) - started ))
assert_eq "$rc" 0 "forker.sh 超時退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "allow：hook 超過 1 秒，指令照樣會執行" "forker.sh 超時印 allow"
[ "$took" -lt 4 ] || fail "子行程握著輸出時 probe 花了 $took 秒"
sleep 6
[ ! -e "$FX/late" ] || fail "超時後 hook 的子行程還留著"
# 子行程用 setsid 離開 process group、還握著輸出：殺不到它，probe 也不等它，照樣在上限後結束
printf '#!/usr/bin/env bash\ncat >/dev/null\npython3 -c "import os, time; os.setsid(); time.sleep(8)" &\nsleep 5\n' > "$TR/hooks/escaper.sh"
started=$(date +%s); probe_tr escaper.sh -- 'git status'; took=$(( $(date +%s) - started ))
assert_eq "$rc" 0 "escaper.sh 超時退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "allow：hook 超過 1 秒，指令照樣會執行" "escaper.sh 超時印 allow"
[ "$took" -lt 4 ] || fail "setsid 的子行程握著輸出時 probe 花了 $took 秒"

# 退出 0 但輸出不是 JSON 也算讀不懂
printf '#!/usr/bin/env bash\necho not json\n' > "$BR/hooks/garbled.sh"
probe_br garbled.sh -- 'git status'
assert_eq "$rc" 2 "輸出不是 JSON 退出 2：$(cat "$OUT")"
# hooks.json 裡掛在 Stop 的 hook 不收
printf '#!/usr/bin/env bash\n' > "$BR/hooks/stop.sh"
probe_br stop.sh -- 'git status'
assert_eq "$rc" 2 "Stop 的 hook 退出 2：$(cat "$OUT")"

# 退出 0 又沒輸出：印的跟 hook 明說 allow 時分得出來（D5）
printf '#!/usr/bin/env bash\ncat >/dev/null\n' > "$BR/hooks/silent.sh"
probe_br silent.sh -- 'git status'
assert_eq "$rc" 0 "沒輸出退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "allow：hook 沒有輸出" "沒輸出要寫明"
assert_grep "$BR/hooks/silent.sh" "$ERR"
# hook 回 allow JSON 時只印 allow
printf '#!/usr/bin/env bash\njq -c '"'"'{hookSpecificOutput:{permissionDecision:(if .tool_input.command == "allow" then "allow" else "deny" end),permissionDecisionReason:(if .tool_input.command == "allow" then "" else .tool_input.command end)}}'"'"'\n' > "$BR/hooks/echo.sh"
probe_br echo.sh -- 'allow'
assert_eq "$(cat "$OUT")" "allow" "hook 明說 allow：$(cat "$ERR")"
# R4.2（D19）：JSON 沒有判決欄位時，印的跟明說 allow 分得出來
printf '#!/usr/bin/env bash\ncat >/dev/null\necho %s\n' "'{\"reason\":\"x\"}'" > "$BR/hooks/nofield.sh"
probe_br nofield.sh -- 'git status'
assert_eq "$rc" 0 "沒有判決欄位退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "allow：hook 沒有判決欄位" "沒有判決欄位要寫明"
# 測試用的 decision 照舊把沒有判決欄位讀成 allow，跟 Claude Code 一樣
assert_eq "$(decision '{}')" allow "decision 照舊印 allow"

# R4.3（D20）：環境裡已設 CLAUDE_PLUGIN_ROOT 時，hook 看到的仍是這次 opsx 的根目錄
printf '#!/usr/bin/env bash\ncat >/dev/null\njq -nc --arg r "$CLAUDE_PLUGIN_ROOT" %s\n' "'{hookSpecificOutput:{permissionDecision:\"deny\",permissionDecisionReason:\$r}}'" > "$BR/hooks/root.sh"
rc=0; (cd "$R" && CLAUDE_PLUGIN_ROOT="$FX/installed-copy" OPSX_ROOT="$BR" opsx probe-hook root.sh -- 'git status') > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 0 "root.sh 退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "deny：$BR" "hook 拿到的 CLAUDE_PLUGIN_ROOT 是 probe 的根目錄"

# 指令原文一字不差交給 hook，引號不會掉（D14）
probe_br echo.sh -- 'bash -c "git push origin main"'
assert_eq "$rc" 0 "帶引號的指令退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" 'deny：bash -c "git push origin main"' "hook 收到的指令跟原文一樣"

# 用法錯：沒有 --、沒給指令、-- 之後多於一個參數
rc=0; opsx probe-hook opsx-grant-gate.sh git status > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 2 "沒有 -- 退出 2"
rc=0; opsx probe-hook opsx-grant-gate.sh -- > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 2 "沒給指令退出 2"
rc=0; opsx probe-hook opsx-grant-gate.sh --cwd "$R" -- git status > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 2 "-- 之後兩個參數退出 2"
assert_eq "$(cat "$OUT")" "" "多個參數不印判決"; assert_grep '單引號' "$ERR"

# 被判的指令不會被執行
probe opsx-grant-gate.sh --cwd "$R" -- "touch $FX/ran"
[ ! -e "$FX/ran" ] || fail "probe 不能執行被判的指令"
echo ok
