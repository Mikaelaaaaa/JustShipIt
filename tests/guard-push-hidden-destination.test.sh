#!/usr/bin/env bash
# security-guard：目的地要等 git 執行時才算得出來的 push（-c、$ 與反引號、萬用字元目的地、heads/main 簡寫）在執行前擋下。
# 驗收：openspec/changes/guard-push-inline-config/specs/guard-push-hidden-destination/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
RR="$FX/h"; mkdir -p "$RR"
# 每一列用自己的 repo：停在 feat 分支，remote origin 指一個 bare repo。呼叫在 $(…) 裡跑，計數存檔才不會每次都從頭算
fresh_repo() {
  local N; N=$(( $(cat "$RR/n" 2>/dev/null || echo 0) + 1 )); echo "$N" > "$RR/n"
  local d; d="$(mk_repo "h/r$N")"
  git init -q --bare "$FX/h/o$N.git"
  git -C "$d" remote add origin "$FX/h/o$N.git"
  git -C "$d" checkout -q -b feat
  printf '%s' "$d"
}
at() { run_hook security-guard.sh "$(j "$1" Bash "$(cmdj "$2")")"; }
expect_deny() { # <command> <text the reason must hold>
  local out; out="$(at "$(fresh_repo)" "$1")"
  assert_eq "$(decision "$out")" deny "要擋（$1）: $(reason "$out")"
  reason "$out" | grep -qF -- "$2" || fail "理由要含 $2（$1）: $(reason "$out")"
}
expect_allow() { # <command>
  local out; out="$(at "$(fresh_repo)" "$1")"
  assert_eq "$(decision "$out")" allow "要放行（$1）: $(reason "$out")"
}

# Requirement: 帶一次性設定的 push 擋下
for c in 'git -c remote.origin.push=refs/heads/feat:refs/heads/main push origin' \
  'git -c remote.origin.mirror=true push origin' 'git -c push.default=matching push origin' \
  'git -c http.extraHeader=x push origin feat' 'git -C . -c branch.feat.merge=refs/heads/main push' \
  'git --config-env=push.default=X push origin'; do
  expect_deny "$c" 'config'
done
for c in 'git push -u origin feat' 'git -C . push origin feat' 'git push -o ci.skip origin feat'; do
  expect_allow "$c"
done

# Requirement: 參數有命令替換或變數的 push 擋下
for c in 'git push origin HEAD:ma$(printf in)' 'git push origin "$(echo HEAD:main)"' 'git push origin "$BRANCH"' \
  'git push origin HEAD:`echo main`' 'git push origin ${B}' \
  'git push origin @{-1}' 'git push origin HEAD:@{-1}' 'git push origin @{-1}:refs/heads/x'; do
  expect_deny "$c" 'literal'
done
for c in 'git push origin feat' 'git push origin feat 2>&1 | tail -1' 'git push origin feat && echo $HOME'; do
  expect_allow "$c"
done

# 反斜線續行：bash 把後面幾行接成同一條 push，那幾行的替換也要擋
for c in $'git push origin \\\n  "$BRANCH"' $'git push \\\n  origin \\\n  HEAD:`echo main`' $'git push origin \\\n  @{-1}' \
  $'git \\\n  push origin "$BRANCH"' $'git push origin HEAD:ma\\\n$X'; do
  expect_deny "$c" 'literal'
done
for c in $'git push \\\n  -u origin \\\n  feat' $'git push origin \\\n  feat && echo $HOME' $'git push origin feat\necho $HOME'; do
  expect_allow "$c"
done

# Requirement: 只寫一個冒號的 refspec 擋下
for c in 'git push origin :' "git push origin ':'" 'git push origin \:' 'git push origin feat :' 'git push -- origin :' \
  $'git push origin \\\n  :'; do
  expect_deny "$c" 'main/master'
done
for c in 'git push origin :feat' 'git push origin feat:feat' 'git push -o : origin feat'; do
  expect_allow "$c"
done

