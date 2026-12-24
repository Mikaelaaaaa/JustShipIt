#!/usr/bin/env bash
# 判斷型待辦交一次性 claude -p：playbook 夠短、起的條件、prompt 帶齊判斷材料與點名的規格段、不送頻道、出錯或沒作答就轉使用者。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/one-shot-judge-wake/specs/coordinator-one-shot/spec.md、
# openspec/changes/oneshot-load-limits/specs/coordinator-one-shot/spec.md（題數上限、協調者 working 照起）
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
coord() { # <長駐狀態：idle|working|不在|讀不懂>
  unset OPSX_TEST_AGENT_GET_RAW
  if [ "$1" = 不在 ]; then unset OPSX_TEST_COORDINATOR_UP OPSX_TEST_COORD_STATUS
  elif [ "$1" = 讀不懂 ]; then export OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_AGENT_GET_RAW='herdr 回了看不懂的東西'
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
1|working|沒在跑|1
1|idle|已在跑|0
1|不在|沒在跑|1
1|讀不懂|沒在跑|1
0|working|沒在跑|0
ROWS
coord 不在

# ========== 一次最多放輪數上限一半的題（Scenario Outline，正例＋反例）==========
# 上限|待辦|放入。輪數上限是常數，這裡直接改模組上的值，照 coordinate 的方式組 prompt
while IFS='|' read -r max n want; do
  judges "$n"
  "$(cat "$OPSX_STATE_DIR/python")" -I - "$OPSX_ROOT/bin/lib" "$R" "$A" "$max" "$n" "$want" <<'PY' || fail "[$max $n] 放入題數不對"
import sys
sys.path.insert(0, sys.argv[1]); import oneshot
top, a, oneshot.MAX_TURNS, n, want = sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6])
rows = [(("demo/a", "g%d" % i, "judge", "問題 %d" % i), a, a, "") for i in range(1, n + 1)]
text, taken = oneshot.prompt(top, rows, [])
assert text.startswith("這輪要判斷的 gate 有 %d 題" % want), text[:80]
assert text.count("\n## 第 ") == want, text.count("\n## 第 ")
# 照 todo 順序取前面的題
assert [r[0][1] for r in taken] == ["g%d" % i for i in range(1, want + 1)], taken
PY
done <<'ROWS'
8|3|3
8|10|4
8|4|4
8|5|4
9|10|4
ROWS
# 組不出的題不佔名額：第 1 題組不出，放第 2–5 題
judges 6
"$(cat "$OPSX_STATE_DIR/python")" -I - "$OPSX_ROOT/bin/lib" "$R" "$A" <<'PY' || fail "組不出的題不能佔名額"
import sys
sys.path.insert(0, sys.argv[1]); import oneshot
top, a = sys.argv[2], sys.argv[3]
rows = [(("demo/a", "g%d" % i, "judge", "問題 %d" % i), a, a, "") for i in range(1, 7)]
rows[0] = (("demo/a", "g9", "judge", "沒有這題"), a, a, "")
skipped = []
text, taken = oneshot.prompt(top, rows, skipped)
assert [r[0][1] for r, _ in skipped] == ["g9"], skipped
assert [r[0][1] for r in taken] == ["g2", "g3", "g4", "g5"], taken
PY

# ========== 放不下的題下一個一次性再處理（反例）==========
# 上限 8、6 題：fake claude 把 prompt 裡的每一題都答掉就結束
judges 6; coord 不在; reset_claude; : > "$FX/answer.log"
cat > "$C/answer" <<EOF
n=\$(grep -c . "$C/calls")
for g in \$(sed -n 's/^## 第 [0-9]* 題 demo\/a \(g[0-9]*\)\$/\1/p' "$C/stdin.\$n"); do
  bash "$OPSX_ROOT/bin/opsx" answer a --gate "\$g" --by coordinator --repo "$R" -- "協調者判斷：用 A。依據：ponytail" >> "$FX/answer.log" 2>&1
