#!/usr/bin/env bash
# opsx probe-hook <hook 名> [--cwd <dir>] -- '<指令>'：唯讀。把指令當成一次 Bash 的 PreToolUse 交給 hooks/<hook 名>，
# 印 allow 或 deny：<原因>，不執行指令。hook 不存在、不在 hooks/ 底下、壞掉時退出 2（bin/lib/hookprobe.py）。
# review 用它重現守衛繞過：走現有的 Bash(opsx:*)，不必放寬 session 的 allow。
# -- 之後只收一個參數：引號常是繞過的重點，用空白把多個參數接回去會判到另一條指令（design D14）。

opsx_probe-hook() {
  local hook="" cwd="$PWD"
  while [ $# -gt 0 ]; do
    case "$1" in
      --cwd) [ $# -ge 2 ] || die "probe-hook: --cwd 要接目錄"; cwd="$2"; shift 2 ;;
      --) shift; break ;;
      -*) die "probe-hook: 不認得的選項 $1" ;;
      *) [ -z "$hook" ] || die "probe-hook: 指令要寫在 -- 後面"; hook="$1"; shift ;;
    esac
  done
  [ -n "$hook" ] && [ $# -gt 0 ] || die "probe-hook: 用法 opsx probe-hook <hook 名> [--cwd <dir>] -- '<指令>'"
  [ $# -eq 1 ] || die "probe-hook: -- 之後只收一個參數，把整條指令用單引號包起來，例如 -- 'git push origin main'"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/hookprobe.py" probe "$OPSX_ROOT" "$hook" "$cwd" "$1"
}
