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
  'export GIT_CONFIG_GLOBAL=/tmp/g && git ci -m x' 'env GIT_CONFIG_PARAMETERS=x git ci -m x' 'echo hi && git -c alias.ci=commit ci -m x' \
  'GIT_CONFIG_COUNT=1; GIT_CONFIG_KEY_0=remote.origin.push; GIT_CONFIG_VALUE_0=HEAD:refs/heads/main; export GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0; git push origin' \
  'GIT_CONFIG_GLOBAL=/tmp/cfg; export GIT_CONFIG_GLOBAL; git push origin' 'GIT_CONFIG_COUNT=1; export FOO GIT_CONFIG_COUNT; git push origin' \
  'GIT_CONFIG_COUNT=1; declare -x GIT_CONFIG_COUNT; git push origin' 'GIT_CONFIG_COUNT=1; export GIT_CONFIG_COUNT&& git push origin' \
  'GIT_CONFIG_COUNT=1; command -p export GIT_CONFIG_COUNT; git push origin' \
  'export GIT_CONFIG_COUNT+=1; git push origin HEAD' 'GIT_CONFIG_COUNT+=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x' \
  'FOO=1 GIT_CONFIG_COUNT+=1 git push origin HEAD' 'declare -x GIT_CONFIG_KEY_0+=x; git push origin HEAD' \
  'time -p GIT_CONFIG_COUNT=1 git push origin' 'time -p env GIT_CONFIG_COUNT=1 git push origin' 'time -p -- GIT_CONFIG_COUNT=1 git push origin' \
  'noglob GIT_CONFIG_COUNT=1 git push origin' 'nocorrect GIT_CONFIG_COUNT=1 git push origin' '- GIT_CONFIG_COUNT=1 git push origin'; do
  out="$(at "$FEAT" "$c")"; assert_eq "$(decision "$out")" deny "設定注入要擋（${c}）"
  reason "$out" | grep -qF 'git commit' || fail "訊息要請 agent 改寫 git commit（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'git push' || fail "訊息要請 agent 改寫 git push（${c}）: $(reason "$out")"
done
# NAME+=值 前綴跟 NAME=值 一樣，後面的設定注入照擋
# 驗收：openspec/changes/guard-escape-fixes/specs/guard-git-alias/spec.md
for c in 'FOO+=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=push git p origin main' \
  'FOO=1 BAR+=2 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x' \
  'env FOO+=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=push git p origin main'; do
  out="$(at "$FEAT" "$c")"; assert_eq "$(decision "$out")" deny "+= 前綴後的設定注入要擋（${c}）"
done
for c in 'FOO+=1 git push origin feat' 'FOO+=1 GIT_CONFIG_COUNTER=1 git push origin feat'; do
  out="$(at "$FEAT" "$c")"; assert_eq "$(decision "$out")" allow "+= 前綴後沒有設定注入要放行（${c}）: $(reason "$out")"
done
# 包裝指令後的 GIT_CONFIG_* 也算注入
# 驗收：openspec/changes/guard-push-args-leftovers/specs/guard-git-alias/spec.md
for c in 'sudo GIT_CONFIG_COUNT=1 git push origin feat' 'nohup env GIT_CONFIG_COUNT=1 git push origin feat' \
  'exec env GIT_CONFIG_COUNT=1 git push origin feat' 'sudo -E GIT_CONFIG_COUNT=1 git push origin feat' \
  'nice env GIT_CONFIG_COUNT=1 git push origin feat' \
  'nohup GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x' \
  'exec sudo env GIT_CONFIG_COUNT=1 git push origin feat' \
  'nice -n 5 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=push git p origin main' \
  'sudo -u root GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=push git p origin main' \
  'X=1 nice env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x' \
  'nice time env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x' \
  'FOO=1 sudo GIT_CONFIG_COUNT=1 git push origin feat' \
  'timeout 9 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x'; do
  out="$(at "$FEAT" "$c")"; assert_eq "$(decision "$out")" deny "包裝指令後的設定注入要擋（${c}）"
  reason "$out" | grep -qF 'config injection' || fail "理由要是設定注入那一則（${c}）: $(reason "$out")"