done
EOF
round || fail "6 題第一輪 rc：$(cat "$FX/out")"
wait_for "$LOG" '一次性結束' || fail "第一個一次性要結束：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/oneshot.out")"
wait_unlocked
grep -q '^這輪要判斷的 gate 有 4 題' "$C/stdin.1" || fail "第一個一次性放 4 題：$(head -1 "$C/stdin.1")"
assert_eq "$(sed -n 's/^## 第 [0-9]* 題 demo\/a //p' "$C/stdin.1" | tr '\n' ' ')" "g1 g2 g3 g4 " "第一個一次性放前 4 題"
assert_not_grep '^by: user' "$A/gates.md"
assert_eq "$(count 'gate g[56] ')" 0 "沒放進去的題不通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^status: answered' "$A/gates.md")" 4 "第一個一次性答掉 4 題：$(cat "$FX/answer.log")"
round || fail "6 題第二輪 rc：$(cat "$FX/out")"
wait_for "$LOG" '一次性結束' || fail "第二個一次性要結束：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/oneshot.out")"
wait_unlocked
assert_eq "$(sed -n 's/^## 第 [0-9]* 題 demo\/a //p' "$C/stdin.2" | tr '\n' ' ')" "g5 g6 " "第二個一次性放後 2 題"
assert_eq "$(grep -c '^status: answered' "$A/gates.md")" 6 "6 題都答掉：$(cat "$FX/answer.log")"
assert_not_grep '^by: user' "$A/gates.md"

# ========== 多個 repo 輪流（R2.1，反例）：題多的 repo 不能讓別的 repo 一直等 ==========
# demo 的卡 a 有 6 題、other 的卡 x 有 1 題；第二個一次性要輪到 other
R2="$(mk_repo other)"; X="$R2/openspec/changes/x"; mkdir -p "$X"; printf -- '- [ ] 1.1 x\n' > "$X/tasks.md"
gate gx 別的 repo 的題 > "$X/gates.md"
judges 6
"$(cat "$OPSX_STATE_DIR/python")" -I - "$OPSX_TEST_COLLECT_JSON" "$R2" <<'PY'
import json, sys
path, other = sys.argv[1], sys.argv[2]
data = json.load(open(path))
data["repo_paths"]["other"] = other
x = dict(data["cards"][0], repo="other", slug="x", path=other + "/openspec/changes/x", waiting=None)
data["cards"].append(x)
json.dump(data, open(path, "w"), ensure_ascii=False)
PY
rm -f "$MEMO"; reset_claude; : > "$FX/answer.log"
cat > "$C/answer" <<EOF
n=\$(grep -c . "$C/calls")
top=\$(sed -n 's/^這輪要判斷的 gate 有 [0-9]* 題，照 playbook 逐題判斷。repo 主 checkout：//p' "$C/stdin.\$n")
sed -n 's/^## 第 [0-9]* 題 [^/]*\/\([^ ]*\) \(g[0-9a-z]*\)\$/\1 \2/p' "$C/stdin.\$n" > "$C/todo.\$n"
while read -r slug g; do
  bash "$OPSX_ROOT/bin/opsx" answer "\$slug" --gate "\$g" --by coordinator --repo "\$top" -- "協調者判斷：用 A。依據：ponytail" >> "$FX/answer.log" 2>&1
done < "$C/todo.\$n"
EOF
for i in 1 2 3; do
  round || fail "輪替第 $i 輪 rc：$(cat "$FX/out")"
  wait_for "$LOG" '一次性結束' || fail "第 $i 個一次性要結束：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/oneshot.out")"
  wait_unlocked
