#!/usr/bin/env bash
# PostToolUse（Edit|Write|apply_patch）：寫入 openspec/changes/<slug>/gates.md 後做五件事。
# 1. status 是 open、沒有 opened_at 的 gate，在 status 行下面補 opened_at（本機時間，offset 帶冒號）。
#    時間由機器產生，agent 手寫的會寫錯時區或忘了寫。
# 2. type 行的值剛好命中同義詞表（SYN）就改成 approval / decision。值不在表內、或 open 的 gate 沒寫 type，
#    不改檔，用 additionalContext 提醒 agent 合法值；collect 端會把這種 gate 顯示成「type 不明」。
# 3. open 的 gate 標題是「slug 加其餘文字」就縮成 slug，其餘進 問題:（已有 問題: 就接在它前面）；
#    第一個詞不是 slug 的不改檔，只提醒。answer 端對舊標題認第一個詞（bin/lib/answer.sh）。
#    沒有一行剛好是 status: open 或 status: answered 的 gate 只提醒補 status: open：stop-gate、collect 只認 status: open，
#    漏了這行或值寫歪（Open、waiting、open 加註記）的 gate 等於不存在。
# 4. 有 needs: run 的 gate 就叫 opsx test-record gate 記下現在的內容指紋，opsx answer 才知道貼回的輸出測的是不是同一份內容。
#    它在 stderr 印的提醒（建議的 pytest 指令改了 verbosity，輸出沒有每檔一行，貼回不會算任何檔）併進 additionalContext 交給 agent。
#    失敗不管：沒記到時 opsx answer 不寫紀錄並說明。
# 5. 檔案裡還有 open 的 gate 就叫 opsx coordinate --kick（放背景就回，失敗不管）。
# 工具已經跑完，這支擋不了什麼：讀不到、寫不回都安靜結束，不能卡住 agent，退出碼永遠 0。
# OPSX_NOW 只給測試固定時間用。
# 不 source _lib.sh：它開 set -e 並載入 python，這支只要 jq 與 awk（叫 opsx 是另起 process，失敗不管），失敗也不能讓 hook 報錯。
# SYN 與 bin/lib/gatetype.py 的 SYNONYMS 是同一張表（awk 不能 import），tests/hooks.test.sh 比對兩份一致。
set -uo pipefail
root="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=/dev/null
source "$root/bin/lib/common.sh"

SYN='authorization=approval 授權=approval 等待授權=approval 等待決定=decision 決定=decision'

input="$(cat)"
# codex 的 apply_patch 沒有 file_path：檔名在 patch 標頭、相對 cwd（解析同 hooks/_lib.sh 的 hook_files）。
# 每個 gates.md 各用 Write 的形狀再跑一次這支，其他檔不管
if [ "$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null)" = apply_patch ]; then
  cwd="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)"; cwd="${cwd:-$PWD}"
  printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null | tr -d '\r' \
    | sed -nE 's/^[[:space:]]*\*\*\*[[:space:]]*(Add File|Update File|Move to):[[:space:]]*(.*[^[:space:]])[[:space:]]*$/\2/p' \
    | while IFS= read -r f; do
        case "$f" in /*) ;; *) f="$cwd/$f" ;; esac
        case "$f" in */openspec/changes/*/gates.md) jq -n --arg f "$f" '{tool_name:"Write",tool_input:{file_path:$f}}' | bash "${BASH_SOURCE[0]}" ;; esac
      done
  exit 0
fi
file="$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty' 2>/dev/null)" || exit 0
case "$file" in */openspec/changes/*/gates.md) ;; *) exit 0 ;; esac
[ -f "$file" ] || exit 0

now="${OPSX_NOW:-$(now_iso)}"
# mktemp：隨機名、排他建立，名字不能預先放 symlink
warn="$(mktemp "$file.warn.XXXXXX")" || exit 0
warn_title="$(mktemp "$file.warn.XXXXXX")" || { rm -f "$warn"; exit 0; }
warn_status="$(mktemp "$file.warn.XXXXXX")" || { rm -f "$warn" "$warn_title"; exit 0; }

# 一個 gate 從 "## " 行到下一個 "## " 行。status 的判斷跟 stop-gate、collect 一致：值去掉空白後剛好是 open。
new="$(awk -v now="$now" -v syn="$SYN" -v warn="$warn" -v warn_title="$warn_title" -v warn_status="$warn_status" '
  BEGIN {
    n_syn = split(syn, pair, " ")
    for (i = 1; i <= n_syn; i++) { split(pair[i], kv, "="); map[tolower(kv[1])] = kv[2] }
  }
  function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
  function norm(v,   l) {
    l = tolower(v)
    if (l == "approval" || l == "decision") return l
    return (l in map) ? map[l] : ""
  }
  function flush(   i, raw, nv, slug, rest, old) {
    if (tl) {
      raw = trim(substr(buf[tl], 6)); nv = norm(raw)
      if (nv != "" && raw != nv) buf[tl] = "type: " nv
    }
    if (gid != "" && open && (!tl || norm(raw) == ""))
      print (tl ? "gate " gid " 的 type「" raw "」" : "gate " gid " 沒寫 type") > warn
    if (gid != "" && !hs) print "gate " gid > warn_status
    rest = ""
    if (gid != "" && open && gid !~ /^[A-Za-z0-9-]+$/ && gid !~ /^卡在接 /) {
      if (match(gid, /^[A-Za-z0-9-]+[ \t]+/)) {
        slug = trim(substr(gid, 1, RLENGTH)); rest = trim(substr(gid, RLENGTH + 1))
        if (seen[slug] > 1) { print "標題「" gid "」縮成 " slug " 會跟別的 gate 撞名" > warn_title; rest = "" }
        else {
          buf[1] = "## " slug
          if (ql) { old = buf[ql]; sub(/^問題:[ \t]*/, "", old); buf[ql] = "問題: " rest (old != "" ? "：" old : ""); rest = "" }
        }
      } else
        print "標題「" gid "」" > warn_title
    }
    for (i = 1; i <= n; i++) {
      print buf[i]
      if (i == 1 && rest != "") print "問題: " rest
      if (i == st && open && !has) print "opened_at: " now
    }
    n = 0; st = 0; open = 0; has = 0; tl = 0; ql = 0; hs = 0
  }
  # 第一遍：數每個 gate 縮完之後的 id，撞名的不縮
  FNR == NR {
    if ($0 ~ /^## /) {
      k = trim(substr($0, 4))
      if (match(k, /^[A-Za-z0-9-]+[ \t]+/)) k = trim(substr(k, 1, RLENGTH))
      seen[k]++
    }
    next
  }
  /^## / { flush(); gid = trim(substr($0, 4)) }
  {
    buf[++n] = $0
    if ($0 ~ /^status:[ \t]*open[ \t]*$/) { st = n; open = 1 }
    if ($0 ~ /^opened_at:/) has = 1
    if ($0 ~ /^status:[ \t]*(open|answered)[ \t]*$/) hs = 1
    if ($0 ~ /^type:/ && !tl) tl = n
    if ($0 ~ /^問題:/ && !ql) ql = n
  }
  END { flush() }
