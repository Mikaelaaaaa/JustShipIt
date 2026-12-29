#!/usr/bin/env bash
# hooks.json 與 templates/settings*.json 直接執行的腳本在 git 裡都要是 100755，否則 Claude Code 執行時以 126 失敗、agent 收不到。
# 比對 git 記的 mode，不看磁碟上的 -x：沙盒裡只能用 git update-index --chmod=+x 改。
# 驗收：openspec/changes/test-record-long-files/specs/hook-scripts-executable/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

not_executable() { # <repo>：印出 hooks.json 或 settings 範本直接執行、git mode 不是 100755 的腳本，一行一支
  local f m
  grep -shoE '(CLAUDE_PLUGIN_ROOT|OPSX_ROOT)\}/hooks/[A-Za-z0-9._-]+' "$1/hooks/hooks.json" "$1"/templates/settings*.json | sed 's#.*/##' | sort -u | while read -r f; do
    m="$(git -C "$1" ls-files -s "hooks/$f" | cut -d' ' -f1)"
    [ "$m" = 100755 ] || echo "hooks/$f ${m:-沒有進 git}"
  done
}

# 驗收：hooks.json 引用的腳本都可執行（正例）
grep -qF 'hooks/test-run-record.sh' "$OPSX_ROOT/hooks/hooks.json" || fail "hooks.json 沒有引用 test-run-record.sh，檢查掃不到它"
grep -qF 'hooks/lead-skill-reload.sh' "$OPSX_ROOT/templates/settings.coordinator.json" || fail "settings.coordinator.json 沒有引用 lead-skill-reload.sh，檢查掃不到它"
assert_eq "$(not_executable "$OPSX_ROOT")" "" "hooks.json 引用但 git mode 不是 100755 的腳本"

# 驗收：漏了執行位元的腳本被擋下（反例）
R="$FX/repo"
mkdir -p "$R/hooks"
git -C "$R" init -q
printf '{ "hooks": { "Stop": [ { "hooks": [ { "type": "command", "command": "\\"${CLAUDE_PLUGIN_ROOT}/hooks/new-hook.sh\\"" } ] } ] } }\n' > "$R/hooks/hooks.json"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R/hooks/new-hook.sh"
chmod +x "$R/hooks/new-hook.sh"
git -C "$R" add hooks/hooks.json hooks/new-hook.sh
git -C "$R" update-index --chmod=-x hooks/new-hook.sh
[ -x "$R/hooks/new-hook.sh" ] || fail "fixture 的磁碟上應該有執行位元"
assert_eq "$(not_executable "$R")" "hooks/new-hook.sh 100644" "磁碟上有 -x、git 裡是 100644 的腳本"

# 驗收：漏了執行位元的腳本被擋下（反例），只在 settings 範本裡用 ${OPSX_ROOT} 引用的那一列
git -C "$R" update-index --chmod=+x hooks/new-hook.sh
mkdir -p "$R/templates"
printf '{ "hooks": { "Stop": [ { "hooks": [ { "type": "command", "command": "\\"${OPSX_ROOT}/hooks/new-lead-hook.sh\\"" } ] } ] } }\n' > "$R/templates/settings.coordinator.json"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R/hooks/new-lead-hook.sh"
git -C "$R" add templates/settings.coordinator.json hooks/new-lead-hook.sh
assert_eq "$(not_executable "$R")" "hooks/new-lead-hook.sh 100644" "settings 範本以 OPSX_ROOT 引用、git 裡是 100644 的腳本"

echo ok
