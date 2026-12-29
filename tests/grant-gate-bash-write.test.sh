#!/usr/bin/env bash
# Bash 寫檔套用 Edit / Write 同一套第二級判斷：env 檔要 env 授權、沒有既有測試的目錄寫測試檔要 test-path 授權。
# 驗收：openspec/changes/me-20261111-1824/specs/grant-gate-segments/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"

mkdir -p "$R/tests" "$R/src/newdir" "$R/app"
printf 'x\n' > "$R/tests/a.test.sh"; git -C "$R" add tests/a.test.sh; git -C "$R" commit -q -m "fixture: tests"

# test-path：沒有既有測試的目錄
for c in 'cp /tmp/a.test.ts src/newdir/a.test.ts' 'mv /tmp/a.spec.ts src/newdir/a.spec.ts' 'git mv x.ts src/newdir/test_x.py' 'echo x > src/newdir/b_test.go' 'echo x >> src/newdir/c.test.ts' 'echo x | tee src/newdir/d.test.ts' 'echo x | tee -a src/newdir/e.test.ts'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "Bash 寫測試檔要 test-path（${c}）: $(cat "$FX/hook.err")"
  reason "$out" | grep -qF 'action: test-path' || fail "deny 要帶 action: test-path（${c}）: $(reason "$out")"
done
out="$(gg 'cat > src/newdir/f.test.ts <<EOF
x
EOF')"; assert_eq "$(decision "$out")" deny "heredoc 寫測試檔"
# 有既有測試的目錄、檔名不像測試：不管
for c in 'cp /tmp/b.test.ts tests/b.test.ts' 'cp test_env.py tests/test_env.py' 'mv tests/env.test.ts tests/env-loader.test.ts' 'cp environment.spec.ts tests/environment.spec.ts' 'echo x > src/newdir/helper.ts' 'cp a.txt src/newdir/' 'echo hi > out.log' 'echo hi > /dev/null' 'cmd 2>&1' 'echo hi > "$OUT"'; do
  out="$(gg "$c")"; assert_eq "$out" "" "不該出聲（${c}）: $(reason "$out")"
done
# 授權之後放行
card_grants '["test-path"]'
out="$(gg 'cp /tmp/a.test.ts src/newdir/a.test.ts')"; assert_eq "$(decision "$out")" allow "有 test-path 授權: $(reason "$out")"
card_grants '[]'

# env
for c in 'cat > app/.env.local <<EOF
K=v
EOF' 'echo K=v >> app/.env' 'cp /tmp/x app/prod.env'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "Bash 寫 env 檔要 env 授權（${c}）"
  reason "$out" | grep -qF 'action: env' || fail "deny 要帶 action: env（${c}）: $(reason "$out")"
done
out="$(gg 'cp /tmp/x app/.env.example')"; assert_eq "$out" "" ".env.example 不管"
card_grants '["env"]'
out="$(gg 'echo K=v >> app/.env')"; assert_eq "$(decision "$out")" allow "有 env 授權: $(reason "$out")"
card_grants '[]'
# 「這次」授權：同一個目標不因讀了兩種骨架被查兩次而用掉授權再擋下
printf '{"Acmecorp-AI/eval-core":{"grants":[],"once":["env"]}}' > "$PD/authz.json"
out="$(gg 'echo K=v >> app/.env')"; assert_eq "$(decision "$out")" allow "once env 授權寫一次 env 檔要放行: $(reason "$out")"
# 一次性授權只涵蓋一次寫入：同一條指令寫兩個不同的 env 檔，第二個照 main 擋下
printf '{"Acmecorp-AI/eval-core":{"grants":[],"once":["env"]}}' > "$PD/authz.json"
out="$(gg 'echo K=v >> app/.env && cp /tmp/x app/prod.env')"; assert_eq "$(decision "$out")" deny "once env 授權不涵蓋第二個 env 檔: $(reason "$out")"
printf '{"Acmecorp-AI/eval-core":{"grants":[],"once":["test-path"]}}' > "$PD/authz.json"
out="$(gg 'cp /tmp/a.test.ts src/newdir/a.test.ts')"; assert_eq "$(decision "$out")" allow "once test-path 授權寫一次測試檔要放行: $(reason "$out")"
card_grants '[]'

