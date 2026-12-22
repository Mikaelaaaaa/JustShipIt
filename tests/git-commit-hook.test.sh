#!/usr/bin/env bash
# git 端 commit 閘門（prepare-commit-msg）：agent 的 commit 在真的發生時照卡判斷，人的 commit 不判斷。
# 驗收：openspec/changes/commit-gate-git-hook/subs/git-commit-hook/specs/commit-gate-git-hook/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
HOOK="$OPSX_ROOT/hooks/git-prepare-commit-msg.sh"
install_hook() { git -C "$1" config hook.opsx.event prepare-commit-msg; git -C "$1" config hook.opsx.command "bash '$HOOK'"; }

R="$(mk_repo gitgateR)"; mk_change "$R" card
printf 'prs:\n  - name: card\n    status: in-progress\n' > "$R/openspec/workplan.yaml"
printf 'openspec/\n.claude/\n' >> "$R/.git/info/exclude"   # dispatch 的 worktree 開在 .claude/worktrees/ 底下
C="$R/openspec/changes/card"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
install_hook "$R"
N="$(mk_repo gitgateN)"; install_hook "$N"

n=0; stage() { n=$((n + 1)); echo "$n" > "$1/f.txt"; git -C "$1" add f.txt; }
head_of() { git -C "$1" rev-parse HEAD; }
# agent <session 目錄> <指令>：在 bash 裡照原樣執行；R、N 換成 fixture 路徑
agent() { ( cd "$1" && env -u OPSX_CARD CLAUDECODE=1 bash -c "$2" ) >"$FX/out" 2>"$FX/err"; }
human() { ( cd "$1" && env -u OPSX_CARD -u CLAUDECODE bash -c "$2" ) >"$FX/out" 2>"$FX/err"; }

# --- 人的 commit 不判斷 ---
stage "$R"; h="$(head_of "$R")"
human "$R" 'git commit -q -m x'
[ "$(head_of "$R")" != "$h" ] || fail "人在卡未勾的 repo commit 要放行: $(cat "$FX/err")"
stage "$R"; h="$(head_of "$R")"
( cd "$R" && env -u OPSX_CARD CLAUDECODE=0 git commit -q -m x ) 2>"$FX/err"
[ "$(head_of "$R")" != "$h" ] || fail "CLAUDECODE=0 不算 agent: $(cat "$FX/err")"
git -C "$R" checkout -q -b side "$h"; echo side > "$R/s.txt"; git -C "$R" add s.txt; human "$R" 'git commit -q -m side'
git -C "$R" checkout -q feat/card/mikaela; echo main > "$R/g.txt"; git -C "$R" add g.txt; human "$R" 'git commit -q -m main'
h="$(head_of "$R")"
human "$R" 'git merge -q --no-edit side'
assert_eq "$(git -C "$R" rev-list --count --merges "$h"..HEAD)" 1 "人的 merge commit 要放行: $(cat "$FX/err")"

# --- 放行寫法在 git 端都擋下（tasks 全未勾） ---
blocked() { # <session 目錄> <指令>
  stage "$R"; local h; h="$(head_of "$R")"
  agent "$1" "$2"
  assert_eq "$(head_of "$R")" "$h" "要擋下：$2｜$(cat "$FX/err")"
  grep -q 'opsx commit 閘門' "$FX/err" || fail "stderr 要含「opsx commit 閘門」：$2｜$(cat "$FX/err")"
  git -C "$R" reset -q --hard
}
blocked "$N" "(cd $R; git commit -m x)"
blocked "$N" "echo \"use git commit here\"; (cd $R; git \"commit\" -m x)"
blocked "$R" "echo \"use git commit here\"; bash -c \"cd $N\"; git commit -m x"
blocked "$R" "echo 'git commit [no-change]'; git commit -m x"
blocked "$R" "git commit -m \"x\\\"\" ; echo \"[no-change]\""
blocked "$R" "git commit -m it\\'s ; echo '[no-change]'"
blocked "$R" "git commit -m x # [no-change]"
blocked "$R" "git commit>LOG -m x"
blocked "$N" "git -c alias.ci='!git -C $R commit -m x' ci"
blocked "$R" "env -S 'git commit -m x'"
blocked "$R" "printf 'git commit -m x\\n' > f.sh; bash f.sh"
if ( cd / && env -C "$R" true ) 2>/dev/null; then
  blocked "$N" "if env -C $R git commit -m x; then :; fi"
  blocked "$N" "time env -C $R git commit -m x"
  blocked "$N" "command env -C $R git commit -m x"
  blocked "$N" "env -C $R sh -c 'git commit -m x'"
  blocked "$N" "env -C$R git commit -m x"
