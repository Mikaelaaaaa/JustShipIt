#!/usr/bin/env bash
# coordinate 自己跑白名單形狀的 run 待辦：argv 比對、在卡的 worktree 背景跑、跑完照實 opsx answer；不在白名單的照舊交協調者 session。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/coordinate-runs-mechanical-gates/specs/coordinate-mechanical-run/spec.md、
# openspec/changes/oneshot-load-limits/specs/coordinate-mechanical-run/spec.md（全機器一個代跑槽、skip 加註）
# openspec/changes/mechrun-todo-not-pass/specs/coordinate-mechanical-run/spec.md（todo 加註）
# openspec/changes/mechrun-out-and-stale-green/specs/coordinate-mechanical-run/spec.md（stdout 經 stdin 交給 answer、不留輸出檔）
REAL_GIT="$(command -v git)"
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"

# fake opsx 把這兩個子命令交給真的 opsx：gates.md 真的被答、vitest 鎖真的拿
export OPSX_TEST_REAL="answer vitest-queue"
mkcard a
A="$R/openspec/changes/a"
# 卡的 worktree 是 R 真的 worktree、有 a.test.ts：寫紀錄那幾段讓它底下的 git 走真的（OPSX_TEST_REAL_GIT_UNDER）
WT="$(cd "$FX" && pwd -P)/wt-a"
"$REAL_GIT" -C "$R" worktree add -q -b feat/a/mikaela "$WT"
printf 'test("a", () => {})\n' > "$WT/a.test.ts"
"$REAL_GIT" -C "$WT" add a.test.ts
"$REAL_GIT" -C "$WT" commit -qm a
J="$OPSX_STATE_DIR-protected/test-runs/demo/a.jsonl"
records() { if [ -f "$J" ]; then grep -c . "$J"; else echo 0; fi; }
# opened：照 agent 寫 gates.md 的路走 gate-timestamp hook，補 opened_at、記開 gate 時的指紋
clock=10
opened() {
  clock=$((clock + 1))
  printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$A/gates.md" \
    | CLAUDE_PLUGIN_ROOT="$OPSX_ROOT" OPSX_NOW="2026-12-16T12:00:${clock}+08:00" bash "$OPSX_ROOT/hooks/gate-timestamp.sh" >/dev/null
}
verdict_of() { bash "$OPSX_ROOT/bin/opsx" test-record verdict a --repo "$WT" a.test.ts | cut -f2; }
printf '{"demo/a":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"worktree":"%s"}}' "$WT" > "$DISP"

# fake pnpm：記 cwd 與參數；先印 $FX/pnpm-pre；$FX/pnpm-hold 在就等它消失（最多 30 秒），等完記一行到 $FX/pnpm.ended；
# 印 $FX/pnpm-out 到 stdout、$FX/pnpm-err 到 stderr，以 $FX/pnpm-rc 結束。
# 同時有兩支在跑時記一行到 $FX/pnpm.overlap（mkdir 是原子的）
mkdir -p "$FX/pnpmbin"
cat > "$FX/pnpmbin/pnpm" <<EOF
#!/usr/bin/env bash
printf '%s|%s\n' "\$(pwd -P)" "\$*" >> "$FX/pnpm.calls"
mkdir "$FX/pnpm.running" 2>/dev/null || echo overlap >> "$FX/pnpm.overlap"
[ ! -f "$FX/pnpm-pre" ] || cat "$FX/pnpm-pre"
n=0; while [ -f "$FX/pnpm-hold" ] && [ \$n -lt 300 ]; do sleep 0.1; n=\$((n + 1)); done
sleep 0.2
rmdir "$FX/pnpm.running" 2>/dev/null
echo ended >> "$FX/pnpm.ended"
[ ! -f "$FX/pnpm-out" ] || cat "$FX/pnpm-out"
[ ! -f "$FX/pnpm-err" ] || cat "$FX/pnpm-err" >&2
exit "\$(cat "$FX/pnpm-rc")"
EOF
chmod +x "$FX/pnpmbin/pnpm"
export PATH="$FX/pnpmbin:$PATH"

# run_gate <建議>：卡 a 的 run 待辦 g1（needs: run、by: coordinator）
run_gate() {
  wait_unlocked
  printf '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑測試\n建議: %s\n' "$1" > "$A/gates.md"
  cards '[{"slug":"a","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"g1","question":"跑測試","recommended":"'"$1"'","options":[],"items":[],"needs":"run","by":"coordinator","waits_on":null,"action":null}}]'
  rm -f "$FX/pnpm.calls" "$FX/pnpm-hold" "$FX/pnpm-pre" "$FX/pnpm-err"; printf '0' > "$FX/pnpm-rc"; : > "$FX/pnpm-out"
}
# wait_for <檔> <grep pattern>：最多等 20 秒
wait_for() { local n=0; until grep -q -- "$2" "$1" 2>/dev/null || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done; grep -q -- "$2" "$1" 2>/dev/null; }
answer_of() { sed -n 's/^answer: //p' "$A/gates.md"; }
# 代跑子程序都退出、鎖放掉為止（最多 10 秒）：作答後子程序還要記 log、退出，下一列才不會撞到「還在跑」
wait_unlocked() {
  local n=0
  until "$(cat "$OPSX_STATE_DIR/python")" -I -c 'import fcntl, glob, sys
for p in glob.glob(sys.argv[1] + "/*.lock"):
    fcntl.flock(open(p, "a"), fcntl.LOCK_EX | fcntl.LOCK_NB)' "$OPSX_STATE_DIR/mechrun" 2>/dev/null || [ "$n" -ge 100 ]; do sleep 0.1; n=$((n + 1)); done
}
calls() { if [ -f "$FX/pnpm.calls" ]; then grep -c . "$FX/pnpm.calls"; else echo 0; fi; }

# ========== 指令形狀判定（Scenario Outline，正例＋反例）==========
# 建議|是否執行
while IFS='|' read -r rec want; do
  run_gate "$rec"
  round || fail "[$rec] rc：$(cat "$FX/out")"
  if [ "$want" = 執行 ]; then
    grep -q '代跑 demo/a g1' "$LOG" || fail "[$rec] 要代跑：$(cat "$LOG")"
    wait_for "$A/gates.md" '^status: answered' || fail "[$rec] 跑完要作答：$(cat "$A/gates.md") $(cat "$LOG")"
    assert_eq "$(calls)" 1 "[$rec] fake pnpm 叫一次"
    assert_eq "$(cat "$FX/pnpm.calls")" "$WT|${rec#pnpm }" "[$rec] 在卡的 worktree 照 argv 跑"
  else
    ! grep -q '代跑 demo/a g1' "$LOG" || fail "[$rec] 不在白名單不能代跑：$(cat "$LOG")"
    grep -q 'gate g1' "$LOG" || fail "[$rec] 照舊記一行給協調者或人：$(cat "$LOG")"
    grep -q '^status: open' "$A/gates.md" || fail "[$rec] gate 不能被答：$(cat "$A/gates.md")"
    assert_eq "$(calls)" 0 "[$rec] fake pnpm 不能被叫"
  fi
  # ring3 形狀不在這條白名單，交給 ring3 那條路；這裡沒有 ring3.conf，所以交使用者（db-tests-auto-run）
  case "$rec" in *"--project ring3"*) grep -q 'demo/a gate g1 ring3 不自動跑，交使用者' "$LOG" || fail "[$rec] 要交給 ring3 那條路：$(cat "$LOG")" ;; esac
