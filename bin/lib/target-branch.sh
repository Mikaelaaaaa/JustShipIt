#!/usr/bin/env bash
# opsx target-branch <slug> [--repo <top>]：唯讀，印一行卡的目標分支（這張卡要合進的分支，不帶 remote）。
# 依序取：report.md ## MR 的 MR 查得到時用它的目標分支（glab target_branch／gh baseRefName）；
# 否則主要 remote 上名稱完整符合 YYMMW[1-5] 的週分支取名稱排序最後一條（YYMM 開頭，字串排序就是時間排序，跨年也一樣）；
# 兩者都沒有印 main。forge 查不到（CLI 不在、非零退出、逾時、回的不是分支名）只在 stderr 說改用哪一層，不讓查詢失敗。
# --repo 只決定卡的 report.md 在哪（dispatch worktree 沒有 openspec/）；git 跟 map-range 一樣在目前目錄跑。
# 「目標分支」只在這裡決定：map-range 的範圍與 apply 合依賴前的同步都用它，兩邊才不會一個比 main、一個比週分支。
source "$(dirname "${BASH_SOURCE[0]}")/mr.sh"   # mr_url_parts、mr_forge

target_branch() { # <top> <slug> <remote>
  local url raw rc=0 b="" why="" ref layer
  url="$(st_mr_url "$(st_card_dir "$1" "$2")")"
  if [ -n "$url" ]; then
    mr_url_parts "$url"
    case "$MR_FORGE" in
      github) raw="$(mr_forge gh pr view "$MR_IID" -R "$MR_PROJ" --json baseRefName 2>/dev/null)" || rc=$? ;;
      *) raw="$(mr_forge glab mr view "$MR_IID" -R "$MR_PROJ" -F json 2>/dev/null)" || rc=$? ;;
    esac
    if [ "$rc" = 0 ]; then
      b="$(OPSX_MR_RAW="$raw" "$OPSX_PY" -I -c '
import json, os, sys
try:
    d = json.loads(os.environ["OPSX_MR_RAW"])
except ValueError:
    sys.exit()
v = d.get(sys.argv[1]) if isinstance(d, dict) else None
if isinstance(v, str) and v and not any(c.isspace() for c in v):
    print(v)' "$([ "$MR_FORGE" = github ] && printf baseRefName || printf target_branch)")"
      [ -n "$b" ] || why="$MR_FORGE 回的資料裡沒有目標分支"
    else
      case "$rc" in
        124) why="查 MR 逾時（${OPSX_MR_TIMEOUT:-} 秒）" ;;
        127) why="找不到 $([ "$MR_FORGE" = github ] && printf gh || printf glab)" ;;
        *) why="查 MR 退出碼 $rc" ;;
      esac
    fi
    if [ -n "$b" ]; then printf '%s\n' "$b"; return 0; fi
  fi
  # fetch 失敗時本機的 ref 可能是舊的，但仍比直接退回 main 準
  git fetch -q "$3" </dev/null 2>/dev/null || warn "target-branch: fetch $3 失敗，照本機的 $3/* 找週分支"
  while IFS= read -r ref; do
    [[ $ref =~ ^[0-9]{4}W[1-5]$ ]] || continue
    if [ -z "$b" ] || [[ $ref > $b ]]; then b="$ref"; fi
  done < <(git for-each-ref --format='%(refname:lstrip=3)' "refs/remotes/$3/")
  if [ -n "$b" ]; then layer="$3 上最新的週分支 $b"; else b=main; layer="main（$3 上沒有週分支）"; fi
  [ -z "$why" ] || warn "target-branch: 讀不到 $url 的目標分支（${why}），改用${layer}"
  printf '%s\n' "$b"
}

opsx_target-branch() {
  local slug="" top=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "target-branch: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "target-branch: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "target-branch: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "target-branch: 用法 opsx target-branch <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "target-branch: 不在 git repo 裡，或給 --repo"
  target_branch "$top" "$slug" "$(primary_remote .)"
}
