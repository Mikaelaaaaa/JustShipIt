#!/usr/bin/env bash
# opsx merge <slug> [--repo <top>]：核准合併（看板「合併」按鈕背後的那支，herdr-board D5）。
# 它不自己跑 glab mr merge。它重驗五條件，把核准（MR 的 head sha）寫進受保護位置（bin/lib/authz.py，沙盒內寫不到），在 decisions.tsv 記一行，
# 然後叫那張卡的 agent「/babysit merge」去執行，pane 已經關掉就先重新起一個；grant-gate 只在 sha 相符、指令單獨一條、MR 號碼對時放行。核准綁 sha，不刪。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/mr.sh"
# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/route.sh"

opsx_merge() {
  local slug="" top=""
  while [ $# -gt 0 ]; do
    case "$1" in --repo) top="$2"; shift 2 ;; --*) die "merge: 不認得的選項 $1" ;; *) [ -z "$slug" ] && slug="$1" || die "merge: 多餘的參數 $1"; shift ;; esac
  done
  [ -n "$slug" ] || die "merge: 用法 opsx merge <slug> [--repo <top>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "merge: 不在 git repo 裡，或給 --repo"
  top="$(cd "$top" && pwd -P)"
  local repo d; repo="$(basename "$top")"; d="$top/openspec/changes/$slug"
  [ -d "$d" ] || die "merge: 沒有這張卡：$d"
  refuse_if_handed "$repo" "$slug" merge
  st_mr_in_report "$d" || die "merge: $slug 的 report.md 沒有 MR 連結，還沒到合併"

  # 重驗五條件，一定重抓（快取是給看板每 5 秒拉的）
  local mr; mr="$(OPSX_MR_CACHE_TTL=0 mr_json "$d")"
  local verdict; verdict="$(printf '%s' "$mr" | "$OPSX_PY" -I -c '
import json,sys
m=json.load(sys.stdin)
if m["state"]=="ready": print("ok\t"+(m["head_sha"] or "")); sys.exit()
c=m["conditions"] or {}
bad=[k for k in ("opened","not_draft","no_conflicts","pipeline","threads") if not c.get(k)] or ["glab 讀不到"]
print("no\t"+m["state"]+"\t"+",".join(bad))')"
  case "$verdict" in
    ok*) ;;
    *) die "merge: $slug 的 MR 五條件沒全綠（$(printf '%s' "$verdict" | cut -f2)；沒過：$(printf '%s' "$verdict" | cut -f3)），不核准。用 /opsx-workflow:babysit 看怎麼了" ;;
  esac
  local sha; sha="$(printf '%s' "$verdict" | cut -f2)"
  [ -n "$sha" ] || die "merge: glab 沒回 MR 的 head sha，核准綁不到 commit，不核准"

  # 五條件之外，agent 要停手、使用者要審過這個版本、Review Findings 的列要處理過：跟 collect 標「可以合併」同一個判斷。看板刷新到按下按鈕之間 agent 可能又開工
  local agents="" blocked
  agents="$(runtime_list 2>/dev/null)" || agents=""
  blocked="$(printf '%s' "$agents" | OPSX_M_KEY="$repo/$slug" OPSX_M_SLUG="$slug" OPSX_M_GATES="$(st_open_gates "$d")" OPSX_M_REPORT="$d/report.md" \
    OPSX_M_MR="$mr" OPSX_M_SD="$OPSX_STATE_DIR" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I -c '
import json, os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import chain, jsonfile, mergeready
raw = sys.stdin.read()
agents = None   # herdr 叫不通或回的東西讀不懂：跟 collect 一樣當讀不到，不擋（design D11）
if raw:
    try:
        agents = json.loads(raw)["result"]["agents"]
    except (json.JSONDecodeError, KeyError, TypeError):
        agents = None
card = jsonfile.load(os.path.join(os.environ["OPSX_M_SD"], "dispatch.json")).get(os.environ["OPSX_M_KEY"])
status = mergeready.agent_status_of(agents, card.get("pane")) if card else None
with open(os.environ["OPSX_M_REPORT"], encoding="utf-8") as f:
    report = f.read()
