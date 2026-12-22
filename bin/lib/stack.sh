#!/usr/bin/env bash
# opsx stack <主> <子> <sha>：在主 change 的 PR 分支上 先勾主殼 tasks.md 那一項（以反引號包的子 change 名對到）再 cherry-pick 子 change 的 commit，cherry-pick 失敗就把 tasks.md 寫回原樣。
# sha 已經在 PR 分支上、不在 <remote>/main：只勾那一項，不 cherry-pick。
# 退出 0 疊好；2 拒絕（不在 PR 分支、依賴還沒疊、sha 或子 change 不對、sha 已在 <remote>/main），歷史不動；
# 3 衝突：已 cherry-pick --abort，主殼 decisions.tsv 記一行，session 在 PR 分支上自己重做這個子 change。
# 不在衝突標記上手解：subagent 的測試是在舊基底上綠的。驗收：specs/subchange-stack/spec.md。

opsx_stack() {
  [ $# -eq 3 ] || die "stack: 用法 opsx stack <主> <子> <sha>"
  local main="$1" sub="$2" sha="$3" top
  top="$(git_toplevel)"
  [ -n "$top" ] || die "stack: 不在 git repo 裡"
  local d="$top/openspec/changes/$main"
  [ -f "$d/tasks.md" ] || die "stack: 主殼沒有 tasks.md：$d"
  local branch; branch="$(wp_pr_field "$top" "$main" branch)"
  [ -n "$branch" ] || die "stack: workplan 沒有主 change $main 的 branch"
  [ "$(git_branch)" = "$branch" ] || die "stack: 要在 PR 分支 $branch 上跑，現在在 $(git_branch)"

  local deps dep missing=""
  deps="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/chain.py" deps "$top" "$main" "$sub")" || exit 2
  for dep in $deps; do
    task_line "$d/tasks.md" "$dep" '\[x\]' || missing="$missing $dep"
  done
  [ -z "$missing" ] || die "stack: $sub 依賴的子 change 還沒疊回：${missing# }"
  task_line "$d/tasks.md" "$sub" '\[ \]' || die "stack: 主殼 tasks.md 沒有未勾的「\`$sub\`」那一項；項目要寫成「- [ ] <編號> \`$sub\`：…」，子名用反引號包住"
  git cat-file -e "$sha^{commit}" 2>/dev/null || die "stack: 沒有這個 commit：$sha"

  local base has_base="" on_branch=""
  base="$(primary_remote "$top")/main"
  if git show-ref --verify --quiet "refs/remotes/$base"; then has_base=1; fi
  if [ -n "$has_base" ] && git merge-base --is-ancestor "$sha" "refs/remotes/$base"; then
    die "stack: $sha 已經在 ${base}，不是 $sub 在這支 PR 的 commit"
  fi
  if git merge-base --is-ancestor "$sha" HEAD; then
    [ -n "$has_base" ] || die "stack: $sha 已經在 $branch 上，但本機沒有 ${base}，分不出它是不是 main 的 commit；先 git fetch 再跑"
    on_branch=1
  fi
  # 已在分支上的只勾、不動工作目錄；主殼全未勾時 commit 閘門不讓人先 commit，這裡再要求乾淨就互卡
  [ -n "$on_branch" ] || [ -z "$(git status --porcelain)" ] || die "stack: $branch 有未 commit 的改動，先收乾淨再疊"

  # 先勾再 cherry-pick：git 端 commit 閘門在 cherry-pick 的 commit 當下要看到主殼已勾
  local ln; ln="$(grep -nE "^[[:space:]]*- \[ \] [0-9.]+ \`$sub\`" "$d/tasks.md" | head -n 1 | cut -d: -f1)"
  flip_task "$d/tasks.md" "$ln" ' ' x || die "stack: 勾 $d/tasks.md 失敗，檔案沒動（上面有原因）"
  if [ -n "$on_branch" ]; then
    say "stack: ${sub} 的 ${sha} 已經在 ${branch} 上，沒有 cherry-pick，主殼 tasks.md 已勾"
    return 0
  fi

  local out
  if ! out="$(git cherry-pick "$sha" 2>&1)"; then
    local conflicts; conflicts="$(git diff --name-only --diff-filter=U | tr '\n' ' ')"
    git cherry-pick --abort >/dev/null 2>&1 || true
    # 只改回剛勾的那一行：同時間別的 stack 勾的項目不能被蓋掉
    flip_task "$d/tasks.md" "$ln" x ' ' || die "stack: cherry-pick $sha 失敗，tasks.md 改不回未勾（上面有原因）：$d/tasks.md"
    [ -n "$conflicts" ] || die "stack: cherry-pick $sha 失敗，不是衝突（空 commit 或 git 錯誤）；歷史沒動。git 的輸出：
$out"
    log_row "$d" session 已決定 "$sub 疊回衝突，改由 session 在 PR 分支重做" "衝突檔：${conflicts% }；$sha"
    say "stack: ${sub} 疊回衝突（${conflicts% }），已 abort；在 ${branch} 上自己重做 ${sub}"
    exit 3
  fi

  say "stack: ${sub} 疊回 ${branch}（$(git rev-parse --short HEAD)），主殼 tasks.md 已勾"
}

task_line() { # <tasks.md> <子> <勾的樣子，regex>：項目本身是這個子 change（編號後第一個反引號名），而且是這個勾法
  grep -qE "^[[:space:]]*- $3 [0-9.]+ \`$2\`" "$1"
}

flip_task() { # <tasks.md> <行號> <原本的勾字元> <新的勾字元>：只改那一行，其餘位元組照原樣（perl -p 不補檔尾換行）
  # perl 成功才寫檔：openspec/ 不在 git，寫成空檔救不回來。結尾的 . 保住檔尾換行
  local out; out="$(perl -pe 'BEGIN { ($n, $from, $to) = splice(@ARGV, 0, 3) } s/- \[\Q$from\E\] /- [$to] / if $. == $n' "$2" "$3" "$4" "$1" && printf .)" || return 1
  printf '%s' "${out%.}" | opsx_replace "$1"
}