else
  echo "skip: 這台的 env 不支援 -C，env -C 的五列不跑" >&2
fi
blocked "$N" "time -p cd $R && git commit -m x"
blocked "$N" "time -p -- cd $R && git commit -m x"
blocked "$N" "command -p cd $R && git commit -m x"
blocked "$N" "time -p GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0='!git commit -m x' git -C $R ci"
# 用 PATH 上的 git：macOS 的 /usr/bin/git（Apple Git 2.50）不跑 git 設定裡的 hook，那個缺口見卡 git-hook-old-git-bypass
git_dir="$(dirname "$(command -v git)")"
blocked "$N" "time -p $git_dir/g\\it -C $R commit -m x"
blocked "$R" "cat > f 2>&1 <<'EOF'
git commit -m '[no-change]'
EOF
git commit -m x"
blocked "$R" "python3 - <<'EOF'
git commit -m '[no-change]'
EOF
git commit -m x"

# --- [no-change] 只看訊息 ---
blocked "$R" "git commit -m x; echo '[no-change]'"
stage "$R"; h="$(head_of "$R")"
agent "$R" "git commit -q -m 'wip: 停在 1.2 [no-change]'"
[ "$(head_of "$R")" != "$h" ] || fail "訊息帶 [no-change] 要放行: $(cat "$FX/err")"
assert_grep gitgateR "$OPSX_STATE_DIR/bypass.log"
# 下一行或 heredoc 本體裡的 [no-change] 不是 commit 的訊息。前三列是 PreToolUse 漏掉的寫法；
# 第四列（cat heredoc）PreToolUse 自 #282 起已擋，這裡鎖 git 端也擋。
# A、A2 的第一行不能帶行內 -m：帶了的話 PreToolUse 本來就擋，git 端看不到這個形狀
printf 'real\n' > "$FX/msg-real"
for c in $'git commit --allow-empty -F '"$FX"$'/msg-real\necho -m \'[no-change] x\'' $': <<\'EOF\'\ngit commit -m \'[no-change] x\'\nEOF\ngit commit --allow-empty -m real' $'git commit --allow-empty -F '"$FX"$'/msg-real\n-m \'[no-change] x\'' $'cat > /dev/null <<\'EOF\'\ngit commit -m \'[no-change] x\'\nEOF\ngit commit --allow-empty -m real'; do
  blocked "$R" "$c"
  grep -q '還沒有任何勾' "$FX/err" || fail "stderr 要說 tasks 還沒有勾：${c}｜$(cat "$FX/err")"
done
h="$(head_of "$R")"; b="$(wc -l < "$OPSX_STATE_DIR/bypass.log")"
agent "$R" "git commit -q --allow-empty -m '[no-change] x'"
assert_eq "$(git -C "$R" rev-list --count "$h"..HEAD)" 1 "真訊息帶 [no-change] 要放行: $(cat "$FX/err")"
assert_eq "$(($(wc -l < "$OPSX_STATE_DIR/bypass.log")))" "$((b + 1))" "放行要在 bypass.log 多一行"

# --- branch 對不到卡 ---
git -C "$R" checkout -q -b feat/nocard/u
blocked "$R" 'git commit -m x'
grep -q 'feat/nocard/u' "$FX/err" || fail "stderr 要含 branch 名: $(cat "$FX/err")"

