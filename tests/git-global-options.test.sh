#!/usr/bin/env bash
# git 與子命令之間夾全域選項時，security guard 與授權閘門的判斷。
# 驗收：openspec/changes/agent-20261112-1103/specs/git-global-options/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
sd() { run_hook security-guard.sh "$(j "$R" Bash "$(cmdj "$1")")"; }

# guard 認得夾全域選項的 push / add / commit
for c in 'git -C /tmp/r push origin main' 'git -c a=b push --force origin feat' 'git --no-pager push -f origin feat' 'git -C /tmp/r add .env' 'git -C /tmp/r commit -m x -m "Co-Authored-By: Claude <a@b.c>"' 'git --git-dir=/tmp/r/.git push origin HEAD:main' 'git -C /tmp/r -c a=b push origin main'; do
  out="$(sd "$c")"; assert_eq "$(decision "$out")" deny "guard 要擋（${c}）"
done
# 引號、反斜線、引號內的 & 都照 shell 解析完的樣子認
for c in "git -C '/tmp/a b' push -f origin feat" 'git -C "/tmp/a b" push origin main' 'git push -o "merge_request.title=A & B" --force origin feat' '"git" push --force origin feat' 'g\it push -f origin feat' 'git push origin feat 2>&1 --force' 'git push 2>&1 --force origin feat' 'git push origin feat >/dev/null 2>&1 -f' 'bash -c "git push -f origin feat"'; do
  out="$(sd "$c")"; assert_eq "$(decision "$out")" deny "guard 要擋（${c}）"
done
CWT="$(mk_repo claude-wt)"; git -C "$CWT" checkout -q -b feat/x
for c in "git -C $CWT push origin feat/x" "git -C $CWT commit -m \"fix: clean\"" 'git -C /tmp/r log --oneline' 'echo "git -C x push origin main"' 'git push gitlab feat/x-main' 'git push origin feat && rm -f x' 'git commit -m "git push -f origin main"'; do
  out="$(sd "$c")"; assert_eq "$(decision "$out")" allow "guard 要放行（${c}）: $(reason "$out")"
done

# push 帶設定注入是第三級
for c in "git -c remote.origin.receivepack='sh -c evil' push origin feat" "git -c credential.helper='!evil' push origin feat" 'git -c core.hooksPath=/tmp/h push origin feat' 'git --exec-path=/tmp/x push origin feat' 'git --exec-path /tmp/x push origin feat' 'GIT_EXEC_PATH=/tmp/x git push origin feat' 'git --config-env=core.hooksPath=H push origin feat' "GIT_CONFIG_PARAMETERS=\"'core.hooksPath'='/tmp/h'\" git push origin feat" 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/tmp/h git push origin feat' 'git -c http.extraHeader=x push origin feat' 'git -C /tmp/r -c a=b push origin feat' "git -c protocol.ext.allow=always push 'ext::sh -c evil' feat"; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "設定注入要擋（${c}）"
  reason "$out" | grep -qF '第三級' || fail "設定注入要是第三級（${c}）: $(reason "$out")"
done
# 不帶設定注入的 push 照第二級授權放行
for c in 'git -C /tmp/r push origin feat/x' 'git --no-pager push origin feat/x' 'git push origin feat/x' 'echo GIT_EXEC_PATH=x && git push origin feat'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" allow "沒有設定注入要放行（${c}）: $(reason "$out")"
done

# 選項值含空白時仍認得 force 與 main
for c in "git -C '/tmp/a b' push -f origin feat" 'git -C "/tmp/a b" push origin main' 'git -C /tmp/a\ b push --force origin feat'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" deny "含空白的選項值也要認得（${c}）"
done
out="$(gg "git -C '/tmp/a main' push origin feat")"; assert_eq "$(decision "$out")" allow "引號內的 main 不是 refspec: $(reason "$out")"

# security guard 照 -C 的目標 repo 檢查：cwd 是停在 feature 分支、沒有暫存的 repo
T="$FX/t"; mkdir -p "$T"
CW="$(mk_repo cwrepo)"; git -C "$CW" checkout -q -b feat/cw
MAINR="$(mk_repo t/main-repo)"; git -C "$MAINR" checkout -q -B main
FEATR="$(mk_repo t/feat-repo)"; git -C "$FEATR" checkout -q -b feat/x
SECR="$(mk_repo t/secret-repo)"; git -C "$SECR" checkout -q -b feat/s
printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP > "$SECR/k.txt"; git -C "$SECR" add k.txt
CLEANR="$(mk_repo t/clean-repo)"; git -C "$CLEANR" checkout -q -b feat/c
sdc() { run_hook security-guard.sh "$(j "$CW" Bash "$(cmdj "$1")")"; }
for row in "git -C $MAINR push gitlab HEAD|deny" "git -C $FEATR push gitlab HEAD|allow" "git -C $SECR commit -m x|deny" \
  "git -C $T -C main-repo push gitlab HEAD|deny" "git -C '$MAINR' push gitlab HEAD|deny"; do
  out="$(sdc "${row%|*}")"; assert_eq "$(decision "$out")" "${row##*|}" "guard 照 -C 的 repo（${row%|*}）: $(reason "$out")"
