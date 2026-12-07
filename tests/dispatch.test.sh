#!/usr/bin/env bash
# opsx dispatch / stop：用假 herdr 驗呼叫順序和寫下的檔。要求檔 §3.6「派」、§3.1。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
FAKES="$OPSX_ROOT/tests/fakes"; mkdir -p "$FX/fakebin"
for f in herdr glab codex; do printf '#!/usr/bin/env bash\nexec bash "%s/%s" "$@"\n' "$FAKES" "$f" > "$FX/fakebin/$f"; chmod +x "$FX/fakebin/$f"; done
export PATH="$FX/fakebin:$PATH"
export OPSX_FAKE_LOG="$FX/herdr.log"; : > "$OPSX_FAKE_LOG"
export OPSX_USER=mikaela
export OPSX_DRIVE_MAX=0   # autopilot 會在背景起 drive；0 輪讓它登記完就結束，不在 fixture 上跑迴圈
wait_drive() { # <repo> <slug>：等背景 drive 跑完（log 出現結束那行），最多 5 秒
  local f="$OPSX_STATE_DIR/drive-$1-$2.log" n=0
  until grep -q '跑滿 [01] 輪' "$f" 2>/dev/null; do n=$((n+1)); [ $n -lt 50 ] || fail "drive 沒在背景起來：$f"; sleep 0.1; done
}

R="$(mk_repo Agentory-CS git@gitlab.tsg-navigator.com:agentory/Agentory-CS.git)"
mkdir -p "$R/openspec/changes/retry-backoff" "$OPSX_STATE_DIR"
printf 'schema: opsx\ncreated: 2026-11-05\n' > "$R/openspec/changes/retry-backoff/.openspec.yaml"
printf '## 已知\n- x\n\n## 待決\n\n## 不做\n' > "$R/openspec/changes/retry-backoff/explore.md"
printf '[repos]\n"Agentory-CS" = "agnetory-ai"\n' > "$OPSX_STATE_DIR/workspaces.toml"   # label，dispatch 用 workspace list 換成 w1
printf '[repos."Agentory-CS"]\npush = true\nmr = false\nmigrate = false\n' > "$OPSX_STATE_DIR/grants.toml"

# --- 邊界：slug 不合法 / 卡不存在 / mode 不對 → rc 2，不碰 herdr ---
cd "$R"
assert_rc 2 opsx dispatch "Bad Slug" --agent claude
assert_rc 2 opsx dispatch nope --agent claude
assert_rc 2 opsx dispatch retry-backoff --mode yolo
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "沒派出去不該碰 herdr"

