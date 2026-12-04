#!/usr/bin/env bash
# security guard 遇到 git 別名與一次性設定注入時的判斷。
# 驗收：openspec/changes/guard-commit-alias-unscanned/specs/guard-git-alias/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
at() { run_hook security-guard.sh "$(j "$1" Bash "$(cmdj "$2")")"; }
stage_key() { printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP > "$1/k.txt"; git -C "$1" add k.txt; }

FEAT="$(mk_repo feat-repo)"; git -C "$FEAT" checkout -q -b feat/x

# 一次性設定注入一律擋下，訊息請 agent 直接寫 git commit／git push
for c in 'git -c alias.ci=commit ci -m x' 'git -c alias.p=push p origin HEAD' 'git --config-env=alias.ci=V ci -m x' \
  'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x' 'git -c include.path=/tmp/x ci -m x' \
  'git -c Alias.ci=commit ci -m x' "git -c 'alias.ci=!git commit' ci -m x" 'git -c includeIf.onbranch:feat.path=/tmp/x ci -m x' \
  'git -C . -c alias.ci=commit ci -m x' 'git -c alias.st=status st' 'git --config-env alias.ci=V ci -m x' \
  'export GIT_CONFIG_GLOBAL=/tmp/g && git ci -m x' 'env GIT_CONFIG_PARAMETERS=x git ci -m x' 'echo hi && git -c alias.ci=commit ci -m x'; do
  out="$(at "$FEAT" "$c")"; assert_eq "$(decision "$out")" deny "設定注入要擋（${c}）"
  reason "$out" | grep -qF 'git commit' || fail "訊息要請 agent 改寫 git commit（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'git push' || fail "訊息要請 agent 改寫 git push（${c}）: $(reason "$out")"
done
# 沒有設定注入的 -c、引號裡提到的設定注入照常判斷
for c in 'git -c user.name=x commit -m y' 'git commit -m "git -c alias.ci=commit ci"' 'echo GIT_CONFIG_COUNT=1' 'git log --grep=alias.ci'; do
  out="$(at "$FEAT" "$c")"; assert_eq "$(decision "$out")" allow "沒有設定注入要放行（${c}）: $(reason "$out")"
done

# 指向 push／commit 的既有別名照 push 與 commit 檢查
mk_alias_repo() { # <name> <branch> <staged key? 1|0> <alias key=value>...
  local d; d="$(mk_repo "$1")"; git -C "$d" checkout -q -B "$2"
  [ "$3" = 1 ] && stage_key "$d"
  local kv; for kv in "${@:4}"; do git -C "$d" config "${kv%%=*}" "${kv#*=}"; done
  printf '%s' "$d"
}
check_row() { # <repo> <command> <expected reason fragment>
  local out; out="$(at "$1" "$2")"
  assert_eq "$(decision "$out")" deny "既有別名要照 push／commit 檢查（$2）: $(reason "$out")"
  reason "$out" | grep -qF -- "$3" || fail "理由要含 $3（$2）: $(reason "$out")"
}
check_row "$(mk_alias_repo a1 feat/x 1 alias.ci=commit)" 'git ci -m x' 'CREDENTIAL LEAK'
check_row "$(mk_alias_repo a2 main 0 alias.p2=push)" 'git p2 origin HEAD' 'Do not push directly'
check_row "$(mk_alias_repo a3 feat/x 0 alias.p2=push)" 'git p2 origin HEAD:main' 'Do not push directly'
check_row "$(mk_alias_repo a4 feat/x 0 alias.ci=commit)" 'git ci -m "x" --trailer "Co-Authored-By: Claude"' 'AI attribution'
check_row "$(mk_alias_repo a5 feat/x 1 'alias.ci=!git commit')" 'git ci -m x' 'CREDENTIAL LEAK'
check_row "$(mk_alias_repo a6 feat/x 1 'alias.ci=-c core.quotepath=off commit')" 'git ci -m x' 'CREDENTIAL LEAK'
check_row "$(mk_alias_repo a7 feat/x 1 alias.aa=bb alias.bb=commit)" 'git aa -m x' 'CREDENTIAL LEAK'
# 別名在 -C 指向的 repo，不在 cwd
A8="$(mk_alias_repo a8 feat/x 1 alias.ci=commit)"
check_row "$FEAT" "git -C $A8 ci -m x" 'CREDENTIAL LEAK'
check_row "$FEAT" "cd $A8 && git ci -m x" 'CREDENTIAL LEAK'
# 指向 push 的別名也擋強制推送
check_row "$(mk_alias_repo a9 feat/x 0 alias.p2=push)" 'git p2 -f origin feat/x' 'Force push is blocked'