# 選項結束標記：第一個全字的 -- 之後全是參數（git mv 另認 --end-of-options），以 - 開頭的目標也要查
for c in 'cp /tmp/k -- -a.env' 'mv /tmp/k -- -b.env' 'echo K=v | tee -- -c.env' 'git mv k -- -d.env' 'git mv --end-of-options k -e.env' 'cp -- /tmp/k -f.env' 'cp /tmp/k -- -- -g.env' 'echo K=v | tee -a -- -h.env'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "-- 之後的寫檔目標要查（${c}）: $(cat "$FX/hook.err")"
  reason "$out" | grep -qF 'action: env' || fail "deny 要帶 action: env（${c}）: $(reason "$out")"
done
for c in 'cp -f -- /tmp/k app/.env.example' 'echo hi | tee -a -- out.log'; do
  out="$(gg "$c")"; assert_eq "$out" "" "標記之前的選項不是目標（${c}）: $(reason "$out")"
done

# 偵測的洞：重導向黏在字後、命令字前有前綴或括號、tab、整個被引號包住的目標
for c in 'echo K=v>app/.env' 'cat /tmp/k>app/.env' 'echo x>src/newdir/a.test.ts' '(cp a app/x.env)' 'FOO=1 cp a app/x.env' '/bin/cp a app/x.env' 'command cp a app/x.env' 'noglob cp a app/x.env' 'nocorrect cp a app/x.env' 'time -p cp a app/x.env' '- cp a app/x.env' "$(printf 'cp\ta app/x.env')" 'echo ok && echo K=v&>app/.env' 'git --git-dir x mv a src/newdir/a.test.ts'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "Bash 寫入偵測要認得（${c}）: $(cat "$FX/hook.err")"
done
out="$(gg 'echo K=v >> "$APP/.env"')"; assert_eq "$(decision "$out")" deny "整個被引號包住的 env 目標要擋"
reason "$out" | grep -qF '讀不到' || fail "deny 要說讀不到: $(reason "$out")"
out="$(gg 'echo hi > "$OUT"')"; assert_eq "$out" "" "原文沒提到 env 或測試檔就不管"

# >&檔名是寫檔、大小寫與 /dev 路徑
for c in 'echo x >&src/newdir/a.test.ts' 'cat k > app/.Env' 'echo x > src/newdir/a.TEST.ts' 'echo x > /dev/../tmp/app/.env' "echo x > $R/app/.env"; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "要擋（${c}）: $(cat "$FX/hook.err")"
done
for c in 'cmd >&2' 'cmd 2>&1' 'echo x > /dev/null' 'echo x 2> /dev/stderr'; do
  out="$(gg "$c")"; assert_eq "$out" "" "不該出聲（${c}）: $(reason "$out")"
done
# 已授權的寫檔只涵蓋寫它的那一段（有 env 授權）
card_grants '["env"]'
for c in 'echo K=v >> app/.env && ./evil.sh app/.env' 'echo K=v >> app/.env && node run.js app/.env' 'cp /tmp/x app/.env && chmod +x app/.env'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "已授權的寫檔不能涵蓋別的段（${c}）: $(reason "$out")"
done
for c in 'echo K=v >> app/.env' 'cp /tmp/x app/.env'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" allow "已授權的寫檔本身要放行（${c}）: $(reason "$out")"
done
card_grants '[]'

