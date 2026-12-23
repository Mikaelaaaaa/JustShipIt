#!/usr/bin/env bash
# security-guard：git 環境變數不追範圍、commit 前面有別的段就擋、絕對 --git-dir 在追不了的換目錄之後照常檢查。
# 驗收：openspec/changes/guard-git-env-export-forms/specs/guard-git-target-repo/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
RR="$FX/r"; mkdir -p "$RR"
MAINR="$(mk_repo r/main-repo)"; git -C "$MAINR" checkout -q -B main
FEATR="$(mk_repo r/feat-repo)"; git -C "$FEATR" checkout -q -b feat
# leaky：暫存區乾淨；untracked 的 a.txt 與已追蹤的 b.txt 在 work tree 都多了一行金鑰
LEAKY="$(mk_repo r/leaky)"; printf 'hello\n' > "$LEAKY/b.txt"; git -C "$LEAKY" add b.txt; git -C "$LEAKY" commit -q -m b
git -C "$LEAKY" checkout -q -b feat
printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP > "$LEAKY/a.txt"; printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP >> "$LEAKY/b.txt"
RUNS_TEXT_PHRASE='whose file or text can set git environment variables or GIT_CONFIG_* (run it as its own command)'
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

# Scenario: git 環境變數生效時擋下
for row in "GIT_DIR=$MAINR/.git git push origin HEAD|GIT_DIR" "env GIT_DIR=$MAINR/.git git push origin HEAD|GIT_DIR" \
  "export GIT_DIR=$MAINR/.git && git push origin HEAD|GIT_DIR" 'GIT_INDEX_FILE=/tmp/idx git commit -m x|GIT_INDEX_FILE' \
  "GIT_COMMON_DIR=$MAINR/.git git push origin HEAD|GIT_COMMON_DIR" "GIT_WORK_TREE=$MAINR git commit -m x|GIT_WORK_TREE" \
  "export GIT_DIR=$MAINR/.git; echo hi; git push origin HEAD|GIT_DIR" $'declare -x GIT_INDEX_FILE=/tmp/idx\ngit commit -m x|GIT_INDEX_FILE' \
  "FOO=1 GIT_DIR=$MAINR/.git git push origin HEAD|GIT_DIR" "GIT_DIR=$MAINR/.git true; git push origin feat|GIT_DIR"; do
  expect_deny "$FEATR" "${row%|*}" "${row##*|}"
done

# Scenario: git 環境變數在指令任何位置出現就擋下
for row in "readonly -x GIT_DIR=$MAINR/.git; git push origin HEAD|GIT_DIR" "local -x GIT_DIR=$MAINR/.git; git push origin HEAD|GIT_DIR" \
  "export GIT_DIR+=$MAINR/.git && git push origin HEAD|GIT_DIR" "set -a; GIT_DIR=$MAINR/.git; git push origin HEAD|GIT_DIR" \
  'set -o allexport && GIT_INDEX_FILE=/tmp/idx && git commit -m x|GIT_INDEX_FILE' \
  "GIT_DIR=$MAINR/.git bash -c \"git push origin HEAD\"|GIT_DIR" \
  'export "$V" && git push origin HEAD|讀不出變數名' "export \$(echo GIT_DIR=$MAINR/.git) && git push origin HEAD|讀不出變數名" \
  "set -ea; GIT_DIR=$MAINR/.git; git push origin HEAD|GIT_DIR" "git push origin feat; GIT_DIR=$MAINR/.git|GIT_DIR"; do
  expect_deny "$FEATR" "${row%|*}" "${row##*|}"
done

# Scenario: 沒碰 git 環境變數的指令照常檢查
for c in "git push origin feat && echo GIT_DIR=$MAINR/.git" 'GIT_AUTHOR_NAME=Mika git commit -m x' \
  'git push origin feat; export PATH="$HOME/bin:$PATH"' 'git push origin feat; set -e' 'git push origin feat && echo "GIT_DIR=x"'; do
  expect_allow "$FEATR" "$c"
done

# Scenario: commit 前面有別的段時擋下
for c in 'git add a.txt && git commit -m x' 'git add -u && git commit -m x' 'echo key >> b.txt && git commit -am x' \
  'git config core.worktree /w && git commit -am x' 'git status; git commit -m x' "cd $LEAKY && git add a.txt && git commit -m x"; do
  expect_deny "$LEAKY" "$c" 'run the earlier part as its own command'