# 指向其他命令的既有別名放行（staged 有金鑰也一樣）
OTHER="$(mk_alias_repo other feat/x 1 alias.st=status 'alias.lg=log --oneline' alias.commit=status alias.loop=loop)"
for c in 'git st' 'git lg' 'git diff --cached' 'git lfs status' 'git loop' 'git st && git lg main'; do
  out="$(at "$OTHER" "$c")"; assert_eq "$(decision "$out")" allow "指向其他命令的別名要放行（${c}）: $(reason "$out")"
done
# 指向 commit 的別名不當成 push：訊息裡的 main 不算 refspec
out="$(at "$(mk_alias_repo a10 feat/x 0 alias.ci=commit)" 'git ci -m "fix main"')"
assert_eq "$(decision "$out")" allow "commit 別名的訊息提到 main 要放行: $(reason "$out")"

# git 比對別名名不分大小寫（R1.1）
check_row "$(mk_alias_repo a11 feat/x 1 alias.ci=commit)" 'git CI -m x' 'CREDENTIAL LEAK'
check_row "$(mk_alias_repo a12 main 0 alias.p2=push)" 'git P2 origin HEAD' 'Do not push directly'

# 包裝命令後的別名當成 push 與 commit，算不出 repo 就擋；包裝以外的 git 字照舊（D9）
A13="$(mk_alias_repo a13 feat/x 1 alias.ci=commit)"
for c in 'env -u FOO git ci -m x' 'timeout 60 git ci -m x' 'sudo -u me git ci -m x' 'xargs git ci -m x'; do
  out="$(at "$A13" "$c")"; assert_eq "$(decision "$out")" deny "包裝命令後的別名要擋（${c}）: $(reason "$out")"
done
for c in 'grep git README.md' 'which git'; do
  out="$(at "$A13" "$c")"; assert_eq "$(decision "$out")" allow "git 不是命令要放行（${c}）: $(reason "$out")"
done

# 別名值裡的參數照推 main、強推、署名比對；! 別名只看值本身（D10、D11）
check_row "$(mk_alias_repo a14 feat/x 0 'alias.pf=push --force')" 'git pf origin feat/x' 'Force push is blocked'
check_row "$(mk_alias_repo a15 feat/x 0 'alias.pm=!git push origin HEAD:main')" 'git pm' 'Do not push directly'
check_row "$(mk_alias_repo a16 feat/x 0 'alias.ca=commit --author="Claude <a@b>"')" 'git ca -m x' 'AI attribution'
check_row "$(mk_alias_repo a17 feat/x 0 'alias.pf2=pf' 'alias.pf=push --force')" 'git pf2 origin feat/x' 'Force push is blocked'
out="$(at "$(mk_alias_repo a18 feat/x 0 'alias.sc=!git commit')" 'git sc -m "fix main"')"
assert_eq "$(decision "$out")" allow "shell commit 別名的訊息提到 main 要放行: $(reason "$out")"

# 整條指令有 git 要字界：gitcfg 不是 git（D12）
out="$(at "$FEAT" 'export GIT_CONFIG_GLOBAL=/tmp/gitcfg')"
assert_eq "$(decision "$out")" allow "沒跑 git 的 export 要放行: $(reason "$out")"

# 讀不出別名就擋下；內建子命令不讀別名
BROKEN="$(mk_repo broken)"; git -C "$BROKEN" checkout -q -b feat/x
printf '[alias\n\tci = commit\n' >> "$BROKEN/.git/config"
out="$(at "$BROKEN" 'git ci -m x')"; assert_eq "$(decision "$out")" deny "讀不出別名要擋"
reason "$out" | grep -qiF 'alias' || fail "訊息要寫明讀別名失敗: $(reason "$out")"
grep -qF 'cannot read git aliases' "$FX/hook.err" || fail "擋下的原因要是讀別名失敗: $(cat "$FX/hook.err")"
out="$(at "$BROKEN" 'git status')"
if reason "$out" | grep -qiF 'alias'; then fail "內建子命令不讀別名: $(reason "$out")"; fi
true
