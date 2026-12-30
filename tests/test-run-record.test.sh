#!/usr/bin/env bash
# 測試執行紀錄：hooks/test-run-record.sh、opsx test-record add / verdict、工作樹指紋。specs/test-run-record/spec.md。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"
F="$OPSX_ROOT/tests/fixtures/test-run-record"
PY="$(cat "$OPSX_STATE_DIR/python")"

# 真的 opsx repo 用 .git/info/exclude 排除 openspec/，fixture 照做
R="$(mk_repo demo)"
printf 'openspec/\n' >> "$R/.git/info/exclude"
# 紀錄裡的檔要存在才寫得進去：fixture 輸出提到的檔都要真的在
V="packages/db/src/queries/__tests__"
mkdir -p "$R/src" "$R/tests/slow" "$R/$V"
printf 'echo a\n' > "$R/src/a.sh"
printf 'def test_a():\n    pass\n' > "$R/tests/test_a.py"
printf 'def test_b():\n    pass\n' > "$R/tests/test_b.py"
# 整檔在載入時被跳過的檔與同一次會過的檔
printf 'def test_ok():\n    pass\n' > "$R/tests/test_ok.py"
printf 'import pytest\npytest.skip("no dep", allow_module_level=True)\n' > "$R/tests/test_skipmod.py"
printf 'import pytest\npytest.importorskip("nonexistent_mod_xyz")\n' > "$R/tests/test_importskip.py"
# skip 由 helper 模組觸發時，pytest 的 SKIPPED 行印 helper 的路徑；src/ 的 helper 在 pytest tests 的範圍外
printf 'from tests.helpers import need\n\n\ndef test_y():\n    need()\n' > "$R/tests/test_viahelper.py"
printf 'import pytest\n\n\ndef need():\n    pytest.skip("no db")\n' > "$R/tests/helpers.py"
printf 'import pytest\n\n\ndef need():\n    return pytest.importorskip("nonexistent_mod_xyz")\n' > "$R/src/helpers.py"
# 取名 test_*.py 卻沒有測試的 helper 在函式裡 skip（第 5 行）；模組層 if 裡的整檔跳過（第 3 行）
printf 'import pytest\n\n\ndef need_db():\n    pytest.skip("no db")\n' > "$R/tests/test_support.py"
printf 'from tests.test_support import need_db\n\n\ndef test_u():\n    need_db()\n\n\ndef test_v():\n    pass\n' > "$R/tests/test_usesupport.py"
printf 'import pytest\nif True:\n    pytest.skip("not on this platform", allow_module_level=True)\n' > "$R/tests/test_condskip.py"
# 範圍外、檔名像測試檔的 helper 在模組層 importorskip（pytest -rs tests/unit）
mkdir -p "$R/tests/unit" "$R/tests/other"
printf 'def test_ok():\n    pass\n' > "$R/tests/unit/test_ok.py"
printf 'from tests.other.test_fixtures import db\n\n\ndef test_x():\n    assert db\n' > "$R/tests/unit/test_x.py"
printf 'import pytest\ndb = pytest.importorskip("nonexistent_mod_xyz")\n' > "$R/tests/other/test_fixtures.py"
# 專案自訂 python_files = check_*.py：pytest.ini 與 pyproject.toml 各一個
mkdir -p "$R/cfgini/tests" "$R/cfgtoml/tests"
printf '[pytest]\npython_files = check_*.py\n' > "$R/cfgini/pytest.ini"
printf '[tool.pytest.ini_options]\npython_files = ["check_*.py"]\n' > "$R/cfgtoml/pyproject.toml"
printf 'def test_ok():\n    pass\n' > "$R/cfgini/tests/check_ok.py"
printf 'import pytest\npytest.skip("no dep", allow_module_level=True)\n' > "$R/cfgini/tests/check_skipmod.py"
printf 'def test_ok():\n    pass\n' > "$R/cfgtoml/tests/check_ok.py"
printf 'import pytest\npytest.skip("no dep", allow_module_level=True)\n' > "$R/cfgtoml/tests/check_skipmod.py"
# 指令用 -c 指定的設定（cfgc/ci/pytest.ini，往上只找得到沒設 python_files 的根 pyproject.toml），與 -o 蓋過目錄裡的設定（cfgo）
mkdir -p "$R/cfgc/ci" "$R/cfgc/tests" "$R/cfgo/tests"
printf '[pytest]\npython_files = check_*.py\n' > "$R/cfgc/ci/pytest.ini"
printf '[pytest]\npython_files = test_*.py\n' > "$R/cfgo/pytest.ini"
printf 'def test_ok():\n    pass\n' > "$R/cfgc/tests/check_ok.py"
printf 'import pytest\npytest.skip("no dep", allow_module_level=True)\n' > "$R/cfgc/tests/check_skipmod.py"
printf 'def test_ok():\n    pass\n' > "$R/cfgo/tests/check_ok.py"
printf 'import pytest\npytest.skip("no dep", allow_module_level=True)\n' > "$R/cfgo/tests/check_skipmod.py"
# 樣式帶資料夾（tests/check_*.py）：pytest 在前面補 */，子資料夾 pkg/tests 裡的檔也算
mkdir -p "$R/cfgsub/pkg/tests"
printf '[pytest]\npython_files = tests/check_*.py\n' > "$R/cfgsub/pytest.ini"
printf 'def test_ok():\n    pass\n' > "$R/cfgsub/pkg/tests/check_ok.py"
printf 'import pytest\npytest.skip("no dep", allow_module_level=True)\n' > "$R/cfgsub/pkg/tests/check_skipmod.py"
# 選項的值是存在的資料夾，才看得出它不會把範圍縮成那個資料夾
printf 'def test_s():\n    pass\n' > "$R/tests/slow/test_s.py"
printf 'exit 0\n' > "$R/tests/hooks.test.sh"
printf 'exit 0\n' > "$R/tests/fine.test.sh"
printf 'test("a", () => {})\n' > "$R/a.test.ts"
printf 'test("b", () => {})\n' > "$R/b.test.ts"
printf 'test("u", () => {})\n' > "$R/src/UserCard.test.ts"
# vitest 印相對 project root 的路徑（ring0-dom 的 root 是 apps/web）；dup.test.ts 有兩個同結尾的檔
mkdir -p "$R/apps/web/components" "$R/apps/a" "$R/apps/b"
printf 'test("x", () => {})\n' > "$R/apps/web/components/x.test.tsx"
printf 'test("d", () => {})\n' > "$R/apps/a/dup.test.ts"
printf 'test("d", () => {})\n' > "$R/apps/b/dup.test.ts"
# 帶值選項的值剛好是存在的資料夾（-m e2e、--cache-dir .pytest_cache）
mkdir -p "$R/e2e" "$R/.pytest_cache"
printf 'test("r", () => {})\n' > "$R/$V/record-visibility.integration.test.ts"
# 選項帶的設定檔真的存在，才看得出它不會被當成路徑參數縮小範圍
printf '[tool.pytest.ini_options]\n' > "$R/pyproject.toml"
printf 'export default {}\n' > "$R/vitest.config.ts"
printf 'def test_sub(subtests):\n    pass\n' > "$R/test_sub.py"
printf 'def test_subok(subtests):\n    pass\n' > "$R/test_subok.py"
printf 'test("t", () => {})\n' > "$R/a.test-d.ts"
git -C "$R" add src tests cfgini cfgtoml cfgc cfgo cfgsub packages apps a.test.ts b.test.ts pyproject.toml vitest.config.ts test_sub.py test_subok.py a.test-d.ts
git -C "$R" commit -qm src
mk_change "$R" demo-card
printf '## 1. x\n\n- [ ] 1.1 x\n' > "$R/openspec/changes/demo-card/tasks.md"
STORE="$OPSX_STATE_DIR-protected/test-runs/demo"
J="$STORE/demo-card.jsonl"

payload() { # <cwd> <event> <command> <輸出檔> [<stderr 檔>]：PostToolUse 的輸出在 tool_response，PostToolUseFailure 的在 error（第一行 Exit code N）
  "$PY" -I -c '
import json, sys
cwd, event, cmd, path = sys.argv[1:5]
out = open(path, encoding="utf-8").read()
err = open(sys.argv[5], encoding="utf-8").read() if len(sys.argv) > 5 else ""
d = {"session_id": "s1", "cwd": cwd, "hook_event_name": event, "tool_name": "Bash", "tool_input": {"command": cmd}}
if event == "PostToolUseFailure":
    d["error"] = "Exit code 1\n" + out
    d["is_interrupt"] = False
else:
    d["tool_response"] = {"stdout": out, "stderr": err, "interrupted": False, "isImage": False}
print(json.dumps(d))' "$@"
}
hook() { payload "$@" | bash "$OPSX_ROOT/hooks/test-run-record.sh"; }
lines() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }
counts() { jq -r "$1"' | "\(.passed) \(.skipped) \(.failed)"'; }
fp() { "$PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" fingerprint "$R"; }
verdict() { opsx test-record verdict "$@"; }

F1="$(fp)"
[ -n "$F1" ] || fail "指紋是空的"

# ---------- 各種輸出解析成紀錄（一般＋邊界場景每列）----------
while IFS='|' read -r cmd fx event want file fwant; do
  n="$(lines "$J")"
  out="$(hook "$R" "$event" "$cmd" "$F/$fx")" || fail "hook 退出非 0：$cmd"
  if [ "$file" = - ]; then
    printf '%s' "$out" | grep -q '不算任何檔' || fail "沒有每檔結果的紀錄要告訴 agent 不算任何檔：$cmd → $out"
  else
    assert_eq "$out" "" "hook 不輸出東西：$cmd"
  fi
  assert_eq "$(lines "$J")" "$((n + 1))" "要多一筆紀錄：$cmd"
  rec="$(tail -n 1 "$J")"
  assert_eq "$(printf '%s' "$rec" | counts .totals)" "$want" "totals：$cmd"
  assert_eq "$(printf '%s' "$rec" | jq -r .cmd)" "$cmd" "cmd 照原文"
  assert_eq "$(printf '%s' "$rec" | jq -r .source)" "hook" "source"
  assert_eq "$(printf '%s' "$rec" | jq -r .fingerprint)" "$F1" "fingerprint 是跑的當下：$cmd"
  printf '%s' "$rec" | jq -e '.at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")' >/dev/null || fail "at 不是 ISO 時間：$rec"
  if [ "$file" = - ]; then
    assert_eq "$(printf '%s' "$rec" | jq '.files | length')" 0 "沒有檔：$cmd"
  else
    assert_eq "$(printf '%s' "$rec" | counts ".files[\"$file\"]")" "$fwant" "$file 的計數：$cmd"
  fi