done

# Scenario: commit 前面只有換目錄時照常檢查（leaky 的暫存區乾淨，只 commit 暫存區的不讀 work tree）
for c in 'git commit -m x' "cd $LEAKY && git commit -m x" 'git commit -m x && echo ok' "pushd $LEAKY && git commit -m x"; do
  expect_allow "$LEAKY" "$c"
done

# commit 自己的參數帶命令替換：本體在 commit 之前執行。只有 cat／echo／printf 且不寫檔時照常檢查
# 驗收：openspec/changes/guard-git-env-export-forms/gates.md commit-arg-substitution
for c in 'git commit -m "$(git add a.txt; echo x)"' 'git commit -m "$(echo k >> b.txt)"' 'git commit -m "$(/usr/bin/git add -A)"' \
  'git commit -m "$(cat $(git add -A))"' 'git commit -m "$(echo `git add -A`)"' 'git commit -m "$(tee b.txt)"'; do
  expect_deny "$LEAKY" "$c" 'run the earlier part as its own command'
done
for c in $'git commit -m "$(cat <<\'EOF\'\nfix: x\n\nbody\nEOF\n)"' "git commit -m \"\$(printf 'a\\nb')\"" 'git commit -m "$(/bin/cat msg.txt)"' \
  'git commit -m "$(echo x)"'; do
  expect_allow "$LEAKY" "$c"
done
# 只看 commit 段自己帶的本體（design D5）：後面段的命令替換在 commit 跑完才執行，不算；git 不在放行清單
for c in $'git commit -m "$(cat <<\'EOF\'\nfix: x\nEOF\n)" && echo $(date)' 'git commit -m x && x=$(git rev-parse HEAD)'; do
  expect_allow "$LEAKY" "$c"
done
for c in 'git commit -m "$(git log -1 --format=%s)"' 'echo $(git add -A) && git commit -m x'; do
  expect_deny "$LEAKY" "$c" 'run the earlier part as its own command'
done
# 放行清單只認命令字本身與 /bin、/usr/bin 底下的同名命令：別的路徑、改過的 PATH、env 等前綴都可能跑別的程式
for c in 'git commit -m "$(./cat)"' 'git commit -m "$(bin/cat)"' 'git commit -m "$(PATH=./bin:$PATH cat)"' \
  'git commit -m "$(/tmp/evil/printf x)"' 'git commit -m "$(env cat msg.txt)"' 'git commit -m "$(command cat msg.txt)"'; do
  expect_deny "$LEAKY" "$c" 'run the earlier part as its own command'
done
expect_allow "$LEAKY" 'git commit -m "$(/usr/bin/printf x)"'
# 每個本體分給它自己的段：同一段的第二個本體、前一段的無害替換都不能讓壞本體漏掉；分不準（字面 $S、算術）時看整條
for c in 'git commit -m "$(echo x)" -m "$(git add -A)"' 'git commit -m "$(echo x)" $SHELL "$(git add -A)"' \
  'git commit -m "$(echo x)" -m "$((1+$(git add -A)))"' 'echo $(echo a) && git commit -m "$(git add -A)"' \
  'git commit -m "$((1+$(echo x)+$(git add -A)))" && echo $((2))'; do
  expect_deny "$LEAKY" "$c" 'run the earlier part as its own command'
done
# commit 在迴圈條件裡會在迴圈本體之後再跑一次，背景執行的 commit 跟後面的段同時跑：都算前面有別的段
for c in 'until git commit -m x; do git add -A; done' 'while ! git commit -m x; do git add -A; done' 'git commit -m x & git add -A'; do
  expect_deny "$LEAKY" "$c" 'run the earlier part as its own command'
done
for c in 'if git commit -m x; then echo ok; fi' 'git commit -m x 2>&1' 'git commit -m x &>/dev/null'; do
  expect_allow "$LEAKY" "$c"
done