done
for c in 'nohup git push origin feat' 'sudo FOO=1 git push origin feat' 'nohup env GIT_CONFIG_COUNTER=1 git push origin feat' \
  'echo sudo GIT_CONFIG_COUNT=1' 'echo GIT_CONFIG_COUNT=1 && git push origin feat' 'timeout 9 GIT_CONFIG_COUNTER=1 git push origin feat'; do
  out="$(at "$FEAT" "$c")"
  if reason "$out" | grep -qF 'config injection'; then fail "沒有設定注入不算注入（${c}）: $(reason "$out")"; fi
done
# 沒有設定注入的 -c、引號裡提到的設定注入照常判斷
for c in 'git -c user.name=x commit -m y' 'git commit -m "git -c alias.ci=commit ci"' 'echo GIT_CONFIG_COUNT=1' 'git log --grep=alias.ci' \
  'export GIT_CONFIG_COUNT' 'git push origin feat; export GIT_CONFIG_NOSYSTEM' 'git push origin feat; export GIT_CONFIG_COUNTER' \
  'git push origin feat; echo GIT_CONFIG_COUNT' 'git push origin feat; export GIT_CONFIG_COUNTER+=1' 'git push origin feat; export PATH+=:/x' \
  'time -p git push origin feat' 'time -p FOO=1 git push origin feat'; do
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

# git 不是段的命令字時，子命令字是別名才當 push 與 commit，算不出 repo 就擋；不是別名照舊放行（D13）
A13="$(mk_alias_repo a13 feat/x 1 alias.ci=commit alias.st=status 'alias.pf=push --force origin main')"
for c in 'env -u FOO git ci -m x' 'timeout 60 git ci -m x' 'sudo -u me git ci -m x' 'xargs git ci -m x' \
  'command timeout 5 git pf' 'exec nice git pf' 'caffeinate -i git pf'; do
  out="$(at "$A13" "$c")"; assert_eq "$(decision "$out")" deny "命令字後面的別名要擋（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'cannot work out which repo' || fail "理由要是算不出 repo（${c}）: $(reason "$out")"
done
for c in 'grep git README.md' 'which git' 'ls | xargs grep git README.md' 'timeout 60 git lfs pull' 'xargs git st'; do
  out="$(at "$A13" "$c")"; assert_eq "$(decision "$out")" allow "git 後面不是別名要放行（${c}）: $(reason "$out")"
done
# git 是命令字而目錄算不出時，非內建字照舊擋（D14）
out="$(at "$A13" 'cd "$R" && git lfs pull')"; assert_eq "$(decision "$out")" deny "目錄算不出要擋: $(reason "$out")"
reason "$out" | grep -qF 'cannot work out which repo' || fail "理由要是算不出 repo: $(reason "$out")"
# 別名值在子命令前帶 -C／--git-dir 時當目標算不出（D16）；一般 -c 照舊
check_row "$(mk_alias_repo a19 feat/x 0 'alias.cp=-C /tmp push')" 'git cp origin HEAD' 'cannot work out which repo'
check_row "$(mk_alias_repo a20 feat/x 0 "alias.gd=--git-dir=$A13/.git push")" 'git gd origin HEAD' 'cannot work out which repo'
out="$(at "$(mk_alias_repo a21 feat/x 0 'alias.ci=-c core.quotepath=off commit')" 'git ci -m "fix main"')"
assert_eq "$(decision "$out")" allow "-c 一般設定的 commit 別名不當 push: $(reason "$out")"