done <<'EOF'
pnpm vitest run a.test.ts|vitest-pass.txt|PostToolUse|3 0 0|a.test.ts|3 0 0
pnpm vitest run --project ring3 record-visibility.integration.test.ts|vitest-skipped.txt|PostToolUse|0 5 0|packages/db/src/queries/__tests__/record-visibility.integration.test.ts|0 5 0
bash tests/run.sh hooks|runsh-pass.txt|PostToolUse|1 0 0|hooks|1 0 0
bash tests/run.sh fine hooks|runsh-fake-fine.txt|PostToolUse|2 0 0|hooks|1 0 0
bash tests/run.sh nomatch hooks|runsh-pass.txt|PostToolUse|1 0 0|hooks|1 0 0
bash tests/run.sh hooks.test|runsh-pass.txt|PostToolUse|1 0 0|hooks|1 0 0
bash tests/run.sh /hooks.test|runsh-pass.txt|PostToolUse|1 0 0|hooks|1 0 0
pytest tests/test_a.py|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
uv run pytest -q tests/test_a.py|pytest-q.txt|PostToolUse|4 0 0|tests/test_a.py|4 0 0
python -m pytest tests/test_a.py|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
python3 -m pytest tests/test_a.py|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
opsx vitest-queue 'pnpm vitest run a.test.ts'|vitest-pass.txt|PostToolUse|3 0 0|a.test.ts|3 0 0
pnpm vitest run a.test.ts|vitest-fail.txt|PostToolUseFailure|2 0 1|a.test.ts|2 0 1
bash tests/run.sh nomatch|runsh-none.txt|PostToolUse|0 0 0|-|-
pytest tests/test_a.py tests/test_b.py|pytest-wrapped.txt|PostToolUse|12 0 0|tests/test_a.py|10 0 0
pytest tests|pytest-rerun.txt|PostToolUse|3 0 0|tests/test_b.py|1 0 0
pytest tests|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
pytest|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
pytest -k slow tests/test_a.py|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
pytest -c pyproject.toml|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
pnpm vitest run --config vitest.config.ts|vitest-pass.txt|PostToolUse|3 0 0|a.test.ts|3 0 0
pytest --ignore tests/slow|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
pytest --cov src|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
pnpm vitest run ./a.test.ts|vitest-pass.txt|PostToolUse|3 0 0|a.test.ts|3 0 0
pnpm vitest run A.test.ts|vitest-pass.txt|PostToolUse|3 0 0|a.test.ts|3 0 0
pnpm vitest run a.test.ts:12|vitest-pass.txt|PostToolUse|3 0 0|a.test.ts|3 0 0
pytest -m e2e|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
pytest --cache-dir .pytest_cache|pytest-default.txt|PostToolUse|4 1 0|tests/test_a.py|4 1 0
pnpm exec vitest run a.test.ts|vitest-pass.txt|PostToolUse|3 0 0|a.test.ts|3 0 0
opsx vitest-queue 'pnpm exec vitest run a.test.ts'|vitest-pass.txt|PostToolUse|3 0 0|a.test.ts|3 0 0
EOF
# 檔名有大寫、篩選字小寫：比對兩邊都不分大小寫
sed 's/ a\.test\.ts/ src\/UserCard.test.ts/' "$F/vitest-pass.txt" > "$FX/vitest-usercard.txt"
n="$(lines "$J")"
hook "$R" PostToolUse 'pnpm vitest run usercard.test.ts' "$FX/vitest-usercard.txt" >/dev/null || fail "hook 退出非 0：大寫檔名"
assert_eq "$(lines "$J")" "$((n + 1))" "大寫檔名、小寫篩選字也要寫"
assert_eq "$(tail -n 1 "$J" | counts '.files["src/UserCard.test.ts"]')" "3 0 0" "src/UserCard.test.ts 的計數"
# vitest 印相對 project root 的路徑（實跑 ring0-dom 印 components/...）：換成 cwd 底下結尾相同的唯一一個檔
sed 's#✓ a\.test\.ts#✓ |ring0-dom| components/x.test.tsx#' "$F/vitest-pass.txt" > "$FX/vitest-project-root.txt"
n="$(lines "$J")"
hook "$R" PostToolUse 'pnpm vitest run --project ring0-dom apps/web/components/x.test.tsx' "$FX/vitest-project-root.txt" >/dev/null || fail "hook 退出非 0：project root 相對路徑"
assert_eq "$(lines "$J")" "$((n + 1))" "相對 project root 的路徑也要寫"
assert_eq "$(tail -n 1 "$J" | counts '.files["apps/web/components/x.test.tsx"]')" "3 0 0" "鍵換成相對 worktree 根的 apps/web/components/x.test.tsx"
# 結尾相同的檔有兩個：不猜，照原樣交給存在性檢查擋
printf ' ✓ dup.test.ts (2 tests) 1ms\n\n Test Files  1 passed (1)\n      Tests  2 passed (2)\n' > "$FX/vitest-dup.txt"
n="$(lines "$J")"
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pnpm vitest run' < "$FX/vitest-dup.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "同結尾兩個檔 add 退出 3"
assert_grep 'dup.test.ts' "$FX/err"
assert_grep '不存在或不在這次指令的範圍內' "$FX/err"
assert_eq "$(lines "$J")" "$n" "同結尾兩個檔不寫紀錄"
# run.sh 每個參數都是過濾字：兩個過濾字各命中一檔，兩檔都在範圍內；帶 tests/ 的完整檔名跟只寫檔名一樣
printf 'START fine\nPASS fine (0s)\nSTART hooks\nPASS hooks (0s)\n----\npass=2 fail=0 skip=0\n' > "$FX/runsh-two.txt"
printf 'START hooks\nPASS hooks (0s)\n----\npass=1 fail=0 skip=0\n' > "$FX/runsh-one.txt"
while IFS='|' read -r cmd fx want; do
  n="$(lines "$J")"
  rc=0; opsx test-record add --card demo-card --repo "$R" --cmd "$cmd" < "$FX/$fx" 2>"$FX/err" || rc=$?
  if [ "$want" = keep ]; then
    assert_eq "$rc" 0 "run.sh 範圍內要寫紀錄：${cmd}：$(cat "$FX/err")"
    assert_eq "$(lines "$J")" "$((n + 1))" "要多一筆紀錄：${cmd}"
  else
    assert_eq "$rc" 3 "run.sh 範圍外 add 退出 3：${cmd}"
    assert_grep '不存在或不在這次指令的範圍內' "$FX/err"
  fi
done <<'EOF'
bash tests/run.sh hooks fine|runsh-two.txt|keep
bash tests/run.sh hooks.test.sh fine.test.sh|runsh-two.txt|keep
bash tests/run.sh tests/hooks.test.sh|runsh-one.txt|keep
bash tests/run.sh hooks.test.sh|runsh-two.txt|drop
bash tests/run.sh tests/hooks.test.sh|runsh-two.txt|drop
EOF
# 從子資料夾跑、點開頭但不是 ./ 的篩選字：照原樣比對子字串，不換算成路徑
sed 's#packages/db/##' "$F/vitest-skipped.txt" > "$FX/vitest-skipped-sub.txt"
n="$(lines "$J")"
hook "$R/packages/db" PostToolUse 'pnpm vitest run .integration.test' "$FX/vitest-skipped-sub.txt" >/dev/null || fail "hook 退出非 0：子資料夾的點開頭篩選字"
assert_eq "$(lines "$J")" "$((n + 1))" "子資料夾的點開頭篩選字也要寫"
assert_eq "$(tail -n 1 "$J" | counts ".files[\"$V/record-visibility.integration.test.ts\"]")" "0 5 0" "子資料夾跑時 record-visibility 的計數"
# 絕對路徑的篩選字換成相對 worktree 根再比對
n="$(lines "$J")"
hook "$R" PostToolUse "pnpm vitest run $R/a.test.ts" "$F/vitest-pass.txt" >/dev/null || fail "hook 退出非 0：絕對路徑"
assert_eq "$(lines "$J")" "$((n + 1))" "絕對路徑的篩選字也要寫"
assert_eq "$(tail -n 1 "$J" | counts '.files["a.test.ts"]')" "3 0 0" "絕對路徑時 a.test.ts 的計數"
# vitest-queue 改寫時用 printf %q（反斜線跳脫空白），一樣認得
n="$(lines "$J")"
hook "$R" PostToolUse 'opsx vitest-queue pnpm\ vitest\ run\ a.test.ts' "$F/vitest-pass.txt" >/dev/null || fail "hook 退出非 0：%q 形式"
assert_eq "$(lines "$J")" "$((n + 1))" "printf %q 形式的 vitest-queue 也要寫"

# ---------- 認不出的輸出不寫紀錄 ----------
n="$(lines "$J")"
out="$(hook "$R" PostToolUseFailure 'pnpm vitest run a.test.ts' "$F/vitest-none.txt")" || fail "認不出的輸出 hook 不能報錯"
# 測試指令認得、輸出認不得：當下告訴 agent 沒記到（design D38）
printf '%s' "$out" | grep -q '這次沒記到，要前景單獨跑' || fail "認不出的輸出要提醒沒記到：$out"
assert_eq "$(lines "$J")" "$n" "認不出的輸出不寫紀錄"
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pnpm vitest run a.test.ts' < "$F/vitest-none.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "add 認不出輸出退出 3"
assert_grep '不認得' "$FX/err"
assert_eq "$(lines "$J")" "$n" "add 認不出也不寫"

# ---------- 每檔加總對不上總數，不寫紀錄：測試印出的假檔行不能讓別的檔變綠 ----------
n="$(lines "$J")"
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pnpm vitest run a.test.ts' < "$F/vitest-fake-file.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "加總對不上 add 退出 3"
assert_grep '每檔加總 7' "$FX/err"
assert_grep '總數 2' "$FX/err"
# 分項也印出來，才看得出是哪一類對不上
assert_grep 'passed 7、skipped 0、failed 0' "$FX/err"
assert_grep 'passed 2、skipped 0、failed 0' "$FX/err"
assert_eq "$(lines "$J")" "$n" "加總對不上不寫紀錄"
out="$(hook "$R" PostToolUse 'pnpm vitest run a.test.ts' "$F/vitest-fake-file.txt")" || fail "加總對不上 hook 不能報錯"
printf '%s' "$out" | grep -q '每檔加總 7' || fail "加總對不上要把數字告訴 agent：$out"
assert_eq "$(lines "$J")" "$n" "hook 遇到加總對不上也不寫"
# pytest 的 deselected 只在總結行：兩個檔以上也要對得上，每個檔照舊算有案例沒跑
printf 'tests/test_a.py ..                 [ 50%%]\ntests/test_b.py ..                 [100%%]\n\n======= 4 passed, 3 deselected in 0.02s =======\n' > "$FX/desel2.txt"
opsx test-record add --card demo-card --repo "$R" --cmd 'pytest tests/test_a.py tests/test_b.py -m "not db"' < "$FX/desel2.txt" || fail "兩個檔加 deselected 要寫得出紀錄"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_b.py"]')" "2 3 0" "deselected 照舊加到每個檔"

# ---------- 紀錄裡有不存在或範圍外的檔，不寫紀錄：真行不在時，假檔行補上的數字對照擋不住 ----------
while IFS='|' read -r cmd fx file; do
  n="$(lines "$J")"
  rc=0; opsx test-record add --card demo-card --repo "$R" --cmd "$cmd" < "$F/$fx" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 3 "範圍外或不存在的檔 add 退出 3：$cmd $fx"
  grep -qF "$file" "$FX/err" || fail "訊息要寫出 ${file}：$cmd $fx → $(cat "$FX/err")"
  assert_grep '不存在或不在這次指令的範圍內' "$FX/err"
  assert_eq "$(lines "$J")" "$n" "範圍外或不存在的檔不寫紀錄：$cmd $fx"
done <<'EOF'
pytest -q -s tests/test_a.py|pytest-qs-fake.txt|tests/test_never.py
pytest -s tests/test_a.py|pytest-s-fake.txt|tests/test_never.py
pnpm vitest run --reporter=dot a.test.ts|vitest-dot-fake.txt|src/never2.test.ts
pytest -q -s tests/test_a.py|pytest-qs-fake-b.txt|tests/test_b.py
pnpm vitest run --reporter=dot a.test.ts|vitest-dot-fake-b.txt|b.test.ts
pytest -q -s|pytest-qs-fake.txt|tests/test_never.py
pnpm vitest run --reporter=dot|vitest-dot-fake.txt|src/never2.test.ts
bash tests/run.sh|runsh-fake-never.txt|never
bash tests/run.sh hooks|runsh-fake-fine.txt|fine
bash tests/run.sh hooks nomatch|runsh-fake-fine.txt|fine
bash tests/run.sh hooks /ine.test|runsh-fake-fine.txt|fine
EOF
# hook 把原因原樣交給 agent，不叫它前景重跑同一條指令
n="$(lines "$J")"
out="$(hook "$R" PostToolUse 'pytest -q -s tests/test_a.py' "$F/pytest-qs-fake.txt")" || fail "範圍外 hook 不能報錯"
printf '%s' "$out" | grep -qF 'tests/test_never.py' || fail "hook 要把檔名告訴 agent：$out"
printf '%s' "$out" | grep -q '不存在或不在這次指令的範圍內' || fail "hook 要把原因告訴 agent：$out"
! printf '%s' "$out" | grep -q '要前景單獨跑同一條測試指令' || fail "範圍外不是重跑能解的：$out"
assert_eq "$(lines "$J")" "$n" "hook 遇到範圍外的檔也不寫"

