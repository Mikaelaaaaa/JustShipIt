#!/usr/bin/env bash
# Stop：branch 對到的卡，agent 要停時依 stage_name 看下一站。要擋就 block 並說原因：
#   有等人答的 open gate（會擋的 gate 扣掉「卡在接」）時每一站都放行；dispatch 條目有 released_at（opsx release 放掉）時也放行。其餘：
#   有 tasks.md 且沒有會擋的 open gate 時主殼或子殼 spec 不合 Gherkin 寫法；apply 站 tasks.md 仍有 - [ ]、status.json tests 不是 green、有 commit 但 review 沒跑
#   （report.md 有「確認: <sha>」且 HEAD 等於該 sha 時不算）、report.md 的「待修（範圍內）」還有項目、workplan mr: none 的卡待修清空後沒有「確認: content:<雜湊>」或跟點名的 openspec 檔現在的內容對不上；
#   explore 站（explore.md 已存在、卡建立日期晚於 2026-11-10）## 步驟 不齊；
#   grill / propose / pr / babysit 站該 invoke 下一站而沒有會擋的 open gate；
#   wait 站（等你審：MR 與邏輯表都好了、使用者還沒審過）一律放行；
#   babysit 站若 forge 說 MR 已合併（workplan 還沒標 merged），下一站改成 /archive；
#   workplan 標 mr: none 且 branch 沒有 commit 的卡在 archive 站也推 /archive（workplan 標 merged 的 archive 站不推）。
# dispatch.json 把卡、它的 @<feature> session 或 worktree 名條目標成 stopped（人按了停止）時一律放行，擋停次數歸零。
# 同一站最多擋 MAX_BLOCKS 次，再停就由這支 hook 寫「卡在接 /<站>」gate 放行；不看 stop_hook_active。
# 背景工作（Monitor、背景 Bash、背景 subagent）還在跑時放行且不計次；「卡在接」gate 剛答覆的那一輪照擋但不計次。
# 要求檔 §8.5。
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
source "$OPSX_ROOT/bin/lib/common.sh"
source "$OPSX_ROOT/bin/lib/mr.sh"
source "$OPSX_ROOT/bin/lib/check.sh"

MAX_BLOCKS=3
# 這支 hook 在 hooks.json 只有 10 秒：forge 查詢（mr_forge）最多 5 秒，逾時當查不到。
# 呼叫端設了 1 到 5 的整數就用它；沒設、0（mr_forge 的 alarm 0 等於不限時）、非數字或更大一律用 5，超過 10 秒 hook 會被殺掉。
# babysit 站查 forge 前再取它與 mr_stop_timeout（6 減已用秒數，1 到 5 秒）的較小值
MR_STOP_BUDGET=5
case "${OPSX_MR_TIMEOUT:-}" in ''|*[!0-9]*) OPSX_MR_TIMEOUT=$MR_STOP_BUDGET ;; esac
[ "$OPSX_MR_TIMEOUT" -ge 1 ] && [ "$OPSX_MR_TIMEOUT" -le "$MR_STOP_BUDGET" ] || OPSX_MR_TIMEOUT=$MR_STOP_BUDGET
export OPSX_MR_TIMEOUT

# report.md 的「確認: <sha>」涵蓋 HEAD：sha 就是 HEAD，或 HEAD 是 sha 的後代、第一父鏈上 sha 到 HEAD 之間沒有一般 commit
# （第一父鏈只走這個 branch 自己的 commit；合併 base 分支帶進來的 commit 在第二父鏈上）
confirmed_covers_head() { # <確認的 sha> <HEAD sha>
  local cwd c; cwd="$(hook_cwd)"
  c="$(git -C "$cwd" rev-parse "$1" 2>/dev/null)" || return 1
  [ "$c" = "$2" ] && return 0
  git -C "$cwd" merge-base --is-ancestor "$c" "$2" 2>/dev/null || return 1
  [ -z "$(git -C "$cwd" rev-list --first-parent --no-merges "$c..$2")" ] || return 1
  # 第一父鏈上的每個 merge commit：除了第一父，每個父（章魚合併有好幾個）都要已經在某個 remote-tracking 分支裡
  # （合併的是遠端的分支，不是本地沒審查過的側枝）。
  # shortcut: [已評估] 只查父在不在某個 remote-tracking 分支，不認是不是 base 分支，也不比對 merge commit 自己的內容（衝突解決時多加的改動）；Stop hook 是流程提醒不是安全邊界（agent 本來就能自己寫 確認: 那一行），要擋刻意繞過時改成父要是 origin/<base> 的祖先、樹要等於 git merge-tree 的結果
  local m p
  while read -r m; do
    while read -r p; do
      [ -n "$(git -C "$cwd" branch -r --contains "$p" 2>/dev/null)" ] || return 1
    done < <(git -C "$cwd" rev-parse "$m^@" 2>/dev/null | tail -n +2)
  done < <(git -C "$cwd" rev-list --first-parent --merges "$c..$2")
  return 0
}

