#!/usr/bin/env bash
# opsx transcript-extract <slug>：卡的 pane 在 worktree 裡跑的 claude session 寫的 transcript，抽出對話文字寫進 state 目錄、印路徑；
# 找不到 transcript 時說找不到、非零退出。驗收：openspec/changes/opsx-runtime-fixes/specs/opsx-cli-fixes/spec.md「opsx transcript-extract 抽出對話文字」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

R="$(mk_repo Acmecorp-AI)"; mk_change "$R" c; mk_change "$R" none; mk_change "$R" empty
WT="$R/.claude/worktrees/c"; mkdir -p "$WT"
# Claude Code 的專案資料夾名：worktree 路徑裡不是 ASCII 英數的字元都換成 -
PROJ="$CLAUDE_CONFIG_DIR/projects/$(printf '%s' "$WT" | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$PROJ/old-session/subagents" "$R/.claude/worktrees/empty"
printf '{"Acmecorp-AI/c":{"worktree":"%s","mode":"autopilot"},"Acmecorp-AI/empty":{"worktree":"%s","mode":"autopilot"},"Acmecorp-AI/nowt":{"mode":"autopilot"}}\n' \
  "$WT" "$R/.claude/worktrees/empty" > "$OPSX_STATE_DIR/dispatch.json"

# 舊的 session 與 subagent 的檔：不是最新的 session，不讀
printf '{"type":"user","message":{"content":"舊 session 的話"}}\n' > "$PROJ/old-session.jsonl"
touch -t 202612010000 "$PROJ/old-session.jsonl"
printf '{"type":"user","message":{"content":"subagent 的話"}}\n' > "$PROJ/old-session/subagents/a.jsonl"
# 最新的 session：資料行、字串與區塊兩種 content、tool_use、出錯的 tool_result、thinking、被砍掉的半行
{
  printf '%s\n' '{"type":"last-prompt","lastPrompt":"x"}'
  printf '%s\n' '{"type":"user","message":{"content":"幫我修 reap"}}'
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"想很久的內容"},{"type":"text","text":"先讀 reap.sh"},{"type":"tool_use","name":"Read","input":{"file_path":"/x/reap.sh"}}]}}'
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","is_error":true,"content":"File does not exist."}]}}'
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"text","text":""}]}}'
  printf '%s' '{"type":"assistant","message":{"content":"半'
} > "$PROJ/new-session.jsonl"
touch -t 202612180000 "$PROJ/new-session.jsonl"