# --- 正常：autopilot，kind 從對話框給，model 照 kind ---
# 背景 drive 起來第一件事是 herdr agent wait：在那時候抓 dispatch.json，看 drive 有沒有用 dispatch 寫的 key 登記自己
printf 'cp "%s" "%s"\n' "$OPSX_STATE_DIR/dispatch.json" "$FX/drive-snap.json" > "$FX/snap-wait.sh"
out="$(OPSX_DRIVE_MAX=1 OPSX_TEST_ON_WAIT="$FX/snap-wait.sh" opsx dispatch retry-backoff --agent claude --mode autopilot --kind bug-fix 2>&1)"; rc=$?
assert_eq "$rc" 0 "dispatch rc: $out"
wait_drive Agentory-CS retry-backoff   # autopilot 一律起 drive
assert_eq "$(jq -r '."Agentory-CS/retry-backoff".drive_pid | type' "$FX/drive-snap.json")" number "drive 跑的時候 drive_pid 要登記在 dispatch 寫的 key 下"
assert_grep '^kind: bug-fix$' "$R/openspec/changes/retry-backoff/.openspec.yaml"
[ -d "$R/.claude/worktrees/retry-backoff" ] || fail "worktree 沒開"
assert_eq "$(git -C "$R/.claude/worktrees/retry-backoff" rev-parse --abbrev-ref HEAD)" "fix/retry-backoff/mikaela" "branch 命名"
# herdr 呼叫順序：tab create（在 w1）→ agent start（帶 model + settings）→ agent prompt /propose（explore 待決空 → propose）
assert_grep '^tab create --workspace w1 --cwd .*retry-backoff --label retry-backoff' "$OPSX_FAKE_LOG"
assert_grep '^workspace list$' "$OPSX_FAKE_LOG"
assert_grep '^agent start retry-backoff --kind claude --pane w1:pE -- --model claude-sonnet-5-5 --permission-mode dontAsk --settings '"$OPSX_STATE_DIR"'/settings/Agentory-CS-retry-backoff-autopilot.json --add-dir ' "$OPSX_FAKE_LOG"
# 沙盒只准寫 working directories：卡的檔在主 repo 的 openspec/、hook 與 status 寫 state dir，兩個都要 --add-dir
assert_grep "^agent start retry-backoff .* --add-dir $R/openspec --add-dir $OPSX_STATE_DIR\$" "$OPSX_FAKE_LOG"
assert_grep '^agent prompt retry-backoff /propose retry-backoff$' "$OPSX_FAKE_LOG"
assert_not_grep '^workspace create' "$OPSX_FAKE_LOG"
# settings：repo 永遠 push 進 allow；merge 在 allow 不在 deny（deny 會蓋過 grant-gate 的放行，merge 由 gate 單獨把關）
S="$OPSX_STATE_DIR/settings/Agentory-CS-retry-backoff-autopilot.json"; assert_file "$S"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["permissions"];assert "Bash(git push:*)" in d["allow"],d;assert "Bash(glab mr merge:*)" in d["allow"] and "Bash(gh pr merge:*)" in d["allow"],d;assert not any("merge" in x for x in d["deny"]),d;assert not any("glab mr create" in a for a in d["allow"]),d' "$S"
# dontAsk 下不在 allow 的指令直接被拒：常用唯讀與測試指令要在 allow 裡，不然 agent 連跑測試都不行
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];miss=[x for x in ["Bash(jq:*)","Bash(head:*)","Bash(tail:*)","Bash(wc:*)","Bash(sed -n:*)","Bash(bash tests/:*)","Bash(herdr agent:*)","Bash(glab mr view:*)","Bash(glab ci:*)","Bash(gh pr view:*)","Bash(git merge-base:*)","Bash(git remote:*)"] if x not in a];assert not miss,miss' "$S" || fail "allow 少了常用指令"
# 重啟 / resume 後旗標不在，可寫目錄還要由 settings 供應
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["permissions"];assert d["additionalDirectories"]==[sys.argv[2],sys.argv[3]],d' "$S" "$R/openspec" "$OPSX_STATE_DIR" || fail "autopilot settings 缺 additionalDirectories"
# dispatch.json
python3 -I -c '
import json,sys;d=json.load(open(sys.argv[1]))["Agentory-CS/retry-backoff"]
assert d["pane"]=="w1:pE" and d["tab"]=="w1:tB" and d["workspace"]=="agnetory-ai" and d["workspace_id"]=="w1" and d["mode"]=="autopilot" and d["kind"]=="bug-fix" and d["model"]=="claude-sonnet-5-5" and d["agent"]=="claude", d
assert d["branch"]=="fix/retry-backoff/mikaela" and d["grants"]==[] and d["once"]==[] and d["drive_pid"] is None, d' "$OPSX_STATE_DIR/dispatch.json"   # drive 跑完清掉自己的 pid
# 另一個 repo 派出同名 slug：herdr 只認名字，會送錯 agent，要拒絕
R4="$(mk_repo Agentory-X)"; mkdir -p "$R4/openspec/changes/retry-backoff"; printf 'schema: opsx\n' > "$R4/openspec/changes/retry-backoff/.openspec.yaml"
printf '"Agentory-X" = "agnetory-ai"\n' >> "$OPSX_STATE_DIR/workspaces.toml"
out="$(cd "$R4" && opsx dispatch retry-backoff --agent claude --mode autopilot --kind dev 2>&1)"; [ $? -ne 0 ] || fail "同名 slug 要拒絕"
echo "$out" | grep -q 'Agentory-CS/retry-backoff' || fail "要指名撞到哪張: $out"
last_row() { tail -1 "$R/openspec/changes/retry-backoff/decisions.tsv" | cut -f2-3; }
assert_eq "$(last_row)" "你$(printf '\t')已指派"
assert_eq "$(tail -1 "$R/openspec/changes/retry-backoff/decisions.tsv" | awk -F'\t' '{print NF}')" 5

