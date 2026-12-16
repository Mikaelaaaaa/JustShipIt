#!/usr/bin/env bash
# 判斷型待辦交一次性 claude -p：playbook 夠短、起的條件、prompt 帶齊判斷材料與點名的規格段、不送頻道、出錯或沒作答就轉使用者。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/one-shot-judge-wake/specs/coordinator-one-shot/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"

PLAYBOOK="$OPSX_ROOT/skills/lead/references/one-shot.md"

# ========== playbook 大小（正例）==========
assert_file "$PLAYBOOK"
size="$(wc -c < "$PLAYBOOK" | tr -d ' ')"
[ "$size" -le 6000 ] || fail "playbook 要 ≤ 6000 bytes，現在 $size"
for s in 'opsx answer' '依據：' 'by: user' '規格已在 prompt，不要再讀檔' '同一輪的題目在同一步一起答'; do
  grep -qF -- "$s" "$PLAYBOOK" || fail "playbook 要寫 $s"
done

! grep -qiE '10000|token' "$PLAYBOOK" || fail "playbook 不寫 token 上限"

# ========== playbook 不帶整份 lead skill（反例）==========
! grep -qF '## Duties' "$PLAYBOOK" || fail "playbook 不能帶 lead skill 的 ## Duties"

printf '{}' > "$DISP"
mkcard a
A="$R/openspec/changes/a"
C="$OPSX_FAKE_CLAUDE_DIR"
# gate <id> <問題>：一題有建議的 decision gate（judge 待辦）的整段
gate() { printf '## %s\ntype: decision\nstatus: open\n問題: %s\n選項: 用 A (Recommended) | 用 B\n建議: 用 A\n證據: x.py:1\n' "$1" "$2"; }
# judges <件數>：卡 a 的 gates.md 有 g1..gN 這幾題 judge 待辦；0 件時沒有 gates.md。看板資料帶第一題的 waiting
judges() {
  local i; rm -f "$A/gates.md"
  for ((i = 1; i <= $1; i++)); do gate "g$i" "問題 $i" >> "$A/gates.md"; done
  cards '[{"slug":"a","section":"等待中","waiting":{"type":"等待決定","gate_id":"g1","question":"問題 1","recommended":"用 A","options":["用 A","用 B"],"items":[],"needs":null,"by":null,"waits_on":null,"action":null}}]'
}
# 一次性在背景跑完前先放掉的狀態
reset_claude() { rm -f "$C"/calls "$C"/stdin.* "$C"/out* "$C"/answer* "$C"/rc; }
calls() { if [ -f "$C/calls" ]; then grep -c . "$C/calls"; else echo 0; fi; }
wait_for() { local n=0; until grep -q -- "$2" "$1" 2>/dev/null || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done; grep -q -- "$2" "$1" 2>/dev/null; }
# 一次性的鎖放掉為止（最多 10 秒）：上一個一次性結束後才開下一列
wait_unlocked() {
  local n=0
  until "$(cat "$OPSX_STATE_DIR/python")" -I -c 'import fcntl, sys
f = open(sys.argv[1], "a")
fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)' "$OPSX_STATE_DIR/oneshot.lock" 2>/dev/null || [ "$n" -ge 100 ]; do sleep 0.1; n=$((n + 1)); done
}
coord() { # <長駐狀態：idle|working|不在>
  if [ "$1" = 不在 ]; then unset OPSX_TEST_COORDINATOR_UP OPSX_TEST_COORD_STATUS
  else export OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_COORD_STATUS="$1"; fi
}

# ========== 起一次性的條件（Scenario Outline，正例＋反例）==========
# 待辦|長駐|在跑|次數
while IFS='|' read -r n st running want; do
  judges "$n"; coord "$st"; reset_claude; : > "$C/hold"
  if [ "$running" = 已在跑 ]; then
    round || fail "[$n $st $running] 先起一個 rc：$(cat "$FX/out")"
    wait_for "$C/calls" . || fail "[$n $st $running] 先起的一次性沒跑：$(cat "$LOG")"
  fi
  before="$(calls)"
  round || fail "[$n $st $running] rc：$(cat "$FX/out")"
  [ "$want" = 0 ] || wait_for "$C/calls" . || fail "[$n $st $running] fake claude 沒被起：$(cat "$LOG")"
  assert_eq "$(( $(calls) - before ))" "$want" "[$n $st $running] fake claude 被起的次數：$(cat "$LOG")"
  assert_eq "$(grep -c 'ok   起一次性' "$LOG")" "$want" "[$n $st $running] log 記起一次性：$(cat "$LOG")"
  rm -f "$C/hold"; wait_unlocked