# 印要擋的原因；空字串表示放行。
stop_reason() { # <dir> <slug> <stage>
  local d="$1" slug="$2" stage="$3" open missing last_commit report_ts confirmed head_sha why content_hash hash_rc no_mr
  # 等人答的 gate、背景的 subagent 與 reviewer 是合法的等待，事實欄位的檢查排在它們後面
  if [ "$(st_open_gates_blocking "$d")" -eq 0 ] && ! st_subagent_running "$d" && ! st_review_running "$d"; then
    missing="$(check_facts "$d")"
    if [ -n "$missing" ]; then
      printf '%s' "facts|opsx：${slug} 或它開出去的卡缺事實欄位（opsx check ${slug}）：
$missing
開卡用 opsx new --name <描述性卡名> --kind-of-work …（incident 加 --impact 與 --evidence；卡名會是 PR 名和 branch 名）；手寫的卡補 inbox.md 的 kind_of_work、impact、evidence。補齊再停；事實查不到就用寫檔工具（Edit／Write／apply_patch）寫 gates.md 說缺哪一欄、為什麼，不要編 evidence。"
      return 0
    fi
  fi
  # 等人答的 gate 開著就是合法停點，哪一站都一樣。hook 自己開的「卡在接」不算：它走下面原本的計數，答完那一輪照擋不計次要靠它
  [ "$(st_open_gates_blocking "$d")" -gt "$(stuck_gates_open "$d")" ] && return 0
  if [ "$stage" = explore ]; then
    [ -f "$d/explore.md" ] || return 0
    missing="$(check_explore "$d")"
    [ -n "$missing" ] || return 0
    [ "$(st_open_gates_blocking "$d")" -gt 0 ] && return 0
    printf '%s' "explore|opsx：${slug} 的 explore.md ## 步驟 不齊（opsx check ${slug}）：
$missing
補齊再停。"
    return 0
  fi
  if [ -f "$d/tasks.md" ]; then
    if [ "$(st_open_gates_blocking "$d")" -eq 0 ]; then
      # 插件的 artifacts-specs.yaml 沒有禁用模糊詞那行時 check_gherkin 會 die。Stop hook 的 exit 2 是擋停且不受 MAX_BLOCKS 限制，
      # agent 會停不下來，所以用 1：Claude Code 只顯示 stderr，照樣放行
      missing="$(spec_format_msg "$d" "$slug" "改好 spec 再停。")" || exit 1
      if [ -n "$missing" ]; then
        printf '%s' "apply|$missing"
        return 0
      fi
      # tasks.md 是 agent 寫的，併入發生在它讀完 inbox.md 之後、寫完 tasks.md 之前就會被漏掉；這裡補查
      missing="$(check_merged "$d")"
      if [ -n "$missing" ]; then
        printf '%s' "apply|opsx：${slug} 有併入的項目沒有去處（opsx check ${slug}）：
$missing
補成 tasks.md 的 task，或 opsx split-out 拆出去，再停。"
        return 0
      fi
    fi
    if [ -d "$d/subs" ] && [ "$(st_open_gates "$d")" -eq 0 ]; then
      missing="$(check_subs "$d" --hook)"
      if [ -n "$missing" ]; then
        printf '%s' "apply|opsx：${slug} 的子殼不齊（opsx check ${slug}）：
$missing
補齊再停。"
        return 0
      fi
    fi
    open="$(tasks_open "$d")"
    if [ "$open" -gt 0 ]; then
      [ "$(st_open_gates_blocking "$d")" -gt 0 ] && return 0
      # 子 change 的 subagent 在背景做：session 只能等通知，不算沒接站
      st_subagent_running "$d" && return 0
      printf '%s' "apply|opsx：$slug 的 tasks.md 還有 $open 個 task 沒勾。要停下來就先把做到一半的 task 做完勾起來（測試綠才准勾），或用寫檔工具（Edit／Write／apply_patch）寫 gates.md 說明卡在哪；不要帶著半個 task 收工。要繼續就 invoke /opsx-workflow:apply ${slug}，不要問要不要接。"
      return 0
    fi
    # mr: none 卡沒有紅轉綠，子句出處與衝突比對代替它；agent 讀過規則還是會漏，所以擋停時附規則原文。
    # 有 report.md 就是過了 apply，review 之後的站不因此趕回 apply
    missing=""
    [ -f "$d/report.md" ] || missing="$(check_clauses "$(repo_top)" "$slug" "$(session_wt)")"
    if [ -n "$missing" ]; then
      printf '%s' "apply|opsx：${slug} 是 mr: none 的規格卡，tasks.md 的子句出處或衝突比對不齊（opsx check ${slug}）：
$missing
補齊再停。apply skill「spec-only 卡」一節原文：
$(spec_only_rule)"
      return 0
    fi
    if ! why="$(st_tests_verdict "$(repo_top)" "$slug" "$(session_wt)")"; then
      printf '%s' "apply|opsx：$slug tasks 全勾，但測試紀錄不是全綠：${why}。在 worktree 根前景跑這些測試檔（指令後不接 pipe 或重導，hook 才記得到），全綠再停。"
      return 0
    fi
    # review 在背景開 reviewer 時主 agent 會結束 turn：status.json 還在 review 中間步就是在等，不算沒接站
    st_review_running "$d" && return 0
    if [ ! -f "$d/report.md" ]; then
      [ "$(st_open_gates_blocking "$d")" -gt 0 ] && return 0
      printf '%s' "review|opsx：$slug tasks 全勾、測試綠，但還沒 review。跑 /opsx-workflow:review $slug 產 report.md 再停。"
      return 0
    fi
    # 確認: <sha> 之後這個 branch 自己沒有新的一般 commit（只合併了 base 分支，merge commit 與它帶進來的別人的 commit 不算）就視同確認過
    # archive 站到這裡只會是沒 MR 的卡：HEAD 相對 <primary remote>/main 沒有自己的 commit 時，HEAD 較新只是快轉到了較新的 main，沒有東西要重審。
    # 看 HEAD 而不是 workplan 的 branch：session 可能在另一個 branch 上 commit
    # 有 MR 就不再要求重審：整支 PR 只 review 一次，之後的改動由 babysit 判斷行為有沒有變，report 時間也就不讀
    # 是不是無 MR 卡只看 workplan 的 mr: none：report.md 留著舊 ## MR 段落、本地分支或主線不在，都不關掉重審。
    # 這裡只讀 workplan（一次 awk），不查 git 也不查 forge，forge 掛住時 hook 仍留得出時間放行
    no_mr=0; [ "$(wp_pr_field "$(repo_top)" "$slug" mr)" = none ] && no_mr=1
    # 只取第一個詞：範本在同一行帶 <!-- 註解 -->，照抄時後面的字不算確認內容
    confirmed="$(sed -n 's/^確認: *\([^ 	<]*\).*/\1/p' "$d/report.md" | head -1)"
    # 無 MR 卡的 content: 確認行跟 commit 無關：這一關不判，交給下面的內容雜湊比對。
    # 卡改成要開 MR 後還留著 content: 確認行時照判，認不得 sha 就送回 review 一次
    if { [ "$no_mr" -eq 0 ] || [ "${confirmed#content:}" = "$confirmed" ]; } && ! st_mr_in_report "$d" \
      && { [ "$stage" != archive ] || [ "$(git -C "$(hook_cwd)" rev-list --count "$(primary_remote "$(hook_cwd)")/main..HEAD" 2>/dev/null)" != 0 ]; }; then
      last_commit="$(git -C "$(hook_cwd)" log -1 --format=%ct 2>/dev/null || echo 0)"
      # 1 是 report.md 剛被刪，當成時間 0。其他退出碼是 perl 跑不起來（127 找不到、126 不能執行）：
      # grant gate 也靠 perl，agent 連 Bash 都跑不了，擋下只會空轉，交給主流程放行
      report_ts="$(file_mtime "$d/report.md")" || {
        why=$?
        [ "$why" = 1 ] || { printf '%s' "noperl|perl 跑不起來（退出碼 ${why}），讀不到 report.md 的修改時間，裝好或修好 perl 再派"; return 0; }
        report_ts=0
      }
      head_sha="$(git -C "$(hook_cwd)" rev-parse HEAD 2>/dev/null)"
      if [ "$last_commit" -gt "$report_ts" ] && { [ -z "$confirmed" ] || ! confirmed_covers_head "$confirmed" "$head_sha"; }; then
        printf '%s' "review|opsx：$slug 在 report.md 之後又有新 commit，review 沒涵蓋到。再跑一次 /opsx-workflow:review $slug 再停。"
        return 0
      fi
    fi
    if awk '/^### 待修（範圍內）/{on=1; next} /^#/{on=0} on && /^- /{f=1} END{exit !f}' "$d/report.md"; then
      # 走到這裡 tasks 已全勾，apply 沒事可做；review 的確認 pass 清掉待修，沒修好會取消勾選再送 apply
      printf '%s' "review|opsx：$slug 的 report.md 在「待修（範圍內）」還有項目，R task 都勾了。invoke /opsx-workflow:review ${slug} 跑確認 pass，不要問要不要接。"
      return 0
    fi
    # mr: none 卡只改 openspec/（不在 git 裡），沒有 commit 可比：待修清空後確認行一定要是點名檔現在的內容雜湊，
    # 沒有確認行或寫成 sha 都不算涵蓋。tasks.md 沒點名任何 openspec 檔（st_content_hash 回 3）時沒有內容可確認，不擋
    if [ "$no_mr" -eq 1 ]; then
      hash_rc=0; content_hash="$(st_content_hash "$(repo_top)" "$d" 2>/dev/null)" || hash_rc=$?
      if [ "$hash_rc" -ne 3 ] && { [ "$hash_rc" -ne 0 ] || [ "content:$content_hash" != "$confirmed" ]; }; then
        printf '%s' "review|opsx：$slug 的 openspec 檔在 review 確認之後改過、刪掉、讀不了，或 report.md 沒有 content 確認行，review 沒涵蓋到。再跑一次 /opsx-workflow:review $slug 再停。"
        return 0
      fi
    fi
  fi
  case "$stage" in
    grill|propose|pr|babysit|archive) ;;
    *) return 0 ;;
  esac
  [ "$(st_open_gates_blocking "$d")" -gt 0 ] && return 0
  local mr="" mr_err=""
  if [ "$stage" = babysit ]; then
    # forge 說合併了但 workplan 還沒標 merged（標它是 /archive 與 coordinate 的事）：下一站是 /archive，不是 babysit
    if [ "$mr_rc" -eq 0 ]; then
      mr="$mr_out"
      mr_err="$(printf '%s' "$mr" | jq -r '.error // empty')"
      [ -z "$(printf '%s' "$mr" | jq -r '.merged_at // empty')" ] || stage=archive
    else
      mr_err="$(mr_fail_text "$mr_rc" "$mr_stderr" "$mr_out")"
    fi
  fi
  [ "$stage" = babysit ] && grep -q '^babysit:' "$d/report.md" && return 0
  printf '%s' "${stage}|opsx：${slug} 的下一站是 /opsx-workflow:${stage}。現在用 Skill 工具 invoke opsx-workflow:${stage}，args ${slug}，不要問要不要接。真有只有使用者能答的問題，用 Edit 或 Write 寫進 gates.md（標題不要寫「要不要接」）。"
  [ "$stage" = babysit ] && printf '%s' " babysit 做完一次 pass 要在 report.md 的 ## MR 底下寫一行 babysit: <時間>。"
  [ -z "$mr_err" ] || printf '%s' " MR 合併狀態查不到，先照 babysit 處理：${mr_err}"
  return 0
}