# ---------- hook 只讀 stdout：stderr 的假檔行與假總結行不算 ----------
printf ' ✓ b.test.ts (5 tests)\n      Tests  8 passed (8)\n' > "$FX/fake-stderr.txt"
n="$(lines "$J")"
hook "$R" PostToolUse 'pnpm vitest run' "$F/vitest-pass.txt" "$FX/fake-stderr.txt" >/dev/null || fail "stderr 有假行 hook 不能報錯"
assert_eq "$(lines "$J")" "$((n + 1))" "stdout 的真結果照寫"
assert_eq "$(tail -n 1 "$J" | counts .totals)" "3 0 0" "總數只從 stdout 取"
assert_eq "$(tail -n 1 "$J" | jq -c '.files | keys')" '["a.test.ts"]' "stderr 的假檔行不算"
# stderr 只有測試自己印的雜訊：stdout 的結果照寫
printf 'stderr | a.test.ts > a\nboom\n' > "$FX/noise-stderr.txt"
n="$(lines "$J")"
hook "$R" PostToolUse 'pnpm vitest run a.test.ts' "$F/vitest-pass.txt" "$FX/noise-stderr.txt" >/dev/null || fail "stderr 有雜訊 hook 不能報錯"
assert_eq "$(lines "$J")" "$((n + 1))" "stderr 有雜訊照寫"
assert_eq "$(tail -n 1 "$J" | counts '.files["a.test.ts"]')" "3 0 0" "stderr 有雜訊時 a.test.ts 的計數"

# ---------- vitest 的總數只取最後一行讀得出數字的 Tests：真總結行永遠最後印 ----------
# 測試印出 Tests 開頭的句子：前面的被真總結行蓋掉，後面的（teardown）跳過
printf 'Tests for user module start\n' > "$FX/vitest-sentence.txt"
cat "$F/vitest-pass.txt" >> "$FX/vitest-sentence.txt"
printf 'Tests done, cleaning up\n' >> "$FX/vitest-sentence.txt"
n="$(lines "$J")"
opsx test-record add --card demo-card --repo "$R" --cmd 'pnpm vitest run a.test.ts' < "$FX/vitest-sentence.txt" || fail "Tests 開頭的句子不能讓輸出變成認不得"
assert_eq "$(lines "$J")" "$((n + 1))" "Tests 開頭的句子照寫"
assert_eq "$(tail -n 1 "$J" | counts .totals)" "3 0 0" "總數是真總結行"
assert_eq "$(tail -n 1 "$J" | counts '.files["a.test.ts"]')" "3 0 0" "a.test.ts 的計數"
# ---------- 兩行以上總結行整次拒收，不管假的印在真的之前或之後（D7）----------
# 測試用 console.log 在 stdout 印一對假檔行與假 Tests 行（真總結之前）
printf 'stdout | a.test.ts > one\n ✓ b.test.ts (4 tests)\n      Tests  4 passed (4)\n' > "$FX/vitest-fake-pair.txt"
cat "$F/vitest-pass.txt" >> "$FX/vitest-fake-pair.txt"
# teardown 在真總結之後印一對假檔行與假 Tests 行，每檔加總 3+2=5 對得上
printf 'test("n", () => {})\n' > "$R/never.test.ts"
cp "$F/vitest-pass.txt" "$FX/vitest-fake-after.txt"
printf ' ✓ never.test.ts (2 tests)\n      Tests  5 passed (5)\n' >> "$FX/vitest-fake-after.txt"
# 真總結行的字認不得，前面有假 Tests 行：不能退回用假的那行
printf ' ✓ never.test.ts (3 tests)\n      Tests  3 passed (3)\n ✓ a.test.ts (3 tests)\n      Tests  3 weird (3)\n' > "$FX/vitest-weird-real.txt"
# monorepo 一條指令印兩段結果：已知缺口，每個 package 單獨跑
printf ' ✓ a.test.ts (3 tests) 4ms\n\n      Tests  3 passed (3)\n\n ✓ b.test.ts (2 tests) 2ms\n\n      Tests  2 passed (2)\n' > "$FX/vitest-twice.txt"
# pytest：atexit 在真總結之後印假檔行與假總結行
printf 'tests/test_a.py ..                 [100%%]\n\n======= 2 passed in 0.03s =======\ntests/test_b.py ..\n2 passed in 0.01s\n' > "$FX/pytest-twice.txt"
while IFS='|' read -r cmd fx; do
  n="$(lines "$J")"
  rc=0; opsx test-record add --card demo-card --repo "$R" --cmd "$cmd" < "$fx" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 3 "兩行總結行 add 退出 3：$fx"
  grep -q '2 行總結行' "$FX/err" || fail "訊息要寫出 2 行總結行：$fx → $(cat "$FX/err")"
  assert_eq "$(lines "$J")" "$n" "兩行總結行不寫紀錄：$fx"
done <<EOF
pnpm vitest run|$FX/vitest-fake-pair.txt
pnpm vitest run|$FX/vitest-fake-after.txt
pnpm vitest run|$FX/vitest-weird-real.txt
pnpm test|$FX/vitest-twice.txt
pytest tests|$FX/pytest-twice.txt
EOF
rm -f "$R/never.test.ts"
# 以秒數結尾、讀不出數字的句子不是總結行
printf 'tests/test_a.py setup done in 0.5s\ntests/test_a.py ..\n2 passed in 0.01s\n' > "$FX/pytest-sentence.txt"
n="$(lines "$J")"
opsx test-record add --card demo-card --repo "$R" --cmd 'pytest -s tests/test_a.py' < "$FX/pytest-sentence.txt" 2>"$FX/err" || fail "秒數結尾的句子不能擋：$(cat "$FX/err")"
assert_eq "$(lines "$J")" "$((n + 1))" "秒數結尾的句子照寫"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_a.py"]')" "2 0 0" "秒數結尾的句子時 tests/test_a.py 的計數"
# 以失敗結束的執行有兩行總結：照寫紅紀錄，蓋掉較舊的綠
printf 'tests/test_a.py .F                 [100%%]\n\n======= 1 failed, 1 passed in 0.02s =======\n2 passed in 0.01s\n' > "$FX/pytest-twice-fail.txt"
n="$(lines "$J")"
hook "$R" PostToolUseFailure 'pytest tests/test_a.py' "$FX/pytest-twice-fail.txt" >/dev/null || fail "失敗的兩行總結 hook 報錯"
assert_eq "$(lines "$J")" "$((n + 1))" "失敗的執行有兩行總結照寫"
assert_eq "$(tail -n 1 "$J" | jq -r .run_failed)" true "失敗的兩行總結帶 run_failed"
assert_eq "$(verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" red "失敗的兩行總結讓 tests/test_a.py 判紅"
# 貼回的輸出沒有結束碼：看得到失敗又有兩行總結時照寫，整筆標 run_failed，蓋掉較舊的綠（D10）
hook "$R" PostToolUse 'pnpm vitest run a.test.ts' "$F/vitest-pass.txt" >/dev/null || fail "hook 報錯"
assert_eq "$(verdict demo-card --repo "$R" a.test.ts | cut -f2)" green "前提：a.test.ts 綠"
printf '$ pnpm vitest run a.test.ts\n ✓ a.test.ts (3 tests) 4ms\n      Tests  3 passed (3)\n × a.test.ts (3 tests | 1 failed) 4ms\n      Tests  1 failed | 2 passed (3)\n' > "$FX/answer-fail-twice.txt"
n="$(lines "$J")"
opsx test-record add --source answer --card demo-card --repo "$R" --cmd 'pnpm vitest run a.test.ts' < "$FX/answer-fail-twice.txt" 2>"$FX/err" || fail "貼回看得到失敗的兩行總結要照寫：$(cat "$FX/err")"
assert_eq "$(lines "$J")" "$((n + 1))" "貼回看得到失敗的兩行總結照寫"
assert_eq "$(tail -n 1 "$J" | jq -r .run_failed)" true "貼回看得到失敗的兩行總結帶 run_failed"
assert_eq "$(verdict demo-card --repo "$R" a.test.ts | cut -f2)" red "貼回看得到失敗的兩行總結蓋掉較舊的綠"
# hook 帶得到結束碼：exit 0 的輸出裡測試印出失敗的檔行與總結，照舊整次拒收，原因交給 agent，不判紅（D10 只限貼回）
printf ' ✓ a.test.ts (3 tests) 4ms\n × other.test.ts (1 test | 1 failed) 1ms\n      Tests  1 failed (1)\n      Tests  3 passed (3)\n' > "$FX/hook-fail-twice.txt"
n="$(lines "$J")"
out="$(hook "$R" PostToolUse 'pnpm vitest run a.test.ts' "$FX/hook-fail-twice.txt")" || fail "hook 報錯：exit 0 看得到失敗的兩行總結"
assert_eq "$(lines "$J")" "$n" "hook exit 0 看得到失敗的兩行總結不寫紀錄"
printf '%s' "$out" | grep -q '2 行總結行' || fail "hook exit 0 看得到失敗的兩行總結要告訴 agent：$out"
# 全通過的兩行總結貼回照舊退出 3，不寫紀錄
printf '$ pnpm vitest run a.test.ts\n ✓ a.test.ts (3 tests) 4ms\n      Tests  3 passed (3)\n      Tests  3 passed (3)\n' > "$FX/answer-pass-twice.txt"
n="$(lines "$J")"
rc=0; opsx test-record add --source answer --card demo-card --repo "$R" --cmd 'pnpm vitest run a.test.ts' < "$FX/answer-pass-twice.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "全通過的兩行總結貼回退出 3"
assert_eq "$(lines "$J")" "$n" "全通過的兩行總結貼回不寫紀錄"
# hook 把總結行過多的原因交給 agent
cp "$F/vitest-pass.txt" "$FX/vitest-extra-total.txt"
printf '      Tests  5 passed (5)\n' >> "$FX/vitest-extra-total.txt"
out="$(hook "$R" PostToolUse 'pnpm vitest run' "$FX/vitest-extra-total.txt")" || fail "總結行過多 hook 不能報錯"
printf '%s' "$out" | grep -q '這次沒記到' || fail "hook 要說這次沒記到：$out"
printf '%s' "$out" | grep -q '2 行總結行' || fail "hook 要把總結行數告訴 agent：$out"
out="$(hook "$R" PostToolUse 'pnpm vitest run a.test.ts' "$F/vitest-pass.txt")" || fail "hook 報錯"
assert_eq "$out" "" "一行總結的正常輸出 hook 不出聲"

# ---------- 輸出讀不出任何檔，不寫紀錄（hook 與 answer 兩個來源）----------
n="$(lines "$J")"
out="$(hook "$R" PostToolUse 'pytest -q' "$F/pytest-q.txt")" || fail "讀不出檔 hook 不能報錯"
printf '%s' "$out" | grep -q '輸出沒有每檔結果，換成會印每檔一行的輸出格式（pytest 去掉 -q、vitest 用預設 reporter），或帶上測試檔路徑重跑' || fail "讀不出檔要告訴 agent 怎麼重跑：$out"
assert_eq "$(lines "$J")" "$n" "hook 讀不出檔不寫"
rc=0; opsx test-record add --source hook --card demo-card --repo "$R" --cmd 'pytest -q' < "$F/pytest-q.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "讀不出檔 add 退出 3"
assert_grep '輸出沒有每檔結果，換成會印每檔一行的輸出格式（pytest 去掉 -q、vitest 用預設 reporter），或帶上測試檔路徑重跑' "$FX/err"
assert_eq "$(lines "$J")" "$n" "讀不出檔不寫"
# answer 的建議裡取不到測試指令：不知道跑的範圍，只記總數，告訴 agent 不算任何檔（D5、D4）
rc=0; opsx test-record add --source answer --card demo-card --repo "$R" --cmd '請在沙盒外跑，把輸出貼回' < "$F/pytest-q.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 0 "answer 取不到指令照寫：$(cat "$FX/err")"
assert_eq "$(lines "$J")" "$((n + 1))" "answer 取不到指令也寫一筆"
assert_eq "$(tail -n 1 "$J" | jq '.files | length')" 0 "answer 取不到指令不寫每檔紀錄"
assert_grep '不算任何檔' "$FX/err"
n="$(lines "$J")"
# 只有 pytest 的 :: 是挑案例跑；vitest 的 -t 裡出現 :: 不算，沒有每檔結果一樣不寫
printf '\n      Tests  3 passed (3)\n' > "$FX/vitest-dot.txt"
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd "pnpm vitest run --reporter=dot -t 'Foo::bar'" < "$FX/vitest-dot.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "vitest 帶 :: 沒有每檔結果要退出 3"
assert_grep '輸出沒有每檔結果' "$FX/err"
assert_eq "$(lines "$J")" "$n" "vitest 帶 :: 沒有每檔結果不寫"
# 用 vitest 精簡輸出的 agent 也要拿到它用得上的修法，不能只叫它去掉指令裡沒有的 -q
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pnpm vitest run --reporter=dot a.test.ts' < "$FX/vitest-dot.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "vitest dot 沒有每檔結果要退出 3"
assert_grep 'vitest 用預設 reporter' "$FX/err"
assert_eq "$(lines "$J")" "$n" "vitest dot 沒有每檔結果不寫"

