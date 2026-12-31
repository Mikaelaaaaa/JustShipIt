#!/usr/bin/env bash
# opsx content-hash <slug> [--repo <top>]：唯讀。印 mr: none 卡 review 確認行要寫的 content:<雜湊>（算法見 stage.sh 的 st_content_hash）。
# tasks.md 沒點名檔、卡也沒有 specs/ 檔，或算進來的檔有一個在卻讀不了就退出 1；不存在的檔照樣算（「路徑<TAB>missing」）。

opsx_content-hash() {
  local slug="" top="" d h
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "content-hash: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "content-hash: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] || die "content-hash: 多餘的參數 $1"; slug="$1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "content-hash: 用法 opsx content-hash <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "content-hash: 不在 git repo 裡，或給 --repo"
  top="$(opsx_repo_top "$top")"
  d="$(st_card_dir "$top" "$slug")"
  [ -f "$d/tasks.md" ] || die "content-hash: 沒有這張卡的 tasks.md：$d"
  local rc=0; h="$(st_content_hash "$top" "$d")" || rc=$?
  [ "$rc" -ne 3 ] || { printf 'opsx: content-hash: %s/tasks.md 沒點名 openspec/ 檔或卡內 specs/ 檔，卡也沒有 specs/ 檔\n' "$d" >&2; return 1; }
  [ "$rc" -eq 0 ] || { printf 'opsx: content-hash: %s/tasks.md 算不出雜湊（原因在上一行）\n' "$d" >&2; return 1; }
  printf 'content:%s\n' "$h"
}
