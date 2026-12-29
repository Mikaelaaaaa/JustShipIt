#!/usr/bin/env bash
# opsx answer 回 needs: run gate 時，把貼回的測試輸出寫成 source answer 的紀錄。specs/answer-test-output/spec.md。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
F="$OPSX_ROOT/tests/fixtures/test-run-record"
PY="$(cat "$OPSX_STATE_DIR/python")"

R="$(mk_repo demo)"
printf 'openspec/\n' >> "$R/.git/info/exclude"
# 紀錄裡的檔要存在才寫得進去：fixture 輸出提到的檔都要真的在
V="packages/db/src/queries/__tests__"
mkdir -p "$R/tests" "$R/$V"
printf 'def test_a():\n    pass\n' > "$R/tests/test_a.py"
printf 'def test_ok():\n    pass\n' > "$R/tests/test_ok.py"
printf 'test("a", () => {})\n' > "$R/a.test.ts"
printf 'test("b", () => {})\n' > "$R/b.test.ts"
printf 'test("r", () => {})\n' > "$R/$V/record-visibility.integration.test.ts"
git -C "$R" add tests a.test.ts b.test.ts packages
git -C "$R" commit -qm tests
mk_change "$R" demo-card
C="$R/openspec/changes/demo-card"
J="$OPSX_STATE_DIR-protected/test-runs/demo/demo-card.jsonl"
mkdir -p "$OPSX_STATE_DIR"
printf '{"demo/demo-card":{"mode":"autopilot","pane":"p4","agent":"claude","grants":[],"worktree":"%s"}}' "$R" > "$OPSX_STATE_DIR/dispatch.json"
cd "$R"

gates() { # [建議]：貼回的輸出照建議裡的指令解析，預設是 a.test.ts 的 vitest
  printf '## ring3-run\ntype: decision\nstatus: open\nneeds: run\n問題: 跑 ring3\n建議: %s\n\n' "${1:-pnpm vitest run --project ring3 a.test.ts}" > "$C/gates.md"
  cat >> "$C/gates.md" <<'EOF'
## pick
type: decision
status: open
問題: 選一個
選項: A (Recommended) | B
建議: A
EOF
}
# 開 gate：agent 用 Write 寫完，PostToolUse hook 補 opened_at 並記下當時的指紋
clock=10
opened() { # [gates.md]：每次往後一秒，重開同名的 gate 才分得開
  clock=$((clock + 1))
  printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "${1:-$C/gates.md}" \
    | CLAUDE_PLUGIN_ROOT="$OPSX_ROOT" OPSX_NOW="2026-12-16T12:00:${clock}+08:00" bash "$OPSX_ROOT/hooks/gate-timestamp.sh" >/dev/null
}
lines() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }
counts() { jq -r "$1"' | "\(.passed) \(.skipped) \(.failed)"'; }
FP="$("$PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" fingerprint "$R")"

# ---------- 貼回的輸出寫成紀錄（每列）----------
while IFS='|' read -r fx want suggestion; do
  gates "$suggestion"; opened
  n="$(lines "$J")"
  opsx answer demo-card --gate ring3-run -- "$(printf '$ %s\n' "$suggestion"; cat "$F/$fx")" >/dev/null || fail "answer 退出非 0：$fx"
  assert_eq "$(lines "$J")" "$((n + 1))" "要多一筆紀錄：$fx"
  rec="$(tail -n 1 "$J")"
  assert_eq "$(printf '%s' "$rec" | jq -r .source)" answer "source：$fx"
  assert_eq "$(printf '%s' "$rec" | counts .totals)" "$want" "totals：$fx"
  assert_eq "$(printf '%s' "$rec" | jq -r .fingerprint)" "$FP" "指紋取卡 worktree 當下：$fx"
  assert_grep '^status: answered' "$C/gates.md"
done <<'EOF'
vitest-pass.txt|3 0 0|pnpm vitest run --project ring3 a.test.ts
vitest-skipped.txt|0 5 0|pnpm vitest run --project ring3 record-visibility.integration.test.ts
pytest-default.txt|4 1 0|pytest tests/test_a.py
EOF

# 紀錄寫進去之後 verdict 讀得到
opsx test-record verdict demo-card --repo "$R" tests/test_a.py | grep -q $'\tred\tskipped 1' || fail "answer 寫的紀錄 verdict 要讀得到"