# 這一站的「卡在接」gate（標題 `卡在接 /<站>` 或 `卡在接 /<站> #<n>`）有沒有 open
titled_gate_open() { # <dir> <站>
  [ -f "$1/gates.md" ] || return 1
  awk -v t="## 卡在接 /$2" '/^## /{cur = ($0 == t || index($0, t " #") == 1)} cur && /^status:[ \t]*open[ \t]*$/{found = 1} END{exit !found}' "$1/gates.md"
}

# open 的「卡在接」gate 數（只寫在主殼的 gates.md）
stuck_gates_open() { # <dir>
  [ -f "$1/gates.md" ] || { printf 0; return; }
  awk '/^## /{cur = ($0 ~ /^## 卡在接 \//)} cur && /^status:[ \t]*open[ \t]*$/{n++} END{print n + 0}' "$1/gates.md"
}

# 任何一站的「卡在接」gate 有沒有 open
stuck_gate_any_open() { # <dir>
  [ -f "$1/gates.md" ] || return 1
  awk '/^## /{cur = ($0 ~ /^## 卡在接 \//)} cur && /^status:[ \t]*open[ \t]*$/{found = 1} END{exit !found}' "$1/gates.md"
}

# 標題帶流水號：答完的舊 gate 跟新 gate 同名的話，opsx answer 只找得到第一個。
# 取現有 #N 的最大值加一（gates.md 少了較早的 gate 時數量會小於最大號）；沒有數字的舊標題算 1。
write_auto_gate() { # <dir> <slug> <站>；站是 facts 時問的是事實欄位，不是接站
  local f="$1/gates.md" n=0 redo="重做 /opsx-workflow:$3 一次，做不完就把卡在哪寫進 gates.md" ask
  ask="$(printf 'opsx：%s 連續 %s 次停在 /opsx-workflow:%s 之前沒有 invoke，卡在哪？' "$2" "$MAX_BLOCKS" "$3")"
  if [ "$3" = facts ]; then
    redo="補 inbox.md 的 kind_of_work、impact、evidence（opsx check $2 看缺什麼）"
    ask="$(printf 'opsx：%s 或它開出去的卡的事實欄位連續 %s 次沒補齊，卡在哪？' "$2" "$MAX_BLOCKS")"
  fi
  [ -f "$f" ] && n="$(awk -v t="## 卡在接 /$3" '
    index($0, t) == 1 { rest = substr($0, length(t) + 1)
      if (rest ~ /^[ \t]*$/) k = 1
      else if (rest ~ /^ #[0-9]+[ \t]*$/) k = substr(rest, 3) + 0
      else next
      if (k > max) max = k }
    END { print max + 0 }' "$f")"
  {
    [ -s "$f" ] && printf '\n'
    printf '## 卡在接 /%s #%s\ntype: decision\nstatus: open\nopened_at: %s\n' "$3" "$((n + 1))" "$(now_iso)"
    printf '問題: %s\n' "$ask"
    printf '選項: %s (Recommended) | 停在這裡，把卡在哪寫進 gates.md 等人\n' "$redo"
    printf '建議: %s\n' "$redo"
    printf '預設: hook 不再擋這一站\n'
  } | OPSX_GATES_LOCK_SECONDS="$STOP_GATES_LOCK_SECONDS" opsx_append_gate "$f"   # 回 3 是鎖被占、沒寫：下次停住再開
}
# hooks.json 給這支 hook 10 秒，被砍就等於放行；等鎖的時間要連同前面的檢查一起放得進去
STOP_GATES_LOCK_SECONDS=2

# 放行不等於這一站做完（真做完時 hook 會擋，導向下一站）：只報停在哪、為什麼。
# 印「push|原因」或「quiet|原因」。等待類不推：gate 由 coordinate 的 gate 事件送，MR 能合併由「可以合併」送、合不了由「MR 卡住」送，其餘只是狀態，看板看得到。
# 站放行而沒有要擋的條件要推：autopilot 下沒有別的通知蓋得到它
wait_reason() { # <dir> <站>
  if [ "$(st_open_gates_blocking "$1")" -gt 0 ]; then printf 'quiet|等人答 gate（%s 站）' "$2"
  elif st_subagent_running "$1"; then printf 'quiet|等背景 subagent（%s 站）' "$2"
  elif st_review_running "$1"; then printf 'quiet|等 reviewer（%s 站）' "$2"
  elif [ -n "$bg_wait" ]; then printf 'quiet|等背景工作（%s 站）' "$2"
  elif [ "$2" = babysit ]; then babysit_reason
  else printf 'push|%s 站放行，沒有要擋的條件' "$2"
  fi
}

# MR 卡住只記不推：由 coordinate 送（它在 agent 停了之後還會再看），兩邊都推會重複。
# MR 全綠但卡沒過（審過之後的改動沒判斷、review 項沒處理）coordinate 不送，這裡要推。
# 升級前寫的 MR 快取沒有 stuck 欄位，分不出卡住沒有，當查不到
babysit_reason() {
  local stuck="?" card
  [ "$mr_rc" -eq 0 ] && stuck="$(printf '%s' "$mr_out" | jq -r 'if .error != null or (has("stuck") | not) then "?" else .stuck // "" end' 2>/dev/null || printf '?')"
  case "$stuck" in
    "?") printf 'quiet|babysit 一輪做完，查不到 MR 狀態' ;;
    "")
      # MR 全綠，但卡沒過（mr_card_blocker）：collect 不標可以合併、coordinate 不推，這裡不推就沒人知道卡停在哪
      card="$(printf '%s' "$mr_out" | mr_card_blocker "$d" "$slug")"
      if [ -n "$card" ]; then printf 'push|babysit 做完，%s' "$card"
      else printf 'quiet|babysit 一輪做完，等 MR 合併'
      fi ;;
    # 英文開頭的原因前面空一格，中文直接接「卡在」；coordinate.py 的 spaced 用同一條規則
    [A-Za-z]*) printf 'quiet|babysit 做完，MR 卡在 %s' "$stuck" ;;
    *) printf 'quiet|babysit 做完，MR 卡在%s' "$stuck" ;;
  esac
}