# --- 同一張卡還在跑就再派：拒絕，說它在哪（herdr 本來就會回 agent_name_taken；板上「指派」按到舊畫面就是這條） ---
: > "$OPSX_FAKE_LOG"
out="$(opsx dispatch retry-backoff --agent claude --mode autopilot 2>&1)"; [ $? -eq 2 ] || fail "active card must be refused: $out"
echo "$out" | grep -q 'agnetory-ai · w1:tB · w1:pE' || fail "要說它在哪: $out"
echo "$out" | grep -q 'opsx stop retry-backoff' || fail "要說怎麼換人: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "拒絕時不碰 herdr"

# --- agent start 回 agent_pane_busy（shell 還沒到 prompt）：同一個 pane 重試；一直 busy 就關 tab ---
export OPSX_DISPATCH_RETRY_SLEEP=0
mkdir -p "$R/openspec/changes/busy-card"; printf 'schema: opsx\n' > "$R/openspec/changes/busy-card/.openspec.yaml"
export OPSX_TEST_BUSY_LEFT="$FX/busy-left"
: > "$OPSX_FAKE_LOG"; echo 2 > "$OPSX_TEST_BUSY_LEFT"
out="$(opsx dispatch busy-card --agent claude --mode interactive --kind dev 2>&1)" || fail "busy twice should still dispatch: $out"
assert_eq "$(grep -c '^agent start busy-card ' "$OPSX_FAKE_LOG")" 3 "two busy then ok = three starts"
assert_no_file "$OPSX_STATE_DIR/drive-Agentory-CS-busy-card.log"   # interactive 不起 drive
assert_not_grep '^tab close' "$OPSX_FAKE_LOG"
python3 -I -c 'import json,sys;assert "Agentory-CS/busy-card" in json.load(open(sys.argv[1]))' "$OPSX_STATE_DIR/dispatch.json"
# 一直 busy：六次後放棄，關掉剛開的 tab，什麼都不記
mkdir -p "$R/openspec/changes/stuck-card"; printf 'schema: opsx\n' > "$R/openspec/changes/stuck-card/.openspec.yaml"
: > "$OPSX_FAKE_LOG"; echo 99 > "$OPSX_TEST_BUSY_LEFT"
out="$(opsx dispatch stuck-card --agent claude --mode interactive --kind dev 2>&1)"; [ $? -ne 0 ] || fail "persistent busy must fail"
assert_eq "$(grep -c '^agent start stuck-card ' "$OPSX_FAKE_LOG")" 6 "six attempts then give up"
assert_grep '^tab close w1:tB$' "$OPSX_FAKE_LOG"
echo "$out" | grep -q 'agent_pane_busy' || fail "should print herdr error: $out"
python3 -I -c 'import json,sys;assert "Agentory-CS/stuck-card" not in json.load(open(sys.argv[1]))' "$OPSX_STATE_DIR/dispatch.json"
[ -f "$R/openspec/changes/stuck-card/decisions.tsv" ] && grep -q dispatched "$R/openspec/changes/stuck-card/decisions.tsv" && fail "must not record dispatched"
# 別的錯：不重試，一樣關 tab
: > "$OPSX_FAKE_LOG"; echo 0 > "$OPSX_TEST_BUSY_LEFT"
out="$(OPSX_TEST_START_FAIL=agent_kind_unsupported opsx dispatch stuck-card --agent claude --mode interactive --kind dev 2>&1)"; [ $? -ne 0 ] || fail "other error must fail"
assert_eq "$(grep -c '^agent start stuck-card ' "$OPSX_FAKE_LOG")" 1 "non-busy error is not retried"
assert_grep '^tab close w1:tB$' "$OPSX_FAKE_LOG"
# herdr 還留著同名 agent 而 dispatch.json 沒記（手動開的 / stop 沒關成）：關 tab，錯誤裡印它的 workspace · tab · pane
: > "$OPSX_FAKE_LOG"
out="$(OPSX_TEST_START_FAIL=agent_name_taken opsx dispatch stuck-card --agent claude --mode interactive --kind dev 2>&1)"; [ $? -ne 0 ] || fail "name taken must fail"
echo "$out" | grep -q 'workspace_id=w9 tab_id=w9:t1' && echo "$out" | grep -q 'pane_id=w9:p1' || fail "要印出同名 agent 在哪: $out"
assert_grep '^tab close w1:tB$' "$OPSX_FAKE_LOG"
python3 -I -c 'import json,sys;assert "Agentory-CS/stuck-card" not in json.load(open(sys.argv[1]))' "$OPSX_STATE_DIR/dispatch.json"
unset OPSX_TEST_BUSY_LEFT

