#!/usr/bin/env bash
# tests/run.sh 逐檔輸出：START、PASS|FAIL <name> (<n>s)、總結行與退出碼。
# 驗收：specs/test-runner-progress/spec.md 的前三條 Requirement
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# run.sh 的 HERE 與 OPSX_ROOT 都從自己的位置推出來：複製進臨時的 tests/，旁邊放假測試
T="$FX/runner/tests"; mkdir -p "$T"
cp "$OPSX_ROOT/tests/run.sh" "$T/run.sh"
printf '#!/usr/bin/env bash\nsleep 3\n' > "$T/a-slow.test.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/b-ok.test.sh"
printf '#!/usr/bin/env bash\necho boom-line >&2\nexit 1\n' > "$T/c-bad.test.sh"

OUT="$FX/out.txt"
bash "$T/run.sh" > "$OUT" 2>&1 &
pid=$!

# 開始行先於結果行：a-slow 還在 sleep 時，START 已經寫出，PASS 還沒有
for _ in $(seq 50); do grep -q '^START a-slow$' "$OUT" && break; sleep 0.1; done
assert_grep '^START a-slow$' "$OUT"
assert_not_grep '^PASS a-slow' "$OUT"

rc=0; wait "$pid" || rc=$?

# 結果行帶秒數，失敗檔的原輸出縮排接在 FAIL 行後面
assert_grep '^PASS a-slow ([0-9][0-9]*s)$' "$OUT"
assert_grep '^PASS b-ok ([0-9][0-9]*s)$' "$OUT"
assert_grep '^FAIL c-bad ([0-9][0-9]*s)$' "$OUT"
assert_eq "$(grep -A1 '^FAIL c-bad' "$OUT" | tail -1)" "    boom-line"
# START 在同一檔的結果之前
[ "$(grep -n '^START c-bad$' "$OUT" | cut -d: -f1)" -lt "$(grep -n '^FAIL c-bad' "$OUT" | cut -d: -f1)" ] || fail "START c-bad 要在 FAIL c-bad 之前"

# 總結行與退出碼
assert_eq "$(grep '^pass=' "$OUT")" "pass=2 fail=1 skip=0"
[ "$rc" -ne 0 ] || fail "有失敗時退出碼要非 0"

# 每個參數都是過濾字，任一個命中就跑，同一檔只跑一次
# 驗收：opsx-runtime-fixes specs/opsx-cli-fixes/spec.md「多個過濾字」「沒給參數跑全部」
F="$FX/filters/tests"; mkdir -p "$F"
cp "$OPSX_ROOT/tests/run.sh" "$F/run.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$F/reap.test.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$F/drop.test.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$F/other.test.sh"
ran() { bash "$F/run.sh" "$@" 2>&1 | sed -n 's/^START //p' | sort | tr '\n' ' '; }
assert_eq "$(ran reap)" "reap "
assert_eq "$(ran reap drop)" "drop reap " "兩個過濾字各跑命中的檔"
assert_eq "$(ran reap reap)" "reap " "重複的過濾字只跑一次"
assert_eq "$(ran)" "drop other reap " "沒給參數跑全部"

# 以 .test.sh 結尾的參數只跑檔名完全相同的檔；完整檔名對不到任何檔時以非 0 結束（open-tasks-hidden-by-mr D6）
E="$FX/exact/tests"; mkdir -p "$E"
cp "$OPSX_ROOT/tests/run.sh" "$E/run.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$E/log.test.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$E/log-api.test.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$E/collect-log.test.sh"
eran() { bash "$E/run.sh" "$@" 2>&1 | sed -n 's/^START //p' | sort | tr '\n' ' '; }
assert_eq "$(eran log.test.sh)" "log " "完整檔名只跑那一個"
assert_eq "$(eran log)" "collect-log log log-api " "其他參數照舊子字串比對"
assert_eq "$(eran log.test.sh log-api)" "log log-api " "完整檔名與子字串可以混用"
assert_eq "$(eran tests/log.test.sh)" "log " "帶 tests/ 的完整檔名跟只寫檔名一樣"
bash "$E/run.sh" tests/log.test.sh > "$FX/path.out" 2>&1 || fail "帶 tests/ 的完整檔名對得到檔時退出 0：$(cat "$FX/path.out")"
bash "$E/run.sh" nope.test.sh > "$FX/nope.out" 2>&1 && fail "完整檔名對不到檔時要以非 0 結束：$(cat "$FX/nope.out")"
assert_eq "$(sed -n 's/^START //p' "$FX/nope.out")" "" "對不到時不跑任何檔"