# ---------- 帶完整輸出與指令（--output-file、--cmd）寫成每檔紀錄，答案文字照寫一行摘要 ----------
printf ' ✓ a.test.ts (3 tests) 4ms\n ✓ b.test.ts (2 tests) 1ms\n\n Test Files  2 passed (2)\n      Tests  5 passed (5)\n' > "$FX/vitest-two.txt"
while IFS='|' read -r cmd fx want; do
  gates; opened
  n="$(lines "$J")"
  opsx answer demo-card --gate ring3-run --cmd "$cmd" --output-file "$fx" -- "協調者代跑：$cmd → exit 0" >/dev/null || fail "answer 退出非 0：$cmd"
  assert_eq "$(lines "$J")" "$((n + 1))" "帶輸出檔要多一筆紀錄：$cmd"
  rec="$(tail -n 1 "$J")"
  assert_eq "$(printf '%s' "$rec" | jq -r .source)" answer "source：$cmd"
  assert_eq "$(printf '%s' "$rec" | jq -r .cmd)" "$cmd" "紀錄的指令是帶來的指令：$cmd"
  assert_eq "$(printf '%s' "$rec" | counts '.files["a.test.ts"]')" "$want" "a.test.ts 的計數：$cmd"
  grep -qF "answer: 協調者代跑：$cmd → exit 0" "$C/gates.md" || fail "答案要照寫一行摘要：$cmd"
done <<EOF
pnpm vitest run a.test.ts|$F/vitest-pass.txt|3 0 0
pnpm exec vitest run a.test.ts|$F/vitest-pass.txt|3 0 0
pnpm vitest run a.test.ts b.test.ts|$FX/vitest-two.txt|3 0 0
EOF
assert_eq "$(tail -n 1 "$J" | counts '.files["b.test.ts"]')" "2 0 0" "一次跑兩個檔，b.test.ts 也有自己的一列"
# 指令以失敗結束（--failed）：紀錄標成整次失敗，蓋掉同內容較舊的綠紀錄
gates; opened
opsx answer demo-card --gate ring3-run --cmd 'pnpm vitest run a.test.ts' --failed --output-file "$F/vitest-fail.txt" -- "協調者代跑：pnpm vitest run a.test.ts → exit 1" >/dev/null || fail "answer 退出非 0：--failed"
assert_eq "$(tail -n 1 "$J" | jq -r .run_failed)" true "--failed 的紀錄要標成整次失敗"
opsx test-record verdict demo-card --repo "$R" a.test.ts | grep -q $'\tred' || fail "--failed 之後 a.test.ts 要判紅"
# --output-file - 從 stdin 讀完整輸出，照輸出檔的規則寫紀錄（mechrun-out-and-stale-green D7）
while IFS='|' read -r flag fx want; do
  gates; opened
  n="$(lines "$J")"
  opsx answer demo-card --gate ring3-run --cmd 'pnpm vitest run a.test.ts' $flag --output-file - -- "協調者代跑：pnpm vitest run a.test.ts" < "$fx" >/dev/null || fail "answer 退出非 0：stdin $fx"
  assert_eq "$(lines "$J")" "$((n + 1))" "stdin 要多一筆紀錄：$fx"
  assert_eq "$(tail -n 1 "$J" | jq -r .source)" answer "stdin 的 source：$fx"
  assert_eq "$(opsx test-record verdict demo-card --repo "$R" a.test.ts | cut -f2)" "$want" "stdin 的 a.test.ts 判定：$fx"
  assert_grep '^status: answered' "$C/gates.md"
done <<EOF
|$F/vitest-pass.txt|green
--failed|$F/vitest-fail.txt|red
EOF
# stdin 是空的：交接出錯，在動 gates.md 之前拒答（D8）
gates; opened
n="$(lines "$J")"; before="$(cat "$C/gates.md")"
rc=0; err="$(opsx answer demo-card --gate ring3-run --cmd 'pnpm vitest run a.test.ts' --output-file - -- "協調者代跑：pnpm vitest run a.test.ts → exit 0" < /dev/null 2>&1 >/dev/null)" || rc=$?
[ "$rc" != 0 ] || fail "stdin 是空的要退出非 0"
printf '%s' "$err" | grep -qF '沒有收到輸出' || fail "stdin 是空的要說沒有收到輸出：$err"
assert_eq "$(cat "$C/gates.md")" "$before" "stdin 是空的不能動 gates.md"
assert_eq "$(lines "$J")" "$n" "stdin 是空的不寫紀錄"
# 帶輸出檔但只記得到總數（一個案例都沒跑）：答案照寫，stderr 與送給 agent 的話都說不算任何檔（D11）
printf '\n Test Files  no tests\n      Tests  no tests\n' > "$FX/vitest-none.txt"
gates; opened
n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
err="$(opsx answer demo-card --gate ring3-run --cmd 'pnpm vitest run a.test.ts' --output-file "$FX/vitest-none.txt" -- "協調者代跑：pnpm vitest run a.test.ts → exit 0" 2>&1 >/dev/null)" || fail "answer 退出非 0：只記總數"
assert_eq "$(lines "$J")" "$((n + 1))" "只記總數也照寫一筆：$err"
assert_grep '^status: answered' "$C/gates.md"
printf '%s' "$err" | grep -q '不算任何檔' || fail "stderr 要說不算任何檔：$err"
grep -q '不算任何檔' "$OPSX_FAKE_LOG" || fail "agent 要收到不算任何檔：$(cat "$OPSX_FAKE_LOG")"
# 選項沒成對、輸出檔讀不到：不動 gates.md、不寫紀錄，退出非 0
while IFS='|' read -r why want; do
  gates; opened
  n="$(lines "$J")"
  case "$why" in
    only-file) set -- --output-file "$F/vitest-pass.txt" ;;
    only-cmd) set -- --cmd 'pnpm vitest run a.test.ts' ;;
    only-failed) set -- --failed ;;
    only-run-dir) set -- --run-dir "$R" ;;
    missing-file) set -- --cmd 'pnpm vitest run a.test.ts' --output-file "$FX/nope.txt" ;;
    empty-cmd) set -- --cmd '' --output-file "$F/vitest-pass.txt" ;;
    empty-file) set -- --cmd 'pnpm vitest run a.test.ts' --output-file '' ;;
    not-run-gate) set -- --cmd 'pnpm vitest run a.test.ts' --output-file "$F/vitest-pass.txt" ;;
    unrecorded) set -- --unrecorded 'No space left on device' ;;
  esac
  case "$why" in not-run-*) set -- --gate pick "$@" ;; *) set -- --gate ring3-run "$@" ;; esac
  before="$(cat "$C/gates.md")"
  rc=0; err="$(opsx answer demo-card "$@" -- "協調者代跑：pnpm vitest run a.test.ts → exit 0" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" != 0 ] || fail "$why 要退出非 0"
  printf '%s' "$err" | grep -qF -- "$want" || fail "$why 的訊息要有「${want}」：$err"
  assert_eq "$(cat "$C/gates.md")" "$before" "$why 不能動 gates.md"
  assert_eq "$(lines "$J")" "$n" "$why 不寫紀錄"
