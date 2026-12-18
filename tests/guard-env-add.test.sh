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

# 兩支 hook 讀同一份規則：規則只寫在 hooks/_env-file.sh
grep -q '_env-file.sh' "$H/security-guard.sh" || fail "security-guard 要讀 hooks/_env-file.sh"
grep -q '_env-file.sh' "$H/opsx-grant-gate.sh" || fail "opsx-grant-gate 要讀 hooks/_env-file.sh"
! grep -nE '\*\.env\|\*\.env\.\*' "$H/opsx-grant-gate.sh" "$H/security-guard.sh" || fail "env 檔的樣式只能寫在 hooks/_env-file.sh"

echo "guard-env-add ok"
