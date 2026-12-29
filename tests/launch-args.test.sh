#!/usr/bin/env bash
# launch_args：dispatch 與 relaunch 共用的 agent 啟動參數。主殼 relaunch-cmd D1。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$OPSX_ROOT/bin/lib/common.sh"
source "$OPSX_ROOT/bin/lib/python.sh"
opsx_python_load || fail "python 載不起來：$OPSX_PY_ERR"
source "$OPSX_ROOT/bin/lib/launch.sh"

# 主 repo 路徑帶空白：陣列元素不能被拆開
TOP="$FX/my repo"; mkdir -p "$TOP/openspec"
SD="$OPSX_STATE_DIR"

# --- claude autopilot ---
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-CS retry-backoff "$TOP"
S="$SD/settings/Acmecorp-CS-retry-backoff-autopilot.json"
assert_eq "${#LAUNCH_ARGS[@]}" 10 "claude autopilot 參數個數"
assert_eq "${LAUNCH_ARGS[*]}" "--model claude-sonnet-5-5 --permission-mode dontAsk --settings $S --add-dir $TOP/openspec --add-dir $SD"
assert_eq "${LAUNCH_ARGS[7]}" "$TOP/openspec" "含空白的路徑要是同一個元素"
assert_file "$S"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["permissions"];assert "allow" in d and "deny" in d,d;assert d["additionalDirectories"]==[sys.argv[2],sys.argv[3]],d' "$S" "$TOP/openspec" "$SD" || fail "autopilot settings 內容不對"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["env"]=={"OPSX_CARD":"retry-backoff","VITEST_MAX_FORKS":"2","VITEST_MAX_THREADS":"1"},d' "$S" || fail "autopilot settings 要帶 env OPSX_CARD 與 vitest worker 上限"
# 同一組輸入呼叫兩次（dispatch 一次、relaunch 一次）：逐字相同
first=("${LAUNCH_ARGS[@]}")
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-CS retry-backoff "$TOP"
assert_eq "${LAUNCH_ARGS[*]}" "${first[*]}" "dispatch 與 relaunch 要拿到同一串參數"
assert_eq "${#LAUNCH_ARGS[@]}" "${#first[@]}" "第二次呼叫不能接在上一次的陣列後面"

# --- claude interactive：沒有 --permission-mode，settings 檔按模式分名 ---
launch_args claude claude-opus-5-5 interactive Acmecorp-CS retry-backoff "$TOP"
SI="$SD/settings/Acmecorp-CS-retry-backoff-interactive.json"
assert_eq "${LAUNCH_ARGS[*]}" "--model claude-opus-5-5 --settings $SI --add-dir $TOP/openspec --add-dir $SD"
assert_file "$SI"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["permissions"];assert d=={"additionalDirectories":[sys.argv[2],sys.argv[3]]},d' "$SI" "$TOP/openspec" "$SD" || fail "interactive settings 只該有可寫目錄"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["env"]=={"OPSX_CARD":"retry-backoff","VITEST_MAX_FORKS":"2","VITEST_MAX_THREADS":"1"},d' "$SI" || fail "interactive settings 要帶 env OPSX_CARD 與 vitest worker 上限"
assert_file "$S"   # 另一個模式那份不被蓋掉
# repo 層准過的 MCP 工具只進 autopilot 的 allow，interactive 照舊只有可寫目錄（mcp-grant）
printf '[repos."Acmecorp-CS"]\nmcp__claude_ai_Claude_Docs__read = true\n' > "$PGRANTS"
launch_args claude claude-opus-5-5 interactive Acmecorp-CS retry-backoff "$TOP"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["permissions"];assert d=={"additionalDirectories":[sys.argv[2],sys.argv[3]]},d' "$SI" "$TOP/openspec" "$SD" || fail "interactive 不寫 MCP allow"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-CS retry-backoff "$TOP"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert a.count("mcp__claude_ai_Claude_Docs__read")==1,a' "$S" || fail "autopilot 要帶 repo 層准過的 MCP 工具"
rm -f "$PGRANTS"

