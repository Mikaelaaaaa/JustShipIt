#!/usr/bin/env bash
# 授權閘門只在寫入 CI 檔時判第三級「改 CI」，讀取或只在參數裡提到 CI 路徑的指令不擋。
# 驗收：openspec/changes/untested-tests-cannot-pass/specs/grant-gate-ci-read/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"

# 讀 CI 檔放行（一般場景與邊界場景）
for c in 'cat .gitlab-ci.yml' 'grep -n ring3 .gitlab-ci.yml' "awk '/ring3/' .gitlab-ci.yml" 'ls .github/workflows' 'git log --oneline -- .gitlab-ci.yml' "grep -rn 'github/workflows' docs"; do
  out="$(gg "$c")"
  [ "$(decision "$out")" != deny ] || fail "讀 CI 檔不該被擋（${c}）: $(reason "$out")"
  ! reason "$out" | grep -qF '改 CI' || fail "讀 CI 檔不該判改 CI（${c}）: $(reason "$out")"
done

# 寫 CI 檔仍被擋
for c in 'echo x > .gitlab-ci.yml' 'echo x >> .github/workflows/ci.yml' "sed -i 's/a/b/' .gitlab-ci.yml" 'printf x | tee .gitlab-ci.yml'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "寫 CI 檔要擋（${c}）: $(cat "$FX/hook.err")"
  reason "$out" | grep -qF '改 CI' || fail "寫 CI 檔要判改 CI（${c}）: $(reason "$out")"
done

# 不在唯讀清單的命令碰 CI 檔：刪、暫存、還原、搬都算改 CI
for c in 'rm .gitlab-ci.yml' 'git add .gitlab-ci.yml' 'git checkout -- .github/workflows/ci.yml' 'find .github/workflows -delete' 'cp /tmp/x .gitlab-ci.yml'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "要判改 CI（${c}）: $(cat "$FX/hook.err")"
done
# 讀 CI 檔、寫到別處：放行
out="$(gg 'cp .gitlab-ci.yml /tmp/ci-copy.yml')"; [ "$(decision "$out")" != deny ] || fail "複製 CI 檔到別處不是改 CI: $(reason "$out")"
# CI 路徑藏在帶空白的引號裡：讀不出來，擋
out="$(gg 'cat ".github/workflows/my ci.yml"')"; assert_eq "$(decision "$out")" deny "引號裡讀不出來的 CI 路徑要擋: $(reason "$out")"
# 寫檔目標讀不出來、指令又提到 CI 檔：擋
out="$(gg 'echo x > "$D/.gitlab-ci.yml"')"; assert_eq "$(decision "$out")" deny "目標讀不出來的 CI 寫入要擋: $(reason "$out")"

# Edit／Write 寫 CI 檔仍被擋
out="$(run_hook opsx-grant-gate.sh "$(j "$R" Edit "$(printf '{"file_path":"%s/.gitlab-ci.yml","old_string":"a","new_string":"b"}' "$R")")")"
assert_eq "$(decision "$out")" deny "Edit 寫 CI 檔要擋: $(reason "$out")"

# sops 加密照舊是第三級
out="$(gg 'sops -e secrets.yaml')"; assert_eq "$(decision "$out")" deny "sops -e 要擋: $(reason "$out")"
reason "$out" | grep -qF '改 CI / secrets' || fail "sops -e 要判改 CI / secrets: $(reason "$out")"
echo "grant-gate-ci-read ok"