# shell 別名的值裡再呼叫別名、帶設定注入時照往下讀（R3.1）
check_row "$(mk_alias_repo a22 feat/x 0 'alias.a=!git b' 'alias.b=push --force origin main')" 'git a' 'Do not push directly'
check_row "$(mk_alias_repo a28 feat/x 0 'alias.a=!git b' 'alias.b=push --force')" 'git a' 'Force push is blocked'
check_row "$(mk_alias_repo a23 feat/x 0 'alias.c=!git ca -m x' 'alias.ca=commit --author="Claude <a@b>"')" 'git c' 'AI attribution'
check_row "$(mk_alias_repo a24 feat/x 0 'alias.z2=!git -c alias.z=push z origin HEAD')" 'git z2' 'config injection'
check_row "$(mk_alias_repo a25 feat/x 0 'alias.z3=-c alias.z=push z origin HEAD')" 'git z3' 'config injection'
out="$(at "$(mk_alias_repo a26 feat/x 0 'alias.lp=!git lp')" 'git lp')"
assert_eq "$(decision "$out")" allow "shell 別名繞回自己時讀到讀過的名字就停: $(reason "$out")"
# shell 別名的值先去引號再比對（D15）
check_row "$(mk_alias_repo a27 feat/x 0 "alias.fq=!sh -c 'git push origin feat -f'")" 'git fq' 'Force push is blocked'

# 別名值裡的參數照推 main、強推、署名比對；! 別名只看值本身（D10、D11）
check_row "$(mk_alias_repo a14 feat/x 0 'alias.pf=push --force')" 'git pf origin feat/x' 'Force push is blocked'
check_row "$(mk_alias_repo a15 feat/x 0 'alias.pm=!git push origin HEAD:main')" 'git pm' 'Do not push directly'
check_row "$(mk_alias_repo a16 feat/x 0 'alias.ca=commit --author="Claude <a@b>"')" 'git ca -m x' 'AI attribution'
check_row "$(mk_alias_repo a17 feat/x 0 'alias.pf2=pf' 'alias.pf=push --force')" 'git pf2 origin feat/x' 'Force push is blocked'
# 別名值裡的引號展開後保留，署名比對跟指令列同一套（D17）
check_row "$(mk_alias_repo a29 feat/x 0 'alias.ca=commit --trailer "Co-authored-by: Claude <x@y>"')" 'git ca -m x' 'AI attribution'
check_row "$(mk_alias_repo a30 feat/x 0 "alias.pq=push --force 'origin' 'HEAD:main'")" 'git pq' 'Do not push directly'
out="$(at "$(mk_alias_repo a18 feat/x 0 'alias.sc=!git commit')" 'git sc -m "fix main"')"
assert_eq "$(decision "$out")" allow "shell commit 別名的訊息提到 main 要放行: $(reason "$out")"

# 別名展開後的 commit 會從 work tree 收改動時，也掃未 stage 的改動；只 commit 暫存區的別名不看 work tree
mk_leaky() { # <name> <alias key=value>...
  local d; d="$(mk_repo "$1")"; printf 'hello\n' > "$d/a.txt"; git -C "$d" add a.txt; git -C "$d" commit -q -m a
  git -C "$d" checkout -q -b feat/l; printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP >> "$d/a.txt"
  local kv; for kv in "${@:2}"; do git -C "$d" config "${kv%%=*}" "${kv#*=}"; done
  printf '%s' "$d"
}
check_row "$(mk_leaky l1 alias.ci=commit)" 'git ci -a -m x' 'CREDENTIAL LEAK'
check_row "$(mk_leaky l2 'alias.ca=commit -a')" 'git ca -m x' 'CREDENTIAL LEAK'
check_row "$(mk_leaky l3 'alias.sc=!git commit -a')" 'git sc -m x' 'CREDENTIAL LEAK'
out="$(at "$(mk_leaky l4 alias.ci=commit)" 'git ci -m x')"
assert_eq "$(decision "$out")" allow "只 commit 暫存區的別名不看 work tree: $(reason "$out")"

# 整條指令有 git 要字界：gitcfg 不是 git（D12）
out="$(at "$FEAT" 'export GIT_CONFIG_GLOBAL=/tmp/gitcfg')"
assert_eq "$(decision "$out")" allow "沒跑 git 的 export 要放行: $(reason "$out")"

