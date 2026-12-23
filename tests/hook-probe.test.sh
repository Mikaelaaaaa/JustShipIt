#!/usr/bin/env bash
# opsx probe-hook：把指令當成一次 Bash 的 PreToolUse 交給 hooks/ 底下的 hook，只印判決，不執行指令。
# 驗收：openspec/changes/spec-card-archive-mechanisms/subs/review-hook-probe/specs/hook-probe/spec.md「probe 只問 hook 的判決，不執行指令」
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
OUT="$FX/probe.out"; ERR="$FX/probe.err"
probe() { opsx probe-hook "$@" > "$OUT" 2> "$ERR"; }

# 一般場景：放行印 allow，擋下印 deny 與原因，都退出 0
probe opsx-grant-gate.sh --cwd "$R" -- git status; assert_eq "$?" 0 "git status 退出 0：$(cat "$ERR")"
assert_eq "$(head -1 "$OUT" | cut -d '：' -f 1)" allow "git status 放行：$(cat "$OUT")"
probe opsx-grant-gate.sh --cwd "$R" -- git push origin main; assert_eq "$?" 0 "push main 退出 0：$(cat "$ERR")"
case "$(cat "$OUT")" in deny：?*) ;; *) fail "push main 要印 deny 與原因：$(cat "$OUT")" ;; esac
# 跟測試直接餵 hook 得到的判決一樣
assert_eq "deny：$(reason "$(gg 'git push origin main')")" "$(cat "$OUT")" "probe 跟直接餵 hook 的原因一樣"

# 邊界場景：hook 不存在、不在 hooks/ 底下、輸出壞掉且非零退出，一律退出 2 不印 allow
probe no-such-hook.sh --cwd "$R" -- git status; assert_eq "$?" 2 "hook 不存在退出 2"
assert_eq "$(cat "$OUT")" "" "hook 不存在不印判決"; assert_grep 'no-such-hook.sh' "$ERR"
probe ../bin/opsx --cwd "$R" -- git status; assert_eq "$?" 2 "hooks/ 外面的檔退出 2"
assert_eq "$(cat "$OUT")" "" "hooks/ 外面的檔不印判決"; assert_grep 'hooks/' "$ERR"
BR="$FX/broken-root"; mkdir -p "$BR/hooks"
for e in bin schemas references; do ln -s "$OPSX_ROOT/$e" "$BR/$e"; done
printf '#!/usr/bin/env bash\necho not json\nexit 1\n' > "$BR/hooks/broken.sh"
rc=0; (cd "$R" && OPSX_ROOT="$BR" opsx probe-hook broken.sh -- git status) > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 2 "壞掉的 hook 退出 2：$(cat "$OUT")"
assert_eq "$(cat "$OUT")" "" "壞掉的 hook 不印判決"; assert_grep 'broken.sh' "$ERR"
# 退出 0 但輸出不是 JSON 也算讀不懂
printf '#!/usr/bin/env bash\necho not json\n' > "$BR/hooks/garbled.sh"
rc=0; (cd "$R" && OPSX_ROOT="$BR" opsx probe-hook garbled.sh -- git status) > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 2 "輸出不是 JSON 退出 2：$(cat "$OUT")"
# 沒有 -- 或沒給指令是用法錯
rc=0; opsx probe-hook opsx-grant-gate.sh git status > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 2 "沒有 -- 退出 2"
rc=0; opsx probe-hook opsx-grant-gate.sh -- > "$OUT" 2> "$ERR" || rc=$?
assert_eq "$rc" 2 "沒給指令退出 2"

# 被判的指令不會被執行
probe opsx-grant-gate.sh --cwd "$R" -- touch "$FX/ran"
[ ! -e "$FX/ran" ] || fail "probe 不能執行被判的指令"
echo ok