done
# -C 的目標讀不出是哪個 repo（變數、命令替換、~、不是 repo 的目錄）：deny 並點名那一段，不默默跳過檢查。
# 骨架把引號字串收成 ""、命令替換收成 $(…)，點名的是骨架裡的那一段
for row in 'git -C "$WT" commit -m x|git -C "" commit' 'git -C `pwd` commit -m x|git -C $(…) commit' 'git -C ~/x commit -m x|~/x' "git -C $T/none push gitlab HEAD|$T/none"; do
  out="$(sdc "${row%|*}")"; assert_eq "$(decision "$out")" deny "guard 讀不出 -C 目標要擋（${row%|*}）: $(reason "$out")"
  reason "$out" | grep -qF -- "${row##*|}" || fail "deny 要點名那一段 ${row##*|}: $(reason "$out")"
done
# 空引號的 -C 值不讓子命令錯位：push 照讀不出 -C 目標擋下；不是 push／commit 的子命令照舊放行
# 驗收：openspec/changes/skeleton-empty-quoted-value/specs/skeleton-empty-quoted-word/spec.md
for c in 'git -C "" --shallow-file x push origin HEAD:main' "git -C '' -C . push origin HEAD:main" \
  'git -C $"" push origin HEAD:main' "git -C ''\"\" push origin HEAD:main"; do
  out="$(sdc "$c")"; assert_eq "$(decision "$out")" deny "空引號的 -C 值要擋（${c}）: $(reason "$out")"
done
out="$(sdc "git -C '' status")"; assert_eq "$(decision "$out")" allow "不是 push／commit 的子命令不因空引號被擋: $(reason "$out")"
# 空引號的 -C 值後面接續行，子命令仍讀成 push；少掉空字時 -C 吃掉 push，子命令被讀成 origin，deny 理由就不對
# 驗收：openspec/changes/skeleton-empty-quote-newline/specs/skeleton-empty-quoted-word/spec.md
for c in $'git -C \'\'\\\n push origin HEAD:main' $'git -C ""\\\n push origin HEAD:main' $'git -C \'\'\\\n\\\n push origin HEAD:main'; do
  out="$(sdc "$c")"; assert_eq "$(decision "$out")" deny "空引號的 -C 值接續行要擋（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'git push:' || fail "子命令要讀成 push（${c}）: $(reason "$out")"
done
out="$(sdc $'git -C \'\'\\\n status')"; assert_eq "$(decision "$out")" allow "空引號接續行、子命令不是 push／commit 要放行: $(reason "$out")"
# cwd 的暫存不算目標 repo 的
printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP > "$CW/k.txt"; git -C "$CW" add k.txt
out="$(sdc "git -C $CLEANR commit -m x")"; assert_eq "$(decision "$out")" allow "cwd 的暫存不算 -C 目標的: $(reason "$out")"
out="$(sdc "git commit -m x")"; assert_eq "$(decision "$out")" deny "沒有 -C 照舊看 cwd 的暫存"
git -C "$CW" rm -q --cached k.txt