done <<'ROWS'
pnpm vitest run packages/db/a.test.ts|執行
pnpm exec vitest run a.test.ts b.test.ts|執行
pnpm exec tsc --noEmit -p apps/web|執行
pnpm typecheck:budget|執行
git push gitlab HEAD|不執行
pnpm vitest run a.test.ts; rm -rf x|不執行
pnpm vitest run $(cat list)|不執行
TEST_DATABASE_URL=postgres://x pnpm vitest run a.test.ts|不執行
pnpm vitest run --project ring3 a.test.ts|不執行
pnpm vitest run ../other/a.test.ts|不執行
pnpm vitest|不執行
ROWS

# ========== 代跑經 sandbox-exec，profile 跟 agent pane 同級（design D16，正例）==========
run_gate "pnpm vitest run a.test.ts"; rm -f "$FX/sbx.calls" "$FX/sbx.profile" "$FX/sbx.profile.pre"
round || fail "沙盒 rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "沙盒裡跑完要作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
grep -q -- '^-p <profile> pnpm vitest run a\.test\.ts$' "$FX/sbx.calls" || fail "要經 sandbox-exec -p <profile 字串> 跑：$(cat "$FX/sbx.calls" 2>&1)"
grep -q -- '^-p <profile> /usr/bin/true$' "$FX/sbx.calls" || fail "預檢也要用 -p 帶 profile：$(cat "$FX/sbx.calls" 2>&1)"
# 預檢過了才代表正式那次套得上：兩次要是同一份，而且不是空的
grep -qF -- '(deny default)' "$FX/sbx.profile.pre" || fail "預檢的 profile 要是真的 profile：$(cat "$FX/sbx.profile.pre" 2>&1)"
cmp -s "$FX/sbx.profile.pre" "$FX/sbx.profile" || fail "預檢與正式執行要用同一份 profile：$(diff "$FX/sbx.profile.pre" "$FX/sbx.profile" 2>&1)"
# profile 不落地（反例）：agent pane 寫得進 state，落地的 profile 在排隊期間可被換掉
! grep -q -- '^-f ' "$FX/sbx.calls" || fail "sandbox-exec 不能收到 -f：$(cat "$FX/sbx.calls")"
assert_eq "$(find "$OPSX_STATE_DIR/mechrun" -name '*.sb' | wc -l | tr -d ' ')" 0 "state 的 mechrun 底下不能有 .sb 檔：$(ls "$OPSX_STATE_DIR/mechrun")"
SD="$(cd "$OPSX_STATE_DIR" && pwd -P)"
# 跟 agent pane 同級（design D16）：預設全擋，只放行跑 node／pnpm 要的；擋讀清單至少等於 agent pane 的憑證清單
for s in '(deny default)' "(subpath \"$WT\")" '(deny file-read*' "(subpath \"$SD\")" "(subpath \"$SD-protected\")" '(deny network*)' '(remote ip "localhost:*")' \
  "(subpath \"$HOME/.ssh\")" "(subpath \"$HOME/.aws\")" "(subpath \"$HOME/.config/gcloud\")" "(subpath \"$HOME/.azure\")" \
  "(subpath \"$HOME/.gnupg\")" "(subpath \"$HOME/.okta\")" "(subpath \"$HOME/.vault-token\")" "(subpath \"$HOME/.terraform.d\")" \
  "(subpath \"$HOME/.terraformrc\")" "(subpath \"$HOME/.claude/.credentials.json\")" "(subpath \"$HOME/.config/gh\")" \
  "(subpath \"$HOME/.config/glab-cli\")" "(subpath \"$HOME/.npmrc\")" "(subpath \"$HOME/.netrc\")" "(subpath \"$HOME/.git-credentials\")"; do
  grep -qF -- "$s" "$FX/sbx.profile" || fail "profile 要有 ${s}：$(cat "$FX/sbx.profile")"
done
# 反例：以 allow default 打底、沒限路徑的 unix socket、整個 /private/tmp 可寫、keychain 與 launchd 的 mach 服務，都會讓測試程式跳出沙盒
for s in '(allow default)' '(remote unix-socket)' '(subpath "/private/tmp")' '(remote ip "*:*")' 'SecurityServer' 'securityd' 'launchd'; do
  ! grep -qF -- "$s" "$FX/sbx.profile" || fail "profile 不能有 ${s}：$(cat "$FX/sbx.profile")"
done
# 排隊期間不重讀 agent 寫得進的檔（反例）：預檢過後、等 vitest 鎖的期間，把 state/mechrun 底下的一般檔都換成 (allow default)，
# 正式那次的 profile 仍要跟預檢那份相同
run_gate "pnpm vitest run a.test.ts"; rm -f "$FX/sbx.calls" "$FX/sbx.profile" "$FX/sbx.profile.pre" "$FX/lock-held" "$FX/lock-release"
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT, 0o644); fcntl.flock(fd, fcntl.LOCK_EX); open(sys.argv[2], "w").close()
for _ in range(200):
    if os.path.exists(sys.argv[3]): break
    time.sleep(0.1)' "$OPSX_STATE_DIR/vitest.lock" "$FX/lock-held" "$FX/lock-release" &