# 停住紀錄：每次放行都換成這次的原因與時間，推不推都記，看板（opsx collect 的 stopped）讀它；擋停時刪掉
stop_record() { # <原因>
  mkdir -p "$(dirname "$said")" || return 0
  printf '%s\n%s\n' "$1" "$(now_iso)" | opsx_replace "$said" || return 0   # 記不下來只是看板少一行，不能讓 hook 以非 0 結束
}

# 回報協調者：同一張卡連續兩次放行送同一行只送一次（中間被擋過就算卡又動了），channel 收下或發了桌面錯誤才記進 .sent，送失敗下次放行再試
say_once() { # <一行> [去重檔，預設 $said.sent]
  local f="${2:-$said.sent}"
  [ "$(cat "$f" 2>/dev/null)" = "$1" ] && return 0
  coordinator_say "$1" || return 0
  mkdir -p "$(dirname "$f")"
  printf '%s' "$1" | opsx_replace "$f" || return 0   # 記不下來只會多送一次，不能讓 hook 以非 0 結束
}

d="$(card_dir)"
[ -n "$d" ] || exit 0
slug="$(card_slug)"
stage="$(stage_name "$(repo_top)" "$slug" "$(session_wt)")"
case "$stage" in
  explore|grill|propose|apply|review|pr|babysit|wait) ;;
  # 沒有 MR 的卡 review 完就該歸檔；workplan 標 merged 的 archive 站不推
  archive) st_no_mr_done "$(repo_top)" "$slug" || exit 0 ;;
  *) exit 0 ;;