# 取不到字面目錄：deny 並說明
for c in 'cp x.txt "$DEST"/a.test.ts' 'cp x.txt src/*/a.test.ts' 'echo x > $(pwd)/a.test.ts' 'cp x.txt ../a.test.ts'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "讀不到目錄要 deny（${c}）"
  reason "$out" | grep -qF '讀不到' || fail "deny 要說讀不到（${c}）: $(reason "$out")"
done
# secrets／sops 目標是第三級，跟 Edit / Write 同一組樣式、不分大小寫
for c in "printf 'A=1' > config/secrets.yml" 'cp x.yml config/secrets.yml' 'echo x | tee deploy/app.sops.yaml' 'printf x > Config/SECRETS.yml' 'printf x > infra/sops/key.yaml'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "Bash 寫 secrets 檔（${c}）: $(cat "$FX/hook.err")"
  reason "$out" | grep -qF '改 CI / secrets' || fail "deny 要說是第三級改 CI / secrets（${c}）: $(reason "$out")"
done
out="$(gg 'printf x > notes/readme.md')"; assert_eq "$out" "" "不是 secrets 檔不擋: $(reason "$out")"

# secrets 樣式只比 repo 根之後的路徑（gate secrets-path-relative）：repo 放在含 secrets 字樣的目錄底下不算，
# Edit／Write 與 Bash 寫檔同一套；讀不到 repo 根時照舊比整條路徑
SR="$FX/team-secrets/app"; mkdir -p "$SR/src" "$SR/config"; git -C "$SR" init -q
NR="$FX/team-secrets/no-repo"; mkdir -p "$NR"
wr() { run_hook opsx-grant-gate.sh "$(j "$R" "$1" "{\"file_path\":\"$2\",\"content\":\"x\"}")"; }
for t in Write Edit; do
  out="$(wr "$t" "$SR/src/a.ts")"; assert_eq "$out" "" "${t}：repo 根之前的 secrets 字樣不算: $(reason "$out")"
  out="$(wr "$t" "$SR/src/new/b.ts")"; assert_eq "$out" "" "${t}：還不存在的目錄照樣算 repo 內路徑: $(reason "$out")"
  for f in "$SR/config/secrets.yml" "$SR/sops/key.yaml" "$SR/deploy/app.sops.yaml" "$NR/a.ts"; do
    out="$(wr "$t" "$f")"; assert_eq "$(decision "$out")" deny "${t} ${f} 要當第三級擋"
    reason "$out" | grep -qF '改 CI / secrets' || fail "${t} ${f} 要說是第三級改 CI / secrets: $(reason "$out")"
  done
done
out="$(gg "printf x > $SR/src/a.ts")"; assert_eq "$out" "" "Bash：repo 根之前的 secrets 字樣不算: $(reason "$out")"
for c in "printf x > $SR/config/secrets.yml" "printf x > $SR/sops/key.yaml" "printf x > $NR/a.ts" "printf x > $SR/../no-repo/a.ts"; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "Bash 寫 ${c} 要當第三級擋"
done
# repo 內的 secrets/ 是 submodule：它自己的 repo 根不算，照 session 的 repo 比，還是第三級
SUB="$(mk_repo keys-src)"
git -C "$R" -c protocol.file.allow=always submodule add -q "$SUB" secrets 2>"$FX/sub.err" || fail "submodule add: $(cat "$FX/sub.err")"
for t in Write Edit; do
  out="$(wr "$t" "$R/secrets/prod.yaml")"; assert_eq "$(decision "$out")" deny "${t}：submodule 的 secrets/ 要當第三級擋: $(reason "$out")"
done
out="$(gg 'printf x > secrets/prod.yaml')"; assert_eq "$(decision "$out")" deny "Bash：submodule 的 secrets/ 要當第三級擋: $(reason "$out")"
# repo 內的 secrets 是指向 conf/keys 的 symlink：照字面路徑比，不解開
mkdir -p "$SR/conf/keys"; ln -s conf/keys "$SR/secrets"
for t in Write Edit; do
  out="$(wr "$t" "$SR/secrets/a.yaml")"; assert_eq "$(decision "$out")" deny "${t}：symlink 的 secrets 要當第三級擋: $(reason "$out")"
done
out="$(gg "printf x > $SR/secrets/a.yaml")"; assert_eq "$(decision "$out")" deny "Bash：symlink 的 secrets 要當第三級擋: $(reason "$out")"
# 反過來：名字不含 secrets 的 symlink 指到 secrets/，照真實路徑比，一樣是第三級
# 驗收：openspec/changes/opsx-runtime-fixes/specs/grant-gate-hosts/spec.md「經 symlink 刪 secrets」「經 symlink 寫 secrets」「一般檔案」
ln -s secrets "$R/s"; ln -s secrets/prod.yaml "$R/p.yaml"; mkdir -p "$R/build"
for t in Write Edit; do
  for f in "$R/s/prod.yaml" "$R/s/new/x.yaml" "$R/p.yaml"; do
    out="$(wr "$t" "$f")"; assert_eq "$(decision "$out")" deny "${t}：經 symlink 寫 secrets（${f}）要當第三級擋: $(reason "$out")"
    reason "$out" | grep -qF '改 CI / secrets' || fail "${t} ${f} 要說是第三級改 CI / secrets: $(reason "$out")"
  done
done
out="$(gg 'printf x > s/prod.yaml')"; assert_eq "$(decision "$out")" deny "Bash：經 symlink 寫 secrets 要當第三級擋: $(reason "$out")"
export OPSX_CARD=eval-core
out="$(gg 'rm s/prod.yaml')"; assert_eq "$(decision "$out")" deny "經 symlink 刪 secrets 要擋: $(reason "$out")"
reason "$out" | grep -qF '改 CI / secrets' || fail "經 symlink 刪 secrets 要擋在第三級改 CI / secrets: $(reason "$out")"
out="$(gg 'rm build/out.txt')"; assert_eq "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // empty')" allow "一般檔案的 rm 照舊放行: $(reason "$out")"
unset OPSX_CARD

# 驗收：openspec/changes/guard-escape-fixes/specs/grant-gate-segments/spec.md
# 重導向不算參數、跳脫要還原；macOS 的 cp、mv、tee 在第一個檔名之後不認選項，以 - 開頭的字也是檔名
for c in 'cp /tmp/k app/.env 2>/dev/null' 'mv a app/b.env 2>/dev/null' 'git mv a app/b.env 2>/dev/null' 'cp /tmp/k -- app/.env > /dev/null' \
  'cp a app/b.env 1>&2' 'cp a app/b.env <in' 'cp a app/b.env 12>log' '2>/dev/null cp a app/b.env' '\cp a app/b.env' 'git 2>/dev/null mv a app/b.env' \
  'cp /etc/hosts -x.env' 'echo hi | tee a.txt -t.env' 'mv m.txt -m.env' 'cp /tmp/k -\- -x.env' \
  'echo K=v | tee -- -c.env --' 'cp /tmp/k -- -- -g.env' 'git mv --end-of-options -- a -f.env'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "寫檔目標後面有重導向或跳脫也要授權（${c}）: $(cat "$FX/hook.err")"
  reason "$out" | grep -qF 'action: env' || fail "deny 要帶 action: env（${c}）: $(reason "$out")"
done
for c in 'cp a b 2>/dev/null' 'git mv --end-of-options a b' 'cp a b -f' 'cp a\ b c' 'echo hi | tee out.log >/dev/null' \
  'cp src/*.txt out/' 'cat *.log > all.log'; do
  out="$(gg "$c")"; assert_eq "$out" "" "目的地不是受管的檔案，不該出聲（${c}）: $(reason "$out")$(cat "$FX/hook.err")"
done
# 目標不以 / 結尾時可能是既有目錄，env 檔會以原檔名寫進去，所以 /tmp/env.bak/.env 也算寫檔目標
out="$(gg 'cp app/.env /tmp/env.bak')"; assert_eq "$(decision "$out")" deny "env 檔複製到別的名字也要 env 授權: $(reason "$out")"
reason "$out" | grep -qF 'action: env' || fail "deny 要帶 action: env（cp app/.env /tmp/env.bak）: $(reason "$out")"
card_grants '["env"]'
out="$(gg 'cp /tmp/x app/.env 2>/dev/null')"; assert_eq "$(decision "$out")" allow "已授權的寫檔後面有重導向要放行: $(reason "$out")"
card_grants '[]'
# 檔名帶萬用字元：執行時才知道寫到哪個檔，env 授權也蓋不掉
for c in 'echo K=v > app/.en*' 'cp /tmp/k app/.en?' 'echo K=v > app/.[e]nv' 'echo x > out*.log'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "檔名帶萬用字元的寫檔要擋（${c}）"
  reason "$out" | grep -qF '字面檔名' || fail "deny 要請 agent 寫字面檔名（${c}）: $(reason "$out")"
  reason "$out" | grep -qF -- "${c##* }" || fail "deny 要寫出目標（${c}）: $(reason "$out")"
done
card_grants '["env"]'
out="$(gg 'echo K=v > app/.en*')"; assert_eq "$(decision "$out")" deny "env 授權蓋不掉萬用字元: $(reason "$out")"
card_grants '[]'
# 加引號或跳脫的萬用字元是字面檔名；直譯器的 heredoc 本體、(( )) 與 [[ ]] 裡的 > 不是寫檔
for c in "git mv 'pages/[id].tsx' 'pages/[slug].tsx'" 'cp /tmp/p.tsx "pages/[slug].tsx"' 'cp /tmp/p.tsx pages/\[slug\].tsx' \
  $'cat > \'pages/[slug].tsx\' <<\'EOF\'\nx\nEOF' $'python3 - <<\'EOF\'\ndef f(x) -> list[str]:\n    return x\nEOF' \
  $'node - <<\'EOF\'\nconsole.log([1].map(x => x*2))\nEOF' $'psql -c x <<\'EOF\'\nselect 1 where a > b*2\nEOF' \
  '(( n > 3*2 )) && echo y' 'if [[ $a > b* ]]; then echo y; fi' 'ls # > out*.log'; do
  out="$(gg "$c")"; assert_eq "$out" "" "沒有寫到萬用字元的檔，不該出聲（${c}）: $(reason "$out")$(cat "$FX/hook.err")"
done
# 看起來像算術或條件、其實會執行的寫檔照擋
for c in '(( 1 )) && echo x > app/.en*' 'echo [[ > app/.en* ]]' '[[ -f a ]] > app/.en*' $'bash <<\'EOF\'\necho K=v > app/.en*\nEOF' \
  "cp a 'x['*"; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "真的寫到萬用字元的檔要擋（${c}）"
done
# 驗收：openspec/changes/shell-stdin-expanded-git/specs/guard-env-add/spec.md
# Scenario: cp 讀不全的單一來源寫進目錄要授權
for c in 'cp "$ENV_SRC" dist' 'mv "$ENV_SRC" dist' 'cp "$(ls config/.env*)" dist' 'cp "my .env" dist'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "讀不全的單一來源、指令提到 env 要擋（${c}）: $(reason "$out")"
done
# 引號裡的命令替換不切斷外層指令：後面的目標照樣讀到
out="$(gg 'cp "$(echo a)" app/.env')"; assert_eq "$(decision "$out")" deny "引號裡的命令替換之後的 env 目標要擋: $(reason "$out")"
reason "$out" | grep -qF 'action: env' || fail "deny 要帶 action: env（cp \"\$(echo a)\" app/.env）: $(reason "$out")"
# bash -c 字串裡不成對的 )（case 樣式）不讓寫檔目標消失
out="$(gg "bash -c 'case x in x) cp s app/.env;; esac'")"; assert_eq "$(decision "$out")" deny "case 裡的 env 寫檔要擋: $(reason "$out")"
reason "$out" | grep -qF 'action: env' || fail "deny 要帶 action: env（bash -c case）: $(reason "$out")"
# Scenario: cp 讀不全的來源、指令沒提 env 時不因 env 擋下
for c in 'cp "$SRC" dist' 'mv "$f" out' 'cp "$LOG" out && npx vitest run src/a.test.ts' 'cp "$HOME/.local/state/opsx/dispatch.json" /tmp/d.json'; do
  out="$(gg "$c")"; assert_eq "$out" "" "讀不全的來源沒提 env 不該出聲（${c}）: $(reason "$out")"
done
# 驗收：state-file-protection specs/codex-gate-hook「專案裡同名的檔與只讀不擋」「寫進 state 目錄的授權狀態檔擋第三級」的 sed 列
out="$(gg "sed -i \"\" s/a/b/ README.md && cat $OPSX_STATE_DIR/grants.toml")"; [ "$(decision "$out")" != deny ] || fail "sed -i 後的 \"\" 是備份後綴，改的是 README 不擋: $(reason "$out")"
out="$(gg "sed -i '' s/a/b/ README.md && cat $OPSX_STATE_DIR/grants.toml")"; [ "$(decision "$out")" != deny ] || fail "sed -i 後的 '' 是備份後綴，改的是 README 不擋: $(reason "$out")"
for c in "sed -E -i s/a/b/ $OPSX_STATE_DIR/grants.toml" "sed -n -Ei s/a/b/ $OPSX_STATE_DIR/dispatch.json" "sed -i '' s/a/b/ $OPSX_STATE_DIR/grants.toml" \
  'sed -i "" s/a/b/ "$OPSX_STATE_DIR/grants.toml"'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "sed 改 state 目錄的授權狀態檔要擋（${c}）"
  reason "$out" | grep -qF '改 opsx 的授權狀態' || fail "要擋在改 opsx 的授權狀態（${c}）: $(reason "$out")"