# --- Claude 在新 worktree 停在 trust 對話框（agent_not_ready）：dispatch 替人按 Yes，再等 idle ---
mkdir -p "$R/openspec/changes/trust-card"; printf 'schema: opsx\n' > "$R/openspec/changes/trust-card/.openspec.yaml"
export OPSX_TEST_NOT_READY_ONCE="$FX/not-ready-once"; : > "$OPSX_TEST_NOT_READY_ONCE"
export OPSX_TEST_PANE_TEXT='Quick safety check: Is this a project you created or one you trust?
 ❯ No, exit
   Yes, I trust this folder'
: > "$OPSX_FAKE_LOG"
out="$(opsx dispatch trust-card --agent claude --mode interactive --kind dev 2>&1)" || fail "trust dialog should be answered: $out"
assert_eq "$(grep -c '^agent start trust-card ' "$OPSX_FAKE_LOG")" 1 "no second start after the dialog"
assert_grep '^pane wait-output --match trust this folder .*w1:pE$' "$OPSX_FAKE_LOG"
assert_grep '^pane send-keys w1:pE down enter$' "$OPSX_FAKE_LOG"
assert_grep '^agent wait trust-card --until idle' "$OPSX_FAKE_LOG"
assert_grep '^agent prompt trust-card /explore trust-card$' "$OPSX_FAKE_LOG"
assert_not_grep '^tab close' "$OPSX_FAKE_LOG"
python3 -I -c 'import json,sys;assert "Agentory-CS/trust-card" in json.load(open(sys.argv[1]))' "$OPSX_STATE_DIR/dispatch.json"
# 不是 trust 對話框（例如要登入）：不按鍵，關 tab，把畫面印給人看
mkdir -p "$R/openspec/changes/login-card"; printf 'schema: opsx\n' > "$R/openspec/changes/login-card/.openspec.yaml"
: > "$OPSX_TEST_NOT_READY_ONCE"; export OPSX_TEST_PANE_TEXT='Please log in to continue'
: > "$OPSX_FAKE_LOG"
out="$(opsx dispatch login-card --agent claude --mode interactive --kind dev 2>&1)"; [ $? -ne 0 ] || fail "unknown startup screen must fail"
assert_not_grep '^pane send-keys' "$OPSX_FAKE_LOG"
assert_grep '^tab close w1:tB$' "$OPSX_FAKE_LOG"
echo "$out" | grep -q 'Please log in' || fail "error should show the pane: $out"
unset OPSX_TEST_NOT_READY_ONCE OPSX_TEST_PANE_TEXT

# --- stop 過的卡重派：worktree 已在就重用，不報錯 ---
opsx stop retry-backoff >/dev/null 2>&1 || fail "stop before redispatch"
: > "$OPSX_FAKE_LOG"
out="$(opsx dispatch retry-backoff --agent codex --mode interactive 2>&1)" || fail "redispatch: $out"
assert_grep "^agent start retry-backoff --kind codex --pane w1:pE -- -a on-request -s workspace-write --add-dir $R/openspec --add-dir $OPSX_STATE_DIR\$" "$OPSX_FAKE_LOG"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["Agentory-CS/retry-backoff"];assert d["agent"]=="codex" and d["model"]=="gpt-5" and d["mode"]=="interactive",d' "$OPSX_STATE_DIR/dispatch.json" || fail "redispatch must rewrite the entry"
# 上面的 interactive 派成功時，假 codex 回的是空清單（沒裝 opsx plugin）：interactive 不檢查 hook 信任