esac

# 子殼 <主>--<子> 跟主卡共用 pane，只有主卡有 dispatch.json 條目，查它用派工鍵。
# 計數是這個分支各自的，用當前卡；停住紀錄是給看板和協調者看這個 pane 為什麼停，他們用主卡名讀，所以用派工鍵
key="${slug%%--*}"
state="$OPSX_STATE_DIR/stop-chain/$(repo_name)-$slug"
said="$OPSX_STATE_DIR/stop-said/$(repo_name)-$key"

# 討論卡 propose 完跑了 opsx release：這個 pane 等 reap 收，apply 由 coordinate 另開 pane 派，不逼它接站
if [ -n "$(jq -r --arg k "$(repo_name)/$key" '.[$k].released_at // empty' "$OPSX_STATE_DIR/dispatch.json" 2>/dev/null)" ]; then
  rm -f "$state"; stop_record "propose 完放掉，等 reap 收 pane"; exit 0
fi
mode="$(card_mode "$(repo_name)" "$key" 2>/dev/null || true)"
# 人在看板按了停止：不再推它接站。opsx stop 關不掉 pane 時裡面的 claude 還活著，照擋會跟協調者答「卡在接」來回循環；重派時 dispatch 會清掉 stopped
# 擋停次數一併清掉：重派的 agent 從 0 算
if card_stopped "$(repo_name)" "$key" "$(wt_name)"; then rm -f "$state"; stop_record "人按了停止"; exit 0; fi