done
assert_eq "$(sed -n 's/^## 第 [0-9]* 題 //p' "$C/stdin.1" | tr '\n' ' ')" "demo/a g1 demo/a g2 demo/a g3 demo/a g4 " "第一個一次性是 demo 的前 4 題"
assert_eq "$(sed -n 's/^## 第 [0-9]* 題 //p' "$C/stdin.2" | tr '\n' ' ')" "other/x gx " "第二個一次性要輪到 other"
assert_eq "$(sed -n 's/^## 第 [0-9]* 題 //p' "$C/stdin.3" | tr '\n' ' ')" "demo/a g5 demo/a g6 " "第三個一次性回到 demo 剩下的 2 題"
grep -q '^status: answered' "$X/gates.md" || fail "other 的題要答掉：$(cat "$FX/answer.log")"
cards '[{"slug":"a","section":"等待中"}]'
rm -f "$C/answer"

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
# Read 只准讀卡的 repo 與插件的 references：gate 文字是 agent 寫的，不能叫一次性去讀 ~ 底下的憑證（design D8）
top = os.path.realpath(sys.argv[3])
# 不給 opsx log：一次性寫的決定紀錄會記成使用者的（design D32）
assert argv[i + 1:] == ["Bash(opsx answer:*)", "Bash(opsx todo:*)",
                        "Read(/%s/**)" % top, "Read(/%s/references/**)" % sys.argv[2]], argv[i + 1:]
assert "Read" not in argv[i + 1:], argv[i + 1:]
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
# 編號單獨出現不算點名，要寫「規格 <編號>」或「<檔名> <編號>」（design D37）
spec_case '照 design F2-3' '規格目錄' '權限內文 C'
# 點名的段太大：只放那段自己的目錄
spec_case '規格 F2-4' '規格目錄|### F2-5 長段的子段' '長長長|子段內文 D|## 欄位'
# spec: 是目錄、讀不到
SPEC=docs spec_case 'spec-F9.r12「甲」' '甲內文 E' '欄位內文 A|規格目錄'
SPEC=docs spec_case 'x.py:1' '規格目錄|docs/spec.md|docs/spec-F9.r12.2026.md' '甲內文 E|## 乙'
SPEC=docs/none.md spec_case 'x.py:1' '讀不到' '規格目錄'
# 證據裡很長、沒有冒號的字串：找「檔名:行號」要是線性時間，coordinate 一輪不被一個 gate 卡住
"$(cat "$OPSX_STATE_DIR/python")" -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "LINE_REF 掃 20000 字要在 1 秒內"
import sys, time
sys.path.insert(0, sys.argv[1]); import specparts
t = time.monotonic(); specparts.LINE_REF.findall("x" * 20000); spent = time.monotonic() - t
assert spent < 1, "花了 %.1f 秒" % spent
assert specparts.LINE_REF.findall("見 spec-F9.r12 :3-5 與 a/b.md:7，x") == [("spec-F9.r12", "3", "5"), ("a/b.md", "7", "")]
PY
# spec: 指到 repo 外（絕對路徑、..、repo 裡指出去的 symlink）不讀，當讀不到（coordinate 在沙盒外讀檔）
printf '# 外部\n## 甲\n外部內文 Z\n' > "$FX/outside.md"
ln -sf "$FX/outside.md" "$R/docs/link.md"
SPEC="$FX/outside.md" spec_case 'outside「甲」' '讀不到' '外部內文 Z|規格目錄'
SPEC="../$(basename "$FX/outside.md")" spec_case 'outside「甲」' '讀不到' '外部內文 Z|規格目錄'
SPEC="docs/link.md" spec_case 'link「甲」' '讀不到' '外部內文 Z|規格目錄'
SPEC="docs/../docs/spec-F9.r12.2026.md" spec_case 'spec-F9「甲」' '讀不到' '甲內文 E'
rm -f "$R/docs/link.md"
printf -- '---\ntype: 功能\nspec: docs/spec.md\n---\n' > "$A/inbox.md"