' "$file" "$file")" || { rm -f "$warn" "$warn_title" "$warn_status"; exit 0; }

if [ "$new" != "$(cat "$file")" ]; then
  # safefile.py replace：隨機暫存檔、排他建立、換名後保留 gates.md 原權限；寫不回就安靜略過（上面的契約）
  OPSX_ROOT="$root"; OPSX_STATE_DIR="${OPSX_STATE_DIR:-$HOME/.local/state/opsx}"
  # shellcheck source=/dev/null
  source "$root/bin/lib/python.sh"
  if opsx_python_load; then printf '%s\n' "$new" | opsx_replace "$file" 2>/dev/null || true; fi
fi

ctx=""
if [ -s "$warn" ]; then
  ctx="gates.md 的 type 只能寫 approval | decision（approval 要授權，decision 要決定）：
$(cat "$warn")
請改成其中之一，看板才會分對類型；要使用者實際執行指令的另外加 needs: run。"
fi
if [ -s "$warn_title" ]; then
  ctx="${ctx:+$ctx
}gates.md 的 gate 標題只能是 slug（英數與 -，例如 q1-backlink-grant），問題文字寫進「問題:」欄；這些標題第一個詞不是 slug，或縮成 slug 會撞到別的 gate，請改成唯一的 slug：
$(cat "$warn_title")"
fi
if [ -s "$warn_status" ]; then
  ctx="${ctx:+$ctx
}gates.md 的這些 gate 沒有 status: open 或 status: answered 這一行（漏寫，或值不是這兩個），Stop hook 和看板都看不到；等人答的 gate 請寫成剛好一行 status: open：
$(cat "$warn_status")"
fi
open_gate=""
grep -qE '^status:[[:blank:]]*open[[:blank:]]*$' "$file" && open_gate=1
# 排在 kick 前面：協調者可能馬上代跑並回答。stderr 是給 agent 的提醒（建議的輸出沒有每檔一行），失敗時的錯誤不交出去
if [ -n "$open_gate" ] && grep -qE '^needs:[[:blank:]]*run[[:blank:]]*$' "$file"; then
  if gate_note="$(bash "$root/bin/opsx" test-record gate "$file" 2>&1 >/dev/null)" && [ -n "$gate_note" ]; then
    ctx="${ctx:+$ctx
}$gate_note"
  fi
fi
[ -z "$ctx" ] || jq -n --arg t "$ctx" '{hookSpecificOutput:{hookEventName:"PostToolUse",additionalContext:$t}}' 2>/dev/null
rm -f "$warn" "$warn_title" "$warn_status"

# 有 gate 等人就叫 coordinate 馬上跑一輪（規則答得了的答、答不了的通知人），不等 launchd 的 5 分鐘。--kick 放背景就回
[ -z "$open_gate" ] || bash "$root/bin/opsx" coordinate --kick >/dev/null 2>&1
exit 0
