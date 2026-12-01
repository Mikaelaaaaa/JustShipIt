#!/usr/bin/env bash
# opsx mr-update <slug> [--repo <top>] [--title <title>]：用卡的 mr.md 換掉 MR 描述；report.md 還沒有 MR 網址、或那張已合併／關閉時，從目前分支開一張到 main。
# glab 沒有讀檔參數，而 --description "$(cat mr.md)" 的寫法過不了 MR 閘門，所以內文在這裡讀進來，當一個參數交給 glab。
# 送出前檢查格式，送出後讀回比對；任一步失敗都非 0 結束、說出哪一步，不重試。不碰 auto-merge：合併類動作是第三級。
# 授權由 hooks/opsx-grant-gate.sh 把這條指令當第二級 mr 查。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/mr.sh"   # mr_forge：forge CLI 限時

opsx_mr-update() {
  : "${OPSX_MR_TIMEOUT:=60}"
  local slug="" top="" title=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) top="${2:?--repo 要給路徑}"; shift 2 ;;
      --title) title="${2:?--title 要給標題}"; shift 2 ;;
      --*) die "mr-update: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "mr-update: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "mr-update: 用法 opsx mr-update <slug> [--repo <top>] [--title <title>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "mr-update: 不在 git repo 裡，或給 --repo"
  local d="$top/openspec/changes/$slug" md body url
  md="$d/mr.md"
  [ -f "$md" ] || die "mr-update: 沒有 $md"
  body="$(cat "$md")"
  [[ $body =~ [^[:space:]] ]] || die "mr-update: $md 是空的"
  grep -q '## Changes' "$md" || die "mr-update: $md 缺 '## Changes' 段"
  grep -qE '\|[[:space:]]*編號[[:space:]]*\|' "$md" || die "mr-update: $md 的 '## Changes' 缺表頭 | 編號 |"

  url="$(mr_update_url "$d/report.md")"
  # 補丁 PR 開在已合併那張的同一條分支上時，report.md 仍指向舊的那張；只有開著的才改描述
  if [ -n "$url" ]; then
    local state
    state="$(mr_update_state "$url")" || exit 1
    case "$state" in
      OPEN|opened) ;;
      MERGED|CLOSED|merged|closed|locked)
        [ -n "$title" ] || die "mr-update: $url 是 ${state}，不改它的描述；開新 MR 要 --title" 1
        url="" ;;
      *) die "mr-update: $url 的狀態是「${state}」，不認得，不改描述" 1 ;;
    esac
  fi
  if [ -n "$url" ]; then
    mr_update_edit "$url" "$md" "$body"
  else
    [ -n "$title" ] || die "mr-update: $slug 的 report.md 沒有 MR 網址，開新 MR 要 --title"
    url="$(mr_update_create "$top" "$md" "$body" "$title")" || exit 1
  fi
  mr_update_verify "$url" "$body"
  say "$url"
}

# 只取 ## MR 段底下的第一個 MR 網址：report.md 的 Consider 等段會引用別張 MR，取全檔第一個會改到那一張
mr_update_url() { # <report.md>
  [ -f "$1" ] || return 0
  awk 'f && /^## / { exit }
       f && match($0, /https?:\/\/[^ )]+\/(merge_requests|pull)\/[0-9]+/) { print substr($0, RSTART, RLENGTH); exit }
       /^## MR[[:space:]]*$/ { f = 1 }' "$1"
}