holder=$!
n=0; until [ -e "$FX/lock-held" ] || [ "$n" -ge 50 ]; do sleep 0.1; n=$((n + 1)); done
round || fail "換檔 rc：$(cat "$FX/out")"
n=0; until [ -s "$FX/sbx.profile.pre" ] || [ "$n" -ge 100 ]; do sleep 0.1; n=$((n + 1)); done
[ -s "$FX/sbx.profile.pre" ] || fail "預檢要在排鎖前跑完：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
find "$OPSX_STATE_DIR/mechrun" -type f ! -name '*.lock' -exec sh -c 'printf "(version 1)\n(allow default)\n" > "$1"' _ {} \;
: > "$FX/lock-release"
wait "$holder"
wait_for "$A/gates.md" '^status: answered' || fail "換檔後要作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
cmp -s "$FX/sbx.profile.pre" "$FX/sbx.profile" || fail "排隊期間換掉 state 裡的檔，正式執行的 profile 不能跟著變：$(diff "$FX/sbx.profile.pre" "$FX/sbx.profile" 2>&1)"
# 沙盒套不上（profile 被拒）是環境錯誤，不能答成測試紅了：不作答、通知一次、不重跑（反例）
: > "$FX/sbx-fail"
run_gate "pnpm vitest run a.test.ts"
round || fail "沙盒套不上 rc：$(cat "$FX/out")"
wait_for "$LOG" '代跑起不來' || fail "沙盒套不上要記代跑起不來：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
grep -q '^status: open' "$A/gates.md" || fail "沙盒套不上不能作答：$(cat "$A/gates.md")"
assert_eq "$(calls)" 0 "沙盒套不上時 fake pnpm 不能被叫"
assert_eq "$(count '^notification show \[demo/a\] gate g1 代跑起不來')" 1 "通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "沙盒套不上第二輪 rc：$(cat "$FX/out")"
sleep 1
assert_eq "$(count '^notification show .*g1')" 0 "第二輪不再通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$FX/sbx-fail" "$OPSX_STATE_DIR"/mechrun/*.failed

# 不代跑的白名單題要真的經頻道送到協調者：起 fake channel，事件記成 `channel t1 <一行>` 進 $OPSX_FAKE_LOG
export OPSX_TEST_COORDINATOR_UP=1
fake_channel "$OPSX_STATE_DIR/coordinator-channel.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
# 找不到 sandbox-exec：不代跑，照不在白名單的代跑題交協調者（反例）
export OPSX_SANDBOX_EXEC="$FX/no-sandbox-exec"
run_gate "pnpm vitest run a.test.ts"
round || fail "沒沙盒 rc：$(cat "$FX/out")"
! grep -q '代跑 demo/a g1' "$LOG" || fail "沒有 sandbox-exec 不能代跑：$(cat "$LOG")"
assert_not_grep '是白名單指令，coordinate 代跑' "$LOG"
grep -q '^channel t1 \[demo/a\] gate g1 ' "$OPSX_FAKE_LOG" || fail "沒有 sandbox-exec 時要經頻道送協調者：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(calls)" 0 "沒有 sandbox-exec 時 fake pnpm 不能被叫"
export OPSX_SANDBOX_EXEC="$FX/sbxbin/sandbox-exec"

# ========== 卡的 worktree 不在：不代跑，照不在白名單的代跑題交協調者（design D19，反例）==========
printf '{"demo/a":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"worktree":"%s"}}' "$FX/no-such-wt" > "$DISP"
# 同一個 gate 上一段已送過，memo 會去重；清掉才看得到這段自己送的
rm -f "$MEMO"
run_gate "pnpm vitest run a.test.ts"
round || fail "沒 worktree rc：$(cat "$FX/out")"
! grep -q 'ok   代跑 demo/a g1' "$LOG" || fail "worktree 不在不能代跑：$(cat "$LOG")"
assert_not_grep '是白名單指令，coordinate 代跑' "$LOG"
grep -q '^channel t1 \[demo/a\] gate g1 ' "$OPSX_FAKE_LOG" || fail "worktree 不在要經頻道送協調者：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(calls)" 0 "worktree 不在時 fake pnpm 不能被叫"
printf '{"demo/a":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"worktree":"%s"}}' "$WT" > "$DISP"
unset OPSX_TEST_COORDINATOR_UP
rm -f "$OPSX_STATE_DIR/coordinator-channel.json" "$MEMO"

# ========== 一輪不等測試跑完（正例）==========
run_gate "pnpm vitest run a.test.ts"
: > "$FX/pnpm-hold"
t0=$SECONDS
round || fail "背景跑 rc：$(cat "$FX/out")"
[ $((SECONDS - t0)) -lt 5 ] || fail "一輪要在 5 秒內結束，花了 $((SECONDS - t0)) 秒"
grep -q '代跑 demo/a g1' "$LOG" || fail "log 要有代跑 demo/a g1：$(cat "$LOG")"
wait_for "$FX/pnpm.calls" . || fail "fake pnpm 沒被叫"
assert_eq "$(cut -d'|' -f1 "$FX/pnpm.calls")" "$WT" "fake pnpm 的 cwd 是卡的 worktree"

# ========== 正在跑的不重起（反例）==========
round || fail "第二輪 rc：$(cat "$FX/out")"
! grep -q 'ok   代跑 demo/a g1' "$LOG" || fail "還在跑的不能重起：$(cat "$LOG")"
assert_eq "$(calls)" 1 "fake pnpm 只被叫過一次"
rm -f "$FX/pnpm-hold"
wait_for "$A/gates.md" '^status: answered' || fail "放行後要作答：$(cat "$LOG")"
assert_eq "$(calls)" 1 "放行後 fake pnpm 仍只被叫過一次"

# many_gates <張數>：卡 a 到 f 的前 <張數> 張各一題可代跑的 g1，各有自己的 worktree
many_gates() {
  local s json="" disp="" i=0
  wait_unlocked
  rm -rf "$FX/pnpm.calls" "$FX/pnpm-hold" "$FX/pnpm.overlap" "$FX/pnpm.running"; printf '0' > "$FX/pnpm-rc"; : > "$FX/pnpm-out"
  for s in a b c d e f; do
    i=$((i + 1)); [ "$i" -le "$1" ] || break
    mkcard "$s"; mkdir -p "$FX/wt-$s"
    printf '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑測試\n建議: pnpm vitest run %s.test.ts\n' "$s" > "$R/openspec/changes/$s/gates.md"
    json="$json${json:+,}{\"slug\":\"$s\",\"section\":\"等待中\",\"dispatch\":$D,\"agent_status\":\"idle\"}"
    disp="$disp${disp:+,}\"demo/$s\":{\"mode\":\"autopilot\",\"agent\":\"claude\",\"pane\":\"w1:p$i\",\"drive_pid\":null,\"worktree\":\"$(cd "$FX/wt-$s" && pwd -P)\"}"
  done
  cards "[$json]"; printf '{%s}' "$disp" > "$DISP"
}
answered_n() { cat "$R"/openspec/changes/[a-f]/gates.md 2>/dev/null | grep -c '^status: answered'; }
drop_cards() { rm -rf "$R/openspec/changes/b" "$R/openspec/changes/c" "$R/openspec/changes/d" "$R/openspec/changes/e" "$R/openspec/changes/f"; }

# ========== 全機器同時一個代跑子程序，同一輪的題排在它後面（Scenario Outline，正例＋反例）==========
# 可代跑|起了|排在後面|留到下一輪
while IFS='|' read -r n want queued left; do
  many_gates "$n"; : > "$FX/pnpm-hold"
  round || fail "[$n 題] rc：$(cat "$FX/out")"
  assert_eq "$(grep -c 'ok   代跑 ' "$LOG")" "$want" "[$n 題] 這輪起的代跑子程序數：$(cat "$LOG")"
  assert_eq "$(grep -c 'ok   代跑排隊 ' "$LOG")" "$queued" "[$n 題] 排在同一支後面的題數：$(cat "$LOG")"
  assert_eq "$(grep -c '還有代跑在跑' "$LOG")" "$left" "[$n 題] 留到下一輪的題數：$(cat "$LOG")"
  [ "$want" = 0 ] || wait_for "$FX/pnpm.calls" . || fail "[$n 題] fake pnpm 沒被叫：$(cat "$LOG")"
  sleep 0.5
  assert_eq "$(calls)" "$want" "[$n 題] fake pnpm 同時只跑一支"
  rm -f "$FX/pnpm-hold"
  n_ans=0
  until [ "$(answered_n)" -ge "$n" ] || [ "$n_ans" -ge 200 ]; do sleep 0.1; n_ans=$((n_ans + 1)); done
  # 0 題時卡 a 的 gates.md 是上一段留下的，不算
  [ "$n" = 0 ] || assert_eq "$(answered_n)" "$n" "[$n 題] 不再跑一輪也全部作答：$(cat "$LOG")"
  [ ! -f "$FX/pnpm.overlap" ] || fail "[$n 題] 不能有兩支同時跑"
  wait_unlocked
  drop_cards
done <<'ROWS'
1|1|0|0
3|1|2|0
0|0|0|0
2|1|1|0
ROWS

# ========== 6 題同一輪連跑完，不跨輪（使用者裁示 D2，正例）==========
many_gates 6
round || fail "[6 題] rc：$(cat "$FX/out")"
n=0; until [ "$(answered_n)" -ge 6 ] || [ "$n" -ge 300 ]; do sleep 0.1; n=$((n + 1)); done
assert_eq "$(answered_n)" 6 "[6 題] 一輪內 6 題都作答：$(cat "$LOG")"
assert_eq "$(calls)" 6 "[6 題] fake pnpm 叫 6 次"
[ ! -f "$FX/pnpm.overlap" ] || fail "[6 題] 一次只跑一支"
wait_unlocked
drop_cards

# ========== 跨 repo 也只有一個代跑槽（R3.2，反例）：上一輪起的代跑還在跑，另一個 repo 的題不起；每個 repo 一個槽時這裡會起第二支 ==========
many_gates 1
: > "$FX/pnpm-hold"
round || fail "[跨 repo] 第一輪 rc：$(cat "$FX/out")"
wait_for "$FX/pnpm.calls" . || fail "[跨 repo] fake pnpm 沒被叫：$(cat "$LOG")"
R2="$(mk_repo other)"; X="$R2/openspec/changes/x"; mkdir -p "$X" "$FX/wt-x"; printf -- '- [ ] 1.1 x\n' > "$X/tasks.md"
printf '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑測試\n建議: pnpm vitest run x.test.ts\n' > "$X/gates.md"
"$(cat "$OPSX_STATE_DIR/python")" -I - "$OPSX_TEST_COLLECT_JSON" "$DISP" "$R2" "$(cd "$FX/wt-x" && pwd -P)" <<'PY'
import json, sys
path, disp, other, wt = sys.argv[1:5]
data = json.load(open(path))
data["repo_paths"]["other"] = other
data["cards"].append(dict(data["cards"][0], repo="other", slug="x", path=other + "/openspec/changes/x"))
json.dump(data, open(path, "w"), ensure_ascii=False)
d = json.load(open(disp))
d["other/x"] = dict(d["demo/a"], pane="w2:p1", worktree=wt)
json.dump(d, open(disp, "w"))
PY
round || fail "[跨 repo] 第二輪 rc：$(cat "$FX/out")"
assert_eq "$(grep -c 'ok   代跑' "$LOG")" 0 "[跨 repo] 上一輪的代跑還在跑，另一個 repo 的題不起也不排：$(cat "$LOG")"
assert_eq "$(grep -c '還有代跑在跑' "$LOG")" 2 "[跨 repo] 兩個 repo 的題都等槽放掉：$(cat "$LOG")"
sleep 0.5
assert_eq "$(calls)" 1 "[跨 repo] fake pnpm 同時只跑一支"
rm -f "$FX/pnpm-hold"
wait_for "$A/gates.md" '^status: answered' || fail "[跨 repo] 放行後要作答：$(cat "$LOG")"
wait_unlocked
rm -rf "$R2"
printf '{"demo/a":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"worktree":"%s"}}' "$WT" > "$DISP"

# ========== 綠與紅都照實作答（Scenario Outline，正例）==========
# exit|輸出（/ 分行）|答案片段
while IFS='|' read -r rc out want; do
  run_gate "pnpm vitest run a.test.ts"
  printf '%s' "$rc" > "$FX/pnpm-rc"
  printf '%s\n' "${out// \/ /$'\n'}" > "$FX/pnpm-out"
  round || fail "[exit $rc] rc：$(cat "$FX/out")"
  wait_for "$A/gates.md" '^status: answered' || fail "[exit $rc] 要作答：$(cat "$LOG")"
  case "$(answer_of)" in "協調者代跑：pnpm vitest run a.test.ts → "*"$want"*) ;; *) fail "[exit $rc] 答案要含 ${want}：$(answer_of)" ;; esac
done <<'ROWS'
0|Test Files  1 passed (1) / Tests  3 passed (3)|exit 0；Test Files  1 passed (1)；Tests  3 passed (3)
1|Test Files  1 failed (1) / Tests  1 failed (3) / FAIL a.test.ts > 匯出 > 空集合|exit 1；Test Files  1 failed (1)；Tests  1 failed (3)；紅例：匯出 > 空集合
127|pnpm: command not found|exit 127；輸出尾段：pnpm: command not found
ROWS

# ========== 代跑 vitest 把完整輸出與指令交給 opsx answer 寫每檔紀錄（Scenario Outline，正例）==========
# answer_call：最後一次 opsx answer 的整行（fake opsx 記下參數後交給真的 opsx）
answer_call() { grep '^opsx answer a --gate g1 ' "$OPSX_FAKE_LOG" | tail -n 1; }
# 寫紀錄之外的段落 fake git 照舊不走真 git（worktree list 是空的）
assert_eq "$(git -C "$R" worktree list)" "" "寫紀錄那段之外 worktree list 不走真 git"
export OPSX_TEST_REAL_GIT="$REAL_GIT" OPSX_TEST_REAL_GIT_UNDER="$WT"
# 指令,exit,每檔行,要不要 --failed,a.test.ts 的判定
while IFS=',' read -r cmd rc line failed want; do
  run_gate "$cmd"; opened; : > "$OPSX_FAKE_LOG"
  printf '%s' "$rc" > "$FX/pnpm-rc"
  printf ' %s\n\n Test Files  1 passed (1)\n      Tests  3 passed (3)\n' "$line" > "$FX/pnpm-out"
  n="$(records)"
  round || fail "[$cmd exit $rc] rc：$(cat "$FX/out")"
  wait_for "$A/gates.md" '^status: answered' || fail "[$cmd exit $rc] 要作答：$(cat "$LOG")"
  wait_unlocked
  call="$(answer_call)"
  case "$call" in *" --cmd $cmd --output-file - "*) ;; *) fail "[$cmd exit $rc] 作答要帶 --cmd 與 --output-file -：$call" ;; esac
  case "$call" in *" --run-dir $WT "*) ;; *) fail "[$cmd exit $rc] 作答要帶跑測試的 worktree：$call" ;; esac
  case "$call" in *" --failed "*) got=yes ;; *) got=no ;; esac
  assert_eq "$got" "$failed" "[$cmd exit $rc] --failed"
  case "$call" in *" -- 協調者代跑：$cmd → exit $rc"*) ;; *) fail "[$cmd exit $rc] 答案文字還是一行摘要：$call" ;; esac
  # 輸出經 stdin 交給 answer，哪裡都不留輸出檔
  ! ls "$OPSX_STATE_DIR"/mechrun/*.out >/dev/null 2>&1 || fail "[$cmd exit $rc] state/mechrun 底下不能有輸出檔"
  ! ls "$OPSX_STATE_DIR-protected"/mechrun/*.out >/dev/null 2>&1 || fail "[$cmd exit $rc] 受保護目錄的 mechrun 底下不能有輸出檔"
  assert_eq "$(records)" "$((n + 1))" "[$cmd exit $rc] 卡 a 的紀錄要多一筆：$(cat "$LOG")"
  assert_eq "$(verdict_of)" "$want" "[$cmd exit $rc] a.test.ts 的判定"
  assert_not_grep '代跑完答不進去' "$LOG"
done <<'ROWS'
pnpm vitest run a.test.ts,0,✓ a.test.ts (3 tests),no,green
pnpm exec vitest run a.test.ts,0,✓ a.test.ts (3 tests),no,green
pnpm vitest run a.test.ts,1,× a.test.ts (3 tests | 1 failed),yes,red
ROWS

# 逾時：每檔行印了、總數行還沒印就被殺，整次算失敗，a.test.ts 判紅（蓋掉上面同內容的綠紀錄之前先寫一筆綠的）
run_gate "pnpm vitest run a.test.ts"; opened
printf ' ✓ a.test.ts (3 tests)\n\n Test Files  1 passed (1)\n      Tests  3 passed (3)\n' > "$FX/pnpm-out"
round || fail "逾時前的綠 rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "逾時前的綠要作答：$(cat "$LOG")"
wait_unlocked
assert_eq "$(verdict_of)" green "逾時前先有一筆綠紀錄"
export OPSX_MECHRUN_TIMEOUT=2
run_gate "pnpm vitest run a.test.ts"; opened
printf ' ✓ a.test.ts (3 tests)\n' > "$FX/pnpm-pre"; : > "$FX/pnpm-hold"
n="$(records)"
round || fail "逾時 rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "逾時要作答：$(cat "$LOG")"
wait_unlocked
assert_eq "$(records)" "$((n + 1))" "逾時也要寫一筆紀錄：$(cat "$LOG")"
assert_eq "$(verdict_of)" red "逾時算整次失敗，印出的綠行也不算"
rm -f "$FX/pnpm-hold" "$FX/pnpm-pre"
unset OPSX_MECHRUN_TIMEOUT

# ========== 開 gate 之後內容變了：答案照寫，不寫紀錄，不記號、不通知（反例）==========
run_gate "pnpm vitest run a.test.ts"; opened; : > "$OPSX_FAKE_LOG"
printf ' ✓ a.test.ts (3 tests)\n\n Test Files  1 passed (1)\n      Tests  3 passed (3)\n' > "$FX/pnpm-out"
printf 'test("a2", () => {})\n' >> "$WT/a.test.ts"
n="$(records)"
round || fail "內容變了 rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "內容變了也要作答：$(cat "$LOG")"
wait_unlocked
assert_eq "$(records)" "$n" "內容變了不寫紀錄"
assert_not_grep '代跑完答不進去' "$LOG"
! ls "$OPSX_STATE_DIR"/mechrun/*.failed >/dev/null 2>&1 || fail "內容變了不能記號"
assert_eq "$(count '^notification show .*g1')" 0 "內容變了不通知：$(cat "$OPSX_FAKE_LOG")"
"$REAL_GIT" -C "$WT" checkout -q -- a.test.ts

# ========== 測試印到 stderr 的假檔行不進紀錄，紅例照樣從 stderr 讀（Scenario Outline，正例＋反例）==========
# exit,每檔行,stderr 另印（/ 分行）,a.test.ts 的判定,紅例
while IFS=',' read -r rc line extra want red; do
  run_gate "pnpm vitest run a.test.ts"; opened; : > "$OPSX_FAKE_LOG"
  printf '%s' "$rc" > "$FX/pnpm-rc"
  if [ "$rc" = 0 ]; then tf='1 passed (1)'; t='3 passed (3)'; else tf='1 failed (1)'; t='1 failed | 2 passed (3)'; fi
  printf ' %s\n\n Test Files  %s\n      Tests  %s\n' "$line" "$tf" "$t" > "$FX/pnpm-out"
  printf ' ✓ fake.test.ts (9 tests)\n%s' "${extra:+${extra// \/ /$'\n'}$'\n'}" > "$FX/pnpm-err"
  n="$(records)"
  round || fail "[stderr exit $rc] rc：$(cat "$FX/out")"
  wait_for "$A/gates.md" '^status: answered' || fail "[stderr exit $rc] 要作答：$(cat "$LOG")"
  wait_unlocked
  assert_eq "$(records)" "$((n + 1))" "[stderr exit $rc] 卡 a 的紀錄要多一筆：$(cat "$LOG") $(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(verdict_of)" "$want" "[stderr exit $rc] a.test.ts 的判定"
  assert_eq "$(tail -n 1 "$J" | jq -r '.files["fake.test.ts"] == null')" true "[stderr exit $rc] 紀錄裡不能有 fake.test.ts"
  case "$red" in
    -) case "$(answer_of)" in *紅例：*) fail "[stderr exit $rc] 綠的答案不能有紅例：$(answer_of)" ;; esac ;;
    *) case "$(answer_of)" in *"紅例：$red"*) ;; *) fail "[stderr exit $rc] 答案要有紅例：${red}：$(answer_of)" ;; esac ;;
  esac
done <<'ROWS'
0,✓ a.test.ts (3 tests),,green,-
1,× a.test.ts (3 tests | 1 failed),FAIL  a.test.ts > bad,red,bad
ROWS

# ========== stdout 是空的：照樣作答，不帶紀錄選項，不寫紀錄（反例）==========
# stdout 的內容（printf 格式）：0 byte，或只有換行與空白（answer 讀 stdin 會去掉結尾換行，跟 0 byte 一樣算空）
while IFS='|' read -r what fmt; do
  run_gate "pnpm vitest run a.test.ts"; opened; : > "$OPSX_FAKE_LOG"
  printf '127' > "$FX/pnpm-rc"
  printf "$fmt" > "$FX/pnpm-out"
  printf 'command not found\n' > "$FX/pnpm-err"
  n="$(records)"
  round || fail "[stdout $what] rc：$(cat "$FX/out")"
  wait_for "$A/gates.md" '^status: answered' || fail "[stdout $what] 也要作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
  wait_unlocked
  case "$(answer_of)" in *"exit 127"*"輸出尾段："*) ;; *) fail "[stdout $what] 答案要有 exit 127 與輸出尾段：$(answer_of)" ;; esac
  case "$(answer_call)" in *--output-file*|*--cmd*) fail "[stdout $what] 不帶 --cmd、--output-file：$(answer_call)" ;; esac
  assert_eq "$(records)" "$n" "[stdout $what] 不寫紀錄"
  assert_not_grep '代跑完答不進去' "$LOG"
done <<'ROWS'
空的|
只有換行|\n
只有空白與換行|  \n\n
ROWS

# ========== 型別檢查代跑不帶輸出檔，不寫紀錄（反例）==========
run_gate "pnpm exec tsc --noEmit"; opened; : > "$OPSX_FAKE_LOG"
n="$(records)"
round || fail "tsc rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "tsc 要作答：$(cat "$LOG")"
wait_unlocked
call="$(answer_call)"
case "$call" in *--output-file*|*--cmd*|*--failed*|*--run-dir*) fail "型別檢查不帶 --cmd、--output-file、--failed、--run-dir：$call" ;; esac
assert_eq "$(records)" "$n" "型別檢查不寫紀錄"
unset OPSX_TEST_REAL_GIT OPSX_TEST_REAL_GIT_UNDER

# ========== 有 skip 或 todo 的答案加註不算通過（Scenario Outline，正例＋反例）==========
# exit@輸出（/ 分行）@加註（答案的結尾，或「不含」）：輸出裡有 |，欄位用 @ 分
while IFS='@' read -r rc out want; do
  run_gate "pnpm vitest run a.test.ts"
  printf '%s' "$rc" > "$FX/pnpm-rc"
  printf '%s\n' "${out// \/ /$'\n'}" > "$FX/pnpm-out"
  round || fail "[$out] rc：$(cat "$FX/out")"
  wait_for "$A/gates.md" '^status: answered' || fail "[$out] 要作答：$(cat "$LOG")"
  if [ "$want" = 不含 ]; then
    case "$(answer_of)" in *這次不算通過*) fail "[$out] 沒有 skip 或 todo 不能加註：$(answer_of)" ;; esac
  else
    case "$(answer_of)" in *"$want") ;; *) fail "[$out] 答案要以「${want}」結尾：$(answer_of)" ;; esac
    case "$(answer_of)" in *env*) fail "[$out] 加註不寫沒驗證過的原因：$(answer_of)" ;; esac
  fi
done <<'ROWS'
0@Test Files  1 skipped (1) / Tests  4 skipped (4)@；有 4 個案例 skip，代跑沒驗到它們，這次不算通過
0@Test Files  1 passed (1) / Tests  3 passed (3)@不含
0@Test Files  1 skipped (1) / Tests  3 todo (3)@；有 3 個案例 todo，代跑沒驗到它們，這次不算通過
0@Test Files  2 passed (2) / Tests  3 passed | 1 skipped (4)@；有 1 個案例 skip，代跑沒驗到它們，這次不算通過
1@Test Files  1 failed (1) / Tests  1 failed | 2 skipped (3)@；有 2 個案例 skip，代跑沒驗到它們，這次不算通過
0@Test Files  1 passed (1) / Tests  2 passed | 1 todo (3)@；有 1 個案例 todo，代跑沒驗到它們，這次不算通過
0@Test Files  1 passed (1) / Tests  1 passed | 2 skipped | 3 todo (6)@；有 2 個案例 skip、3 個案例 todo，代跑沒驗到它們，這次不算通過
1@Test Files  1 failed (1) / Tests  1 failed | 1 todo (2)@；有 1 個案例 todo，代跑沒驗到它們，這次不算通過
1@Test Files  1 failed (1) / Tests  1 failed (1)@不含
0@Found 0 errors@不含
ROWS

# ========== 跑的期間被答掉不覆寫（反例）==========
run_gate "pnpm vitest run a.test.ts"
: > "$FX/pnpm-hold"
round || fail "被答掉 rc：$(cat "$FX/out")"
wait_for "$FX/pnpm.calls" . || fail "fake pnpm 沒被叫"
bash "$OPSX_ROOT/bin/opsx" answer a --gate g1 --repo "$R" -- 使用者自己答 > "$FX/user-answer" 2>&1 || fail "使用者作答失敗：$(cat "$FX/user-answer")"
rm -f "$FX/pnpm-hold"
wait_for "$LOG" 'g1.*已答，不覆寫' || fail "log 要記已答，不覆寫：$(cat "$LOG")"
assert_eq "$(answer_of)" "使用者自己答" "g1 的答案還是使用者的"

# ========== 代跑卡住：逾時殺掉整組 process、照實作答（反例）==========
export OPSX_MECHRUN_TIMEOUT=2
run_gate "pnpm vitest run a.test.ts"
: > "$FX/pnpm-hold"
round || fail "逾時 rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "逾時要作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
case "$(answer_of)" in "協調者代跑：pnpm vitest run a.test.ts → 逾時 2 秒"*) ;; *) fail "逾時的答案要寫逾時幾秒：$(answer_of)" ;; esac
# 被殺前 stdout 什麼都沒印，沒有可記的檔，不帶紀錄選項；有印出每檔行的逾時帶 --failed、判紅，見上面「逾時：每檔行印了」
case "$(answer_call)" in *--output-file*|*--failed*) fail "逾時且 stdout 是空的不帶紀錄選項：$(answer_call)" ;; esac
rm -f "$FX/pnpm.ended" "$FX/pnpm-hold"
sleep 1
[ ! -f "$FX/pnpm.ended" ] || fail "逾時要殺掉 pnpm，放行後它不該還在跑完"

# ========== 排 vitest 鎖的時間不算進逾時（design D31）：別人占鎖 3 秒、逾時 2 秒，放鎖後照常跑完 ==========
run_gate "pnpm vitest run a.test.ts"
rm -f "$FX/lock-held"
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT, 0o644); fcntl.flock(fd, fcntl.LOCK_EX); open(sys.argv[2], "w").close(); time.sleep(3)' \
  "$OPSX_STATE_DIR/vitest.lock" "$FX/lock-held" &
holder=$!
n=0; until [ -e "$FX/lock-held" ] || [ "$n" -ge 50 ]; do sleep 0.1; n=$((n + 1)); done
round || fail "排鎖 rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "排鎖後要作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
wait "$holder"
case "$(answer_of)" in "協調者代跑：pnpm vitest run a.test.ts → exit 0"*) ;; *) fail "排鎖的時間不算逾時，要照常跑完：$(answer_of)" ;; esac
unset OPSX_MECHRUN_TIMEOUT

# ========== 只剩 coordinate 自己代跑的題不算整條線停了（design D34、D6）==========
rm -f "$MEMO"
run_gate "pnpm vitest run a.test.ts"
: > "$FX/pnpm-hold"
round || fail "代跑中停線 rc：$(cat "$FX/out")"
grep -q 'ok   代跑 demo/a g1' "$LOG" || fail "g1 要代跑：$(cat "$LOG")"
assert_not_grep '^notification show 整條線停了' "$OPSX_FAKE_LOG"
rm -f "$FX/pnpm-hold"
wait_for "$A/gates.md" '^status: answered' || fail "放行後要作答：$(cat "$LOG")"

# ========== 代跑完答不進去：通知一次，同一條指令不再代跑（反例）==========
export OPSX_TEST_REAL="vitest-queue" OPSX_TEST_FAIL_answer="gates.md 寫不進去"
run_gate "pnpm vitest run a.test.ts"
round || fail "答不進去 rc：$(cat "$FX/out")"
wait_for "$LOG" '代跑完答不進去' || fail "log 要記答不進去：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
wait_for "$OPSX_FAKE_LOG" '^notification show .*g1.*答不進去' || fail "答不進去要通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show .*g1')" 1 "答不進去只通知一次：$(cat "$OPSX_FAKE_LOG")"
# 下一輪不重跑，照一般代跑題經頻道交協調者（design D21）
export OPSX_TEST_COORDINATOR_UP=1
fake_channel "$OPSX_STATE_DIR/coordinator-channel.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
rm -f "$MEMO"
round || fail "答不進去第二輪 rc：$(cat "$FX/out")"
grep -q 'demo/a gate g1 是白名單指令但上次跑完答不進去，不代跑，交協調者' "$LOG" || fail "第二輪要說不重跑、交協調者：$(cat "$LOG")"
assert_not_grep '是白名單指令，coordinate 代跑' "$LOG"
grep -q '^channel t1 \[demo/a\] gate g1 ' "$OPSX_FAKE_LOG" || fail "答不進去的題要經頻道送協調者：$(cat "$OPSX_FAKE_LOG")"
sleep 1
assert_eq "$(calls)" 1 "答不進去後不再叫 pnpm"
assert_eq "$(count '^notification show .*g1')" 0 "第二輪不再發桌面通知：$(cat "$OPSX_FAKE_LOG")"
unset OPSX_TEST_COORDINATOR_UP
rm -f "$OPSX_STATE_DIR/coordinator-channel.json" "$MEMO"
# 建議換了一條指令就照常代跑
run_gate "pnpm vitest run b.test.ts"
round || fail "換指令 rc：$(cat "$FX/out")"
grep -q 'ok   代跑 demo/a g1' "$LOG" || fail "換了指令要照常代跑：$(cat "$LOG")"
wait_for "$LOG" '代跑完答不進去' || fail "換指令後的子程序要跑完：$(cat "$LOG")"
export OPSX_TEST_REAL="answer vitest-queue"; unset OPSX_TEST_FAIL_answer
rm -f "$OPSX_STATE_DIR"/mechrun/*.failed

# ========== opsx answer 卡住：逾時後放掉代跑槽，下一輪重跑（R3.1、D11，反例）==========
# 全機器一個槽，卡住的 opsx answer 不能擋住整台機器的代跑；逾時是 gates.md 鎖被占著的暫時狀況，不寫失敗記號、不通知
mkdir -p "$FX/hangbin"
cat > "$FX/hangbin/opsx" <<EOF
#!/usr/bin/env bash
[ "\$1" = answer ] && sleep 60
exec "$(command -v opsx)" "\$@"
EOF
chmod +x "$FX/hangbin/opsx"
saved_path="$PATH"; export PATH="$FX/hangbin:$PATH" OPSX_MECHRUN_ANSWER_TIMEOUT=2
run_gate "pnpm vitest run a.test.ts"
round || fail "answer 卡住 rc：$(cat "$FX/out")"
wait_for "$LOG" 'g1 作答逾時' || fail "opsx answer 卡住要逾時、記 log：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
wait_unlocked
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import fcntl, sys
fcntl.flock(open(sys.argv[1], "a"), fcntl.LOCK_EX | fcntl.LOCK_NB)' "$OPSX_STATE_DIR/mechrun/slot.lock" || fail "逾時後代跑槽要放掉"
assert_eq "$(find "$OPSX_STATE_DIR/mechrun" -name '*.failed' | grep -c .)" 0 "作答逾時不寫失敗記號"
assert_eq "$(count '^notification show .*g1')" 0 "作答逾時不通知：$(cat "$OPSX_FAKE_LOG")"
grep -q '^status: open' "$A/gates.md" || fail "作答逾時 gate 還是 open：$(cat "$A/gates.md")"
# 下一輪 opsx answer 正常了：照常代跑並作答
export PATH="$saved_path"; unset OPSX_MECHRUN_ANSWER_TIMEOUT
round || fail "逾時後下一輪 rc：$(cat "$FX/out")"
grep -q 'ok   代跑 demo/a g1' "$LOG" || fail "逾時後下一輪要重跑：$(cat "$LOG")"
wait_for "$A/gates.md" '^status: answered' || fail "重跑後要作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
rm -f "$OPSX_STATE_DIR"/mechrun/*.failed

# ========== gates.md 鎖被占：opsx answer 比 ANSWER_TIMEOUT 先放棄，仍算暫時的，下一輪重跑（D11，反例）==========
run_gate "pnpm vitest run a.test.ts"
export OPSX_GATES_LOCK_SECONDS=1
hold_gates_lock "$A/gates.md" 30
round || fail "鎖被占 rc：$(cat "$FX/out")"
wait_for "$LOG" 'g1 作答時 gates.md 的鎖被占著' || fail "鎖被占要記 log、下一輪重跑：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
wait_unlocked
assert_eq "$(find "$OPSX_STATE_DIR/mechrun" -name '*.failed' | grep -c .)" 0 "鎖被占不寫失敗記號"
assert_eq "$(count '^notification show .*g1')" 0 "鎖被占不通知：$(cat "$OPSX_FAKE_LOG")"
grep -q '^status: open' "$A/gates.md" || fail "鎖被占 gate 還是 open：$(cat "$A/gates.md")"
release_gates_lock
unset OPSX_GATES_LOCK_SECONDS
round || fail "鎖放掉後下一輪 rc：$(cat "$FX/out")"
grep -q 'ok   代跑 demo/a g1' "$LOG" || fail "鎖放掉後下一輪要重跑：$(cat "$LOG")"
wait_for "$A/gates.md" '^status: answered' || fail "鎖放掉後要作答：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/mechrun.out")"
rm -f "$OPSX_STATE_DIR"/mechrun/*.failed

# ========== 頻道死掉一輪內答完（正例）／改回桌面通知要紅（反例）==========
export OPSX_TEST_COORDINATOR_UP=1
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import json, socket, sys
s = socket.socket(); s.bind(("127.0.0.1", 0)); json.dump({"port": s.getsockname()[1], "token": "t1"}, open(sys.argv[1], "w"))' "$OPSX_STATE_DIR/coordinator-channel.json"
run_gate "pnpm vitest run a.test.ts"
round || fail "頻道死掉 rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "頻道死掉也要一輪內答完：$(cat "$LOG")"
! grep -q 'agent prompt opsx-coordinator' "$OPSX_FAKE_LOG" || fail "不對協調者 pane 送輸入：$(cat "$OPSX_FAKE_LOG")"
! grep -q '^notification show .*gate g1' "$OPSX_FAKE_LOG" || fail "白名單 gate 不發桌面通知：$(cat "$OPSX_FAKE_LOG")"

# ========== 斷線件數不算 coordinate 自己會跑的白名單代跑題（design D25，反例）==========
# 協調者不在、頻道死掉、只有一題白名單代跑題：重開協調者也不處理它，不探測、不記斷線
unset OPSX_TEST_COORDINATOR_UP; rm -f "$MEMO"
run_gate "pnpm vitest run a.test.ts"; : > "$FX/pnpm-hold"
round || fail "只有白名單題 rc：$(cat "$FX/out")"
! grep -q '^notification show 協調者斷線' "$OPSX_FAKE_LOG" || fail "只有白名單代跑題不能報斷線：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("_unreachable"))' "$MEMO")" "None" "只有白名單代跑題不記斷線"
# 再加一題不在白名單的代跑題：斷線通知只算那一件
printf '\n## g2\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑一下\n建議: make check\n' >> "$A/gates.md"
round || fail "白名單加非白名單 rc：$(cat "$FX/out")"
grep -q '^notification show 協調者斷線，有 1 件在等 ' "$OPSX_FAKE_LOG" || fail "斷線件數只算非白名單那件：$(cat "$OPSX_FAKE_LOG")"
rm -f "$FX/pnpm-hold"
wait_for "$A/gates.md" '^status: answered' || fail "放行後白名單題要作答：$(cat "$LOG")"

# ========== 子 change 的白名單代跑題：coordinate 代跑，不再送事件給協調者（design D28，反例）==========
# 上一段只等到 answered，代跑子程序作答後還握著槽到退出；段首另起一個行程占槽，讓這個空檔每次都出現。
# 占 3 秒：段首到 round 拿槽之間的準備（fake_channel、jq、起 coordinate）就要 1 秒多，占 1 秒碰不到 round
# 先等上一段的代跑放掉再起占槽行程：占槽用非阻塞鎖，拿不到就退出，不會跟 wait_unlocked 搶同一個放鎖的瞬間
wait_unlocked
rm -f "$FX/slot-held"
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT, 0o644); fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB); open(sys.argv[2], "w").close(); time.sleep(3)' \
  "$OPSX_STATE_DIR/mechrun/slot.lock" "$FX/slot-held" &
holder=$!
n=0; until [ -e "$FX/slot-held" ] || [ "$n" -ge 50 ]; do sleep 0.1; n=$((n + 1)); done
[ -e "$FX/slot-held" ] || fail "段首要先占住代跑槽"
wait_unlocked
export OPSX_TEST_COORDINATOR_UP=1; rm -f "$MEMO"
fake_channel "$OPSX_STATE_DIR/coordinator-channel.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
printf '## g1\ntype: decision\nstatus: answered\nanswer: A\n' > "$A/gates.md"
mkdir -p "$A/subs/s1"
printf '## g7\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑測試\n建議: pnpm vitest run a.test.ts\n' > "$A/subs/s1/gates.md"
SW='{"type":"等待決定","gate_id":"g7","question":"跑測試","recommended":"pnpm vitest run a.test.ts","options":[],"items":[],"needs":"run","by":"coordinator","waits_on":null,"action":null,"mode":null}'
cards '[{"slug":"a","section":"進行中","dispatch":'"$D"',"agent_status":"working"}]'
jq --argjson w "$SW" '.sessions = [{"repo":"demo","feature":"f","mains":[{"slug":"a","subs":[{"slug":"s1","waiting":$w}]}]}]' "$OPSX_TEST_COLLECT_JSON" > "$FX/sub-collect.json"
mv "$FX/sub-collect.json" "$OPSX_TEST_COLLECT_JSON"
rm -f "$FX/pnpm.calls"; : > "$FX/pnpm-hold"
round || fail "子 change 白名單 rc：$(cat "$FX/out")"
grep -q 'ok   代跑 demo/a/s1 g7' "$LOG" || fail "子 change 的白名單題要代跑：$(cat "$LOG")"
assert_not_grep '代跑 demo/a/s1 g7：還有代跑在跑' "$LOG"
! grep -q '^channel .*g7' "$OPSX_FAKE_LOG" || fail "coordinate 自己代跑的子 change 題不送協調者：$(cat "$OPSX_FAKE_LOG")"
rm -f "$FX/pnpm-hold"
wait_for "$A/subs/s1/gates.md" '^status: answered' || fail "子 change 的白名單題要作答：$(cat "$LOG")"
wait "$holder" || fail "占槽行程要正常結束"
rm -r "$A/subs"
unset OPSX_TEST_COORDINATOR_UP

! grep -q Traceback "$OPSX_STATE_DIR/mechrun.out" || fail "子程序不該丟例外：$(cat "$OPSX_STATE_DIR/mechrun.out")"

echo "coordinate-mechanical-run ok"
