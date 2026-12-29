#!/usr/bin/env bash
# coordinate 自動跑 ring3 的 run 待辦：只收卡自己的測試檔、只碰本機 _test 庫、每張卡一個庫且跑前 migrate、
# 同時只跑一張卡、nice、記憶體不夠就排隊、同檔紅 3 次交使用者、卡歸檔時刪它的庫。
# 驗收：openspec/changes/db-tests-auto-run/specs/coordinate-ring3-run/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"

# fake opsx 把這兩個子命令交給真的 opsx：gates.md 真的被答
export OPSX_TEST_REAL="answer vitest-queue"
PY="$(cat "$OPSX_STATE_DIR/python")"
mkcard kb-a kb-b kb-ab
FXP="$(cd "$FX" && pwd -P)"
wt() { printf '%s/wt-%s' "$FXP" "$1"; }
mkdir -p "$(wt kb-a)" "$(wt kb-b)" "$(wt kb-ab)"
disp() {
  printf '{"demo/kb-a":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"worktree":"%s"},' "$(wt kb-a)" > "$DISP"
  printf '"demo/kb-b":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"worktree":"%s"},' "$(wt kb-b)" >> "$DISP"
  printf '"demo/kb-ab":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"worktree":"%s"}}' "$(wt kb-ab)" >> "$DISP"
}
disp
CONF="$OPSX_STATE_DIR/ring3.conf"
REDS="$OPSX_STATE_DIR/ring3/reds.json"

# fake pnpm：每次記一行 <cwd>|<參數>|TEST_DATABASE_URL 的庫名|DATABASE_URL 的庫名|nice 值|連線帳號。
# db:migrate 以 $FX/migrate-rc 結束（$FX/migrate-echo 在時把 DATABASE_URL 印出來）；
# ring3 的 vitest 在 $FX/ring3-hold 在時等它消失（最多 30 秒），印 $FX/pnpm-out、以 $FX/pnpm-rc 結束
mkdir -p "$FX/pnpmbin"
cat > "$FX/pnpmbin/pnpm" <<EOF
#!/usr/bin/env bash
u="\${TEST_DATABASE_URL:-\$DATABASE_URL}"; u="\${u#*://}"
printf '%s|%s|%s|%s|%s|%s\n' "\$(pwd -P)" "\$*" "\${TEST_DATABASE_URL##*/}" "\${DATABASE_URL##*/}" "\$("$PY" -I -c 'import os; print(os.getpriority(os.PRIO_PROCESS, 0))')" "\${u%%:*}" >> "$FX/pnpm.calls"
if [ "\$1" = db:migrate ]; then [ ! -f "$FX/migrate-echo" ] || printf 'connect %s failed\n' "\$DATABASE_URL"; [ ! -f "$FX/migrate-out" ] || cat "$FX/migrate-out"; exit "\$(cat "$FX/migrate-rc")"; fi
case "\$*" in *ring3*) n=0; while [ -f "$FX/ring3-hold" ] && [ \$n -lt 300 ]; do sleep 0.1; n=\$((n + 1)); done ;; esac
[ ! -f "$FX/pnpm-out" ] || cat "$FX/pnpm-out"
exit "\$(cat "$FX/pnpm-rc")"
EOF
# fake node：建庫與刪庫經它（真的走卡的 repo 裡 packages/db 的 postgres 套件），記 <動作>|<庫名>，以 $FX/node-rc 結束；
# 建庫時另記角色密碼有沒有給（node.pw）；$FX/node-sleep 在時先睡那麼多秒
cat > "$FX/pnpmbin/node" <<EOF
#!/usr/bin/env bash
[ ! -f "$FX/node-sleep" ] || sleep "\$(cat "$FX/node-sleep")"
printf '%s|%s\n' "\$OPSX_RING3_DB_OP" "\$OPSX_RING3_DB_NAME" >> "$FX/node.calls"
[ "\$OPSX_RING3_DB_OP" != create ] || printf '%s\n' "\${#OPSX_RING3_ROLE_PW}" > "$FX/node.pw"
exit "\$(cat "$FX/node-rc")"
EOF
# fake memory_pressure -Q：印 $FX/mem 的百分比；$FX/mem 不在就像讀不到
cat > "$FX/pnpmbin/memory_pressure" <<EOF
#!/usr/bin/env bash
[ -f "$FX/mem" ] || exit 1
printf 'The system has 17179869184 (4194304 pages with a page size of 4096).\nSystem-wide memory free percentage: %s%%\n' "\$(cat "$FX/mem")"
EOF
chmod +x "$FX/pnpmbin/pnpm" "$FX/pnpmbin/node" "$FX/pnpmbin/memory_pressure"
export PATH="$FX/pnpmbin:$PATH" OPSX_MEMORY_PRESSURE="$FX/pnpmbin/memory_pressure" OPSX_RING3_MEM_FLOOR=25

