#!/usr/bin/env bash
# opsx post-review <slug> [--from-map] [--repo <top>]：唯讀，列出使用者審過之後可能改了行為的檔，一行一個。空的就是確定沒變。
# --from-map 改從 report.md `## 邏輯表` 那一行的 sha 算起，不看 審過：、審後：；`skip：` 或沒有這一段時印空、退出 0。
# git 在目前目錄跑（卡的 worktree），report.md 與 openspec/config.yaml 讀 --repo 的。規則在 postreview.py。
# 起點找不到時退出非零、stdout 空，呼叫者不能把它讀成「沒有」。驗收：specs/post-review-babysit。

# `## 邏輯表` 那一行的 sha 放進呼叫端的 PR_MAP_SHA；skip： 或沒有這一段時是空字串
post_review_map_sha() { # <卡目錄> <slug>
  local ST_SECTION first
  PR_MAP_SHA=""
  st_section "$1" 邏輯表
  first="${ST_SECTION#"${ST_SECTION%%[![:space:]]*}"}"; first="${first%%$'\n'*}"
  case "$first" in ''|skip：*) return 0 ;; esac
  st_map_ready "$1" "$2" || die "post-review: 邏輯表那一行讀不懂，不是本卡的表：$first"
  PR_MAP_SHA="${first##* · }"; PR_MAP_SHA="${PR_MAP_SHA%%[[:blank:]]*}"
}

opsx_post-review() {
  local slug="" top="" sha main from_map="" PR_MAP_SHA
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "post-review: --repo 要接路徑"; top="$2"; shift 2 ;;
      --from-map) from_map=1; shift ;;
      -*) die "post-review: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "post-review: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "post-review: 用法 opsx post-review <slug> [--from-map] [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "post-review: 不在 git repo 裡，或給 --repo"
  local d="$top/openspec/changes/$slug"
  [ -d "$d" ] || die "post-review: 沒有這張卡：$d"
  if [ -n "$from_map" ]; then
    post_review_map_sha "$d" "$slug"
    [ -n "$PR_MAP_SHA" ] || return 0
    sha="$PR_MAP_SHA"
    git merge-base --is-ancestor "$sha" HEAD 2>/dev/null || die "post-review: 邏輯表的版本 $sha 不在目前分支上，比不出改了什麼"
  else
    sha="$(st_approved_sha "$d")"
    [ -n "$sha" ] || die "post-review: $slug 還沒審過（report.md 的 ## MR 沒有 審過：）"
    git merge-base --is-ancestor "$sha" HEAD 2>/dev/null || die "post-review: 審過的版本 $sha 不在目前分支上，比不出改了什麼"
  fi
  main="$(primary_remote "$top")/main"
  git rev-parse -q --verify "$main" >/dev/null || die "post-review: 本機沒有 ${main}，先 git fetch"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/postreview.py" "$sha" "$main" "$d/report.md" "$top/openspec/config.yaml" ${from_map:+--from-map}
}
