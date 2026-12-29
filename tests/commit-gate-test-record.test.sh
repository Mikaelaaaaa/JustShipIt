#!/usr/bin/env bash
# commit 閘門讀測試紀錄：已勾 task 的「測試：」「相關：」檔都要有跑在這次內容上的綠紀錄才放行。
# 驗收：openspec/changes/untested-tests-cannot-pass/subs/commit-gate-test-record/specs/commit-gate-test-record/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"
F="$OPSX_ROOT/tests/fixtures/k-r1-read"

run_hook() { printf '%s' "$2" | bash "$OPSX_ROOT/hooks/$1" 2>/dev/null; true; }
j() { python3 -I -c 'import json,sys;print(json.dumps(dict(cwd=sys.argv[1],tool_name="Bash",tool_input={"command":sys.argv[2]},hook_event_name="PreToolUse")))' "$1" "$2"; }
decision() { [ -z "$1" ] && { echo allow; return; }; printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecision // "allow"'; }
reason() { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // .hookSpecificOutput.additionalContext // ""'; }
has() { reason "$1" | grep -qF -- "$2"; }

# 真的 opsx repo 用 .git/info/exclude 排除 openspec/，fixture 照做：勾 tasks.md 不改指紋
R="$(mk_repo demo)"
printf 'openspec/\n' >> "$R/.git/info/exclude"
mkdir -p "$R/src" "$R/tests" "$R/herdr-board/tests" "$R/packages/db/src" "$R/apps/web/lib"
printf 'echo a\n' > "$R/src/a.sh"
printf 'echo run\n' > "$R/tests/run.sh"
# 紀錄裡的檔要存在才寫得進去：下面寫紀錄用到的檔都要真的在
for f in tests/a.test.sh tests/b.test.sh tests/hooks.test.sh tests/s.test.sh herdr-board/tests/test_server.py \
  tests/test_a.py tests/foo_test.py packages/db/src/kb.test.ts apps/web/lib/format.spec.ts; do
  printf 'x\n' > "$R/$f"
done
# pytest 紀錄裡的檔要有測試定義才寫得進去
printf 'def test_x():\n    pass\n' | tee "$R/tests/test_a.py" > "$R/tests/foo_test.py"
git -C "$R" add src tests herdr-board packages apps
git -C "$R" commit -qm src
mk_change "$R" demo-card
printf 'prs:\n  - name: demo-card\n    status: in-progress\n' > "$R/openspec/workplan.yaml"
C="$R/openspec/changes/demo-card"
STORE="$OPSX_STATE_DIR-protected/test-runs/demo"
cg() { run_hook openspec-commit-gate.sh "$(j "$R" "$1")"; }

rec() { # <卡> <PASS|FAIL> <名>…：tests/run.sh 的輸出寫成一筆紀錄
  local st="$2" n out="" p=0 f=0
  for n in "${@:3}"; do
    out="${out}${st} ${n} (1s)"$'\n'
    if [ "$st" = PASS ]; then p=$((p + 1)); else f=$((f + 1)); fi
  done
  # 不帶篩選字的 run.sh 跑全部，紀錄的範圍是全部測試檔；貼回的輸出開頭帶上指令
  printf '$ bash tests/run.sh\n%spass=%d fail=%d\n' "$out" "$p" "$f" | opsx test-record add --source answer --card "$1" --repo "$R" --cmd "bash tests/run.sh" >/dev/null || fail "add 失敗：$*"
}
set_result() { # <名> <green|red|missing>
  case "$2" in
    green) rec demo-card PASS "$1" ;;
    red) rec demo-card FAIL "$1" ;;
    missing) ;;
  esac
}
reset() { rm -f "$STORE/demo-card.jsonl" "$STORE/demo-card--sub-a.jsonl"; }

BG=$'## 1. x\n\n- [x] 1.1 a\n  - 驗收：R1\n  - 測試：tests/a.test.sh\n  - 相關：tests/b.test.sh\n'
printf '%s' "$BG" > "$C/tasks.md"

# ---------- 兩個檔都綠，放行 ----------
reset; rec demo-card PASS a b
out="$(cg "git commit -m 'feat: a'")"; assert_eq "$(decision "$out")" allow "兩個檔都綠要放行：$(reason "$out")"