# 驗收：openspec/changes/guard-git-dir-env/specs/guard-git-target-repo/spec.md
# push／commit 段生效的 git 環境變數讓目標算不出：deny 並點名變數。前綴與 env 只算同一段，export／declare -x 算之後每一段
for row in "GIT_DIR=$MAINR/.git git push origin HEAD|GIT_DIR" "env GIT_DIR=$MAINR/.git git push origin HEAD|GIT_DIR" \
  "export GIT_DIR=$MAINR/.git && git push origin HEAD|GIT_DIR" 'GIT_INDEX_FILE=/tmp/idx git commit -m x|GIT_INDEX_FILE' \
  "GIT_COMMON_DIR=$MAINR/.git git push origin HEAD|GIT_COMMON_DIR" "GIT_WORK_TREE=$MAINR git commit -m x|GIT_WORK_TREE" \
  "export GIT_DIR=$MAINR/.git; echo hi; git push origin HEAD|GIT_DIR" $'declare -x GIT_INDEX_FILE=/tmp/idx\ngit commit -m x|GIT_INDEX_FILE' \
  "FOO=1 GIT_DIR=$MAINR/.git git push origin HEAD|GIT_DIR" 'typeset -x GIT_WORK_TREE=/tmp/w && git commit -m x|GIT_WORK_TREE' \
  "echo \$(export GIT_DIR=$MAINR/.git) && git push origin HEAD|GIT_DIR" \
  "GIT_DIR=$MAINR/.git true; git push origin feat|GIT_DIR"; do
  out="$(sdc "${row%|*}")"; assert_eq "$(decision "$out")" deny "git 環境變數生效要擋（${row%|*}）: $(reason "$out")"
  reason "$out" | grep -qF -- "${row##*|}" || fail "deny 要點名 ${row##*|}: $(reason "$out")"
done
for c in "git push origin feat && echo GIT_DIR=$MAINR/.git" 'GIT_AUTHOR_NAME=Mika git commit -m x' \
  'GIT_DIR_X=1 git push origin feat'; do
  out="$(sdc "$c")"; assert_eq "$(decision "$out")" allow "git 環境變數沒作用在 push／commit 段要放行（${c}）: $(reason "$out")"
done

# --git-dir 指向的 repo 才是目標：相對值從這段所有 -C 與前面的 cd 疊完的目錄算；單獨的 --work-tree 不改目標
for row in "git --git-dir=$MAINR/.git push origin HEAD|Do not push directly" "git --git-dir $MAINR/.git push origin HEAD|Do not push directly" \
  "git --git-dir=$SECR/.git commit -m x|CREDENTIAL LEAK" "git --git-dir=main-repo/.git -C $T push origin HEAD|Do not push directly" \
  "cd $T && git --git-dir=secret-repo/.git --work-tree=clean-repo commit -m x|CREDENTIAL LEAK" \
  "git --git-dir=$T/none/.git push origin feat|$T/none/.git" 'git --git-dir="$D" push origin feat|cannot work out' \
  'git --git-dir=~/x/.git push origin feat|cannot work out' 'git --git-dir=rel/.git -C "$D" push origin feat|cannot work out'; do
  out="$(sdc "${row%|*}")"; assert_eq "$(decision "$out")" deny "guard 照 --git-dir 的 repo（${row%|*}）: $(reason "$out")"
  reason "$out" | grep -qF -- "${row##*|}" || fail "deny 理由要含 ${row##*|}: $(reason "$out")"
done
for c in "git --git-dir=$FEATR/.git push origin feat" "git --work-tree=$MAINR push origin feat" "git --git-dir=$CLEANR/.git commit -m x"; do
  out="$(sdc "$c")"; assert_eq "$(decision "$out")" allow "--git-dir 指向 feature repo 要放行（${c}）: $(reason "$out")"
done

# 強制推送：含 f 的短選項組合與 + 開頭的 refspec 擋，force-with-lease、force-if-includes 放行
for row in 'git push --force origin feat|deny' 'git push -f origin feat|deny' 'git push -uf origin feat|deny' 'git push origin +feat|deny' 'git push -fu origin feat|deny' \
  'git push --force-with-lease origin feat|allow' 'git push origin feat:+x|allow' 'git push --force-with-lease=feat:abc123 origin feat|allow' \
  'git push --force-with-lease --force-if-includes origin feat|allow' 'git push origin feat && rm -f x|allow'; do
  out="$(sdc "${row%|*}")"; assert_eq "$(decision "$out")" "${row##*|}" "guard 強制推送（${row%|*}）: $(reason "$out")"
done
out="$(sdc 'git push --force-with-lease origin feat')"
if reason "$out" | grep -qF 'Force push is blocked'; then fail "force-with-lease 不能回 Force push is blocked"; fi

