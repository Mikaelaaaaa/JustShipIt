#!/usr/bin/env bash
# reflect §1 取得被審 transcript 的順序：原檔，讀不動就開抽取 gate，做不到才用標明來源的自述摘要。
# 驗收：openspec/changes/agent-20261126-1119-4/specs/reflect-transcript-source/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

S1="$FX/reflect-s1"
awk '/^## 1\./{on=1;next} /^## 2\./{on=0} on' "$OPSX_ROOT/skills/reflect/SKILL.md" > "$S1"
[ -s "$S1" ] || fail "reflect 沒有 ## 1. 一節"

# 驗收：transcript 目錄看 CLAUDE_CONFIG_DIR（正例）、不再只寫死預設目錄（反例）
assert_grep 'CLAUDE_CONFIG_DIR' "$S1"
assert_grep '"${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/"' "$S1"
assert_not_grep 'ls -t ~/.claude/projects' "$S1"
H="$FX/harness-transcript"
grep -F 'Transcripts in' "$OPSX_ROOT/references/harness-claude-code.md" > "$H"
assert_grep 'CLAUDE_CONFIG_DIR' "$H"
assert_grep '~/.claude' "$H"

# 驗收：transcript 讀不動時先開抽取 gate（正例）、讀得動時不開 gate（反例）
assert_grep 'needs: run' "$S1"
assert_grep 'by: coordinator' "$S1"
assert_grep 'type: decision' "$S1"
assert_grep 'jq ' "$S1"
assert_grep 'Read refuses' "$S1"
assert_grep 'When Read can open it, pass that file to the reviewers' "$S1"
assert_grep "card's \`gates.md\`" "$S1"
# 輸出檔寫成展開後的絕對路徑：跑指令的人（協調者或使用者終端機）跟讀檔的 pane 的 $TMPDIR 可能不同
assert_grep '<absolute tmp dir>/<session>-text.jsonl' "$S1"
assert_not_grep '> \$TMPDIR/' "$S1"
# 兩個路徑加引號，抽取成功才印 EXTRACT_OK（D15、D16）
assert_grep '"<path>" > "<absolute tmp dir>/<session>-text.jsonl" && echo EXTRACT_OK' "$S1"

# 驗收：archive 長卡 reflect 等抽取 gate（正例）；有卡才寫 gate，沒卡交 ! 指令（D8）
assert_grep 'autopilot：' "$S1"
assert_grep 'stop and wait' "$S1"
# 沒卡時交短的 ! sh，長指令貼上會折行（D18）
assert_grep '! sh ~/.local/state/opsx/reflect-extract.sh' "$S1"
assert_not_grep 'hand the user the same command as' "$S1"
# 有卡、沒卡共用一句：所有 placeholder 都要填（D19）
assert_grep 'Fill in every placeholder (`<path>`, `<session>`, `<size>` and `<absolute tmp dir>`)' "$S1"
assert_not_grep 'placeholders filled in' "$S1"
# 沒卡時也等使用者回覆，跑完同樣讀抽出的檔
assert_grep 'wait for the user to say whether they ran the command' "$S1"
assert_grep 'Once the gate is answered or the user has run the command' "$S1"
# 截短長度的用意（D9）
assert_grep '400- and 300-character cuts' "$S1"
# thinking 不留（D11）
assert_grep 'Thinking blocks are dropped' "$S1"

# 驗收：抽取做不到才用自述摘要並標明來源（正例）、不在開 gate 前就用自述摘要（反例）
assert_grep '摘要來源：被審 agent 自述，未對照 transcript' "$S1"
assert_not_grep 'pass a tight digest of the session instead' "$S1"
gate_line=$(grep -n 'needs: run' "$S1" | head -1 | cut -d: -f1)
label_line=$(grep -n '摘要來源：被審 agent 自述' "$S1" | head -1 | cut -d: -f1)
[ "$gate_line" -lt "$label_line" ] || fail "自述摘要（第 $label_line 行）要寫在抽取 gate（第 $gate_line 行）之後"
first_digest=$(grep -n 'digest' "$S1" | head -1 | cut -d: -f1)
[ "$first_digest" -gt "$gate_line" ] || fail "抽取 gate（第 $gate_line 行）之前不能提 digest（第 $first_digest 行）"
FB="$FX/fallback"
grep -F '摘要來源：被審 agent 自述' "$S1" > "$FB"
assert_grep 'no candidate matches' "$FB"
assert_grep 'extracted file is missing' "$FB"
assert_grep 'does not run' "$FB"
# 抽出檔有大小上限，退路實際會觸發（D10）
assert_grep 'larger than 2 MB' "$FB"
assert_grep 'no `EXTRACT_OK`' "$FB"
# 有卡時 EXTRACT_OK 要從 gate 回答讀，gate 請跑的人貼回輸出（D21）
assert_grep '跑完把指令輸出（含 EXTRACT_OK）貼進回答' "$S1"
assert_grep "the gate's answer" "$FB"
assert_grep 'extracted file is missing or empty' "$FB"
assert_not_grep 'too large to read in parts' "$S1"
# 預設 只顯示在看板，沒有程式套用，所以寫 D2 實際會發生的事：停下等
assert_grep '^預設: reflect 停在這裡等，不歸檔' "$S1"
assert_not_grep '^預設:.*自述摘要' "$S1"

# 抽取指令真的能跑：留文字、tool_use 名稱與截短的 tool_result，content 缺漏也不中止
long=$(printf '%0600d' 0)
T="$FX/t.jsonl"
cat > "$T" <<EOF
{"type":"user","message":{"content":"hello"}}
{"type":"us
{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"THINK_MARKER"},{"type":"text","text":"hi"},{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"${long}TAIL_MARKER"}]}}
{"type":"user"}
{"type":"system","subtype":"x"}
EOF
cmd=$(grep -o "jq -c -R '[^']*'" "$S1" | head -1)
[ -n "$cmd" ] || fail "§1 找不到 jq -c -R '…' 指令"
out="$FX/out.jsonl"
eval "$cmd \"\$T\"" > "$out" || fail "抽取指令跑不起來：$cmd"
assert_eq "$(wc -l < "$out" | tr -d ' ')" "3" "留 hello、hi＋tool_use、截短的 tool_result 三行"
assert_grep '"hello"' "$out"
assert_grep '\[tool\] Bash' "$out"
assert_grep '\[result error\] 000' "$out"
assert_not_grep 'TAIL_MARKER' "$out"
assert_not_grep 'THINK_MARKER' "$out"
assert_not_grep '"system"' "$out"

echo "ok: reflect transcript source"