# ---------- 不合格的檔擋下 commit（一般＋邊界場景每列）----------
while IFS='|' read -r ra rb listed name other; do
  reset; set_result a "$ra"; set_result b "$rb"
  out="$(cg "git commit -m 'feat: a'")"
  assert_eq "$(decision "$out")" deny "a=$ra b=$rb 要擋"
  has "$out" "$listed" || fail "a=$ra b=$rb 要列出 ${listed}：$(reason "$out")"
  reason "$out" | grep -qxF -- "- bash tests/run.sh $name" || fail "a=$ra b=$rb 要給 bash tests/run.sh ${name}：$(reason "$out")"
  ! has "$out" "${other}：" || fail "a=$ra b=$rb 綠的 $other 不該列為不合格：$(reason "$out")"
done <<'EOF'
missing|green|tests/a.test.sh|/a.test|tests/b.test.sh
red|green|tests/a.test.sh|/a.test|tests/b.test.sh
green|missing|tests/b.test.sh|/b.test|tests/a.test.sh
green|red|tests/b.test.sh|/b.test|tests/a.test.sh
EOF
reset; set_result a red; set_result b green
out="$(cg "git commit -m 'feat: a'")"
has "$out" "tests/a.test.sh：red" || fail "red 要寫出狀態：$(reason "$out")"
has "$out" "failed 1" || fail "red 要寫出原因：$(reason "$out")"

# ---------- 重跑指令不帶出同前綴或同字尾的其他檔 ----------
reset
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：R1\n  - 測試：tests/mr.test.sh\n' > "$C/tasks.md"
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "mr.test.sh 沒紀錄要擋"
reason "$out" | grep -qxF -- "- bash tests/run.sh /mr.test" || fail "要給只跑 mr.test.sh 的指令：$(reason "$out")"
printf '%s' "$BG" > "$C/tasks.md"
# 拿閘門給的篩選字交給真的 run.sh 選檔：只選中 mr.test.sh，不選同字尾的 x-no-mr、同前綴的 mr-extra
S="$FX/select/tests"
mkdir -p "$S"
cp "$OPSX_ROOT/tests/run.sh" "$S/run.sh"
printf 'exit 0\n' > "$S/mr.test.sh"
printf 'exit 0\n' > "$S/x-no-mr.test.sh"
printf 'exit 0\n' > "$S/mr-extra.test.sh"
sel="$(bash "$S/run.sh" /mr.test 2>&1)" || fail "run.sh /mr.test 失敗：$sel"
assert_eq "$(printf '%s\n' "$sel" | grep '^START ')" "START mr" "/mr.test 只選中 mr.test.sh"
sel="$(bash "$S/run.sh" no-mr 2>&1)" || fail "run.sh no-mr 失敗：$sel"
assert_eq "$(printf '%s\n' "$sel" | grep '^START ')" "START x-no-mr" "不帶 / 的舊篩選字照舊用子字串比對"

# ---------- 跑完測試又改了檔，擋下 ----------
reset; rec demo-card PASS a b
assert_eq "$(decision "$(cg "git commit -m 'feat: a'")")" allow "前提：F1 下兩個都綠"
printf 'echo changed\n' > "$R/src/a.sh"
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "改了 src/a.sh 要擋"
has "$out" "tests/a.test.sh：missing" || fail "a 要列為 missing：$(reason "$out")"
has "$out" "tests/b.test.sh：missing" || fail "b 要列為 missing：$(reason "$out")"
git -C "$R" checkout -q -- src/a.sh

# ---------- 先前勾的 task 也要查 ----------
reset; rec demo-card PASS a b
printf '%s- [x] 1.2 c\n  - 測試：tests/c.test.sh\n- [ ] 1.3 d\n  - 測試：tests/d.test.sh\n' "$BG" > "$C/tasks.md"
out="$(cg "git commit -m 'feat: b'")"
assert_eq "$(decision "$out")" deny "1.2 的 c 沒紀錄要擋"
has "$out" "tests/c.test.sh" || fail "要列出 tests/c.test.sh：$(reason "$out")"
! has "$out" "tests/d.test.sh" || fail "沒勾的 1.3 不查：$(reason "$out")"

# ---------- 標「測試：無」的 task 不用紀錄 ----------
reset
printf '## 2. docs\n\n- [x] 2.1 x\n  - 驗收：無\n  - 測試：無 · 純文件\n' > "$C/tasks.md"
out="$(cg "git commit -m 'docs: x'")"; assert_eq "$(decision "$out")" allow "測試：無 不用紀錄：$(reason "$out")"