# 啟動參數丟了：這個 claude 寫不了檔，逼它接站只會空轉到開「卡在接」gate。只有判出遺失才放行，認不得照舊擋
lost_rc=0; lost_why="$(args_lost_status "$(repo_name)" "$key" "$mode")" || lost_rc=$?
# 「無法判斷啟動參數」跟放行與擋停無關，去重另記一個檔，判得出來才清，一直判不了只送一次
case "$lost_rc" in
  1) rm -f "$state" "$said.args"; stop_record "參數遺失，跑 opsx relaunch $key"; say_once "[$slug] 停住：參數遺失，跑 opsx relaunch $key"; exit 0 ;;
  2) say_once "[$slug] 無法判斷啟動參數：$lost_why" "$said.args" ;;
  *) rm -f "$said.args" ;;
esac

# 等你審：輪到使用者，agent 沒有下一站，任何一項都不擋。pane 由 reap 收
if [ "$stage" = wait ]; then rm -f "$state"; stop_record "等你審"; say_once "[$slug] 停住：等你審，看完跑 opsx approve $slug --sha <審的版本>"; exit 0; fi

# 背景工作還在跑：agent 只能等通知，這一輪不算沒接站。babysit 站先判，在跑就不查 forge：兩件都做會超過 hook 的 10 秒
bg_wait=""; bg_checked=""
if [ "$stage" = babysit ]; then
  bg_checked=1
  st_background_running "$(jqr '.transcript_path')" && bg_wait=1