# ---------- pytest subtests：u 不算案例，- 與 y 算 skipped，總結行的 subtests passed 不算（D1、D8）----------
# 預設 verbosity 下失敗的 subtest 印 u，母案例印 F，總結行把 u 也算進 failed：每檔加總對不上，失敗的執行照寫成紅
printf 'test_sub.py uF.                    [ 75%%]\ntest_subok.py .                    [100%%]\n\n======= 2 failed, 2 passed in 0.02s =======\n' > "$FX/sub-fail.txt"
n="$(lines "$J")"
hook "$R" PostToolUseFailure 'pytest test_sub.py test_subok.py' "$FX/sub-fail.txt" >/dev/null || fail "subtest 失敗 hook 報錯"
assert_eq "$(lines "$J")" "$((n + 1))" "subtest 失敗的執行要寫紀錄"
tail -n 1 "$J" | jq -e '.files["test_sub.py"]' >/dev/null || fail "紀錄裡要有 test_sub.py：$(tail -n 1 "$J")"
assert_eq "$(verdict demo-card --repo "$R" test_sub.py | cut -f2)" red "subtest 失敗的檔判紅"
while IFS='|' read -r progress summary p s; do
  printf '%s                    [100%%]\n\n%s\n' "$progress" "$summary" > "$FX/subok.txt"
  n="$(lines "$J")"
  out="$(hook "$R" PostToolUse 'pytest -q test_subok.py' "$FX/subok.txt")" || fail "hook 報錯：$progress"
  assert_eq "$(lines "$J")" "$((n + 1))" "subtests 輸出要寫紀錄：$progress / $summary → $out"
  assert_eq "$(tail -n 1 "$J" | counts '.files["test_subok.py"]')" "$p $s 0" "test_subok.py 的計數：$progress / $summary"
done <<'EOF'
test_subok.py uu.|1 passed, 2 subtests passed in 0.00s|1|0
test_subok.py u-.|1 passed, 1 skipped, 1 subtests passed in 0.00s|1|1
test_subok.py y.|1 passed, 1 xfailed in 0.00s|1|1
test_subok.py -.|1 passed, 1 subtests skipped in 0.00s|1|1
EOF
# 總結行的 subtests failed 也認得：失敗的執行照寫（design D11）
printf 'test_subok.py F                    [100%%]\n\n======= 1 failed, 1 subtests failed in 0.01s =======\n' > "$FX/subfailed.txt"
n="$(lines "$J")"
hook "$R" PostToolUseFailure 'pytest test_subok.py' "$FX/subfailed.txt" >/dev/null || fail "subtests failed hook 報錯"
assert_eq "$(lines "$J")" "$((n + 1))" "總結行有 subtests failed 也要寫紀錄"
assert_eq "$(verdict demo-card --repo "$R" test_subok.py | cut -f2)" red "subtests failed 的檔判紅"
# pytest 9.0.3 實跑的 subtests 輸出（預設 verbosity 與 -q），subtest 失敗都判紅
while IFS='|' read -r cmd fx; do
  n="$(lines "$J")"
  hook "$R" PostToolUseFailure "$cmd" "$F/$fx" >/dev/null || fail "hook 報錯：$fx"
  assert_eq "$(lines "$J")" "$((n + 1))" "實跑輸出要寫紀錄：$fx"
  assert_eq "$(verdict demo-card --repo "$R" test_sub.py | cut -f2)" red "實跑 subtest 失敗判紅：$fx"
done <<'EOF'
pytest test_sub.py|pytest-subtests-default.txt
pytest -q test_sub.py|pytest-subtests-q.txt
EOF
# 單檔指令的輸出有檔行形狀的行卻解析不出檔：不是 -q 格式，不用總數補給那個檔（D3）
printf 'tests/test_a.py .Q\n\n======= 2 passed in 0.01s =======\n' > "$FX/badchar.txt"
printf 'tests/test_other.py printed by a test\n..                                 [100%%]\n2 passed in 0.01s\n' > "$FX/qs-printed.txt"
while IFS='|' read -r cmd fx; do
  n="$(lines "$J")"
  out="$(hook "$R" PostToolUse "$cmd" "$fx")" || fail "hook 報錯：$cmd"
  printf '%s' "$out" | grep -q '沒有每檔結果' || fail "有檔行形狀的行卻解析不出檔要告訴 agent：$cmd → $out"
  rc=0; opsx test-record add --source hook --card demo-card --repo "$R" --cmd "$cmd" < "$fx" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 3 "有檔行形狀的行卻解析不出檔 add 退出 3：$cmd"
  assert_grep '沒有每檔結果' "$FX/err"
  assert_eq "$(lines "$J")" "$n" "有檔行形狀的行卻解析不出檔不寫紀錄：$cmd"
  [ "$(verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" != green ] || fail "不能讓 tests/test_a.py 變綠：$cmd"
done <<EOF
pytest tests/test_a.py|$FX/badchar.txt
pytest -q -s tests/test_a.py|$FX/qs-printed.txt
EOF
# 同樣的輸出有失敗時照舊補給那個檔，只會記紅：失敗的執行不能讓同內容較舊的綠留下（D2、D3）
printf 'tests/test_a.py ..\n\n======= 2 passed in 0.01s =======\n' > "$FX/a-green-pre.txt"
printf 'tests/test_a.py .FQ\n\n======= 1 failed, 1 passed in 0.01s =======\n' > "$FX/badchar-fail.txt"
printf '.F                                 [100%%]\napp.py loaded\n1 failed, 1 passed in 0.01s\n' > "$FX/qs-printed-fail.txt"
while IFS='|' read -r cmd fx; do
  hook "$R" PostToolUse 'pytest tests/test_a.py' "$FX/a-green-pre.txt" >/dev/null || fail "前提的綠紀錄 hook 報錯"
  assert_eq "$(verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" green "前提：tests/test_a.py 綠：$cmd"
  n="$(lines "$J")"
  hook "$R" PostToolUseFailure "$cmd" "$fx" >/dev/null || fail "hook 報錯：$cmd"
  assert_eq "$(lines "$J")" "$((n + 1))" "失敗的輸出帶檔行形狀的行也要寫紀錄：$cmd"
  assert_eq "$(verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" red "失敗的輸出讓 tests/test_a.py 判紅：$cmd"
done <<EOF
pytest tests/test_a.py|$FX/badchar-fail.txt
pytest -q -s tests/test_a.py|$FX/qs-printed-fail.txt
EOF
# 真的 -q 單檔輸出照舊把總數補給那個檔；-q 失敗時的 traceback 行與短摘要不算檔行
printf '....  [100%%]\n4 passed in 0.01s\n' > "$FX/q-only.txt"
printf '.F  [100%%]\n=================================== FAILURES ===================================\n___________________________________ test_b ___________________________________\n\n    def test_b():\n>       assert False\nE       assert False\n\ntests/test_a.py:5: AssertionError\n=========================== short test summary info ============================\nFAILED tests/test_a.py::test_b\n1 failed, 1 passed in 0.01s\n' > "$FX/q-fail.txt"
# pytest-cov 的表格行（路徑後面是數字欄和百分比）不是檔行，-q 單檔照舊補
printf '....  [100%%]\n\n---------- coverage: platform darwin, python 3.12.4-final-0 ----------\nName              Stmts   Miss  Cover   Missing\n-----------------------------------------------\nsrc/app.py           10      2    80%%   5-6\ntests/test_a.py       8      0   100%%\n-----------------------------------------------\nTOTAL                18      2    89%%\n\n4 passed in 0.01s\n' > "$FX/q-cov.txt"
printf '.F  [100%%]\n\n---------- coverage: platform darwin, python 3.12.4-final-0 ----------\nName              Stmts   Miss  Cover\n-------------------------------------\nsrc/app.py           10      0   100%%\n-------------------------------------\nTOTAL                10      0   100%%\n\n1 failed, 1 passed in 0.01s\n' > "$FX/q-cov-fail.txt"
# -v 的案例行（檔::案例）不是檔行，參數 id 裡有 .py 加空白也一樣
printf 'tests/test_a.py::test_x[a.py b] PASSED                    [ 50%%]\ntests/test_a.py::test_y PASSED                            [100%%]\n\n======= 2 passed in 0.01s =======\n' > "$FX/v-id.txt"
while IFS='|' read -r event cmd fx want verdict_want; do
  n="$(lines "$J")"
  hook "$R" "$event" "$cmd" "$fx" >/dev/null || fail "hook 報錯：$cmd"
  assert_eq "$(lines "$J")" "$((n + 1))" "-q 單檔輸出要寫紀錄：$cmd $fx"
  assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_a.py"]')" "$want" "tests/test_a.py 的計數：$cmd $fx"
  assert_eq "$(verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" "$verdict_want" "tests/test_a.py 的判定：$cmd $fx"
done <<EOF
PostToolUse|pytest -q tests/test_a.py|$FX/q-only.txt|4 0 0|green
PostToolUse|pytest tests/test_a.py|$FX/q-only.txt|4 0 0|green
PostToolUseFailure|pytest -q tests/test_a.py|$FX/q-fail.txt|1 0 1|red
PostToolUse|pytest -q --cov=src tests/test_a.py|$FX/q-cov.txt|4 0 0|green
PostToolUseFailure|pytest -q --cov=src tests/test_a.py|$FX/q-cov-fail.txt|1 0 1|red
PostToolUse|pytest -v tests/test_a.py|$FX/v-id.txt|2 0 0|green
EOF

# ---------- 沒有每檔結果的紀錄照寫、退出 0，hook 告訴 agent 不算任何檔（D4）----------
printf 'tests/test_a.py .                  [100%%]\n\n======= 1 passed in 0.01s =======\n' > "$FX/one-file.txt"
printf '.                                  [100%%]\n\n======= 1 passed in 0.01s =======\n' > "$FX/one-node.txt"
while IFS='|' read -r cmd fx; do
  n="$(lines "$J")"
  out="$(hook "$R" PostToolUse "$cmd" "$fx")" || fail "hook 報錯：$cmd"
  assert_eq "$(lines "$J")" "$((n + 1))" "只有總數照寫：$cmd"
  printf '%s' "$out" | grep -q '不算任何檔' || fail "agent 要收到不算任何檔：$cmd → $out"
done <<EOF
pytest tests/test_a.py::test_one|$FX/one-node.txt
bash tests/run.sh nomatch|$F/runsh-none.txt
EOF
out="$(hook "$R" PostToolUse 'pytest tests/test_a.py' "$FX/one-file.txt")" || fail "hook 報錯：有每檔結果"
assert_eq "$out" "" "有每檔結果的紀錄不提醒"

# ---------- pytest 整檔在載入時被跳過的檔：-rs 的 SKIPPED 行記成 skipped，沒加 -rs 時提醒（module-skip D1、D4）----------
# 邊界列排第一：tests/test_ok.py 這時還沒有任何紀錄，才看得出它是 missing
while IFS='|' read -r cmd fx skipped other owant; do
  n="$(lines "$J")"
  out="$(hook "$R" PostToolUse "$cmd" "$F/$fx")" || fail "hook 報錯：$cmd"
  assert_eq "$(lines "$J")" "$((n + 1))" "整檔跳過的輸出要寫紀錄：$cmd"
  assert_eq "$(verdict demo-card --repo "$R" "$skipped" | cut -f2-)" "red	skipped 1" "整檔跳過的檔判 red skipped 1：$cmd $skipped"
  assert_eq "$(verdict demo-card --repo "$R" "$other" | cut -f2-)" "$owant" "其他檔的判定：$cmd $other"
  assert_eq "$out" "" "SKIPPED 行認全了就不提醒：$cmd"
done <<'EOF'
pytest -rs -k "not test_ok" tests|pytest-modskip-desel.txt|tests/test_skipmod.py|tests/test_ok.py|missing	沒有跑在目前內容上的紀錄
pytest -rs tests|pytest-modskip-rs.txt|tests/test_skipmod.py|tests/test_ok.py|green	passed 1
pytest -ra tests|pytest-modskip-rs.txt|tests/test_importskip.py|tests/test_ok.py|green	passed 1
EOF
# 沒加 -rs：看不出是哪個檔，照寫、退出 0，agent 收到要加 -rs 重跑
while IFS='|' read -r fx file want; do
  n="$(lines "$J")"
  rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest tests' < "$F/$fx" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 0 "沒加 -rs 照寫、退出 0：$fx"
  assert_grep '整檔跳過' "$FX/err"
  assert_grep '-rs' "$FX/err"
  out="$(hook "$R" PostToolUse 'pytest tests' "$F/$fx")" || fail "hook 報錯：$fx"
  assert_eq "$(lines "$J")" "$((n + 2))" "add 與 hook 各寫一筆：$fx"
  printf '%s' "$out" | grep -q '整檔跳過' || fail "agent 要收到整檔跳過：$fx → $out"
  printf '%s' "$out" | grep -q -- '-rs' || fail "agent 要收到加 -rs：$fx → $out"
  assert_eq "$(tail -n 1 "$J" | counts ".files[\"$file\"]")" "$want" "$file 的計數：$fx"