# --- 子殼：每個 task 的測試檔都要有綠紀錄才放行（跟 PreToolUse 閘門同一段判定） ---
mkdir -p "$C/subs/sub"; printf '## 1. x\n\n- [ ] 1.1 a\n  - 測試：tests/s.test.sh\n' > "$C/subs/sub/tasks.md"
git -C "$R" checkout -q -b feat/card--sub/mikaela
blocked "$R" 'git commit -m x'
grep -q 'tests/s.test.sh' "$FX/err" || fail "子殼沒紀錄要列出檔: $(cat "$FX/err")"
git -C "$R" add -A; stage "$R"; h="$(head_of "$R")"   # 前面的案例留下沒追蹤的檔，不進 commit 就跟測過的內容不同
green_records "$R" card--sub
( cd "$R" && env -u CLAUDECODE OPSX_CARD=m git commit -q -m x ) 2>"$FX/err"
[ "$(head_of "$R")" != "$h" ] || fail "子殼有綠紀錄要放行: $(cat "$FX/err")"
rm "$C/subs/sub/tasks.md"
blocked "$R" 'git commit -m x'
grep -q 'tasks.md' "$FX/err" || fail "子殼沒有 tasks.md 要說原因: $(cat "$FX/err")"

# --- 沒有 workplan 的 repo 放行 ---
stage "$N"; h="$(head_of "$N")"
agent "$N" 'git commit -q -m x'
[ "$(head_of "$N")" != "$h" ] || fail "沒有 workplan 的 repo 要放行: $(cat "$FX/err")"

# --- 主殼全未勾：agent 的 merge、rebase 不判斷（D11） ---
git -C "$R" checkout -q feat/card/mikaela
git -C "$R" checkout -q -b side2; echo s2 > "$R/s2.txt"; git -C "$R" add s2.txt; human "$R" 'git commit -q -m side2'
git -C "$R" checkout -q feat/card/mikaela; echo m2 > "$R/g.txt"; git -C "$R" add g.txt; human "$R" 'git commit -q -m m2'
h="$(head_of "$R")"
agent "$R" 'git merge -q --no-edit side2'
assert_eq "$(git -C "$R" rev-list --count --merges "$h"..HEAD)" 1 "agent 的 merge 要放行: $(cat "$FX/err")"
git -C "$R" branch up
git -C "$R" checkout -q up; echo u > "$R/u.txt"; git -C "$R" add u.txt; human "$R" 'git commit -q -m up'
git -C "$R" checkout -q feat/card/mikaela; echo r > "$R/r.txt"; git -C "$R" add r.txt; human "$R" 'git commit -q -m r'
agent "$R" 'git rebase -q up'
if [ -d "$R/.git/rebase-merge" ] || [ -d "$R/.git/rebase-apply" ]; then
  git -C "$R" rebase --abort; fail "agent 的 rebase 不能停在一半: $(cat "$FX/err")"
fi
git -C "$R" merge-base --is-ancestor up HEAD || fail "agent 的 rebase 要放行: $(cat "$FX/err")"
assert_eq "$(git -C "$R" branch --show-current)" feat/card/mikaela "rebase 完要回到卡的分支"

# --- [no-change] 只算這個 commit 自己的訊息（D12） ---
printf 'x\n# [no-change]\n' > "$FX/msg-comment"
blocked "$R" "git commit --cleanup=strip -F $FX/msg-comment"
stage "$R"; agent "$R" "git commit -q -m 'wip [no-change]'"
blocked "$R" 'git commit --amend --no-edit'
stage "$R"; h="$(head_of "$R")"
agent "$R" "git commit -q --amend -m 'y [no-change]'"
[ "$(head_of "$R")" != "$h" ] || fail "amend 時自己寫的 [no-change] 要放行: $(cat "$FX/err")"
printf 'x\n# ------------------------ >8 ------------------------\n+ [no-change]\n' > "$FX/msg-scissors"
blocked "$R" "git commit --cleanup=scissors -F $FX/msg-scissors"
git -C "$R" checkout -q -b side3; echo s3 > "$R/s3.txt"; git -C "$R" add s3.txt; human "$R" "git commit -q -m 'wip [no-change]'"
git -C "$R" checkout -q feat/card/mikaela; h="$(head_of "$R")"
agent "$R" 'git merge -q --squash side3; git commit -q --no-edit'
assert_eq "$(head_of "$R")" "$h" "squash merge 帶來的舊 [no-change] 不算: $(cat "$FX/err")"
git -C "$R" reset -q --hard
blocked "$R" 'git commit --fixup=side3'

