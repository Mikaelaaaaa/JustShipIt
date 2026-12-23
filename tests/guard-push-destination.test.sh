#!/usr/bin/env bash
# security-guard：push 前面有別的段就擋、設定決定的目的地是 main 就擋、--all 與 --mirror 擋下。
# 驗收：openspec/changes/guard-push-target-before-run/specs/guard-push-destination/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
RR="$FX/p"; mkdir -p "$RR"
# 每一列用自己的 repo：停在 feat 分支，remote origin 與 mir 各指一個 bare repo；設定以逗號分隔的 key=value 寫進去（"none" 是沒有設定）
# 呼叫在 $(…) 裡跑，計數存檔才不會每次都從頭算
fresh_repo() { # <settings>
  local N; N=$(( $(cat "$RR/n" 2>/dev/null || echo 0) + 1 )); echo "$N" > "$RR/n"
  local d; d="$(mk_repo "p/r$N")"
  git init -q --bare "$FX/p/o$N.git"; git init -q --bare "$FX/p/m$N.git"
  git -C "$d" remote add origin "$FX/p/o$N.git"; git -C "$d" remote add mir "$FX/p/m$N.git"
  git -C "$d" checkout -q -b feat
  local pair kv
  if [[ "$1" != none ]]; then
    IFS=',' read -r -a pair <<< "$1"
    for kv in "${pair[@]}"; do git -C "$d" config "${kv%%=*}" "${kv#*=}"; done
  fi
  printf '%s' "$d"
}
at() { run_hook security-guard.sh "$(j "$1" Bash "$(cmdj "$2")")"; }
expect_deny() { # <cwd> <command> <text the reason must hold>
  local out; out="$(at "$1" "$2")"
  assert_eq "$(decision "$out")" deny "要擋（$2）: $(reason "$out")"
  reason "$out" | grep -qF -- "$3" || fail "理由要含 $3（$2）: $(reason "$out")"
}
expect_allow() { # <cwd> <command>
  local out; out="$(at "$1" "$2")"
  assert_eq "$(decision "$out")" allow "要放行（$2）: $(reason "$out")"
}

# Requirement: 前面有別的段的 push 擋下
for c in 'git switch main && git push origin HEAD' 'git checkout main && git push' \
  'git config remote.origin.push HEAD:refs/heads/main && git push origin' 'git branch -u origin/main && git push' \
  'git commit -m x && git push origin feat' 'git switch main; git push origin HEAD' 'echo "$(git push origin HEAD)"'; do
  expect_deny "$(fresh_repo none)" "$c" 'own command'
done
D="$(fresh_repo none)"
expect_allow "$D" "cd $D && git push -u origin feat"