# --- codex autopilot：opsx hook 要已信任（codex app-server hooks/list 的 trustStatus），否則不開 worktree、不碰 herdr ---
mkdir -p "$R/openspec/changes/codex-card"; printf 'schema: opsx\nkind: dev\n' > "$R/openspec/changes/codex-card/.openspec.yaml"
CODEX_PLUGIN_COPY="$FX/codex-plugin"
mkdir "$CODEX_PLUGIN_COPY"
cp -R "$OPSX_ROOT/hooks" "$CODEX_PLUGIN_COPY/hooks"
cp -R "$OPSX_ROOT/bin" "$CODEX_PLUGIN_COPY/bin"
codex_hooks() { # <trustStatus of opsx PreToolUse> <enabled>：寫一份 hooks/list 的 data，另帶一個別的 plugin 的未信任 hook（不該影響判斷）
  printf '[{"cwd":"%s","errors":[],"warnings":[],"hooks":[{"key":"opsx-workflow@opsx-workflow:hooks/hooks.json:pre_tool_use:0:0","eventName":"preToolUse","pluginId":"opsx-workflow@opsx-workflow","source":"plugin","sourcePath":"%s","trustStatus":"%s","enabled":%s},{"key":"opsx-workflow@opsx-workflow:hooks/hooks.json:stop:0:0","eventName":"stop","pluginId":"opsx-workflow@opsx-workflow","source":"plugin","sourcePath":"%s","trustStatus":"trusted","enabled":true},{"key":"warp@claude-code-warp:hooks/hooks.json:stop:0:0","eventName":"stop","pluginId":"warp@claude-code-warp","source":"plugin","trustStatus":"untrusted","enabled":true}]}]' "$R" "$CODEX_PLUGIN_COPY/hooks/hooks.json" "$1" "$2" "$CODEX_PLUGIN_COPY/hooks/hooks.json" > "$FX/codex-hooks.json"
}
export OPSX_TEST_CODEX_HOOKS="$FX/codex-hooks.json"
refused() { # <label>：拒派要非 0、說要重新信任，且沒碰 herdr、沒開 worktree、沒寫 dispatch.json
  : > "$OPSX_FAKE_LOG"
  out="$(opsx dispatch codex-card --agent codex --mode autopilot 2>&1)"; [ $? -ne 0 ] || fail "$1: 要拒派"
  echo "$out" | grep -q '信任' || fail "$1: 訊息要說去 codex 信任 opsx hook: $out"
  assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "$1: 拒派不碰 herdr"
  [ ! -d "$R/.claude/worktrees/codex-card" ] || fail "$1: 拒派不開 worktree"
  python3 -I -c 'import json,sys;assert "Agentory-CS/codex-card" not in json.load(open(sys.argv[1]))' "$OPSX_STATE_DIR/dispatch.json" || fail "$1: 拒派不寫 dispatch.json"
}
codex_hooks untrusted true; refused "沒信任"
codex_hooks modified true; refused "hook 改版後信任失效"
codex_hooks trusted false; refused "opsx hook 被停用"
printf '[]' > "$FX/codex-hooks.json"; refused "沒裝 opsx plugin"
# 問不到 codex（PATH 上沒有）不能當成已信任
out="$(PATH=/usr/bin:/bin python3 -I "$OPSX_ROOT/bin/lib/codex_trust.py" "$R")"; assert_eq "$?" 2 "沒有 codex 要回 2: $out"
codex_hooks trusted true
printf '\n# stale copy\n' >> "$CODEX_PLUGIN_COPY/hooks/opsx-grant-gate.sh"
refused "信任的 hook 腳本過期"
[[ "$out" == *'codex plugin add'* ]] || fail "過期副本要提示重裝: $out"
cp "$OPSX_ROOT/hooks/opsx-grant-gate.sh" "$CODEX_PLUGIN_COPY/hooks/"
printf '\n# stale copy\n' >> "$CODEX_PLUGIN_COPY/bin/opsx"
refused "信任的 bin 腳本過期"
cp "$OPSX_ROOT/bin/opsx" "$CODEX_PLUGIN_COPY/bin/"