# ========== 一題組不出 prompt：跳過那題、加 by: user 並通知，同 repo 別張卡的題照常交一次性（design D23，反例）==========
gate g2 用哪個欄位 > "$A/gates.md"
mkdir -p "$R/docs/locked"; chmod 000 "$R/docs/locked"
printf -- '---\ntype: 功能\nspec: docs/locked\n---\n' > "$A/inbox.md"
mkcard b; B="$R/openspec/changes/b"
gate g5 b 的問題 > "$B/gates.md"
cards '[{"slug":"a","section":"等待中"},{"slug":"b","section":"等待中"}]'
reset_claude; : > "$C/hold"
round || fail "組 prompt 出錯時整輪要照常結束：$(cat "$FX/out")"
grep -q ' ?? demo/a g2 組不出一次性的 prompt' "$LOG" || fail "要記 ?? 說 a g2 組不出：$(cat "$LOG")"
grep -q '== 結束' "$LOG" || fail "整輪要跑完：$(cat "$LOG")"
grep -q '^by: user' "$A/gates.md" || fail "組不出的題要加 by: user：$(cat "$A/gates.md")"
assert_eq "$(count '^notification show \[demo/a\] gate g2 ')" 1 "組不出的題要通知一次：$(cat "$OPSX_FAKE_LOG")"
wait_for "$C/calls" . || fail "b 的題要照常交一次性：$(cat "$LOG")"
grep -qF 'demo/b	g5' "$C/stdin.1" || fail "prompt 要有 b g5：$(cat "$C/stdin.1")"
! grep -qF 'demo/a	g2' "$C/stdin.1" || fail "prompt 不能有組不出的 a g2"
rm -f "$C/hold"; wait_unlocked
rm -rf "$B"
# 只有組不出的那題：不起一次性
gate g2 用哪個欄位 > "$A/gates.md"
cards '[{"slug":"a","section":"等待中"}]'
reset_claude
round || fail "只有組不出的題 rc：$(cat "$FX/out")"
[ ! -f "$C/calls" ] || fail "沒有組得出的題不能起一次性：$(cat "$C/calls")"
# 一次性還在跑時先看鎖、不組 prompt：規格讀不到也只記「還在跑」，不記「組不出」（R1.8）
chmod 755 "$R/docs/locked"
gate g2 用哪個欄位 > "$A/gates.md"
printf -- '---\ntype: 功能\nspec: docs/spec.md\n---\n' > "$A/inbox.md"
coord idle; reset_claude; : > "$C/hold"
round || fail "先起一個 rc：$(cat "$FX/out")"
wait_for "$C/calls" . || fail "先起的一次性沒跑：$(cat "$LOG")"
printf -- '---\ntype: 功能\nspec: docs/locked\n---\n' > "$A/inbox.md"; chmod 000 "$R/docs/locked"
round || fail "在跑時 rc：$(cat "$FX/out")"
grep -q '一次性還在跑，不重起' "$LOG" || fail "在跑時要記還在跑：$(cat "$LOG")"
assert_not_grep '組不出' "$LOG"
rm -f "$C/hold"; wait_unlocked
coord 不在
chmod 755 "$R/docs/locked"; rmdir "$R/docs/locked"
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
# 頻道活著、協調者閒著時一題組不出 prompt：轉給使用者的題直接發桌面，不送協調者頻道（design D27，反例）
gate g3 組不出的題 > "$A/gates.md"
mkdir -p "$R/docs/locked"; chmod 000 "$R/docs/locked"
printf -- '---\ntype: 功能\nspec: docs/locked\n---\n' > "$A/inbox.md"
cards '[{"slug":"a","section":"等待中"}]'
reset_claude; : > "$OPSX_FAKE_LOG"
round || fail "頻道活著時組不出 rc：$(cat "$FX/out")"
grep -q ' ?? demo/a g3 組不出一次性的 prompt' "$LOG" || fail "要記 g3 組不出：$(cat "$LOG")"
assert_eq "$(count '^notification show \[demo/a\] gate g3 ')" 1 "協調者在也要直接發桌面一次：$(cat "$OPSX_FAKE_LOG")"
! grep -q '^channel .*g3' "$OPSX_FAKE_LOG" || fail "轉給使用者的題不送協調者頻道：$(cat "$OPSX_FAKE_LOG")"
round || fail "第二輪 rc：$(cat "$FX/out")"
assert_eq "$(count '^notification show \[demo/a\] gate g3 ')" 0 "同一題第二輪不再發：$(cat "$OPSX_FAKE_LOG")"
# 組不出的題要轉人時 gates.md 的鎖被占：這輪不轉、不通知、記 ??，題還是 open（反例）
gate g4 組不出又撞鎖 > "$A/gates.md"; before="$(cat "$A/gates.md")"
: > "$OPSX_FAKE_LOG"
export OPSX_GATES_LOCK_SECONDS=1
hold_gates_lock "$A/gates.md" 30
round || fail "組不出又撞鎖 rc：$(cat "$FX/out")"
release_gates_lock; unset OPSX_GATES_LOCK_SECONDS
grep -q ' ?? demo/a gate g4 這輪不轉給你' "$LOG" || fail "要記 ?? 說 g4 這輪不轉：$(cat "$LOG")"
assert_eq "$(cat "$A/gates.md")" "$before" "撞鎖時 gates.md 不變"
assert_eq "$(count '^notification show \[demo/a\] gate g4 ')" 0 "撞鎖不通知：$(cat "$OPSX_FAKE_LOG")"
# 組不出的題在轉人之前被使用者答掉：不蓋回 open、不加 by: user、不通知（反例）
gate g6 組不出但先被答 > "$A/gates.md"
: > "$OPSX_FAKE_LOG"
hold_gates_lock "$A/gates.md" 5 answer
round || fail "組不出但先被答 rc：$(cat "$FX/out")"
wait_gates_lock
assert_grep '^answer: 使用者答的$' "$A/gates.md"
assert_not_grep '^by: user' "$A/gates.md"
assert_eq "$(count '^notification show \[demo/a\] gate g6 ')" 0 "先被答的題不通知：$(cat "$OPSX_FAKE_LOG")"
chmod 755 "$R/docs/locked"; rmdir "$R/docs/locked"
printf -- '---\ntype: 功能\nspec: docs/spec.md\n---\n' > "$A/inbox.md"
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
  # 內文放一次性最後一則訊息（result 欄），不是原始 JSON 開頭的機器欄位（design D41）
  assert_eq "$(count '^notification show .* --body 一次性的回覆：demo/a g2 ')" 1 "[$total $err $st] 通知內文要是 result 欄：$(cat "$OPSX_FAKE_LOG")"
