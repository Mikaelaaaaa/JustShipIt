#!/usr/bin/env bash
# security-guard 的 git add 逐個檔名判斷 env 檔；opsx-grant-gate 寫檔判斷 env 檔用同一份規則（hooks/_env-file.sh）。
# 驗收：openspec/changes/guard-command-recognition/specs/guard-env-add/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
FEAT="$(mk_repo e/feat)"; git -C "$FEAT" checkout -q -b feat
at() { run_hook security-guard.sh "$(j "$FEAT" Bash "$(cmdj "$1")")"; }

# Scenario: 加入 env 檔
for c in 'git add .env' 'git add ".env"' 'git add .env.production' 'git add app/prod.env' 'git add app/.env app/.env.example' \
  "git add '.env.local'" 'git add .env.sample' 'git add app/.ENV' 'git add -- a.txt .env.docker' 'git -C . add app/.env.bak'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" deny "要擋（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'Only .env.example' || fail "理由要說只有 .env.example 放行（${c}）: $(reason "$out")"
done

# Scenario: 不是 env 檔照常放行
for c in 'git add app/.env.example' 'git add src/environment.ts' 'git add docs/env.md' 'git add .envrc-notes/a.txt' 'git add -A' \
  'git add a.txt && cat .env'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" allow "要放行（${c}）: $(reason "$out")"
done

# Scenario: 寫 .env.production 要 env 授權（grant-gate 跟 security-guard 同一份規則）
for c in 'cp /tmp/x app/.env.production' 'cp /tmp/x app/.env.sample'; do
  out="$(gg "$c")"
  assert_eq "$(decision "$out")" deny "Bash 寫 env 檔要 env 授權（${c}）"
  reason "$out" | grep -qF 'action: env' || fail "deny 要帶 action: env（${c}）: $(reason "$out")"
done

# Scenario: 寫 .env.example 不需要 env 授權
out="$(gg 'cp /tmp/x app/.env.example')"; assert_eq "$out" "" ".env.example 不需要 env 授權"
out="$(gg 'cp /tmp/x app/environment.ts')"; assert_eq "$out" "" "environment.ts 不是 env 檔"

# 驗收：openspec/changes/env-file-path-gaps/specs/guard-env-add/spec.md
# Scenario: 讀不全但提到 env 的 git add 路徑擋下
for c in 'git add .env*' "git add ':(top).env'" 'git add "$PWD/.env"' 'git add $(echo .env)' 'git add "$ENV_FILE"' \
  'git add "my file.env"' 'git add app/*.ENV'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" deny "讀不全又提到 env 要擋（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'Only .env.example' || fail "理由要說只有 .env.example 放行（${c}）: $(reason "$out")"
done

# Scenario: 讀不全但沒提 env 的 git add 路徑放行
for c in 'git add src/*.ts' 'git add "$f"' 'git add "docs/my notes.md"'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" allow "沒提 env 要放行（${c}）: $(reason "$out")"
done

# Scenario: 讀不全但提到 env 的寫檔目標要 env 授權
# 沒加引號的變數與 $(…) 跟加了引號的同一條規則
for c in 'cp /tmp/x "$ENV_FILE"' 'cp /tmp/x "$DIR/.env"' 'cp /tmp/x $ENV_FILE' 'echo k > $ENV_FILE' 'echo k >> ${ENV_FILE}' \
  'cp /tmp/x $(echo .env)' 'cp /tmp/x .env$SUFFIX'; do
  out="$(gg "$c")"
  assert_eq "$(decision "$out")" deny "讀不全又提到 env 的寫檔目標要擋（${c}）: $(reason "$out")"
done

# Scenario: 讀不全但沒提 env 的寫檔目標不因 env 擋下
for c in 'cp /tmp/x "$OUT"' 'cp /tmp/x $OUT' 'echo k > $LOG' 'cp /tmp/x $(mktemp)'; do
  out="$(gg "$c")"; assert_eq "$out" "" "沒提 env 的讀不全目標不因 env 擋下（${c}）: $(reason "$out")"
done

# Scenario: 指令提到 venv、env 指令或 environments 目錄，讀不全的路徑照常放行（D7）
for c in '.venv/bin/pytest > "$TMPDIR/out.log"' 'env FOO=1 make > "$LOG"' 'echo k > $ENVIRONMENT_LOG'; do
  out="$(gg "$c")"; assert_eq "$out" "" "沒有 env 檔名或 env 變數名的讀不全目標要放行（${c}）: $(reason "$out")"
done
for c in 'git add src/environments/*.ts' 'git add "$f" && .venv/bin/pytest'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" allow "沒有 env 檔名或 env 變數名要放行（${c}）: $(reason "$out")"
done
# 收窄後 env 變數名與 env 檔名照樣擋
for c in 'git add "$MY_ENV"' 'git add ${ENV}/x' 'git add *.env'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" deny "env 變數名或 env 檔名要擋（${c}）: $(reason "$out")"
done

# Scenario: git add 的排除 pathspec 不是要加進去的檔
for c in "git add . ':(exclude).env'" "git add . ':!.env'" "git add . ':^.env'" 'git add . :!.env' "git add -A -- ':(top,exclude).env.local'" \
  "git add . ':(exclude).env' && echo \"added x\"" "git commit -m \"fix (x)\" && git add . ':(exclude).env'" \
  "git add . ':/!.env'" "git add . ':(exclude)a b'" "git add . \":(exclude).env\""; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" allow "排除 pathspec 要放行（${c}）: $(reason "$out")"
