#!/usr/bin/env bash
# opsx post-review <slug> [--repo <top>]：唯讀，列出使用者審過之後可能改了行為的檔，一行一個。空的就是確定沒變。
# git 在目前目錄跑（卡的 worktree），report.md 與 openspec/config.yaml 讀 --repo 的。規則在 postreview.py。
# 審過的版本找不到時退出非零、stdout 空，呼叫者不能把它讀成「沒有」。驗收：specs/post-review-babysit。

opsx_post-review() {
  local slug="" top="" sha main
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "post-review: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "post-review: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "post-review: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "post-review: 用法 opsx post-review <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "post-review: 不在 git repo 裡，或給 --repo"
  local d="$top/openspec/changes/$slug"
  [ -d "$d" ] || die "post-review: 沒有這張卡：$d"
  sha="$(st_approved_sha "$d")"
  [ -n "$sha" ] || die "post-review: $slug 還沒審過（report.md 的 ## MR 沒有 審過：）"
  git merge-base --is-ancestor "$sha" HEAD 2>/dev/null || die "post-review: 審過的版本 $sha 不在目前分支上，比不出改了什麼"
  main="$(primary_remote "$top")/main"
  git rev-parse -q --verify "$main" >/dev/null || die "post-review: 本機沒有 ${main}，先 git fetch"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/postreview.py" "$sha" "$main" "$d/report.md" "$top/openspec/config.yaml"
}
