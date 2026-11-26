#!/usr/bin/env bash
# reflect §1 取得被審 transcript 的順序：原檔，讀不動就開抽取 gate，做不到才用標明來源的自述摘要。
# 驗收：openspec/changes/agent-20261126-1119-4/specs/reflect-transcript-source/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

S1="$FX/reflect-s1"
awk '/^## 1\./{on=1;next} /^## 2\./{on=0} on' "$OPSX_ROOT/skills/reflect/SKILL.md" > "$S1"
[ -s "$S1" ] || fail "reflect 沒有 ## 1. 一節"

# 驗收：transcript 目錄看 CLAUDE_CONFIG_DIR（正例）、不再只寫死預設目錄（反例）
assert_grep 'CLAUDE_CONFIG_DIR' "$S1"
assert_grep '${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/' "$S1"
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
assert_grep '$TMPDIR/<session>-text.jsonl' "$S1"
assert_grep 'Read refuses' "$S1"

# 驗收：archive 長卡 reflect 等抽取 gate（正例）
assert_grep 'autopilot' "$S1"
assert_grep 'stop and wait' "$S1"

# 驗收：抽取做不到才用自述摘要並標明來源（正例）、不在開 gate 前就用自述摘要（反例）
assert_grep '摘要來源：被審 agent 自述，未對照 transcript' "$S1"
assert_not_grep 'pass a tight digest of the session instead' "$S1"
gate_line=$(grep -n 'needs: run' "$S1" | head -1 | cut -d: -f1)
label_line=$(grep -n '摘要來源：被審 agent 自述' "$S1" | head -1 | cut -d: -f1)
[ "$gate_line" -lt "$label_line" ] || fail "自述摘要（第 $label_line 行）要寫在抽取 gate（第 $gate_line 行）之後"

# 抽取指令真的能跑：從假 transcript 抽出 user／assistant 文字，丟掉 tool 輸出與空字串
T="$FX/t.jsonl"
cat > "$T" <<'EOF'
{"type":"user","message":{"content":"hello"}}
{"type":"assistant","message":{"content":[{"type":"text","text":"hi"},{"type":"tool_use","name":"Bash","input":{}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","content":"BIG OUTPUT"}]}}
{"type":"system","subtype":"x"}
EOF
cmd=$(grep -o "jq -c '[^']*'" "$S1" | head -1)
[ -n "$cmd" ] || fail "§1 找不到 jq -c '…' 指令"
out="$FX/out.jsonl"
eval "$cmd \"\$T\"" > "$out" || fail "抽取指令跑不起來：$cmd"
assert_eq "$(wc -l < "$out" | tr -d ' ')" "2" "只留 hello 與 hi 兩行"
assert_grep '"hello"' "$out"
assert_grep '"hi"' "$out"
assert_not_grep 'BIG OUTPUT' "$out"

echo "ok: reflect transcript source"
