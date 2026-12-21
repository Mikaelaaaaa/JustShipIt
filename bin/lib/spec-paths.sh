#!/usr/bin/env bash
# opsx spec-paths <slug> [--repo <top>]：唯讀。卡 inbox.md 的 spec: 展開成要讀的規格檔，一行一個絕對路徑；沒有 spec: 什麼都不印。
# 有一項展開後沒有檔就退出 1，stderr 只印讀不到的路徑（產表失敗的那一行照抄它）。

opsx_spec-paths() {
  local slug="" top="" spec
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "spec-paths: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "spec-paths: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] || die "spec-paths: 多餘的參數 $1"; slug="$1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "spec-paths: 用法 opsx spec-paths <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "spec-paths: 不在 git repo 裡，或給 --repo"
  top="$(opsx_repo_top "$top")"
  [ -f "$top/openspec/changes/$slug/inbox.md" ] || die "spec-paths: 沒有這張卡的 inbox.md：$top/openspec/changes/$slug"
  spec="$(frontmatter_field "$top/openspec/changes/$slug/inbox.md" spec)"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/specpaths.py" "$top" "$spec"
}