done <<'EOF'
only-file|--output-file 與 --cmd 要一起給
only-cmd|--output-file 與 --cmd 要一起給
only-failed|--failed 要跟 --output-file、--cmd 一起給
only-run-dir|--run-dir 要跟 --output-file、--cmd 一起給
missing-file|讀不到
empty-cmd|--output-file 與 --cmd 要一起給
empty-file|--output-file 與 --cmd 要一起給
not-run-gate|不是 needs: run
unrecorded|不認得的選項 --unrecorded
EOF
# --run-dir 是代跑時測試實際跑的目錄：跟卡的 worktree 是同一個才寫紀錄，不同就不寫並說明，答案照寫
OTHER="$FX/other-wt"; git -C "$R" worktree add -q --detach "$OTHER"
while IFS='|' read -r dir want; do
  gates; opened
  n="$(lines "$J")"
  err="$(opsx answer demo-card --gate ring3-run --cmd 'pnpm vitest run a.test.ts' --output-file "$F/vitest-pass.txt" --run-dir "$dir" -- "協調者代跑：pnpm vitest run a.test.ts → exit 0" 2>&1 >/dev/null)" || fail "answer 退出非 0：--run-dir $dir"
  assert_eq "$(lines "$J")" "$((n + want))" "--run-dir $dir 的紀錄筆數"
  [ "$want" = 1 ] || printf '%s' "$err" | grep -qF '不是卡的 worktree' || fail "--run-dir 不同要說明：$err"
  [ "$want" = 1 ] || printf '%s' "$err" | grep -qF "在 $R 自己跑一次" || fail "--run-dir 不同要說在卡的 worktree 自己跑一次：$err"
  assert_grep '^status: answered' "$C/gates.md"
done <<EOF
$R|1
$OTHER|0
EOF
git -C "$R" worktree remove --force "$OTHER"
# 帶了輸出檔就只解析輸出檔，答案文字裡的測試輸出不算
gates; opened
printf 'No test files found, exiting with code 1\n' > "$FX/vitest-none-only.txt"
n="$(lines "$J")"
opsx answer demo-card --gate ring3-run --cmd 'pnpm vitest run a.test.ts' --output-file "$FX/vitest-none-only.txt" -- "$(cat "$F/vitest-pass.txt")" >/dev/null 2>&1 || fail "answer 退出非 0：輸出檔認不得"
assert_eq "$(lines "$J")" "$n" "輸出檔認不得就不寫，不改去解析答案文字"
# 開 gate 之後內容變了：帶輸出檔也不寫，答案照寫，agent 知道原因
gates; opened
printf 'def test_a():\n    assert 1\n' > "$R/tests/test_a.py"
n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
opsx answer demo-card --gate ring3-run --cmd 'pnpm vitest run a.test.ts' --output-file "$F/vitest-pass.txt" -- "協調者代跑：pnpm vitest run a.test.ts → exit 0" >/dev/null 2>&1 || fail "內容變了時帶輸出檔的 answer 不能失敗"
assert_eq "$(lines "$J")" "$n" "帶輸出檔、內容變了不寫紀錄"
grep -q '開 gate 之後內容變了' "$OPSX_FAKE_LOG" || fail "agent 要知道內容變了：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^status: answered' "$C/gates.md"
git -C "$R" checkout -q -- tests/test_a.py

