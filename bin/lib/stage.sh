#!/usr/bin/env bash
# 主流程狀態判斷，純函式，參數明示（top、slug）。hook 的 router 和 drive.sh 都用這一份，
# 所以「下一步是什麼」只有一個答案。要求檔 §8.3 Router 表。
source "$(dirname "${BASH_SOURCE[0]}")/check.sh"
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"   # primary_remote；hooks/_lib.sh 只 source 這支
source "$(dirname "${BASH_SOURCE[0]}")/python.sh"
ST_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# slug 含 `--` 是子殼：<主>--<子> 對到 changes/<主>/subs/<子>。只印路徑，不檢查存在
st_card_dir() { # <top> <slug>
  case "$2" in
    *--*) printf '%s/openspec/changes/%s/subs/%s' "$1" "${2%%--*}" "${2#*--}" ;;
    *) printf '%s/openspec/changes/%s' "$1" "$2" ;;
  esac
}
# 分支推出的卡與 pane 的卡都是存在的卡而且不同時，印「分支推出 <分支卡>，pane 的卡是 <pane 卡>」回 0；其他回 1。
# pane 的卡在 dispatch.json 記了交接給分支卡（handed_to，同一個 pane 續接）不算：那個 worktree 本來就換到子卡的分支
st_slug_conflict() { # <top> <分支卡> <pane 卡>
  [ -n "$2" ] && [ -n "$3" ] && [ "$2" != "$3" ] || return 1
  case "$2" in "$3"--*) return 1 ;; esac   # 子 change 的分支在主卡的 worktree 裡是同一張卡的工作
  [ -d "$(st_card_dir "$1" "$2")" ] && [ -d "$(st_card_dir "$1" "$3")" ] || return 1
  [ -f "$OPSX_STATE_DIR/dispatch.json" ] \
    && jq -e --arg k "${1##*/}/$3" --arg c "$2" '(.[$k].handed_to // []) | index($c) != null' "$OPSX_STATE_DIR/dispatch.json" >/dev/null 2>&1 \
    && return 1
  printf '分支推出 %s，pane 的卡是 %s' "$2" "$3"
}
# 印 needs: run 的指令該跑在哪個 worktree：卡是 dispatch.json 記的那個，沒記（自己開 worktree 做的卡）就是 checkout 著卡 branch 的那個；
# 子殼（<主>--<子>）只看 checkout 著子殼 branch 的那個，不拿主卡的頂替，內容不同。找不到回 1 不印
st_card_worktree() { # <top> <卡>
  local wt=""
  case "$2" in
    *--*) ;;
    *) [ ! -f "$OPSX_STATE_DIR/dispatch.json" ] || wt="$(jq -r --arg k "${1##*/}/$2" '.[$k].worktree // empty' "$OPSX_STATE_DIR/dispatch.json")" ;;
  esac
  [ -n "$wt" ] || wt="$(git -C "$1" worktree list --porcelain | awk -v c="$2" '/^worktree /{ w = substr($0, 10) } /^branch / && index($0, "/" c "/") && f == "" { f = w } END { print f }')"
  [ -n "$wt" ] && [ -d "$wt" ] || return 1
  printf '%s' "$wt"
}
# 第一個 kind: 行冒號後的空白剝掉、其餘照原樣（含 \r、尾端空白）；最後一行沒有換行時印出來也不帶換行，跟 sed 一樣
st_card_kind() {
  local line eol
  [ -f "$1/.openspec.yaml" ] || return 0
  while eol=$'\n'; IFS= read -r line || { eol=; [ -n "$line" ]; }; do
    case "$line" in kind:*) line="${line#kind:}"; printf '%s%s' "${line#"${line%%[! ]*}"}" "$eol"; return 0 ;; esac
  done < "$1/.openspec.yaml"
}
st_status_tests() { local d="$1"; [ -f "$d/status.json" ] && jq -r '.tests // "unknown"' "$d/status.json" 2>/dev/null || printf 'unknown'; }
# 卡的測試綠不綠，只看紀錄 hook 從真實輸出寫的紀錄（opsx test-record verdict），不看 agent 自報的 status.json tests。
# 查 tasks.md 每個 task 的「測試：」「相關：」檔；全綠回 0 不印，否則印一行說明回 1。
# 指紋取哪個 worktree：hook 給 session 所在的那個（自己開 worktree 做的卡 dispatch.json 沒有）；沒給就用 dispatch.json 記的，再沒有用主 checkout。
# 設了 ST_VERDICT_DIR（collect）就把結果寫進 <ST_VERDICT_DIR>/<repo>/<slug>：第一行 green 或 red，第二行說明。看板讀它，不再算第二次指紋。
st_tests_verdict() { # <top> <slug> [session 的 worktree]
  local msg rc=0
  msg="$(st_tests_verdict_run "$1" "$2" "${3:-}")" || rc=$?
  if [ -n "${ST_VERDICT_DIR:-}" ]; then
    mkdir -p "$ST_VERDICT_DIR/${1##*/}"
    printf '%s\n%s\n' "$([ "$rc" = 0 ] && echo green || echo red)" "$msg" > "$ST_VERDICT_DIR/${1##*/}/$2"
  fi
  printf '%s' "$msg"
  return "$rc"
}
st_tests_verdict_run() { # <top> <slug> [session 的 worktree]
  # shortcut: 每張 task 全勾的卡每輪看板都要算一次指紋，約 0.9 秒；看板明顯變慢時加快取
  local top="$1" slug="$2" d wt="${3:-}" list out rc=0 f st why bad=""
  local files=()
  d="$(st_card_dir "$top" "$slug")"
  [ -f "$d/tasks.md" ] || return 0
  if [ -z "${OPSX_PY:-}" ] && ! opsx_python_load; then printf '判定不了測試紀錄：%s' "$OPSX_PY_ERR"; return 1; fi
  [ -n "$wt" ] || [ ! -f "$OPSX_STATE_DIR/dispatch.json" ] || wt="$(jq -r --arg k "${top##*/}/${slug%%--*}" '.[$k].worktree // empty' "$OPSX_STATE_DIR/dispatch.json")"
  [ -n "$wt" ] && [ -d "$wt" ] || wt="$top"
  list="$("$OPSX_PY" -I "$ST_LIB/taskfiles.py" "$d/tasks.md" all 2>&1)" || { printf '「測試：」行讀不出測試檔：%s' "${list//$'\n'/；}"; return 1; }
  [ -n "$list" ] || return 0
  while IFS= read -r f; do files+=("$f"); done <<< "$list"
  out="$("$OPSX_PY" -I "$ST_LIB/testrecord.py" verdict "$top" "$wt" "$slug" "${files[@]}" 2>&1)" || rc=$?
  [ "$rc" = 0 ] && return 0
  while IFS=$'\t' read -r f st why; do
    case "$st" in red|missing) bad="${bad}${bad:+；}${f} ${st}（${why}）" ;; esac
  done <<< "$out"
  printf '%s' "${bad:-判定測試紀錄失敗：${out}}"
  return 1
}
st_review_running() { local d="$1"; [ -f "$d/status.json" ] && jq -e '.phase == "review" and .step < .total' "$d/status.json" >/dev/null 2>&1; }
# 主殼有子 change 的 subagent 在背景做：子殼名在主殼某個未勾 task 行的編號之後、status.json 的 worker 是 subagent-* 且 step < total、at 在過去 120 分鐘內。
# 已疊的子殼 status.json 不會更新，所以「未疊」只認主殼 tasks.md 的勾選；收到 DONE 後 session 把子殼 status 寫成 n/n，等疊的時候不算在跑。
# shortcut: [已評估] 120 分鐘上限，subagent 死了又沒通知最多多等兩小時；有心跳之後改看心跳
st_subagent_running() { # <主殼目錄>
  local d="$1" s name now; now="$(date +%s)"
  [ -f "$d/tasks.md" ] || return 1
  for s in "$d"/subs/*/; do
    s="${s%/}"; [ -f "$s/status.json" ] || continue
    name="$(basename "$s")"
    grep -qE "^[[:space:]]*- \[ \] [0-9.]+ \`$name\`" "$d/tasks.md" || continue
    jq -e --argjson now "$now" '
      (.at | capture("^(?<t>.{19})(?<s>[+-])(?<h>[0-9]{2}):(?<m>[0-9]{2})$")) as $p
      | (($p.t + "Z" | fromdateiso8601) - (if $p.s == "+" then 1 else -1 end) * (($p.h | tonumber) * 3600 + ($p.m | tonumber) * 60)) as $at
      | (.worker | startswith("subagent-")) and (.step | type) == "number" and (.total | type) == "number" and .step < .total and ($now - $at) >= 0 and ($now - $at) <= 7200
    ' "$s/status.json" >/dev/null 2>&1 && return 0
  done
  return 1
}
# session 還有沒結束的背景工作（Monitor、背景 Bash、背景 subagent）：transcript 裡啟動過、且最後一次啟動之後沒有終態通知的 task-id。
# 啟動取 toolUseResult 的 taskId / backgroundTaskId / 非同步 agentId / SendMessage 續跑的 resumedAgentId，結束取 queue-operation 裡 <task-notification> 的 completed|failed|killed|stopped。
# 續跑沿用同一個 task-id，續跑前那次的終態通知不算結束續跑後的工作，所以最後一次啟動是續跑時要比時間（帶毫秒）；沒有 timestamp 或讀不懂的通知照舊當結束。
# 其他啟動的 id 不會重複，有同 id 的終態通知就算結束：通知的時間戳記可能比啟動早一點。
# 讀不到 transcript 就是沒有背景工作可言，回 1。解析不了的行（截斷的半行、沒有 timestamp 的行）略過，不拖垮其他行。
# 只把帶 toolUseResult 或 task-notification 的行交給 jq：對話行占了 transcript 的大半，全部解析會超過 hook 的時限。
# shortcut: 只讀 transcript 最後 8 MB、啟動超過 120 分鐘沒有終態通知就不算在跑；hook 只有 10 秒，整份讀 180 MB 會超時，persistent Monitor 也不會結束。有心跳之後改看心跳
st_background_running() { # <transcript> [now epoch]
  [ -f "${1:-}" ] || return 1
  # 用 dd 從位移讀：macOS 的 tail -c 讀 8 MB 要 1 秒上下，dd 只要幾十毫秒；開頭切到的半行由 fromjson? 略過
  local size skip=0
  # GNU 的 stat -c 要先試：GNU 的 -f 是檔案系統狀態，失敗前會先在 stdout 印多行；BSD 不認 -c，stdout 不會有東西
  size="$(stat -c %s "$1" 2>/dev/null || stat -f %z "$1" 2>/dev/null)" || return 1
  case "$size" in ''|*[!0-9]*) return 1 ;; esac
  [ "$size" -gt 8000000 ] && skip=$(( (size - 8000000) / 65536 ))
  dd if="$1" bs=65536 skip="$skip" 2>/dev/null | grep -F -e toolUseResult -e task-notification | jq -n -R -e --argjson now "${2:-$(date +%s)}" '
    def epoch: (try (capture("^(?<b>[^.]+?)(\\.(?<f>[0-9]+))?Z$") | (.b + "Z" | fromdateiso8601) + ("0." + (.f // "0") | tonumber)) catch null) // null;
    [ inputs | fromjson? | select(type == "object") ] as $L
    | [ $L[] | select(.toolUseResult | type == "object") | select(.timestamp | type == "string") | . as $l | .toolUseResult
        | ((.taskId // .backgroundTaskId) == null and .resumedAgentId != null) as $resumed
        | (.taskId // .backgroundTaskId // .resumedAgentId // (if .status == "async_launched" then .agentId else null end))
        | select(. != null)
        | {id: ., at: ($l.timestamp | epoch), resumed: $resumed}
        | select(.at != null) ] as $started
    | [ $L[] | select(.type == "queue-operation") | . as $l | .content | strings | select(contains("<task-notification>"))
        | select(capture("<status>(?<s>[^<]+)</status>").s | test("^(completed|failed|killed|stopped)$"))
        | {id: capture("<task-id>(?<i>[^<]+)</task-id>").i, at: ($l.timestamp | if type == "string" then epoch else null end)} ] as $ended
    | any($started | group_by(.id) | map(max_by(.at))[]; . as $s
        | ($now - $s.at) >= 0 and ($now - $s.at) <= 7200
        and ([ $ended[] | select(.id == $s.id and (($s.resumed | not) or .at == null or .at >= $s.at)) ] | length) == 0)
  ' >/dev/null 2>&1
}
st_tasks_open() { [ -f "$1/tasks.md" ] || { printf 0; return; }; grep -cE '^\s*- \[ \]' "$1/tasks.md" || true; }
st_tasks_done() { [ -f "$1/tasks.md" ] || { printf 0; return; }; grep -cE '^\s*- \[x\]' "$1/tasks.md" || true; }
st_pending_nonempty() {
  [ -f "$1/explore.md" ] || return 1
  awk '/^## 待決/{f=1;next} /^## /{f=0} f' "$1/explore.md" | grep -vE '^\s*$|^\s*<!--|^\s*-\s*$|^\s*（' | grep -q .
}
st_pending_waiting() { # 待決裡有 grill 標明等哪個 gate 的題
  [ -f "$1/explore.md" ] || return 1
  awk '/^## 待決/{f=1;next} /^## /{f=0} f' "$1/explore.md" | grep -qE '^\s*-\s*waits on gate:'
}
# 有 grill.md：只有等 gate 的題要回 grill；答過留在待決的行不算。
# 沒 grill.md：一律進 grill，只有已有 proposal.md 且待決空的卡留在 propose。
st_needs_grill() {
  if [ -f "$1/grill.md" ]; then st_pending_waiting "$1"; else [ ! -f "$1/proposal.md" ] || st_pending_nonempty "$1"; fi
}
# ## MR 段（標題那一行之後到下一個 ## 之前）的第一個 MR 網址：別段引用的 MR 不是這張卡的。
# 不 fork：collect 每張卡都判。整段一次比對，字元類排除換行，跟 grep 逐行找第一個相同
st_mr_url() {
  local ST_SECTION re='https?://[^ )'$'\n'']+/(merge_requests|pull)/[0-9]+'
  st_section "$1" MR
  [[ $ST_SECTION =~ $re ]] && printf '%s\n' "${BASH_REMATCH[0]}"
  return 0
}
st_mr_in_report() { [ -n "$(st_mr_url "$1")" ]; }
# 把 report.md 的 `## <標題>` 段（到下一個 ## 之前）放進呼叫端的 ST_SECTION，開頭多一個換行；沒有檔或沒有這一段是空字串
st_section() { # <卡目錄> <標題>
  local c head=$'\n'"## $2[[:blank:]]*"$'\n'
  ST_SECTION=""
  [ -f "$1/report.md" ] || return 0
  IFS= read -r -d '' c < "$1/report.md" || true # -d '' 讀到檔尾一定回 1，呼叫端多半是 set -e
  c=$'\n'"${c//$'\r'/}"
  # 標題行尾端的空白跟 mr_update_url 一樣容許
  [[ $c =~ $head ]] || return 0
  c=$'\n'"${c#*"${BASH_REMATCH[0]}"}"
  ST_SECTION="${c%%$'\n''## '*}"
}
# 邏輯表產好了：`## 邏輯表` 第一個非空行是本卡的表，或使用者放行的 skip：。跟 mergeready.card_blockers 的 MAP_NOT_READY 同一條
st_map_ready() { # <卡目錄> <slug>
  local ST_SECTION first
  st_section "$1" 邏輯表
  first="${ST_SECTION#"${ST_SECTION%%[![:space:]]*}"}"; first="${first%%$'\n'*}"
  local re='^openspec/changes/([^ ]+)/logic-map\.md · [0-9a-f]{7,40}[[:blank:]]*$'
  case "$first" in skip：*) return 0 ;; esac
  [[ $first =~ $re ]] && [ "${BASH_REMATCH[1]}" = "$2" ]
}
# 使用者打得開邏輯表：檔案在，或放行不要表。只在還沒審過時看，審過之後不重產表，檔案不見由 mergeready 擋合併
st_map_openable() { # <卡目錄>
  local ST_SECTION re='^[[:space:]]*skip：'
  [ ! -f "$1/logic-map.md" ] || return 0
  st_section "$1" 邏輯表
  [[ $ST_SECTION =~ $re ]]
}
# `## MR` 段 `審過：<sha>` 的 sha，沒有這一行或不到 7 碼印空
st_approved_sha() { # <卡目錄>
  local ST_SECTION re=$'\n''審過：([0-9a-f]{7,40})([[:space:]]|$)'
  st_section "$1" MR
  [[ $ST_SECTION =~ $re ]] && printf '%s\n' "${BASH_REMATCH[1]}"
  return 0
}
# 使用者審過這支 MR：審過的 sha 在卡的分支上（本機或 remote-tracking 都算）。分支或 commit 在本機讀不到就當沒審過
st_approved() { # <top> <slug> <卡目錄>
  local sha
  sha="$(st_approved_sha "$3")"
  [ -n "$sha" ] && st_sha_on_card "$1" "$2" "$sha"
}
# pr 最後一步寫的 `## 給使用者審`：還沒寫就是 pr 沒做完，處理表上的列、推修正都在它之前
st_handed_over() { # <卡目錄>
  local ST_SECTION
  st_section "$1" 給使用者審
  [[ $ST_SECTION =~ [^[:space:]] ]]
}
st_sha_on_card() { # <top> <slug> <sha>
  local branch
  branch="$(wp_pr_field "$1" "$2" branch)"; branch="${branch:-*/$2/*}"
  [ -n "$(git -C "$1" for-each-ref --contains "$3" --count=1 --format='%(refname)' "refs/heads/$branch" "refs/remotes/*/$branch" 2>/dev/null)" ]
}
# 一張卡的 open gate 數：主殼加每個子殼（subs/<子>/gates.md，apply 把 NEEDS-USER 寫在那）
st_open_gates() {
  local f n=0
  for f in "$1/gates.md" "$1"/subs/*/gates.md; do
    [ -f "$f" ] || continue
    n=$((n + $(st_gates_file_count "$f" all)))
  done
  printf '%s' "$n"
}
# 會擋 Stop 的 open gate 數：標題或「問題:」行問「要不要接 /apply」「要不要繼續？」這類接站問題的不算（接站不用問，continue.md）；
# drive 略過的引述裁示 gate 也不算：drive 不停在它，Stop hook 再當它是合法停點，未勾 task 就沒人擋。主殼加每個子殼
st_open_gates_blocking() {
  local f n=0
  for f in "$1/gates.md" "$1"/subs/*/gates.md; do
    [ -f "$f" ] || continue
    n=$((n + $(st_gates_file_blocking "$f")))
  done
  printf '%s' "$n"
}
st_gates_file_blocking() { st_gates_file_count "$1" blocking; } # <gates.md>
# 讓 drive 停下的 open gate 數：引述使用者裁示的 gate 不算，它照裁示的預設往下走。主殼加每個子殼
st_open_gates_drive() {
  local f n=0
  for f in "$1/gates.md" "$1"/subs/*/gates.md; do
    [ -f "$f" ] || continue
    n=$((n + $(st_gates_file_count "$f" drive)))
  done
  printf '%s' "$n"
}
# <gates.md> <all|blocking|drive>：open gate 數，blocking 不算只問接站的，blocking 與 drive 都不算引述裁示的。
# 引述裁示的 gate：holds: no、沒有 建議:、不是 approval、不是代跑（needs: 或 by: 行），而且 ruling: 的原文在它的問題行、
# 也對得到卡 inbox.md 帶裁示標記的行或使用者的裁示列（rulings.py backed）。少一樣就照算：worker 在使用者才能答的 gate 加一行躲不過 drive。
# 帶 blocks-from: apply 的（dispatch 開的 install-deps）在同目錄還沒有 tasks.md 時不算：explore／grill／propose 用不到依賴。gateowed.py 的 gates_in_force 同一條
st_gates_file_count() {
  local early=0 out l n
  local -a cands=()
  [ -f "${1%/*}/tasks.md" ] || early=1
  # 以位元組比對：寫到一半的 gates.md 結尾切在中文字中間時，UTF-8 locale 的 awk 會失敗。
  # 最後一行是直接算的數；前面每行是一個候選引述裁示 gate 的 id，由 rulings.py 讀它的 ruling 與問題行對證據
  out="$(LC_ALL=C awk -v mode="$2" -v early="$early" '
    function flush() {
      if (open && !(early && later) && (mode == "all" || (mode == "blocking" && (!ask || appr)) || mode == "drive")) {
        if (mode != "all" && holdsno && !advice && !appr && !run && ruling) print id
        else n++
      }
      open = 0; ask = 0; appr = 0; later = 0; holdsno = 0; advice = 0; run = 0; ruling = 0
    }
    /^## / { flush(); id = $0; sub(/^## /, "", id); sub(/[ \t\r]+$/, "", id) }
    /^status:[ \t]*open[ \t]*$/ { open = 1 }
    /^holds(:|：)[ \t]*no[ \t]*$/ { holdsno = 1 }   # 四行都收全形冒號（D31、D35）
    /^建議(:|：)/ { advice = 1 }   # 跟 rulings.py 的 gate_field 一樣
    /^(needs|by)(:|：)/ { run = 1 }
    /^ruling(:|：)[ \t]*[^ \t\r]/ { ruling = 1 }
    /^blocks-from:[ \t]*apply[ \t]*$/ { later = 1 }
    /^type:[ \t]*approval[ \t]*$/ { appr = 1 }   # 核准只有人能答，不管問法
    /^(## |問題:).*要不要(接|派|繼續)([ ]*\/|[ ]*下一|\?|？|：|$)/ { ask = 1 }
    END { flush(); print n + 0 }
  ' "$1")"
  [[ "$out" == *$'\n'* ]] || { printf '%s' "$out"; return 0; }
  while IFS= read -r l; do cands+=("$l"); done <<< "${out%$'\n'*}"
  # 子殼的 gate 由 rulings.py 往上找主殼的 inbox.md，裁示列讀主殼與每個子殼的 decisions.tsv。
  # 對不了證據（python 不在）就照算，寧可多停
  if { [ -n "${OPSX_PY:-}" ] || opsx_python_load; } && n="$("$OPSX_PY" -I "$ST_LIB/rulings.py" backed "$1" "${cands[@]}" 2>/dev/null)"; then
    printf '%s' "$(( ${out##*$'\n'} + ${#cands[@]} - n ))"   # n：對得到證據的個數
  else
    printf '%s' "$(( ${out##*$'\n'} + ${#cands[@]} ))"
  fi
}
# slug 是 PR 名或 PR 底下的 change 名，印該 PR 的 <field>（branch、status）；對不到印空。
# 用 awk 不用 chain.py 的 load_workplan：collect 每張卡都判 stage，router 每句 prompt 都判，不能每次 fork python。
wp_pr_field() { # <top> <slug> <field>
  [ -f "$1/openspec/workplan.yaml" ] || return 0
  awk -v s="$2" -v k="$3" '
    function ind() { match($0, /^ */); return RLENGTH }
    function val(  v) { v = $0; sub(/^ *(- )?[A-Za-z_-]+: */, "", v); sub(/ +#.*$/, "", v); if (v == "null" || v == "~") return ""; gsub(/^["\047]|["\047]$/, "", v); return v }
    # 項目縮排取該層第一個 `- name:` 的縮排：YAML 序列可以和 `prs:` / `changes:` 同縮排，也可以更深
    BEGIN { pi = -1; pii = -1; ci = -1; cii = -1 }
    /^ *prs:/ { pi = ind(); pii = -1; ci = -1; cii = -1; pr = ""; next }
    /^ *changes:/ { ci = ind(); cii = -1; next }
    /^ *- name:/ {
      i = ind()
      if (ci >= 0) {
        if (cii < 0 && i >= ci) cii = i
        if (i == cii) { if (hit == "" && val() == s) hit = pr; next }
        if (cii >= 0 && i > cii) next
        ci = -1; cii = -1
      }
      if (pi >= 0) {
        if (pii < 0 && i >= pi) pii = i
        if (i == pii) { pr = val(); ki = i + 2; if (hit == "" && pr == s) hit = pr; next }
        if (pii >= 0 && i > pii) next
      }
      pi = -1; pii = -1; pr = ""; next
    }
    ci >= 0 && $0 !~ /^ *(#|$)/ && ind() <= ci && $0 !~ /^ *- / { ci = -1; cii = -1 }
    pi >= 0 && $0 !~ /^ *(#|$)/ && ind() <= pi && $0 !~ /^ *- / { pi = -1; pii = -1; pr = "" }
    pr != "" && ci < 0 && ind() == ki && index($0, k ":") == ki + 1 { f[pr] = val() }
    END { if (hit != "") print f[hit] }
  ' "$1/openspec/workplan.yaml"
}
st_workplan_merged() { [ "$(wp_pr_field "$1" "$2" status)" = merged ]; } # <top> <slug>
# 這個 PR 本來就不開 MR（workplan 的 mr: none），且 branch 相對 <primary remote>/main 沒有自己的 commit：沒東西可推，下一站是 archive。
# 成立回 0、不印；不成立回 1，標了 mr 卻判不成時印一行原因（沒標 mr、或 PR 已 merged 不印）。
# branch 或 base 查不到都不成立，交回 pr 處理。workplan 沒標就不跑 git，collect 掃整個 repo 時不多 fork。
st_no_mr_why() { # <top> <slug>
  local mr branch base n
  mr="$(wp_pr_field "$1" "$2" mr)"
  [ -n "$mr" ] || return 1
  ! st_workplan_merged "$1" "$2" || return 1   # 已 merged 的 PR 是做完了，不是還在等 /archive
  [ "$mr" = none ] || { printf 'mr: %s 不認得，只認 none\n' "$mr"; return 1; }
  branch="$(wp_pr_field "$1" "$2" branch)"
  [ -n "$branch" ] || { printf 'workplan 沒寫 branch\n'; return 1; }
  base="$(primary_remote "$1")/main"
  git -C "$1" show-ref --verify --quiet "refs/heads/$branch" || { printf '本地 branch %s 查不到\n' "$branch"; return 1; }
  git -C "$1" show-ref --verify --quiet "refs/remotes/$base" || { printf '%s 查不到\n' "$base"; return 1; }
  n="$(git -C "$1" rev-list --count "$base..refs/heads/$branch" 2>/dev/null)"
  [ "$n" = 0 ] && return 0
  printf 'branch 有 %s 個自己的 commit\n' "${n:-?}"
  return 1
}
st_no_mr_done() { st_no_mr_why "$1" "$2" >/dev/null; } # <top> <slug>
# mr: none 卡 review 確認的內容雜湊（印不帶 content: 的雜湊）。openspec/ 不在 git 裡、HEAD 不會動，只能看檔的內容。
# 檔有三類，路徑都相對 <top>：tasks.md 出現的每個 openspec/… 路徑；tasks.md 用卡內相對路徑點名的 specs/…，照卡目錄解析成
# <card>/specs/…（前面緊接字母、數字、/ . - 的不算，openspec/specs/… 裡的 specs/… 因此不另算）；本卡 specs/ 底下的每個檔
# （名字以 . 開頭的不算：Finder 的 .DS_Store、編輯器暫存檔會自己冒出來），用 LC_ALL=C 排序接在點名的檔後面。
# delta 是 mr: none 卡的交付物，有沒有算進來不能看 tasks.md 有沒有寫到它。
# 全部去重、照出現順序；每檔一行「路徑<TAB>git hash-object」，整串再 hash-object。
# 反引號包起來的路徑整條算（檔名含中文時要這樣寫）；沒包的路徑到空白、引號、反引號、, | [ ] ( )、全形標點或中文字為止
# （「spec.md的需求」算 spec.md，逗號串起的兩條路徑分開算），
# 再去掉結尾的 #錨點、:行號（review 寫 R task 的 path:line）、粗體的 **（單個 * 是佔位）、> 與句尾標點；之後還含 < * { 的是佔位寫法，不算。
# 不算的檔：目錄（說明文字常提 openspec/changes/）；review 會改的本卡 report.md、status.json、decisions.tsv、gates.md；
# 本卡 proposal.md、design.md（review 寫的 R task 會用 path:line 點名它們，算進去的話寫進 design.md 的修正也會要求重審）。
# openspec/workplan.yaml 照算：只調依賴順序的卡改的就是它，不算進去這種卡確認後再改也不會重審。
# 不存在的檔那一行是「路徑<TAB>missing」：刪檔或搬檔照樣讓雜湊變，review 確認過刪掉後的狀態就對得上。
# 回 0 印雜湊；有一個檔在卻讀不了、抽路徑的 perl 或列 specs/ 的 find 失敗回 1，stderr 寫原因（Stop hook 當作沒涵蓋）；
# 沒點名任何檔、卡也沒有 specs/ 檔時回 3 不印（沒有內容可確認）。
# opsx content-hash 與 Stop hook 都呼叫這一份，review 寫的跟 hook 算的才會一樣。
st_content_hash() { # <top> <card dir>
  local p h paths spec_files="" lines="" card="${2#"$1"/}"
  [ -f "$2/tasks.md" ] || return 1
  # perl 跑不起來時是算不出，不是沒點名檔：回 1 讓 Stop hook 要求重跑 review（D34）
  paths="$(perl -CSD -Mutf8 -ne 'BEGIN { $c = shift @ARGV } while (m{`((?:openspec|specs)/[^`\s]+)`|(openspec/[^\s`"'\'',|\[\]()，。、；：（）「」！？【】『』\p{Han}]+)|(?<![\w/.-])(specs/[^\s`"'\'',|\[\]()，。、；：（）「」！？【】『』\p{Han}]+)}g) { (my $p = $1 // $2 // $3) =~ s/#.*$//; $p =~ s/:\d+(?:-\d+)?$//; $p =~ s/(?:\*\*|[>.:;])+$//; $p = "$c/$p" if $p =~ m{^specs/}; print "$p\n" unless $p =~ /[<*{]/ }' "$card" "$2/tasks.md")" \
    || { printf '從 tasks.md 抽不出路徑（perl 失敗）\n' >&2; return 1; }
  if [ -d "$2/specs" ]; then
    spec_files="$(set -o pipefail && cd "$1" && find "$card/specs" -type f ! -name '.*' | LC_ALL=C sort)" \
      || { printf '列不出 %s/specs 底下的檔（find 失敗）\n' "$card" >&2; return 1; }
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in
      "$card"/report.md|"$card"/status.json|"$card"/decisions.tsv|"$card"/gates.md|"$card"/proposal.md|"$card"/design.md) continue ;;
    esac
    [ -d "$1/$p" ] && continue
    if [ ! -e "$1/$p" ]; then
      h=missing
    else
      h="$(git hash-object --no-filters "$1/$p" 2>/dev/null)" || { printf '讀不了 %s\n' "$p" >&2; return 1; }
    fi
    lines+="$p"$'\t'"$h"$'\n'
  done < <(printf '%s\n%s\n' "$paths" "$spec_files" | awk '!seen[$0]++')
  [ -n "$lines" ] || return 3
  printf '%s' "$lines" | git hash-object --stdin
}
# 這一站能不能送 /opsx-workflow:<stage> 給 agent：一般各站可以；archive 只有沒 MR、還沒歸檔的卡可以，workplan 已 merged 的卡沒東西要送
st_sendable_stage() { # <top> <slug> <stage>
  case "$3" in
    explore|grill|propose|apply|review|pr|babysit) return 0 ;;
    archive) st_no_mr_done "$1" "$2" ;;
    *) return 1 ;;
  esac
}
# 只看 frontmatter（第一行是 --- 才算有）裡第一個 split_into:；空值、[]、""、''、~、null 算沒拆
st_split_into() {
  local line n=0 empty='^(\[ *\]|""|'"''"'|~|null)?$'
  [ -f "$1/inbox.md" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n+1))
    case "$line" in
      ---*) [ "$n" -eq 1 ] && continue; return 0 ;;
      *) [ "$n" -eq 1 ] && return 0 ;;
    esac
    case "$line" in split_into:*) ;; *) continue ;; esac
    line="${line#split_into:}"; line="${line#"${line%%[! ]*}"}"; line="${line%$'\r'}"
    case "$line" in "#"*) line="" ;; *" #"*) line="${line%% #*}"; line="${line%"${line##*[! ]}"}" ;; esac
    [[ $line =~ $empty ]] || printf '%s\n' "$line"
    return 0
  done < "$1/inbox.md"
}

# 印「階段 · slug · kind · Read 清單」。沒卡印 explore。
stage_of() { # <top> <slug> [session 的 worktree]
  local top="$1" slug="$2" d kind why late
  d="$(st_card_dir "$1" "$2")"
  if [ -z "$slug" ] || [ ! -d "$d" ]; then printf 'explore · （沒有對到卡，先建殼）· — · skills/explore/SKILL.md\n'; return; fi
  kind="$(st_card_kind "$d")"; kind="${kind:-dev}"
  local pb="skills/apply/references/playbooks" reads split
  case "$kind" in
    chore|ops) pb="" ;;
    experiment) pb="$pb/hillclimb.md · $pb/eval.md · " ;;
    *) pb="$pb/${kind}.md · " ;;
  esac
  reads="skills/apply/SKILL.md · ${pb}skills/tdd/SKILL.md"
  split="$(st_split_into "$d")"
  if [ -n "$split" ]; then printf 'split · %s · %s · 已拆成 %s，這張不再往下做\n' "$slug" "$kind" "$split"; return; fi
  if st_workplan_merged "$top" "$slug"; then printf 'archive · %s · %s · skills/archive/SKILL.md\n' "$slug" "$kind"; return; fi
  if [ -f "$d/report.md" ]; then
    if st_mr_in_report "$d"; then
      if [ "$(st_tasks_open "$d")" -gt 0 ]; then printf 'apply · %s · %s · %s（MR 已開，先把 task 做完）\n' "$slug" "$kind" "$reads"
      elif ! st_map_ready "$d" "$slug"; then printf 'pr · %s · %s · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，邏輯表還沒產好）\n' "$slug" "$kind"
      elif st_approved "$top" "$slug" "$d"; then printf 'babysit · %s · %s · skills/babysit/SKILL.md（使用者審過了，做到可以合併）\n' "$slug" "$kind"
      elif ! st_map_openable "$d"; then printf 'pr · %s · %s · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，logic-map.md 不見了，要重產）\n' "$slug" "$kind"
      elif st_handed_over "$d"; then printf 'wait · %s · %s · 等你審：MR 與邏輯表都好了，使用者審完跑 opsx approve %s --sha <審的版本>，這一站不做事\n' "$slug" "$kind" "$slug"
      else printf 'pr · %s · %s · skills/pr/SKILL.md · skills/pr/references/mr-note.md（MR 已開，給使用者審的訊息還沒寫）\n' "$slug" "$kind"; fi
    elif [ -f "$d/tasks.md" ] && [ "$(st_tasks_open "$d")" -gt 0 ]; then printf 'apply · %s · %s · %s（review 退回了 task，先做完）\n' "$slug" "$kind" "$reads"
    elif late="$(late_gate_ids "$d")" && [ -n "$late" ]; then
      late="${late//$'\n'/、}"
      printf 'review · %s · %s · skills/review/SKILL.md · skills/review/references/ponytail-review.md（gate %s 在 review 之後才答，答案還沒寫回 design.md）\n' "$slug" "$kind" "$late"
    elif why="$(st_no_mr_why "$top" "$slug")"; then printf 'archive · %s · %s · skills/archive/SKILL.md（沒有 MR：workplan mr: none、branch 沒有 commit）\n' "$slug" "$kind"
    else printf 'pr · %s · %s · skills/pr/SKILL.md · skills/pr/references/mr-note.md%s\n' "$slug" "$kind" "${why:+（workplan mr: $(wp_pr_field "$top" "$slug" mr)，但 ${why}）}"; fi; return
  fi
  if [ -f "$d/tasks.md" ]; then
    if [ "$(st_tasks_open "$d")" -gt 0 ]; then printf 'apply · %s · %s · %s\n' "$slug" "$kind" "$reads"; return; fi
    if ! why="$(st_tests_verdict "$top" "$slug" "${3:-}")"; then printf 'apply · %s · %s · %s（tasks 全勾但測試紀錄不是全綠：%s。前景跑這些檔、不接 pipe，hook 才記得到）\n' "$slug" "$kind" "$reads" "$why"; return; fi
    printf 'review · %s · %s · skills/review/SKILL.md · skills/review/references/ponytail-review.md\n' "$slug" "$kind"; return
  fi
  if [ -f "$d/explore.md" ]; then
    if [ -n "$(check_explore "$d")" ]; then printf 'explore · %s · %s · skills/explore/SKILL.md（explore.md 的 ## 步驟 不齊，opsx check %s）\n' "$slug" "$kind" "$slug"; return; fi
    if st_needs_grill "$d" && [ "$kind" != chore ] && [ "$kind" != bug-fix ]; then printf 'grill · %s · %s · skills/grill/SKILL.md\n' "$slug" "$kind"; return; fi
    printf 'propose · %s · %s · skills/propose/SKILL.md\n' "$slug" "$kind"; return
  fi
  printf 'explore · %s · %s · skills/explore/SKILL.md\n' "$slug" "$kind"
}
stage_name() { local s; s="$(stage_of "$1" "$2" "${3:-}")";printf '%s\n' "${s%% *}"; }

st_gates_total() { [ -f "$1/gates.md" ] || { printf 0; return; }; grep -c '^## ' "$1/gates.md" || true; }
# drive 送出階段指令前後各取一次，不同就算「有動」：階段、status.json 的 at、tasks 勾數、gate 數。
# shortcut: [已評估] 不做每站專屬判斷，漏判只多開一個 gate 給人；status.json 被別的流程刷新時誤判有動，退回照階段繼續送
stage_fingerprint() { # <top> <slug>
  local d="$1/openspec/changes/$2" at=""
  [ ! -f "$d/status.json" ] || at="$(jq -r '.at // ""' "$d/status.json")"
  printf '%s|%s|%s|%s\n' "$(stage_name "$1" "$2")" "$at" "$(st_tasks_done "$d")" "$(st_gates_total "$d")"
}

# 舊 spec-driven 的 change：.openspec.yaml 沒有 schema: opsx，inbox.md 不存在或只有空白。看板只計數、router 清單不列。
# 只用 builtin：真 repo 裡有幾百張舊卡，每張 fork 一次 stage 判斷就是十幾秒。
collect_is_legacy() { # <change dir>
  local line inbox
  if [ -f "$1/.openspec.yaml" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      [[ $line =~ ^schema:[[:space:]]*opsx[[:space:]]*$ ]] && return 1
    done < "$1/.openspec.yaml"
  fi
  if [ -f "$1/inbox.md" ]; then
    # [:space:] 依 locale：先刪掉全形空白 U+3000 與 NBSP 的位元組，沒有 LANG 的啟動方式（launchd、nohup）下也算空白
    inbox=$(<"$1/inbox.md"); inbox=${inbox//$'\xe3\x80\x80'/}; inbox=${inbox//$'\xc2\xa0'/}
    [[ $inbox =~ [^[:space:]] ]] && return 1
  fi
  return 0
}

# 進行中的主殼，每行印一項 `/opsx-workflow:<stage> <slug>`，slug 字母序。archive 目錄、舊卡、已拆的卡不列；子殼在 subs/ 底下，glob 碰不到。
active_changes() { # <top>
  local d slug stage
  for d in "$1"/openspec/changes/*/; do
    d="${d%/}"; slug="${d##*/}"
    [ -d "$d" ] && [ "$slug" != archive ] || continue
    if collect_is_legacy "$d"; then continue; fi
    stage="$(stage_name "$1" "$slug")"
    if [ "$stage" != split ]; then printf '/opsx-workflow:%s %s\n' "$stage" "$slug"; fi
  done
}