# Requirement: 設定決定的 push 目的地是 main 就擋
for row in 'remote.origin.push=HEAD:refs/heads/main|git push origin' \
  'remote.origin.push=refs/heads/feat:refs/heads/main|git push origin feat' \
  'remote.origin.push=refs/heads/*:refs/heads/*|git push origin' \
  'remote.origin.mirror=true|git push origin' \
  'push.default=upstream,branch.feat.remote=origin,branch.feat.merge=refs/heads/main|git push' \
  'push.default=matching|git push origin' \
  'remote.origin.push=HEAD:refs/heads/master|git push' \
  'push.default=tracking,branch.feat.remote=origin,branch.feat.merge=refs/heads/master|git push origin' \
  'remote.pushDefault=mir,branch.feat.remote=origin,remote.mir.mirror=true|git push' \
  'branch.feat.pushRemote=mir,remote.pushDefault=origin,remote.mir.push=HEAD:refs/heads/main|git push' \
  'remote.origin.push=refs/*:refs/*|git push origin' \
  'remote.origin.push=*:*|git push origin' \
  'remote.origin.mirror=true|git push --repo=mir origin' \
  'remote.origin.mirror=true|git push origin --repo=mir' \
  'remote.origin.push=refs/heads/feat:refs/heads/main|git push --repo=mir origin feat' \
  'remote.mir.mirror=true|git push --repo=mir' \
  'remote.mir.mirror=true|git push --repo mir' \
  'push.default=matching|git push --repo=origin origin' \
  'remote.origin.mirror=true|git push -o x origin' \
  'remote.origin.mirror=true|git push --receive-pack x origin' \
  'alias.pm=push mir,remote.mir.mirror=true|git pm' \
  'alias.pp=push mir feat,remote.mir.push=refs/heads/feat:refs/heads/main|git pp' \
  'alias.sp=!git push,remote.mir.mirror=true|git sp mir' \
  'alias.sp=!git push|git sp --all origin' \
  'alias.sp=!git push|git sp --mirror origin' \
  'alias.p1=p2,alias.p2=push mir,remote.mir.mirror=true|git p1' \
  'alias.po=push -uo x mir,remote.mir.mirror=true|git po' \
  'remote.mir.mirror=true|git push -uo x mir' \
  'remote.mir.mirror=true|git push --rep=mir' \
  'remote.mir.mirror=true|git push --push-opt x mir' \
  'remote.mir.mirror=true|git push --push-option x mir' \
  'remote.mir.mirror=true|git push --exec x mir' \
  'remote.mir.mirror=true|git push -oo mir feat' \
  'remote.mir.mirror=true|git push -uoo mir feat' \
  'remote.mir.mirror=true|git push --recurse-submodules check mir feat' \
  'remote.mir.mirror=true|git push --recurse check mir feat' \
  'remote.-mo.mirror=true|git push -- -mo feat' \
  'remote.-mo.mirror=true|git push --end-of-options -mo feat' \
  'remote.--.mirror=true|git push --end-of-options -- feat' \
  'alias.pm=push -- -mo,remote.-mo.mirror=true|git pm feat' \
  'alias.sp=!git push --,remote.-mo.mirror=true|git sp -mo feat' \
  'remote.mir.mirror=true|git push -o -- -u mir feat' \
  'remote.mir.mirror=true|git push --repo=mir --' \
  'push.default=matching|git push -- origin' \
  'remote.origin.push=:|git push origin' \
  'remote.origin.push=+:|git push origin' \
  'remote.origin.push=HEAD:heads/main|git push origin' \
  'push.default=upstream,branch.feat.remote=origin,branch.feat.merge=main|git push' \
  'push.default=upstream,branch.feat.remote=origin,branch.feat.merge=heads/main|git push'; do
  expect_deny "$(fresh_repo "${row%|*}")" "${row##*|}" 'main/master'
done
# shell 別名的值不是單純的 git push 指令（函式、管線、串接）：讀不出 remote，直接擋
for row in 'alias.fn=!f() { git push mir; }; f,remote.mir.mirror=true|git fn' \
  'alias.pl=!git push mir | cat,remote.mir.mirror=true|git pl' \
  'alias.sp=!git push mir ; git status,remote.mir.mirror=true|git sp'; do
  expect_deny "$(fresh_repo "${row%|*}")" "${row##*|}" 'shell alias'
done
for row in 'none|git push -u origin feat' \
  'push.default=upstream,branch.feat.remote=origin,branch.feat.merge=refs/heads/feat|git push' \
  'remote.origin.push=refs/heads/feat:refs/heads/feat|git push origin' \
  'push.default=matching|git push origin feat' \
  'push.default=upstream,branch.feat.remote=origin,branch.feat.merge=refs/heads/main|git push origin feat' \
  'remote.mir.mirror=true|git push origin feat' \
  'remote.origin.push=refs/heads/feat:refs/heads/main-fix|git push origin' \
  'remote.mir.mirror=true|git push -o x origin feat' \
  'alias.pf=push origin feat,push.default=matching|git pf' \
  'alias.sp=!git push|git sp origin feat' \
  'remote.origin.push=refs/tags/*:refs/tags/*|git push origin feat' \
  'remote.mir.mirror=true|git push -uo x origin feat' \
  'remote.mir.mirror=true|git push -ox origin mir' \
  'remote.mir.mirror=true|git push --recurse-submodules=check origin mir' \
  'remote.-mo.mirror=true|git push -- origin -mo' \
  'push.default=matching|git push -- origin feat'; do
  expect_allow "$(fresh_repo "${row%|*}")" "${row##*|}"
done
# git config 讀失敗（不是 key 不存在）要 deny，帶 git 的 stderr，不能當成沒有設定
expect_deny "$(fresh_repo remote.origin.mirror=maybe)" 'git push origin' 'git said'

