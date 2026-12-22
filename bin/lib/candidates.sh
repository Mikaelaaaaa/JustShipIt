#!/usr/bin/env bash
# opsx candidates <slug> [--repo <top>]：唯讀。explore.md 的 ## 會改的檔案 跟別張還沒做完的卡共用的檔案，一張卡一行：
#   - <卡>：<檔案>（本卡 <要改的>；<卡> <要改的>）
# 別張卡沒有這一段時只從它的 inbox.md 比對，分支已有 commit 的標開發中，兩者都在行尾註明。要不要併由 agent 判斷。

opsx_candidates() {
  local slug="" top=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "candidates: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "candidates: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] || die "candidates: 多餘的參數 $1"; slug="$1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "candidates: 用法 opsx candidates <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "candidates: 不在 git repo 裡，或給 --repo"
  top="$(opsx_repo_top "$top")"
  [ -d "$top/openspec/changes/$slug" ] || die "candidates: $top/openspec/changes/$slug 不存在"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/mergematch.py" candidates "$top" "$slug"
}