done <<'ROWS'
3000|true|仍 open|一次性出錯
3000|false|仍 open|沒有作答
ROWS
# 出錯前已答好的題不轉人：交辦 g2、g3，答了 g2 才出錯，只轉 g3（design D20）
{ gate g2 用哪個欄位; printf '\n'; gate g3 用哪個格式; } > "$A/gates.md"
cards '[{"slug":"a","section":"等待中"}]'
reset_claude
printf '{"type":"result","is_error":true,"num_turns":2,"result":"x","usage":{"input_tokens":1,"output_tokens":1,"cache_creation_input_tokens":1,"cache_read_input_tokens":1}}\n' > "$C/out"
printf 'bash "%s/bin/opsx" answer a --gate g2 --by coordinator --repo "%s" -- "協調者判斷：用 A。依據：ponytail——最少的新程式" > "%s/answer.log" 2>&1\n' "$OPSX_ROOT" "$R" "$FX" > "$C/answer"
round || fail "已答再出錯 rc：$(cat "$FX/out")"
wait_for "$LOG" '一次性結束' || fail "一次性要結束：$(cat "$LOG")"
wait_unlocked
! grep -A2 '^## g2' "$A/gates.md" | grep -q '^by: user' || fail "已答的 g2 不轉人：$(cat "$A/gates.md")"
grep -A1 '^## g3' "$A/gates.md" | grep -q '^by: user' || fail "沒答的 g3 要轉人：$(cat "$A/gates.md")"
assert_eq "$(count '轉給你')" 1 "只通知 g3 一則：$(cat "$OPSX_FAKE_LOG")"
grep -q '^notification show \[demo/a\] gate g3 轉給你：一次性出錯' "$OPSX_FAKE_LOG" || fail "通知標題要是 g3：$(cat "$OPSX_FAKE_LOG")"
# 一次性卡住：逾時殺掉，照出錯轉人
export OPSX_ONESHOT_TIMEOUT=2
gate g2 用哪個欄位 > "$A/gates.md"
cards '[{"slug":"a","section":"等待中"}]'
reset_claude; : > "$C/hold"
round || fail "逾時 rc：$(cat "$FX/out")"
wait_for "$LOG" '一次性結束' || fail "逾時的一次性要結束：$(cat "$LOG") $(cat "$OPSX_STATE_DIR/oneshot.out")"
wait_unlocked
grep -q '^by: user$' "$A/gates.md" || fail "逾時要轉人：$(cat "$A/gates.md")"
grep -q '轉給你：一次性出錯' "$OPSX_FAKE_LOG" || fail "逾時照出錯通知：$(cat "$OPSX_FAKE_LOG")"
grep -q '一次性結束：逾時 2 秒' "$LOG" || fail "log 要寫逾時：$(cat "$LOG")"
rm -f "$C/hold"
unset OPSX_ONESHOT_TIMEOUT
# claude 起不來（launchd 的 PATH 沒有它）：不能只留 traceback，照出錯轉人並通知一次。沿用上一段的 job，PATH 只留 fake 與系統目錄
gate g2 用哪個欄位 > "$A/gates.md"
: > "$OPSX_FAKE_LOG"; : > "$LOG"
env PATH="$FX/fakebin:/usr/bin:/bin" "$(cat "$OPSX_STATE_DIR/python")" -I "$OPSX_ROOT/bin/lib/oneshot.py" run "$OPSX_STATE_DIR" \
  > "$FX/nocl.out" 2>&1 || fail "claude 起不來時 run 要正常結束：$(cat "$FX/nocl.out")"
