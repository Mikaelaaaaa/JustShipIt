#!/usr/bin/env bash
# opsx deps <slug> [--branches] [--repo <top>]：唯讀。卡的每個 workplan 依賴印一行 <名字><TAB>merged|archived|mr-open|open，
# 跟 coordinate 判斷可不可派用同一份清單與同一個判斷（chain.py card_deps、dep_status）。apply 開工前照它決定 merge main 還是疊依賴分支。
# --branches 改印還沒合進 main 的依賴分支（遞移），跟 opsx map-range 排除的是同一份（chain.py open_dep_branches）。

opsx_deps() {
  local slug="" top="" branches=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "deps: --repo 要接路徑"; top="$2"; shift 2 ;;
      --branches) branches=1; shift ;;
      -*) die "deps: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "deps: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "deps: 用法 opsx deps <slug> [--branches] [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "deps: 不在 git repo 裡，或給 --repo"
  [ -d "$top/openspec/changes/$slug" ] || die "deps: $top/openspec/changes/$slug 不存在"
  if [ -n "$branches" ]; then
    "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/chain.py" open-dep-branches "$top" "$slug" deps
  else
    "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/chain.py" card-deps "$top" "$slug"
  fi
}