# 驗收：openspec/changes/guard-commit-all-unscanned/specs/guard-git-target-repo/spec.md
# 會從 work tree 收改動的 commit 也掃未 stage 的改動；cwd 是暫存區乾淨、a.txt 在 work tree 多了一行金鑰的 repo
LEAKY="$(mk_repo leaky)"; printf 'hello\n' > "$LEAKY/a.txt"; git -C "$LEAKY" add a.txt; git -C "$LEAKY" commit -q -m a; git -C "$LEAKY" checkout -q -b feat/l
printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP >> "$LEAKY/a.txt"
sdl() { run_hook security-guard.sh "$(j "$LEAKY" Bash "$(cmdj "$1")")"; }
for c in 'git commit -am x' 'git commit -a -m x' 'git commit --all -m x' 'git commit -m x a.txt' 'git commit -m x -- a.txt' \
  'git commit -i a.txt -m x' 'git commit --only a.txt -m x' "git -C $LEAKY commit -am x" 'git commit -vam x' \
  'git commit -m x "my file.txt"' 'git commit --inc a.txt -m x' 'git commit --pathspec-from-file=list.txt -m x' \
  "git --git-dir=$LEAKY/.git commit -am x"; do
  out="$(sdl "$c")"; assert_eq "$(decision "$out")" deny "從 work tree 收的 commit 要掃未 stage 的改動（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'CREDENTIAL LEAK' || fail "理由要是 CREDENTIAL LEAK（${c}）: $(reason "$out")"
done
for c in 'git commit -m x' $'git commit -m "subject\n\nbody"' 'git commit --amend --no-edit' 'git commit -ma' 'git commit -m -a' \
  'git commit -F msg.txt' 'git commit --author="A <a@b.c>" -m x' 'git commit -m x 2>&1' \
  $'git commit -F - <<\'EOF\'\nsubject\nEOF' 'git commit -m x </dev/null' 'git commit -m x <<< y' 'git commit -m x &>/tmp/log' \
  'git commit -m x >| /tmp/log' 'git commit -m x >& log' 'git commit -C HEAD' 'git commit -S -m x'; do
  out="$(sdl "$c")"; assert_eq "$(decision "$out")" allow "只 commit 暫存區的不看 work tree（${c}）: $(reason "$out")"
done
# 重導向拿掉之後，-a 與路徑照樣要掃；吃值選項的值是重導向字元時，後面的路徑不能被一起吃掉；不認得的長選項本身就算要掃
for c in 'git commit -am x </dev/null' 'git commit --no-such-opt -m x' 'git commit --interac -m x' \
  "git commit -m '<' a.txt" "git commit -m '->' a.txt" 'git commit -m x >/tmp/log a.txt' 'git commit -m x 2>&1 a.txt' \
  'git commit -m x </dev/null a.txt' 'git commit -m x <<< y a.txt' 'git commit -m x && git commit -am y'; do
  out="$(sdl "$c")"; assert_eq "$(decision "$out")" deny "要掃 work tree（${c}）: $(reason "$out")"
done
# 擋下訊息逐條標出命中來自哪種 diff；先 stage 再一般 commit 的建議只給未 stage 的命中
out="$(sdl 'git commit -am x')"
reason "$out" | grep -qF 'AWS Access Key (unstaged)' || fail "未 stage 的命中要標 unstaged: $(reason "$out")"
reason "$out" | grep -qF 'run a plain git commit' || fail "未 stage 的命中要帶建議: $(reason "$out")"
STAGEDK="$(mk_repo stagedk)"; printf 'hello\n' > "$STAGEDK/a.txt"; git -C "$STAGEDK" add a.txt; git -C "$STAGEDK" commit -q -m a; git -C "$STAGEDK" checkout -q -b feat/k
printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP > "$STAGEDK/k.txt"; git -C "$STAGEDK" add k.txt; printf 'more text\n' >> "$STAGEDK/a.txt"
for c in "git -C $STAGEDK commit -am x" "git -C $STAGEDK commit -m x"; do
  out="$(sdl "$c")"; assert_eq "$(decision "$out")" deny "staged 的金鑰要擋（${c}）"
  reason "$out" | grep -qF 'AWS Access Key (staged)' || fail "staged 的命中要標 staged（${c}）: $(reason "$out")"
  reason "$out" | grep -qF 'run a plain git commit' && fail "只有 staged 命中時不給建議（${c}）: $(reason "$out")"
done

# --work-tree 指到的目錄才是要掃的 work tree：cwd 的 repo 乾淨，旁邊的 w 放著同一批檔、a.txt 多一行金鑰
MAINW="$(mk_repo wt/main)"; printf 'hello\n' > "$MAINW/a.txt"; git -C "$MAINW" add a.txt; git -C "$MAINW" commit -q -m a; git -C "$MAINW" checkout -q -b feat/w
W="$(dirname "$MAINW")/w"; mkdir -p "$W"; printf 'hello\nkey = "AKIA%s"\n' ABCDEFGHIJKLMNOP > "$W/a.txt"
sdw() { run_hook security-guard.sh "$(j "$MAINW" Bash "$(cmdj "$1")")"; }
for row in "git --work-tree=$W commit -am x|deny" "git -C $MAINW --work-tree=../w commit -am x|deny" \
  "git --work-tree=$MAINW commit -am x|allow" "git --work-tree=$W commit -m x|allow"; do
  out="$(sdw "${row%|*}")"; assert_eq "$(decision "$out")" "${row##*|}" "--work-tree 的目錄才是 work tree（${row%|*}）: $(reason "$out")"