malformed_hooks() { # <field> <jq filter>
  codex_hooks trusted true
  jq "$2" "$FX/codex-hooks.json" > "$FX/malformed-hooks.json"
  mv "$FX/malformed-hooks.json" "$FX/codex-hooks.json"
  out="$(python3 -I "$OPSX_ROOT/bin/lib/codex_trust.py" "$R" 2>&1)"
  assert_eq "$?" 2 "回應缺欄位 $1: $out"
  [[ "$out" == *"回應缺欄位 $1"* && "$out" != *Traceback* ]] || fail "要印欄位 $1: $out"
  refused "回應缺欄位 $1"
  [[ "$out" == *"回應缺欄位 $1"* ]] || fail "拒派訊息要印欄位 $1: $out"
}
OPSX_TEST_CODEX_NO_RESULT=1 malformed_hooks result '.'
malformed_hooks data 'null'
malformed_hooks hooks 'del(.[0].hooks)'
malformed_hooks key 'del(.[0].hooks[0].key)'
malformed_hooks enabled '.[0].hooks[0].enabled = "true"'
malformed_hooks trustStatus 'del(.[0].hooks[0].trustStatus)'
malformed_hooks sourcePath 'del(.[0].hooks[0].sourcePath)'
codex_hooks trusted true
: > "$OPSX_FAKE_LOG"
out="$(opsx dispatch codex-card --agent codex --mode autopilot 2>&1)" || fail "已信任要派得出去: $out"
wait_drive Agentory-CS codex-card
assert_grep "^agent start codex-card --kind codex --pane w1:pE -- -a never -s workspace-write --add-dir $R/openspec --add-dir $OPSX_STATE_DIR\$" "$OPSX_FAKE_LOG"
assert_not_grep 'dangerously-bypass-hook-trust' "$OPSX_FAKE_LOG"
opsx stop codex-card >/dev/null 2>&1 || fail "stop codex-card"
unset OPSX_TEST_CODEX_HOOKS
# interactive 的 claude 也要 --add-dir（互動模式一樣在沙盒裡）
opsx stop retry-backoff >/dev/null 2>&1 || fail "stop before redispatch"
: > "$OPSX_FAKE_LOG"
opsx dispatch retry-backoff --agent claude --mode interactive >/dev/null 2>&1 || fail "redispatch interactive claude"
assert_grep "^agent start retry-backoff --kind claude --pane w1:pE -- --model claude-sonnet-5-5 --settings $OPSX_STATE_DIR/settings/Agentory-CS-retry-backoff-interactive.json --add-dir $R/openspec --add-dir $OPSX_STATE_DIR\$" "$OPSX_FAKE_LOG"   # kind 已是 bug-fix → sonnet
assert_not_grep '--permission-mode' "$OPSX_FAKE_LOG"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["permissions"];assert d=={"additionalDirectories":[sys.argv[2],sys.argv[3]]},d' "$OPSX_STATE_DIR/settings/Agentory-CS-retry-backoff-interactive.json" "$R/openspec" "$OPSX_STATE_DIR" || fail "interactive settings 只該有 additionalDirectories"
# interactive 重派不能蓋掉 autopilot 那份的 allow / deny
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["permissions"];assert d["allow"] and "Bash(git push --force:*)" in d["deny"],d' "$S" || fail "interactive 重派蓋掉了 autopilot 的 settings"