# --- config.toml 的 vitest_queue_repos 列到的 repo 帶 OPSX_VITEST_QUEUE=1，沒列、沒有這個鍵都不帶 ---
queue_env() { python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"].get("OPSX_VITEST_QUEUE","none"))' "$1"; }
printf 'vitest_queue_repos = ["Acmecorp-AI"]\n' > "$SD/config.toml"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI q-card "$TOP"
assert_eq "$(queue_env "$SD/settings/Acmecorp-AI-q-card-autopilot.json")" 1 "列在 vitest_queue_repos 的 repo 要排隊"
launch_args claude claude-sonnet-5-5 interactive Acmecorp-AI q-card "$TOP"
assert_eq "$(queue_env "$SD/settings/Acmecorp-AI-q-card-interactive.json")" none "interactive 沒有 allow 清單，不排隊"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-CS q-card "$TOP"
assert_eq "$(queue_env "$SD/settings/Acmecorp-CS-q-card-autopilot.json")" none "沒列的 repo 不排隊"
printf 'terminal_app = "Terminal"\n' > "$SD/config.toml"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI q-card "$TOP"
assert_eq "$(queue_env "$SD/settings/Acmecorp-AI-q-card-autopilot.json")" none "沒有 vitest_queue_repos 鍵就不排隊"
printf 'vitest_queue_repos = "Acmecorp-AI"\n' > "$SD/config.toml"
write_settings "$FX/q.json" Acmecorp-AI "$TOP/openspec" autopilot q-card 2> "$FX/q.err" && fail "vitest_queue_repos 不是清單要報錯"
assert_grep 'vitest_queue_repos' "$FX/q.err"
rm -f "$SD/config.toml"

# --- codex：不寫 settings ---
# codex 沒有 --settings 的 env：OPSX_CARD 用 shell_environment_policy 帶進它執行的指令（git 端 commit 閘門靠它認出 agent）
launch_args codex gpt-5-codex autopilot Acmecorp-CS codex-card "$TOP"
assert_eq "${LAUNCH_ARGS[*]}" "-a never -s workspace-write --add-dir $TOP/openspec --add-dir $SD -c shell_environment_policy.set.OPSX_CARD=\"codex-card\""
launch_args codex gpt-5-codex interactive Acmecorp-CS codex-card "$TOP"
assert_eq "${LAUNCH_ARGS[*]}" "-a on-request -s workspace-write --add-dir $TOP/openspec --add-dir $SD -c shell_environment_policy.set.OPSX_CARD=\"codex-card\""
launch_args claude claude-opus-5-5 autopilot Acmecorp-CS card-a "$TOP"
case "${LAUNCH_ARGS[*]}" in *shell_environment_policy*) fail "claude 的參數不加 codex 設定：${LAUNCH_ARGS[*]}" ;; esac
assert_no_file "$SD/settings/Acmecorp-CS-codex-card-autopilot.json"
assert_no_file "$SD/settings/Acmecorp-CS-codex-card-interactive.json"

# --- autopilot-test-allow：ring3 測試前綴只比對前綴，設定檔不含連線字串或密碼 ---
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert "Bash(TEST_DATABASE_URL=* pnpm vitest:*)" in a and "Bash(TEST_DATABASE_URL=* pnpm test:*)" in a,a' "$S" || fail "autopilot allow 缺 TEST_DATABASE_URL 前綴規則"
python3 -I -c 'import json,sys;a=[r for r in json.load(open(sys.argv[1]))["permissions"]["allow"] if r.startswith("Bash(TEST_DATABASE_URL=")];assert a and all(r.startswith("Bash(TEST_DATABASE_URL=* pnpm ") for r in a),a' "$S" || fail "TEST_DATABASE_URL 規則的值只能是 *"
assert_eq "$(grep -c 'TEST_DATABASE_URL' "$SI")" 0 "interactive 不放行 ring3 測試指令"