# Scenario: 絕對 --git-dir 在追不了的換目錄之後照常檢查
expect_deny "$FEATR" "(cd /tmp && true); git --git-dir=$FEATR/.git push origin feat" 'own command'
expect_deny "$FEATR" "(cd /tmp && true); git --git-dir=$MAINR/.git push origin HEAD" 'Do not push directly to main/master'
expect_deny "$FEATR" '(cd /tmp && true); git --git-dir=feat-repo/.git push origin feat' 'cannot work out which repo'
expect_allow "$FEATR" "cd sub && git --git-dir=$FEATR/.git commit -m x"
expect_deny "$FEATR" "cd sub && git --git-dir=$FEATR/.git commit -am x" 'cannot work out which repo'

# 驗收：openspec/changes/guard-env-spelling-gaps/specs/guard-git-target-repo/spec.md
# Scenario: command -p 與 allexport 拼法讓 git 環境變數生效時擋下
for row in "command -p export GIT_DIR=$MAINR/.git && git push origin HEAD|GIT_DIR" \
  "command -p declare -x GIT_DIR=$MAINR/.git && git push origin HEAD|GIT_DIR" \
  "command -p -- export GIT_DIR=$MAINR/.git && git push origin HEAD|GIT_DIR" \
  "command -pp export GIT_DIR=$MAINR/.git && git push origin HEAD|GIT_DIR" \
  "command -p export GIT_DIR=$MAINR/.git && git -C $FEATR push origin HEAD|GIT_DIR" \
  "shopt -so allexport; read GIT_DIR <<< $MAINR/.git; git push origin HEAD|set -a" \
  "setopt allexport; read GIT_DIR <<< $MAINR/.git; git push origin HEAD|set -a" \
  "set -o all_export; read GIT_DIR <<< $MAINR/.git; git push origin HEAD|set -a" \
  "setopt ALL_EXPORT; read GIT_DIR <<< $MAINR/.git; git push origin HEAD|set -a" \
  "shopt -so allexport; : \${GIT_DIR:=$MAINR/.git}; git push origin HEAD|set -a" \
  "shopt -o -s allexport; read GIT_DIR <<< $MAINR/.git; git push origin HEAD|set -a" \
  "shopt -os allexport; read GIT_DIR <<< $MAINR/.git; git push origin HEAD|set -a"; do
  expect_deny "$FEATR" "${row%|*}" "${row##*|}"
done
# Scenario: 相近但不設定 git 環境的寫法照常放行
for c in 'git push origin feat && command -v git' 'git push origin feat; set -e' 'git push origin feat; shopt -s nullglob' \
  'git push origin feat; setopt noallexport' 'git push origin feat; unsetopt allexport' 'git push origin feat; shopt -u allexport' \
  'git push origin feat; command -V git'; do
  expect_allow "$FEATR" "$c"
done
# Scenario: source、. 或 eval 跟 push 在同一條指令就擋下
for c in "source ./envfile && git -C $FEATR push origin HEAD" ". $FEATR/envfile; git -C $FEATR push origin HEAD" \
  "eval export GIT_DIR=$MAINR/.git && git -C $FEATR push origin HEAD" "source ./envfile; git --git-dir=$FEATR/.git push origin HEAD" \
  "if source ./envfile; then git -C $FEATR push origin HEAD; fi" "git -C $FEATR push origin HEAD; source ./envfile"; do
  expect_deny "$FEATR" "$c" "$RUNS_TEXT_PHRASE"
done
expect_deny "$LEAKY" 'source ./envfile; git commit -m x' "$RUNS_TEXT_PHRASE"
# Scenario: 沒有 source、. 或 eval 的 -C push 照常檢查
expect_allow "$FEATR" "git -C $FEATR push origin HEAD"

# 併入 export-forms-consider-tests：以 security-guard 實跑的缺口與管線競態
# commit 帶 pathspec（引號裡有 | 或 >）時照常掃 work tree，不是只驗骨架字串
for c in "git commit -m 'a|b' a.txt" "git commit -m x '>notes.txt'"; do
  expect_deny "$LEAKY" "$c" 'CREDENTIAL LEAK'