fi
# babysit 站只查一次 forge：stop_reason 看合併了沒、babysit_reason 看卡在哪，都讀這一份
mr_out=""; mr_rc=0; mr_stderr=""
if [ "$stage" = babysit ] && [ -z "$bg_wait" ] && [ "$(st_open_gates_blocking "$d")" -eq 0 ]; then
  # stderr 分開收：成功時只讀 stdout 的 JSON，快取寫不進去的 mkdir、mktemp 錯誤不能混進去；建不了暫存檔就丟掉 stderr，失敗時錯誤文字改用 stdout
  mr_errf="$(mktemp 2>/dev/null)" || mr_errf=/dev/null
  # 前面讀 transcript 用掉的秒數從 forge 上限扣掉；mr_json 的逾時訊息讀這個環境變數，要 export
  mr_budget="$(mr_stop_timeout "$SECONDS")"
  [ "$OPSX_MR_TIMEOUT" -le "$mr_budget" ] || OPSX_MR_TIMEOUT=$mr_budget
  export OPSX_MR_TIMEOUT
  mr_out="$(mr_json "$d" 2>"$mr_errf")" || mr_rc=$?
  [ "$mr_errf" = /dev/null ] || { mr_stderr="$(cat "$mr_errf")"; rm -f "$mr_errf"; }
fi

out=""
[ -n "$bg_wait" ] || out="$(stop_reason "$d" "$slug" "$stage")"
# babysit 站上面已讀過 transcript，不再讀第二次：大 transcript 讀一次就要數百毫秒
if [ -n "$out" ] && [ -z "$bg_checked" ] && st_background_running "$(jqr '.transcript_path')"; then out=""; bg_wait=1; fi
# 找不到 perl：跟啟動參數遺失一樣，agent 自己解決不了，放行並通知協調者
case "$out" in noperl\|*) rm -f "$state"; stop_record "${out#*|}"; say_once "[$slug] 停住：${out#*|}"; exit 0 ;; esac
if [ -z "$out" ]; then
  # 背景工作在跑、「卡在接」gate 開著：次數不動也不歸零，答覆後的第一輪才分得出來
  if [ -z "$bg_wait" ] && ! stuck_gate_any_open "$d"; then rm -f "$state"; fi
  why="$(wait_reason "$d" "$stage")"
  stop_record "${why#*|}"
  case "${why%%|*}" in
    push) say_once "[$slug] 停住：${why#*|}" ;;
    *) rm -f "$said.sent" ;;   # 中間換過原因就不算連續，之後再停成同一行要再推
  esac
  exit 0