# Requirement: push 參數照 shell 交給 git 的字讀
for row in 'remote.mir.mirror=true|git push -\-repo mir' \
  'remote.mir.mirror=true|git push --repo\=mir' \
  'push.default=matching|git push origin 2>/dev/null' \
  'push.default=matching|git push origin >/dev/null 2>&1' \
  'remote.mir.mirror=true|git push \-\-repo mir' \
  'push.default=matching|git push origin > /dev/null' \
  'remote.mir.mirror=true|git push 2>/dev/null mir' \
  'push.default=matching|git push origin>/dev/null' \
  'remote.-.mirror=true|git push - feat'; do
  expect_deny "$(fresh_repo "${row%|*}")" "${row##*|}" 'main/master'
done
for row in 'none|git push origin feat 2>/dev/null' \
  'push.default=matching|git push origin feat >/dev/null 2>&1' \
  'push.default=matching|git push 2>/dev/null origin feat' \
  'none|git push 2>/dev/null' \
  'remote.feat.mirror=true|git push - feat'; do
  expect_allow "$(fresh_repo "${row%|*}")" "${row##*|}"
done
# 加了引號或反斜線的數字接重導向是參數，不是 fd；沒加的才是 fd
for row in "remote.2.mirror=true|git push '2'>/dev/null" 'remote.2.mirror=true|git push "2">/dev/null' \
  'remote.2.mirror=true|git push \2>/dev/null' "remote.2.mirror=true|git push ''2>/dev/null" \
  "remote.12.mirror=true|git push 1'2'>/dev/null" "push.default=matching|git push origin>/dev/null 2>&1"; do
  expect_deny "$(fresh_repo "${row%|*}")" "${row##*|}" 'main/master'
done
for row in 'remote.2.mirror=true|git push origin feat 2>/dev/null' "remote.2.mirror=true|git push 'origin' 'feat' 2>/dev/null" \
  "push.default=matching|git push origin '2'>/dev/null"; do
  expect_allow "$(fresh_repo "${row%|*}")" "${row##*|}"
done
# >|、<>、&> 也是重導向，後面的字照樣是參數；&> 前面的數字不是 fd。指令裡有 |，所以照第一個 | 切
for row in 'remote.mir.mirror=true|git push >|/dev/null mir' 'remote.mir.mirror=true|git push >| /dev/null mir' \
  'remote.mir.mirror=true|git push 2>|/dev/null mir' 'remote.mir.mirror=true|git push <> /dev/null mir' \
  'remote.mir.mirror=true|git push 0<>/dev/null mir' "remote.2.mirror=true|git push '2'&>/dev/null" \
  'remote.2.mirror=true|git push 2&>/dev/null' "remote.2.mirror=true|git push '2'</dev/null" \
  'push.default=matching|git push origin&>/dev/null' 'push.default=matching|git push origin >|/dev/null' \
  'push.default=matching|git push origin # push the branch' 'remote.mir.mirror=true|git push mir # feat'; do
  expect_deny "$(fresh_repo "${row%%|*}")" "${row#*|}" 'main/master'
done
for c in 'git push origin feat >|/dev/null' 'git push origin feat <>/dev/null' 'git push origin feat &>/dev/null' \
  'git push # push the branch'; do
  expect_allow "$(fresh_repo none)" "$c"
done
# 12>f 在 bash 是 fd、在 zsh 是參數，讀不準就擋；加了引號的 {x} 是 remote 名，不是 fd
expect_deny "$(fresh_repo remote.12.mirror=true)" 'git push 12>/dev/null' 'cannot read the remote'
expect_deny "$(fresh_repo none)" "git push '{x}'>/dev/null" 'cannot read the remote'
# 單引號裡的反斜線是字面字元：remote 名是 m\ir，不是 mir
D="$(fresh_repo none)"; git -C "$D" config 'remote.m\ir.mirror' true
for c in "git push 'm\\ir' feat" "git push 'm\\-ir' feat"; do
  expect_deny "$D" "$c" 'cannot read the remote'
done
for c in 'git push mi\ r feat' 'git push origin\>x feat'; do
  expect_deny "$(fresh_repo none)" "$c" 'cannot read the remote'
done

# Requirement: --all 與 --mirror 的 push 擋下
for c in 'git push --all origin' 'git push --mirror origin' 'git push origin --all' 'git push --branches origin' \
  'git push --al origin' 'git push --mir origin' 'git push --bran origin'; do
  expect_deny "$(fresh_repo none)" "$c" 'main/master'