done <<'EOF'
pytest-modskip-nors.txt|tests/test_ok.py|1 0 0
pytest-modskip.txt|tests/test_a.py|3 0 0
EOF
assert_eq "$(verdict demo-card --repo "$R" tests/test_ok.py | cut -f2-)" "green	passed 1" "沒加 -rs 時會過的檔照樣判綠"
# 案例層級的 skip：路徑在檔行裡，已經算過，不重複算，也不提醒
n="$(lines "$J")"
out="$(hook "$R" PostToolUse 'pytest -rs tests/test_a.py' "$F/pytest-caseskip-rs.txt")" || fail "hook 報錯：案例層級 skip"
assert_eq "$(lines "$J")" "$((n + 1))" "案例層級 skip 要寫紀錄"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_a.py"]')" "1 1 0" "案例層級 skip 不重複算"
assert_eq "$(tail -n 1 "$J" | jq '.files | length')" 1 "案例層級 skip 不多記檔"
assert_eq "$out" "" "案例層級 skip 不提醒整檔跳過"
# 沒有整檔跳過：不提醒
printf 'collected 2 items\n\ntests/test_ok.py .                 [ 50%%]\ntests/test_a.py .                  [100%%]\n\n======= 2 passed in 0.01s =======\n' > "$FX/no-modskip.txt"
opsx test-record add --card demo-card --repo "$R" --cmd 'pytest tests' < "$FX/no-modskip.txt" 2>"$FX/err" || fail "沒有整檔跳過要寫得出紀錄"
assert_eq "$(cat "$FX/err")" "" "沒有整檔跳過不提醒"
# skip 由 helper 模組觸發（pytest 9.0.3 實跑）：SKIPPED 行印 helper 的路徑，helper 不是被跳過的測試檔。
# 同一次有整檔跳過的檔、檔行裡的檔的案例層級 skip、helper 裡的案例層級 skip：只有整檔跳過的檔補進紀錄，其他照檔行算
n="$(lines "$J")"
out="$(hook "$R" PostToolUse 'pytest -rs tests' "$F/pytest-helperskip-mixed-rs.txt")" || fail "hook 報錯：helper 案例 skip 混整檔跳過"
assert_eq "$(lines "$J")" "$((n + 1))" "helper 案例 skip 混整檔跳過要寫紀錄"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_skipmod.py"]')" "0 1 0" "整檔跳過的檔記成 skipped 1"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_a.py"]')" "1 1 0" "檔行裡的案例層級 skip 不重複算"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_viahelper.py"]')" "0 1 0" "helper 裡的案例 skip 照檔行算給呼叫它的檔"
tail -n 1 "$J" | jq -e '.files["tests/helpers.py"] == null' >/dev/null || fail "helpers.py 不是測試檔，不能記成 skipped：$(tail -n 1 "$J")"
assert_eq "$out" "" "helper 案例 skip 混整檔跳過不提醒"
# 整檔跳過對不出是哪個檔時，提醒看這次輸出有沒有 SKIPPED 行，不看指令參數（D5、D7）：
# 有就照實說對不出、不叫人重跑；沒有才叫人加 -rs。-xrs 連寫看參數認不出，指令帶 -rs 但輸出沒有 SKIPPED 行是被別的設定蓋掉
while IFS='|' read -r cmd fx want nowant; do
  n="$(lines "$J")"
  rc=0; opsx test-record add --card demo-card --repo "$R" --cmd "$cmd" < "$F/$fx" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 0 "helper 觸發的整檔跳過照寫、退出 0：$cmd ${fx}：$(cat "$FX/err")"
  assert_eq "$(lines "$J")" "$((n + 1))" "helper 觸發的整檔跳過要寫紀錄：$cmd $fx"
  assert_eq "$(tail -n 1 "$J" | jq -c '.files | keys')" '["tests/test_ok.py"]' "helper 不記成檔：$cmd $fx"
  assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_ok.py"]')" "1 0 0" "會過的檔照算：$cmd $fx"
  assert_grep '整檔跳過' "$FX/err"
  assert_grep "$want" "$FX/err"
  assert_not_grep "$nowant" "$FX/err"
  assert_not_grep '別的模組' "$FX/err"
done <<'EOF'
pytest -rs tests|pytest-helper-modskip-rs.txt|對不出|加 -rs
pytest -r s tests|pytest-helper-modskip-rs.txt|對不出|加 -rs
pytest -ra tests|pytest-helper-modskip-rs.txt|對不出|加 -rs
pytest -xrs tests|pytest-helper-modskip-rs.txt|對不出|加 -rs
pytest tests|pytest-helper-modskip-rs.txt|對不出|加 -rs
pytest -rs tests|pytest-srchelper-modskip-rs.txt|對不出|加 -rs
pytest tests|pytest-modskip-nors.txt|加 -rs|對不出
pytest -rs tests|pytest-modskip-nors.txt|加 -rs|對不出
EOF
assert_eq "$(verdict demo-card --repo "$R" tests/test_ok.py | cut -f2-)" "green	passed 1" "helper 觸發整檔跳過時會過的檔照樣判綠"
out="$(hook "$R" PostToolUse 'pytest -rs tests' "$F/pytest-helper-modskip-rs.txt")" || fail "hook 報錯：helper 觸發的整檔跳過"
printf '%s' "$out" | grep -q '對不出' || fail "agent 要收到對不出是哪個檔：$out"
# -v 沒有檔行：只有 SKIPPED 行補進來的檔對不上總數時，照舊說沒有每檔結果，不說假檔行
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest -v -rs tests/test_ok.py tests/test_skipmod.py' < "$F/pytest-modskip-verbose-rs.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "-v -rs 沒有檔行不寫紀錄"
assert_grep '沒有每檔結果' "$FX/err"
assert_not_grep '對不上' "$FX/err"
# -v 的標頭是 collecting ... collected：照樣取得到 K，整次只有整檔跳過的檔時寫得出紀錄
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest -v -rs tests' < "$F/pytest-allskip-verbose-rs.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 0 "-v -rs 只有整檔跳過的檔要寫紀錄：$(cat "$FX/err")"
assert_eq "$(tail -n 1 "$J" | jq -c '.files | keys')" '["tests/test_importskip.py","tests/test_skipmod.py"]' "-v -rs 整檔跳過的檔都記上"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_skipmod.py"]')" "0 1 0" "-v -rs 整檔跳過的檔記成 skipped 1"
assert_eq "$(cat "$FX/err")" "" "-v -rs 整檔跳過的檔都認得就不提醒"
# 整次只有整檔跳過的檔、沒加 -rs：沒有每檔結果，原因是整檔跳過，叫人加 -rs，不叫人去掉 -q
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest tests' < "$F/pytest-allskip-nors.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "只有整檔跳過、沒加 -rs 不寫紀錄"
assert_grep '整檔跳過' "$FX/err"
assert_grep '加 -rs' "$FX/err"
assert_not_grep '去掉 -q' "$FX/err"
out="$(hook "$R" PostToolUse 'pytest tests' "$F/pytest-allskip-nors.txt")" || fail "hook 報錯：只有整檔跳過"
printf '%s' "$out" | grep -q '加 -rs' || fail "agent 要收到加 -rs：$out"
# 取名 test_*.py 的 helper 在函式裡 skip 是案例層級的 skip，不是整檔跳過；模組層 if 裡的 skip 照算整檔跳過
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest -rs tests' < "$F/pytest-testnamed-helper-rs.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 0 "test_*.py helper 的案例 skip 照寫：$(cat "$FX/err")"
assert_eq "$(tail -n 1 "$J" | jq -c '.files | keys')" '["tests/test_condskip.py","tests/test_usesupport.py"]' "test_support.py 不記成檔"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_condskip.py"]')" "0 1 0" "模組層 if 裡的 skip 記成整檔跳過"
assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_usesupport.py"]')" "1 1 0" "呼叫 helper 的檔照檔行算"
assert_grep '對不出' "$FX/err"
# SKIPPED 路徑檔名像測試檔、在模組層 skip，但在指令範圍外：不記成檔，紀錄照寫
n="$(lines "$J")"
out="$(hook "$R" PostToolUse 'pytest -rs tests/unit' "$F/pytest-outofscope-helper-rs.txt")" || fail "hook 報錯：範圍外的 helper"
assert_eq "$(lines "$J")" "$((n + 1))" "範圍外的 helper 不擋紀錄"
assert_eq "$(tail -n 1 "$J" | jq -c '.files | keys')" '["tests/unit/test_ok.py"]' "範圍外的 helper 不記成檔"
printf '%s' "$out" | grep -q '整檔跳過' || fail "範圍外的 helper 觸發整檔跳過要提醒：$out"
# 專案自己設定 python_files 時照設定認測試檔（D6）：pytest.ini 與 pyproject.toml 的寫法
while IFS='|' read -r dir fx; do
  rc=0; opsx test-record add --card demo-card --repo "$R/$dir" --cmd 'pytest -rs tests' < "$F/$fx" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 0 "自訂 python_files 照寫：$dir $(cat "$FX/err")"
  assert_eq "$(tail -n 1 "$J" | counts ".files[\"$dir/tests/check_skipmod.py\"]")" "0 1 0" "自訂 python_files 的整檔跳過記成 skipped 1：$dir"
  assert_eq "$(cat "$FX/err")" "" "自訂 python_files 認得就不提醒：$dir"
done <<'EOF'
cfgini|pytest-pyfiles-ini-rs.txt
cfgtoml|pytest-pyfiles-toml-rs.txt
EOF
# 指令指定的設定照 pytest 的規則認（D9）：-c 的三種寫法只讀那份，-o python_files= 蓋過目錄裡的設定
while IFS='|' read -r dir cmd fx; do
  rc=0; opsx test-record add --card demo-card --repo "$R/$dir" --cmd "$cmd" < "$F/$fx" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 0 "指令指定的設定照寫：$cmd $(cat "$FX/err")"
  assert_eq "$(tail -n 1 "$J" | counts ".files[\"$dir/tests/check_skipmod.py\"]")" "0 1 0" "指令指定的 python_files 認得整檔跳過：$cmd"
  assert_eq "$(cat "$FX/err")" "" "指令指定的 python_files 認得就不提醒：$cmd"
done <<'EOF'
cfgc|pytest -c ci/pytest.ini --rootdir=. -rs tests|pytest-pyfiles-cfgflag-rs.txt
cfgc|pytest -cci/pytest.ini --rootdir=. -rs tests|pytest-pyfiles-cfgflag-rs.txt
cfgc|pytest --config-file=ci/pytest.ini --rootdir=. -rs tests|pytest-pyfiles-cfgflag-rs.txt
cfgc|pytest --config-file ci/pytest.ini --rootdir=. -rs tests|pytest-pyfiles-cfgflag-rs.txt
cfgo|pytest -o 'python_files=check_*.py' -rs tests|pytest-pyfiles-override-rs.txt
cfgo|pytest -opython_files=check_*.py -rs tests|pytest-pyfiles-override-rs.txt
cfgo|pytest --override-ini=python_files=check_*.py -rs tests|pytest-pyfiles-override-rs.txt
EOF
# 樣式帶資料夾時照 pytest 比對完整路徑，前面可以有任意上層資料夾（D10）
rc=0; opsx test-record add --card demo-card --repo "$R/cfgsub" --cmd 'pytest -rs pkg' < "$F/pytest-pyfiles-dirpattern-rs.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 0 "帶資料夾的樣式照寫：$(cat "$FX/err")"
assert_eq "$(tail -n 1 "$J" | counts '.files["cfgsub/pkg/tests/check_skipmod.py"]')" "0 1 0" "帶資料夾的樣式認得子資料夾裡的整檔跳過"
assert_eq "$(cat "$FX/err")" "" "帶資料夾的樣式認得就不提醒"
# 沒有指定設定時，cfgo 目錄裡的 test_*.py 設定照用：check_skipmod.py 認不出、要提醒
rc=0; opsx test-record add --card demo-card --repo "$R/cfgo" --cmd 'pytest -rs tests' < "$F/pytest-pyfiles-override-rs.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 0 "沒有 -o 照寫：$(cat "$FX/err")"
assert_grep '對不出' "$FX/err"
# 只記總數（:: 挑案例）的紀錄加了 -rs 也記不上被跳過的檔，不叫人加 -rs 重跑（D8）
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest tests/test_ok.py::test_ok tests' < "$F/pytest-modskip-nors.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 0 ":: 挑案例照寫總數：$(cat "$FX/err")"
assert_grep '不算任何檔' "$FX/err"
assert_not_grep '加 -rs' "$FX/err"

