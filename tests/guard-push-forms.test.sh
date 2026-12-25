#!/usr/bin/env bash
# security-guard：別名指向 subtree push、send-pack、http-push 時擋；push 帶 --receive-pack、--exec 時擋。
# 驗收：openspec/changes/guard-command-recognition/specs/guard-push-forms/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
FEAT="$(mk_repo f/feat)"
git init -q --bare "$FX/f/origin.git"; git -C "$FEAT" remote add origin "$FX/f/origin.git"; git -C "$FEAT" checkout -q -b feat
git -C "$FEAT" config alias.sp 'subtree push --prefix=sub origin main'
git -C "$FEAT" config alias.spk 'send-pack ../r.git main'
git -C "$FEAT" config alias.hp 'http-push http://example.invalid/r.git main'
git -C "$FEAT" config alias.sp2 'sp'
git -C "$FEAT" config alias.ssp '!git subtree push --prefix=sub origin feat'
git -C "$FEAT" config alias.ss 'subtree split --prefix=sub'
git -C "$FEAT" config alias.st 'status -s'
at() { run_hook security-guard.sh "$(j "$FEAT" Bash "$(cmdj "$1")")"; }
expect_deny() { # <command> <text the reason must hold>
  local out; out="$(at "$1")"
  assert_eq "$(decision "$out")" deny "要擋（$1）: $(reason "$out")"
  reason "$out" | grep -qF -- "$2" || fail "理由要含 $2（$1）: $(reason "$out")"
}
expect_allow() { # <command>
  local out; out="$(at "$1")"
  assert_eq "$(decision "$out")" allow "要放行（$1）: $(reason "$out")"
}

# Scenario: 推送子命令的別名
for c in 'git sp' 'git spk' 'git hp' 'git sp2' 'git ssp' 'git -C . sp'; do
  expect_deny "$c" 'subtree push, send-pack and http-push'
done

# Scenario: 別名指向 subtree 的其他子命令照常放行
for c in 'git ss' 'git st' 'git status'; do
  expect_allow "$c"
done

# Scenario: 指定遠端程式
for c in 'git push --receive-pack=x origin feat' 'git push --exec=x origin feat' 'git push --receive-pack x origin feat' \
  'git push --exec x origin feat' 'git push --rece=x origin feat' 'git push --ex x origin feat' 'git push origin feat --receive-pack=x'; do
  expect_deny "$c" 'runs on the remote'
done

# Scenario: 一般的 push 照常放行
for c in 'git push -u origin feat' 'git push origin feat' 'git push --repo=origin'; do
  expect_allow "$c"
done

# Scenario: 續行後的 # 不讓推 main 繞過檢查；續行後真的註解裡的 push 不被擋
# 驗收：openspec/changes/skeleton-continuation-hash/specs/skeleton-comment-start/spec.md
mkdir -p "$FEAT/x#y"
expect_deny $'git -C x\\\n#y push origin main' 'Do not push directly to main/master'
expect_allow $'git status \\\n# push origin main'

# Scenario: 算術或參數展開裡的 # 不讓推 main 繞過檢查；算術之後真的註解裡的 push 不被擋
# 驗收：openspec/changes/live-spec-skeleton-cpu-sync/subs/comment-start-contexts/specs/skeleton-comment-start/spec.md
for c in '(( #1 )); git push origin main' 'echo ${x:-a #b}; git push origin main'; do
  expect_deny "$c" 'git push origin main'
done
expect_allow '(( 1 )) #x; git push origin main'

# Scenario: 展開或反引號後的 # 不讓推 main 繞過檢查；子殼收尾後真的註解裡的 push 不被擋（每列 bash 實跑都會推）
# 驗收：openspec/changes/arith-close-hash-comment/specs/skeleton-comment-start/spec.md
for c in 'echo $((1))#x; git push origin main' 'echo $(echo 1)#; git push origin main' 'echo <(true)#x; git push origin main' \
  'echo >(cat)#x; git push origin main' 'echo `echo a #x`; git push origin main' $'echo `#\'`; git push origin main; echo \'x\'' \
  'echo `echo 1`#x; git push origin main' $'bash <<\\E\ncat <<\\F\na ` b\nF\nE\necho `echo a`#x; git push origin main'; do
  expect_deny "$c" 'git push origin main'
done
expect_allow '(echo a)#x; git push origin main'

# Scenario: bash 當成註解的引號或 <<B 不吞掉後面推 main 的指令（每列 bash 實跑都會推）
for c in $'echo ${x:-$(echo a #\'\n)}\ngit push origin main\necho \'x\'' $'echo $(( $(echo 1 #\'\n) ))\ngit push origin main\necho \'x\'' \
  'echo ${x:-$(echo }) #}; git push origin main' $'echo $${ #\'\ngit push origin main\necho \'x\'' \
  $'((true) #\'\n)\ngit push origin main\necho \'x\'' $'((echo a) #<<E\n)\ngit push origin main\nE' \
  $'echo ${x:-$((echo a) )} #<<B\ngit push origin main\nB' $'cat <<\'A\'\n${\nA\necho x # <<B\ngit push origin main\nB' \
  $'cat <<\'A\'\n((\nA\necho x # <<B\ngit push origin main\nB' 'echo `echo a >#b`; git push origin main' \
  'echo `cat <#b`; git push origin main' 'echo `echo a #b`; git push origin main' \
  'for((i=0; i< #1; i++)); do :; done; git push origin main' 'if(( #1 )); then :; fi; git push origin main' \
  $'cat <<"A"\n${\nA\necho x # } <<B\ngit push origin main\nB' $'cat <<"A"\n`\nA\necho x # ` <<B\ngit push origin main\nB' \
  $'cat <<"A"\n((\nA\necho x # )) <<B\ngit push origin main\nB' $'cat <<"A"\n$((\nA\necho x # )) <<B\ngit push origin main\nB' \
  $'echo ${x:-$(case a in a) : #\'\n;; esac)}\ngit push origin main\necho \'x\'' \
  $'((echo `: #))` ) #\'\n)\ngit push origin main\necho \'x\'' $'((echo $(: #)))\n) ) #\'\n)\ngit push origin main\necho \'x\'' \
  $'echo `: #\\`x`; : # ` <<B\ngit push origin main\nB' $'echo `true # \\` \'`\ngit push origin main\necho \'x\''; do
  expect_deny "$c" 'git push origin main'
done

echo "guard-push-forms ok"