fi
want="${out%%|*}"     # hook 這次要求的站：不一定等於 stage_of 的站（report.md 在但要重跑 /review 時 stage 是 babysit）
reason="${out#*|}"

# 進度指紋：勾了 task 算有在做事；commit 只在 apply 站算（別的站 commit 不會把卡往前推，算的話上限永遠到不了）
fp="$(tasks_done "$d")"
[ "$want" = apply ] && fp="$fp-$(git -C "$(hook_cwd)" rev-parse HEAD)"
# 事實欄位：每補好一項，擋停理由就少一行，算有在做事
[ "$want" = facts ] && fp="$fp-$(printf '%s' "$reason" | wc -l | tr -d ' ')"
# mr: none 卡補子句行不勾 task 也不 commit（openspec/ 不在 git）：缺項少了就算有在做事
case "$reason" in *"子句出處或衝突比對不齊"*) fp="$fp-$(printf '%s' "$reason" | wc -l | tr -d ' ')" ;; esac
last_stage=""; n=0; gated="-"; last_fp=""
[ -f "$state" ] && read -r last_stage n gated last_fp < "$state"
if [ "$last_stage" != "$want" ] || [ "$last_fp" != "$fp" ]; then n=0; gated="-"; fi

if [ "$n" -ge "$MAX_BLOCKS" ]; then
  # 記下寫入的結果，不讓 set -e 在這裡結束 hook（沒有輸出等於放行）：鎖被占要照擋，其他失敗才放行
  wrc=0
  titled_gate_open "$d" "$want" || [ "$gated" = gated ] || write_auto_gate "$d" "$slug" "$want" || wrc=$?
  if titled_gate_open "$d" "$want"; then
    printf '%s %s gated %s\n' "$want" "$n" "$fp" | opsx_replace "$state"
    stop_record "連續 ${n} 次沒接 ${want}，已開「卡在接」gate"
    say_once "[$slug] 停住：連續 ${n} 次沒接 ${want}，已開「卡在接」gate"
    exit 0
  fi
  if [ "$gated" = gated ]; then   # gate 剛被回答：這一輪是回應它，照擋但不計次，下一輪從 1 算起
    printf '%s 0 - %s\n' "$want" "$fp" | opsx_replace "$state"
    rm -f "$said" "$said.sent"
    stop_block "$reason"
  fi
  # 「卡在接」不是因為鎖而寫不進去（symlink、目錄寫不進去）：擋下去永遠等不到題，放行並記下來；
  # 看板上沒有題可答，所以回報協調者（design D13）
  if [ "$wrc" != 3 ]; then
    stop_record "連續 ${n} 次沒接 ${want}，「卡在接」gate 寫不進 gates.md（exit ${wrc}）"
    say_once "[$slug] 停住：連續 ${n} 次沒接 ${want}，「卡在接」gate 寫不進 gates.md（exit ${wrc}）"
    exit 0
  fi
  # 鎖被占：照擋、次數往上加，下次停住再開；因鎖再擋滿 MAX_BLOCKS 次就不是暫時的，放行並回報協調者（design D16）
  if [ "$n" -ge $((MAX_BLOCKS * 2)) ]; then
    stop_record "連續 ${n} 次沒接 ${want}，「卡在接」gate 的鎖一直被占著"
    say_once "[$slug] 停住：連續 ${n} 次沒接 ${want}，「卡在接」gate 的鎖一直被占著"
    exit 0
  fi
  printf '%s %s - %s\n' "$want" "$((n + 1))" "$fp" | opsx_replace "$state"
  rm -f "$said" "$said.sent"
  stop_block "$reason"
fi

mkdir -p "$(dirname "$state")"
printf '%s %s - %s\n' "$want" "$((n + 1))" "$fp" | opsx_replace "$state"
rm -f "$said" "$said.sent"
stop_block "$reason"
