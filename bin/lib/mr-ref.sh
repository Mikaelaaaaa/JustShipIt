#!/usr/bin/env bash
# opsx mr-ref <slug> [--repo <top>]：唯讀。卡 report.md ## MR 段第一個網址的短編號，給 pr 派邏輯表時的 mr: 行。
# 路徑 /-/merge_requests/<n> 印 !<n>，/pull/<n> 印 #<n>；其他形狀、沒有網址、沒有 report.md 都不印、退出 0。
# 只看路徑不看 host，跟 mr-update.sh 的 mr_update_forge_of 同一套規則（那支認不得時 die，所以不能直接拿來用）。

opsx_mr-ref() {
  local slug="" top="" url
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "mr-ref: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "mr-ref: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] || die "mr-ref: 多餘的參數 $1"; slug="$1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "mr-ref: 用法 opsx mr-ref <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "mr-ref: 不在 git repo 裡，或給 --repo"
  url="$(st_mr_url "$(st_card_dir "$(opsx_repo_top "$top")" "$slug")")"
  # st_mr_url 的網址一定以數字結尾；只看數字前那一段，中間夾著另一種 forge 的路徑才不會判錯
  case "${url%/*}" in
    */-/merge_requests) printf '!%s\n' "${url##*/}" ;;
    */pull) printf '#%s\n' "${url##*/}" ;;
  esac
}