# ---------- vitest 的其他真實檔行：todo 與 typecheck ----------
# vitest 3.2.4：檔行的 skipped 含 todo，總結行另印 N todo
# vitest 的檔行與總結行本身有 |，這裡用 ; 分欄
while IFS=';' read -r cmd fileline summary file want; do
  printf ' %s 4ms\n\n      Tests  %s\n' "$fileline" "$summary" > "$FX/vitest-row.txt"
  n="$(lines "$J")"
  rc=0; opsx test-record add --card demo-card --repo "$R" --cmd "$cmd" < "$FX/vitest-row.txt" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 0 "要寫得進去：$fileline → $(cat "$FX/err")"
  assert_eq "$(lines "$J")" "$((n + 1))" "要多一筆：$fileline"
  assert_eq "$(tail -n 1 "$J" | counts ".files[\"$file\"]")" "$want" "$file 的計數：$fileline"
done <<'EOF'
pnpm vitest run a.test.ts;✓ a.test.ts (3 tests | 1 skipped);2 passed | 1 todo (3);a.test.ts;2 1 0
pnpm vitest run a.test-d.ts;✓  TS  a.test-d.ts (2 tests);2 passed (2);a.test-d.ts;2 0 0
pnpm vitest run a.test-d.ts;✓  TS  |types| a.test-d.ts (2 tests);2 passed (2);a.test-d.ts;2 0 0
EOF

# ---------- answer 來源：總結行 failed > 0 時，每檔加總對不上也照寫成紅（followups D10）----------
printf ' ✓ src/other.test.ts (5 tests) 1ms\n × a.test.ts (2 tests | 1 failed) 4ms\n\n      Tests  1 failed | 1 passed (2)\n' > "$FX/answer-red.txt"
n="$(lines "$J")"
opsx test-record add --source answer --card demo-card --repo "$R" --cmd 'pnpm vitest run a.test.ts' < "$FX/answer-red.txt" 2>"$FX/err" || fail "failed > 0 對不上要照寫：$(cat "$FX/err")"
assert_eq "$(lines "$J")" "$((n + 1))" "answer 來源 failed > 0 對不上照寫"
assert_eq "$(verdict demo-card --repo "$R" a.test.ts | cut -f2)" red "answer 來源 failed > 0 列到的檔判紅"
# 假檔行列到的檔自己沒有失敗，靠整次執行以失敗結束判紅
assert_eq "$(verdict demo-card --repo "$R" src/other.test.ts | cut -f2,3)" "red	整次執行以失敗結束" "假檔行列到的檔也判紅"
assert_eq "$(tail -n 1 "$J" | jq -r .run_failed)" true "對不上的失敗執行帶 run_failed"

# ---------- answer 取不到指令、輸出有失敗：列到的檔照寫成紅，不讓較舊的綠繼續算數 ----------
hook "$R" PostToolUse 'pnpm vitest run a.test.ts' "$F/vitest-pass.txt" >/dev/null || fail "hook 報錯"
assert_eq "$(verdict demo-card --repo "$R" a.test.ts | cut -f2)" green "前提：a.test.ts 綠"
opsx test-record add --source answer --card demo-card --repo "$R" --cmd '請在沙盒外跑 ring3，把輸出貼回' < "$F/vitest-fail.txt" 2>"$FX/err" || fail "取不到指令的失敗輸出要照寫：$(cat "$FX/err")"
assert_eq "$(verdict demo-card --repo "$R" a.test.ts | cut -f2)" red "取不到指令的失敗輸出讓 a.test.ts 判紅"
# 失敗輸出裡另一個通過的檔：自己沒有失敗，靠整次執行以失敗結束判紅
printf ' ❯ a.test.ts (1 test | 1 failed) 4ms\n ✓ src/other.test.ts (2 tests) 1ms\n\n      Tests  1 failed | 2 passed (3)\n' > "$FX/answer-two.txt"
opsx test-record add --source answer --card demo-card --repo "$R" --cmd '請在沙盒外跑 ring3，把輸出貼回' < "$FX/answer-two.txt" 2>"$FX/err" || fail "取不到指令的兩檔失敗輸出要照寫：$(cat "$FX/err")"
assert_eq "$(verdict demo-card --repo "$R" src/other.test.ts | cut -f2,3)" "red	整次執行以失敗結束" "失敗輸出裡通過的檔也判紅"
assert_eq "$(tail -n 1 "$J" | jq -r .run_failed)" true "取不到指令的失敗輸出帶 run_failed"

# ---------- pytest 用 :: 挑案例跑：失敗時列到的檔照寫成紅，通過時只記總數 ----------
printf 'tests/test_a.py .                  [100%%]\n\n======= 1 passed in 0.01s =======\n' > "$FX/a-pass.txt"
printf 'tests/test_a.py F                  [100%%]\n\n======= 1 failed in 0.01s =======\n' > "$FX/a-pick-fail.txt"
hook "$R" PostToolUse 'pytest tests/test_a.py' "$FX/a-pass.txt" >/dev/null || fail "hook 報錯"
assert_eq "$(verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" green "前提：tests/test_a.py 綠"
hook "$R" PostToolUseFailure 'pytest tests/test_a.py::test_one' "$FX/a-pick-fail.txt" >/dev/null || fail "hook 報錯：挑案例失敗"
assert_eq "$(verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" red "hook 挑案例跑失敗讓整檔判紅"
hook "$R" PostToolUse 'pytest tests/test_a.py' "$FX/a-pass.txt" >/dev/null || fail "hook 報錯"
opsx test-record add --source answer --card demo-card --repo "$R" --cmd '跑 `pytest tests/test_a.py::test_one` 把輸出貼回' < "$FX/a-pick-fail.txt" 2>"$FX/err" || fail "answer 挑案例失敗要照寫：$(cat "$FX/err")"
assert_eq "$(verdict demo-card --repo "$R" tests/test_a.py | cut -f2)" red "answer 挑案例跑失敗讓整檔判紅"

# ---------- vitest 檔行的符號是 ❯ 或 ×：那個檔失敗了，括號裡沒寫失敗數也寫成紅 ----------
printf ' ❯  TS  a.test-d.ts (2 tests) 4ms\n\n Type Errors  1 failed\n      Tests  2 passed (2)\n' > "$FX/vitest-ts-fail.txt"
printf ' ✓  TS  a.test-d.ts (2 tests) 4ms\n\n      Tests  2 passed (2)\n' > "$FX/vitest-ts-pass.txt"
while IFS='|' read -r cmd; do
  hook "$R" PostToolUse 'pnpm vitest run a.test-d.ts' "$FX/vitest-ts-pass.txt" >/dev/null || fail "hook 報錯"
  opsx test-record add --source answer --card demo-card --repo "$R" --cmd "$cmd" < "$FX/vitest-ts-fail.txt" 2>"$FX/err" || fail "失敗符號的檔 answer 要寫紅：$cmd → $(cat "$FX/err")"
  assert_eq "$(verdict demo-card --repo "$R" a.test-d.ts | cut -f2)" red "失敗符號的檔 answer 判紅：$cmd"
done <<'EOF'
pnpm vitest run a.test-d.ts
請在沙盒外跑型別檢查，把輸出貼回
EOF
hook "$R" PostToolUseFailure 'pnpm vitest run a.test-d.ts' "$FX/vitest-ts-fail.txt" >/dev/null || fail "hook 報錯：失敗符號"
# 括號裡沒寫失敗數時，那個檔的案例全部算失敗（design D13）
assert_eq "$(tail -n 1 "$J" | counts '.files["a.test-d.ts"]')" "0 0 2" "失敗符號的檔案例全部算失敗"
assert_eq "$(verdict demo-card --repo "$R" a.test-d.ts | cut -f2,3)" "red	failed 2" "失敗符號的檔判紅"
# 載入失敗的檔印 (0 test)：passed 不能是負數
printf ' ✓ a.test.ts (1 test) 1ms\n ❯ src/other.test.ts (0 test)\n\n      Tests  1 passed (1)\n' > "$FX/vitest-zero.txt"
opsx test-record add --source answer --card demo-card --repo "$R" --cmd 'pnpm vitest run' < "$FX/vitest-zero.txt" 2>"$FX/err" || fail "(0 test) 的失敗要照寫：$(cat "$FX/err")"
assert_eq "$(tail -n 1 "$J" | counts '.files["src/other.test.ts"]')" "0 0 1" "(0 test) 的檔 passed 0、failed 1"
assert_eq "$(verdict demo-card --repo "$R" src/other.test.ts | cut -f2)" red "(0 test) 的檔判紅"

# ---------- 失敗的執行對不上也要寫紅：不能讓同內容較舊的綠紀錄繼續算數 ----------
hook "$R" PostToolUse 'pnpm vitest run a.test.ts' "$F/vitest-pass.txt" >/dev/null || fail "hook 報錯"
assert_eq "$(verdict demo-card --repo "$R" a.test.ts | cut -f2)" green "前提：a.test.ts 綠"
hook "$R" PostToolUseFailure 'pnpm vitest run a.test.ts' "$F/vitest-fake-file.txt" >/dev/null || fail "hook 報錯"
rc=0; out="$(verdict demo-card --repo "$R" a.test.ts)" || rc=$?
assert_eq "$(printf '%s' "$out" | cut -f2)" red "失敗且對不上的執行要蓋掉較舊的綠：$out"

# ---------- 背景跑（hook 當下 stdout 是空的）與逾時轉背景（只有 START）都不能變成綠 ----------
# 實測 hook-probe 12-10：run_in_background 的 PostToolUse stdout 長度 0；逾時轉背景的 stdout 只有「START hooks」
printf '' > "$FX/empty.txt"
out="$(hook "$R" PostToolUse 'bash tests/run.sh stage' "$FX/empty.txt")" || fail "背景跑 hook 不能報錯"
printf '%s' "$out" | grep -q '這次沒記到，要前景單獨跑' || fail "背景跑要提醒沒記到：$out"
hook "$R" PostToolUse 'pnpm vitest run bg.test.ts' "$FX/empty.txt" >/dev/null || fail "背景跑 vitest hook 不能報錯"
hook "$R" PostToolUse 'bash tests/run.sh hooks' "$F/runsh-timeout.txt" >/dev/null || fail "逾時轉背景 hook 不能報錯"
assert_eq "$(verdict demo-card --repo "$R" tests/stage.test.sh bg.test.ts | cut -f2 | sort -u | tr '\n' ' ')" "missing " "背景跑沒有紀錄"
# runsh-pass 前面已記過 hooks 綠；同一份內容逾時那次不蓋掉它，但也不新增一筆綠
assert_eq "$(tail -n 1 "$J" | jq -r '.files.hooks // "none"')" none "逾時只有 START 不記 hooks 的結果"

# ---------- 不是測試指令不寫紀錄，也不算指紋 ----------
REAL_GIT="$(command -v git)"
mkdir -p "$FX/gitspy"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/git.log"\nexec "%s" "$@"\n' "$FX" "$REAL_GIT" > "$FX/gitspy/git"
chmod +x "$FX/gitspy/git"
n="$(lines "$J")"
: > "$FX/git.log"
out="$(payload "$R" PostToolUse 'git status' /dev/null | PATH="$FX/gitspy:$PATH" bash "$OPSX_ROOT/hooks/test-run-record.sh")" || fail "git status hook 報錯"
assert_eq "$out" "" "git status hook 不輸出"
assert_eq "$(lines "$J")" "$n" "git status 不寫紀錄"
assert_eq "$(cat "$FX/git.log")" "" "git status：hook 一個 git 都不該叫（沒算指紋）"
rc=0; PATH="$FX/gitspy:$PATH" opsx test-record add --card demo-card --repo "$R" --cmd 'git status' < /dev/null 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "add 給非測試指令退出 3"
assert_grep '不是測試指令' "$FX/err"
assert_not_grep 'diff' "$FX/git.log"
assert_not_grep 'ls-files' "$FX/git.log"
assert_eq "$(lines "$J")" "$n" "add 給非測試指令不寫"
# pnpm exec 只認後面接 vitest 的
for c in 'pnpm exec tsc --noEmit' 'pnpm exec vitest-other run a.test.ts'; do
  rc=0; opsx test-record add --card demo-card --repo "$R" --cmd "$c" < "$F/vitest-pass.txt" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 3 "add 給 $c 退出 3"
  assert_grep '不是測試指令' "$FX/err"