# ---------- 沒有「相關：」行的舊 tasks.md 只查「測試：」----------
reset; rec demo-card PASS a
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/a.test.sh\n' > "$C/tasks.md"
out="$(cg "git commit -m 'feat: a'")"; assert_eq "$(decision "$out")" allow "沒有相關行只查測試：$(reason "$out")"

# ---------- 「相關：」留空不算缺 ----------
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/a.test.sh\n  - 相關：\n' > "$C/tasks.md"
out="$(cg "git commit -m 'feat: a'")"; assert_eq "$(decision "$out")" allow "相關留空不算缺：$(reason "$out")"

# ---------- 分隔符與註記：全形、半形、括號註記、反引號都拆得開；指令不算檔 ----------
reset
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：`tests/a.test.sh`（ring0；附註）；tests/b.test.sh、tests/c.test.sh，tests/d.test.sh; tests/e.test.sh (note, x/y), src/f_test.py；pnpm --filter @acme/db exec tsc --noEmit\n  - 相關：test_g.py\n' > "$C/tasks.md"
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "全部沒紀錄要擋"
for f in tests/a.test.sh tests/b.test.sh tests/c.test.sh tests/d.test.sh tests/e.test.sh src/f_test.py test_g.py; do
  has "$out" "${f}：missing" || fail "要拆出 ${f}：$(reason "$out")"
done
for bad in ring0 附註 note x/y @acme/db tsc; do
  ! has "$out" "${bad}：" || fail "$bad 不是檔：$(reason "$out")"
done
has "$out" "pytest test_g.py" || fail "py 測試給 pytest：$(reason "$out")"

# ---------- 「測試：」不是「無」卻讀不出檔，擋下 ----------
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：`pnpm --filter @acme/db exec tsc --noEmit`（本 pane 被拒）\n' > "$C/tasks.md"
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "測試行沒有檔要擋"
has "$out" "測試：無 · <原因>" || fail "要說明改寫成 測試：無 · <原因>：$(reason "$out")"
has "$out" "1.1" || fail "要點名哪個 task：$(reason "$out")"

# ---------- 已勾 task 沒有「測試：」行，擋下；沒勾的 task 不查 ----------
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：R\n- [x] 1.2 b\n  - 測試：無 · 純文件\n- [ ] 1.3 c\n' > "$C/tasks.md"
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "已勾 task 沒有測試行要擋"
has "$out" "1.1" || fail "要點名沒有測試行的 task：$(reason "$out")"
has "$out" "測試：無 · <原因>" || fail "要說明補檔名或寫 測試：無 · <原因>：$(reason "$out")"
has "$out" "1.3" && fail "沒勾的 task 不該點名：$(reason "$out")"

# ---------- herdr-board/tests/test_<名>.py 對得到 tests/run.sh 記的 test_<名>，缺紀錄時給 run.sh 的指令 ----------
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：herdr-board/tests/test_server.py\n' > "$C/tasks.md"
reset
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "python 測試沒紀錄要擋"
has "$out" "bash tests/run.sh test_server" || fail "要給 run.sh 的指令，不是 pytest：$(reason "$out")"
rec demo-card PASS test_server
out="$(cg "git commit -m 'feat: a'")"; assert_eq "$(decision "$out")" allow "run.sh 記的 test_server 要對到：$(reason "$out")"
# 別的資料夾的同名檔不是 run.sh 跑的，不能沾光
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：other/test_server.py\n' > "$C/tasks.md"
assert_eq "$(decision "$(cg "git commit -m 'feat: a'")")" deny "other/test_server.py 不是 run.sh 跑的"

# ---------- 「測試：」「相關：」裡不像測試檔的路徑：說明要改，不列成缺紀錄 ----------
while IFS='|' read -r tests related bad; do
  reset; rec demo-card PASS a
  printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：%s\n  - 相關：%s\n' "$tests" "$related" > "$C/tasks.md"
  out="$(cg "git commit -m 'feat: a'")"
  assert_eq "$(decision "$out")" deny "不像測試檔的路徑要說明：${bad}"
  has "$out" "不像測試檔" || fail "要說 $bad 不像測試檔：$(reason "$out")"
  has "$out" "$bad" || fail "要點名 ${bad}：$(reason "$out")"
  has "$out" "1.1" || fail "要點名 task：$(reason "$out")"
  ! has "$out" "${bad}：missing" || fail "不該把 $bad 當成缺紀錄的測試：$(reason "$out")"