done
# 排除 pathspec 旁邊另有讀不全又提到 env 的路徑，照舊擋；attr 魔術裡的 exclude 是屬性名，不是排除；跳脫的引號不能讓 include 被當成排除
for c in "git add ':(top).env'" "git add ':(exclude)a.txt' \"\$ENV_FILE\"" "git add ':(attr:!exclude).env'" \
  "git add ':(top,attr:exclude).env'" "echo \\\":! ; git add \":(top).env\"" "git add ':!.env' \"\$ENV_FILE\"" \
  "git add \"\$ENV_FILE\" # git add ':(exclude)a b'" "echo git add ':(exclude)a b' && git add \"\$ENV_FILE\"" \
  $'cat <<EOF\ngit add \':(exclude)a b\'\nEOF\ngit add "$ENV_FILE"' "git add \"\$ENV_FILE\" ':!\$x'" "git add \"\$ENV_FILE\" ':!\`x\`'"; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" deny "不是排除的讀不全 env 路徑要擋（${c}）: $(reason "$out")"
done

# Scenario: 別名加入 env 檔（Background：alias.aa=add、alias.ae=add .env）
git -C "$FEAT" config alias.aa add
git -C "$FEAT" config alias.ae 'add .env'
for c in 'git aa .env' 'git aa app/.env.production' 'git ae'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" deny "別名加入 env 檔要擋（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'Only .env.example' || fail "理由要說只有 .env.example 放行（${c}）: $(reason "$out")"
done

# Scenario: 別名加入一般檔案放行
for c in 'git aa README.md' 'git aa app/.env.example'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" allow "別名加入一般檔案要放行（${c}）: $(reason "$out")"
done

# Scenario: 寫進目錄的 env 檔要授權或擋下
for row in 'cp config/.env.prod dist|action: env' 'mv .env.local dist|action: env' 'cp .env.prod backup.txt|action: env' \
  'cp config/.env* dist/|萬用字元' 'cp config/*.ENV dist/|萬用字元'; do
  c="${row%|*}"; want="${row##*|}"
  out="$(gg "$c")"
  assert_eq "$(decision "$out")" deny "寫進目錄的 env 檔要擋（${c}）: $(reason "$out")"
  reason "$out" | grep -qF -- "$want" || fail "理由要含 ${want}（${c}）: $(reason "$out")"
done

# Scenario: 寫進目錄的一般檔照常放行
for c in 'cp src/*.txt out/' 'cp README.md docs' 'cp .env.example dist'; do
  out="$(gg "$c")"
  assert_eq "$out" "" "寫進目錄的一般檔不因 env 或萬用字元擋下（${c}）: $(reason "$out")"
done

# 驗收：openspec/changes/shell-stdin-expanded-git/specs/guard-env-add/spec.md
# Scenario: 萬用字元配得到 env 樣本檔名就擋下
# .env.exampl? 配不到三個樣本檔名，但檔名寫出 .env.、配得到 .env.examplz 這種 env 檔，照既有的「讀不全且提到 env」擋
for c in 'git add .en?' 'git add .e[n]v' 'git add .*' 'git add *.env' 'git add *' 'git add src/*' 'git add config/prod.e?v' 'git add .EN?' \
  'git add .env.exampl?'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" deny "萬用字元配得到 env 檔名要擋（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'Only .env.example' || fail "理由要說只有 .env.example 放行（${c}）: $(reason "$out")"
done
out="$(at 'git add .en?')"
reason "$out" | grep -qF 'list each file by name' || fail "萬用字元的理由要請逐檔寫名字: $(reason "$out")"
# Scenario: 萬用字元配不到 env 樣本檔名放行
for c in 'git add src/*.ts' 'git add docs/*.md' 'git add test_?.py' 'git add .e[x]v'; do
  out="$(at "$c")"
  assert_eq "$(decision "$out")" allow "萬用字元配不到 env 檔名要放行（${c}）: $(reason "$out")"
done
# Scenario: 寫檔目標的萬用字元配得到 env 樣本檔名就擋下。沒加引號的萬用字元目標早被「檔名帶萬用字元」那條擋，
# 加引號的才走到 env_path_held，所以用加引號的寫法證明 grant-gate 讀的是同一份規則
for c in 'cp /tmp/x .en?' "cp /tmp/x '.en?'"; do
  out="$(gg "$c")"
  assert_eq "$(decision "$out")" deny "寫到配得到 env 的萬用字元要擋（${c}）: $(reason "$out")"
done
reason "$out" | grep -qF '萬用字元配得到 env' || fail "加引號的萬用字元理由要說配得到 env 檔名: $(reason "$out")"
# Scenario: 寫檔目標的萬用字元配不到 env 樣本檔名不因 env 擋下
out="$(gg 'cp /tmp/x out/*.txt')"
! reason "$out" | grep -qiE 'env' || fail "配不到 env 的萬用字元不該因 env 擋下: $(reason "$out")"
out="$(gg "cp /tmp/x 'out/*.txt'")"
assert_eq "$out" "" "加引號、配不到 env 的字面檔名不該出聲: $(reason "$out")"

# 兩支 hook 讀同一份規則：規則只寫在 hooks/_env-file.sh
grep -q '_env-file.sh' "$H/security-guard.sh" || fail "security-guard 要讀 hooks/_env-file.sh"
grep -q '_env-file.sh' "$H/opsx-grant-gate.sh" || fail "opsx-grant-gate 要讀 hooks/_env-file.sh"
! grep -nE '\*\.env\|\*\.env\.\*' "$H/opsx-grant-gate.sh" "$H/security-guard.sh" || fail "env 檔的樣式只能寫在 hooks/_env-file.sh"

echo "guard-env-add ok"