done
assert_eq "$(lines "$J")" "$n" "pnpm exec 接別的程式不寫"
# 有 shell 運算子（管線、重導、串接）的不算：輸出可能被濾掉、目錄可能換掉
n="$(lines "$J")"
# 沒記到要當下告訴 agent，不能讓它以為測試記到了，到 commit 才被擋（design D35）
for c in 'pnpm vitest run a.test.ts | tail -5' 'cd x && pnpm vitest run a.test.ts' 'bash tests/run.sh hooks 2>&1' 'bash tests/run.sh hooks; echo done'; do
  out="$(hook "$R" PostToolUse "$c" "$F/vitest-pass.txt")" || fail "有 shell 運算子 hook 報錯：$c"
  printf '%s' "$out" | grep -q '這次沒記到，要前景單獨跑' || fail "有 shell 運算子要提醒沒記到：$c → $out"
done
# 沒有一段是測試指令（只是提到測試字樣）不提醒
out="$(hook "$R" PostToolUse 'grep -n vitest package.json | head -3' "$F/vitest-pass.txt")" || fail "grep vitest hook 報錯"
assert_eq "$out" "" "只是提到測試字樣不提醒"
assert_eq "$(lines "$J")" "$n" "有 shell 運算子的指令不寫紀錄"

# ---------- 對不到卡不寫紀錄 ----------
P="$(mk_repo plain)"
git -C "$P" checkout -q -b main
mkdir -p "$P/openspec/changes/demo-card"
out="$(hook "$P" PostToolUse 'bash tests/run.sh hooks' "$F/runsh-pass.txt")" || fail "對不到卡 hook 報錯"
assert_eq "$out" "" "對不到卡 hook 不輸出"
assert_no_file "$OPSX_STATE_DIR-protected/test-runs/plain"

# ---------- 寫入受保護位置，卡資料夾沒有摘要 ----------
n="$(lines "$J")"
hook "$R" PostToolUse 'bash tests/run.sh hooks' "$F/runsh-pass.txt" >/dev/null || fail "hook 報錯"
assert_eq "$(lines "$J")" "$((n + 1))" "受保護位置的 jsonl 多一行"
assert_no_file "$R/openspec/changes/demo-card/test-runs.json"

# ---------- 卡資料夾的檔不影響判定 ----------
mkdir -p "$R/openspec/changes/other-card"
printf '{"card":"other-card","runs":[{"at":"2026-12-10T10:00:00+08:00","source":"hook","cmd":"pnpm vitest run a.test.ts","fingerprint":"%s","files":{"a.test.ts":{"passed":3,"skipped":0,"failed":0}},"totals":{"passed":3,"skipped":0,"failed":0}}]}\n' "$F1" > "$R/openspec/changes/other-card/test-runs.json"
rc=0; out="$(verdict other-card --repo "$R" a.test.ts)" || rc=$?
assert_eq "$(printf '%s' "$out" | cut -f1,2)" "a.test.ts	missing" "摘要寫全綠也不算"
assert_eq "$rc" 1 "missing 退出 1"

# ---------- 子殼 branch 記到子殼的檔 ----------
mkdir -p "$R/openspec/changes/demo-card/subs/sub-a"
printf '## 1. x\n\n- [ ] 1.1 x\n' > "$R/openspec/changes/demo-card/subs/sub-a/tasks.md"
git -C "$R" checkout -q -b feat/demo-card--sub-a/mikaela
hook "$R" PostToolUse 'bash tests/run.sh hooks' "$F/runsh-pass.txt" >/dev/null || fail "子殼 hook 報錯"
assert_eq "$(lines "$STORE/demo-card--sub-a.jsonl")" 1 "紀錄寫進 demo-card--sub-a.jsonl"
assert_no_file "$R/openspec/changes/demo-card/subs/sub-a/test-runs.json"
git -C "$R" checkout -q feat/demo-card/mikaela

# ---------- 工作樹指紋 ----------
assert_eq "$(fp)" "$F1" "什麼都沒改，指紋不變"
printf 'echo b\n' > "$R/src/a.sh"
[ "$(fp)" != "$F1" ] || fail "改了被追蹤的 src/a.sh，指紋要變"
git -C "$R" checkout -q -- src/a.sh
assert_eq "$(fp)" "$F1" "改回來指紋回到 F1"
printf '## 1. x\n\n- [x] 1.1 x\n' > "$R/openspec/changes/demo-card/tasks.md"
assert_eq "$(fp)" "$F1" "只勾 openspec/ 的 tasks.md，指紋不變"
printf 'echo new\n' > "$R/src/new.sh"
[ "$(fp)" != "$F1" ] || fail "新增未追蹤檔 src/new.sh，指紋要變"
git -C "$R" clean -qf -- src/new.sh
assert_eq "$(fp)" "$F1" "移掉未追蹤檔指紋回到 F1"
# 跟 index 同一秒寫入、大小相同的改動也要看得到：git 靠 index 的 mtime 認這種檔，暫存 index 要保留它
printf 'echo b\n' > "$R/src/a.sh"
touch -r "$R/.git/index" "$R/src/a.sh"
git -C "$R" add src/a.sh; FB="$(fp)"
printf 'echo z\n' > "$R/src/a.sh"
touch -r "$R/.git/index" "$R/src/a.sh"
sleep 1.1
[ "$(fp)" != "$FB" ] || fail "同一秒、同大小的改動，指紋要變"
git -C "$R" reset -q --hard
assert_eq "$(fp)" "$F1" "還原後指紋回到 F1"
# 指紋看內容不看 commit 狀態：跑完測試再 commit 同一份內容，紀錄照樣算數
printf 'echo b\n' > "$R/src/a.sh"
printf 'echo c\n' > "$R/src/c.sh"
F2="$(fp)"
git -C "$R" add src/a.sh src/c.sh
assert_eq "$(fp)" "$F2" "stage 了指紋不變"
git -C "$R" commit -qm b -- src/a.sh src/c.sh
assert_eq "$(fp)" "$F2" "commit 同一份內容，指紋不變"
# pathspec commit 只 commit 一部分：其他沒 commit 的改動仍算在指紋裡
printf 'echo d\n' > "$R/src/a.sh"
printf 'echo e\n' > "$R/src/c.sh"
F3="$(fp)"
git -C "$R" commit -qm d -- src/a.sh
assert_eq "$(fp)" "$F3" "pathspec commit 後，沒 commit 的 src/c.sh 仍在指紋裡"
git -C "$R" checkout -q -- src/c.sh
[ "$(fp)" != "$F3" ] || fail "丟掉 src/c.sh 的改動，指紋要變"
git -C "$R" reset -q --hard HEAD~2
git -C "$R" clean -qf -- src/c.sh
assert_eq "$(fp)" "$F1" "回到原本的內容，指紋回到 F1"

# ---------- 判定一個檔（一般＋邊界場景每列）----------
mkdir -p "$R/openspec/changes/vcard"
vout() { # <passed> <skipped> <failed>：vitest 的單檔輸出，只寫非 0 的部分，跟 vitest 一樣
  local t=$(($1 + $2 + $3)) fl sum=""
  fl="($t tests"; [ "$2" = 0 ] || fl="$fl | $2 skipped"; [ "$3" = 0 ] || fl="$fl | $3 failed"; fl="$fl)"
  [ "$3" = 0 ] || sum="$3 failed"
  [ "$1" = 0 ] || sum="${sum:+$sum | }$1 passed"
  [ "$2" = 0 ] || sum="${sum:+$sum | }$2 skipped"
  [ -n "$sum" ] && sum="$sum ($t)" || sum="no tests"
  printf ' RUN  v2.1.8 /Users/dev/code/demo\n\n ✓ a.test.ts %s 3ms\n\n      Tests  %s\n' "$fl" "$sum"
}
add_v() { { printf '$ pnpm vitest run a.test.ts\n'; vout "$2" "$3" "$4"; } | opsx test-record add --source answer --card "$1" --repo "$R" --cmd 'pnpm vitest run a.test.ts' || fail "add 失敗：$*"; }
while read -r p s f want reason; do
  add_v vcard "$p" "$s" "$f"
  rc=0; out="$(verdict vcard --repo "$R" a.test.ts)" || rc=$?
  assert_eq "$(printf '%s' "$out" | cut -f1,2)" "a.test.ts	$want" "$p/$s/$f"
  if [ "$want" = green ]; then assert_eq "$rc" 0 "green 退出 0"; else assert_eq "$rc" 1 "red 退出 1"; fi
  [ "$reason" = - ] || assert_eq "$(printf '%s' "$out" | cut -f3)" "$reason" "red 的原因：$p/$s/$f"
done <<'EOF'
3 0 0 green -
0 5 0 red skipped 5
2 0 1 red failed 1
0 0 0 red 0 cases
3 1 0 red skipped 1
1 0 0 green -
EOF
assert_eq "$(tail -n 1 "$STORE/vcard.jsonl" | jq -r .source)" answer "--source answer 照記"

# ---------- 指紋不同的紀錄不算 ----------
add_v vcard 3 0 0
verdict vcard --repo "$R" a.test.ts >/dev/null || fail "前提：同指紋全綠"
printf 'echo b\n' > "$R/src/a.sh"
rc=0; out="$(verdict vcard --repo "$R" a.test.ts)" || rc=$?
assert_eq "$(printf '%s' "$out" | cut -f1,2)" "a.test.ts	missing" "指紋不同的全綠紀錄不算"
assert_eq "$rc" 1
git -C "$R" checkout -q -- src/a.sh

# ---------- 較新的紅紀錄蓋過較舊的綠紀錄 ----------
add_v vcard 3 0 0
add_v vcard 2 0 1
rc=0; out="$(verdict vcard --repo "$R" a.test.ts)" || rc=$?
assert_eq "$(printf '%s' "$out" | cut -f1,2)" "a.test.ts	red" "較新的紅蓋過較舊的綠"

# ---------- 檔名對法：tests/run.sh 的名字、多個檔、沒紀錄的卡 ----------
rc=0; out="$(verdict demo-card --repo "$R" tests/hooks.test.sh)" || rc=$?
assert_eq "$out" "tests/hooks.test.sh	green	passed 1" "tests/hooks.test.sh 對到 run.sh 的 hooks"
assert_eq "$rc" 0
rc=0; out="$(verdict demo-card --repo "$R" tests/hooks.test.sh nothing.test.ts)" || rc=$?
assert_eq "$(printf '%s\n' "$out" | cut -f2 | tr '\n' ' ')" "green missing " "每個檔一行"
assert_eq "$rc" 1 "有一個不綠就退出 1"
rc=0; verdict no-such-card --repo "$R" a.test.ts >/dev/null || rc=$?
assert_eq "$rc" 1 "沒有 jsonl 的卡：missing"