done
for row in 'git --work-tree="$W" commit -am x|--work-tree=""' 'git --work-tree=~/w commit -am x|--work-tree=~/w' \
  'git --work-tree="$W" commit -m x|--work-tree=""'; do
  out="$(sdw "${row%|*}")"; assert_eq "$(decision "$out")" deny "--work-tree 讀不出要擋（${row%|*}）: $(reason "$out")"
  reason "$out" | grep -qF 'cannot work out which directory --work-tree names' || fail "要是讀不出 --work-tree 的 deny（${row%|*}）: $(reason "$out")"
  reason "$out" | grep -qF -- "${row##*|}" || fail "deny 要點名那一段 ${row##*|}: $(reason "$out")"
done

# 掃描用的 git diff 失敗時擋下，理由帶 git 的錯誤訊息
out="$(sdw "git -C $MAINW --work-tree=$FX/wt/none commit -am x")"; assert_eq "$(decision "$out")" deny "git diff 失敗要擋: $(reason "$out")"
reason "$out" | grep -qF 'fatal' || fail "理由要帶 git 的錯誤訊息: $(reason "$out")"
# staged 那段 diff 失敗也擋：index 壞掉時 rev-parse --git-dir 照樣成功，一般 commit 只跑 --cached
BROKEN="$(mk_repo broken)"; git -C "$BROKEN" checkout -q -b feat/b; printf 'garbage' > "$BROKEN/.git/index"
out="$(sdw "git -C $BROKEN commit -m x")"; assert_eq "$(decision "$out")" deny "staged diff 失敗要擋: $(reason "$out")"
reason "$out" | grep -qF 'index' || fail "理由要帶 git 的錯誤訊息: $(reason "$out")"
# 還沒有 commit 的 repo 照樣掃
FRESH="$FX/fresh"; mkdir -p "$FRESH"; git -C "$FRESH" init -q .; printf 'f\n' > "$FRESH/f.txt"; git -C "$FRESH" add f.txt
printf 'key = "AKIA%s"\n' ABCDEFGHIJKLMNOP >> "$FRESH/f.txt"
out="$(sdw "git -C $FRESH commit -am x")"; assert_eq "$(decision "$out")" deny "沒有 commit 的 repo 也要掃: $(reason "$out")"
reason "$out" | grep -qF 'CREDENTIAL LEAK' || fail "沒有 commit 的 repo 理由要是 CREDENTIAL LEAK: $(reason "$out")"
# git diff 成功且沒有憑證時放行
CLEANW="$(mk_repo cleanw)"; printf 'hello\n' > "$CLEANW/a.txt"; git -C "$CLEANW" add a.txt; git -C "$CLEANW" commit -q -m a; git -C "$CLEANW" checkout -q -b feat/c
printf 'more text\n' >> "$CLEANW/a.txt"
out="$(sdw "git -C $CLEANW commit -am x")"; assert_eq "$(decision "$out")" allow "沒有憑證的 work tree 改動要放行: $(reason "$out")"
# session cwd 不是 repo、段落目標就是 cwd 時不掃（新 repo 的第一個 commit），帶 --git-dir 而目錄還不存在時照擋
NOREPO="$FX/norepo"; mkdir -p "$NOREPO"
sdn() { run_hook security-guard.sh "$(j "$NOREPO" Bash "$(cmdj "$1")")"; }
out="$(sdn 'git commit -am x')"; assert_eq "$(decision "$out")" allow "cwd 不是 repo 時不掃: $(reason "$out")"
# commit 前面有別的段一律擋，新 repo 的第一個 commit 也要拆開跑
out="$(sdn 'git init && git add a.txt && git commit -m init')"; assert_eq "$(decision "$out")" deny "git init && git add 之後的 commit 要擋: $(reason "$out")"
reason "$out" | grep -qF 'run the earlier part as its own command' || fail "理由要請 agent 拆開跑: $(reason "$out")"
out="$(sdc "mkdir $FX/newd && cd $FX/newd && git --git-dir=$LEAKY/.git commit -m x")"; assert_eq "$(decision "$out")" deny "--git-dir 搭配還不存在的目錄照擋: $(reason "$out")"