! grep -q Traceback "$FX/nocl.out" || fail "不能丟例外：$(cat "$FX/nocl.out")"
grep -q '^by: user$' "$A/gates.md" || fail "claude 起不來要轉人：$(cat "$A/gates.md")"
assert_eq "$(grep -c '^notification show \[demo/a\] gate g2 轉給你：一次性出錯' "$OPSX_FAKE_LOG")" 1 "通知一次：$(cat "$OPSX_FAKE_LOG")"
grep -q '一次性結束：起不來' "$LOG" || fail "log 要寫起不來：$(cat "$LOG")"
# 轉人之後這題不再是 judge 待辦：下一輪不再起一次性
reset_claude
round || fail "轉人後 rc：$(cat "$FX/out")"
! grep -q '起一次性' "$LOG" || fail "by: user 的題不再起一次性：$(cat "$LOG")"

# ========== 轉人在 gates.md.lock 內重讀（revive-relaunch-in-flight specs/gates-md-write-lock）==========
# 沿用上面的 job 與「claude 起不來」：一次性讀到 g2 open、要轉人時，使用者正拿著鎖作答
oneshot_run() { env PATH="$FX/fakebin:/usr/bin:/bin" "$(cat "$OPSX_STATE_DIR/python")" -I "$OPSX_ROOT/bin/lib/oneshot.py" run "$OPSX_STATE_DIR" > "$FX/nocl.out" 2>&1 || fail "run 要正常結束：$(cat "$FX/nocl.out")"; }
# 使用者先答，mark_user 不蓋回 open（反例）：一次性在鎖外讀到 open、開始等鎖之後，使用者才在鎖內答成 answered 放鎖
gate g2 用哪個欄位 > "$A/gates.md"; : > "$OPSX_FAKE_LOG"; : > "$LOG"
hold_gates_lock "$A/gates.md" 30 answer-on-wait
oneshot_run; wait_gates_lock
! grep -q '^no-waiter' "$FX/gates-holder" || fail "一次性要在使用者作答前就在等鎖：$(cat "$FX/nocl.out")"
grep -q '^status: answered' "$A/gates.md" || fail "使用者的答案要留著：$(cat "$A/gates.md")"
grep -q '^answer: 使用者答的' "$A/gates.md" || fail "answer 要是使用者寫的：$(cat "$A/gates.md")"
! grep -q '^by: user' "$A/gates.md" || fail "已答的題不加 by: user：$(cat "$A/gates.md")"
assert_eq "$(count '轉給你')" 0 "已答的題不送轉給你：$(cat "$OPSX_FAKE_LOG")"
# mark_user 拿不到鎖，這輪不轉人（反例）：鎖拿著不放，時限 1 秒
gate g2 用哪個欄位 > "$A/gates.md"; : > "$OPSX_FAKE_LOG"; : > "$LOG"; before="$(cat "$A/gates.md")"
hold_gates_lock "$A/gates.md" 30
export OPSX_GATES_LOCK_SECONDS=1
oneshot_run
unset OPSX_GATES_LOCK_SECONDS
assert_eq "$(cat "$A/gates.md")" "$before" "拿不到鎖 gates.md 不變"
assert_eq "$(count '轉給你')" 0 "拿不到鎖不送轉給你：$(cat "$OPSX_FAKE_LOG")"
grep 'g2' "$LOG" | grep -qF '鎖被占著' || fail "log 要說 g2 的鎖被占著：$(cat "$LOG")"
release_gates_lock