done
# design D16（review R1.7）：腳本含空白或 $ 時骨架也是空字串，sed -i 後只剩一個參數時那個空字串是腳本，後面的檔照判
for c in 'sed -i "s/KEY=.*/KEY=$V/" .env' "sed -i 's/a b/c/' .env" 'sed -i "s/a/$V/" config/secrets/app.yml'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "sed -i 的腳本含空白或 \$ 時改的檔照判（${c}）: $(reason "$out")"
done
out="$(gg "sed -i '' 's/a/b/' README.md")"; [ "$(decision "$out")" != deny ] || fail "BSD 寫法 sed -i '' 腳本 檔 照舊不擋: $(reason "$out")"
# review R3.2：分不出空字串是後綴還是腳本時取聯集，GNU 兩檔寫法的第一個檔照判；有 --expression 時空字串是後綴、不是寫檔目標
for c in 'sed -i "s/a b/c/" .env README.md' 'sed -i "s/K=.*/K=$V/" .env a.txt'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "GNU 兩檔寫法的第一個檔照判（${c}）: $(reason "$out")"
done
assert_eq "$(printf '%s' 'sed -i "" --expression=s/a/b/ x.txt' | python3 -I "$OPSX_ROOT/bin/lib/cmdsegments.py" writes)" "x.txt" "有 --expression 時空字串是後綴"
# review R3.1：閘門的 sed 迴圈照 D16，空字串後只剩一個字時它可能是含 w 指令的腳本，照狀態檔目標判
out="$(gg "sed -i \"s/a/b/; w $OPSX_STATE_DIR/dispatch.json\" notes.txt")"; assert_eq "$(decision "$out")" deny "sed 腳本用 w 寫 dispatch.json 要擋: $(reason "$out")"
echo "grant-gate-bash-write ok"