# --- 只有真的在 merge 才放行：MERGE_MSG 在、MERGE_HEAD 不在的普通 commit 照擋（D11） ---
blocked "$R" 'echo x > .git/MERGE_MSG; git commit --no-edit'
rm -f "$R/.git/MERGE_MSG"

# --- 沒有 python 時 [no-change] 用閘門訊息擋（D13） ---
mkdir -p "$FX/nopy"; printf '/nonexistent/python3\n' > "$FX/nopy/python"
stage "$R"; h="$(head_of "$R")"
( cd "$R" && env -u OPSX_CARD CLAUDECODE=1 OPSX_STATE_DIR="$FX/nopy" git commit -q -m 'wip [no-change]' ) 2>"$FX/err"
assert_eq "$(head_of "$R")" "$h" "沒有 python 要擋下: $(cat "$FX/err")"
grep -q 'opsx commit 閘門' "$FX/err" || fail "沒有 python 時 stderr 要含閘門訊息: $(cat "$FX/err")"
git -C "$R" reset -q --hard

# --- linked worktree（dispatch 真正 commit 的地方，沒有 openspec/）照主 checkout 的卡判斷 ---
W="$R/.claude/worktrees/card"
git -C "$R" worktree add -q -b feat/card/wt "$W"
[ ! -d "$W/openspec" ] || fail "fixture：linked worktree 不該有 openspec/"
n=$((n + 1)); echo "$n" > "$W/f.txt"; git -C "$W" add f.txt; h="$(head_of "$W")"
agent "$W" 'git commit -q -m x'
assert_eq "$(head_of "$W")" "$h" "linked worktree 主殼未勾要擋下: $(cat "$FX/err")"
grep -q 'opsx commit 閘門' "$FX/err" || fail "linked worktree 擋下要印閘門訊息: $(cat "$FX/err")"

# --- 主殼有勾就放行，量一次耗時 ---
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture，測試紀錄的判定在下面另測\n' > "$C/tasks.md"
agent "$W" 'git commit -q -m x'
[ "$(head_of "$W")" != "$h" ] || fail "linked worktree 主殼有勾要放行: $(cat "$FX/err")"
# 已勾 task 沒有「測試：」行：擋，要它補檔名或寫「測試：無 · <原因>」
printf '## 1. x\n\n- [x] 1.1 a\n' > "$C/tasks.md"
blocked "$R" 'git commit -m x'
grep -q '測試：無' "$FX/err" || fail "沒有測試行要說怎麼補: $(cat "$FX/err")"
# 已勾 task 列的測試檔沒有紀錄：擋並列出檔；補上綠紀錄就放行
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/a.test.sh\n' > "$C/tasks.md"
blocked "$R" 'git commit -m x'
grep -q 'tests/a.test.sh' "$FX/err" || fail "沒紀錄要列出檔: $(cat "$FX/err")"
stage "$R"; h="$(head_of "$R")"; green_records "$R" card
t0="$EPOCHREALTIME"; agent "$R" 'git commit -q -m x'; t1="$EPOCHREALTIME"
[ "$(head_of "$R")" != "$h" ] || fail "主殼有勾、有綠紀錄要放行: $(cat "$FX/err")"
stage "$R"; h="$(head_of "$R")"; green_records "$R" card
agent "$N" "time -p cd $R && git commit -q -m x"
[ "$(head_of "$R")" != "$h" ] || fail "主殼有勾時 time -p cd 要放行: $(cat "$FX/err")"
echo "agent commit 耗時 $(( (${t1/./} - ${t0/./}) / 1000 )) ms" >&2

