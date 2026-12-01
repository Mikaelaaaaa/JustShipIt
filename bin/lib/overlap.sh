#!/usr/bin/env bash
# opsx overlap <slug> [--repo <top>]：唯讀。卡會動到的檔案加分支已改的檔案，跟分支點之後合進本機 <remote>/main 的 commit 比交集，
# 每個有交集的 commit 印一行 <sha><TAB><標題><TAB><共同檔案，逗號分隔>。propose 與 apply 開工前跑，有輸出就開 decision gate。
# 不 fetch：main 有多新由呼叫端那一步的 fetch 決定。比對在 overlap.py。

opsx_overlap() {
  local slug="" top=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "overlap: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "overlap: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "overlap: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "overlap: 用法 opsx overlap <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "overlap: 不在 git repo 裡，或給 --repo"
  [ -d "$top/openspec/changes/$slug" ] || die "overlap: $top/openspec/changes/$slug 不存在"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/overlap.py" "$top" "$slug" "$(primary_remote "$top")/main" "$(wp_pr_field "$top" "$slug" branch)"
}