map_path = os.path.join(os.path.dirname(os.environ["OPSX_M_REPORT"]), "logic-map.md")
map_text = None
if os.path.isfile(map_path):
    with open(map_path, encoding="utf-8") as f:
        map_text = f.read()
tasks_path = os.path.join(os.path.dirname(os.environ["OPSX_M_REPORT"]), "tasks.md")
tasks_text = ""
if os.path.isfile(tasks_path):
    with open(tasks_path, encoding="utf-8") as f:
        tasks_text = f.read()
top = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.environ["OPSX_M_REPORT"]))))   # <top>/openspec/changes/<slug>/report.md
deps = chain.unmerged_deps(top, os.environ["OPSX_M_SLUG"])
print("、".join(mergeready.blockers(os.environ["OPSX_M_SLUG"], json.loads(os.environ["OPSX_M_MR"]), os.environ["OPSX_M_GATES"] != "0", status, report, map_text, tasks_text, deps)))')" \
    || die "merge: 判斷 $slug 能不能合併時出錯，不核准"
  [ -z "$blocked" ] || die "merge: $slug 還不能合併（${blocked}），不核准。等 agent 做完、看板再標「可以合併」"

  # 卡要有 agent 去執行，而且不能是互動模式：互動模式沒有 grant-gate，合併會停在 pane 的權限框，看板上的按鈕永遠轉不完
  local key="$repo/$slug" state mode agent kind
  IFS=$'\t' read -r state mode agent kind <<< "$(card_pane "$repo" "$slug")"
  case "$state:$mode" in
    live:autopilot|gone:autopilot) ;;
    *:interactive) die "merge: $key 是互動模式，沒有授權閘門，合併要在它的 pane 裡對 agent 說「/opsx-workflow:babysit merge」並自己按權限框" ;;
    *) die "merge: $key 沒派出（不在 dispatch.json），沒有 agent 可以執行合併；先 opsx dispatch" ;;
  esac
  # 核准綁 sha，寫到受保護位置（見 grant-gate 的 merge_gate）。送出之前就要在：agent 一收到就會去合，閘門當場查
  merge_approval "$key" "$sha" || exit 2
  if [ "$state" = gone ] && ! card_reopen "$top" "$repo" "$slug" "$mode" "$agent" "$kind" --merge "$sha"; then
    merge_approval "$key" "" || die "merge: $slug 的 pane 起不來，核准也收不回（上面是原因）；那個核准只對 $sha 有效"
    die "merge: $slug 的 pane 起不來（上面是原因），核准已收回"
  fi
  log_row "$d" 你 已允許 "核准合併 ${sha}" "${sha} · $(st_mr_url "$d")"
  if [ "$state" = live ]; then
    local route via; route="$(card_route "$repo" "$slug")" || die "讀不懂 dispatch.json，不知道話要送給誰"; via="${route#*$'\t'}"
    runtime_prompt "$repo/$slug" "/opsx-workflow:babysit merge ${sha}${via:+ $slug}" nowait >/dev/null || die "merge: 核准已寫好，但 herdr agent prompt 失敗；在 pane 裡對 agent 說 /opsx-workflow:babysit merge ${sha}"
  fi
  say "merge: $slug 核准合併 ${sha}，已叫 agent /opsx-workflow:babysit merge；它跑 glab mr merge 時閘門會放行（只放這個 sha、這條 MR）"
}

merge_approval() { # <repo>/<slug> <sha，空的是收回>
  OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR" "$1" "$2" "$(now_iso)" <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import authz
state, key, sha, now = sys.argv[1:5]
def put(d):
    c = d.setdefault(key, {})
    if sha:
        c.update(merge_approved=sha, merge_approved_at=now)
    else:
        c.pop("merge_approved", None); c.pop("merge_approved_at", None)
authz.update(state, put)
PY
}