done
# 暫存區有金鑰時換目錄再用絕對 --git-dir commit 照擋
STAGED="$(mk_repo r/staged)"; git -C "$STAGED" checkout -q -b feat; mkdir -p "$STAGED/sub"
printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP > "$STAGED/k.txt"; git -C "$STAGED" add k.txt
expect_deny "$STAGED" "cd sub && git --git-dir=$STAGED/.git commit -m x" 'CREDENTIAL LEAK'
# builtin export 與命令替換本體裡的賦值
expect_deny "$FEATR" "builtin export GIT_DIR=$MAINR/.git && git push origin HEAD" 'GIT_DIR'
expect_deny "$FEATR" "echo \$(GIT_DIR=$MAINR/.git true) && git push origin HEAD" 'GIT_DIR'
# commit 在管線裡：另一段會寫 index 才擋，git commit … | tail 照常檢查
expect_deny "$LEAKY" 'git commit -m x | cat <(git add -A)' 'run the earlier part as its own command'
expect_deny "$LEAKY" 'git commit -m x | git add -A' 'run the earlier part as its own command'
for c in 'git commit -m x | tail' 'git commit -m x | cat' 'git commit -m x | tee log.txt | cat'; do
  expect_allow "$LEAKY" "$c"
done
# guard-env-more-spellings
# allexport 照開關方向判斷：列裡用 ${n}DIR 拼名字，指令裡沒有完整的 GIT_DIR 字樣，擋下來自 allexport 本身
READ_MAIN="n=GIT_; read \${n}DIR <<< $MAINR/.git; git push origin HEAD"
for c in "unsetopt noallexport; $READ_MAIN" "set +o noallexport; $READ_MAIN" "set -eo allexport; $READ_MAIN" \
  "setopt -a; $READ_MAIN" "setopt -m '*xport*'; $READ_MAIN" "unsetopt NO_ALL_EXPORT; $READ_MAIN"; do
  expect_deny "$FEATR" "$c" 'set -a'
done
for c in 'git push origin feat; set +o allexport' 'git push origin feat; set -euo pipefail'; do
  expect_allow "$FEATR" "$c"
done
# trap 跟 source、eval 一樣：文字在目前 shell 執行，骨架讀不到內容
expect_deny "$FEATR" "trap 'export GIT_DIR=$MAINR/.git' DEBUG; git push origin HEAD" 'trap'
expect_deny "$LEAKY" "trap 'git add -A' DEBUG; git commit -m x" 'trap'
expect_deny "$FEATR" 'trap "$T" EXIT; git push origin HEAD' "$RUNS_TEXT_PHRASE"
expect_allow "$FEATR" "trap 'echo done' EXIT; ls"
# 命令字前綴與讀不出的命令字
for c in "noglob export GIT_DIR=$MAINR/.git; git push origin HEAD" "nocorrect export GIT_DIR=$MAINR/.git; git push origin HEAD" \
  "time -p export GIT_DIR=$MAINR/.git; git push origin HEAD" "- export GIT_DIR=$MAINR/.git; git push origin HEAD" \
  "\$x GIT_DIR=$MAINR/.git; git push origin HEAD"; do
  expect_deny "$FEATR" "$c" 'GIT_DIR'
done
expect_deny "$FEATR" 'noglob git push origin main' 'Do not push directly to main/master'
for c in 'noglob git push origin feat' 'time -p git push origin feat' \
  'git push origin feat; command -v export "$V"' 'git push origin feat; command -V export "$V"'; do
  expect_allow "$FEATR" "$c"
done
# 讀不出的命令字會換目錄，之後的 push 目標本來就算不出；參數不是 git 環境變數時理由是這個，不是 git 環境變數
expect_deny "$FEATR" 'git push origin feat; $x FOO=1' 'cannot work out which repo'
# 看名字：沒被引號收掉、含 git 環境變數名的字，命令字不是 echo、printf 就擋
expect_deny "$FEATR" 'git log --grep GIT_DIR && git push origin feat' 'GIT_DIR'
expect_deny "$LEAKY" "read GIT_WORK_TREE <<< $MAINR; git commit -am x" 'GIT_WORK_TREE'
expect_deny "$LEAKY" ': ${GIT_INDEX_FILE:=/tmp/idx}; git commit -m x' 'GIT_INDEX_FILE'
expect_deny "$FEATR" 'n=GIT_COMMON_DIR; git push origin feat' 'GIT_COMMON_DIR'
expect_deny "$LEAKY" 'git log --grep=GIT_INDEX_FILE | tail && git commit -m x' 'GIT_INDEX_FILE'
for c in "git push origin feat && echo GIT_DIR=$MAINR/.git" 'git push origin feat && echo "GIT_DIR=x"' 'git push origin feat && printf GIT_DIR' \
  'git push origin feat && echo MY_GIT_DIRS=1' "git push origin feat && git log --grep 'GIT DIR x'"; do
  expect_allow "$FEATR" "$c"