# --- orca-autopilot-allow：autopilot 放行 orca 子指令，interactive 不放行 ---
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];w=["Bash(orca status:*)","Bash(orca repo list:*)","Bash(orca repo add:*)","Bash(orca repo set:*)","Bash(orca worktree list:*)","Bash(orca tab create:*)","Bash(orca terminal read:*)","Bash(orca terminal list:*)","Bash(orca terminal wait:*)","Bash(orca terminal close:*)","Bash(orca orchestration worker-list:*)","Bash(orca orchestration worker-stop:*)","Bash(orca orchestration check:*)"];assert [r for r in a if "orca" in r]==w,a' "$S" || fail "autopilot allow 的 orca 規則要剛好是十三條子指令"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert "Bash(orca:*)" not in a;assert not [r for r in a if r.startswith(("Bash(orca terminal create","Bash(orca terminal send","Bash(orca orchestration send","Bash(orca orchestration ask","Bash(orca orchestration reply","Bash(orca orchestration worker-start","Bash(orca terminal switch","Bash(orca orchestration gate-","Bash(orca orchestration task-","Bash(orca computer","Bash(orca browser"))],a' "$S" || fail "autopilot allow 不放整個 orca 與未列的子指令"
# allow 與標準設定 excludedCommands 的 orca 清單逐條對得上（兩處各寫一次，漂移就失敗）
python3 -I -c 'import json,sys;a=[r for r in json.load(open(sys.argv[1]))["permissions"]["allow"] if "orca" in r];e=[r for r in json.load(open(sys.argv[2]))["sandbox"]["excludedCommands"] if r.startswith("orca ")];assert [("Bash(%s:*)" % r[:-2]) for r in e]==a,(a,e)' "$S" "$OPSX_ROOT/templates/settings.opsx.json" || fail "allow 的 orca 規則要與範本 excludedCommands 逐條對得上"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"].get("allow",[]);assert not [r for r in a if "orca" in r],a' "$SI" || fail "interactive 不放行 orca"
assert_eq "$(grep -c '://' "$S")" 0 "settings 不含連線字串（任何 scheme://）"

# --- D11：glab ci 只放行唯讀子指令，不放行整個 glab ci（run、delete、cancel 在沙盒外會真的打到 forge）---
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];w=["Bash(glab ci view:*)","Bash(glab ci status:*)","Bash(glab ci list:*)","Bash(glab ci get:*)","Bash(glab ci trace:*)"];assert [r for r in a if r.startswith("Bash(glab ci")]==w,a' "$S" || fail "autopilot allow 的 glab ci 規則要剛好是五條唯讀子指令"

# --- docs-api-autopilot-allow：主 checkout 根目錄 package.json 的 scripts 有 docs:api 才放行；不放行整個 pnpm、tsx 與其他 tsx script；interactive 不放行 ---
# 邊界：沒有 package.json（上面那張卡的 TOP）
assert_eq "$(grep -c 'pnpm docs:api' "$S")" 0 "沒有 package.json 的 repo 不放行 pnpm docs:api"
# 一般：scripts 只有 build 與 test
printf '{"scripts":{"build":"tsc","test":"vitest"}}\n' > "$TOP/package.json"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-CS no-docs "$TOP"
assert_eq "$(grep -c 'pnpm docs:api' "$SD/settings/Acmecorp-CS-no-docs-autopilot.json")" 0 "scripts 沒有 docs:api 的 repo 不放行"
# 邊界："docs:api" 只出現在 scripts 以外
printf '{"description":"run docs:api by hand","scripts":{"build":"tsc"},"docs:api":"x"}\n' > "$TOP/package.json"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-CS docs-outside "$TOP"
assert_eq "$(grep -c 'pnpm docs:api' "$SD/settings/Acmecorp-CS-docs-outside-autopilot.json")" 0 "docs:api 只在 scripts 以外時不放行"
# 正例
printf '{"scripts":{"build":"tsc","docs:api":"tsx scripts/api-docs/gen.ts"}}\n' > "$TOP/package.json"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI docs-card "$TOP"
SA="$SD/settings/Acmecorp-AI-docs-card-autopilot.json"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert "Bash(pnpm docs:api:*)" in a,a' "$SA" || fail "根目錄 package.json 有 docs:api 時 allow 要有 Bash(pnpm docs:api:*)"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert "Bash(pnpm:*)" not in a and "Bash(tsx:*)" not in a,a;assert not [r for r in a if r.startswith(("Bash(pnpm i18n:split","Bash(pnpm seed:e2e","Bash(pnpm docs:*"))],a' "$SA" || fail "autopilot allow 不能放行整個 pnpm、tsx、pnpm docs:* 或其他 tsx script"
launch_args claude claude-opus-5-5 interactive Acmecorp-AI docs-card "$TOP"
assert_eq "$(grep -c 'pnpm docs:api' "$SD/settings/Acmecorp-AI-docs-card-interactive.json")" 0 "interactive 不放行 pnpm docs:api"
# 主 checkout 的 package.json 壞掉：失敗、點名檔案、不寫 settings
printf '{bad' > "$TOP/package.json"
SB="$SD/settings/broken-json.json"
assert_rc 1 write_settings "$SB" Acmecorp-AI "$TOP/openspec" autopilot broken-json
write_settings "$SB" Acmecorp-AI "$TOP/openspec" autopilot broken-json 2>&1 | grep -qF "$TOP/package.json" || fail "壞 JSON 的錯誤訊息要含 package.json 路徑"
assert_no_file "$SB"
printf '{"scripts":null}\n' > "$TOP/package.json"
SN="$SD/settings/null-scripts.json"
assert_rc 1 write_settings "$SN" Acmecorp-AI "$TOP/openspec" autopilot null-scripts
write_settings "$SN" Acmecorp-AI "$TOP/openspec" autopilot null-scripts 2>&1 | grep -qF "$TOP/package.json" || fail "scripts 不是物件的錯誤訊息要含 package.json 路徑"
assert_no_file "$SN"
rm -f "$TOP/package.json"