done <<'EOF'
tests/a.test.sh|src/a.sh|src/a.sh
tests/a.test.sh、src/a.sh||src/a.sh
tests/a.test.sh|tests/|tests/
src/a.sh||src/a.sh
EOF

# ---------- 沒有解析器的測試檔（Playwright e2e、Go）：讀 tasks.md 時就擋，教兩種改法 ----------
while IFS='|' read -r field file; do
  reset; rec demo-card PASS a
  if [ "$field" = 測試 ]; then
    printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：%s\n' "$file" > "$C/tasks.md"
  else
    printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/a.test.sh\n  - 相關：%s\n' "$file" > "$C/tasks.md"
  fi
  out="$(cg "git commit -m 'feat: a'")"
  assert_eq "$(decision "$out")" deny "沒有解析器的 $file 要擋"
  has "$out" "1.1" || fail "要點名 task：$(reason "$out")"
  has "$out" "$file" || fail "要點名 ${file}：$(reason "$out")"
  has "$out" "測試：無（e2e，CI 跑）" || fail "要教改寫成 測試：無（e2e，CI 跑）：$(reason "$out")"
  has "$out" "vitest" || fail "要教改列 vitest 測試：$(reason "$out")"
  has "$out" "拿掉" || fail "要先教拿掉這個路徑，不是整行改成無：$(reason "$out")"
  ! has "$out" "${file}：missing" || fail "不該把 $file 當成缺紀錄的測試：$(reason "$out")"
done <<'EOF'
測試|e2e/office/project-s4-create.spec.ts
測試|internal/foo_test.go
相關|e2e/login.spec.tsx
測試|apps/web/e2e/kb/search.spec.ts
EOF
# 同一行還有真的測試檔：訊息只能叫人拿掉 e2e 路徑，「無」只給這一行沒有別的測試檔時
reset; rec demo-card PASS a
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/a.test.sh、e2e/x.spec.ts\n' > "$C/tasks.md"
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "混合列的 e2e 檔要擋"
has "$out" "拿掉 e2e/x.spec.ts" || fail "混合列要叫人拿掉 e2e/x.spec.ts：$(reason "$out")"
has "$out" "沒有別的測試檔" || fail "「無」只給這一行沒有別的測試檔時：$(reason "$out")"

# ---------- 有解析器的測試檔照收 ----------
vitest_out=$' RUN  v2.1.8 /x\n\n ✓ packages/db/src/kb.test.ts (2 tests) 3ms\n ✓ apps/web/lib/format.spec.ts (1 test) 1ms\n\n      Tests  3 passed (3)\n'
pytest_out=$'tests/test_a.py ..                 [ 66%]\ntests/foo_test.py .                [100%]\n\n======= 3 passed in 0.02s =======\n'
reset
printf '$ pnpm vitest run packages/db/src/kb.test.ts apps/web/lib/format.spec.ts\n%s' "$vitest_out" | opsx test-record add --source answer --card demo-card --repo "$R" --cmd 'pnpm vitest run packages/db/src/kb.test.ts apps/web/lib/format.spec.ts' >/dev/null || fail "vitest add 失敗"
printf '$ pytest tests/test_a.py tests/foo_test.py\n%s' "$pytest_out" | opsx test-record add --source answer --card demo-card --repo "$R" --cmd 'pytest tests/test_a.py tests/foo_test.py' >/dev/null || fail "pytest add 失敗"
rec demo-card PASS hooks
for file in packages/db/src/kb.test.ts tests/hooks.test.sh tests/test_a.py apps/web/lib/format.spec.ts tests/foo_test.py; do
  printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：%s\n' "$file" > "$C/tasks.md"
  out="$(cg "git commit -m 'feat: a'")"; assert_eq "$(decision "$out")" allow "有解析器的 $file 照收：$(reason "$out")"
done
grep -qF '測試：無（e2e，CI 跑）' "$OPSX_ROOT/schemas/opsx/templates/tasks.md" || fail "tasks.md 範本要寫明 e2e 怎麼列"