reset_fakes() {
  rm -f "$FX/pnpm.calls" "$FX/node.calls" "$FX/node.pw" "$FX/ring3-hold" "$FX/node-sleep" "$FX/migrate-echo" \
    "$FX/sbx.calls" "$FX/sbx.profile" "$FX/sbx.profile.pre" "$FX/sbx-fail"
  printf '0' > "$FX/pnpm-rc"; printf '0' > "$FX/migrate-rc"; printf '0' > "$FX/node-rc"; printf '39' > "$FX/mem"
  printf 'Test Files  1 passed (1)\nTests  1 passed (1)\n' > "$FX/pnpm-out"
  printf 'postgres://u:p@127.0.0.1:5532/app_test\n' > "$CONF"
}
# gate_of <卡> <gate> <建議>：寫進卡的 gates.md（needs: run、by: coordinator）
gate_of() { printf '## %s\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑 ring3\n建議: %s\n' "$2" "$3" > "$R/openspec/changes/$1/gates.md"; }
waiting_json() { printf '{"slug":"%s","section":"等待中","dispatch":%s,"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"%s","question":"跑 ring3","recommended":"%s","options":[],"items":[],"needs":"run","by":"coordinator","waits_on":null,"action":null}}' "$1" "$D" "$2" "$3"; }
# run_gate <卡> <建議>：只有這張卡有 run 待辦 r1
run_gate() {
  wait_ring3_idle
  gate_of "$1" r1 "$2"
  cards "[$(waiting_json "$1" r1 "$2")]"
}
wait_for() { local n=0; until grep -q -- "$2" "$1" 2>/dev/null || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done; grep -q -- "$2" "$1" 2>/dev/null; }
answer_of() { sed -n 's/^answer: //p' "$R/openspec/changes/$1/gates.md"; }
status_of() { sed -n 's/^status: //p' "$R/openspec/changes/$1/gates.md"; }
# ring3 的子程序退出、鎖放掉為止（最多 10 秒）
wait_ring3_idle() {
  local n=0
  until "$PY" -I -c 'import fcntl, os, sys
p = sys.argv[1]
os.path.exists(p) and fcntl.flock(open(p, "a"), fcntl.LOCK_EX | fcntl.LOCK_NB)' "$OPSX_STATE_DIR/ring3.lock" 2>/dev/null || [ "$n" -ge 100 ]; do sleep 0.1; n=$((n + 1)); done
}
calls() { if [ -f "$1" ]; then grep -c . "$1"; else echo 0; fi; }
vitest_calls() { if [ -f "$FX/pnpm.calls" ]; then grep -c '|vitest run' "$FX/pnpm.calls"; else echo 0; fi; }
reds_of() { "$PY" -I -c 'import json, sys
try: d = json.load(open(sys.argv[1]))
except FileNotFoundError: d = {}
print(d.get(sys.argv[2], {}).get(sys.argv[3], 0))' "$REDS" "$1" "$2"; }
seed_reds() { mkdir -p "$(dirname "$REDS")"; printf '%s' "$1" > "$REDS"; }
# 設定連 app_test 時卡的庫名前綴是 app_
db_name() { "$PY" -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import ring3; print(ring3.db_name(ring3.prefix_of("postgres://u:p@127.0.0.1:5532/app_test"), sys.argv[2]))' "$OPSX_ROOT/bin/lib" "$1"; }

# ========== ring3 建議的形狀判定（Scenario Outline，正例＋反例）==========
# 建議|是否執行
while IFS='|' read -r rec want; do
  reset_fakes; rm -f "$REDS"
  run_gate kb-a "$rec"
  round || fail "[$rec] rc：$(cat "$FX/out")"
  if [ "$want" = 執行 ]; then
    wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "[$rec] 跑完要作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out" 2>&1)"
    assert_eq "$(vitest_calls)" 1 "[$rec] vitest 叫一次"
    files="${rec#pnpm vitest run --project ring3 }"
    grep -qF "$(wt kb-a)|vitest run --project ring3 --maxWorkers=1 $files|app_kb_a_test|" "$FX/pnpm.calls" \
      || fail "[$rec] 在卡的 worktree 補 --maxWorkers=1 跑、連到卡自己的庫：$(cat "$FX/pnpm.calls")"
  else
    assert_eq "$(calls "$FX/pnpm.calls")" 0 "[$rec] fake pnpm 不能被叫"
    assert_eq "$(status_of kb-a)" open "[$rec] gate 不能被答"
  fi
done <<'ROWS'
pnpm vitest run --project ring3 packages/db/a.integration.test.ts|執行
pnpm vitest run --project ring3 a.integration.test.ts b.integration.test.ts|執行
pnpm vitest run --project ring3|不執行
TEST_DATABASE_URL=postgres://x pnpm vitest run --project ring3 a.test.ts|不執行
pnpm vitest run --project ring3 a.test.ts --reporter=json|不執行
pnpm vitest run --project ring3 ../other/a.test.ts|不執行
pnpm vitest run --project ring3 a.test.ts; rm -rf x|不執行
pnpm vitest run --project ring3 .|不執行
pnpm vitest run --project ring3 packages/db|不執行
pnpm vitest run --project ring3 group-kind|不執行
pnpm vitest run --project ring3 ./a.integration.test.ts|不執行
ROWS

# ========== 每次跑前先 migrate（正例）：建庫 → migrate → vitest，連線字串都指向卡自己的庫 ==========
reset_fakes; rm -f "$REDS"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "migrate 順序 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "要作答：$(cat "$LOG")"
assert_eq "$(cat "$FX/node.calls")" "create|app_kb_a_test" "先建庫（沒有才建）"
assert_eq "$(cut -d'|' -f2,4 "$FX/pnpm.calls" | head -n 1)" "db:migrate|app_kb_a_test" "migrate 在 vitest 前、DATABASE_URL 指向卡的庫"
assert_eq "$(cut -d'|' -f1 "$FX/pnpm.calls" | sort -u)" "$(wt kb-a)" "migrate 與 vitest 都在卡的 worktree 跑"
grep -q '|vitest run .*|app_kb_a_test|' "$FX/pnpm.calls" || fail "vitest 的 TEST_DATABASE_URL 指向卡的庫：$(cat "$FX/pnpm.calls")"
# ring3 每一步都經 sandbox-exec -p，profile 不落地（ring3-write-profile-removed D1、D2）
grep -q '^-p <profile> /usr/bin/true$' "$FX/sbx.calls" || fail "建庫前要用 -p 預檢：$(cat "$FX/sbx.calls")"
grep -q '^-p <profile> node -e ' "$FX/sbx.calls" || fail "建庫要經 sandbox-exec -p：$(cat "$FX/sbx.calls")"
grep -q '^-p <profile> pnpm db:migrate$' "$FX/sbx.calls" || fail "migrate 要經 sandbox-exec -p：$(cat "$FX/sbx.calls")"
grep -q '^-p <profile> pnpm vitest run --project ring3 ' "$FX/sbx.calls" || fail "ring3 vitest 要經 sandbox-exec -p：$(cat "$FX/sbx.calls")"
! grep -q '^-f ' "$FX/sbx.calls" || fail "sandbox-exec 不能收到 -f：$(cat "$FX/sbx.calls")"
grep -qF '(deny default)' "$FX/sbx.profile.pre" || fail "預檢的 profile 要有 (deny default)：$(cat "$FX/sbx.profile.pre")"
cmp -s "$FX/sbx.profile.pre" "$FX/sbx.profile" || fail "預檢與正式三步要同一份 profile"
assert_eq "$(find "$OPSX_STATE_DIR/mechrun" -name '*.sb' 2>/dev/null | wc -l | tr -d ' ')" 0 "profile 不能寫成 .sb 檔"
# 每張卡一個角色（D20）：migrate 與 vitest 拿卡自己的角色，不是 ring3.conf 那組 u；密碼存 state 目錄 600
assert_eq "$(cut -d'|' -f6 "$FX/pnpm.calls" | sort -u)" app_kb_a_test "migrate 與 vitest 只拿卡的角色"
assert_eq "$(cat "$FX/node.pw")" 32 "建庫時把 32 字元的角色密碼交給 node"
PWF="$OPSX_STATE_DIR/ring3/pw/app_kb_a_test"
[ -f "$PWF" ] || fail "角色密碼要存在 $PWF"
assert_eq "$(stat -f %Lp "$PWF")" 600 "角色密碼檔權限 600"
# 子程序降低優先權（正例）：pnpm 的 nice 比 coordinate（這支測試）高。
# agent 的沙盒不准 setpriority，真的 nice 調不動：這時換一支 fake nice，只驗 pnpm 是經 nice -n 10 起的
mine="$("$PY" -I -c 'import os; print(os.getpriority(os.PRIO_PROCESS, 0))')"
if "$PY" -I -c 'import os; os.setpriority(os.PRIO_PROCESS, 0, os.getpriority(os.PRIO_PROCESS, 0) + 1)' 2>/dev/null; then
  [ "$(cut -d'|' -f5 "$FX/pnpm.calls" | tail -n 1)" -gt "$mine" ] || fail "pnpm 的 nice 要大於 ${mine}：$(cat "$FX/pnpm.calls")"
else
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/nice.calls"\nshift 2\nexec "$@"\n' "$FX" > "$FX/pnpmbin/nice"; chmod +x "$FX/pnpmbin/nice"
  reset_fakes
  run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
  round || fail "nice rc：$(cat "$FX/out")"
  wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "nice 要作答：$(cat "$LOG")"
  # profile 是多行字串，指令落在它最後一行之後；建庫、migrate、vitest 三步各經一次 nice -n 10
  assert_eq "$(grep -c -- '^-n 10 ' "$FX/nice.calls")" 3 "建庫、migrate、vitest 都要經 nice -n 10 起：$(cat "$FX/nice.calls")"
  grep -q -- '^ pnpm vitest run --project ring3 --maxWorkers=1 a.integration.test.ts$' "$FX/nice.calls" || fail "vitest 要經 nice -n 10 起：$(cat "$FX/nice.calls")"
  grep -q -- '^ pnpm db:migrate$' "$FX/nice.calls" || fail "migrate 要經 nice -n 10 起：$(cat "$FX/nice.calls")"
  rm -f "$FX/pnpmbin/nice"
fi
# 作答摘要被測試紀錄的解析器認得：每檔結果與總數都解析得出
printf ' ✓ |ring3| a.integration.test.ts (2 tests) 30ms\n\n Test Files  1 passed (1)\n      Tests  2 passed (2)\n' > "$FX/vout"
"$PY" -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import ring3, testrecord
text = ring3.answer_text("pnpm vitest run --project ring3 a.integration.test.ts", 0, open(sys.argv[2]).read())
parsed = testrecord.parse_vitest(text, [], "/w", "/w")
assert parsed is not None and parsed[0] == {"a.integration.test.ts": {"passed": 2, "skipped": 0, "failed": 0}}, (text, parsed)
assert text.startswith("協調者代跑：pnpm vitest run --project ring3 a.integration.test.ts → exit 0"), text' "$OPSX_ROOT/bin/lib" "$FX/vout" \
  || fail "作答摘要要讓 testrecord.parse_vitest 解析出每檔結果"

# ========== 沙盒套不上不建庫、不作答（反例）==========
reset_fakes; rm -f "$REDS"; : > "$FX/sbx-fail"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "沙盒套不上 rc：$(cat "$FX/out")"
wait_for "$LOG" '代跑起不來' || fail "沙盒套不上要記代跑起不來：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out" 2>&1)"
wait_ring3_idle
assert_eq "$(count '^notification show \[demo/kb-a\] gate r1 代跑起不來')" 1 "通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "沙盒套不上第二輪 rc：$(cat "$FX/out")"
wait_ring3_idle
assert_eq "$(calls "$FX/pnpm.calls")$(calls "$FX/node.calls")" 00 "沙盒套不上不能建庫、migrate 或跑測試"
assert_eq "$(status_of kb-a)" open "沙盒套不上不能作答"
assert_eq "$(count '^notification show .*代跑起不來')" 0 "第二輪不再通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$FX/sbx-fail" "$OPSX_STATE_DIR"/mechrun/*.failed

# ========== migrate 失敗不跑測試也不計紅（反例）==========
reset_fakes; rm -f "$REDS"; printf '1' > "$FX/migrate-rc"; printf '1' > "$FX/pnpm-rc"
printf ' FAIL  |ring3| a.integration.test.ts > x\nTest Files  1 failed (1)\nTests  1 failed (1)\n' > "$FX/pnpm-out"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "migrate 失敗 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "migrate 失敗要照實作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out" 2>&1)"
case "$(answer_of kb-a)" in *db:migrate*"exit 1"*) ;; *) fail "答案要含 db:migrate 與 exit 1：$(answer_of kb-a)" ;; esac
assert_eq "$(vitest_calls)" 0 "migrate 失敗不叫 vitest"
assert_eq "$(reds_of demo/kb-a a.integration.test.ts)" 0 "migrate 失敗不計紅"
# 建庫失敗也一樣照實作答、不跑 migrate 與 vitest
reset_fakes; printf '1' > "$FX/node-rc"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "建庫失敗 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "建庫失敗要照實作答：$(cat "$LOG")"
case "$(answer_of kb-a)" in *app_kb_a_test*"exit 1"*) ;; *) fail "答案要寫建庫失敗：$(answer_of kb-a)" ;; esac
assert_eq "$(calls "$FX/pnpm.calls")" 0 "建庫失敗不跑 migrate 與 vitest"
# 建庫逾時：答案寫建庫這一步實際的逾時秒數，不寫整支 ring3 的（D18）
reset_fakes; printf '3' > "$FX/node-sleep"; export OPSX_RING3_DB_TIMEOUT=1
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "建庫逾時 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "建庫逾時要作答：$(cat "$LOG")"
case "$(answer_of kb-a)" in *"逾時 1 秒"*) ;; *) fail "答案要寫逾時 1 秒：$(answer_of kb-a)" ;; esac
unset OPSX_RING3_DB_TIMEOUT

# ========== 設定判定（Scenario Outline，正例＋反例）==========
# 設定|是否執行
while IFS='|' read -r conf want; do
  reset_fakes; rm -f "$REDS"
  case "$conf" in
    沒有設定檔) rm -f "$CONF" ;;
    不是UTF-8) printf '\377\376postgres\n' > "$CONF" ;;
    讀不了) printf 'postgres://u:p@127.0.0.1:5532/app_test\n' > "$CONF"; chmod 000 "$CONF" ;;
    *) printf '%s\n' "$conf" > "$CONF" ;;
  esac
  run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
  round || fail "[$conf] rc：$(cat "$FX/out")"
  [ ! -f "$CONF" ] || chmod 600 "$CONF"
  if [ "$want" = 執行 ]; then
    wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "[$conf] 跑完要作答：$(cat "$LOG")"
    assert_eq "$(vitest_calls)" 1 "[$conf] vitest 叫一次"
  else
    sleep 1
    assert_eq "$(calls "$FX/pnpm.calls")$(calls "$FX/node.calls")" 00 "[$conf] 不能建庫、migrate 或跑測試"
    assert_eq "$(status_of kb-a)" open "[$conf] gate 維持 open"
    assert_not_grep '^by: coordinator' "$R/openspec/changes/kb-a/gates.md"
    grep -q 'kb-a gate r1 .*ring3' "$LOG" || fail "[$conf] 要寫一行 coordinator.log：$(cat "$LOG")"
  fi
done <<'ROWS'
postgres://u:p@127.0.0.1:5532/app_test|執行
postgres://u:p@localhost:5532/app_test|執行
沒有設定檔|不執行
postgres://u:p@10.0.0.5:5432/app_test|不執行
postgres://u:p@127.0.0.1.evil.com:5432/app_test|不執行
postgres://u:p@127.0.0.1:5532/app|不執行
postgres://u:p@127.0.0.1:5532/app_test?host=db.example|不執行
postgres://u:p@127.0.0.1:5532/app_test#x|不執行
不是UTF-8|不執行
讀不了|不執行
ROWS

# ========== 連線字串不外流（反例）==========
reset_fakes; printf 'postgres://u:secret@127.0.0.1:5532/app_test\n' > "$CONF"; printf '1' > "$FX/migrate-rc"
printf 'error: password authentication failed for postgres://u:secret@127.0.0.1:5532/app_kb_a_test\n' > "$FX/migrate-out"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "不外流 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "要作答：$(cat "$LOG")"
assert_not_grep secret "$R/openspec/changes/kb-a/gates.md"
assert_not_grep secret "$LOG"
rm -f "$FX/migrate-out"
# 卡的角色密碼也不外流：migrate 把自己拿到的 URL 印出來
reset_fakes; printf '1' > "$FX/migrate-rc"; : > "$FX/migrate-echo"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "角色密碼不外流 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "要作答：$(cat "$LOG")"
assert_not_grep "$(cat "$OPSX_STATE_DIR/ring3/pw/app_kb_a_test")" "$R/openspec/changes/kb-a/gates.md"
assert_not_grep "$(cat "$OPSX_STATE_DIR/ring3/pw/app_kb_a_test")" "$LOG"
grep -q 'connect postgres://\*\*\*@' "$R/openspec/changes/kb-a/gates.md" || fail "答案裡的卡 URL 帳密要換成 ***：$(answer_of kb-a)"

# ========== 庫名由卡名算出（Scenario Outline，正例＋邊界）==========
assert_eq "$(db_name kb-a)" app_kb_a_test "kb-a 的庫名"
L60="$(printf 'k%.0s' $(seq 1 59))x"; L60b="$(printf 'k%.0s' $(seq 1 59))y"
n1="$(db_name "$L60")"; n2="$(db_name "$L60b")"
sha="$(printf '%s' "$L60" | shasum -a 1 | cut -c1-8)"
case "$n1" in app_*"$sha"*_test) ;; *) fail "60 字元卡名的庫名要以設定的前綴 app_ 開頭、_test 結尾、含 sha1 前 8 碼：$n1" ;; esac
[ "${#n1}" -le 63 ] || fail "庫名不能超過 63 bytes：${n1}（${#n1}）"
[ "$n1" != "$n2" ] || fail "只差最後一個字的兩張卡不能撞庫：$n1"

# ========== 同時只跑一張卡（正例）／ring3 不擋一般 vitest（正例）／一輪不等 ring3 跑完（反例）==========
reset_fakes; rm -f "$REDS"; : > "$FX/ring3-hold"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
: > "$FX/ring3-hold"
t0=$SECONDS
round || fail "kb-a 起跑 rc：$(cat "$FX/out")"
[ $((SECONDS - t0)) -lt 5 ] || fail "一輪要在 5 秒內結束，花了 $((SECONDS - t0)) 秒"
wait_for "$FX/pnpm.calls" 'ring3' || fail "kb-a 的 ring3 要起：$(cat "$LOG")"
gate_of kb-b r1 "pnpm vitest run --project ring3 b.integration.test.ts"
cards "[$(waiting_json kb-b r1 "pnpm vitest run --project ring3 b.integration.test.ts")]"
round || fail "kb-b rc：$(cat "$FX/out")"
sleep 1
! grep -q "$(wt kb-b)" "$FX/pnpm.calls" || fail "kb-a 在跑時 kb-b 的 ring3 不能起：$(cat "$FX/pnpm.calls")"
assert_eq "$(status_of kb-b)" open "kb-b 的 gate 維持 open"
grep -q '^by: coordinator' "$R/openspec/changes/kb-b/gates.md" || fail "排隊不交使用者：$(cat "$R/openspec/changes/kb-b/gates.md")"
# 一般白名單 vitest 不等 ring3
gate_of kb-b r2 "pnpm vitest run b.test.ts"
cards "[$(waiting_json kb-b r2 "pnpm vitest run b.test.ts")]"
round || fail "一般 vitest rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-b/gates.md" '^status: answered' || fail "ring3 在跑時一般 vitest 照跑：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
[ -f "$FX/ring3-hold" ] || fail "kb-a 的 ring3 要還在跑"
rm -f "$FX/ring3-hold"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "放行後 kb-a 要作答：$(cat "$LOG")"

# ========== 記憶體判定（Scenario Outline，正例＋反例）==========
# 剩餘|是否執行
while IFS='|' read -r mem want; do
  reset_fakes
  if [ "$mem" = 讀不到 ]; then rm -f "$FX/mem"; else printf '%s' "$mem" > "$FX/mem"; fi
  run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
  round || fail "[記憶體 $mem] rc：$(cat "$FX/out")"
  if [ "$want" = 執行 ]; then
    wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "[記憶體 $mem] 要跑：$(cat "$LOG")"
  elif [ "$want" = 交使用者 ]; then
    sleep 1
    assert_eq "$(calls "$FX/pnpm.calls")$(calls "$FX/node.calls")" 00 "[記憶體 $mem] 不起子程序"
    assert_not_grep '^by: coordinator' "$R/openspec/changes/kb-a/gates.md"
    assert_grep '讀不到剩餘記憶體' "$R/openspec/changes/kb-a/gates.md"
  else
    sleep 1
    assert_eq "$(calls "$FX/pnpm.calls")$(calls "$FX/node.calls")" 00 "[記憶體 $mem] 不起子程序"
    assert_eq "$(status_of kb-a)" open "[記憶體 $mem] gate 維持 open"
    grep -q '^by: coordinator' "$R/openspec/changes/kb-a/gates.md" || fail "[記憶體 $mem] 排隊不交使用者"
    grep -q 'kb-a gate r1 .*排隊：記憶體不足' "$LOG" || fail "[記憶體 $mem] 要寫一行 log：$(cat "$LOG")"
  fi
done <<'ROWS'
39|執行
10|不執行
25|執行
24|不執行
讀不到|交使用者
ROWS

# ========== 紅燈次數（Scenario Outline，正例＋反例）==========
# 種子|是否執行
while IFS='|' read -r seed want; do
  reset_fakes; seed_reds "$seed"
  run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
  round || fail "[$seed] rc：$(cat "$FX/out")"
  if [ "$want" = 執行 ]; then
    wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "[$seed] 要跑完作答：$(cat "$LOG")"
  else
    sleep 1
    assert_eq "$(calls "$FX/pnpm.calls")" 0 "[$seed] 紅 3 次不再跑"
    assert_eq "$(status_of kb-a)" open "[$seed] gate 維持 open"
    assert_not_grep '^by: coordinator' "$R/openspec/changes/kb-a/gates.md"
    assert_grep 'a.integration.test.ts 紅了 3 次' "$R/openspec/changes/kb-a/gates.md"
  fi
done <<'ROWS'
{}|執行
{"demo/kb-a":{"a.integration.test.ts":2}}|執行
{"demo/kb-a":{"a.integration.test.ts":3}}|不執行
{"demo/kb-b":{"a.integration.test.ts":3}}|執行
ROWS

# ========== 同檔不同案例紅都算這個檔（正例）／綠的檔不計紅（反例）==========
reset_fakes; rm -f "$REDS"; printf '1' > "$FX/pnpm-rc"
# vitest --project 的真實格式：FAIL 行帶 |ring3| 前綴；a 的每檔那行沒有 failed 數（beforeAll 失敗時案例記成 skipped）
printf ' ❯ |ring3| a.integration.test.ts (2 tests | 2 skipped)\n ✓ |ring3| b.integration.test.ts (2 tests)\n FAIL  |ring3| a.integration.test.ts > 匯出 > 空集合 [ a.integration.test.ts ]\nTest Files  1 failed | 1 passed (2)\nTests  2 passed | 2 skipped (4)\n' > "$FX/pnpm-out"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts b.integration.test.ts"
round || fail "第一次紅 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "第一次紅要作答：$(cat "$LOG")"
wait_ring3_idle
assert_eq "$(reds_of demo/kb-a a.integration.test.ts)" 1 "a 紅一次"
assert_eq "$(reds_of demo/kb-a b.integration.test.ts)" 0 "b 綠，不計紅"
printf '1' > "$FX/pnpm-rc"
printf ' FAIL  |ring3| a.integration.test.ts > 匯出 > 權限\nTest Files  1 failed (1)\nTests  1 failed | 1 passed (2)\n' > "$FX/pnpm-out"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "第二次紅 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "第二次紅要作答：$(cat "$LOG")"
wait_ring3_idle
assert_eq "$(reds_of demo/kb-a a.integration.test.ts)" 2 "同檔換個案例紅也算這個檔"

# ========== 認不出哪個檔紅時，建議裡每個檔各計一次（正例）==========
# vitest 沒印任何結果就以 1 結束（No test files found、連不上庫就退出）
reset_fakes; rm -f "$REDS"; printf '1' > "$FX/pnpm-rc"; printf 'No test files found, exiting with code 1\n' > "$FX/pnpm-out"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts b.integration.test.ts"
round || fail "認不出紅的檔 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "要作答：$(cat "$LOG")"
wait_ring3_idle
assert_eq "$(reds_of demo/kb-a a.integration.test.ts)$(reds_of demo/kb-a b.integration.test.ts)" 11 "認不出哪個檔紅時兩個檔各 +1"
# 逾時也一樣（D22）：vitest 卡住超過 ring3 的時限，被停掉、沒印結果
reset_fakes; rm -f "$REDS"; : > "$FX/ring3-hold"; export OPSX_MECHRUN_TIMEOUT=2
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts b.integration.test.ts"
: > "$FX/ring3-hold"
round || fail "逾時 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "逾時要作答：$(cat "$LOG")"
unset OPSX_MECHRUN_TIMEOUT; rm -f "$FX/ring3-hold"
wait_ring3_idle
assert_eq "$(reds_of demo/kb-a a.integration.test.ts)$(reds_of demo/kb-a b.integration.test.ts)" 11 "逾時時兩個檔各 +1"

# ========== gate 在跑的期間被答掉，這次紅不計（反例，D19）==========
reset_fakes; rm -f "$REDS"; printf '1' > "$FX/pnpm-rc"; : > "$FX/ring3-hold"
printf ' FAIL  |ring3| a.integration.test.ts > x\nTest Files  1 failed (1)\nTests  1 failed (1)\n' > "$FX/pnpm-out"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
: > "$FX/ring3-hold"
round || fail "跑中被答 rc：$(cat "$FX/out")"
wait_for "$FX/pnpm.calls" 'vitest run' || fail "vitest 要起：$(cat "$LOG")"
sed -i '' 's/^status: open$/status: answered/' "$R/openspec/changes/kb-a/gates.md"
rm -f "$FX/ring3-hold"
wait_ring3_idle
assert_eq "$(reds_of demo/kb-a a.integration.test.ts)" 0 "答案沒貼回的紅不計"

# ========== 正在跑的 gate 先認出來（正例）：記憶體掉到門檻下、紅燈到 3 都不改它的標示、不交使用者 ==========
reset_fakes; rm -f "$REDS"; : > "$FX/ring3-hold"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
: > "$FX/ring3-hold"
round || fail "起跑 rc：$(cat "$FX/out")"
wait_for "$FX/pnpm.calls" 'vitest run' || fail "vitest 要起：$(cat "$LOG")"
printf '5' > "$FX/mem"; seed_reds '{"demo/kb-a":{"a.integration.test.ts":3}}'
round || fail "跑中再一輪 rc：$(cat "$FX/out")"
grep -q '程式在跑' "$OPSX_STATE_DIR/ring3/status.json" || fail "在跑的 gate 標程式在跑：$(cat "$OPSX_STATE_DIR/ring3/status.json")"
grep -q '^by: coordinator' "$R/openspec/changes/kb-a/gates.md" || fail "在跑的 gate 不交使用者：$(cat "$R/openspec/changes/kb-a/gates.md")"
rm -f "$FX/ring3-hold"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "放行後要作答：$(cat "$LOG")"

# ========== 上次答不進去、找不到 sandbox-exec：交使用者，不起子程序（D17）==========
reset_fakes; rm -f "$REDS"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
MARK="$("$PY" -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import mechshape; print(mechshape.failed_mark(sys.argv[2], "demo/kb-a", "r1", "pnpm vitest run --project ring3 a.integration.test.ts"))' "$OPSX_ROOT/bin/lib" "$OPSX_STATE_DIR")"
mkdir -p "$(dirname "$MARK")"; printf 'rc 1\n' > "$MARK"
round || fail "答不進去 rc：$(cat "$FX/out")"
sleep 1
assert_eq "$(calls "$FX/pnpm.calls")$(calls "$FX/node.calls")" 00 "上次答不進去不再跑"
assert_not_grep '^by: coordinator' "$R/openspec/changes/kb-a/gates.md"
assert_grep '答不進去' "$R/openspec/changes/kb-a/gates.md"
rm -f "$MARK"
reset_fakes
SBX_SAVED="$OPSX_SANDBOX_EXEC"; export OPSX_SANDBOX_EXEC="$FX/no-such-sandbox-exec"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "沒有沙盒 rc：$(cat "$FX/out")"
sleep 1
export OPSX_SANDBOX_EXEC="$SBX_SAVED"
assert_eq "$(calls "$FX/pnpm.calls")$(calls "$FX/node.calls")" 00 "找不到 sandbox-exec 不起子程序"
assert_not_grep '^by: coordinator' "$R/openspec/changes/kb-a/gates.md"
assert_grep '找不到 sandbox-exec' "$R/openspec/changes/kb-a/gates.md"
# 要交使用者卻改不了 gates.md（卡目錄唯讀）：通知出去，不只記一行 log（D27）
reset_fakes; rm -f "$REDS"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
printf 'postgres://u:p@10.0.0.5:5432/app_test\n' > "$CONF"
chmod 555 "$R/openspec/changes/kb-a"; rm -f "$MEMO"
round || fail "gates.md 改不了 rc：$(cat "$FX/out")"
chmod 755 "$R/openspec/changes/kb-a"
[ -n "$(memo_get _notified demo/kb-a/gate/r1)" ] || fail "gates.md 改不了要通知：$(cat "$MEMO") $(cat "$LOG")"
assert_grep '^by: coordinator' "$R/openspec/changes/kb-a/gates.md"
# 卡的 worktree 不在：ring3 題交使用者並寫原因，不轉給協調者（D28）
reset_fakes; rm -f "$REDS"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
mv "$(wt kb-a)" "$FX/wt-kb-a.saved"
round || fail "沒有 worktree rc：$(cat "$FX/out")"
mv "$FX/wt-kb-a.saved" "$(wt kb-a)"
assert_eq "$(calls "$FX/pnpm.calls")$(calls "$FX/node.calls")" 00 "沒有 worktree 不起子程序"
assert_not_grep '^by: coordinator' "$R/openspec/changes/kb-a/gates.md"
assert_grep '沒有 worktree' "$R/openspec/changes/kb-a/gates.md"
# 作答前起不來（角色密碼檔寫不進）：記號、下一輪交使用者，不每輪重起
reset_fakes; rm -f "$REDS"
mv "$OPSX_STATE_DIR/ring3/pw" "$FX/pw.saved"; : > "$OPSX_STATE_DIR/ring3/pw"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "起不來 rc：$(cat "$FX/out")"
wait_ring3_idle
[ -f "$MARK" ] || fail "起不來要留記號：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out" 2>&1)"
round || fail "起不來下一輪 rc：$(cat "$FX/out")"
sleep 1
assert_eq "$(calls "$FX/pnpm.calls")$(calls "$FX/node.calls")" 00 "起不來不跑 migrate、建庫與測試"
assert_not_grep '^by: coordinator' "$R/openspec/changes/kb-a/gates.md"
rm -f "$MARK" "$OPSX_STATE_DIR/ring3/pw"; mv "$FX/pw.saved" "$OPSX_STATE_DIR/ring3/pw"

# ========== 歸檔刪庫（正例）／別張卡的庫不動（反例）==========
reset_fakes; rm -f "$REDS"
run_gate kb-a "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "kb-a 建庫 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "kb-a 要作答：$(cat "$LOG")"
run_gate kb-ab "pnpm vitest run --project ring3 a.integration.test.ts"
round || fail "kb-ab 建庫 rc：$(cat "$FX/out")"
wait_for "$R/openspec/changes/kb-ab/gates.md" '^status: answered' || fail "kb-ab 要作答：$(cat "$LOG")"
wait_ring3_idle
seed_reds '{"demo/kb-a":{"a.integration.test.ts":2},"demo/kb-ab":{"a.integration.test.ts":1}}'
archive_kb_a() { mkdir -p "$R/openspec/changes/archive"; mv "$R/openspec/changes/kb-a" "$R/openspec/changes/archive/2026-12-23-kb-a"; }
unarchive_kb_a() { mv "$R/openspec/changes/archive/2026-12-23-kb-a" "$R/openspec/changes/kb-a"; }
# 不符條件不刪（Scenario Outline，反例）
while IFS='|' read -r conf; do
  rm -f "$FX/node.calls"
  if [ "$conf" = 沒有設定檔 ]; then rm -f "$CONF"; else printf '%s\n' "$conf" > "$CONF"; fi
  archive_kb_a; cards '[]'
  round || fail "[$conf] 歸檔 rc：$(cat "$FX/out")"
  assert_eq "$(calls "$FX/node.calls")" 0 "[$conf] 不能刪庫"
  grep -q 'kb-a .*不刪' "$LOG" || fail "[$conf] 不刪要寫一行 log：$(cat "$LOG")"
  unarchive_kb_a
done <<'ROWS'
postgres://u:p@10.0.0.5:5432/app_test
沒有設定檔
ROWS
printf 'postgres://u:p@127.0.0.1:5532/app_test\n' > "$CONF"
# 卡的 ring3 還在跑時歸檔：這輪不刪，下一輪再刪
rm -f "$FX/pnpm.calls"; : > "$FX/ring3-hold"
gate_of kb-a r2 "pnpm vitest run --project ring3 a.integration.test.ts"
cards "[$(waiting_json kb-a r2 "pnpm vitest run --project ring3 a.integration.test.ts")]"
round || fail "kb-a 再跑 rc：$(cat "$FX/out")"
wait_for "$FX/pnpm.calls" 'vitest run' || fail "kb-a 的 vitest 要起：$(cat "$LOG")"
rm -f "$FX/node.calls"
archive_kb_a; cards '[]'
round || fail "跑中歸檔 rc：$(cat "$FX/out")"
assert_eq "$(calls "$FX/node.calls")" 0 "在跑的卡不刪庫"
grep -q 'kb-a .*還在跑' "$LOG" || fail "跑中不刪要寫一行 log：$(cat "$LOG")"
unarchive_kb_a; rm -f "$FX/ring3-hold"
wait_for "$R/openspec/changes/kb-a/gates.md" '^status: answered' || fail "放行後 kb-a 要作答：$(cat "$LOG")"
wait_ring3_idle
seed_reds '{"demo/kb-a":{"a.integration.test.ts":2},"demo/kb-ab":{"a.integration.test.ts":1}}'
rm -f "$FX/node.calls" "$FX/sbx.calls"
archive_kb_a; cards '[]'
# 密碼檔刪不掉（這裡換成一個目錄）：寫一行 log，照常清掉登記與紅燈次數，這輪不中斷
rm -f "$OPSX_STATE_DIR/ring3/pw/app_kb_a_test"; mkdir "$OPSX_STATE_DIR/ring3/pw/app_kb_a_test"
round || fail "歸檔刪庫 rc：$(cat "$FX/out")"
assert_eq "$(cat "$FX/node.calls")" "drop|app_kb_a_test" "只刪 kb-a 自己的庫"
grep -q '^-p <profile> node -e ' "$FX/sbx.calls" || fail "刪庫要經 sandbox-exec -p：$(cat "$FX/sbx.calls")"
! grep -q '^-f ' "$FX/sbx.calls" || fail "刪庫不能收到 -f：$(cat "$FX/sbx.calls")"
grep -q 'kb-a .*密碼檔.*刪不掉' "$LOG" || fail "密碼檔刪不掉要寫一行 log：$(cat "$LOG")"
grep -q 'kb-a"' "$OPSX_STATE_DIR/ring3/dbs.json" && fail "密碼檔刪不掉也要清登記：$(cat "$OPSX_STATE_DIR/ring3/dbs.json")"
rmdir "$OPSX_STATE_DIR/ring3/pw/app_kb_a_test"
[ ! -f "$OPSX_STATE_DIR/ring3/pw/app_kb_a_test" ] || fail "刪庫時一併刪角色密碼檔"
[ -f "$OPSX_STATE_DIR/ring3/pw/app_kb_ab_test" ] || fail "kb-ab 的角色密碼檔不動"
assert_eq "$(reds_of demo/kb-a a.integration.test.ts)" 0 "kb-a 的紅燈次數清掉"
assert_eq "$(reds_of demo/kb-ab a.integration.test.ts)" 1 "kb-ab 的紅燈次數不動"
# 刪過就不再刪
rm -f "$FX/node.calls"
round || fail "歸檔第二輪 rc：$(cat "$FX/out")"
assert_eq "$(calls "$FX/node.calls")" 0 "刪過的庫不再刪"
# 改過設定的庫名後歸檔：登記的庫名對不上，不刪、通知使用者去清，log 只寫一次（D29）
printf 'postgres://127.0.0.1:5532/other_test\n' > "$CONF"
mkdir -p "$R/openspec/changes/archive"; mv "$R/openspec/changes/kb-ab" "$R/openspec/changes/archive/2026-12-23-kb-ab"
rm -f "$FX/node.calls"
round || fail "庫名對不上 rc：$(cat "$FX/out")"
assert_eq "$(grep -c 'kb-ab .*app_kb_ab_test.*other_kb_ab_test' "$LOG")" 1 "庫名對不上第一輪寫一行 log，寫出兩個庫名"
round || fail "庫名對不上第二輪 rc：$(cat "$FX/out")"
assert_eq "$(grep -c 'kb-ab .*app_kb_ab_test' "$LOG")" 0 "庫名對不上的 log 不每輪重寫"
assert_eq "$(calls "$FX/node.calls")" 0 "庫名對不上不能刪庫"
[ -n "$(memo_get _notified demo/kb-ab/ring3-drop/app_kb_ab_test)" ] || fail "庫名對不上要通知：$(cat "$MEMO") $(cat "$LOG")"

! grep -q Traceback "$OPSX_STATE_DIR/mechrun.out" 2>/dev/null || fail "子程序不該丟例外：$(cat "$OPSX_STATE_DIR/mechrun.out")"
! grep -q Traceback "$FX/out" || fail "coordinate 不該丟例外：$(cat "$FX/out")"

echo "coordinate-ring3-run ok"
