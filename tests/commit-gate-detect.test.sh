#!/usr/bin/env bash
# commit 閘門認得 git 全域選項（-c、--no-pager、--git-dir、多個 -C）；認不出作用目錄時 deny。
# 驗收：openspec/changes/me-20261111-1824/specs/commit-gate-detect/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

run_hook() { printf '%s' "$2" | bash "$H/$1" 2>"$FX/hook.err"; true; }
j() { python3 -I -c 'import json,sys;print(json.dumps(dict(cwd=sys.argv[1],tool_name="Bash",tool_input=json.loads(sys.argv[2]),prompt="",hook_event_name="PreToolUse")))' "$1" "$2"; }
decision() { [ -z "$1" ] && { echo allow; return; }; printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecision // .decision // "allow"'; }
reason() { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // .reason // .hookSpecificOutput.additionalContext // ""'; }

R="$(mk_repo Acmecorp-AI git@gitlab.example.com:acmecorp/Acmecorp-AI.git)"
C="$R/openspec/changes/eval-core"; mk_change "$R" eval-core
printf 'prs:\n  - name: eval-core\n    status: in-progress\n' > "$R/openspec/workplan.yaml"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
cg() { run_hook openspec-commit-gate.sh "$(j "$R" "{\"command\":$(printf '%s' "$1" | jq -Rs .)}")"; }

# tasks 全未勾、branch 對到卡：每一種 git 全域選項寫法都要擋
for c in 'git -c user.name=x commit -m fix' 'git --no-pager commit -m fix' "git --git-dir=$R/.git commit -m fix" "git --git-dir $R/.git commit -m fix" 'git -c a=b -c c=d commit -m fix' 'git -c "k=v w" commit -m fix' 'git -P commit -m fix' 'git -p commit -m fix' 'git --super-prefix x/ commit -m fix' 'git -c k=v -P commit -m fix' 'git --attr-source HEAD commit -m x'; do
  out="$(cg "$c")"; assert_eq "$(decision "$out")" deny "commit 閘門要認得：${c}｜${out}｜$(head -c 300 "$FX/hook.err")"
  reason "$out" | grep -q '還沒有任何勾' || fail "deny 要說 tasks 沒勾（${c}）: $(reason "$out")"
done

# 不是 commit 的不動作
for c in 'git -c k=v status' 'git --no-pager log' 'git -c k=v commit-tree x'; do
  out="$(cg "$c")"; assert_eq "$out" "" "非 commit 不出聲：${c}"
done

# 多個 -C 依序疊出作用目錄：session 在 main，wt 在卡的 branch 上且 tasks 已勾
git -C "$R" checkout -q -B main "$(git -C "$R" rev-list --max-parents=0 HEAD)"
git -C "$R" worktree add -q "$FX/wt" feat/eval-core/mikaela
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"
out="$(cg "git -C $FX -C wt commit -m x")"; assert_eq "$(decision "$out")" allow "兩個 -C 要疊起來: $(reason "$out")"
out="$(cg "git -C /nonexistent-opsx -C $FX/wt commit -m x")"; assert_eq "$(decision "$out")" allow "後面的絕對 -C 蓋掉前面的: $(reason "$out")"
out="$(cg "git -c k=v -C $FX/wt commit -m x")"; assert_eq "$(decision "$out")" allow "-c 在 -C 前面也要看到 -C: $(reason "$out")"
out="$(cg "git -C $FX/wt commit -m x")"; assert_eq "$(decision "$out")" allow "字面路徑照常判斷: $(reason "$out")"
out="$(cg 'git -c k=v commit -m x')"; assert_eq "$(decision "$out")" deny "session 在 main 沒有卡，-c 寫法也要擋"

# 作用目錄讀不出來：反斜線跳脫空白的 -C 路徑 deny，要求字面路徑
out="$(cg 'git -C /abs/my\ dir commit -m x')"; assert_eq "$(decision "$out")" deny "反斜線跳脫空白的 -C 路徑要 deny"
reason "$out" | grep -q '不含空白的字面路徑' || fail "deny 要說明改法: $(reason "$out")"
out="$(cg 'git --git-dir=/abs/a\ b commit -m x')"; assert_eq "$(decision "$out")" deny "反斜線跳脫空白的 --git-dir 路徑要 deny"

# command-gate-bypass：commit 實際作用的目錄。cgin <session cwd> <指令>
cgin() { run_hook openspec-commit-gate.sh "$(j "$1" "{\"command\":$(printf '%s' "$2" | jq -Rs .)}")"; }
# 連續的 cd、含 .. 的 cd、pushd 都要疊起來（wt 在卡的 branch 上且 tasks 已勾；session 在 main 的 $R）
out="$(cgin "$R" "cd $FX && cd wt && git commit -m x")"; assert_eq "$(decision "$out")" allow "兩個 cd 要疊起來: $(reason "$out")"
out="$(cgin "$R" "cd $FX/wt/.. && cd wt && git commit -m x")"; assert_eq "$(decision "$out")" allow "cd 含 .. 要疊起來: $(reason "$out")"
out="$(cgin "$R" "pushd $FX/wt && git commit -m x")"; assert_eq "$(decision "$out")" allow "pushd 要當成 cd: $(reason "$out")"
out="$(cgin "$R" "cd $FX/wt && cd $R && git commit -m x")"; assert_eq "$(decision "$out")" deny "最後 cd 回 main，要擋"
out="$(cgin "$R" 'pushd "$X" && git commit -m x')"; assert_eq "$(decision "$out")" deny "pushd 的目錄讀不出來要 deny"
# --git-dir 與 --work-tree 決定作用的 repo（session cwd 不是 repo 時也一樣）
out="$(cgin "$FX" "git --git-dir=$R/.git commit -m x")"; assert_eq "$(decision "$out")" deny "--git-dir 指到 main 上的 repo 要擋: $(reason "$out")"
# 只給 --work-tree 不改 repo：repo 還是 cwd（與 -C）的那個。cwd 不是 repo 時 git 自己會失敗，閘門不擋
out="$(cgin "$R" "git --work-tree=$FX/wt commit -m x")"; assert_eq "$(decision "$out")" deny "只給 --work-tree，repo 還是 session 在 main 的 ${R}，要擋: $(reason "$out")"
out="$(cgin "$FX" "git --work-tree=$R commit -m x")"; assert_eq "$(decision "$out")" allow "cwd 不是 repo、只給 --work-tree：git 自己會失敗，閘門不擋"
# --git-dir 與 --work-tree 並用：repo 由 --git-dir 決定；兩邊不是同一個 repo 就 deny
out="$(cgin "$FX" "git --work-tree=/tmp --git-dir=$R/.git commit -m x")"; assert_eq "$(decision "$out")" deny "work-tree 與 git-dir 不是同一個 repo 要 deny"
reason "$out" | grep -q 'work-tree' || fail "deny 要點名 work-tree: $(reason "$out")"
out="$(cgin "$FX" "git --work-tree=$R --git-dir=$R/.git commit -m x")"; assert_eq "$(decision "$out")" deny "兩邊同一個 repo（main，沒有卡）照 branch 判斷：$(reason "$out")"
reason "$out" | grep -q 'work-tree' && fail "同一個 repo 不能說 work-tree 有問題: $(reason "$out")"
out="$(cgin "$R" "git --git-dir=/abs/bare.git commit -m x")"; assert_eq "$(decision "$out")" deny "--git-dir 不是 <repo>/.git 讀不出作用的 repo，要 deny"
# popd 之後的目錄讀不出來
out="$(cgin "$R" "popd && git commit -m x")"; assert_eq "$(decision "$out")" deny "popd 之後讀不出作用的目錄，要 deny: $(reason "$out")"
reason "$out" | grep -q 'popd' || fail "deny 要點名 popd: $(reason "$out")"
out="$(cgin "$FX/wt" "echo hi && git commit -m x")"; assert_eq "$(decision "$out")" allow "對照：沒有 popd 的同一條 commit 照 branch 放行: $(reason "$out")"
# 相對的 --git-dir 與 --work-tree 照 cd 疊出來的目錄解析（同一個 repo，wt 在卡的 branch 上且 tasks 已勾）；--git-dir 結尾的 / 不擋
out="$(cgin "$FX" "git --git-dir=wt/.git --work-tree=wt commit -m x")"; assert_eq "$(decision "$out")" allow "相對路徑的 git-dir 與 work-tree 是同一個 repo: $(reason "$out")"
out="$(cgin "$R" "cd $FX && git --git-dir=wt/.git --work-tree=wt commit -m x")"; assert_eq "$(decision "$out")" allow "cd 之後的相對 git-dir 與 work-tree: $(reason "$out")"
out="$(cgin "$FX" "git --git-dir=$FX/wt/.git/ commit -m x")"; assert_eq "$(decision "$out")" allow "--git-dir 結尾的 / 不能被拒: $(reason "$out")"
# 指令位置的 \<字母> 還原：這些寫法 bash 都是 git commit，session 在 main（沒有卡）要擋
for c in '/usr/bin/g\it commit -m x' 'echo hi;g\it commit -m x' 'echo hi&&g\it commit -m x'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "反斜線切開的 git 要擋：${c}｜$(reason "$out")"
done
# 別名：在 git 設定寫入別名，之後的別名 commit 會繞過閘門，設定當下就擋（任何別名都擋；--get 這類讀取不擋）
for c in 'git config alias.ci commit' 'git config --global alias.ci commit' 'git config alias.ci "!git commit"' 'git config alias.ci "com\mit"' "git config alias.ci 'c\"\"ommit'" 'git config alias.st status'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "設別名要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '別名' || fail "deny 要說明別名: $(reason "$out")"
done
out="$(cgin "$R" 'git config --get alias.ci')"; assert_eq "$out" "" "讀別名不出聲"
out="$(cgin "$R" 'git config alias.ci')"; assert_eq "$out" "" "沒有值的 alias.<名> 只是讀，不出聲"
# 唯讀旗標只算在同一段：別的段或尾端註解帶 --list 不能關掉別名擋
for c in 'git config alias.ci commit; git config --list' 'git config alias.ci commit # --list' 'git config alias.ci commit && ls --get'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "別的段帶唯讀旗標不能關掉別名擋：${c}｜$(reason "$out")"
done
# commit 訊息只是提到別名的字樣：不是設別名，照 branch 判斷（wt 在卡的 branch、tasks 已勾）
out="$(cgin "$FX/wt" 'git commit -m "docs: never run git config alias.ci commit"')"; assert_eq "$(decision "$out")" allow "訊息提到別名字樣不能被當成設別名: $(reason "$out")"
# cd-command-position：cd、pushd 只在命令開頭算數，旗標略過，沒有參數讀不出目錄（$R 在 main，$FX/wt 在卡的 branch、tasks 已勾）
for c in "cd -P $R && git commit -m x" "cd -- $R && git commit -m x" "cd -L $R && git commit -m x" 'pushd && git commit -m x' 'cd && git commit -m x'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "cd 的旗標或沒有參數：${c}｜$(reason "$out")"
done
for c in "cd -P $FX/wt && git commit -m x" "cd -L -- $FX/wt ; git commit -m x" "cd $FX/wt && git commit -m x" "git status; cd $FX/wt && git commit -m x"; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" allow "命令開頭的 cd 照後面的目錄判：${c}｜$(reason "$out")"
done
for c in "echo cd $R; git commit -m x" "git log --grep cd $R; git commit -m x"; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "參數位置的 cd 不算：${c}｜$(reason "$out")"
done
out="$(cgin "$R" "echo cd $FX/wt; git commit -m x")"; assert_eq "$(decision "$out")" deny "echo 的 cd 不能把目標換到卡的 worktree: $(reason "$out")"
# CDPATH 讓相對 cd 的目錄讀不出來：commit 前面有 CDPATH 賦值就擋
for c in "CDPATH=$FX cd wt && git commit -m x" "export CDPATH=$FX; cd wt && git commit -m x" "env CDPATH=$FX git commit -m x"; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "CDPATH 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q 'CDPATH' || fail "deny 要點名 CDPATH: $(reason "$out")"
done
N="$FX/nowp"; mkdir -p "$N/sub"; git -C "$N" init -q
out="$(cgin "$N" 'CDPATH=/x cd sub && git commit -m x')"; [ "$(decision "$out")" != deny ] || fail "沒有 workplan 的 repo 不因 CDPATH 被擋: $(reason "$out")"
# every-commit-checked：兩個以上 git commit 就 deny，訊息請分成兩個 Bash 呼叫
for c in "git commit -m a; git -C $R commit -m b" "git commit -m a; cd $R && git commit -m b" "git commit -m a && git commit --amend -m b"; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "兩個 commit 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '兩個 Bash 呼叫' || fail "deny 要請分成兩個 Bash 呼叫: $(reason "$out")"
done
out="$(cgin "$R" "git -C $FX/wt commit -m a; git commit -m b")"; assert_eq "$(decision "$out")" deny "兩個 commit 要擋（session 在 main）: $(reason "$out")"
out="$(cgin "$R" "git commit -m '[no-change] a' && git commit -m b")"; assert_eq "$(decision "$out")" deny "第一個 commit 帶 [no-change]，第二個照擋: $(reason "$out")"
reason "$out" | grep -q '兩個 Bash 呼叫' || fail "deny 要請分成兩個 Bash 呼叫: $(reason "$out")"
for c in 'git add f && git commit -m x' 'git commit -m "fix git commit message"' 'git commit-tree x && git commit -m y'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "一個 commit 照常判：${c}｜$(reason "$out")"
done
out="$(cgin "$N" 'git commit -m a; git commit -m b')"; [ "$(decision "$out")" != deny ] || fail "沒有 workplan 的 repo 不因多個 commit 被擋: $(reason "$out")"
# alias-env-bypass：帶路徑的 git、--config-env、GIT_CONFIG_* 賦值都當別名寫入擋
for c in '/usr/bin/git config alias.ci commit' 'FOO=commit git --config-env alias.ci=FOO ci -m x' 'git --config-env=alias.ci=FOO ci -m x' 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x' "GIT_CONFIG_PARAMETERS=\"'alias.ci'='commit'\" git ci -m x" 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=a git status'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "別名寫入要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '別名' || fail "deny 要說別名: $(reason "$out")"
done
for c in '/usr/bin/git config --get alias.ci' 'git log --oneline'; do
  out="$(cgin "$R" "$c")"; [ "$(decision "$out")" != deny ] || fail "讀別名不擋：${c}｜$(reason "$out")"
done
out="$(cgin "$N" 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x')"; [ "$(decision "$out")" != deny ] || fail "沒有 workplan 的 repo 不因 GIT_CONFIG_* 被擋: $(reason "$out")"
# subshell-gitdir：子程序裡有 cd 就擋，GIT_DIR 這組環境變數就擋
for c in "cd $R && (cd $N) && git commit -m x" "echo \$(cd /tmp) && git commit -m x" 'bash -c "cd /tmp" ; git commit -m x' 'eval "cd /tmp"; git commit -m x' 'echo `cd /tmp`; git commit -m x'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "子程序裡的 cd 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q 'git -C' || fail "deny 要說改法 git -C: $(reason "$out")"
done
out="$(cgin "$N" "cd $R && (cd $N) && git commit -m x")"; assert_eq "$(decision "$out")" deny "session 在 N：外層 cd 到 R，括號裡的 cd 不算: $(reason "$out")"
reason "$out" | grep -q 'git -C' || fail "deny 要說改法 git -C: $(reason "$out")"
# 從卡的 worktree 跑：沒有這條規則就會 allow，所以刪掉 env_re 會變紅
for p in "GIT_DIR|GIT_DIR=$R/.git git commit -m x" "GIT_WORK_TREE|export GIT_WORK_TREE=$R; git commit -m x" "GIT_COMMON_DIR|env GIT_COMMON_DIR=$R/.git git commit -m x" "GIT_DIR|declare -x GIT_DIR=$R/.git; git commit -m x"; do
  c="${p#*|}"; out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "git 目錄環境變數要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q "${p%%|*}" || fail "deny 要點名 ${p%%|*}: $(reason "$out")"
done
# gate-env-cmdpos：只有命令位置的賦值算設了變數，別的命令參數裡的同樣字樣不算
for c in "echo GIT_DIR=$R/.git; git commit -m x" 'echo CDPATH=/tmp; git commit -m x' "printf '%s\n' GIT_WORK_TREE=$R && git commit -m x" 'grep GIT_COMMON_DIR= f; git commit -m x'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "參數裡的賦值不算設變數：${c}｜$(reason "$out")"
done
for p in "CDPATH|CDPATH=/tmp cd $FX/wt && git commit -m x" "GIT_DIR|echo hi; GIT_DIR=$R/.git git commit -m x"; do
  c="${p#*|}"; out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "命令位置的賦值照擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q "${p%%|*}" || fail "deny 要點名 ${p%%|*}: $(reason "$out")"
done
out="$(cgin "$N" 'git commit -m x')"; [ "$(decision "$out")" != deny ] || fail "沒有子程序照常判: $(reason "$out")"
out="$(cgin "$FX/wt" 'git add $(git ls-files -m) && git commit -m x')"; assert_eq "$(decision "$out")" allow "有 \$( ) 沒有 cd 照常判: $(reason "$out")"
# review R1.1：cd 後面接重導向、前綴關鍵字、管線或背景時，作用目錄照樣讀得出來或擋下
for c in "cd $R 2>/dev/null && git commit -m x" "cd $R > /dev/null; git commit -m x" "command cd $R && git commit -m x" "if true; then cd $R; git commit -m x; fi" "builtin cd $R && git commit -m x"; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "cd 到 main 的寫法不能放行：${c}｜$(reason "$out")"
done
for c in "cd $FX/wt & git commit -m x" "cd $FX/wt | git commit -m x" "echo a | cd $FX/wt && git commit -m x"; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "背景或管線裡的 cd 不改目前目錄：${c}｜$(reason "$out")"
done
for c in "cd $FX/wt 2>/dev/null && git commit -m x" "cd $FX/wt 2>&1 && git commit -m x" "cd $FX/wt > /dev/null; git commit -m x"; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" allow "有重導向的 cd 照後面的目錄判：${c}｜$(reason "$out")"
done
# review R1.2：commit 訊息裡的括號、cd、commit 字樣不是子程序
for c in "cd $FX/wt && git commit -m \"fix(scope): x\"" 'git commit -m "feat(gate): cd into repo before commit"' $'git commit -m "$(cat <<\'EOF\'\nfix: cd (x) before commit\nEOF\n)"'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "訊息文字不算子程序：${c}｜$(reason "$out")"
done
# review R1.3：只是搜尋這些字串不是寫別名；\git 的寫法照擋
for c in 'grep -rn GIT_CONFIG_COUNT= hooks' 'echo --config-env'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "沒有 git 的指令不算別名寫入：${c}｜$(reason "$out")"
done
out="$(cgin "$R" '\git config alias.ci commit')"; assert_eq "$(decision "$out")" deny "\\git 寫別名要擋: $(reason "$out")"
# review R2.1：子程序判斷看原文，各種 shell 的 -c 與雙引號裡的 $( ) 都算
for c in 'echo "$(cd /tmp)" && git commit -m x' "sh -c 'cd /tmp'; git commit -m x" "bash -lc \"cd $FX/wt\"; git commit -m x" "zsh -c 'cd /tmp'; git commit -m x"; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "子程序裡的 cd 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q 'git -C' || fail "deny 要說改法 git -C: $(reason "$out")"
done
# review R2.2：第一個 commit 的目標不是 workplan 的 repo，第二個 commit 也要被看到
for c in 'git -C /tmp commit -m a; git commit -m b' "git -C $N commit -m a; git commit -m b"; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "第一個 commit 在別的 repo 也要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '兩個 Bash 呼叫' || fail "deny 要請分成兩個 Bash 呼叫: $(reason "$out")"
done
# review R2.3：cd 緊接重導向、case 分支裡的 cd
for c in "cd $R>/dev/null && git commit -m x" "case a in *) cd $R;; esac; git commit -m x"; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "cd 到 main 的寫法不能放行：${c}｜$(reason "$out")"
done
out="$(cgin "$R" "cd $FX/wt>/dev/null && git commit -m x")"; assert_eq "$(decision "$out")" allow "緊接重導向的 cd 照後面的目錄判: $(reason "$out")"
# review R2.4：GIT_CONFIG_* 只在同一個指令有 git 或用 export 這類指令設定時算；env 旗標、typeset 前綴認得
for c in 'GIT_CONFIG_COUNT=0 pnpm test' 'env GIT_CONFIG_COUNT=0 pnpm test'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "沒有 git 的指令不算別名寫入：${c}｜$(reason "$out")"
done
# design D6：裸名 export 要整條指令有 git 才算別名寫入（有 workplan 的 repo）
for c in 'export GIT_CONFIG_COUNT' 'export FOO GIT_CONFIG_COUNT GIT_CONFIG_KEY_0' 'declare -x GIT_CONFIG_GLOBAL; echo done'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" allow "沒有 git 的裸名 export 要放行：${c}｜$(reason "$out")"
done
for c in 'env -i GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x' 'typeset -x GIT_CONFIG_COUNT=1; git ci -m x' 'export GIT_CONFIG_COUNT=1; git ci -m x' \
  'GIT_CONFIG_COUNT=1; export GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0; git ci -m x' 'export FOO GIT_CONFIG_COUNT; git ci -m x' \
  'declare -x GIT_CONFIG_COUNT; git ci -m x' 'export GIT_CONFIG_COUNT&& git ci -m x' \
  'export GIT_CONFIG_COUNT+=1; git commit -m x' 'FOO=1 GIT_CONFIG_COUNT+=1 git ci -m x' 'declare -x GIT_CONFIG_KEY_0+=x; git ci -m x'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "GIT_CONFIG_* 設別名要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '別名' || fail "deny 要說別名: $(reason "$out")"
done
out="$(cgin "$N" "(cd $N) && git commit -m x")"; [ "$(decision "$out")" != deny ] || fail "作用的 repo 沒有 workplan，不擋: $(reason "$out")"
out="$(cgin "$N" "GIT_DIR=$N/.git git commit -m x")"; [ "$(decision "$out")" != deny ] || fail "沒有 workplan 時 GIT_DIR 不擋: $(reason "$out")"
# 相對路徑的 git 與後接分隔符的 commit 都算 commit（$R 在 main，沒有卡）
for c in './git commit -m x' 'bin/git commit -m x' 'git commit; echo x' 'git commit;echo x' 'git commit&& echo x' '(git commit)' 'echo $(( ((1)) <<3 )); git commit -m x' $'echo $((\n1 <<3 )); git commit -m x'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "要認得是 commit：${c}｜$(reason "$out")"
done
out="$(cgin "$FX/wt" './git commit -m x')"; assert_eq "$(decision "$out")" allow "./git 照卡的 worktree 判: $(reason "$out")"
for p in "$N|bin/git commit -m x" "$R|git commit-tree x; echo y" "$R|./gitk; echo commit"; do
  c="${p#*|}"; out="$(cgin "${p%%|*}" "$c")"; assert_eq "$(decision "$out")" allow "不該擋：${c}｜$(reason "$out")"
done
# 別名寫入的其他寫法：相對路徑、大小寫、include、設定檔變數、env 帶值選項、一次性別名的 -C
# 一次性的 -c 當成 commit 判（R 在 main，原因是對不到卡）；寫進設定或環境變數的當別名寫入
for p in "別名|$R|bin/git config alias.ci commit" "別名|$R|./git config alias.ci commit" "對不到|$R|git -c ALIAS.ci=commit ci -m x" "別名|$R|git config Alias.ci commit" "別名|$R|GIT_CONFIG_GLOBAL=/tmp/g git ci -m x" "別名|$R|GIT_CONFIG_SYSTEM=/tmp/g git ci -m x" "對不到|$R|git -c include.path=/tmp/g ci -m x" "別名|$R|git config includeIf.gitdir:/x/.path /tmp/g" "別名|$R|env -u HOME GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci" "對不到|$N|git -c alias.ci=commit -C $R ci -m x" "對不到|$N|git -C $R -c alias.ci=commit ci -m x"; do
  k="${p%%|*}"; p="${p#*|}"; c="${p#*|}"; out="$(cgin "${p%%|*}" "$c")"; assert_eq "$(decision "$out")" deny "別名寫入要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q "$k" || fail "deny 要提到 ${k}（${c}）: $(reason "$out")"
done
for p in "$R|git config --get Alias.ci" "$R|git config --get include.path" "$N|git -c alias.ci=commit -C $N ci -m x"; do
  c="${p#*|}"; out="$(cgin "${p%%|*}" "$c")"; [ "$(decision "$out")" != deny ] || fail "不該擋：${c}｜$(reason "$out")"
done
# [no-change] 只認那個 git commit 自己的參數
for c in "git log --grep='[no-change]'; git commit -m x" "git commit -m x; echo '[no-change]'" 'echo [no-change] && git commit -m x' "git commit -m x | tee '[no-change]'" "git commit;echo '[no-change]'" "git commit -m x && echo '[no-change]'" $'git commit -m x\necho [no-change]' "echo 'git commit [no-change]'; git commit -m x" 'git commit -m x # [no-change]' $'git commit -m wip <<EOF\n[no-change]\nEOF' $'git commit -F - <<-EOF\n\tfix: x\n\tEOF\necho [no-change]' $'git commit -F - <<EOF\nx\nEOF\necho <<EOF\n[no-change]\nEOF' "git -c alias.ci=commit ci -m '[no-change] x'"; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "別的命令裡的 [no-change] 不算：${c}｜$(reason "$out")"
  reason "$out" | grep -q '對不到' || fail "deny 要說 branch 對不到卡（${c}）: $(reason "$out")"
done
out="$(cgin "$R" $'git commit -F - <<\'EOF\'\nx\nEOF\necho [no-change]')"; assert_eq "$(decision "$out")" deny "heredoc 結束之後的 [no-change] 不算: $(reason "$out")"
for c in "git commit -m 'docs [no-change]'" 'git commit -m "chore [no-change]"' 'git commit -m "a; b [no-change]"' "git add f && git commit -m '[no-change] x'" $'git commit -F - <<\'EOF\'\n[no-change] x\nEOF' $'git commit -F - <<EOF\nfix: y\n\n[no-change]\nEOF' $'git commit -m "$(cat <<\'EOF\'\nfix: 27" monitor\n\n[no-change]\nEOF\n)"' $'git commit -F - <<-EOF\n\t[no-change] docs\n\tEOF' $'git commit -F - <<\\EOF\n[no-change] x\nEOF' $'git commit -F - <<"EOF"\n[no-change] x\nEOF' $'git commit -F - <<\'EOF\' && git push\n[no-change] chore\nEOF' $'git commit --file=- <<E\nfix: y\nExplained: [no-change]\nE'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" allow "commit 訊息裡的 [no-change] 放行：${c}｜$(reason "$out")"
  reason "$out" | grep -q 'bypass.log' || fail "放行要提到 bypass.log（${c}）: $(reason "$out")"
done
# 寫檔 heredoc 與 opsx answer 裡的 [no-change] 不打開逃生口
for c in $'cat > f <<\'EOF\'\n[no-change]\nEOF\ngit commit -m x' "opsx answer c '[no-change]' && git commit -m x" $'tee f <<EOF\n[no-change]\nEOF\ngit commit -m x' $'cat >> f <<-\'EOF\'\n\t[no-change]\n\tEOF\ngit commit -m x' 'git commit -m x && opsx answer c --gate g "[no-change]"' $'cat > f <<\'EOF\'\ngit commit -m \'[no-change]\'\nEOF\ngit commit -m x'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "寫檔或回 gate 的 [no-change] 不算：${c}｜$(reason "$out")"
  reason "$out" | grep -q '對不到' || fail "deny 要說 branch 對不到卡（${c}）: $(reason "$out")"
done
for c in $'cat > f <<\'EOF\'\nhello\nEOF\ngit commit -m \'[no-change] x\'' "opsx answer c 'ok' && git commit -m \"chore [no-change]\"" $'git commit -m "$(cat <<\'EOF\'\n[no-change] x\nEOF\n)"' $'cat > f <<\'EOF\'\n[no-change]\nEOF\ngit commit -F - <<\'EOF\'\n[no-change] x\nEOF'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" allow "旁邊有寫檔或回 gate，訊息裡的 [no-change] 放行：${c}｜$(reason "$out")"
  reason "$out" | grep -q 'bypass.log' || fail "放行要提到 bypass.log（${c}）: $(reason "$out")"
done
# opsx answer 下一行的 commit 訊息照算；bash 讀成 heredoc 資料的假 commit 訊息不算（反斜線續行讓 perl 與 bash 對 heredoc 結尾的判斷不同）
out="$(cgin "$R" $'opsx answer c --grant push\ngit commit -m \'[no-change] x\'')"; assert_eq "$(decision "$out")" allow "opsx answer 下一行 commit 的 [no-change] 放行: $(reason "$out")"
reason "$out" | grep -q 'bypass.log' || fail "opsx answer 下一行的放行要提到 bypass.log: $(reason "$out")"
out="$(cgin "$R" $'cat > f <<EOF\na\\\nEOF\ngit commit -m \'[no-change] x\'\nEOF\ngit commit -m real')"; assert_eq "$(decision "$out")" deny "續行 heredoc 裡的假 commit 訊息不算: $(reason "$out")"
# -F 檔案的內容不算；-F - 的 heredoc 照算
printf '[no-change] x' > "$R/msg.txt"
out="$(cgin "$R" 'git commit -F msg.txt')"; assert_eq "$(decision "$out")" deny "-F 檔案裡的 [no-change] 不算: $(reason "$out")"
reason "$out" | grep -q '對不到' || fail "-F 檔案的 deny 要說 branch 對不到卡: $(reason "$out")"
out="$(cgin "$R" $'git commit -F - <<\'EOF\'\n[no-change] x\nEOF')"; assert_eq "$(decision "$out")" allow "-F - 的 heredoc 裡的 [no-change] 放行: $(reason "$out")"
reason "$out" | grep -q 'bypass.log' || fail "-F - 放行要提到 bypass.log: $(reason "$out")"
# 計數用的 perl 失敗：deny 並點名 perl，不當成沒有標記往下判
mkdir -p "$FX/noperl-l3"
printf '#!/usr/bin/env bash\ncase "$1" in *cmd-containers.pl) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v perl)" > "$FX/noperl-l3/perl"; chmod +x "$FX/noperl-l3/perl"
out="$(PATH="$FX/noperl-l3:$PATH" cgin "$R" "git commit -m '[no-change] x'")"; assert_eq "$(decision "$out")" deny "計數的 perl 失敗要 deny: $(reason "$out")"
reason "$out" | grep -q 'perl' || fail "計數失敗的 deny 要提到 perl: $(reason "$out")"
# env -C、env --chdir 照 git -C 算；command -- cd、builtin -- cd 照 cd 算
for c in "env -C $R git commit -m x" "env --chdir=$R git commit -m x" "env --chdir $R git commit -m x" "env -i -C $R git commit -m x" "command -- cd $R && git commit -m x" "builtin -- cd $R && git commit -m x"; do
  out="$(cgin "$N" "$c")"; assert_eq "$(decision "$out")" deny "改目錄到 R 要照 R 判：${c}｜$(reason "$out")"
done
for c in "env -C $FX/wt git commit -m x" "command -- cd $FX/wt && git commit -m x" "env -C $N git commit -m x"; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" allow "改目錄到卡或 N 照那裡判：${c}｜$(reason "$out")"
done
# env -C 只對同一個命令的 git 生效：換行之後的 git commit 不受前一行的 env -C 影響
out="$(cgin "$R" "env -C $N true"$'\n'"git commit -m x")"; assert_eq "$(decision "$out")" deny "前一行的 env -C 不改這個 commit 的目錄: $(reason "$out")"
out="$(cgin "$FX/wt" "env -C $R true"$'\n'"git commit -m x")"; assert_eq "$(decision "$out")" allow "前一行的 env -C 不改這個 commit 的目錄（卡的 worktree）: $(reason "$out")"# 環境變數指到有 workplan 的 repo：session 沒有 workplan 也擋
for p in "GIT_DIR|GIT_DIR=$R/.git git commit -m x" "CDPATH|CDPATH=$FX cd Acmecorp-AI && git commit -m x" "GIT_DIR|cd $FX && GIT_DIR=Acmecorp-AI/.git git commit -m x" "GIT_COMMON_DIR|env GIT_COMMON_DIR=$R/.git git commit -m x" "CDPATH|CDPATH=/nonexistent-opsx:$FX cd Acmecorp-AI && git commit -m x"; do
  c="${p#*|}"; out="$(cgin "$N" "$c")"; assert_eq "$(decision "$out")" deny "變數指到 R 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q "${p%%|*}" || fail "deny 要點名 ${p%%|*}: $(reason "$out")"
done
for c in 'GIT_DIR=$X git commit -m x' "CDPATH=$FX cd $N && git commit -m x"; do
  out="$(cgin "$N" "$c")"; [ "$(decision "$out")" != deny ] || fail "指到 N 或讀不出來不擋：${c}｜$(reason "$out")"
done
# 加引號的 commit：子程序判斷照樣生效
for c in "(cd $R; git \"commit\" -m x)" "(cd $R; git 'commit' -m x)" "(cd $R && /usr/bin/git \"commit\" -m x)"; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "子程序裡 cd 之後加引號的 commit 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q 'git -C' || fail "deny 要說改法 git -C: $(reason "$out")"
done
for p in "$FX/wt|git \"commit\" -m x" "$N|(cd $N; git \"commit\" -m x)" "$FX/wt|git \"commit\" -m \"(cd x)\""; do
  c="${p#*|}"; out="$(cgin "${p%%|*}" "$c")"; assert_eq "$(decision "$out")" allow "不該擋：${c}｜$(reason "$out")"
done
# 一次性別名 commit 跟一般 commit 一樣：前面子程序裡的 cd 要擋
# 驗收：openspec/changes/agent-20261123-0958/specs/commit-gate-detect/spec.md
for c in 'bash -c "cd /tmp"; git -c alias.ci=commit ci -m x' "sh -c 'cd /tmp'; git -c alias.ci=commit ci -m x" '(cd /tmp); git -c alias.ci=commit ci -m x' 'eval "cd /tmp"; git -c alias.ci=commit ci -m x' 'bash -c "cd /tmp"; git -c "alias.ci=commit" ci -m x'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "別名 commit 前面子程序的 cd 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q 'git -C' || fail "deny 要說改法 git -C（${c}）: $(reason "$out")"
done
# 一般 commit 與別名 commit 合計兩個以上要擋；同一個 git 同時比中兩種寫法只算一個
for c in 'git -C /tmp -c alias.ci=commit ci -m a; git -c alias.ci=commit ci -m b' 'git -C /tmp -c alias.ci=commit ci -m a; git commit -m b' 'git -C /tmp commit -m a; git -c alias.ci=commit ci -m b'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "兩個 commit 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '兩個 Bash 呼叫' || fail "deny 要說分成兩個 Bash 呼叫（${c}）: $(reason "$out")"
done
for p in "allow|$FX/wt|git -c alias.ci=commit ci -m x" "deny|$R|git -c alias.ci=commit ci -m x" "allow|$FX/wt|git add \$(git ls-files -m) && git -c alias.ci=commit ci -m x" "allow|$FX/wt|git -c alias.ci=commit commit -m x"; do
  want="${p%%|*}"; p="${p#*|}"; c="${p#*|}"; out="$(cgin "${p%%|*}" "$c")"
  assert_eq "$(decision "$out")" "$want" "單一別名 commit 照目錄判：${c}｜$(reason "$out")"
  reason "$out" | grep -q '兩個 Bash 呼叫' && fail "單一 commit 不能算成兩個（${c}）: $(reason "$out")"
done
# 引號裡提到 git -c alias. 不能讓後面子程序裡的 cd 被跳過
out="$(cgin "$R" "echo \"git -c alias.x\"; bash -c \"cd $FX/wt\"; git commit -m x")"; assert_eq "$(decision "$out")" deny "引號裡的別名字樣不能蓋掉子程序 cd: $(reason "$out")"
reason "$out" | grep -q 'git -C' || fail "deny 要說改法 git -C: $(reason "$out")"
# 換行分開的兩個 commit 也算兩個；非 commit 的一次性別名照算一個 commit（D6）
for p in "$R|git -C /tmp -c alias.ci=commit ci -m a"$'\n'"git -c alias.ci=commit ci -m b" "$R|git commit -m a"$'\n'"git -c alias.ci=commit ci -m b" "$FX/wt|git -c alias.st=status st; git commit -m x" "$FX/wt|git commit -m x && git -c alias.st=status st"; do
  c="${p#*|}"; out="$(cgin "${p%%|*}" "$c")"; assert_eq "$(decision "$out")" deny "兩個 commit 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '兩個 Bash 呼叫' || fail "deny 要說分成兩個 Bash 呼叫（${c}）: $(reason "$out")"
done
# commit 自己的訊息裡提到 git commit、(、cd 不算子程序 cd
for c in 'git commit -m "fix(scope): cd and git commit flow"' $'git commit -m "$(cat <<\'EOF\'\nfix(gate): cd before git commit runs\nEOF\n)"' $'git commit -F - <<\'EOF\'\nfix(gate): cd before git commit\nEOF' 'git commit -m "fix(x): cd then git -c alias.ci=commit ci"'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "訊息裡的字樣不算子程序 cd：${c}｜$(reason "$out")"
done
# 一次性 include.path 加一個 commit 照兩個 commit 擋（D7）
out="$(cgin "$FX/wt" 'git -c include.path=/x status && git commit -m y')"; assert_eq "$(decision "$out")" deny "include.path 加一個 commit 要擋: $(reason "$out")"
reason "$out" | grep -q '兩個 Bash 呼叫' || fail "deny 要說分成兩個 Bash 呼叫: $(reason "$out")"
# command -p（可重複、合寫）、command --、command -p --、builtin -- 之後是命令位置
for pre in 'command -p' 'command -p --' 'command --' 'builtin --' 'command -pp' 'command -p -p'; do
  c="$pre cd $R && git commit -m x"; out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "前綴之後的 cd 要照目錄判：${c}｜$(reason "$out")"
done
for pre in 'command -p' 'builtin --'; do
  c="$pre cd $FX/wt && git commit -m x"; out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" allow "前綴之後 cd 到卡的 worktree 放行：${c}｜$(reason "$out")"
done
for pre in 'command -p' 'command --' 'builtin --'; do
  c="$pre export GIT_CONFIG_COUNT=1; git ci -m x"; out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "前綴之後設 GIT_CONFIG_* 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '別名' || fail "deny 要提到別名（${c}）: $(reason "$out")"
done
# command -v、-V 只印描述，後面的 cd 不切目錄
for pre in 'command -v' 'command -V' 'command -pv'; do
  c="$pre cd $R && git commit -m x"; out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "command -v 後面的 cd 不算：${c}｜$(reason "$out")"
done
# NAME+=值 前綴之後的 GIT_CONFIG_* 也算別名寫入
# 驗收：openspec/changes/guard-escape-fixes/specs/guard-git-alias/spec.md
out="$(cgin "$FX/wt" 'FOO+=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.ci GIT_CONFIG_VALUE_0=commit git ci -m x')"
assert_eq "$(decision "$out")" deny "+= 前綴後的設定注入要擋: $(reason "$out")"
reason "$out" | grep -q '別名' || fail "deny 要提到別名: $(reason "$out")"

# 驗收：openspec/changes/opsx-runtime-fixes/specs/commit-gate-spellings/spec.md
sg() { run_hook security-guard.sh "$(j "$1" "{\"command\":$(printf '%s' "$2" | jq -Rs .)}")"; }
untick() { printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/tasks.md"; }
tick() { printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"; }
# 設定裡既有的別名：展開是 commit 的照 commit 檢查（wt 在卡的 branch，tasks 沒勾要擋）；展開不是 commit 的不出聲
git -C "$R" config alias.ci commit
git -C "$R" config alias.st status
git -C "$R" config alias.sci '!git commit -v'
git -C "$R" config alias.c2 'ci --amend'
# 別名值以全域選項開頭（使用者 2026-12-23 題 8A）：跳過 -C、-c 與它們的值、--no-pager 這類旗標再看子命令
git -C "$R" config alias.cc '-C . commit'
git -C "$R" config alias.cv '-c core.x=y commit -v'
git -C "$R" config alias.cn '--no-pager --git-dir=.git commit'
git -C "$R" config alias.sl '-C . status'
untick
for c in 'git ci -m "x"' 'git sci' 'git c2' "git -C $FX/wt ci -m x" 'git --no-pager ci -m x' 'git>/dev/null ci -m x' 'git 2>/dev/null ci -m x' \
  'git cc -m x' 'git cv' 'git cn -m x'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "別名 commit 要檢查：${c}｜$(reason "$out")"
  reason "$out" | grep -q '還沒有任何勾' || fail "deny 要說 tasks 沒勾（${c}）: $(reason "$out")"
done
for c in 'git st' 'git -c k=v st' 'git log' 'git nosuchalias' 'git sl'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$out" "" "別名不是 commit 不出聲：${c}"
done
tick
out="$(cgin "$FX/wt" 'git ci -m x')"; assert_eq "$(decision "$out")" allow "tasks 有勾，別名 commit 照 branch 放行: $(reason "$out")"
out="$(cgin "$R" 'git ci -m x')"; assert_eq "$(decision "$out")" deny "session 在 main，別名 commit 要擋: $(reason "$out")"
reason "$out" | grep -q '對不到' || fail "deny 要說 branch 對不到卡: $(reason "$out")"
# git 後面接重導向再接 commit 也是 commit
for c in 'git>/dev/null commit -m x' 'git 2>/dev/null commit -m x' 'git >/dev/null -C . commit -m x'; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" deny "重導向之後的 commit 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '對不到' || fail "deny 要說 branch 對不到卡（${c}）: $(reason "$out")"
done
out="$(cgin "$R" "git>/dev/null -C $FX/wt commit -m x")"; assert_eq "$(decision "$out")" allow "重導向之後的 -C 照樣算: $(reason "$out")"
# 換目錄寫法：chdir、cd -q、cd -s 用換過去的目錄對卡
for c in "chdir $FX/wt && git commit -m x" "cd -q $FX/wt && git commit -m x" "cd -s $FX/wt && git commit -m x" "pushd -q $FX/wt && git commit -m x"; do
  out="$(cgin "$R" "$c")"; assert_eq "$(decision "$out")" allow "換到卡的 worktree 照那裡判：${c}｜$(reason "$out")"
done
for c in "chdir $R && git commit -m x" "cd -q $R && git commit -m x" "cd -s $R && git commit -m x"; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "換到 main 要照 main 判：${c}｜$(reason "$out")"
done
for c in 'chdir && git commit -m x' 'cd -q && git commit -m x'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "沒有參數的換目錄讀不出來：${c}｜$(reason "$out")"
done
out="$(cgin "$R" 'bash -c "chdir /tmp"; git commit -m x')"; assert_eq "$(decision "$out")" deny "子程序裡的 chdir 要擋: $(reason "$out")"
reason "$out" | grep -q 'git -C' || fail "deny 要說改法 git -C: $(reason "$out")"
out="$(cgin "$FX/wt" 'git commit -m x')"; assert_eq "$(decision "$out")" allow "沒換目錄用目前目錄對卡: $(reason "$out")"
# 設定參數名後接重導向、git 後接重導向或反引號、x=1 export 前綴：commit 閘門與 security-guard 都當設定注入
for c in 'export GIT_CONFIG_PARAMETERS>/dev/null; git ci -m x' 'export GIT_CONFIG_COUNT<x; git ci -m x' 'export GIT_CONFIG_COUNT; git>/dev/null ci -m x' \
  'export GIT_CONFIG_COUNT; git<x ci -m x' 'export GIT_CONFIG_COUNT; echo `git`' 'x=1 export GIT_CONFIG_COUNT; git ci -m x' 'x=1 y=2 export GIT_CONFIG_COUNT=1; git ci -m x' \
  'x=1 declare -x GIT_CONFIG_KEY_0; git ci -m x'; do
  out="$(cgin "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "commit 閘門要認成 git：${c}｜$(reason "$out")"
  reason "$out" | grep -q '別名' || fail "deny 要說別名（${c}）: $(reason "$out")"
  out="$(sg "$FX/wt" "$c")"; assert_eq "$(decision "$out")" deny "security-guard 要認成 git：${c}｜$(reason "$out")"
  reason "$out" | grep -q 'config injection' || fail "security-guard 要說設定注入（${c}）: $(reason "$out")"
done
# 名字裡含 git 的其他指令與檔名不算；沒有 git 字的 = 寫法維持原判
for c in 'cat .gitignore' 'git-lfs pull' 'export GIT_CONFIG_COUNT>/dev/null' 'x=1 export GIT_CONFIG_COUNT; git-lfs pull' 'export GIT_CONFIG_COUNT; cat .gitignore>/dev/null'; do
  out="$(cgin "$R" "$c")"; assert_eq "$out" "" "不是 git 不檢查：${c}"
  out="$(sg "$FX/wt" "$c")"; assert_eq "$(decision "$out")" allow "security-guard 不當 git：${c}｜$(reason "$out")"
done
out="$(cgin "$R" 'export GIT_CONFIG_COUNT=1')"; assert_eq "$(decision "$out")" deny "沒有 git 字的 = 寫法照擋: $(reason "$out")"
git -C "$R" config --remove-section alias
git -C "$R" worktree remove --force "$FX/wt"

# 驗收：openspec/changes/guard-target-repo-gaps/subs/gate-command-reading/specs/gate-command-reading/spec.md
# 既有別名照 -C、--git-dir 指到的 repo 讀：session 的 S 與目標 O 各自有卡、tasks 都沒勾
S="$(mk_repo sess)"; mk_change "$S" sess-card
O="$(mk_repo other)"; mk_change "$O" other-card
printf 'prs:\n  - name: sess-card\n    status: in-progress\n' > "$S/openspec/workplan.yaml"
printf 'prs:\n  - name: other-card\n    status: in-progress\n' > "$O/openspec/workplan.yaml"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$S/openspec/changes/sess-card/tasks.md"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$O/openspec/changes/other-card/tasks.md"
git -C "$O" config alias.ci commit
for c in "git -C $O ci -m x" "git --git-dir=$O/.git ci -m x"; do
  out="$(cgin "$S" "$c")"; assert_eq "$(decision "$out")" deny "目標 repo 的別名是 commit 要擋：${c}｜$(reason "$out")"
  reason "$out" | grep -q '還沒有任何勾' || fail "deny 要說 tasks 沒勾（${c}）: $(reason "$out")"
done
git -C "$O" config alias.ci '!git commit'
out="$(cgin "$S" "git -C $O ci -m x")"; assert_eq "$(decision "$out")" deny "目標 repo 的 shell 別名是 commit 要擋: $(reason "$out")"
git -C "$O" config --remove-section alias
out="$(cgin "$S" 'git -C "$D" ci -m x')"; assert_eq "$(decision "$out")" deny "目標目錄是變數，讀不出就當 commit: $(reason "$out")"
reason "$out" | grep -q '讀不出' || fail "deny 要說目錄讀不出: $(reason "$out")"
# review R1.9：目錄讀不出時，git 自己的腳本命令（submodule、request-pull 不在 builtins 裡）別名蓋不掉，不當 commit
for c in 'git -C "$D" submodule status' 'git -C "$D" request-pull v1 origin'; do
  out="$(cgin "$S" "$c")"; [ "$(decision "$out")" != deny ] || fail "git 的腳本命令不當成 commit：${c}｜$(reason "$out")"
done
# review R3.4：PATH 上的 git-* 不算 git 自己的命令，前面帶 PATH= 就找不到它、改跑同名別名
mkdir -p "$FX/gitfoo-bin"; printf '#!/bin/sh\n' > "$FX/gitfoo-bin/git-opsxfoo"; chmod 755 "$FX/gitfoo-bin/git-opsxfoo"
OLD_PATH="$PATH"; export PATH="$FX/gitfoo-bin:$PATH"
out="$(cgin "$S" 'PATH=/usr/bin:/bin git -C "$D" opsxfoo -m x')"; assert_eq "$(decision "$out")" deny "PATH 上的 git-* 名字讀不出目錄時當 commit: $(reason "$out")"
export PATH="$OLD_PATH"
git -C "$S" config alias.ci commit
git -C "$O" config alias.ci status
for c in "git -C $O ci" "git -C $O st"; do
  out="$(cgin "$S" "$c")"; assert_eq "$out" "" "目標 repo 的別名不是 commit 不出聲：${c}"
done
echo "commit-gate-detect ok"