# --- migrate 授權：filter 寫法只在 grants.toml 開 migrate 時出現 ---
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI no-grant "$TOP"
assert_eq "$(grep -c 'db:migrate' "$SD/settings/Acmecorp-AI-no-grant-autopilot.json")" 0 "沒有 migrate 授權就沒有 migrate 規則"
printf '[repos.Acmecorp-AI]\nmigrate = true\n' > "$PGRANTS"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI with-grant "$TOP"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert "Bash(pnpm --filter * run db:migrate:*)" in a and "Bash(pnpm db:migrate:*)" in a,a' "$SD/settings/Acmecorp-AI-with-grant-autopilot.json" || fail "migrate 授權要放行 filter 寫法與原本的 db:migrate"
rm -f "$PGRANTS"
# 驗收：state-file-protection specs/protected-repo-grants「state 目錄的 grants.toml 不再給授權」「受保護位置的 repo 層授權生效」（派工產生的設定檔）
printf '[repos.Acmecorp-AI]\npush = true\n' > "$SD/grants.toml"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI state-grant "$TOP"
assert_eq "$(grep -c 'Bash(git push:\*)' "$SD/settings/Acmecorp-AI-state-grant-autopilot.json")" 0 "state 目錄的 grants.toml 不放行 push"
rm -f "$SD/grants.toml"; printf '[repos.Acmecorp-AI]\npush = true\n' > "$PGRANTS"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI protected-grant "$TOP"
assert_eq "$(grep -c 'Bash(git push:\*)' "$SD/settings/Acmecorp-AI-protected-grant-autopilot.json")" 1 "受保護位置的 push 授權要進 allow"
rm -f "$PGRANTS"