# ---------- 沒真的跑的案例不能讓檔變綠（R1.5、R1.6、R2.1）：漏掉的一次列完 ----------
mkdir -p "$R/openspec/changes/rcard" "$FX/runner/tests"
missed=""
expect() { # <說明> <檔> <想要的「狀態 原因」>
  local got; got="$(verdict rcard --repo "$R" "$2" | cut -f2,3 | tr '\t' ' ')" || true
  [ "$got" = "$3" ] || missed="$missed"$'\n'"  $1：$2 想要「${3}」，拿到「${got}」"
}
add_r() { opsx test-record add --card rcard --repo "$R" --cmd "$1" < "$2" || missed="$missed"$'\n'"  add 失敗：$1"; }
printf 'def test_b():\n    pass\n' > "$R/tests/test_b.py"
# pytest 用 -m 篩掉的案例：有沒有每檔一行都要紅
printf 'tests/test_a.py ..                 [100%%]\n\n======= 2 passed, 3 deselected in 0.02s =======\n' > "$FX/desel.txt"
add_r 'pytest tests/test_a.py -m "not db"' "$FX/desel.txt"; expect "每檔一行加 deselected" tests/test_a.py "red skipped 3"
printf '..                                 [100%%]\n2 passed, 3 deselected in 0.02s\n' > "$FX/desel-q.txt"
add_r 'pytest -q tests/test_b.py -m "not db"' "$FX/desel-q.txt"; expect "-q 加 deselected" tests/test_b.py "red skipped 3"
printf '5 deselected in 0.01s\n' > "$FX/desel-all.txt"
add_r 'pytest -q tests/test_a.py -m "not db"' "$FX/desel-all.txt"; expect "全部 deselected" tests/test_a.py "red skipped 5"
# pytest -q 一次跑兩個檔：分不出各檔幾個案例，整筆不寫、退出 3；單檔照寫
printf 'def test_b():\n    assert True\n' > "$R/tests/test_b.py"
printf '....                               [100%%]\n4 passed in 0.02s\n' > "$FX/q4.txt"
no_files() { # <指令>：讀不出檔要退出 3，不寫紀錄
  local rc=0
  opsx test-record add --card rcard --repo "$R" --cmd "$1" < "$FX/q4.txt" 2>/dev/null || rc=$?
  [ "$rc" = 3 ] || missed="$missed"$'\n'"  $1 讀不出檔要退出 3，拿到 $rc"
}
no_files 'pytest -q tests/test_a.py tests/test_b.py'
expect "-q 兩個檔" tests/test_a.py "missing 沒有跑在目前內容上的紀錄"
expect "-q 兩個檔" tests/test_b.py "missing 沒有跑在目前內容上的紀錄"
no_files 'pytest -q tests/test_a.py tests'; expect "-q 一個檔加一個資料夾" tests/test_a.py "missing 沒有跑在目前內容上的紀錄"
add_r 'pytest -q tests/test_a.py' "$FX/q4.txt"; expect "-q 單檔" tests/test_a.py "green passed 4"
# pytest 只挑檔裡的一個案例跑：不代表整個檔，有沒有每檔一行都不寫
printf 'def test_c():\n    pass\n' > "$R/tests/test_c.py"
add_r 'pytest -q tests/test_c.py::test_c' "$FX/q4.txt"; expect "-q 加 ::" tests/test_c.py "missing 沒有跑在目前內容上的紀錄"
printf 'tests/test_c.py ..                 [100%%]\n\n======= 2 passed in 0.02s =======\n' > "$FX/node.txt"
add_r 'pytest tests/test_c.py::test_c' "$FX/node.txt"; expect "每檔一行加 ::" tests/test_c.py "missing 沒有跑在目前內容上的紀錄"
add_r 'pytest tests/test_c.py' "$FX/node.txt"; expect "整個檔" tests/test_c.py "green passed 2"
# 案例都通過、但整次執行以失敗結束（案例以外的錯誤）：這次的檔都不算綠，重跑成功才綠
git -C "$R" checkout -q feat/demo-card/mikaela
mkdir -p "$R/openspec/changes/demo-card"
failed_run() { verdict demo-card --repo "$R" a.test.ts | cut -f2,3 | tr '\t' ' '; }
hook "$R" PostToolUseFailure 'pnpm vitest run a.test.ts' "$F/vitest-pass.txt" >/dev/null || fail "hook 報錯"
got="$(failed_run)" || true
[ "$got" = "red 整次執行以失敗結束" ] || missed="$missed"$'\n'"  整次失敗要紅，拿到「${got}」"
hook "$R" PostToolUse 'pnpm vitest run a.test.ts' "$F/vitest-pass.txt" >/dev/null || fail "hook 報錯"
got="$(failed_run)" || true
[ "$got" = "green passed 3" ] || missed="$missed"$'\n'"  重跑成功要綠，拿到「${got}」"
# tests/run.sh：測試檔以 77 退出是跳過，不算通過也不算失敗
cp "$OPSX_ROOT/tests/run.sh" "$FX/runner/tests/run.sh"
printf 'echo "no database"; exit 77\n' > "$FX/runner/tests/skipped.test.sh"
printf 'exit 0\n' > "$FX/runner/tests/fine.test.sh"
rc=0; bash "$FX/runner/tests/run.sh" > "$FX/runsh-skip.txt" 2>&1 || rc=$?
[ "$rc" = 0 ] || missed="$missed"$'\n'"  只有跳過時 run.sh 要退出 0，拿到 $rc"
grep -qE '^SKIP skipped \([0-9]+s\)$' "$FX/runsh-skip.txt" || missed="$missed"$'\n'"  run.sh 要印 SKIP skipped：$(cat "$FX/runsh-skip.txt")"
grep -q '^    no database$' "$FX/runsh-skip.txt" || missed="$missed"$'\n'"  跳過的原因要印出來"
[ "$(tail -n 1 "$FX/runsh-skip.txt")" = "pass=1 fail=0 skip=1" ] || missed="$missed"$'\n'"  總結行要有 skip 數：$(tail -n 1 "$FX/runsh-skip.txt")"
# 紀錄寫在 $R 上，run.sh 的檔名要在 $R/tests 底下找得到
cp "$FX/runner/tests/skipped.test.sh" "$FX/runner/tests/fine.test.sh" "$R/tests/"
add_r 'bash tests/run.sh' "$FX/runsh-skip.txt"
expect "run.sh 跳過" tests/skipped.test.sh "red skipped 1"
expect "run.sh 通過" tests/fine.test.sh "green passed 1"
[ -z "$missed" ] || fail "沒真的跑的案例：$missed"

# ---------- pytest 紀錄裡的檔要有測試定義（D8）----------
# 每列一份 tests/test_def.py 的內容（\n 換行），有 test 開頭的函式或 Test 開頭的類別就照寫
while IFS='|' read -r body; do
  printf '%b\n' "$body" > "$R/tests/test_def.py"
  printf 'tests/test_def.py .\n1 passed in 0.01s\n' > "$FX/def.txt"
  n="$(lines "$J")"
  opsx test-record add --card demo-card --repo "$R" --cmd 'pytest tests/test_def.py' < "$FX/def.txt" 2>"$FX/err" || fail "有測試定義要照寫：$body → $(cat "$FX/err")"
  assert_eq "$(lines "$J")" "$((n + 1))" "有測試定義要多一筆：$body"
  assert_eq "$(tail -n 1 "$J" | counts '.files["tests/test_def.py"]')" "1 0 0" "tests/test_def.py 的計數：$body"
done <<'EOF'
def test_one(): pass
class TestA:\n    def test_one(self): pass
async def test_one(): pass
def helper(): pass\ndef test_one(): pass
import unittest\nclass UserTests(unittest.TestCase):\n    def test_one(self): pass
from tests.base import Base\nclass TestPg(Base):\n    backend = "pg"
class TestOuter:\n    class TestInner:\n        def test_x(self): pass
from unittest import TestCase as TC\nclass UserTests(TC):\n    def test_one(self): pass
import sys\nif sys.version_info >= (3, 8):\n    def test_cond(): pass
from tests.contracts import test_roundtrip
TestKV = Machine.TestCase
EOF
# 沒有測試定義：測試在 -q -s 下印假檔名，pytest 的進度字元黏在後面
printf 'def check_b(): assert False\n' > "$R/tests/test_nodef.py"
printf 'tests/test_nodef.py ..\n2 passed in 0.00s\n' > "$FX/nodef.txt"
while IFS='|' read -r body why; do
  printf '%b\n' "$body" > "$R/tests/test_nodef.py"
  n="$(lines "$J")"
  rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest -q -s tests/test_a.py tests/test_nodef.py' < "$FX/nodef.txt" 2>"$FX/err" || rc=$?
  assert_eq "$rc" 3 "沒有測試定義 add 退出 3：$why"
  assert_grep 'tests/test_nodef.py' "$FX/err"
  grep -q '沒有測試定義' "$FX/err" || fail "訊息要說沒有測試定義：$why → $(cat "$FX/err")"
  grep -q '重跑' "$FX/err" || fail "訊息要說怎麼重跑：$why → $(cat "$FX/err")"
  assert_eq "$(lines "$J")" "$n" "沒有測試定義不寫紀錄：$why"
done <<'EOF'
def check_b(): assert False|只有非 test 開頭的函式
class Helper:\n    def test_x(self): pass|類別不是 Test 開頭
class TestData: pass|Test 開頭的類別裡沒有 test 方法
test_one = 1|test 開頭的是變數不是函式
class TestData(object): pass|基底只有 object 的空 Test 類別
def helper():\n    def test_inner(): pass|test 函式在別的函式裡面
import pytest\npytest.skip("no dep", allow_module_level=True)|只有模組層 skip 的檔出現在每檔結果行，照擋
EOF
# 語法錯誤另給訊息：不是檔沒有測試，是 opsx 用的 python 解析不了
printf 'def test_x(:\n' > "$R/tests/test_nodef.py"
n="$(lines "$J")"
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest -q -s tests/test_a.py tests/test_nodef.py' < "$FX/nodef.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "語法錯誤 add 退出 3"
grep -q '解析不了' "$FX/err" || fail "語法錯誤要說解析不了：$(cat "$FX/err")"
assert_eq "$(lines "$J")" "$n" "語法錯誤不寫紀錄"
out="$(hook "$R" PostToolUse 'pytest -q -s tests/test_a.py tests/test_nodef.py' "$FX/nodef.txt")" || fail "語法錯誤 hook 不能報錯"
printf '%s' "$out" | grep -q '解析不了' || fail "hook 要把解析不了告訴 agent：$out"
# 檔存在但讀不了：原因照實說「讀不了」，hook 照樣轉告（D14）
printf 'def test_x(): pass\n' > "$R/tests/test_nodef.py"
chmod 000 "$R/tests/test_nodef.py"
n="$(lines "$J")"
rc=0; opsx test-record add --card demo-card --repo "$R" --cmd 'pytest -q -s tests/test_a.py tests/test_nodef.py' < "$FX/nodef.txt" 2>"$FX/err" || rc=$?
assert_eq "$rc" 3 "讀不了 add 退出 3"
grep -q '讀不了' "$FX/err" || fail "讀不了要說讀不了：$(cat "$FX/err")"
assert_eq "$(lines "$J")" "$n" "讀不了不寫紀錄"
out="$(hook "$R" PostToolUse 'pytest -q -s tests/test_a.py tests/test_nodef.py' "$FX/nodef.txt")" || fail "讀不了 hook 不能報錯"
chmod 644 "$R/tests/test_nodef.py"
printf '%s' "$out" | grep -q '讀不了' || fail "hook 要把讀不了告訴 agent：$out"
# hook 也把原因交給 agent
printf 'def check_b(): assert False\n' > "$R/tests/test_nodef.py"
out="$(hook "$R" PostToolUse 'pytest -q -s tests/test_a.py tests/test_nodef.py' "$FX/nodef.txt")" || fail "沒有測試定義 hook 不能報錯"
printf '%s' "$out" | grep -q '這次沒記到' || fail "hook 要說這次沒記到：$out"
printf '%s' "$out" | grep -q '沒有測試定義' || fail "hook 要說沒有測試定義：$out"
# 以失敗結束的執行不檢查測試定義，照寫紅紀錄
printf 'tests/test_nodef.py F\n1 failed in 0.01s\n' > "$FX/nodef-fail.txt"
n="$(lines "$J")"
hook "$R" PostToolUseFailure 'pytest tests/test_nodef.py' "$FX/nodef-fail.txt" >/dev/null || fail "失敗的執行 hook 報錯"
assert_eq "$(lines "$J")" "$((n + 1))" "失敗的執行不檢查測試定義，照寫"
assert_eq "$(tail -n 1 "$J" | jq -r .run_failed)" true "失敗的執行帶 run_failed"
assert_eq "$(verdict demo-card --repo "$R" tests/test_nodef.py | cut -f2)" red "沒有測試定義的檔在失敗的執行判紅"
rm -f "$R/tests/test_def.py" "$R/tests/test_nodef.py"

# ---------- hooks.json 註冊 ----------
for ev in PostToolUse PostToolUseFailure; do
  t="$(jq -r --arg ev "$ev" '.hooks[$ev][] | select(.matcher=="Bash") | .hooks[] | select(.command | contains("test-run-record.sh")) | .timeout' "$OPSX_ROOT/hooks/hooks.json")"
  [ -n "$t" ] || fail "hooks.json 的 $ev Bash 要掛 test-run-record.sh"
  [ "$t" -le 20 ] || fail "$ev 的 timeout $t 超過 20"
done

echo "test-run-record ok"