# ---------- 不寫紀錄的情況：答案照寫 ----------
# needs: run 的 gate 在講測試，答案裡沒有測試輸出：答案照收，stderr 與送給 agent 的話都說沒寫成紀錄（design D37）
while IFS='|' read -r gate text; do
  gates
  n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
  err="$(opsx answer demo-card --gate "$gate" -- "$text" 2>&1 >/dev/null)" || fail "answer 退出非 0：$gate $text"
  assert_eq "$(lines "$J")" "$n" "不該寫紀錄：$gate $text"
  grep -qF "answer: $(printf '%s' "$text" | head -n 1)" "$C/gates.md" || fail "答案要照寫：$gate $text"
  printf '%s' "$err" | grep -q '沒有測試輸出，沒寫成紀錄' || fail "stderr 要說沒有測試輸出：$text → $err"
  grep -q '沒有測試輸出，沒寫成紀錄' "$OPSX_FAKE_LOG" || fail "agent 要知道沒有測試輸出：$text"
done <<'EOF'
ring3-run|跑過了，綠
ring3-run|ring3 不在本機跑，交給 GitLab CI
EOF
# 建議只指一個檔、貼回通過的 -q 輸出：總數不能算給建議裡的檔，人跑的不一定是整個檔，只記總數並告訴 agent（D1）
# 換一份內容，這個檔才沒有前面留下的紀錄，判定看得出是 missing
printf 'def test_a():\n    assert 1\n' > "$R/tests/test_a.py"
gates '跑 `pytest -q tests/test_a.py` 把輸出貼回'; opened
n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
# 貼回的答案第一行帶實際跑的指令（跟建議一樣），下面的判法才看得到 -q／-v 本身的差別
rc=0; err="$({ printf '$ pytest -q tests/test_a.py\n'; cat "$F/pytest-q.txt"; } | opsx test-record add --source answer --card demo-card --repo "$R" --cmd '跑 `pytest -q tests/test_a.py` 把輸出貼回' 2>&1 >/dev/null)" || rc=$?
assert_eq "$rc" 0 "-q 通過的貼回 add 退出 0：$err"
assert_eq "$(lines "$J")" "$((n + 1))" "-q 通過的貼回寫一筆只記總數的紀錄"
assert_eq "$(tail -n 1 "$J" | jq -r '.files["tests/test_a.py"] == null')" true "紀錄裡沒有 tests/test_a.py"
printf '%s' "$err" | grep -q '不算任何檔' || fail "stderr 要說不算任何檔：$err"
# 說明講輸出的樣子，不點名 -q：-v 貼回也走這段（design D8）
printf '%s' "$err" | grep -q '沒有每檔一行' || fail "stderr 要說輸出沒有每檔一行：$err"
! printf '%s' "$err" | grep -q 'pytest -q' || fail "stderr 不點名 pytest -q：$err"
# -v 單檔貼回：每案例一行（檔::案例）不是每檔一行，同樣只記總數，說明一樣不點名 -q（design D8）
gates '跑 `pytest -v tests/test_a.py` 把輸出貼回'; opened
n="$(lines "$J")"
rc=0; err="$(printf '$ pytest -v tests/test_a.py\ntests/test_a.py::test_a PASSED                  [100%%]\n\n======= 1 passed in 0.01s =======\n' | opsx test-record add --source answer --card demo-card --repo "$R" --cmd '跑 `pytest -v tests/test_a.py` 把輸出貼回' 2>&1 >/dev/null)" || rc=$?
assert_eq "$rc" 0 "-v 通過的貼回 add 退出 0：$err"
assert_eq "$(lines "$J")" "$((n + 1))" "-v 通過的貼回寫一筆只記總數的紀錄"
assert_eq "$(tail -n 1 "$J" | jq -r '.files["tests/test_a.py"] == null')" true "-v 貼回的紀錄裡沒有 tests/test_a.py"
printf '%s' "$err" | grep -q '沒有每檔一行' || fail "-v 貼回 stderr 要說輸出沒有每檔一行：$err"
! printf '%s' "$err" | grep -q 'pytest -q' || fail "-v 貼回 stderr 不點名 pytest -q：$err"
gates '跑 `pytest -q tests/test_a.py` 把輸出貼回'; opened
n="$(lines "$J")"
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ pytest -q tests/test_a.py\n'; cat "$F/pytest-q.txt")" 2>&1 >/dev/null)" || fail "answer 退出非 0：pytest -q"
assert_eq "$(lines "$J")" "$((n + 1))" "answer 貼回 -q 通過也寫一筆"
printf '%s' "$err" | grep -q '不算任何檔' || fail "stderr 要說不算任何檔：$err"
grep -q '不算任何檔' "$OPSX_FAKE_LOG" || fail "agent 要收到不算任何檔：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(opsx test-record verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" missing "-q 通過的貼回不讓 tests/test_a.py 有判定"
# 同一份內容上 tests/test_a.py 先有一筆綠，再貼回失敗的 -q 輸出：檔寫成紅，標整次執行失敗（D2）
printf 'tests/test_a.py ..                 [100%%]\n\n======= 2 passed in 0.01s =======\n' > "$FX/a-green.txt"
opsx test-record add --card demo-card --repo "$R" --cmd 'pytest tests/test_a.py' < "$FX/a-green.txt" || fail "前提的綠紀錄寫不進去"
assert_eq "$(opsx test-record verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" green "前提：tests/test_a.py 綠"
gates '跑 `pytest -q tests/test_a.py` 把輸出貼回'; opened
n="$(lines "$J")"
opsx answer demo-card --gate ring3-run -- "$(printf '$ pytest -q tests/test_a.py\n.F  [100%%]\n1 failed, 1 passed in 0.01s\n')" >/dev/null 2>&1 || fail "answer 退出非 0：pytest -q 失敗"
assert_eq "$(lines "$J")" "$((n + 1))" "-q 失敗的貼回寫一筆"
assert_eq "$(tail -n 1 "$J" | jq -r '.run_failed')" true "-q 失敗的貼回標整次執行失敗"
assert_eq "$(tail -n 1 "$J" | jq -r '.files["tests/test_a.py"] != null')" true "-q 失敗的貼回紀錄裡有 tests/test_a.py"
assert_eq "$(opsx test-record verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" red "-q 失敗的貼回讓 tests/test_a.py 判紅"
git -C "$R" checkout -q -- tests/test_a.py
# 貼回的輸出裡有不存在的檔（測試印出的假檔行）：不寫，原因交給 stderr 與 agent
gates 'pytest -q -s tests/test_a.py'; opened
n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ pytest -q -s tests/test_a.py\n'; cat "$F/pytest-qs-fake.txt")" 2>&1 >/dev/null)" || fail "answer 退出非 0：假檔行"
assert_eq "$(lines "$J")" "$n" "不存在的檔不寫紀錄"
printf '%s' "$err" | grep -q '貼回的輸出沒寫成測試紀錄' || fail "stderr 要說沒寫成紀錄：$err"
printf '%s' "$err" | grep -qF 'tests/test_never.py' || fail "stderr 要寫出不存在的檔：$err"
grep -qF 'tests/test_never.py' "$OPSX_FAKE_LOG" || fail "agent 要知道哪個檔不存在：$(cat "$OPSX_FAKE_LOG")"
# 貼回的輸出每檔加總對不上總數（測試印出的假檔行）：不寫，原因交給 stderr 與 agent
gates; opened
n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ pnpm vitest run --project ring3 a.test.ts\n'; cat "$F/vitest-fake-file.txt")" 2>&1 >/dev/null)" || fail "answer 退出非 0：對不上"
assert_eq "$(lines "$J")" "$n" "對不上不寫紀錄"
printf '%s' "$err" | grep -q '貼回的輸出沒寫成測試紀錄：.*對不上' || fail "stderr 要說對不上：$err"
grep -q '對不上' "$OPSX_FAKE_LOG" || fail "agent 要知道對不上：$(cat "$OPSX_FAKE_LOG")"
# 貼回的輸出有檔整檔跳過、沒加 -rs：紀錄照寫，提醒跟 hook 一樣交給 stderr 與 agent（module-skip D1）
gates 'pytest tests'; opened
n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ pytest tests\n'; cat "$F/pytest-modskip-nors.txt")" 2>&1 >/dev/null)" || fail "answer 退出非 0：整檔跳過"
assert_eq "$(lines "$J")" "$((n + 1))" "整檔跳過的貼回照寫一筆：$err"
printf '%s' "$err" | grep -q '整檔跳過' || fail "stderr 要說整檔跳過：$err"
grep -q '整檔跳過' "$OPSX_FAKE_LOG" || fail "agent 要收到整檔跳過：$(cat "$OPSX_FAKE_LOG")"
# needs: run 但不是在講測試（push）：答案沒有測試輸出是正常的，不提
cat > "$C/gates.md" <<'EOF'
## push-run
type: decision
status: open
needs: run
問題: 沙盒擋了 push，請代跑
建議: git push origin feat/untested-tests-cannot-pass/mikaela
EOF
err="$(opsx answer demo-card --gate push-run -- "exit 0" 2>&1 >/dev/null)" || fail "answer 退出非 0：push-run"
! printf '%s' "$err" | grep -q '沒有測試輸出' || fail "不是測試的 needs: run 不提沒有測試輸出：$err"