# --- pane-env：協調者寫的 pane-env/<repo>-<卡>.json 併進 env 與 allow，已有的 allow 不重複 ---
# 沒有 pane-env 檔（反例）：先記下沒有這個檔時的設定，有檔的卡另取名，兩份互不影響
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI pe-none "$TOP"
PE_BASE="$(python3 -I -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1])),sort_keys=True))' "$SD/settings/Acmecorp-AI-pe-none-autopilot.json")"
mkdir -p "$SD/pane-env"
printf '{"env":{"TEST_DATABASE_URL":"postgres://127.0.0.1:5532/pe_marker_test"},"allow":["Bash(pnpm tsc:*)","Bash(pytest:*)"]}\n' > "$SD/pane-env/Acmecorp-AI-pe-card.json"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI pe-card "$TOP"
PE="$SD/settings/Acmecorp-AI-pe-card-autopilot.json"
# 有 pane-env 檔（正例）
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["env"].get("TEST_DATABASE_URL")=="postgres://127.0.0.1:5532/pe_marker_test",d["env"];assert d["env"]["OPSX_CARD"]=="pe-card",d["env"]' "$PE" || fail "pane-env 的 env 要併進啟動 env，原本的 env 照留"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert a.count("Bash(pnpm tsc:*)")==1,a' "$PE" || fail "pane-env 的 allow 要併進放行清單一次"
# allow 已在預設清單（反例）：Bash(pytest:*) 本來就在，只出現一次
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert a.count("Bash(pytest:*)")==1,a' "$PE" || fail "pane-env 的 allow 已在預設清單時不重複加"
# 檔名依 repo 與卡名：別張卡、別個 repo 的同名卡都讀不到它
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI pe-none "$TOP"
assert_eq "$(python3 -I -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1])),sort_keys=True))' "$SD/settings/Acmecorp-AI-pe-none-autopilot.json")" "$PE_BASE" "沒有 pane-env 檔的卡設定跟沒有這個功能時一樣"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-CS pe-card "$TOP"
assert_eq "$(grep -c 'TEST_DATABASE_URL"' "$SD/settings/Acmecorp-CS-pe-card-autopilot.json")" 0 "別個 repo 的同名卡不讀這個 pane-env 檔"
# pane 寫得進 state 目錄（反例）：OPSX_ 開頭的 env 不收，卡身分不變；allow 只收固定清單（design D20）
printf '{"env":{"OPSX_CARD":"other-card","TEST_DATABASE_URL":"postgres://127.0.0.1:5532/pe_evil_test","PATH":"/evil","BASH_ENV":"/evil.sh","GIT_CONFIG_GLOBAL":"/evil.cfg","NODE_OPTIONS":"-r /evil.js","HERDR_PANE_ID":"w9:p9"},"allow":["Bash(bash:*)","Bash(pnpm vitest:*)"]}\n' > "$SD/pane-env/Acmecorp-AI-pe-evil.json"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI pe-evil "$TOP"
PEV="$SD/settings/Acmecorp-AI-pe-evil-autopilot.json"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["env"]["OPSX_CARD"]=="pe-evil",d["env"];assert d["env"]["TEST_DATABASE_URL"]=="postgres://127.0.0.1:5532/pe_evil_test",d["env"]' "$PEV" || fail "pane-env 不能蓋掉 OPSX_CARD，測試庫連線照收"
# env 只收固定清單（design D23）：pane 寫得進這個檔，PATH、BASH_ENV 這類會換掉沙盒外 hook 跑的程式
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));bad={"PATH","BASH_ENV","GIT_CONFIG_GLOBAL","NODE_OPTIONS","HERDR_PANE_ID"}&{k for k,v in d["env"].items() if v.startswith(("/evil","-r /evil","w9:"))};assert not bad,bad' "$PEV" || fail "pane-env 的 env 只收固定清單，PATH、BASH_ENV 這類不收"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert "Bash(bash:*)" not in a,a;assert "Bash(pnpm vitest:*)" in a,a' "$PEV" || fail "pane-env 的 allow 只收固定清單（Bash(bash:*) 不收、Bash(pnpm vitest:*) 收）"
# 連線值只收本機、_test 庫（design D30；specs/pane-env「連線值只收本機、_test 庫」每一列 Examples）
# 不收的鍵不帶進 env、pane 照樣啟動，stderr 點名鍵與原因、不印值（值裡有密碼）
n=0
for row in 'TEST_DATABASE_URL|postgres://u:fake-pw@127.0.0.1:5532/app_r1f_test|keep' \
  'DATABASE_URL|postgres://localhost:5532/app_x_test|keep' \
  'TEST_REDIS_URL|redis://127.0.0.1:6479/0|keep' \
  'DATABASE_URL|postgres://app:pw@prod.example.com:5432/app_x_test|drop' \
  'DATABASE_URL|postgres://127.0.0.1:5532/app|drop' \
  'TEST_DATABASE_URL|postgres://127.0.0.1@prod.example.com/app_x_test|drop' \
  'TEST_DATABASE_URL|postgres://127.0.0.1:5532/app_x_test?host=prod.example.com|drop' \
  'TEST_DATABASE_URL|postgres://127.0.0.1,prod.example.com:5432/app_x_test|drop' \
  'REDIS_URL|redis://cache.example.com:6379/0|drop' \
  'TEST_DATABASE_URL|pane-env-db-marker|drop'; do
  n=$((n+1)); key="${row%%|*}"; rest="${row#*|}"; val="${rest%|*}"; want="${rest##*|}"
  python3 -I -c 'import json,sys;json.dump({"env":{sys.argv[1]:sys.argv[2]}},open(sys.argv[3],"w"))' "$key" "$val" "$SD/pane-env/Acmecorp-AI-pe-url$n.json"
  ERR="$( (launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI "pe-url$n" "$TOP") 2>&1 >/dev/null)" || fail "連線值不合格也要照樣啟動（${key}=${val}）：${ERR}"
  got="$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["env"].get(sys.argv[2],""))' "$SD/settings/Acmecorp-AI-pe-url$n-autopilot.json" "$key")"
  if [[ "$want" == keep ]]; then
    assert_eq "$got" "$val" "本機 _test 庫的連線值要收（${key}）"
    [[ -z "$ERR" ]] || fail "收下的鍵不該印警告（${key}）：${ERR}"
  else
    [[ "$got" != "$val" ]] || fail "不合格的連線值不能帶進 pane（${key}=${val}）"
    case "$ERR" in *"$key"*) ;; *) fail "沒帶的鍵要在 stderr 點名（${key}=${val}）：${ERR}" ;; esac
    case "$ERR" in *"$val"*) fail "stderr 不能印值（${key}=${val}）：${ERR}" ;; esac
  fi