# --- 沒掛 workspace 的 repo → 開新 workspace 並記下來 ---
R2="$(mk_repo scam-guard https://github.com/Mikaelaaaaa/scam-guard.git)"
mkdir -p "$R2/openspec/changes/rdap-timeout"; printf 'schema: opsx\n' > "$R2/openspec/changes/rdap-timeout/.openspec.yaml"
: > "$OPSX_FAKE_LOG"; cd "$R2"
opsx dispatch rdap-timeout --agent claude --mode autopilot --kind dev >/dev/null 2>&1 || fail "dispatch unmapped repo"
assert_grep '^workspace create --label scam-guard' "$OPSX_FAKE_LOG"
assert_grep '^"scam-guard" = "scam-guard"$' "$OPSX_STATE_DIR/workspaces.toml"   # 記 label，id 在 dispatch.json
assert_grep '^tab create --workspace w9 ' "$OPSX_FAKE_LOG"
assert_grep '^agent start rdap-timeout --kind claude --pane w1:pE -- --model claude-opus-5-5 ' "$OPSX_FAKE_LOG"   # dev → opus
# --- workspaces.toml 寫了 herdr 沒有的 label → 明講，不猜 ---
R3="$(mk_repo gmtc-rag)"; mkdir -p "$R3/openspec/changes/z"; printf 'schema: opsx\n' > "$R3/openspec/changes/z/.openspec.yaml"
printf '"gmtc-rag" = "develop"\n' >> "$OPSX_STATE_DIR/workspaces.toml"
out="$(cd "$R3" && opsx dispatch z --agent claude --mode autopilot --kind dev 2>&1)"; [ $? -ne 0 ] || fail "沒有的 workspace 要失敗"
echo "$out" | grep -q 'develop' && echo "$out" | grep -q 'agnetory-ai' || fail "要列出現有 label: $out"
assert_grep '^agent prompt rdap-timeout /explore rdap-timeout$' "$OPSX_FAKE_LOG"                       # 沒 explore.md → explore

# --- workplan 有 branch 就用它 ---
R3="$(mk_repo Agentory-AI)"; mkdir -p "$R3/openspec/changes/eval-core"; printf 'schema: opsx\nkind: dev\n' > "$R3/openspec/changes/eval-core/.openspec.yaml"
printf 'features:\n  - name: eval\n    prs:\n      - name: eval-core\n        branch: feat/eval-core-v2/mikaela\n        status: pending\n' > "$R3/openspec/workplan.yaml"
printf '"Agentory-AI" = "w1"\n' >> "$OPSX_STATE_DIR/workspaces.toml"
cd "$R3"; opsx dispatch eval-core --agent claude --mode drive >/dev/null 2>&1 || fail "dispatch with workplan"
wait_drive Agentory-AI eval-core   # --mode drive 是 autopilot 的別名：照樣起 drive，dispatch.json 寫 autopilot
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["Agentory-AI/eval-core"];assert d["mode"]=="autopilot",d' "$OPSX_STATE_DIR/dispatch.json" || fail "--mode drive 要寫成 autopilot"
assert_eq "$(git -C "$R3/.claude/worktrees/eval-core" rev-parse --abbrev-ref HEAD)" "feat/eval-core-v2/mikaela" "workplan branch"

# --- 分支尾巴：OPSX_USER 沒設就用 git user.name；是 git 的占位字「Your Name」或空的就拒絕，不開 worktree 不碰 herdr ---
mkdir -p "$R3/openspec/changes/noname-card"; printf 'schema: opsx\nkind: dev\n' > "$R3/openspec/changes/noname-card/.openspec.yaml"
: > "$OPSX_FAKE_LOG"
out="$(OPSX_USER= opsx dispatch noname-card --agent claude --mode autopilot 2>&1)" || fail "git user.name t should name the branch: $out"
assert_eq "$(git -C "$R3/.claude/worktrees/noname-card" rev-parse --abbrev-ref HEAD)" "feat/noname-card/t" "branch from git user.name"
opsx stop noname-card >/dev/null 2>&1; rm -rf "$R3/.claude/worktrees/noname-card"; git -C "$R3" worktree prune; git -C "$R3" branch -D feat/noname-card/t >/dev/null 2>&1
git -C "$R3" config user.name "Your Name"; : > "$OPSX_FAKE_LOG"
out="$(OPSX_USER= opsx dispatch noname-card --agent claude --mode autopilot 2>&1)"; [ $? -eq 2 ] || fail "placeholder name must be refused: $out"
echo "$out" | grep -q 'OPSX_USER' && echo "$out" | grep -q 'Your Name' || fail "要說怎麼設名字: $out"
[ ! -d "$R3/.claude/worktrees/noname-card" ] || fail "refused dispatch must not open a worktree"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "refused dispatch must not touch herdr"
git -C "$R3" config user.name t

