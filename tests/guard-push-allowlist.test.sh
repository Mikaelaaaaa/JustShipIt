#!/usr/bin/env bash
# security-guard：push 的參數只放行字面的 remote、refspec 與認得的旗標；會在內部推送的子命令擋下。
# 驗收：openspec/changes/guard-escape-fixes/specs/guard-push-allowlist/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
D="$(mk_repo allowlist)"; git init -q --bare "$FX/origin.git"; git -C "$D" remote add origin "$FX/origin.git"; git -C "$D" checkout -q -b feat
git -C "$D" config alias.pa 'push --atomic origin feat'
git -C "$D" config alias.ci '!git commit'
at() { run_hook security-guard.sh "$(j "$D" Bash "$(cmdj "$1")")"; }
expect_deny() { # <command> <text the reason must hold>
  local out; out="$(at "$1")"
  assert_eq "$(decision "$out")" deny "要擋（$1）: $(reason "$out")"
  reason "$out" | grep -qF -- "$2" || fail "理由要含 $2（$1）: $(reason "$out")"
}
expect_allow() { # <command>
  local out; out="$(at "$1")"
  assert_eq "$(decision "$out")" allow "要放行（$1）: $(reason "$out")"
}

# Scenario: 不是字面寫法的 push 參數擋下
for row in 'git push origin HEAD:refs/heads/{main,x}@@{main,x}' 'git push origin HEAD:ma{i,}n@@ma{i,}n' 'git push origin HEAD:$(printf feat)@@literal' \
  'git push origin "$BRANCH"@@literal' 'git push origin --tags@@--tags' "git push origin 'HEAD:ma[i]n'@@ma[i]n" 'git push origin HEAD:ma?n@@ma?n' \
  "git push origin '(xxx:refs/heads/*'@@literal" 'git "push" origin $B@@literal' 'git pu\sh origin $B@@literal' \
  "git push origin 'refs/heads/*:refs/heads/*'@@wildcard" "git push origin 'refs/tags/*:refs/heads/*'@@wildcard" \
  'git push origin @{-1}:x@@@{-1}' 'git push -- origin HEAD:{main,x}@@{main,x}' 'git pa@@--atomic'; do
  expect_deny "${row%%@@*}" "${row#*@@}"
done
# 選項的值沒加引號又會展開成好幾個字時，多出來的字是 remote 與 refspec
for c in 'git push -o $X origin feat' 'git push -o {x,origin,main}' 'git push --push-option=$X origin feat' 'git push --force-with-lease=$X origin feat' \
  'git push -o `cat f` origin feat' 'git push -uo $X origin feat' 'git push -o * origin feat' 'git push origin -o m*' 'git push --push-option=x? origin feat' \
  'git push --force-with-lease=[a-z]* origin feat' 'git push origin ~/x' 'git push origin @' 'git push origin feat:x^0' 'git push origin =x'; do
  expect_deny "$c" 'literal'
done

# Scenario: 字面寫法與認得的旗標照常放行
for c in 'git push' 'git push origin feat' 'git push -u origin feat' 'git push --set-upstream origin feat/x' 'git push origin HEAD:feat/x' \
  'git push --force-with-lease origin feat' 'git push -uv origin feat' 'git push -o "merge_request.title=A & B" origin feat' \
  'git push -u origin feat 2>&1' 'git push origin feat > "$TMPDIR/push.log"' 'git push --force-with-lease=feat:abc123 --force-if-includes origin feat' \
  'git push --follow-tags origin feat' 'git push --recurse-submodules=check origin feat' 'git push origin feat:+x' 'git push origin :feat' \
  "git push origin 'refs/tags/v1-*'" 'git push -- origin feat' 'git push --dry-run --porcelain origin feat' 'git ci -m x' \
  'git push -o "$TITLE" origin feat' 'git push -q origin feat' 'git push -n origin feat' 'git push --verbose --quiet origin feat' \
  'git push origin feat/issue#12' 'git push origin feat/pkg@2' 'git push origin feat/c++' 'git push origin feat/修正' \
  'git push origin HEAD~1:feat' 'git push origin HEAD^:feat'; do
  expect_allow "$c"
done

# Scenario: 內部推送的子命令擋下
for c in 'git subtree push --prefix=sub origin main' 'git send-pack ../repo.git main' 'git http-push http://example.invalid/r.git main' \
  "git -C $D subtree push --prefix=sub origin feat" '(git send-pack ../repo.git main)' 'git subtree -P sub push origin feat'; do
  expect_deny "$c" 'git push'
done
# Scenario: subtree 的其他子命令不擋
expect_allow 'git subtree split --prefix=sub'

# 強推旗標只認 -f、--force 與含 f 的短旗標組合；-o 黏著的值裡的 f 不算（security-guard 與授權閘門各判一次）
# 驗收：openspec/changes/opsx-runtime-fixes/specs/security-guard-gaps/spec.md「強推判斷」「不帶旗標」
for row in 'git push -ofoo origin feat/x|否' 'git push -o ci.skip origin feat/x|否' 'git push -f origin feat/x|是' 'git push --force origin feat/x|是' \
  'git push -fu origin feat/x|是' 'git push -uf origin feat/x|是' 'git push origin feat/x|否' 'git push -uofoo origin feat/x|否' 'git push -o fix origin feat/x|否'; do
  c="${row%|*}"
  if [ "${row#*|}" = 是 ]; then
    expect_deny "$c" 'Force push'
    out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "授權閘門要判成強推（${c}）: $(reason "$out")"
    reason "$out" | grep -qF 'force-push' || fail "授權閘門要說是 force-push（${c}）: $(reason "$out")"
  else
    expect_allow "$c"
    out="$(gg "$c")"; reason "$out" | grep -qF 'force-push' && fail "授權閘門不能判成強推（${c}）: $(reason "$out")"
  fi
done
echo "guard-push-allowlist ok"