# 驗收：openspec/changes/guard-escape-fixes/specs/git-global-options/spec.md「guard 認得反斜線跳脫的全域選項」
# 全域選項的名字或 = 被反斜線跳脫，bash 交給 git 的仍是沒跳脫的選項，guard 的決定要一樣
for row in 'git -\-no-pager push origin main|deny' 'git \-C /tmp/r push origin main|deny' 'git -\-no-pager push -f origin feat|deny' \
  'git \-C /tmp/r add .env|deny' 'git -\-no-pager commit -m x -m "Co-Authored-By: Claude <a@b.c>"|deny' \
  'git -\-no-pager push origin feat/x|allow' 'git -\-no-pager log --oneline|allow' \
  'git \-\-no-pager push origin main|deny' 'git --no\-pager push origin main|deny' \
  'git --git-dir\=/tmp/r/.git push origin HEAD:main|deny' 'git -\-git-dir /tmp/r/.git push origin HEAD:main|deny' \
  "git -C $FEATR push origin feat/x\\-y|allow"; do
  out="$(sd "${row%|*}")"; assert_eq "$(decision "$out")" "${row##*|}" "guard 認得跳脫的全域選項（${row%|*}）: $(reason "$out")"
done
out="$(sdc "git -\\-git-dir $MAINR/.git push origin HEAD")"; assert_eq "$(decision "$out")" deny "跳脫的 --git-dir 要讀出目標 repo: $(reason "$out")"
reason "$out" | grep -qF 'Do not push directly' || fail "跳脫的 --git-dir 指向停在 main 的 repo，理由要是 push main: $(reason "$out")"
out="$(sdc 'git -\-no-pager commit -m "fix: clean"')"; assert_eq "$(decision "$out")" allow "夾跳脫選項的乾淨 commit 要放行: $(reason "$out")"
# 驗收：同一份 spec「授權閘門第二級認得跳脫選項的 push」
printf '[repos."Acmecorp-AI"]\npush = false\nmr = false\nmigrate = false\n' > "$OPSX_STATE_DIR/grants.toml"
out="$(gg 'git -\-no-pager push origin feat')"; assert_eq "$(decision "$out")" deny "沒有 push 授權，跳脫選項的 push 要擋: $(reason "$out")"
reason "$out" | grep -qF '第二級' || fail "要說這是第二級的 push: $(reason "$out")"
printf '[repos."Acmecorp-AI"]\npush = true\nmr = false\nmigrate = false\n' > "$OPSX_STATE_DIR/grants.toml"

in_repo() { run_hook security-guard.sh "$(j "$1" Bash "$(cmdj "$2")")"; }
# 驗收：同一份 spec「括號、管線與路徑後面的 git 照樣檢查」。SECR 停在 feature 分支，暫存區有一把金鑰
for c in '(git push origin main)' '/usr/bin/git push origin main' 'true|git push origin main' '(git commit -m x)' '/usr/bin/git commit -m x' \
  '(git add .env)' '/usr/bin/git add .env' 'git add .env;true' 'true&git push origin main' 'x=$(git push origin main)' 'echo `git push origin main`' \
  'cat <(git push origin main)'; do
  out="$(in_repo "$SECR" "$c")"; assert_eq "$(decision "$out")" deny "git 前面是括號、管線或路徑也要擋（${c}）"
done
# 子命令後面直接接括號、分隔或重導向；MAINR 停在 main，沒有參數的 push 就是推 main
for c in '(git push)' 'git push;true' 'git push>/dev/null' 'echo `git push`'; do
  out="$(in_repo "$MAINR" "$c")"; assert_eq "$(decision "$out")" deny "子命令後面直接接分隔也要擋（${c}）"
done
out="$(in_repo "$SECR" '(git commit)')"; assert_eq "$(decision "$out")" deny "(git commit) 也要擋"
# 同一份 spec「只是提到 git 或推自己的分支時不擋」
for c in '(git push origin feat)' '/usr/bin/git push origin feat' 'echo "run git push origin main later"' 'ls .git/push' \
  'grep -rn "git push" hooks' '(git add .env.example)' 'git status # then (git push)' $'python3 - <<\'EOF\'\n# (git push)\nEOF' \
  'git add a.txt && (. ./.env; npm test)' 'grep -rn --include=*.sh git hooks' 'rg --type sh git' 'npm install --save-dev git' \
  'apt-get install -y --no-install-recommends git'; do
  out="$(in_repo "$FEATR" "$c")"; assert_eq "$(decision "$out")" allow "只是提到 git 或推自己的分支要放行（${c}）: $(reason "$out")"