done <<'ROWS'
1|idle|沒在跑|1
3|idle|沒在跑|1
0|idle|沒在跑|0
1|working|沒在跑|0
1|idle|已在跑|0
1|不在|沒在跑|1
ROWS
coord 不在

# ========== prompt 帶齊判斷材料（正例）==========
mkdir -p "$R/docs"; printf '# 規格\n## 欄位\n用 A。\n' > "$R/docs/spec.md"
printf -- '---\ntype: 功能\nspec: docs/spec.md\n---\n\n## 一句話\nx\n' > "$A/inbox.md"
gate g2 用哪個欄位 > "$A/gates.md"
cards '[{"slug":"a","section":"等待中"}]'
reset_claude; : > "$C/hold"
round || fail "prompt rc：$(cat "$FX/out")"
wait_for "$C/calls" . || fail "fake claude 沒被起：$(cat "$LOG")"
P="$C/stdin.1"
grep -qF "$(printf 'demo/a\tg2\tjudge\t用哪個欄位')" "$P" || fail "prompt 要有 todo 行：$(cat "$P")"
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import sys; sys.exit(open(sys.argv[2]).read() not in open(sys.argv[1]).read())' "$P" "$A/gates.md" \
  || fail "prompt 要有 g2 在 gates.md 的整段：$(cat "$P")"
grep -qF 'docs/spec.md' "$P" || fail "prompt 要有 spec 路徑：$(cat "$P")"
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import sys; sys.exit(open(sys.argv[2]).read() not in open(sys.argv[1]).read())' "$P" "$OPSX_ROOT/references/principles/ponytail.md" \
  || fail "prompt 要有 ponytail 全文"
# 原則檔清單跟 INDEX.md 固定讀的清單 grill 那列相同（協調者判 gate 那列寫「同 grill 那列」）
grep -qF '| 協調者判 gate | 先讀卡片 `spec:` 指的規格，再讀同 grill 那列 |' "$OPSX_ROOT/references/principles/INDEX.md" || fail "INDEX 協調者判 gate 那列變了，對照這裡"
for p in $(grep -F '| explore 寫方向、grill 寫每個 D' "$OPSX_ROOT/references/principles/INDEX.md" | cut -d'|' -f3 | tr '、' ' '); do
  grep -qF "$(head -1 "$OPSX_ROOT/references/principles/$p.md")" "$P" || fail "prompt 要有 $p 全文"
done
"$(cat "$OPSX_STATE_DIR/python")" -I - "$C/calls" "$OPSX_ROOT" "$R" <<'PY' || fail "參數不對：$(cat "$C/calls")"
import json, os, sys
call = json.loads(open(sys.argv[1]).readline())
argv = call["argv"]
assert "-p" in argv, argv
# --bare 不讀 OAuth 登入（只認 ANTHROPIC_API_KEY），--safe-mode 一樣不載 CLAUDE.md 與 hooks、認證照常
assert "--safe-mode" in argv and "--bare" not in argv, argv
assert argv[argv.index("--output-format") + 1] == "json", argv
assert argv[argv.index("--system-prompt-file") + 1] == os.path.join(sys.argv[2], "skills/lead/references/one-shot.md"), argv
i = argv.index("--allowedTools")
assert argv[i + 1:] == ["Bash(opsx answer:*)", "Bash(opsx log:*)", "Bash(opsx todo:*)", "Read"], argv[i + 1:]
assert argv[argv.index("--tools") + 1] == "Bash,Read", argv
assert os.path.realpath(call["cwd"]) == os.path.realpath(sys.argv[3]), call["cwd"]
PY
rm -f "$C/hold"; wait_unlocked