# 不是 needs: run 的 gate，答案裡有測試輸出也不解析
gates
n="$(lines "$J")"
opsx answer demo-card --gate pick -- "$(cat "$F/vitest-pass.txt")" >/dev/null || fail "answer 退出非 0：pick"
assert_eq "$(lines "$J")" "$n" "非 needs: run 的 gate 不寫紀錄"
assert_grep '^status: answered' "$C/gates.md"

# ---------- 依 gate 建議的指令判斷格式與是不是只挑案例跑（D5）----------
while IFS='|' read -r suggestion dots total want; do
  gates "$suggestion"; opened
  n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
  err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ pytest tests/test_a.py\ntests/test_a.py %s                 [100%%]\n\n======= %s in 0.01s =======\n' "$dots" "$total")" 2>&1 >/dev/null)" || fail "answer 退出非 0：$suggestion"
  assert_eq "$(lines "$J")" "$((n + 1))" "要寫一筆紀錄：$suggestion → $err"
  if [ "$want" = - ]; then
    assert_eq "$(tail -n 1 "$J" | jq '.files | length')" 0 "不寫每檔紀錄：$suggestion"
    printf '%s' "$err" | grep -q '不算任何檔' || fail "stderr 要說不算任何檔：$suggestion → $err"
    grep -q '不算任何檔' "$OPSX_FAKE_LOG" || fail "agent 要收到不算任何檔：$suggestion → $(cat "$OPSX_FAKE_LOG")"
  else
    assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_a.py"]')" "$want" "tests/test_a.py 的計數：$suggestion"
  fi