# --- 測試跑在工作目錄，commit 的是 index：兩邊不同就擋並列出檔，別的 checkout 才不會是紅的 ---
diverged() { # <說明> <指令> <要列出的檔>：紀錄是綠的，只差沒進 commit 的檔
  local h; h="$(head_of "$R")"; green_records "$R" card
  agent "$R" "$2"
  assert_eq "$(head_of "$R")" "$h" "${1}要擋: $(cat "$FX/err")"
  grep -q "^- $3\$" "$FX/err" || fail "${1}要列出 ${3}: $(cat "$FX/err")"
}
stage "$R"; echo fixture > "$R/新 fixture.txt"
diverged "忘了 add 的新檔" 'git commit -q -m x' '新 fixture.txt'
git -C "$R" add "新 fixture.txt"; echo more > "$R/新 fixture.txt"
diverged "add 之後又改的檔" 'git commit -q -m x' '新 fixture.txt'
diverged "pathspec 漏列的檔" 'git commit -q -m x -- f.txt' '新 fixture.txt'
git -C "$R" add "新 fixture.txt"; h="$(head_of "$R")"; green_records "$R" card
agent "$R" 'git commit -q -m x'
[ "$(head_of "$R")" != "$h" ] || fail "全部進 commit 就放行: $(cat "$FX/err")"
n=$((n + 1)); echo "$n" > "$R/f.txt"; h="$(head_of "$R")"; green_records "$R" card
agent "$R" 'git commit -q -m x -- f.txt'
[ "$(head_of "$R")" != "$h" ] || fail "pathspec 列全了就放行: $(cat "$FX/err")"
# 沒有測試要查的卡不比：沒有紀錄，也就沒有「測過的內容」
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · 純文件\n' > "$C/tasks.md"
stage "$R"; echo other > "$R/other.txt"; h="$(head_of "$R")"
agent "$R" 'git commit -q -m x'
[ "$(head_of "$R")" != "$h" ] || fail "測試：無 的卡不比 index: $(cat "$FX/err")"
rm "$R/other.txt"

# --- 讀不到主 checkout 就擋 ---
REAL_GIT="$(command -v git)"
mkdir -p "$FX/fakegit"
printf '#!/usr/bin/env bash\ncase " $* " in *" --git-common-dir "*) exit 1 ;; esac\nexec "%s" "$@"\n' "$REAL_GIT" > "$FX/fakegit/git"
chmod +x "$FX/fakegit/git"
printf 'x\n' > "$FX/msg"
( cd "$R" && env -u OPSX_CARD CLAUDECODE=1 PATH="$FX/fakegit:$PATH" bash "$HOOK" "$FX/msg" ) 2>"$FX/err"; rc=$?
[ $rc -ne 0 ] || fail "git-common-dir 讀不到要擋"
grep -q '主 checkout' "$FX/err" || fail "stderr 要含「主 checkout」: $(cat "$FX/err")"
( cd "$R" && env -u OPSX_CARD CLAUDECODE=1 bash "$HOOK" "$FX/msg" ) 2>"$FX/err"; rc=$?
assert_eq "$rc" 0 "讀得到時照常判斷: $(cat "$FX/err")"

# --- status-router-check：分支推出的卡跟 pane 的卡不同時擋下，兩張卡都有勾也一樣 ---
mk_change "$R" ca; mk_change "$R" cb
printf '## 1. x\n\n- [x] 1.1 a\n' > "$R/openspec/changes/ca/tasks.md"
printf '## 1. x\n\n- [x] 1.1 a\n' > "$R/openspec/changes/cb/tasks.md"
WA="$R/.claude/worktrees/ca"
git -C "$R" worktree add -q -b feat/cb/wt "$WA"
n=$((n + 1)); echo "$n" > "$WA/f.txt"; git -C "$WA" add f.txt; h="$(head_of "$WA")"
( cd "$WA" && env -u CLAUDECODE OPSX_CARD=ca git commit -q -m 'feat: x' ) 2>"$FX/err"; rc=$?
assert_eq "$rc" 1 "分支卡 cb、pane 卡 ca 要擋: $(cat "$FX/err")"
assert_eq "$(head_of "$WA")" "$h" "擋下時沒有 commit"
grep -q '分支推出 cb，pane 的卡是 ca' "$FX/err" || fail "stderr 要寫兩個卡名: $(cat "$FX/err")"