# ========== 用量再大，答完就不轉人（正例）：四個欄位只記 log ==========
result 40000 false 已答
! grep -q '^by: user' "$A/gates.md" || fail "答完不加 by: user：$(cat "$A/gates.md")"
assert_eq "$(count '轉給你')" 0 "答完不通知：$(cat "$OPSX_FAKE_LOG")"
grep -qF '一次性結束：exit 0，步數 2、input 10000、output 10000、cache 寫入 10000、cache 讀取 10000' "$LOG" || fail "用量要記 log：$(cat "$LOG")"

# ========== 原則檔讀不到：這輪的判斷題加 by: user 並通知，不起一次性（design D33，反例）==========
mkdir -p "$FX/no-principles"
export OPSX_TEST_PRINCIPLES_DIR="$FX/no-principles"
# 上面 D23 那段已把 a g2 的轉人通知記在 memo
rm -f "$MEMO"
gate g2 用哪個欄位 > "$A/gates.md"
cards '[{"slug":"a","section":"等待中"}]'
reset_claude
round || fail "原則檔讀不到 rc：$(cat "$FX/out")"
grep -q '原則檔讀不到' "$LOG" || fail "要記原則檔讀不到：$(cat "$LOG")"
grep -q '^by: user' "$A/gates.md" || fail "原則檔讀不到時題目要加 by: user：$(cat "$A/gates.md")"
assert_eq "$(count '^notification show \[demo/a\] gate g2 ')" 1 "原則檔讀不到要通知一次：$(cat "$OPSX_FAKE_LOG")"
[ ! -f "$C/calls" ] || fail "原則檔讀不到不能起一次性：$(cat "$C/calls")"
# 子 change 的題組不出：通知標題與只通知一次的鍵帶 <主>/<子>，跟主卡同名的題分開通知（design D36）
rm -f "$MEMO"
gate g2 用哪個欄位 > "$A/gates.md"
mkdir -p "$A/subs/s1"
gate g2 用哪個欄位 > "$A/subs/s1/gates.md"
SW='{"type":"等待決定","gate_id":"g2","question":"用哪個欄位","recommended":"用 A","options":[],"items":[],"needs":null,"by":null,"waits_on":null,"action":null,"mode":null}'
jq --argjson w "$SW" '.sessions = [{"repo":"demo","feature":"f","mains":[{"slug":"a","subs":[{"slug":"s1","waiting":$w}]}]}]' "$OPSX_TEST_COLLECT_JSON" > "$FX/sub-collect.json"
mv "$FX/sub-collect.json" "$OPSX_TEST_COLLECT_JSON"
round || fail "子 change 原則檔讀不到 rc：$(cat "$FX/out")"
assert_eq "$(count '^notification show \[demo/a/s1\] gate g2 ')" 1 "子 change 的題要帶子 change 名通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show \[demo/a\] gate g2 ')" 1 "主卡同名的題也要通知：$(cat "$OPSX_FAKE_LOG")"
rm -r "$A/subs"
cards '[{"slug":"a","section":"等待中"}]'
unset OPSX_TEST_PRINCIPLES_DIR

