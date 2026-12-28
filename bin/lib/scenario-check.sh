#!/usr/bin/env bash
# opsx scenario-check <slug> [--repo <top>]：唯讀。卡的 delta spec 的 MODIFIED requirement 比主規格同名 requirement 少掉的 scenario，
# 照 RENAMED 的 FROM→TO 對回主規格的名字，一行印一個，有就退出 1；規格讀不了退出 2。archive skill 與協調者收尾前都跑它。
# --subs-gate：只印子殼沒抄清單的 gate id（沒有漏抄不印），archive skill 用它記刻意不收，opsx check 才認得。

opsx_scenario-check() {
  local slug="" top="" mode=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "scenario-check: --repo 要接路徑"; top="$2"; shift 2 ;;
      --subs-gate) mode=--subs-gate; shift ;;
      -*) die "scenario-check: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] || die "scenario-check: 多餘的參數 $1"; slug="$1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "scenario-check: 用法 opsx scenario-check <slug> [--subs-gate] [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "scenario-check: 不在 git repo 裡，或給 --repo"
  top="$(opsx_repo_top "$top")"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/scenariocheck.py" ${mode:+"$mode"} "$top" "$slug"
}
