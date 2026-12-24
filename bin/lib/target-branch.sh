#!/usr/bin/env bash
# opsx target-branch <slug> [--repo <top>]：唯讀，印一行卡的目標分支（這張卡要合進的分支，不帶 remote）。
# 依序取：report.md ## MR 的 MR 查得到時用它的目標分支（glab target_branch／gh baseRefName）；
# 否則主要 remote 上名稱完整符合 YYMMW[1-5] 的週分支取名稱排序最後一條（YYMM 開頭，字串排序就是時間排序，跨年也一樣）；
# 兩者都沒有印 main。目前分支是 hotfix/ 開頭、又沒有開著的 MR 時直接印 main，不找週分支。forge 查不到（CLI 不在、非零退出、逾時、回的不是分支名）只在 stderr 說改用哪一層，不讓查詢失敗。
# --repo 只決定卡的 report.md 在哪（dispatch worktree 沒有 openspec/）；git 跟 map-range 一樣在目前目錄跑。
# 「目標分支」只在這裡決定：map-range 的範圍、apply 合依賴前的同步、mr-update 開新 MR 的目標都用它，才不會一個比 main、一個比週分支。
source "$(dirname "${BASH_SOURCE[0]}")/mr.sh"   # mr_url_parts、mr_forge

target_branch() { # <top> <slug> <remote> [strict]：strict 傳給 weekly_branch
  local url raw rc=0 b="" why="" layer
  # 沒設上限時 forge 掛住，map-range 和 apply 會一起卡住
  local OPSX_MR_TIMEOUT="${OPSX_MR_TIMEOUT:-30}"
  url="$(st_mr_url "$(st_card_dir "$1" "$2")")"
  if [ -n "$url" ]; then
    mr_url_parts "$url"
    case "$MR_FORGE" in
      github) raw="$(mr_forge gh pr view "$MR_IID" -R "$MR_PROJ" --json baseRefName,state 2>/dev/null)" || rc=$? ;;
      *) raw="$(mr_forge glab mr view "$MR_IID" -R "$MR_PROJ" -F json 2>/dev/null)" || rc=$? ;;
    esac
    if [ "$rc" = 0 ]; then
      # 已合併、關閉或沒有狀態的 MR 不會再合進任何分支：印 - 表示往下找、不算 forge 失敗
      b="$(OPSX_MR_RAW="$raw" "$OPSX_PY" -I -c '
import json, os, sys
try:
    d = json.loads(os.environ["OPSX_MR_RAW"])
except ValueError:
    sys.exit()
if not isinstance(d, dict):
    sys.exit()
if d.get("state") not in ("opened", "OPEN"):
    print("-")
    sys.exit()
v = d.get(sys.argv[1])
if isinstance(v, str) and v and not any(c.isspace() for c in v):
    print(v)' "$([ "$MR_FORGE" = github ] && printf baseRefName || printf target_branch)")"
      if [ "$b" = - ]; then b=""; elif [ -z "$b" ]; then why="$MR_FORGE 回的資料裡沒有目標分支"; fi
    else
      case "$rc" in
        124) why="查 MR 逾時（${OPSX_MR_TIMEOUT} 秒）" ;;
        127) why="找不到 $([ "$MR_FORGE" = github ] && printf gh || printf glab)" ;;
        *) why="查 MR 退出碼 $rc" ;;
      esac
    fi
    if [ -n "$b" ]; then printf '%s\n' "$b"; return 0; fi
  fi
  # 週分支發版的 hotfix 從 main 切、MR 對 main，不跟著週分支走
  case "$(git_branch)" in
    hotfix/*) b=main; layer="main（hotfix 分支）" ;;
    *)
      b="$(weekly_branch "$3" "${4:-}")" || return 1
      if [ "$b" = main ]; then layer="main（$3 上沒有週分支）"; else layer="$3 上最新的週分支 $b"; fi ;;
  esac
  [ -z "$why" ] || warn "target-branch: 讀不到 $url 的目標分支（${why}），改用${layer}"
  printf '%s\n' "$b"
}

# 不看 MR 的那兩層：remote 上最新的週分支，沒有就 main。
# 第二個參數是 strict 時 fetch 失敗就回 1、不印：mr-update 開新 MR 不能照可能是舊的本機 ref 選目標
weekly_branch() { # <remote> [strict]
  local ref b=""
  # 寫明 refspec：remote 的 fetch 設定只含 main 時也抓得到週分支；--prune 清掉 remote 上已刪的週分支。
  # 不是 strict 時，fetch 失敗照本機的 ref 選：可能是舊的，但仍比直接退回 main 準
  if ! git fetch -q --prune "$1" "+refs/heads/*:refs/remotes/$1/*" </dev/null 2>/dev/null; then
    [ "${2:-}" != strict ] || return 1
    warn "target-branch: fetch $1 失敗，照本機的 $1/* 找週分支"
  fi
  while IFS= read -r ref; do
    [[ $ref =~ ^[0-9]{4}W[1-5]$ ]] || continue
    if [ -z "$b" ] || [[ $ref > $b ]]; then b="$ref"; fi
  done < <(git for-each-ref --format='%(refname:lstrip=3)' "refs/remotes/$1/")
  printf '%s\n' "${b:-main}"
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