done <<'EOF'
跑 `pytest tests/test_a.py` 把輸出貼回|..|2 passed|2 0 0
跑 `pytest tests/test_a.py::test_one` 把輸出貼回|.|1 passed|-
請在沙盒外跑 ring3 測試，把輸出貼回|.|1 passed|-
用 `pytest` 跑 `pytest tests/test_a.py::test_one` 把輸出貼回|.|1 passed|-
`pytest` tests/test_a.py::x|.|1 passed|-
先跑 `pytest tests/test_a.py`，失敗時只跑 `pytest tests/test_a.py::test_one`|.|1 passed|-
跑 `pytest tests/test_a.py` 或 `pytest tests`|..|2 passed|-
EOF
# 好幾條指令（不帶 ::）只記總數，原因要說是好幾條指令（D12）
gates '跑 `pytest tests/test_a.py` 或 `pytest tests`'; opened
err="$(opsx answer demo-card --gate ring3-run -- "$(printf 'tests/test_a.py ..                 [100%%]\n\n======= 2 passed in 0.01s =======\n')" 2>&1 >/dev/null)" || fail "answer 退出非 0：好幾條指令"
printf '%s' "$err" | grep -q '好幾條測試指令' || fail "stderr 要說好幾條測試指令：$err"
# 建議裡的 :: 不在 pytest 指令裡（IPv6 位址）不算挑案例，照寫每檔紀錄
gates '跑 `TEST_HOST=[::1]:5532 pnpm vitest run a.test.ts`'; opened
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ TEST_HOST=[::1]:5532 pnpm vitest run a.test.ts\n'; cat "$F/vitest-pass.txt")" 2>&1 >/dev/null)" || fail "answer 退出非 0：IPv6 建議"
assert_eq "$(tail -n 1 "$J" | jq -r '.files["a.test.ts"] != null')" true "vitest 建議帶 [::1] 照寫 a.test.ts：$err"
# 貼回的輸出不是建議指令的格式：照總結行認格式，只記總數並說明；有失敗時列到的檔寫紅（D15）
gates '跑 `pytest tests/test_a.py`'; opened
n="$(lines "$J")"
err="$(opsx answer demo-card --gate ring3-run -- "$(cat "$F/vitest-pass.txt")" 2>&1 >/dev/null)" || fail "answer 退出非 0：格式不同"
assert_eq "$(lines "$J")" "$((n + 1))" "格式不同的貼回照寫一筆：$err"
assert_eq "$(tail -n 1 "$J" | jq '.files | length')" 0 "格式不同的通過貼回不寫每檔紀錄"
printf '%s' "$err" | grep -q '格式' || fail "stderr 要說格式不同：$err"
printf '%s' "$err" | grep -q '不算任何檔' || fail "stderr 要說不算任何檔：$err"
gates '跑 `pytest tests/test_a.py`'; opened
opsx answer demo-card --gate ring3-run -- "$(cat "$F/vitest-fail.txt")" >/dev/null 2>&1 || fail "answer 退出非 0：格式不同且失敗"
assert_eq "$(opsx test-record verdict demo-card --repo "$R" a.test.ts | cut -f2)" red "格式不同的失敗貼回讓 a.test.ts 判紅"

# ---------- 貼回的答案帶的指令要跟建議一樣，才寫每檔紀錄（D6）----------
while IFS='|' read -r cmdline want; do
  gates 'pytest tests/test_a.py'; opened
  n="$(lines "$J")"
  err="$(opsx answer demo-card --gate ring3-run -- "$(printf '%s\ntests/test_a.py .\n1 passed in 0.01s\n' "$cmdline")" 2>&1 >/dev/null)" || fail "answer 退出非 0：$cmdline"
  assert_eq "$(lines "$J")" "$((n + 1))" "要多一筆紀錄：$cmdline → $err"
  assert_eq "$(tail -n 1 "$J" | jq -r .source)" answer "source：$cmdline"
  assert_eq "$(tail -n 1 "$J" | counts .totals)" "1 0 0" "totals：$cmdline"
  assert_eq "$(tail -n 1 "$J" | jq -r '.files["tests/test_a.py"] != null')" "$want" "有沒有 tests/test_a.py 的每檔紀錄：$cmdline → $err"