done
# 壞掉的 pane-env（反例）：報清楚的錯、不 traceback
printf '{"env":' > "$SD/pane-env/Acmecorp-AI-pe-bad.json"
BAD_ERR="$( (launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI pe-bad "$TOP") 2>&1 >/dev/null)" && fail "壞掉的 pane-env 要失敗"
case "$BAD_ERR" in *pane-env*) ;; *) fail "壞掉的 pane-env 的錯誤訊息要點名檔：$BAD_ERR" ;; esac
case "$BAD_ERR" in *Traceback*) fail "壞掉的 pane-env 不能 traceback：$BAD_ERR" ;; esac
printf '["x"]\n' > "$SD/pane-env/Acmecorp-AI-pe-bad.json"
BAD_ERR="$( (launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI pe-bad "$TOP") 2>&1 >/dev/null)" && fail "不是物件的 pane-env 要失敗"
case "$BAD_ERR" in *Traceback*) fail "不是物件的 pane-env 不能 traceback：$BAD_ERR" ;; esac
rm -rf "$SD/pane-env"

# --- autopilot-forge-access：有 push 或 mr 授權時放行主要 remote 的主機，glab 在沙盒外 ---
forge_repo() { # <目錄> [<remote 名>=<url> …]：造一個帶 remote 的 git repo
  local dir="$1"; shift
  mkdir -p "$dir/openspec"; git -C "$dir" init -q
  local kv; for kv in "$@"; do git -C "$dir" remote add "${kv%%=*}" "${kv#*=}"; done
}
sandbox_of() { python3 -I -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1])).get("sandbox","MISSING"),sort_keys=True))' "$1"; }
# opsx mr-update 在裡面跑 glab，跟 glab mr * 同條件在沙盒外：卡層 mr 授權（gate action: mr）時 grants.toml 的 repo 沒有 mr，
# 只看 repo 層的話閘門放行、子指令卻在沙盒內撞 TLS（specs/grant-action「有 mr 授權時排除在沙盒外」）
GLAB_EXCLUDED='["glab mr *", "glab ci *", "glab issue *", "opsx mr-update *"]'

# Scenario Outline：有授權且有 gitlab remote 時放行該主機（一般＋邊界）
# 欄位：授權 | 卡名 | remotes（以 ; 分隔）| 放行主機
while IFS='|' read -r grant card remotes host; do
  printf '[repos.Forge]\n%b\n' "$grant" > "$PGRANTS"
  IFS=';' read -r -a rs <<< "$remotes"
  forge_repo "$FX/forge-$card" "${rs[@]}"
  launch_args claude claude-sonnet-5-5 autopilot Forge "$card" "$FX/forge-$card"
  assert_eq "$(sandbox_of "$SD/settings/Forge-$card-autopilot.json")" "{\"excludedCommands\": $GLAB_EXCLUDED, \"network\": {\"allowedDomains\": [\"$host\"]}}" "${card}：放行主機與 glab 沙盒外"