# Requirement: 命令列上目的地含萬用字元的 push 擋下
for c in "git push origin 'refs/heads/*:refs/heads/*'" "git push origin 'refs/*:refs/*'" "git push origin '*:*'" \
  "git push origin 'refs/heads/*'" "git push origin 'refs/heads/feat-*:refs/heads/feat-*'" \
  "git push origin '+refs/heads/*:refs/heads/*'" "git push origin feat 'refs/heads/*'" \
  "git push origin 'refs/tags/*:refs/heads/*'"; do
  expect_deny "$c" 'wildcard'
done
for c in "git push origin 'refs/tags/*:refs/tags/*'" 'git push origin feat' "git push origin 'refs/tags/v1-*'"; do
  expect_allow "$c"
done
# 行尾註解不是參數；'#x' 加了引號是參數，後面的字照查
for c in 'git push origin feat # $later' 'git push origin feat # see foo*' 'git push origin feat # note : done' 'git push origin feat # why\ not' \
  $'git push origin feat # it\'s foo*\ngit status'; do
  expect_allow "$c"
done
expect_deny "git push origin '#x' :" 'matching refspec'
expect_deny 'git push origin \#x :' 'matching refspec'
expect_deny 'git push origin +:' 'matching refspec'
# 帶值選項的值不是 refspec（D10）
for c in 'git push origin feat -o merge_request.title=*WIP*' "git push -o 'x*y' origin feat" \
  "git push --push-option 'a*' origin feat" "git push -uo 'x*' origin feat"; do
  expect_allow "$c"
done
# 選項的值跳過之後，後面的萬用字元 refspec 照擋
expect_deny "git push -o x origin 'refs/heads/*'" 'wildcard'
# 經 git 別名推：別名展開是 shell 引號寫法，refspec 要去引號後再判斷
D="$(fresh_repo)"; git -C "$D" config alias.pt 'push origin refs/tags/*'
out="$(at "$D" 'git pt')"; assert_eq "$(decision "$out")" allow "別名推 tag 萬用字元要放行: $(reason "$out")"
D="$(fresh_repo)"; git -C "$D" config alias.ph 'push origin refs/heads/*'
out="$(at "$D" 'git ph')"; assert_eq "$(decision "$out")" deny "別名推分支萬用字元要擋"
reason "$out" | grep -qF wildcard || fail "別名推分支萬用字元的理由要含 wildcard: $(reason "$out")"
# shell 別名的值也照 shell 去引號
D="$(fresh_repo)"; git -C "$D" config alias.st "!git push origin 'refs/tags/*'"
out="$(at "$D" 'git st')"; assert_eq "$(decision "$out")" allow "shell 別名推 tag 萬用字元要放行: $(reason "$out")"
for v in "!git push origin ':'" '!git push origin ":"' '!git push origin :'; do
  D="$(fresh_repo)"; git -C "$D" config alias.sp "$v"
  out="$(at "$D" 'git sp')"; assert_eq "$(decision "$out")" deny "shell 別名推冒號要擋（${v}）"
  reason "$out" | grep -qF 'matching refspec' || fail "shell 別名推冒號的理由（${v}）: $(reason "$out")"
done

# Requirement: 簡寫的目的地 heads/main 算推 main
for c in 'git push origin HEAD:heads/main' 'git push origin feat:heads/master' "git push origin 'HEAD:heads/main'"; do
  expect_deny "$c" 'main/master'
done
for c in 'git push origin feat:heads/main-fix' 'git push origin feat:fix/heads/mainline'; do
  expect_allow "$c"
done

# 兩支 hook 的 push_main 註解不再說「同一條」，寫明擋直推 main 以 security-guard 為準
for f in security-guard.sh opsx-grant-gate.sh; do
  grep -B3 'push_main=' "$H/$f" | grep -q '同一條' && fail "$f 的 push_main 註解還寫著同一條"
  grep -B3 'push_main=' "$H/$f" | grep -q '以 security-guard 為準' || fail "$f 的 push_main 註解要寫明以 security-guard 為準"
done
echo "guard-push-hidden-destination ok"