done
# printf -v 把值寫進變數，不是只印字；-v 可以跟名字黏在一起
for c in "printf -v GIT_DIR %s $MAINR/.git; git push origin HEAD" "printf -vGIT_DIR %s $MAINR/.git; git push origin HEAD" \
  "printf \\-v GIT_DIR %s $MAINR/.git; git push origin HEAD"; do
  expect_deny "$FEATR" "$c" "GIT_DIR"
done
# commit 管線：段裡任何 git 字的子命令寫 index 才擋，管線以 & 結尾也擋
for c in 'git commit -m x | timeout 9 git add -A' 'git commit -m x | cat & git add -A' 'git commit -m x | git pull' \
  'git commit -m x | git rebase main' 'git commit -m x | git switch -' 'git commit -m x | git am p.patch' \
  'git commit -m x | git sparse-checkout set d' 'git commit -m x | git submodule update' 'git add -A | git commit -m x' \
  'git commit -m x |& git add -A' 'git status || git add -A && git commit -m x'; do
  expect_deny "$LEAKY" "$c" 'run the earlier part as its own command'
done
expect_allow "$LEAKY" 'git commit -m x | timeout 9 git log -1'
# 管線走到 && 或 || 就停：後面的段等 commit 跑完才執行
for c in 'git commit -m x | cat && git add -A' 'git commit -m x | cat || git add -A'; do
  expect_allow "$LEAKY" "$c"
done
# commit 收 work tree 時，管線後面只准讀取用的指令，也不准寫檔的重導向
# 驗收：openspec/changes/guard-push-args-leftovers/specs/guard-git-target-repo/spec.md
PIPER="$(mk_repo r/pipe)"; git -C "$PIPER" checkout -q -b feat; printf 'hello\n' > "$PIPER/a"; git -C "$PIPER" add a; git -C "$PIPER" commit -q -m a
for c in 'git commit -am x | cp a b' 'git commit -am x | tee b' 'git commit -a -m x | mv a b' 'git commit --all -m x | tee b' \
  'git commit -m x -- a | cp a b' 'git commit -am x | tail -3 > a' 'git commit -am x | cat | tee b' 'git commit -am x |& sed -i s/x/y/ a'; do
  expect_deny "$PIPER" "$c" 'run the earlier part as its own command'
done
for c in 'git commit -am x 2>&1 | tail -3' 'git commit -am x | cat' 'git commit -am x | grep -v hint' 'git commit -m x | cp a b' \
  'git commit -am x | tail -3 >/dev/null' 'git commit -am x | head -1 && cp a b'; do
  expect_allow "$PIPER" "$c"
done
# 帶路徑或前面有賦值的命令字、寫檔的 >&檔名 與 <>、commit 在群組裡而群組接管線，都不算只讀
for c in 'git commit -am x | ./cat' 'git commit -am x | LESSOPEN="|cp b a; cat %s" less a' 'git commit -am x | cat >&b' \
  'git commit -am x | cat >& b' 'git commit -am x | cat 1<>b' 'git commit -am x | cat &>b' 'git commit -am x | cat >>a' \
  'git commit -am x | cat >|a' '(git commit -am x) | cp a b' '{ git commit -am x; } | cp a b' '(git commit -am x; echo) | tee a' \
  'git commit -am x | (cp a b)' $'git commit -a -m x |\ncp a b' '(git commit -a -m x | cat) | tee f' \
  '{ git commit -a -m x | cat; } | tee f'; do
  expect_deny "$PIPER" "$c" 'run the earlier part as its own command'
done
for c in 'git commit -am x | cat >&2' 'git commit -am x | cat 2>/dev/null' 'git commit -am x | cat >/dev/stderr' \
  'git commit -am x | tail -3 2>&1' '(git commit -am x) | tail -3' \
  '(git commit -am x | tail -3) && cp a b' '(git commit -am x) && cp a b' '(git commit -a -m x | cat) | tail -3'; do
  expect_allow "$PIPER" "$c"
done

