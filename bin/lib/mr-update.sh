#!/usr/bin/env bash
# opsx mr-update <slug> [--repo <top>] [--title <title>]：用卡的 mr.md 換掉 MR 描述；report.md 還沒有 MR 網址、或那張已合併／關閉時，從目前分支開一張到 opsx target-branch 印的目標分支（抓不到週分支就不開）。
# glab 沒有讀檔參數，而 --description "$(cat mr.md)" 的寫法過不了 MR 閘門，所以內文在這裡讀進來，當一個參數交給 glab。
# 送出前檢查格式，送出後讀回比對；任一步失敗都非 0 結束、說出哪一步，不重試。不碰 auto-merge：合併類動作是第三級。
# 授權由 hooks/opsx-grant-gate.sh 把這條指令當第二級 mr 查。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/target-branch.sh"   # target_branch；它也載入 mr.sh 的 mr_forge（forge CLI 限時）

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
    local state forge
    forge="$(mr_update_forge_of "$url")" || exit 1
    state="$(mr_update_state "$forge" "$url")" || exit 1
    case "$state" in
      OPEN|opened)
        mr_update_edit "$forge" "$url" "$md" "$body" "$title"
        mr_update_verify "$forge" "$url" "$body" "$title" ""
        say "$url"
        return 0 ;;
      MERGED|CLOSED|merged|closed|locked)
        [ -n "$title" ] || die "mr-update: $url 是 ${state}，不改它的描述；開新 MR 要 --title" 1 ;;
      *) die "mr-update: $url 的狀態是「${state}」，不認得，不改描述" 1 ;;
    esac
  fi
  [ -n "$title" ] || die "mr-update: $slug 的 report.md 沒有 MR 網址，開新 MR 要 --title"
  url="$(mr_update_create "$top" "$md" "$body" "$title" "$slug")" || exit 1
  # 先印網址：讀回失敗時 MR 也已經開了，呼叫端要拿網址寫回 report.md，不能再開一張
  say "$url"
  mr_update_verify "$(mr_update_forge_of "$url")" "$url" "$body" "" "MR 已開（${url}），"
}

# 已開 MR 的 forge 看網址形狀：自架 GitHub 的網址不含 github.com，看 host 會誤用 glab
mr_update_forge_of() { # <MR 網址>
  case "$1" in
    */-/merge_requests/[0-9]*) printf gitlab ;;
    */pull/[0-9]*) printf github ;;
    *) die "mr-update: 認不得的 MR 網址 $1（要 /-/merge_requests/<n> 或 /pull/<n>）" 1 ;;
  esac
}

# 只取 ## MR 段底下的第一個網址：report.md 的 Consider 等段會引用別張 MR，取全檔第一個會改到那一張。
# 不限 MR 的形狀，認不得的由 mr_update_forge_of 說出來，不當成沒有 MR 去開新的
mr_update_url() { # <report.md>
  [ -f "$1" ] || return 0
  awk 'f && /^## / { exit }
       f && match($0, /https?:\/\/[^ )]+/) { print substr($0, RSTART, RLENGTH); exit }
       /^## MR[[:space:]]*$/ { f = 1 }' "$1"
}

# MR 網址的 project：GitLab 是 -R 要的 <host>/<group>/<proj>；GitHub 是 <owner>/<repo>，自架 GitHub 是 <host>/<owner>/<repo>
mr_update_proj() { # <forge> <MR 網址>
  case "$1" in
    github) printf '%s' "$2" | sed -E 's#^https?://([^/]+)/([^/]+/[^/]+)/pull/.*#\1/\2#; s#^github\.com/##' ;;
    *) printf '%s' "$2" | sed -E 's#^https?://([^/]+)/(.*)/-/merge_requests/.*#\1/\2#' ;;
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
mr_update_state() { # <forge> <url>
  local iid="${2##*/}" proj raw err
  proj="$(mr_update_proj "$1" "$2")"
  err="$(mktemp "${TMPDIR:-/tmp}/opsx-mr-update.XXXXXX")"
  case "$1" in
    github) raw="$(mr_update_forge gh pr view "$iid" -R "$proj" --json state 2>"$err")" || die "mr-update: 讀狀態失敗，gh pr view $iid -R ${proj}：$(cat "$err"; rm -f "$err")" 1 ;;
    *) raw="$(mr_update_forge glab mr view "$iid" -R "$proj" -F json 2>"$err")" || die "mr-update: 讀狀態失敗，glab mr view $iid -R ${proj}：$(cat "$err"; rm -f "$err")" 1 ;;
  esac
  rm -f "$err"
  printf '%s' "$raw" | "$OPSX_PY" -I -c 'import json, sys; print(json.load(sys.stdin).get("state") or "")' || die "mr-update: 讀狀態拿到的不是 JSON（$2）" 1
}