# ========== 一次性只能答交辦的判斷題（反例）：不能 --grant、不能答 approval、不能答別張卡的題、不能不帶 --by coordinator ==========
mkcard b
B="$R/openspec/changes/b"
printf '## gb\ntype: decision\nstatus: open\n問題: 別張卡的題\n選項: 用 A | 用 B\n' > "$B/gates.md"
gate g2 用哪個欄位 > "$A/gates.md"
printf '\n## ap1\ntype: approval\nstatus: open\naction: push\n問題: 要 push\n建議: 准\n' >> "$A/gates.md"
cards '[{"slug":"a","section":"等待中"}]'
reset_claude
cat > "$C/answer" <<EOF
bash "$OPSX_ROOT/bin/opsx" answer a --gate ap1 --grant repo --repo "$R" -- "准" > "$FX/try-grant.log" 2>&1
bash "$OPSX_ROOT/bin/opsx" answer a --gate ap1 --repo "$R" -- "准" > "$FX/try-approval.log" 2>&1
bash "$OPSX_ROOT/bin/opsx" answer b --gate gb --by coordinator --repo "$R" -- "協調者判斷：用 A。依據：ponytail" > "$FX/try-other.log" 2>&1
bash "$OPSX_ROOT/bin/opsx" answer a --gate g2 --repo "$R" -- "照使用者裁示：用 B" > "$FX/try-noby.log" 2>&1
bash "$OPSX_ROOT/bin/opsx" answer a --gate g2 --by coordinator --repo "$R" -- "協調者判斷：用 A。依據：ponytail——最少的新程式" > "$FX/try-own.log" 2>&1
EOF
round || fail "只答交辦題 rc：$(cat "$FX/out")"
wait_for "$LOG" '一次性結束' || fail "一次性要結束：$(cat "$LOG")"
wait_unlocked
grep -A2 '^## ap1' "$A/gates.md" | grep -q '^status: open' || fail "一次性不能答 approval：$(cat "$A/gates.md") $(cat "$FX/try-grant.log" "$FX/try-approval.log")"
grep -q '^status: open' "$B/gates.md" || fail "一次性不能答別張卡的題：$(cat "$B/gates.md") $(cat "$FX/try-other.log")"
[ ! -f "$OPSX_STATE_DIR/grants.toml" ] || ! grep -q push "$OPSX_STATE_DIR/grants.toml" || fail "一次性不能給 repo 授權：$(cat "$OPSX_STATE_DIR/grants.toml")"
grep -q '一次性' "$FX/try-grant.log" || fail "--grant 被拒要說是一次性：$(cat "$FX/try-grant.log")"
grep -q '一次性' "$FX/try-other.log" || fail "別張卡被拒要說是一次性：$(cat "$FX/try-other.log")"
grep -A3 '^## g2' "$A/gates.md" | grep -q '^status: answered' || fail "交辦的 g2 要答得進去：$(cat "$FX/try-own.log")"
grep -q '一次性' "$FX/try-noby.log" || fail "不帶 --by coordinator 被拒要說是一次性：$(cat "$FX/try-noby.log")"
grep -A10 '^## g2' "$A/gates.md" | grep -q '^answer: 協調者判斷：用 A' || fail "g2 要是 --by coordinator 的答案（design D32）：$(cat "$A/gates.md")"

! grep -q Traceback "$OPSX_STATE_DIR/oneshot.out" || fail "子程序不該丟例外：$(cat "$OPSX_STATE_DIR/oneshot.out")"

echo "coordinator-one-shot ok"