# 驗收：openspec/changes/guard-escape-fixes/specs/guard-git-target-repo/spec.md「會執行的字串裡的 push 照 push 判斷」
for c in "env -S 'git push origin main'" "env -vS 'git push origin main'" "env -i A=1 -S 'git push origin main'" \
  'env -S git\ push\ origin\ main' 'bash -c git\ push\ origin\ main'; do
  expect_deny "$MAINR" "$c" 'main/master'
done
for c in 'eval git\ push\ origin\ main' 'env -S"git push origin main"' "env -S'git push origin main'" "env --split-string='git push origin main'"; do
  expect_deny "$MAINR" "$c" 'git push'
done
expect_deny "$FEATR" "env -S 'GIT_DIR=$MAINR/.git git push origin HEAD'" 'GIT_DIR'
expect_deny "$FEATR" "env -S 'git push origin feat'" 'own command'
# env -S 與 eval 把字串後面的字接在同一條指令裡；-S 前面的賦值很長、或值裡有引號與命令替換時照樣認得
LONG="$(printf 'x%.0s' {1..120})"
for c in "env -S 'git' push origin main" "env -S 'git push' origin main" "env -S git\\ push origin main" "eval 'git' push origin main" "env -S 'git' commit -m x" \
  "env A=$LONG -S 'git push origin main'" "env -u B A=\$(date) -S 'git push origin main'" "/usr/bin/env -S 'git push origin main'"; do
  expect_deny "$FEATR" "$c" 'git '
done
# 同一份 spec「字串裡沒有 push 或不是命令字串時不擋」
for c in "env -S 'echo hi'" 'env FOO=1 git push origin feat' "env FOO='a b' git push origin feat" 'bash -c ls\ a\ b' \
  'env RIPGREP_CONFIG_PATH= rg -S "git push" hooks' "env A=1 git log -S 'git push origin main'" $'cat .env\ngit log -S "git push origin main"'; do
  expect_allow "$FEATR" "$c"
done

# 同一份 spec「背景執行的 push 或 commit 擋下」：放背景的部分跟其他段同時跑，檢查讀到的分支與暫存區可能已經變了
for c in 'git push origin HEAD & git checkout main' '{ git commit -m x; } & git add -A' '(git commit -m x) & git add -A' \
  '{ git push origin HEAD; } & git checkout main' '(git push origin HEAD) & git checkout main' 'git push origin HEAD | cat & git checkout main' \
  'if git commit -m x; then :; fi & git add -A' 'git push origin feat &' '((git commit -m x) & (git add -A))' 'git commit -m x && (( 1 )) & git add -A' \
  $'git commit -m x && bash <<\'EOF\'\nsleep 1 & git add -A\nEOF'; do
  expect_deny "$FEATR" "$c" 'background'
done
# 同一份 spec「沒有放背景的指令照常判斷」
for c in 'git push origin feat' 'git commit -m x && echo done' 'git push origin feat 2>&1' 'git push origin feat &> /dev/null' \
  'git push origin feat |& cat' 'git commit -m "a & b"' 'npm start & echo hi' 'git push origin feat 2>&1 | tail -1' 'git push origin feat # a & b' \
  'git commit -m x 3<&0' 'git commit -m x && echo $((5 & 3))' $'git commit -m x && python3 - <<\'EOF\'\nprint(a & b)\nEOF'; do
  expect_allow "$FEATR" "$c"
done

# HOME、XDG_CONFIG_HOME 換掉 git 讀的全域設定，推送與署名檢查照樣做
# 驗收：openspec/changes/opsx-runtime-fixes/specs/security-guard-gaps/spec.md「換 HOME 推 main」「換 HOME 推功能分支」
for row in 'HOME=/tmp/x git push origin main|main/master' 'XDG_CONFIG_HOME=/tmp/x git push origin main|main/master' \
  'env HOME=/tmp/x git push origin HEAD:main|main/master' 'HOME=/tmp/x git push -f origin feat|Force push' \
  'HOME=/tmp/x git commit -m x --author="Claude <a@b.c>"|AI attribution'; do
  expect_deny "$FEATR" "${row%|*}" "${row##*|}"
done
expect_deny "$MAINR" 'HOME=/tmp/x git push origin HEAD' 'main/master'
for c in 'HOME=/tmp/x git push origin feat/x' 'XDG_CONFIG_HOME=/tmp/x git push origin feat/x' 'HOME=/tmp/x git commit -m x'; do
  expect_allow "$FEATR" "$c"
done
echo "guard-git-env ok"