# --- stop ---
: > "$OPSX_FAKE_LOG"; cd "$R"
opsx stop retry-backoff >/dev/null 2>&1 || fail "stop"
assert_grep '^pane close w1:pE$' "$OPSX_FAKE_LOG"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["Agentory-CS/retry-backoff"];assert d["mode"]=="stopped" and d["stopped_at"],d' "$OPSX_STATE_DIR/dispatch.json"
assert_eq "$(last_row)" "你$(printf '\t')已停止"
assert_rc 2 opsx stop nope

# --- 停下的代管卡重派（auto-dispatch 4.2）：整筆改寫，不再帶 via / herdr_name ---
python3 -I -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));e=d["Agentory-CS/retry-backoff"];e.update(mode="stopped",via="p",herdr_name="p");json.dump(d,open(p,"w"))' "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"
out="$(opsx dispatch retry-backoff --agent claude --mode autopilot 2>&1)" || fail "redispatch 代管卡: $out"
python3 -I -c 'import json,sys;e=json.load(open(sys.argv[1]))["Agentory-CS/retry-backoff"];assert "via" not in e and "herdr_name" not in e and e["mode"]=="autopilot",e' "$OPSX_STATE_DIR/dispatch.json" || fail "重派要整筆改寫"
assert_grep '^agent start retry-backoff ' "$OPSX_FAKE_LOG"

# --- herdr 名不撞（auto-dispatch 4.3）：還在跑的代管卡的 herdr_name 是 coord，就不准再派一張叫 coord 的卡 ---
mkdir -p "$R/openspec/changes/coord"; printf 'schema: opsx\nkind: dev\n' > "$R/openspec/changes/coord/.openspec.yaml"
python3 -I -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["Other-Repo/kid"]={"mode":"autopilot","pane":"w9:p1","via":"coord","herdr_name":"coord"};json.dump(d,open(p,"w"))' "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"
out="$(opsx dispatch coord --agent claude --mode autopilot 2>&1)"; [ $? -eq 2 ] || fail "slug 撞到 herdr_name 要拒絕: $out"
echo "$out" | grep -q 'Other-Repo/kid' || fail "要說撞到哪一筆: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "拒絕時不碰 herdr"

# --- 已交接的條目不算撞名（auto-dispatch 6.1）：續接後父卡那筆留著 herdr_name，子卡停掉後要能重派 ---
mkdir -p "$R/openspec/changes/coord2"; printf 'schema: opsx\nkind: dev\n' > "$R/openspec/changes/coord2/.openspec.yaml"
python3 -I -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["Other-Repo/old"]={"mode":"autopilot","pane":"w9:p2","herdr_name":"coord2","handed_to":["coord2"]};json.dump(d,open(p,"w"))' "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx dispatch coord2 --agent claude --mode autopilot 2>&1)" || fail "已交接的條目不該擋重派: $out"

# --- fan-out 的父卡（auto-dispatch 6.7）：handed_to 列了子卡，但 pane 還活著、herdr 名還是父卡，同名的卡照樣不准派 ---
mkdir -p "$R/openspec/changes/coord3"; printf 'schema: opsx\nkind: dev\n' > "$R/openspec/changes/coord3/.openspec.yaml"
python3 -I -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["Other-Repo/coord3"]={"mode":"autopilot","pane":"w9:p3","handed_to":["k1","k2"]};json.dump(d,open(p,"w"))' "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"
out="$(opsx dispatch coord3 --agent claude --mode autopilot 2>&1)"; [ $? -eq 2 ] || fail "fan-out 父卡的 pane 還活著，同名要拒絕: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "拒絕時不碰 herdr"
echo ok