# 讀不出別名就擋下；內建子命令不讀別名
BROKEN="$(mk_repo broken)"; git -C "$BROKEN" checkout -q -b feat/x
printf '[alias\n\tci = commit\n' >> "$BROKEN/.git/config"
out="$(at "$BROKEN" 'git ci -m x')"; assert_eq "$(decision "$out")" deny "讀不出別名要擋"
reason "$out" | grep -qiF 'alias' || fail "訊息要寫明讀別名失敗: $(reason "$out")"
grep -qF 'cannot read git aliases' "$FX/hook.err" || fail "擋下的原因要是讀別名失敗: $(cat "$FX/hook.err")"
# 要讀別名的目錄在 hook 執行時還不存在：照擋，理由點名目錄並建議拆指令（D18）
out="$(at "$FEAT" 'git clone u newx && cd ./newx && git lfs pull')"; assert_eq "$(decision "$out")" deny "還不存在的目錄要擋: $(reason "$out")"
reason "$out" | grep -qF "$FEAT/newx" || fail "理由要點名目錄: $(reason "$out")"
reason "$out" | grep -qF 'does not exist' || fail "理由要說目錄不存在: $(reason "$out")"
reason "$out" | grep -qF 'own command' || fail "理由要建議拆指令: $(reason "$out")"
out="$(at "$BROKEN" 'git status')"
if reason "$out" | grep -qiF 'alias'; then fail "內建子命令不讀別名: $(reason "$out")"; fi

# 同一條指令前面用 git config 設的別名，套到後面的 git 指令上再檢查
# 驗收：openspec/changes/opsx-runtime-fixes/specs/security-guard-gaps/spec.md「先設別名再推 main」「先設不相干的別名」
for c in 'git config alias.x push && git x origin main' 'git config --global alias.x push; git x origin main' \
  'git config set alias.x push && git x origin main' 'git config alias.X push && git x origin main' \
  'git config alias.y push && git config alias.x y && git x origin main' 'git config alias.ci commit && git ci -m x' \
  'git config alias.x "push --force" && git x origin feat/x' "git config alias.x '!git push origin main' && git x"; do
  out="$(at "$FEAT" "$c")"; assert_eq "$(decision "$out")" deny "先設再用的別名要照 push／commit 檢查（${c}）: $(reason "$out")"
done
for c in 'git config alias.st status && git st' 'git config alias.st status && git config alias.s2 st && git s2' 'git config alias.x && git status'; do
  out="$(at "$FEAT" "$c")"; assert_eq "$(decision "$out")" allow "先設不相干的別名要放行（${c}）: $(reason "$out")"
done
# 設定檔裡已有同名別名、指令又設成別的值：看不出 git 跑的時候讀到哪一個，照擋
out="$(at "$(mk_alias_repo a31 main 0 alias.p2=push)" 'git p2 origin HEAD; git config alias.p2 status')"
assert_eq "$(decision "$out")" deny "同名別名被改成別的值時照擋: $(reason "$out")"
# 帶 = 的吃值全域選項照名字略過，讀到 push；-C、-c 不收 = 寫法
# 驗收：openspec/changes/guard-target-repo-gaps/subs/gate-command-reading/specs/gate-command-reading/spec.md
MAIN="$(mk_alias_repo v1 main 0)"
for c in 'git --git-dir=.git push origin HEAD' 'git --work-tree=. push origin HEAD' 'git --namespace=x push origin HEAD'; do
  out="$(at "$MAIN" "$c")"; assert_eq "$(decision "$out")" deny "帶 = 的吃值選項後面是 push（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'Do not push directly' || fail "要擋直推 main（${c}）: $(reason "$out")"
done
out="$(at "$MAIN" 'git -C=. push origin HEAD')"; assert_eq "$(decision "$out")" deny "-C= 不是合法寫法: $(reason "$out")"
reason "$out" | grep -qF 'global option before the subcommand' || fail "要說是手冊沒列的全域選項: $(reason "$out")"
true
