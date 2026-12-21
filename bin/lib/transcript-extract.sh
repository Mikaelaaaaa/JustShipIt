#!/usr/bin/env bash
# opsx transcript-extract <slug> [--repo <top>]：卡的 pane 在 dispatch.json 記的 worktree 裡跑 claude，最新的 session transcript
# 抽成對話文字寫進 <state>/transcripts/<repo>-<slug>.jsonl，印這個路徑。找不到 transcript 時說找不到、退出 2。
# reflect 讀不了整份 transcript 時用；worker 自己跑就好，不必開 gate 請協調者代跑。

opsx_transcript-extract() {
  local slug="" top=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "transcript-extract: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "transcript-extract: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] || die "transcript-extract: 多餘的參數 $1"; slug="$1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "transcript-extract: 用法 opsx transcript-extract <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "transcript-extract: 不在 git repo 裡，或給 --repo"
  top="$(opsx_repo_top "$top")"
  local repo wt proj f newest="" out
  repo="$(basename "$top")"
  wt="$(jq -r --arg k "$repo/$slug" '.[$k].worktree // empty' "$OPSX_STATE_DIR/dispatch.json" 2>/dev/null)" || true
  [ -n "$wt" ] || die "transcript-extract: 找不到 $repo/$slug 的 transcript：dispatch.json 沒記它的 worktree"
  # Claude Code 的專案資料夾名是工作目錄裡每個不是 ASCII 英數的字元換成 -
  proj="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/$("$OPSX_PY" -I -c 'import re,sys;print(re.sub(r"[^A-Za-z0-9]","-",sys.argv[1]))' "$wt")"
  # 只看資料夾第一層：<session>/subagents/ 底下是 subagent 的 transcript
  for f in "$proj"/*.jsonl; do
    [ -f "$f" ] || continue
    [ -z "$newest" ] || [ "$f" -nt "$newest" ] && newest="$f"
  done
  [ -n "$newest" ] || die "transcript-extract: 找不到 $repo/$slug 的 transcript：$proj 底下沒有 .jsonl"
  mkdir -p "$OPSX_STATE_DIR/transcripts"
  out="$OPSX_STATE_DIR/transcripts/$repo-$slug.jsonl"
  # 留文字、工具名與前 400 字的輸入、工具結果的前 300 字，夠看出用了哪個 skill、有沒有出錯；thinking 常比對話本身長，丟掉。
  # 不是合法 JSON 的行（被砍掉的 session 留下的半行）略過
  jq -c -R 'fromjson? | select(.type=="user" or .type=="assistant") | {t: .type, c: ((.message.content // "") | if type=="string" then . else ([.[] | if .type=="text" then .text elif .type=="tool_use" then "[tool] \(.name) \(.input | tostring | .[0:400])" elif .type=="tool_result" then "[result\(if .is_error then " error" else "" end)] \(.content | tostring | .[0:300])" else empty end] | join("\n")) end)} | select(.c != "")' \
    "$newest" > "$out.tmp" || die "transcript-extract: jq 抽不出 $newest"
  mv "$out.tmp" "$out"
  printf '%s\n' "$out"
}