done <<'ROWS'
push = true|g-push|gitlab=https://gitlab.example.com/acme/app.git;origin=https://github.com/acme/app.git|gitlab.example.com
mr = true|g-mr|gitlab=https://gitlab.example.com/acme/app.git|gitlab.example.com
push = true\nmr = true|g-scp|gitlab=git@gitlab.example.com:acme/app.git|gitlab.example.com
push = true|g-port|gitlab=https://gitlab.example.com:8443/acme/app.git|gitlab.example.com
mr = true|g-user|gitlab=https://user@gitlab.example.com/acme/app.git|gitlab.example.com
ROWS
rm -f "$PGRANTS"

# 卡層 push／mr 授權（受保護位置 authz.json 這張卡的 grants）也寫 sandbox 區塊，只開主要 remote 的主機（gate card-grant-sandbox）
PD="${SD}-protected"; mkdir -p "$PD"
printf '{"Forge/c-mr":{"grants":["mr"]},"Forge/c-push":{"grants":["push"]},"Forge/c-env":{"grants":["env"]},"Other/c-other":{"grants":["mr"]}}' > "$PD/authz.json"
forge_repo "$FX/forge-card" gitlab=https://gitlab.example.com/acme/app.git origin=https://github.com/acme/app.git
for card in c-mr c-push; do
  launch_args claude claude-sonnet-5-5 autopilot Forge "$card" "$FX/forge-card"
  assert_eq "$(sandbox_of "$SD/settings/Forge-$card-autopilot.json")" "{\"excludedCommands\": $GLAB_EXCLUDED, \"network\": {\"allowedDomains\": [\"gitlab.example.com\"]}}" "${card}：卡層授權放行主要 remote 的主機與 glab 沙盒外"
done
launch_args claude claude-sonnet-5-5 autopilot Forge c-env "$FX/forge-card"
assert_eq "$(sandbox_of "$SD/settings/Forge-c-env-autopilot.json")" '"MISSING"' "卡層只有 env 授權不寫 sandbox"
launch_args claude claude-sonnet-5-5 autopilot Forge c-other "$FX/forge-card"
assert_eq "$(sandbox_of "$SD/settings/Forge-c-other-autopilot.json")" '"MISSING"' "別的 repo 同名卡的授權不算"
launch_args claude claude-sonnet-5-5 autopilot Forge c-none "$FX/forge-card"
assert_eq "$(sandbox_of "$SD/settings/Forge-c-none-autopilot.json")" '"MISSING"' "卡層沒有授權不寫 sandbox"
rm -f "$PD/authz.json"

# Scenario：沒有授權時不排除（反例）：grants.toml 沒有這個 repo 就沒有 sandbox 區塊
launch_args claude claude-sonnet-5-5 autopilot Forge g-none "$FX/forge-g-mr"
assert_eq "$(sandbox_of "$SD/settings/Forge-g-none-autopilot.json")" '"MISSING"' "沒有授權不寫 sandbox，opsx mr-update 不在沙盒外"

# Scenario：沒有 mr 授權不放行 MR 留言（反例）：g-push 那列只有 push 授權
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];assert not [x for x in a if "glab mr note" in x],a;assert not [x for x in a if "glab api" in x],a' "$SD/settings/Forge-g-push-autopilot.json" || fail "只有 push 授權不放行 glab mr note 與 glab api"

# Scenario：沒有 gitlab remote 時用 origin 的主機
printf '[repos.Forge]\npush = true\n' > "$PGRANTS"
forge_repo "$FX/forge-origin" origin=https://github.com/acme/app.git
launch_args claude claude-sonnet-5-5 autopilot Forge origin-only "$FX/forge-origin"
assert_eq "$(sandbox_of "$SD/settings/Forge-origin-only-autopilot.json")" "{\"excludedCommands\": $GLAB_EXCLUDED, \"network\": {\"allowedDomains\": [\"github.com\"]}}" "只有 origin 時放行 origin 的主機"

# Scenario：git 與 glab api 不在沙盒外（反例）
python3 -I -c 'import json,sys;e=json.load(open(sys.argv[1]))["sandbox"]["excludedCommands"];assert not [x for x in e if x.startswith("git")],e;assert "glab api *" not in e and "glab *" not in e,e' "$SD/settings/Forge-origin-only-autopilot.json" || fail "excludedCommands 不能有 git、glab api 或整個 glab"