done

# 驗收：同一份 spec「--attr-source 之後的 push 與 commit 照樣檢查」「--attr-source 帶的 push 字面合規時放行」
for row in 'git --attr-source HEAD push origin HEAD:main|main/master' 'git --attr-source HEAD commit -m x|CREDENTIAL LEAK' \
  'git --attr-source=HEAD push origin HEAD:main|main/master' 'git --attr-source HEAD commit -m y --trailer "Co-Authored-By: Claude <x>"|AI attribution' \
  "git -C $FEATR --attr-source HEAD push -f origin feat|Force push"; do
  out="$(in_repo "$SECR" "${row%|*}")"; assert_eq "$(decision "$out")" deny "--attr-source 之後要擋（${row%|*}）"
  reason "$out" | grep -qF -- "${row##*|}" || fail "理由要含 ${row##*|}（${row%|*}）: $(reason "$out")"
done
out="$(in_repo "$FEATR" 'git --attr-source HEAD push origin feat')"; assert_eq "$(decision "$out")" allow "--attr-source 帶的 push 要放行: $(reason "$out")"

# 驗收：同一份 spec「不認得的全域長選項擋下」：不知道它吃不吃下一個字，就認不出哪個字是子命令
for c in 'git --made-up HEAD push origin HEAD:main' 'git --made-up=x commit -m x' "git -C $FEATR --made-up x push origin feat" \
  'git --no-pager log && git --made-up x push origin feat' '(git --made-up x push origin feat)' 'git --made-up x p' 'A=1 git --made-up x p' \
  'sudo -n git --made-up x p' '/usr/bin/git --made-up x p' 'if true; then git --made-up x p; fi' 'timeout 9 git --made-up x push origin feat' \
  'nohup git --made-up x p' 'nice git --made-up x p' 'nice -n 5 git --made-up x p' 'sudo -u root git --made-up x p' \
  'timeout 9 git --made-up x p' 'stdbuf -o0 git --made-up x p' 'sudo -n -u root nice -n 5 git --made-up x p' 'xargs -n 1 git --made-up x p' \
  'nice -n 5 /usr/bin/git --made-up x p' 'echo a | xargs -n 1 /usr/bin/git --made-up x p' '"git" --made-up x p' '\git --made-up x p' \
  $'nice -n 5 git \\\n --made-up x p'; do
  out="$(in_repo "$FEATR" "$c")"; assert_eq "$(decision "$out")" deny "不認得的全域長選項要擋（${c}）"
  reason "$out" | grep -qF -- '--made-up' || fail "理由要點名選項（${c}）: $(reason "$out")"
done
# 驗收：openspec/changes/env-file-path-gaps/specs/git-global-options/spec.md
# Scenario: 看得到 git 的展開命令字帶陌生選項擋下
for c in '${G:-git} --made-up x p' '$(echo git) --made-up x p' '${GIT:-/usr/bin/git} --made-up x p' '${G:=git} --made-up x p' '$(command -v git) --made-up x p' '$(which git) --made-up x p'; do
  out="$(in_repo "$FEATR" "$c")"; assert_eq "$(decision "$out")" deny "看得到 git 的展開命令字帶陌生選項要擋（${c}）: $(reason "$out")"
  reason "$out" | grep -qF -- '--made-up' || fail "理由要點名選項（${c}）: $(reason "$out")"
done
# Scenario: 展開命令字不帶陌生選項或看不到 git 時放行
# 展開裡跑 git 子指令（$(git var …)）的結果是別的程式，不是 git
for c in '${G:-git} status' 'G=git; $G --made-up x p' '$(echo ls) --made-up x' '$(git var GIT_EDITOR) --wait notes.txt' '$(git config core.editor) --wait x'; do
  out="$(in_repo "$FEATR" "$c")"; assert_eq "$(decision "$out")" allow "展開命令字沒有陌生選項或看不到 git 要放行（${c}）: $(reason "$out")"
done
# #366 為了擋包裝指令把搜尋字也一起擋；改用 gitcalls 後包裝指令照上面擋下，只是搜尋字的 git 放行（opsx-runtime-fixes 守衛段）
for c in 'grep -rn git --include=*.sh hooks' 'rg git --type sh' 'npm install git --save-dev' 'grep -rn "git" --include=*.sh hooks'; do
  out="$(in_repo "$FEATR" "$c")"; assert_eq "$(decision "$out")" allow "git 只是搜尋字或套件名，後面的長選項不是 git 的（${c}）: $(reason "$out")"