# MR 網址的 project：GitLab 是 -R 要的 <host>/<group>/<proj>，GitHub 是 <owner>/<repo>
mr_update_proj() { # <MR 網址>
  case "$1" in
    *github.com/*) printf '%s' "$1" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/.*#\1#' ;;
    *) printf '%s' "$1" | sed -E 's#^https?://([^/]+)/(.*)/-/merge_requests/.*#\1/\2#' ;;
  esac
}

# remote 網址換成 -R 要的 project；GitHub 去掉 host。URL 形式（https://、ssh://）去掉埠號，scp 形式 user@host:path 才把 : 換成 /
mr_update_remote_proj() { # <remote url>
  local p
  case "$1" in
    *://*) p="$(printf '%s' "$1" | sed -E 's#^[a-z+]+://([^@/]*@)?##; s#^([^/:]+):[0-9]+/#\1/#; s#\.git$##')" ;;
    *) p="$(printf '%s' "$1" | sed -E 's#^[^@/]*@##; s#:#/#; s#\.git$##')" ;;
  esac
  case "$p" in github.com/*) printf '%s' "${p#github.com/}" ;; *) printf '%s' "$p" ;; esac
}

# 逾時時 mr_forge 回 124 但 stderr 是空的，這裡補一行，呼叫端的失敗訊息才看得出是逾時
mr_update_forge() { # <forge 指令…>
  local rc=0
  mr_forge "$@" || rc=$?
  [ "$rc" -ne 124 ] || echo "逾時 ${OPSX_MR_TIMEOUT} 秒" >&2
  return "$rc"
}

# 印 MR 的 state（gh：OPEN、MERGED、CLOSED；glab：opened、merged、closed、locked），JSON 沒有這個欄位時印空字串
mr_update_state() { # <url>
  local iid="${1##*/}" proj raw err
  proj="$(mr_update_proj "$1")"
  err="$(mktemp "${TMPDIR:-/tmp}/opsx-mr-update.XXXXXX")"
  case "$1" in
    *github.com/*) raw="$(mr_update_forge gh pr view "$iid" -R "$proj" --json state 2>"$err")" || die "mr-update: 讀狀態失敗，gh pr view $iid -R ${proj}：$(cat "$err"; rm -f "$err")" 1 ;;
    *) raw="$(mr_update_forge glab mr view "$iid" -R "$proj" -F json 2>"$err")" || die "mr-update: 讀狀態失敗，glab mr view $iid -R ${proj}：$(cat "$err"; rm -f "$err")" 1 ;;
  esac
  rm -f "$err"
  printf '%s' "$raw" | "$OPSX_PY" -I -c 'import json, sys; print(json.load(sys.stdin).get("state") or "")' || die "mr-update: 讀狀態拿到的不是 JSON（$1）" 1
}

mr_update_edit() { # <url> <mr.md> <內文>
  local iid="${1##*/}" proj err
  proj="$(mr_update_proj "$1")"
  case "$1" in
    *github.com/*) err="$(mr_update_forge gh pr edit "$iid" -R "$proj" --body-file "$2" 2>&1 >/dev/null)" || die "mr-update: gh pr edit $iid -R $proj 失敗：$err" 1 ;;
    *) err="$(mr_update_forge glab mr update "$iid" -R "$proj" --description "$3" --yes 2>&1 >/dev/null)" || die "mr-update: glab mr update $iid -R $proj 失敗：$err" 1 ;;
  esac
}

# 印新 MR 的網址（forge 輸出裡最後一個 MR 網址）
mr_update_create() { # <top> <mr.md> <內文> <標題>
  local remote rurl proj branch out re='https?://[^[:space:]]+/(merge_requests|pull)/[0-9]+'
  remote="$(primary_remote "$1")"
  rurl="$(git -C "$1" remote get-url "$remote" 2>/dev/null)" || die "mr-update: $1 沒有 remote ${remote}，不知道 MR 開在哪" 1
  proj="$(mr_update_remote_proj "$rurl")"
  # 分支取目前目錄：git_toplevel 回主 checkout，在 dispatch worktree 裡用 git -C "$1" 會拿到 main
  branch="$(git_branch)"
  case "$branch" in ""|HEAD|main|master) die "mr-update: 目前分支是「${branch}」，不能從它開 MR 到 main；到卡的分支上再跑" 1 ;; esac
  case "$rurl" in
    *github.com*) out="$(mr_update_forge gh pr create -R "$proj" --head "$branch" --base main --title "$4" --body-file "$2" 2>&1)" || die "mr-update: gh pr create -R $proj 失敗：$out" 1 ;;
    *) out="$(mr_update_forge glab mr create -R "$proj" --source-branch "$branch" --target-branch main --title "$4" --description "$3" --yes 2>&1)" || die "mr-update: glab mr create -R $proj 失敗：$out" 1 ;;
  esac
  local url=""
  while IFS= read -r line; do [[ $line =~ $re ]] && url="${BASH_REMATCH[0]}"; done <<< "$out"
  [ -n "$url" ] || die "mr-update: 開了 MR，但輸出裡找不到網址：$out" 1
  printf '%s\n' "$url"
}

mr_update_verify() { # <url> <內文>
  local iid="${1##*/}" proj raw got field err
  proj="$(mr_update_proj "$1")"
  # 只解析 stdout：glab／gh 有新版時在 stderr 印提示，結束碼仍是 0
  err="$(mktemp "${TMPDIR:-/tmp}/opsx-mr-update.XXXXXX")"
  case "$1" in
    *github.com/*) field=body; raw="$(mr_update_forge gh pr view "$iid" -R "$proj" --json body 2>"$err")" || die "mr-update: 讀回失敗，gh pr view $iid -R ${proj}：$(cat "$err"; rm -f "$err")" 1 ;;
    *) field=description; raw="$(mr_update_forge glab mr view "$iid" -R "$proj" -F json 2>"$err")" || die "mr-update: 讀回失敗，glab mr view $iid -R ${proj}：$(cat "$err"; rm -f "$err")" 1 ;;
  esac
  rm -f "$err"
  got="$(printf '%s' "$raw" | "$OPSX_PY" -I -c 'import json, sys; print(json.load(sys.stdin).get(sys.argv[1]) or "")' "$field")" || die "mr-update: 讀回的不是 JSON（$1）" 1
  [ "$got" = "$2" ] || die "mr-update: 讀回的描述跟 mr.md 不符（$1）" 1
}