# ========== 規格段落放進 prompt（Scenario Outline）==========
# 長段 F2-4 有 9000 字，超過一題能放的量
"$(cat "$OPSX_STATE_DIR/python")" -I - "$R/docs" <<'PY'
import os, sys
d = sys.argv[1]
open(os.path.join(d, "spec.md"), "w").write("# 規格\n前言\n\n## 欄位\n欄位內文 A\n### F2-1 子段\n子段內文 B\n\n```\n## 圍欄裡不是標題\n```\n\n## F2-3 權限\n權限內文 C\n\n## F2-4 長段\n" + "長" * 9000 + "\n### F2-5 長段的子段\n子段內文 D\n")
open(os.path.join(d, "spec-F9.r12.2026.md"), "w").write("# 另一份\n## 甲\n甲內文 E\n## 乙\n乙內文 F\n")
PY
# spec_case <證據> <prompt 要有，| 分隔> <prompt 不能有，| 分隔>
spec_case() {
  local s; local -a want not
  printf -- '---\ntype: 功能\nspec: %s\n---\n' "${SPEC:-docs/spec.md, docs/spec-F9.r12.2026.md}" > "$A/inbox.md"
  gate g2 用哪個欄位 | sed "s#^證據: .*#證據: $1#" > "$A/gates.md"
  cards '[{"slug":"a","section":"等待中"}]'
  reset_claude
  round || fail "[$1] rc：$(cat "$FX/out")"
  wait_for "$C/calls" . || fail "[$1] fake claude 沒被起：$(cat "$LOG")"
  wait_unlocked
  IFS='|' read -r -a want <<< "$2"; IFS='|' read -r -a not <<< "$3"
  for s in "${want[@]}"; do grep -qF -- "$s" "$C/stdin.1" || fail "[$1] prompt 要有 ${s}：$(head -c 3000 "$C/stdin.1")"; done
  for s in "${not[@]}"; do ! grep -qF -- "$s" "$C/stdin.1" || fail "[$1] prompt 不能有 ${s}：$(head -c 3000 "$C/stdin.1")"; done
}
# 段名、編號、檔名加行號都算點名；子段跟著母段，其他段與目錄不放
spec_case 'docs/spec.md「欄位」' '欄位內文 A|子段內文 B|圍欄裡不是標題|第 4–12 行' '權限內文 C|甲內文 E|規格目錄'
spec_case '規格 spec F2-3' '權限內文 C' '欄位內文 A|規格目錄'
spec_case 'spec-F9.r12:5' '乙內文 F' '甲內文 E|欄位內文 A|規格目錄'
spec_case 'spec-F9.r12 :3-5' '甲內文 E|乙內文 F' '欄位內文 A|規格目錄'
# 沒點名、同名的別份檔案、編號只對到一半：只放目錄
spec_case 'x.py:1' '規格目錄|第 13–15 行 ## F2-3 權限|docs/spec-F9.r12.2026.md|## 乙' '權限內文 C|甲內文 E|圍欄裡不是標題'
spec_case 'other/spec.md:4，AF2-3，F2-30' '規格目錄' '欄位內文 A|權限內文 C'
# 點名的段太大：只放那段自己的目錄
spec_case '規格 F2-4' '規格目錄|### F2-5 長段的子段' '長長長|子段內文 D|## 欄位'
# spec: 是目錄、讀不到
SPEC=docs spec_case 'spec-F9.r12「甲」' '甲內文 E' '欄位內文 A|規格目錄'
SPEC=docs spec_case 'x.py:1' '規格目錄|docs/spec.md|docs/spec-F9.r12.2026.md' '甲內文 E|## 乙'
SPEC=docs/none.md spec_case 'x.py:1' '讀不到' '規格目錄'
printf -- '---\ntype: 功能\nspec: docs/spec.md\n---\n' > "$A/inbox.md"