done
# 同一份 spec「git 手冊列出的全域長選項照常放行」
for c in 'git --no-pager push origin feat' "git --git-dir=$FEATR/.git --work-tree $FEATR push origin feat" \
  'git --literal-pathspecs --no-optional-locks commit -m "fix: x"' 'git --namespace ns push origin feat' 'git --version' 'git --exec-path' \
  'git --exec-path && echo done' 'git --list-cmds=builtins' 'git log --made-up' 'echo "git --made-up x push"' \
  'git --help' 'git --html-path' 'git --man-path' 'git --info-path' 'git --paginate log' 'git --bare log' 'git --no-replace-objects log' \
  'git --no-lazy-fetch log' 'git --no-advice log' 'git --glob-pathspecs log' 'git --noglob-pathspecs log' 'git --icase-pathspecs log' \
  'nice -n 5 git --no-pager log' 'grep -rn --include=*.sh git hooks'; do
  out="$(in_repo "$FEATR" "$c")"; assert_eq "$(decision "$out")" allow "手冊列出的全域長選項要放行（${c}）: $(reason "$out")"
done

# bash 的 pushd 不認 -P、-L（zsh 認）：換不換目錄看是哪個 shell，之後 ; 接的 git 不能只照 pushd 的目錄檢查
# 驗收：openspec/changes/opsx-runtime-fixes/specs/security-guard-gaps/spec.md「pushd -P」「pushd 不帶旗標」
for c in "pushd -P $FEATR; git push origin HEAD" "pushd -L $FEATR; git push origin HEAD" "pushd -P -- $FEATR; git push origin HEAD" \
  $'pushd -P '"$FEATR"$'\ngit push origin HEAD'; do
  out="$(in_repo "$MAINR" "$c")"; assert_eq "$(decision "$out")" deny "pushd 帶 bash 不認的旗標要照原目錄擋（${c}）: $(reason "$out")"
done
# 反過來從 feature 分支 pushd -P 進停在 main 的 repo：zsh 會換過去推 main
out="$(in_repo "$FEATR" "pushd -P $MAINR; git push origin HEAD")"; assert_eq "$(decision "$out")" deny "zsh 換過去的 main 也要擋: $(reason "$out")"
for c in "pushd $FEATR; git push origin HEAD" "pushd $FEATR && git push origin HEAD" "pushd -P $FEATR && git push origin HEAD"; do
  out="$(in_repo "$MAINR" "$c")"; assert_eq "$(decision "$out")" allow "pushd 換到 feature repo 要照新目錄放行（${c}）: $(reason "$out")"
done

# 陌生全域選項只看真正的 git 呼叫（cmdsegments.py gitcalls）：只是提到 git 的指令不擋，加引號也一樣；git 前面夾陌生選項再 push 照擋
for c in "grep -rn \"git\" --include=*.sh ." "grep -rn git --include='*.sh' ." "rg git --glob '*.sh'" "apt-get install git --yes" "du -sh ~/code/git --max-depth=1"; do
  out="$(sd "$c")"; assert_eq "$(decision "$out")" allow "只是提到 git 不擋（${c}）: $(reason "$out")"
done
out="$(sd 'git --shallow-file x push origin feat')"; assert_eq "$(decision "$out")" deny "陌生全域選項夾在 push 前要擋"
# watch、parallel、find -exec／-execdir／-ok 帶起的 git 也是會跑的 git，陌生全域選項照擋（使用者 2026-12-23 題 7A）
for c in 'watch -n 2 git --made-up x p' 'watch git --made-up x p' 'parallel git --made-up x p ::: a' \
  'find . -exec git --made-up x p \;' 'find . -execdir git --made-up x p {} +' 'find . -ok git --made-up x p \;'; do
  out="$(sd "$c")"; assert_eq "$(decision "$out")" deny "包裝指令帶起的 git 夾陌生全域選項要擋（${c}）"
  reason "$out" | grep -qF -- '--made-up' || fail "理由要點名選項（${c}）: $(reason "$out")"
done
# 反例：git 只是 find、parallel 的參數，不是被跑的指令
for c in 'find ~/code -name git -prune' 'parallel echo git --made-up ::: a' 'watch -n 2 ls git --made-up'; do
  out="$(sd "$c")"; assert_eq "$(decision "$out")" allow "git 不是被跑的指令不擋（${c}）: $(reason "$out")"
done