# ---------- 測試檔名後面用空格接說明：那個檔不會被查到，擋下要求改寫 ----------
while IFS='|' read -r tests related; do
  reset; rec demo-card PASS a
  printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：%s\n  - 相關：%s\n' "$tests" "$related" > "$C/tasks.md"
  out="$(cg "git commit -m 'feat: a'")"
  assert_eq "$(decision "$out")" deny "帶說明的測試檔要擋：${tests}｜${related}"
  has "$out" "tests/b.test.sh 新案例" || fail "要點名那一項：$(reason "$out")"
  has "$out" "單獨" || fail "要說寫成單獨的路徑：$(reason "$out")"
done <<'EOF'
tests/a.test.sh；tests/b.test.sh 新案例|
tests/a.test.sh|tests/b.test.sh 新案例
EOF

# ---------- 「測試：無」要有原因 ----------
for body in '無' '無 · ' '無。' '無（）'; do
  printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：%s\n' "$body" > "$C/tasks.md"
  out="$(cg "git commit -m 'docs: a'")"
  assert_eq "$(decision "$out")" deny "沒寫原因要擋：「${body}」"
  has "$out" "沒寫原因" || fail "要說沒寫原因：$(reason "$out")"
done
for body in '無 · 純文件' '無（純文件）' '無，純文件'; do
  printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：%s\n' "$body" > "$C/tasks.md"
  out="$(cg "git commit -m 'docs: a'")"; assert_eq "$(decision "$out")" allow "有原因要放行：「${body}」$(reason "$out")"
done
# 「無」後面直接接字（無法、無需）不是「測試：無」，照一般測試行查（design D39）
for body in '無法在本機跑 tests/never.test.sh' '無需測試'; do
  printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：%s\n' "$body" > "$C/tasks.md"
  out="$(cg "git commit -m 'docs: a'")"
  assert_eq "$(decision "$out")" deny "「無」接字不算不用測試：「${body}」$(reason "$out")"
done

# ---------- 沒有勾的卡照舊擋 ----------
printf '## 1. x\n\n- [ ] 1.1 a\n  - 測試：tests/a.test.sh\n' > "$C/tasks.md"
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "全未勾照舊擋"
has "$out" "還沒有任何勾" || fail "全未勾的訊息照舊：$(reason "$out")"

# ---------- [no-change] 照舊放行並記錄；擋下訊息寫明限制 ----------
reset; printf '%s' "$BG" > "$C/tasks.md"
rm -f "$OPSX_STATE_DIR/bypass.log"
out="$(cg "git commit -m 'chore: bump [no-change]'")"; assert_eq "$(decision "$out")" allow "[no-change] 照舊放行"
assert_eq "$(wc -l < "$OPSX_STATE_DIR/bypass.log" | tr -d ' ')" 1 "bypass.log 多一行"
out="$(cg "git commit -m 'feat: a'")"
assert_eq "$(decision "$out")" deny "沒紀錄要擋"
has "$out" "有勾 task 的改動不能用 [no-change]" || fail "擋下訊息要寫明 [no-change] 不能用：$(reason "$out")"

# ---------- 子殼 branch 用子殼 tasks.md 與子殼紀錄 ----------
mkdir -p "$C/subs/sub-a"
printf '## 1. s\n\n- [ ] 1.1 s\n  - 測試：tests/s.test.sh\n' > "$C/subs/sub-a/tasks.md"
git -C "$R" checkout -q -b feat/demo-card--sub-a/mikaela
reset; rec demo-card PASS s
out="$(cg "git commit -m 'feat: s'")"
assert_eq "$(decision "$out")" deny "子殼沒紀錄要擋（主卡的紀錄不算）"
has "$out" "tests/s.test.sh" || fail "子殼要列出 tests/s.test.sh：$(reason "$out")"
rec demo-card--sub-a PASS s
out="$(cg "git commit -m 'feat: s'")"; assert_eq "$(decision "$out")" allow "子殼綠要放行：$(reason "$out")"
git -C "$R" checkout -q feat/demo-card/mikaela

# ---------- tasks.md 範本每個 task 有「相關：」----------
T="$OPSX_ROOT/schemas/opsx/templates/tasks.md"
n_task="$(grep -cE '^- \[ \]' "$T")"
n_rel="$(grep -cE '^  - 相關：' "$T")"
[ "$n_task" -gt 0 ] || fail "範本沒有 task"
assert_eq "$n_rel" "$n_task" "範本每個 task 都要有 相關： 行"
awk '/^  - 測試：/ { t = NR } /^  - 相關：/ { if (t != NR - 1) bad = 1 } END { exit bad }' "$T" || fail "相關： 要緊接在 測試： 之後"