done <<'EOF'
$ pytest tests/test_a.py|true
% pytest tests/test_a.py|true
協調者代跑：pytest tests/test_a.py → exit 0|true
$ pytest tests/test_a.py::test_one|false
$ pytest tests/test_b.py|false
跑過了|false
$ pytest   tests/test_a.py|true
$ uv run pytest tests/test_a.py|false
$ pytest tests/test_a.py -q|false
EOF
# 沒帶指令：stderr 說不算任何檔、要連指令一起貼，答案照寫
gates 'pytest tests/test_a.py'; opened
err="$(opsx answer demo-card --gate ring3-run -- "$(printf 'tests/test_a.py .\n1 passed in 0.01s\n')" 2>&1 >/dev/null)" || fail "answer 退出非 0：沒帶指令"
printf '%s' "$err" | grep -q '不算任何檔' || fail "沒帶指令要說不算任何檔：$err"
printf '%s' "$err" | grep -q '指令一起貼回' || fail "沒帶指令要說連指令一起貼回：$err"
assert_grep '^status: answered' "$C/gates.md"
# 指令跟建議不一樣：原因寫明不一樣，不是沒帶
gates 'pytest tests/test_a.py'; opened
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ pytest tests/test_b.py\ntests/test_a.py .\n1 passed in 0.01s\n')" 2>&1 >/dev/null)" || fail "answer 退出非 0：指令不同"
printf '%s' "$err" | grep -q '不一樣' || fail "指令不同要說不一樣：$err"
# 只看答案第一個非空行：測試自己印在輸出中間、跟建議一樣的指令行不算
gates 'pytest tests/test_a.py'; opened
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '\ntests/test_a.py .\n$ pytest tests/test_a.py\npytest tests/test_a.py\n1 passed in 0.01s\n')" 2>&1 >/dev/null)" || fail "answer 退出非 0：指令在中間"
assert_eq "$(tail -n 1 "$J" | jq -r '.files["tests/test_a.py"] != null')" false "輸出中間的指令行不算：$err"
# 答案開頭有空行，第一個非空行才是指令：照寫每檔紀錄
gates 'pytest tests/test_a.py'; opened
opsx answer demo-card --gate ring3-run -- "$(printf '\n\n$ pytest tests/test_a.py\ntests/test_a.py .\n1 passed in 0.01s\n')" >/dev/null 2>&1 || fail "answer 退出非 0：開頭空行"
assert_eq "$(tail -n 1 "$J" | jq -r '.files["tests/test_a.py"] != null')" true "開頭有空行時第一個非空行的指令照算"
# 沒帶指令的提醒叫人用建議的指令重跑整個檔，不示範該補哪一行
printf '%s' "$err" | grep -q '用 gate 建議的指令跑整個檔' || fail "提醒要叫人用建議的指令跑整個檔：$err"
! printf '%s' "$err" | grep -q '例如第一行寫' || fail "提醒不示範補哪一行：$err"
# 新的拒收原因印在「貼回的輸出沒寫成測試紀錄」之後，也交給 agent
gates 'pytest tests/test_a.py'; opened
: > "$OPSX_FAKE_LOG"
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ pytest tests/test_a.py\ntests/test_a.py .\n1 passed in 0.01s\n1 passed in 0.01s\n')" 2>&1 >/dev/null)" || fail "answer 退出非 0：兩行總結"
printf '%s' "$err" | grep -q '貼回的輸出沒寫成測試紀錄：.*2 行總結行' || fail "stderr 要說兩行總結行：$err"
grep -q '2 行總結行' "$OPSX_FAKE_LOG" || fail "agent 要知道兩行總結行：$(cat "$OPSX_FAKE_LOG")"
printf 'def check():\n    pass\n' > "$R/tests/test_empty.py"
gates 'pytest tests/test_empty.py'; opened
: > "$OPSX_FAKE_LOG"
err="$(opsx answer demo-card --gate ring3-run -- "$(printf '$ pytest tests/test_empty.py\ntests/test_empty.py .\n1 passed in 0.01s\n')" 2>&1 >/dev/null)" || fail "answer 退出非 0：沒有測試定義"
printf '%s' "$err" | grep -q '貼回的輸出沒寫成測試紀錄：.*沒有測試定義' || fail "stderr 要說沒有測試定義：$err"
grep -q '沒有測試定義' "$OPSX_FAKE_LOG" || fail "agent 要知道沒有測試定義：$(cat "$OPSX_FAKE_LOG")"
rm -f "$R/tests/test_empty.py"