# ========== 判斷事件不送長駐 session（反例）==========
fake_channel "$FX/chan.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
cp "$FX/chan.json" "$OPSX_STATE_DIR/coordinator-channel.json"
coord idle
gate g2 用哪個欄位 > "$A/gates.md"
cards '[{"slug":"a","section":"等待中","waiting":{"type":"等待決定","gate_id":"g2","question":"用哪個欄位","recommended":"用 A","options":["用 A","用 B"],"items":[],"needs":null,"by":null,"waits_on":null,"action":null}}]'
reset_claude; : > "$C/hold"
round || fail "channel rc：$(cat "$FX/out")"
grep -q 'ok   起一次性' "$LOG" || fail "要起一次性：$(cat "$LOG")"
! grep -q '^channel .*g2' "$OPSX_FAKE_LOG" || fail "judge 事件不能送頻道：$(cat "$OPSX_FAKE_LOG")"
! grep -q '^notification show .*g2' "$OPSX_FAKE_LOG" || fail "judge 事件不發桌面通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$C/hold"; wait_unlocked
coord 不在

# result <usage 加總> <is_error> <已答|仍 open>：fake claude 印這個結果；已答時它用真的 opsx answer 答 g2，跑一輪並等一次性結束
result() {
  local in=$(($1 / 4)) out=$(($1 / 4)) cc=$(($1 / 4))
  gate g2 用哪個欄位 > "$A/gates.md"
  cards '[{"slug":"a","section":"等待中"}]'
  reset_claude
  printf '{"type":"result","is_error":%s,"num_turns":2,"result":"demo/a g2","usage":{"input_tokens":%d,"output_tokens":%d,"cache_creation_input_tokens":%d,"cache_read_input_tokens":%d}}\n' \
    "$2" "$in" "$out" "$cc" $(($1 - in - out - cc)) > "$C/out"
  [ "$3" = 已答 ] && printf 'bash "%s/bin/opsx" answer a --gate g2 --by coordinator --repo "%s" -- "協調者判斷：用 A。依據：ponytail——最少的新程式" > "%s/answer.log" 2>&1\n' "$OPSX_ROOT" "$R" "$FX" > "$C/answer"
  round || fail "[$*] rc：$(cat "$FX/out")"
  wait_for "$LOG" '一次性結束' || fail "[$*] 一次性要結束：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/oneshot.out")"
  wait_unlocked
  if [ "$3" = 已答 ]; then grep -q '^status: answered' "$A/gates.md" || fail "[$*] fake claude 要答掉 g2：$(cat "$FX/answer.log")"; fi
}

# ========== 轉使用者的原因（Scenario Outline，反例）==========
# usage 加總|is_error|狀態|原因
while IFS='|' read -r total err st why; do
  result "$total" "$err" "$st"
  grep -q '^by: user$' "$A/gates.md" || fail "[$total $err $st] g2 要有 by: user：$(cat "$A/gates.md")"
  assert_eq "$(count "^notification show \\[demo/a\\] gate g2 轉給你：$why ")" 1 "[$total $err $st] 通知一次，標題含 ${why}：$(cat "$OPSX_FAKE_LOG")"
done <<'ROWS'
3000|true|仍 open|一次性出錯
3000|false|仍 open|沒有作答
3000|true|已答|一次性出錯
ROWS
# 轉人之後這題不再是 judge 待辦：下一輪不再起一次性
reset_claude
round || fail "轉人後 rc：$(cat "$FX/out")"
! grep -q '起一次性' "$LOG" || fail "by: user 的題不再起一次性：$(cat "$LOG")"

# ========== 用量再大，答完就不轉人（正例）：四個欄位只記 log ==========
result 40000 false 已答
! grep -q '^by: user' "$A/gates.md" || fail "答完不加 by: user：$(cat "$A/gates.md")"
assert_eq "$(count '轉給你')" 0 "答完不通知：$(cat "$OPSX_FAKE_LOG")"
grep -qF '一次性結束：exit 0，步數 2、input 10000、output 10000、cache 寫入 10000、cache 讀取 10000' "$LOG" || fail "用量要記 log：$(cat "$LOG")"

! grep -q Traceback "$OPSX_STATE_DIR/oneshot.out" || fail "子程序不該丟例外：$(cat "$OPSX_STATE_DIR/oneshot.out")"

echo "coordinator-one-shot ok"