# ---------- 重放 k-r1-read（兩個 commit 各一列）----------
K="$(mk_repo k-replay)"
printf 'openspec/\n' >> "$K/.git/info/exclude"
RING3="apps/web/server/lib/kb/__tests__/kb-acl-differential.integration.test.ts packages/db/src/queries/__tests__/doc-read-ancestry.integration.test.ts packages/db/src/queries/__tests__/doc-read-grants.integration.test.ts"
OTHER="packages/db/src/queries/__tests__/acl-frozen.test.ts packages/db/src/queries/acl-grid.test.ts packages/db/src/queries/acl-predicate.test.ts"
for f in $RING3 $OTHER; do mkdir -p "$K/${f%/*}"; printf 'test\n' > "$K/$f"; done
git -C "$K" add apps packages
git -C "$K" commit -qm placeholders
mk_change "$K" k-r1-read
printf 'prs:\n  - name: k-r1-read\n    status: in-progress\n' > "$K/openspec/workplan.yaml"
KC="$K/openspec/changes/k-r1-read"
KSTORE="$OPSX_STATE_DIR-protected/test-runs/k-replay/k-r1-read.jsonl"
vrec() { # <passed> <skipped> <檔>…：vitest 的輸出寫成一筆紀錄，每檔同樣的計數
  local p="$1" s="$2" f out=$' RUN  v2.1.8 /x\n\n' n=0 fl sum=""
  fl="($((p + s)) tests"; [ "$s" = 0 ] || fl="$fl | $s skipped"; fl="$fl)"
  for f in "${@:3}"; do
    if [ "$p" = 0 ]; then out="$out ↓ |ring3| $f $fl"$'\n'; else out="$out ✓ $f $fl 3ms"$'\n'; fi
    n=$((n + 1))
  done
  [ "$p" = 0 ] || sum="$((p * n)) passed"
  [ "$s" = 0 ] || sum="${sum:+$sum | }$((s * n)) skipped"
  printf '%s\n      Tests  %s (%d)\n' "$out" "$sum" "$(((p + s) * n))" \
    | opsx test-record add --source hook --card k-r1-read --repo "$K" --cmd "pnpm vitest run ${*:3}" >/dev/null || fail "vitest add 失敗：$*"
}
while IFS='|' read -r sha ring3 skipped msg; do
  rm -f "$KSTORE"
  cp "$F/tasks-$sha.md" "$KC/tasks.md"
  cp "$F/gates.md" "$KC/gates.md"
  printf 'change %s\n' "$sha" > "$K/packages/db/src/queries/acl-predicate.test.ts"
  assert_no_file "$KSTORE"
  vrec 3 0 $OTHER
  [ "$skipped" = no ] || vrec 0 5 $ring3
  out="$(run_hook openspec-commit-gate.sh "$(j "$K" "git commit -m \"$msg\"")")"
  assert_eq "$(decision "$out")" deny "${sha}：ring3 沒真的跑要擋"
  for f in $ring3; do has "$out" "$f" || fail "$sha 要列出 ${f}：$(reason "$out")"; done
  for f in $OTHER; do ! has "$out" "${f}：" || fail "$sha 綠的 $f 不該列：$(reason "$out")"; done
  vrec 5 0 $ring3
  out="$(run_hook openspec-commit-gate.sh "$(j "$K" "git commit -m \"$msg\"")")"
  assert_eq "$(decision "$out")" allow "${sha}：補上 passed 5、skipped 0 的紀錄後放行：$(reason "$out")"
done <<'EOF'
81778c3fab|apps/web/server/lib/kb/__tests__/kb-acl-differential.integration.test.ts packages/db/src/queries/__tests__/doc-read-ancestry.integration.test.ts packages/db/src/queries/__tests__/doc-read-grants.integration.test.ts|yes|feat(acl): read documents through folder grants and grants to a department, group, project or company (k-r1-read doc-read-grants)
d2133ffae1|apps/web/server/lib/kb/__tests__/kb-acl-differential.integration.test.ts packages/db/src/queries/__tests__/doc-read-ancestry.integration.test.ts|no|feat(acl): read Knowledge documents through their space ancestry, with restricted folders and the company member leg (k-r1-read doc-read-ancestry)
EOF

echo "commit-gate-test-record ok"