# ---------- 開 gate 之後內容變了，貼回的輸出測的不是現在的內容：不寫，stderr 與送給 agent 的話都說明，答案照寫 ----------
gates; opened
printf 'def test_a():\n    assert True\n' > "$R/tests/test_a.py"
n="$(lines "$J")"; : > "$OPSX_FAKE_LOG"
err="$(opsx answer demo-card --gate ring3-run -- "$(cat "$F/vitest-pass.txt")" 2>&1 >/dev/null)" || fail "內容變了時 answer 不能失敗"
assert_eq "$(lines "$J")" "$n" "內容變了不寫紀錄"
printf '%s' "$err" | grep -q '開 gate 之後內容變了' || fail "stderr 要說內容變了：$err"
grep -q '開 gate 之後內容變了' "$OPSX_FAKE_LOG" || fail "agent 要知道沒寫成紀錄：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^status: answered' "$C/gates.md"
# 開著的 gate 再寫一次 gates.md，記的還是第一次的指紋，不會換成新的
gates; opened
git -C "$R" checkout -q -- tests/test_a.py
opened
n="$(lines "$J")"
opsx answer demo-card --gate ring3-run -- "$(cat "$F/vitest-pass.txt")" >/dev/null 2>&1 || fail "answer 退出非 0：改過內容"
assert_eq "$(lines "$J")" "$n" "重寫 gates.md 不能換掉開 gate 時的指紋"
# 沒記到開 gate 時的指紋：不知道測的是不是現在的內容，不寫並說明
gates
n="$(lines "$J")"
err="$(opsx answer demo-card --gate ring3-run -- "$(cat "$F/vitest-pass.txt")" 2>&1 >/dev/null)" || fail "沒記到指紋時 answer 不能失敗"
assert_eq "$(lines "$J")" "$n" "沒記到指紋不寫紀錄"
printf '%s' "$err" | grep -q '沒有記到開 gate 時的內容' || fail "stderr 要說沒記到：$err"

# ---------- 子殼的答案：指紋取子殼 branch 所在的 worktree，不是主卡的 ----------
S="$C/subs/api"; mkdir -p "$S"
git -C "$R" branch feat/demo-card--api/mikaela
SW="$FX/sub-wt"; git -C "$R" worktree add -q "$SW" feat/demo-card--api/mikaela
echo sub > "$SW/sub.txt"
SJ="$OPSX_STATE_DIR-protected/test-runs/demo/demo-card--api.jsonl"
gates; mv "$C/gates.md" "$S/gates.md"; opened "$S/gates.md"
opsx answer demo-card --sub api --gate ring3-run -- "$(cat "$F/vitest-pass.txt")" >/dev/null || fail "answer 退出非 0：子殼"
assert_eq "$(lines "$SJ")" 1 "子殼要有一筆紀錄"
assert_eq "$(jq -r .fingerprint "$SJ")" "$("$PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" fingerprint "$SW")" "子殼的指紋取子殼的 worktree"
git -C "$R" worktree remove --force "$SW"
gates; mv "$C/gates.md" "$S/gates.md"; opened "$S/gates.md"
err="$(opsx answer demo-card --sub api --gate ring3-run -- "$(cat "$F/vitest-pass.txt")" 2>&1 >/dev/null)" || fail "子殼沒 worktree 時 answer 不能失敗"
assert_eq "$(lines "$SJ")" 1 "子殼的 worktree 不在就不寫，不拿主卡的頂替"
printf '%s' "$err" | grep -q 'worktree' || fail "stderr 要說找不到 worktree：$err"

# 卡沒派出（dispatch.json 沒有 worktree），也沒有 checkout 著卡 branch 的 worktree：不寫紀錄，stderr 說明，答案照寫
git -C "$R" switch -q -c other-work
gates
printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
n="$(lines "$J")"
err="$(opsx answer demo-card --gate ring3-run -- "$(cat "$F/vitest-pass.txt")" 2>&1 >/dev/null)" || fail "沒 worktree 時 answer 不能失敗"
assert_eq "$(lines "$J")" "$n" "沒 worktree 不寫紀錄"
printf '%s' "$err" | grep -q 'worktree' || fail "stderr 要說沒有 worktree：$err"
assert_grep '^status: answered' "$C/gates.md"

# 卡沒派出、但使用者自己開了 worktree checkout 卡的 branch：開 gate 記指紋與貼回寫紀錄都用那個 worktree（design D34）
# 主 checkout 在別的 branch 上，指紋才分得出是不是退回主 checkout
OW="$FX/own-wt"; git -C "$R" worktree add -q "$OW" feat/demo-card/mikaela
echo own > "$OW/own.txt"
gates; opened
n="$(lines "$J")"
opsx answer demo-card --gate ring3-run -- "$(cat "$F/vitest-pass.txt")" >/dev/null || fail "answer 退出非 0：自己開的 worktree"
assert_eq "$(lines "$J")" "$((n + 1))" "自己開 worktree 的卡要寫紀錄"
assert_eq "$(tail -n 1 "$J" | jq -r .fingerprint)" "$("$PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" fingerprint "$OW")" "指紋取 checkout 著卡 branch 的 worktree"
git -C "$R" worktree remove --force "$OW"

echo "answer-test-output ok"