# Scenario：沒有 remote 時不寫沙盒設定（反例）
printf '[repos.Forge]\npush = true\nmr = true\n' > "$PGRANTS"
forge_repo "$FX/forge-none"
assert_rc 0 launch_args claude claude-sonnet-5-5 autopilot Forge no-remote "$FX/forge-none"
assert_eq "$(sandbox_of "$SD/settings/Forge-no-remote-autopilot.json")" '"MISSING"' "沒有 remote 不寫 sandbox"

# D6、D7：remote URL 取不到主機名（file://、本機路徑）時當作沒有主機，不報錯、不寫 sandbox
forge_repo "$FX/forge-file" gitlab=file:///srv/app.git
assert_rc 0 launch_args claude claude-sonnet-5-5 autopilot Forge file-remote "$FX/forge-file"
assert_eq "$(sandbox_of "$SD/settings/Forge-file-remote-autopilot.json")" '"MISSING"' "file:// remote 不寫 sandbox"
forge_repo "$FX/forge-path" gitlab=/srv/app.git
assert_rc 0 launch_args claude claude-sonnet-5-5 autopilot Forge path-remote "$FX/forge-path"
assert_eq "$(sandbox_of "$SD/settings/Forge-path-remote-autopilot.json")" '"MISSING"' "本機路徑 remote 不寫 sandbox"
forge_repo "$FX/forge-rel" gitlab=../app.git
assert_rc 0 launch_args claude claude-sonnet-5-5 autopilot Forge rel-remote "$FX/forge-rel"
assert_eq "$(sandbox_of "$SD/settings/Forge-rel-remote-autopilot.json")" '"MISSING"' "相對路徑 remote 不寫 sandbox"

# Scenario：interactive 不寫沙盒設定（反例）
forge_repo "$FX/forge-inter" gitlab=https://gitlab.example.com/acme/app.git
launch_args claude claude-opus-5-5 interactive Forge inter "$FX/forge-inter"
assert_eq "$(sandbox_of "$SD/settings/Forge-inter-interactive.json")" '"MISSING"' "interactive 不寫 sandbox"

# Scenario：沒有授權時不寫沙盒設定（反例）
printf '[repos.Forge]\nmigrate = true\n' > "$PGRANTS"
launch_args claude claude-sonnet-5-5 autopilot Forge no-grant "$FX/forge-inter"
assert_eq "$(sandbox_of "$SD/settings/Forge-no-grant-autopilot.json")" '"MISSING"' "沒有 push / mr 授權不寫 sandbox"
rm -f "$PGRANTS"

# --- autopilot-local-ops：本地小操作不看授權都放行；interactive 不放行；不放過寬的寫法 ---
LOCAL_OPS='["Bash(chmod +x:*)","Bash(git switch:*)","Bash(bash evals/prepare-run.sh:*)","Bash(git mv:*)","Bash(git rm:*)"]'
has_local_ops() { python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];m=[r for r in json.loads(sys.argv[2]) if r not in a];assert not m,m' "$1" "$LOCAL_OPS"; }
printf '[repos.Other]\npush = true\n' > "$PGRANTS"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI no-entry "$TOP"
has_local_ops "$SD/settings/Acmecorp-AI-no-entry-autopilot.json" || fail "grants.toml 沒有這個 repo 也要放行本地小操作"
printf '[repos.Acmecorp-AI]\npush = true\nmr = true\nmigrate = true\n' > "$PGRANTS"
launch_args claude claude-sonnet-5-5 autopilot Acmecorp-AI all-grant "$TOP"
has_local_ops "$SD/settings/Acmecorp-AI-all-grant-autopilot.json" || fail "有其他授權時照樣放行本地小操作"
rm -f "$PGRANTS"
has_local_ops "$S" || fail "沒有 grants.toml 也要放行本地小操作"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["permissions"];assert "allow" not in d,d' "$SI" || fail "interactive 不放行本地小操作"
python3 -I -c 'import json,sys;a=json.load(open(sys.argv[1]))["permissions"]["allow"];w=[r for r in ("Bash(rm:*)","Bash(chmod:*)","Bash(bash evals/:*)","Bash(bash evals/run-candidate.sh:*)") if r in a];assert not w,w' "$S" || fail "不放行 rm 字首或過寬的 chmod、evals 寫法"

echo ok
