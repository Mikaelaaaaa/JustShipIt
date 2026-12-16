#!/usr/bin/env bash
# opsx approve <slug> [--repo <top>] [--sha <使用者看的版本>] [--auto-merge|--no-auto-merge]：使用者審過這支 MR。
# --sha 是使用者看的那個版本（看板畫面上的、或訊息寫的）：MR 之後又推了就拒絕，不把沒看過的版本當成審過。
# report.md 的 ## MR 段寫 `審過：<MR head sha> <時間>`，記要不要自動合併，然後讓卡從下一站繼續。--show 只印現在的核准，不寫。
# 看板「審過了」按鈕與協調者轉達都走這裡；派出去的卡的 agent 不能替使用者核准。specs/user-review-stage。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/mr.sh"
# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/route.sh"

opsx_approve() {
  local slug="" top="" auto="" show="" seen=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "approve: --repo 要接路徑"; top="$2"; shift 2 ;;
      --sha) [ $# -ge 2 ] || die "approve: --sha 要接 commit"; seen="$2"; shift 2 ;;
      --auto-merge) auto=yes; shift ;;
      --no-auto-merge) auto=no; shift ;;
      --show) show=1; shift ;;
      --*) die "approve: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "approve: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "approve: 用法 opsx approve <slug> [--repo <top>] [--sha <commit>] [--auto-merge|--no-auto-merge] [--show]"
  [ -z "$seen" ] || [[ $seen =~ ^[0-9a-f]{7,40}$ ]] || die "approve: --sha 要是 7 到 40 碼的 commit，拿到：$seen"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "approve: 不在 git repo 裡，或給 --repo"
  top="$(cd "$top" && pwd -P)"
  local repo d; repo="$(basename "$top")"; d="$top/openspec/changes/$slug"
  [ -d "$d" ] || die "approve: 沒有這張卡：$d"
  if [ -n "$show" ]; then approve_show "$repo/$slug" "$d"; return; fi

  ! in_card_pane || die "approve: 只有使用者或協調者能核准，派出去的卡的 pane 不行；使用者在看板按「審過了」，或在自己的終端機跑 opsx approve $slug --repo $top"
  refuse_if_handed "$repo" "$slug" approve
  st_mr_in_report "$d" || die "approve: $slug 的 report.md 沒有 MR 連結，還沒到使用者審"
  st_map_ready "$d" "$slug" || die "approve: $slug 的邏輯表還沒產好（report.md 的 ## 邏輯表），產好再審"
  st_handed_over "$d" || die "approve: $slug 的 report.md 還沒有 ## 給使用者審，pr 還沒做完，寫好再審"

  local url mr row state sha err; url="$(st_mr_url "$d")"
  mr="$(OPSX_MR_CACHE_TTL=0 mr_json "$d")"
  row="$(printf '%s' "$mr" | jq -r '[.state, .head_sha // "", .merged_at // "", .error // ""] | join("\u001f")')" || die "approve: 讀不懂 MR 狀態：$mr"
  IFS=$'\x1f' read -r state sha _ err <<< "$row"
  case "$state" in
    state:merged|state:MERGED) die "approve: $url 已合併，不用再核准" ;;
    state:closed|state:CLOSED) die "approve: $url 已關閉，不核准" ;;
  esac
  [ -n "$sha" ] || die "approve: 查不到 $url 的 head commit（${err:-forge 沒回}），綁不到版本，不核准"
  [ -z "$seen" ] || [[ $sha == "$seen"* ]] || die "approve: 你看的是 ${seen}，$url 又推了新的版本 ${sha:0:7}，看過新的再核准"
  if ! st_sha_on_card "$top" "$slug" "$sha"; then
    git -C "$top" fetch -q "$(primary_remote "$top")" >/dev/null 2>&1 || true
    st_sha_on_card "$top" "$slug" "$sha" || die "approve: 本機查不到 ${sha}（MR 的 head）在 $slug 的分支上，先 git fetch 再核准"
  fi

  case "$url" in
    *github.com/*) [ "$auto" != yes ] || warn "approve: GitHub 不設自動合併，跑到可以合併就停"; auto=no ;;
  esac
  if [ -z "$auto" ]; then
    auto=no
    if interactive; then
      local ans=""; printf 'CI 綠了要自動合併嗎？[y/N] ' >&2; read -r ans || true
      case "$ans" in y|Y|yes|要) auto=yes ;; esac
    fi
  fi
  # 授權先寫：受保護位置寫不進去時整個不核准，不會留下少了授權的核准
  approve_auto_merge "$repo/$slug" "$sha" "$auto" || exit 2
  approve_mark "$d/report.md" "$sha" || exit 2
  log_row "$d" 你 已允許 "審過 MR，自動合併：$([ "$auto" = yes ] && printf 要 || printf 不要)" "${sha} · ${url}"

  local stage; stage="$(stage_name "$top" "$slug")"
  say "approve: $slug 審過 ${sha}，下一站 /opsx-workflow:$stage $slug"
  card_continue "$top" "$repo" "$slug" "$stage" \
    || die "approve: 審過已寫進 report.md，但卡沒有繼續（上面是原因）；在看板重派，或 opsx dispatch $slug --repo $top"
}

# 目前在派出去的卡的 pane 裡：dispatch 的 claude 帶 OPSX_CARD；codex 沒有 env 通道，看 worktree 路徑
in_card_pane() {
  [ -z "${OPSX_CARD:-}" ] || return 0
  case "$(git_worktree_top)" in */.claude/worktrees/*/*) return 1 ;; */.claude/worktrees/*) return 0 ;; *) return 1 ;; esac
}

# 自動合併的授權綁審過的版本：要就記 sha，不要就清掉舊的。沒有舊的就不碰受保護位置，協調者在沙盒裡也能轉達
approve_auto_merge() { # <repo>/<slug> <sha> <yes|no>
  OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR" "$@" <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import authz
state, key, sha, want = sys.argv[1:5]
def put(d):
    if want == "yes":
        d.setdefault(key, {})["auto_merge"] = sha
    else:
        d[key].pop("auto_merge", None)
if want == "yes" or "auto_merge" in authz.load(state).get(key, {}):
    authz.update(state, put)
PY
}

# ## MR 段換上新的 審過：，舊的 審過：與 審後：拿掉：那是對舊版本的判斷
approve_mark() { # <report.md> <sha>
  OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$1" "$2" "$(now_iso)" <<'PY'
import os, re, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import safefile
path, sha, now = sys.argv[1:4]
with safefile.CardLock(os.path.dirname(path)):
    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines()
    out, inside, done = [], False, False
    for line in lines:
        if line.startswith("## "):
            inside = re.fullmatch(r"## MR\s*", line) is not None
        if inside and re.match(r"(審過|審後)：", line):
            continue
        out.append(line)
        if inside and not done and re.search(r"https?://[^ )]+/(merge_requests|pull)/[0-9]+", line):
            out.append("審過：%s %s" % (sha, now)); done = True
    if not done:
        sys.exit("opsx: approve: %s 的 ## MR 段找不到 MR 網址" % path)
    safefile.write_atomic(path, "\n".join(out) + "\n")
PY
}

# 審過後行為變了（審後：… · 已問）授權就失效，不必有人去清受保護位置
approve_show() { # <repo>/<slug> <卡目錄>
  local sha ST_SECTION auto=不要 asked=$'\n''審後：[0-9a-f]{7,40} · 已問'
  sha="$(st_approved_sha "$2")"
  say "審過：${sha:-還沒}"
  st_section "$2" MR
  if [ -n "$sha" ] && ! [[ $ST_SECTION =~ $asked ]] && [ "$(authz_auto_merge "$1")" = "$sha" ]; then auto=要; fi
  say "自動合併：$auto"
}
authz_auto_merge() { # <repo>/<slug>
  OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I -c 'import os,sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import authz
print(authz.load(sys.argv[1]).get(sys.argv[2], {}).get("auto_merge") or "")' "$OPSX_STATE_DIR" "$1"
}