# --- 有 transcript（正例）：state 目錄有抽出的文字檔，印出它的路徑；在 repo 外帶 --repo 也行 ---
out="$(cd "$FX" && opsx transcript-extract c --repo "$R" 2>"$FX/err")" || fail "有 transcript 要回 0: $(cat "$FX/err")"
case "$out" in "$OPSX_STATE_DIR"/*) ;; *) fail "印出的路徑要在 state 目錄底下: $out" ;; esac
assert_eq "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 1 "只印一行路徑: $out"
assert_file "$out"
python3 -I - "$out" <<'PY' || fail "抽出的內容不對: $(cat "$out")"
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8")]
assert rows == [
    {"t": "user", "c": "幫我修 reap"},
    {"t": "assistant", "c": "先讀 reap.sh\n[tool] Read {\"file_path\":\"/x/reap.sh\"}"},
    {"t": "user", "c": "[result error] File does not exist."},
], rows
PY
# 在卡的 repo 裡不帶 --repo；重跑覆寫同一個檔，不接在後面
out2="$(cd "$R" && opsx transcript-extract c)" || fail "在 repo 裡不帶 --repo 要回 0"
assert_eq "$out2" "$out" "同一張卡寫同一個檔"
assert_eq "$(wc -l < "$out" | tr -d ' ')" 3 "重跑不重複寫"

# --- pane 重開過（design D29）：--prompt 給開場提示的第一行，取第一則真的使用者訊息比得到的那份，不是最新的 ---
pout="$(cd "$R" && opsx transcript-extract c --prompt '舊 session 的話' 2>"$FX/err")" || fail "--prompt 比得到要回 0: $(cat "$FX/err")"
assert_grep '舊 session 的話' "$pout"
assert_not_grep '幫我修 reap' "$pout"
# 比的是第一則訊息，不是任何一則：新 session 的第一則是「幫我修 reap」
pout="$(cd "$R" && opsx transcript-extract c --prompt '幫我修 reap')" || fail "--prompt 比新 session 要回 0"
assert_grep '先讀 reap.sh' "$pout"
# 比不到（反例）：退回取最新的一份
pout="$(cd "$R" && opsx transcript-extract c --prompt '沒有這句')" || fail "--prompt 比不到要退回最新、回 0"
assert_grep '幫我修 reap' "$pout"
assert_rc 2 opsx transcript-extract c --prompt
# slash 指令開的 session 只記指令名：--prompt 的第一個字去掉 / 跟它比
printf '%s\n' '{"type":"user","message":{"content":"<command-message>opsx-workflow:apply</command-message>"}}' '{"type":"assistant","message":{"content":"slash 開的 session"}}' > "$PROJ/slash-session.jsonl"
touch -t 202612100000 "$PROJ/slash-session.jsonl"
pout="$(cd "$R" && opsx transcript-extract c --prompt '/opsx-workflow:apply c')" || fail "slash 指令的 --prompt 要回 0"
assert_grep 'slash 開的 session' "$pout"

# --- worktree 路徑有中文（正例）：專案資料夾名逐字元換 -，momo-筆試 是 momo---（不是逐位元組的 7 個 -）---
mk_change "$R" zh
ZWT="$FX/momo-筆試/wt"; mkdir -p "$ZWT"
ZPROJ="$CLAUDE_CONFIG_DIR/projects/$(python3 -I -c 'import re,sys;print(re.sub(r"[^A-Za-z0-9]","-",sys.argv[1]))' "$ZWT")"
case "$ZPROJ" in *momo----wt) ;; *) fail "測試自己算的資料夾名要逐字元：$ZPROJ" ;; esac
mkdir -p "$ZPROJ"
printf '{"type":"user","message":{"content":"中文路徑的話"}}\n' > "$ZPROJ/s.jsonl"
jq --arg wt "$ZWT" '. + {"Acmecorp-AI/zh":{"worktree":$wt,"mode":"autopilot"}}' "$OPSX_STATE_DIR/dispatch.json" > "$FX/d.json"
mv "$FX/d.json" "$OPSX_STATE_DIR/dispatch.json"
zout="$(cd "$R" && opsx transcript-extract zh 2>"$FX/err")" || fail "中文路徑的 worktree 要找得到 transcript: $(cat "$FX/err")"
assert_grep '中文路徑的話' "$zout"

# --- 沒有 transcript（反例）：印找不到，退出碼非 0，不寫檔 ---
for card in none nowt empty; do
  rc=0; (cd "$R" && opsx transcript-extract "$card") > "$FX/out" 2> "$FX/err" || rc=$?
  [ "$rc" -ne 0 ] || fail "$card 沒有 transcript 要非零"
  assert_grep '找不到' "$FX/err"
  assert_grep "$card" "$FX/err"
  [ ! -s "$FX/out" ] || fail "$card 沒有 transcript 不印路徑: $(cat "$FX/out")"
done
assert_no_file "$OPSX_STATE_DIR/transcripts/Acmecorp-AI-none.jsonl"

# 用法錯誤：沒給 slug、多給參數
assert_rc 2 opsx transcript-extract
assert_rc 2 opsx transcript-extract c d --repo "$R"

# reflect 在卡上用這個子命令，不再請協調者代跑抽取。
# 也驗 reflect-extract-cmd 的 Scenario「卡上讀不動時跑 opsx transcript-extract」「卡上抽取不開 gate、不停下」
RS="$OPSX_ROOT/skills/reflect/SKILL.md"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $2"; }
assert_not_fixed() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $2"; }
assert_fixed "run \`opsx transcript-extract <card slug> --prompt '<first line of the opening prompt>'\` as its own Bash command" "$RS"
assert_fixed 'Read the file at the path it prints' "$RS"
assert_not_fixed 'Inside autopilot the extraction command is denied' "$RS"
assert_not_fixed '## reflect-extract' "$RS"

# --- 抽出檔遮掉密鑰（transcript-redact Scenario Outline）：樣本用拼接產生，這個檔被 commit 掃描時才不會被擋 ---
# 驗收：openspec/changes/runtime-fixes-followups/subs/transcript-redact/specs/transcript-redact/spec.md
q='"'; rep() { printf "%${2}s" "" | tr ' ' "$1"; }
mk_change "$R" sec
SWT="$FX/sec-wt"; mkdir -p "$SWT"
SPROJ="$CLAUDE_CONFIG_DIR/projects/$(printf '%s' "$SWT" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$SPROJ"
jq --arg wt "$SWT" '. + {"Acmecorp-AI/sec":{"worktree":$wt,"mode":"autopilot"}}' "$OPSX_STATE_DIR/dispatch.json" > "$FX/d.json"
mv "$FX/d.json" "$OPSX_STATE_DIR/dispatch.json"
tool() { jq -nc --arg c "$1" '{type:"assistant",message:{content:[{type:"tool_use",name:"Bash",input:{command:$c}}]}}'; }
LATE="ghp_$(rep b 36)"
SECRETS=("AKIA""ABCDEFGHIJKLMNOP" "ghp_$(rep a 36)" "sk-ant-$(rep a 80)" "postgres:""//user:pw@host:5432/db"
  "password = ${q}hunter2hunter2${q}" "-----BEGIN OPENSSH ""PRIVATE KEY-----")
HF="hf_$(rep c 34)"
USR="AKIA""QRSTUVWXYZ234567"; TXT="ghp_$(rep d 36)"; ARR="hf_$(rep e 34)"
KVP="kv-pass""word-1"; KVS="kv-sec""ret-2"; KVT="kv-tok""en-3"
KVA="kv-auth""header-4"; KVK="kv-api""key-5"; KVAK="kv-api""key-6"; KVC="kv-cred""ential-7"
{
  printf '%s\n' '{"type":"user","message":{"content":"抽密鑰"}}'
  for s in "${SECRETS[@]}"; do tool "run $s now"; done
  # tostring 後 {"command":" 佔 12 字，ghp_ 從第 390 字開始，跨過 400 字截斷點
  tool "$(rep x 378)$LATE"
  jq -nc --arg c "token is $HF" '{type:"user",message:{content:[{type:"tool_result",content:$c}]}}'
  # text 是 null 的區塊：照舊當空字串，不讓整次抽取失敗
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":null},{"type":"text","text":"null 之後的話"}]}}'
  # 使用者直接貼在提問裡（content 是字串）、assistant 在回覆文字裡重複、tool_result 的 content 是陣列
  jq -nc --arg c "貼了 $USR" '{type:"user",message:{content:$c}}'
  jq -nc --arg c "key $TXT" '{type:"assistant",message:{content:[{type:"text",text:$c}]}}'
  jq -nc --arg c "found $ARR" '{type:"user",message:{content:[{type:"tool_result",content:[{type:"text",text:$c}]}]}}'
  # 鍵和值拆在兩個字串（R9.1、D11）：鍵名含 password、secret、token、api_key、apikey、authorization、credential 的值要遮；
  # pwd、cwd 是工作目錄，照留
  jq -nc --arg p "$KVP" --arg s "$KVS" --arg t "$KVT" --arg a "$KVA" --arg k "$KVK" --arg ak "$KVAK" --arg c "$KVC" \
    '{type:"assistant",message:{content:[{type:"tool_use",name:"Login",input:{user:"alice",Password:$p,client_secret:$s,auth:{api_token:$t},
      Authorization:$a,x_api_key:$k,apikey:$ak,db_credential:$c,pwd:"/repo",cwd:"/repo/sub"}}]}}'
} > "$SPROJ/s.jsonl"
sout="$(cd "$R" && opsx transcript-extract sec 2>"$FX/err")" || fail "有密鑰的 transcript 要回 0: $(cat "$FX/err")"
assert_grep '"c":"貼了 \[REDACTED\]"' "$sout"; assert_grep '"c":"key \[REDACTED\]"' "$sout"
assert_eq "$(jq -r 'select(.c | startswith("[tool] Login")) | .c' "$sout")" \
  '[tool] Login {"user":"alice","Password":"[REDACTED]","client_secret":"[REDACTED]","auth":{"api_token":"[REDACTED]"},"Authorization":"[REDACTED]","x_api_key":"[REDACTED]","apikey":"[REDACTED]","db_credential":"[REDACTED]","pwd":"/repo","cwd":"/repo/sub"}' \
  "鍵名含密碼字樣的值要遮、其他鍵照留"
for s in "${SECRETS[@]}" "$HF" "$USR" "$TXT" "$ARR" "$KVP" "$KVS" "$KVT" "$KVA" "$KVK" "$KVAK" "$KVC"; do
  grep -qF -- "$s" "$sout" && fail "抽出檔不能含密鑰樣本 ${s}：$(cat "$sout")"
done
grep -qF 'ghp_b' "$sout" && fail "跨過截斷點的密鑰前半段不能漏出：$(cat "$sout")"
assert_eq "$(jq -r 'select(.c | contains("[REDACTED]")) | .c' "$sout" | grep -c '^\[')" 10 "工具的十則都要遮成 [REDACTED]：$(cat "$sout")"
assert_grep '\[tool\] Bash' "$sout"; assert_grep '\[result\] token is \[REDACTED\]' "$sout"
assert_grep 'null 之後的話' "$sout"

# --- 沒有密鑰的內容不變（反例）：上面「有 transcript」那段的逐列比對沒有 [REDACTED] ---
assert_not_grep 'REDACTED' "$out"

# --- 讀不到 pattern 檔時不寫出未遮的檔（反例）---
mkdir -p "$FX/root"; cp -R "$OPSX_ROOT/bin" "$OPSX_ROOT/hooks" "$FX/root/"; rm "$FX/root/hooks/secret-patterns.txt"
rm -f "$OPSX_STATE_DIR/transcripts/Acmecorp-AI-sec.jsonl"
rc=0; (cd "$R" && OPSX_ROOT="$FX/root" bash "$FX/root/bin/opsx" transcript-extract sec) > "$FX/out" 2> "$FX/err" || rc=$?
[ "$rc" -ne 0 ] || fail "讀不到 pattern 檔要非零：$(cat "$FX/out")"
assert_grep 'secret-patterns.txt' "$FX/err"
[ ! -s "$FX/out" ] || fail "讀不到 pattern 檔不印路徑: $(cat "$FX/out")"
assert_no_file "$OPSX_STATE_DIR/transcripts/Acmecorp-AI-sec.jsonl"
assert_no_file "$OPSX_STATE_DIR/transcripts/Acmecorp-AI-sec.jsonl.tmp"
# pattern 檔在但一條規則都沒有（D9）：跟 commit 掃描一樣擋，不寫出未遮的檔
printf '\n\n' > "$FX/root/hooks/secret-patterns.txt"
rc=0; (cd "$R" && OPSX_ROOT="$FX/root" bash "$FX/root/bin/opsx" transcript-extract sec) > "$FX/out" 2> "$FX/err" || rc=$?
[ "$rc" -ne 0 ] || fail "pattern 檔沒有規則要非零：$(cat "$FX/out")"
assert_grep 'secret-patterns.txt' "$FX/err"
[ ! -s "$FX/out" ] || fail "pattern 檔沒有規則不印路徑: $(cat "$FX/out")"
assert_no_file "$OPSX_STATE_DIR/transcripts/Acmecorp-AI-sec.jsonl"
assert_no_file "$OPSX_STATE_DIR/transcripts/Acmecorp-AI-sec.jsonl.tmp"

# --- 兩條抽取路徑用同一份 filter（正例）：reflect 沒卡路徑引用同一個 filter 檔與 pattern 檔，不再內嵌 jq ---
assert_fixed '-f "<opsx root>/bin/lib/transcript-filter.jq"' "$RS"
assert_fixed '--rawfile pats "<opsx root>/hooks/secret-patterns.txt"' "$RS"
assert_not_fixed 'elif .type=="tool_use"' "$RS"
assert_fixed '-f "$OPSX_ROOT/bin/lib/transcript-filter.jq"' "$OPSX_ROOT/bin/lib/transcript-extract.sh"
assert_fixed '--rawfile pats "$OPSX_ROOT/hooks/secret-patterns.txt"' "$OPSX_ROOT/bin/lib/transcript-extract.sh"
echo ok