done
expect_allow "$(fresh_repo none)" 'git push origin feat/all-tests'

# Requirement: 重導向之後的 push 參數照樣檢查
# 驗收：openspec/changes/guard-push-args-leftovers/specs/guard-push-destination/spec.md
D="$(fresh_repo none)"
for row in 'git push origin >|/dev/null main@@main/master' 'git push origin >|/dev/null +feat@@Force push' \
  'git push >|/dev/null origin main@@main/master' 'git push origin 2>|/dev/null main@@main/master' \
  'git push origin >| /dev/null main@@main/master' 'git push origin >|/dev/null HEAD:main@@main/master' \
  'git push origin >|/dev/null refs/heads/main@@main/master' 'git push origin >|/dev/null +HEAD:feat@@Force push' \
  'git push origin >|/dev/null master@@main/master' 'git push origin >|/dev/null feat:heads/main@@main/master' \
  'git push origin >|/dev/null :main@@main/master'; do
  expect_deny "$D" "${row%%@@*}" "${row#*@@}"
done
for c in 'git push origin feat >|/dev/null' 'git push origin >|/dev/null feat' 'git push origin >|/dev/null feat/main-fix' \
  'git push origin feat 2>|"$TMPDIR/push.log"'; do
  expect_allow "$D" "$c"
done

# Requirement: 帶子模組的 push 擋下（design D14）
# 驗收：openspec/changes/opsx-runtime-fixes/specs/security-guard-gaps/spec.md「子模組 push 寫法」「在子模組裡單獨 push」
SUBMODULE_HINT='git -C <submodule> push'
for row in 'none|git push --recurse-submodules=on-demand origin feat/x' 'none|git push --recurse-submodules=only origin feat/x' \
  'none|git -c push.recurseSubmodules=on-demand push origin feat/x' 'none|git -c push.recurseSubmodules=only push origin feat/x' \
  'none|git push --recurse-submodules on-demand origin feat' 'none|git push --recurse=only origin feat' \
  'none|git push --recurse-submodules=no --recurse-submodules=on-demand origin feat' \
  'push.recurseSubmodules=on-demand|git push origin feat' 'push.recurseSubmodules=only|git push origin feat' \
  'submodule.recurse=true|git push origin feat' 'push.recurseSubmodules=check|git push --recurse-submodules=only origin feat' \
  'alias.ps=push --recurse-submodules=on-demand|git ps origin feat' \
  'push.recurseSubmodules=no,submodule.recurse=true|git push origin feat' 'push.recurseSubmodules=check,submodule.recurse=true|git push origin feat' \
  'submodule.recurse=2|git push origin feat' 'submodule.recurse=On|git push origin feat'; do
  expect_deny "$(fresh_repo "${row%%|*}")" "${row#*|}" "$SUBMODULE_HINT"
done
for row in 'none|git push --recurse-submodules=no origin feat/x' 'none|git push --recurse-submodules=check origin feat/x' \
  'push.recurseSubmodules=on-demand|git push --recurse-submodules=no origin feat' \
  'push.recurseSubmodules=on-demand|git push --recurse-submodules=check origin feat' \
  'push.recurseSubmodules=check|git push origin feat' 'submodule.recurse=true,push.recurseSubmodules=no|git push origin feat' \
  'submodule.recurse=true,push.recurseSubmodules=check|git push origin feat' \
  'submodule.recurse=false|git push origin feat' 'submodule.recurse=0|git push origin feat' 'submodule.recurse=off|git push origin feat'; do
  expect_allow "$(fresh_repo "${row%%|*}")" "${row#*|}"
done
# 子模組 sub 停在 feat/x，在子模組裡單獨 push 照它自己的分支檢查
SUPER="$(fresh_repo none)"; SUBSRC="$(mk_repo p/subsrc)"
git -C "$SUPER" -c protocol.file.allow=always submodule add -q "$SUBSRC" sub 2>/dev/null
git -C "$SUPER/sub" checkout -q -b feat/x
expect_allow "$SUPER" 'git -C sub push origin feat/x'
git -C "$SUPER/sub" checkout -q -B main
expect_deny "$SUPER" 'git -C sub push origin HEAD' 'main/master'
echo "guard-push-destination ok"