# 帶了標題就跟描述一起送；沒帶不動標題
mr_update_edit() { # <forge> <url> <mr.md> <內文> <標題，可空>
  local iid="${2##*/}" proj err t=()
  proj="$(mr_update_proj "$1" "$2")"
  [ -z "$5" ] || t=(--title "$5")
  case "$1" in
    github) err="$(mr_update_forge gh pr edit "$iid" -R "$proj" ${t[@]+"${t[@]}"} --body-file "$3" 2>&1 >/dev/null)" || die "mr-update: gh pr edit $iid -R $proj 失敗：$err" 1 ;;
    *) err="$(mr_update_forge glab mr update "$iid" -R "$proj" ${t[@]+"${t[@]}"} --description "$4" --yes 2>&1 >/dev/null)" || die "mr-update: glab mr update $iid -R $proj 失敗：$err" 1 ;;
  esac
}

# 印新 MR 的網址（forge 輸出裡最後一個 MR 網址）
mr_update_create() { # <top> <mr.md> <內文> <標題> <slug>
  local remote rurl proj branch target out re='https?://[^[:space:]]+/(merge_requests|pull)/[0-9]+'
  remote="$(primary_remote "$1")"
  rurl="$(git -C "$1" remote get-url "$remote" 2>/dev/null)" || die "mr-update: $1 沒有 remote ${remote}，不知道 MR 開在哪" 1
  proj="$(mr_update_remote_proj "$rurl")"
  # 分支取目前目錄：git_toplevel 回主 checkout，在 dispatch worktree 裡用 git -C "$1" 會拿到 main
  branch="$(git_branch)"
  case "$branch" in ""|HEAD|main|master) die "mr-update: 目前分支是「${branch}」，不能從它開 MR；到卡的分支上再跑" 1 ;; esac
  # 跟 map-range、pr 1c 同一個目標分支；舊 MR 已合併或關閉時 target_branch 自己往下找週分支。
  # strict：fetch 失敗就不開，照可能是舊的本機 ref 選會默默開到 main 或已收尾的那一週
  target="$(target_branch "$1" "$5" "$remote" strict)" \
    || die "mr-update: 抓不到 $remote 的週分支（fetch 失敗），不知道 MR 該開到哪一條，沒有開 MR；連得上 $remote 後再跑" 1
  # 開新 MR 還沒有網址可看，只能看 remote：github.com 用 gh，其餘用 glab，自架 GitHub 會走到 glab 而失敗
  case "$rurl" in
    *github.com*) out="$(mr_update_forge gh pr create -R "$proj" --head "$branch" --base "$target" --title "$4" --body-file "$2" 2>&1)" || die "mr-update: gh pr create -R $proj 失敗：$out" 1 ;;
    *) out="$(mr_update_forge glab mr create -R "$proj" --source-branch "$branch" --target-branch "$target" --title "$4" --description "$3" --yes 2>&1)" \
         || die "mr-update: glab mr create -R $proj 失敗：${out}。remote 是自架 GitHub 的話：自架 GitHub 不支援開新 MR，到網頁手動開，把網址寫進 report.md 的 ## MR 段再跑 opsx mr-update" 1 ;;
  esac
  local url=""
  while IFS= read -r line; do [[ $line =~ $re ]] && url="${BASH_REMATCH[0]}"; done <<< "$out"
  [ -n "$url" ] || die "mr-update: 開了 MR，但輸出裡找不到網址：$out" 1
  printf '%s\n' "$url"
}

# 讀回同一次呼叫拿狀態、描述與標題：改描述跟合併同時發生時，改完的 MR 可能已不開著
mr_update_verify() { # <forge> <url> <內文> <標題，可空> <訊息前綴，可空>
  local iid="${2##*/}" proj raw field err why rc=0
  proj="$(mr_update_proj "$1" "$2")"
  # 只解析 stdout：glab／gh 有新版時在 stderr 印提示，結束碼仍是 0
  err="$(mktemp "${TMPDIR:-/tmp}/opsx-mr-update.XXXXXX")"
  case "$1" in
    github) field=body; raw="$(mr_update_forge gh pr view "$iid" -R "$proj" --json body,state,title 2>"$err")" || die "mr-update: ${5}讀回失敗，gh pr view $iid -R ${proj}：$(cat "$err"; rm -f "$err")" 1 ;;
    *) field=description; raw="$(mr_update_forge glab mr view "$iid" -R "$proj" -F json 2>"$err")" || die "mr-update: ${5}讀回失敗，glab mr view $iid -R ${proj}：$(cat "$err"; rm -f "$err")" 1 ;;
  esac
  rm -f "$err"
  why="$(printf '%s' "$raw" | "$OPSX_PY" -I -c '
import json, sys
field, body, title = sys.argv[1:4]
try:
    d = json.loads(sys.stdin.read())
except json.JSONDecodeError:
    print("讀回的不是 JSON"); sys.exit(1)
state = d.get("state") or ""
if state not in ("OPEN", "opened"):
    print("MR 在改描述時已是 %s" % (state or "（讀回沒有 state）")); sys.exit(1)
if (d.get(field) or "").rstrip("\n") != body:
    print("讀回的描述跟 mr.md 不符"); sys.exit(1)
if title and d.get("title") != title:
    print("讀回的標題「%s」跟 --title 不符" % d.get("title")); sys.exit(1)
' "$field" "$3" "$4")" || rc=$?
  [ "$rc" -eq 0 ] || die "mr-update: ${5}${why}（$2）" 1
}