# --- 子 change 分支在主卡的 worktree 裡不算錯卡 ---
for c in mm mm2 other; do
  mkdir -p "$R/openspec/changes/$c/subs/s1"
  printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' | tee "$R/openspec/changes/$c/tasks.md" > "$R/openspec/changes/$c/subs/s1/tasks.md"
done
WM="$R/.claude/worktrees/mm"; git -C "$R" worktree add -q -b feat/mm/wt "$WM"
for row in mm--s1:0 other:1 mm2--s1:1 other--s1:1; do
  c="${row%:*}"; want="${row#*:}"
  git -C "$WM" checkout -q -b "feat/$c/sub"
  n=$((n + 1)); echo "$n" > "$WM/f.txt"; git -C "$WM" add f.txt
  ( cd "$WM" && env -u CLAUDECODE -u OPSX_CARD git commit -q -m 'feat: x' ) 2>"$FX/err"; rc=$?
  assert_eq "$rc" "$want" "worktree mm、分支的卡 ${c}: $(cat "$FX/err")"
  [ "$want" = 0 ] || grep -q "分支推出 ${c}，pane 的卡是 mm" "$FX/err" || fail "stderr 要寫兩個卡名（${c}）: $(cat "$FX/err")"
  git -C "$WM" reset -q --hard
done

# --- dispatch worktree（<top>/.claude/worktrees/<名>）裡不看環境變數，一律照卡判斷 ---
mk_change "$R" c; printf '## 1. x\n\n- [ ] 1.1 a\n' > "$R/openspec/changes/c/tasks.md"
git -C "$R" checkout -q feat/card/mikaela
WC="$R/.claude/worktrees/c"; git -C "$R" worktree add -q "$WC" feat/c/mikaela
wc_commit() { # <預期退出碼> <訊息> <env 參數…>
  local want="$1" msg="$2"; shift 2
  n=$((n + 1)); echo "$n" > "$WC/f.txt"; git -C "$WC" add f.txt
  ( cd "$WC" && env "$@" git commit -q -m "$msg" ) 2>"$FX/err"; rc=$?
  assert_eq "$rc" "$want" "dispatch worktree 裡 env $* 「${msg}」: $(cat "$FX/err")"
  [ "$rc" = 0 ] || git -C "$WC" reset -q --hard
}
wc_commit 1 'feat: x' -u CLAUDECODE -u OPSX_CARD
grep -q 'opsx commit 閘門' "$FX/err" || fail "擋下時 stderr 要含閘門: $(cat "$FX/err")"
wc_commit 1 'feat: x' -u OPSX_CARD CLAUDECODE=0
wc_commit 0 'chore: x [no-change]' -u CLAUDECODE -u OPSX_CARD
git -C "$WC" checkout -q -b wcside; echo s > "$WC/ws.txt"; git -C "$WC" add ws.txt; git -C "$WC" commit -q -m 'side [no-change]'
git -C "$WC" checkout -q feat/c/mikaela; echo m > "$WC/wm.txt"; git -C "$WC" add wm.txt; git -C "$WC" commit -q -m 'main [no-change]'
( cd "$WC" && env -u CLAUDECODE -u OPSX_CARD git merge -q --no-commit wcside ) 2>"$FX/err" || fail "merge --no-commit 失敗: $(cat "$FX/err")"
( cd "$WC" && env -u CLAUDECODE -u OPSX_CARD git commit -q -m 'Merge branch main' ) 2>"$FX/err"; assert_eq "$?" 0 "merge 進行中照舊不判斷: $(cat "$FX/err")"
# dispatch worktree 外：主 checkout 在卡 c 的分支上、沒有環境變數，照舊放行
git -C "$WC" checkout -q --detach
git -C "$R" checkout -q feat/c/mikaela; stage "$R"
( cd "$R" && env -u CLAUDECODE -u OPSX_CARD git commit -q -m 'feat: x' ) 2>"$FX/err"; assert_eq "$?" 0 "dispatch worktree 外沒有環境變數照舊放行: $(cat "$FX/err")"
echo ok
