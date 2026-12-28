#!/usr/bin/env bash
# Stop hook：dispatch 把卡標成 stopped（人按了停止）時放行，不擋、不計次、不開「卡在接」gate；其他模式照擋。
# 驗收：specs/stop-gate/spec.md（dispatch 標 stopped 的卡放行）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

R="$(mk_repo Acmecorp-AI)"
mkdir -p "$R/openspec/changes/archive"
C="$R/openspec/changes/eval-core"; mk_change "$R" eval-core
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$C/.openspec.yaml"
printf '## 1. x\n\n- [x] 1.1 a\n- [ ] 1.2 b\n' > "$C/tasks.md"
mode() { printf '{"Acmecorp-AI/eval-core":{"mode":"%s","pane":"w1:p1"}}' "$1" > "$OPSX_STATE_DIR/dispatch.json"; }
mkdir -p "$FX/cbin"
printf '#!/usr/bin/env bash\nexec bash "%s/tests/fakes/herdr" "$@"\n' "$OPSX_ROOT" > "$FX/cbin/herdr"; chmod +x "$FX/cbin/herdr"
stop() { printf '{"cwd":"%s","stop_hook_active":false}' "$R" | PATH="$FX/cbin:$PATH" OPSX_FAKE_LOG="$FX/coord.log" OPSX_TEST_COORDINATOR_UP=1 bash "$H/openspec-stop-gate.sh" 2>/dev/null; }
blocked() { [ "$(printf '%s' "$1" | jq -r '.decision // "allow"')" = block ]; }

# 標 stopped：連停 5 次（超過 MAX_BLOCKS）都放行，不寫 gates.md、不留擋停次數
mode stopped
for i in 1 2 3 4 5; do
  out="$(stop)"; assert_eq "$?" 0 "stopped 第 $i 次以 0 結束"
  [ -z "$out" ] || fail "stopped 第 $i 次要放行：$out"
done
assert_no_file "$C/gates.md"
assert_no_file "$OPSX_STATE_DIR/stop-chain/Acmecorp-AI-eval-core"
# 看板讀的停住紀錄寫成「人按了停止」（D8）
assert_eq "$(head -1 "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core")" "人按了停止" "stopped 放行要寫停住紀錄"

# 反例：autopilot 照擋，原因是 tasks.md 還有沒勾的 task
mode autopilot
out="$(stop)"; blocked "$out" || fail "autopilot 要照擋：$out"
printf '%s' "$out" | jq -r '.reason' | grep -q 'task 沒勾' || fail "擋停原因要提到沒勾的 task：$out"

# 人按停止時清掉擋停次數；重派後從 0 算
SC="$OPSX_STATE_DIR/stop-chain/Acmecorp-AI-eval-core"
rm -f "$SC"; mode autopilot; stop >/dev/null; stop >/dev/null
assert_eq "$(cut -d' ' -f2 "$SC")" 2 "fixture：擋停了 2 次"
mode stopped; out="$(stop)"; [ -z "$out" ] || fail "stopped 要放行：$out"
assert_no_file "$SC"
mode autopilot; out="$(stop)"; blocked "$out" || fail "重派後照擋：$out"
assert_eq "$(cut -d' ' -f2 "$SC")" 1 "重派後從 0 算，擋一次是 1"

# 哪個條目 stopped 算人按了停止
entries() { printf '%s' "$1" > "$OPSX_STATE_DIR/dispatch.json"; }
released() { # <說明>
  local out; rm -f "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core"; out="$(stop)"
  [ -z "$out" ] || fail "$1 要放行：$out"
  assert_eq "$(head -1 "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core")" "人按了停止" "$1 的停住紀錄"
}
entries '{"Acmecorp-AI/eval-core":{"mode":"autopilot","pane":"w1:p1","feature":"f"},"Acmecorp-AI/@f":{"mode":"stopped","pane":"w1:p1"}}'
released "帶 feature f、@f 是 stopped"
entries '{"Acmecorp-AI/eval-core":{"mode":"autopilot","pane":"w1:p1","feature":"f"},"Acmecorp-AI/@f":{"mode":"autopilot","pane":"w1:p1"}}'
out="$(stop)"; blocked "$out" || fail "卡與 @f 都是 autopilot 要擋：$out"
entries '{"Acmecorp-AI/eval-core":{"mode":"autopilot","pane":"w1:p1"},"Acmecorp-AI/@f":{"mode":"stopped","pane":"w1:p1"}}'
out="$(stop)"; blocked "$out" || fail "沒帶 feature，別的 feature 停了不算：$out"
# worktree 名跟卡名不同：沒有 eval-core 條目，ec-wt 條目是 stopped
WT="$R/.claude/worktrees/ec-wt"
git -C "$R" worktree add -q -b feat/eval-core/wt "$WT"
entries '{"Acmecorp-AI/ec-wt":{"mode":"stopped","pane":"w1:p1"}}'
rm -f "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core"
out="$(printf '{"cwd":"%s","stop_hook_active":false}' "$WT" | PATH="$FX/cbin:$PATH" OPSX_FAKE_LOG="$FX/coord.log" OPSX_TEST_COORDINATOR_UP=1 bash "$H/openspec-stop-gate.sh" 2>/dev/null)"
[ -z "$out" ] || fail "worktree 名條目 stopped 要放行：$out"
assert_eq "$(head -1 "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core")" "人按了停止" "worktree 名條目的停住紀錄"
# 子殼分支在主 checkout（沒有 worktree 名可退）：主卡條目 stopped 就放行（sub-branch-autopilot-mode R1.1）
mkdir -p "$C/subs/s"; cp "$C/.openspec.yaml" "$C/tasks.md" "$C/subs/s/"
git -C "$R" checkout -q -b 'feat/eval-core--s/u'
entries '{"Acmecorp-AI/eval-core":{"mode":"stopped","pane":"w1:p1"}}'
rm -rf "$OPSX_STATE_DIR/stop-said"
out="$(stop)"
[ -z "$out" ] || fail "子殼分支、主卡 stopped 要放行：$out"
# 停住紀錄寫在主卡名下：看板 main_node 與 coordinate 用主卡名讀（sub-branch-autopilot-mode R2.1）
assert_eq "$(head -1 "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core" 2>/dev/null)" "人按了停止" "子殼分支的停住紀錄寫在主卡名下"
# feature session 的 @f 被停止：子殼分支也查得到主卡條目帶的 feature（R2.2）
entries '{"Acmecorp-AI/eval-core":{"mode":"autopilot","pane":"w1:p1","feature":"f"},"Acmecorp-AI/@f":{"mode":"stopped","pane":"w1:p1"}}'
rm -rf "$OPSX_STATE_DIR/stop-said"
out="$(stop)"
[ -z "$out" ] || fail "子殼分支、主卡帶 feature f、@f 是 stopped 要放行：$out"
assert_eq "$(head -1 "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core" 2>/dev/null)" "人按了停止" "子殼分支、@f 停止的停住紀錄"
entries '{"Acmecorp-AI/eval-core":{"mode":"autopilot","pane":"w1:p1"}}'
out="$(stop)"; blocked "$out" || fail "子殼分支、主卡 autopilot 照擋：$out"
echo ok
