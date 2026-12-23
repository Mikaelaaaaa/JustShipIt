#!/usr/bin/env bash
# opsx todo：每張沒歸檔、沒被人停下的卡（含子 change）的每個 open gate 照 gate 規則分類，分到協調者的印一行。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/coordinator-todo/specs/coordinator-todo/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

R="$OPSX_CODE_ROOT/demo"; mkdir -p "$R/.git" "$R/openspec/changes/archive"
A="$R/openspec/changes/a"
mkcard() { # mkcard <卡目錄>
  mkdir -p "$1"
  printf 'schema: opsx\ncreated: 2026-12-10\nkind: dev\n' > "$1/.openspec.yaml"
  printf -- '---\ntype: 功能\nsource: me\nfound: 2026-12-10\n---\n\n## 一句話\n\nx\n' > "$1/inbox.md"
  printf '## 1\n\n- [ ] 1.1 a\n' > "$1/tasks.md"
}
mkcard "$A"
# disp <none|autopilot|interactive|human-stopped>：demo/a 的派工狀態
disp() {
  case "$1" in
    none) printf '{}' ;;
    human-stopped) printf '{"demo/a":{"mode":"stopped","stopped_mode":"autopilot","stopped_by":"human","agent":"claude","pane":"p1"}}' ;;
    *) printf '{"demo/a":{"mode":"%s","agent":"claude","pane":"p1"}}' "$1" ;;
  esac > "$OPSX_STATE_DIR/dispatch.json"
}
todo() { opsx todo > "$FX/out" 2> "$FX/err"; }

# ========== 一張卡兩個 gate 都列（正例）==========
disp autopilot
cat > "$A/gates.md" <<'EOF'
## g1
type: decision
needs: run
by: coordinator
status: open
問題: 跑 a 的測試
建議: pnpm vitest run a.test.ts

## g2
type: decision
status: open
問題: 用哪個欄位
建議: A
EOF
todo || fail "rc：$(cat "$FX/err")"
assert_eq "$(cat "$FX/out")" "$(printf 'demo/a\tg1\trun\tpnpm vitest run a.test.ts\ndemo/a\tg2\tjudge\t用哪個欄位')" "兩個 gate 各一行"

# ========== 哪些 gate 算協調者待辦（Scenario Outline）==========
# 派工|gate 欄位（\n 分行）|行數|類別
RUN='type: decision\nneeds: run\nby: coordinator\n問題: 跑測試\n建議: pnpm vitest run a.test.ts'
JUDGE='type: decision\n問題: 選哪個\n建議: A'
for row in "autopilot|$RUN|1|run" \
           "autopilot|$JUDGE|1|judge" \
           "autopilot|type: approval\naction: push\n問題: 要 push\n建議: 允許|0|-" \
           "autopilot|$JUDGE\nwaits-on: other-card|0|-" \
           "autopilot|type: decision\n問題: 選哪個|0|-" \
           "none|$RUN|0|-" \
           "none|$JUDGE|1|judge" \
           "interactive|$JUDGE|0|-" \
           "autopilot|$JUDGE\nby: user|0|-" \
           "autopilot|type: decision\nneeds: run\nby: coordinator\n問題: 推上去\n建議: git push --force|0|-" \
           "human-stopped|$JUDGE|0|-"; do
  IFS='|' read -r mode gate n kind <<< "$row"
  disp "$mode"
  printf "## g1\nstatus: open\n$gate\n" > "$A/gates.md"
  todo || fail "[$row] rc：$(cat "$FX/err")"
  assert_eq "$(grep -c . "$FX/out" || true)" "$n" "[$row] 行數：$(cat "$FX/out")"
  [ "$kind" = - ] || assert_eq "$(cut -f3 "$FX/out")" "$kind" "[$row] 類別"
done

# ========== 子 change 的 gate 標出子 change（正例）==========
disp autopilot
printf '## g1\ntype: decision\nstatus: answered\nanswer: A\n' > "$A/gates.md"
mkdir -p "$A/subs/s1"
printf '## g3\ntype: decision\nstatus: open\n問題: 要不要分頁\n建議: A\n' > "$A/subs/s1/gates.md"
todo || fail "子 change rc：$(cat "$FX/err")"
assert_eq "$(cat "$FX/out")" "$(printf 'demo/a/s1\tg3\tjudge\t要不要分頁')" "子 change 的 gate"
rm -r "$A/subs"

# ========== coordinate 會自己代跑的白名單題不列，跟 Stop hook 一致（design D29）==========
use_fake_sandbox
WT="$FX/wt-a"; mkdir -p "$WT"
printf '{"demo/a":{"mode":"autopilot","agent":"claude","pane":"p1","worktree":"%s"}}' "$WT" > "$OPSX_STATE_DIR/dispatch.json"
printf '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑測試\n建議: pnpm vitest run a.test.ts\n\n## g2\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑一下\n建議: make check\n' > "$A/gates.md"
todo || fail "白名單 rc：$(cat "$FX/err")"
assert_eq "$(cat "$FX/out")" "$(printf 'demo/a\tg2\trun\tmake check')" "coordinate 會代跑的白名單題不列，非白名單照列"
# 子 change 的白名單題看主卡的 worktree，一樣不列
printf '## g1\ntype: decision\nstatus: answered\nanswer: A\n' > "$A/gates.md"
mkdir -p "$A/subs/s1"
printf '## g5\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑測試\n建議: pnpm vitest run a.test.ts\n' > "$A/subs/s1/gates.md"
todo || fail "子 change 白名單 rc：$(cat "$FX/err")"
assert_eq "$(cat "$FX/out")" "" "子 change 的白名單題也不列"
rm -r "$A/subs"
# worktree 不在：coordinate 不代跑，照列（反例）
printf '{"demo/a":{"mode":"autopilot","agent":"claude","pane":"p1","worktree":"%s"}}' "$FX/no-such-wt" > "$OPSX_STATE_DIR/dispatch.json"
printf '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑測試\n建議: pnpm vitest run a.test.ts\n' > "$A/gates.md"
todo || fail "沒 worktree rc：$(cat "$FX/err")"
assert_eq "$(cat "$FX/out")" "$(printf 'demo/a\tg1\trun\tpnpm vitest run a.test.ts')" "worktree 不在的白名單題照列"
disp autopilot

# 多行問題與 TAB 壓成空白，欄位數不變
printf '## g4\ntype: decision\nstatus: open\n問題: 第一行\n  第二行\t有 tab\n建議: A\n' > "$A/gates.md"
todo || fail "多行 rc：$(cat "$FX/err")"
assert_eq "$(cat "$FX/out")" "$(printf 'demo/a\tg4\tjudge\t第一行 第二行 有 tab')" "多行問題壓成一行"

# ========== 已答與已歸檔的不列（反例）==========
printf '## g1\ntype: decision\nstatus: answered\n問題: 選哪個\n建議: A\nanswer: A\n' > "$A/gates.md"
B="$R/openspec/changes/archive/2026-12-01-b"; mkcard "$B"
printf '## g2\ntype: decision\nstatus: open\n問題: 選哪個\n建議: A\n' > "$B/gates.md"
todo; rc=$?
assert_eq "$rc" 0 "沒有待辦結束碼 0：$(cat "$FX/err")"
assert_eq "$(cat "$FX/out")" "" "已答與已歸檔都不列"

# 參數不收
assert_rc 2 opsx todo --foo

echo "todo ok"
