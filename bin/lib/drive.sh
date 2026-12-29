#!/usr/bin/env bash
# opsx drive <slug> --repo <top>：「開到可合併」的迴圈。dispatch 在背景跑它，pid 記在 dispatch.json。
# 每一輪：看卡的狀態（跟 hook 同一張表）→ 該丟哪句就丟哪句 `herdr agent prompt … --wait` → 等 settled。
# 有開著的 gate → `herdr agent wait --until working` 阻塞到人在板上回；絕不定時 prompt 問「好了沒」。
# MR 與邏輯表都好了 → 結束，等使用者審。使用者審過後 → 查 glab 五條件；全綠就停（merge 永遠人）；
# CI 紅、衝突、要求修改就 /babysit，同一個版本的同一個原因最多兩次（attempts.py，跟協調者共用），再來開 gate。
# 要求檔 §3.6 自主程度表。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/mr.sh"   # mr_state：五條件，collect / merge / grant-gate 共用

opsx_drive() {
  local slug="" top="" bg=""
  while [ $# -gt 0 ]; do
    case "$1" in --repo) top="$2"; shift 2 ;; --bg) bg=1; shift ;; *) [ -z "$slug" ] && slug="$1" || die "drive: 多餘的參數 $1"; shift ;; esac
  done
  [ -n "$slug" ] || die "drive: 要給 slug"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "drive: 不在 git repo 裡，或給 --repo"
  top="$(cd "$top" && pwd -P)"
  local repo d; repo="$(basename "$top")"; d="$top/openspec/changes/$slug"
  [ -d "$d" ] || die "drive: 沒有這張卡：$d"
  if [ -n "$bg" ]; then
    # 跟 dispatch 起 drive 同一個寫法：log 附加寫、不跟 symlink，pid 由 drive 自己登記
    local drivelog="$OPSX_STATE_DIR/drive-$repo-$slug.log"
    : | opsx_append "$drivelog" 2>/dev/null || die "drive: refuse to write through symlink: ${drivelog}"
    ( trap '' HUP; exec "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/safefile.py" exec-append "$drivelog" bash "$OPSX_ROOT/bin/opsx" drive "$slug" --repo "$top" ) < /dev/null > /dev/null 2>&1 &
    say "drive: 在背景跑起來了（pid $!），log 在 $drivelog"
    return 0
  fi
  drive_register "$repo/$slug" || exit 2
  trap "drive_unregister $(printf '%q' "$repo/$slug")" EXIT   # 展開在設 trap 時：EXIT 跑時 local 已經沒了
  # 人 kill 或 Ctrl-C 是人接手：記成收工原因，協調者不再補 drive。
  # 等待都經 drive_bg 背景跑再 wait，trap 才不用等前景子程序結束；結束前把那個子程序一起停掉
  DRIVE_CHILD=""
  BABYSIT_BUSY=0
  # 協調者不補人停的 drive，待 relaunch 就沒人做了：交給 gate
  trap 'DRIVE_ENDED="人手動停"; DRIVE_IN_TRAP=1; [ -z "$DRIVE_CHILD" ] || kill "$DRIVE_CHILD" 2>/dev/null; drive_pending_to_gate "$repo" "$slug" "$d" "$top"; exit 143' TERM
  trap 'DRIVE_ENDED="人手動停"; DRIVE_IN_TRAP=1; [ -z "$DRIVE_CHILD" ] || kill "$DRIVE_CHILD" 2>/dev/null; drive_pending_to_gate "$repo" "$slug" "$d" "$top"; exit 130' INT
  # relaunch 用 USR1 停 drive：不是人接手，不記收工原因，relaunch 沒把 drive 起回來時協調者照補
  trap '[ -z "$DRIVE_CHILD" ] || kill "$DRIVE_CHILD" 2>/dev/null; exit 0' USR1
  local max="${OPSX_DRIVE_MAX:-200}" poll="${OPSX_DRIVE_POLL:-300}" i=0 settled=0 watch="" watch_fp="" last_stage="" last_at=0 backoff=0 bg_fp=""
  DRIVE_REPO="$repo"
  # 刻意收工時設成原因，drive_unregister 寫進 dispatch.json 的 drive_ended，協調者看到就不補 drive；pane 沒了、跑滿這類沒寫的結束照補
  DRIVE_ENDED=""
  # dispatch 與 relaunch 都在起 drive 之前送過當下這一站，所以第一次送出和其他同階段送出一樣受間隔下限
  last_stage="$(stage_name "$top" "$slug")"; last_at="$(date +%s)"

  while [ "$i" -lt "$max" ]; do
    i=$((i+1))
    dispatched "$repo" "$slug" || { say "drive: $repo/$slug 不在 dispatch.json（停了或被清掉），結束"; return 0; }
    drive_not_own_agent "$repo" "$slug" && { DRIVE_ENDED="不是自己的 agent"; return 0; }
    # dispatch 送完第一句不等就起 drive；herdr 不分辨是哪一輪，agent 還在跑時送同一句會排在後面，之後每句都差一輪
    # wait 沒成功不算 settled：herdr_step 退避過了，下一輪重等。卡目錄不在時照常往下，讓下面的目錄檢查結束 drive
    if [ "$settled" = 0 ]; then
      herdr_step "$slug" runtime_wait "$DRIVE_REPO/$slug" || return 0
      if [ "$HERDR_STEP_OK" = 1 ]; then settled=1; elif [ -d "$d" ]; then continue; fi
    fi
    # 啟動時目錄在，所以現在不在只會是歸檔或被刪；stage_of 分不出這兩種和「還沒建殼」，不能靠它。放在 settle 之後：agent 跑 /archive 的那一輪也要看得到
    if [ ! -d "$d" ]; then
      if card_archived "$top" "$slug"; then say "drive: $slug 已歸檔，結束"
      else say "drive: $slug 卡目錄不見了（${d}），結束"; fi
      DRIVE_ENDED="卡目錄不在"; return 0
    fi
    # opsx release 是 agent 在這一回合裡跑的，上面等 agent 閒下來之後才看得到；放掉的卡由協調者另開 pane 接，這裡不再送任何一站
    if drive_released "$repo" "$slug"; then
      say "drive: $slug 已被 opsx release 放掉，結束"; DRIVE_ENDED="已放掉"; return 0
    fi
    # answer 准了 MCP 工具時 pane 還在工作，relaunch 被拒，留了 relaunch_pending；pane 已經閒下來，現在補。
    # relaunch 會 kill 登記的 drive，所以先放掉自己的 pid；成功時它起新的 drive。
    # 失敗時重試多半撞同一個錯，所以寫 gate 交人看。鎖被占試滿上限時 drive_append_gate 自己停下、記號留著（D10）；
    # 鎖以外的原因寫不進去時重試也是同一個錯，照樣清記號、記收工原因，協調者不再補 drive 重跑 relaunch（D12）
    if drive_relaunch_pending "$repo" "$slug"; then
      drive_unregister "$repo/$slug"
      say "drive: $slug 有待 relaunch（准了 MCP 工具），pane 閒下來了，跑 opsx relaunch"
      local relaunch_out
      if relaunch_out="$(bash "$OPSX_ROOT/bin/opsx" relaunch "$slug" --repo "$top" 2>&1)"; then
        [ -z "$relaunch_out" ] || say "$relaunch_out"
      elif write_relaunch_gate "$d" "$slug" "$top" "relaunch 的輸出：$relaunch_out"; then
        drive_clear_pending "$repo/$slug"
        say "drive: $slug 的 relaunch 失敗，寫了 gate 等人：$relaunch_out"
      else
        drive_clear_pending "$repo/$slug"
        DRIVE_ENDED="relaunch 失敗，relaunch gate 也寫不進 gates.md"
        say "drive: $slug 的 relaunch 失敗，gate 也寫不進 gates.md，結束、不再補：$relaunch_out"
      fi
      return 0
    fi
    if [ "$(st_open_gates_drive "$d")" -gt 0 ]; then
      say "drive: $slug 有 $(st_open_gates_drive "$d") 個 gate 等人，等板上回覆"
      drive_gate_content "$d"
      if [ -z "$watch" ]; then   # 答案送進 agent 之前記基準指紋，答完驗「重做」有沒有動
        watch="$(drive_gate_open "$d")"; [ -z "$watch" ] || watch_fp="$(stage_fingerprint "$top" "$slug")"
      fi
      # 回 gate 時 opsx answer 自己會 prompt agent，所以等它開工再等它做完，才輪到 drive 送下一句。
      # 有 timeout：answer 寫完 gates.md 但 prompt 沒送成時 agent 不會開工，要回頭重讀 gates.md
      herdr_step "$slug" runtime_wait "$DRIVE_REPO/$slug" --until working --timeout $((poll * 1000)) || return 0
      [ "$HERDR_STEP_OK" = 1 ] || continue
      herdr_step "$slug" runtime_wait "$DRIVE_REPO/$slug" || return 0
      continue
    fi
    if [ -n "$watch" ]; then
      # shortcut: [已評估] 答案的 prompt 沒送成時 agent 沒動，這裡會多開一個 gate；多一個 gate 給人看，升級時改成答完先確認 agent 開過工
      local ans wstage; ans="$(gate_field "$d" "$watch" answer)"
      case "$watch" in
        drive-*) wstage="${watch#drive-}"; wstage="${wstage%-*}" ;;
        *)       wstage="${watch#卡在接 /}"; wstage="${wstage%% *}" ;;
      esac
      case "$ans" in
        重做*)
          if [ "$(stage_fingerprint "$top" "$slug")" = "$watch_fp" ]; then
            if drive_args_lost "$repo" "$slug"; then return 0; fi
            write_stuck_gate "$d" "$wstage" "$repo" "$slug"; say "drive: $slug 重做 /opsx-workflow:$wstage 之後階段還是沒動，寫了 gate 等人"
            coordinate_kick "$slug"; watch=""; continue   # 新 gate 開著，回頭走 gate 分支，不送階段指令
          fi
          watch="" ;;
        *)
          say "drive: $slug 的 gate $watch 答「${ans}」，不是重做，drive 結束交回人"; DRIVE_ENDED="交回人"; coordinate_kick "$slug"; return 0 ;;
      esac
    fi
    local stage; stage="$(stage_name "$top" "$slug")"
    # archive 站有兩種：workplan 已 merged 就收工；沒有 MR 的卡還沒歸檔，跟其他站一樣送指令
    if [ "$stage" = archive ] && ! st_no_mr_done "$top" "$slug"; then say "drive: $slug 已 merged，結束"; DRIVE_ENDED="已合併"; return 0; fi
    case "$stage" in
      split)
        say "drive: $slug 已拆成別的卡，結束"; DRIVE_ENDED="已拆卡"; return 0 ;;
      wait)
        say "drive: $slug 的 MR 與邏輯表都好了，等使用者審，結束；審完跑 opsx approve $slug --sha <審的版本>"
        DRIVE_ENDED="等你審"; coordinate_kick "$slug"; return 0 ;;
      babysit)
        local mrj mr blocker
        mrj="$(OPSX_MR_CACHE_TTL=0 mr_json "$d")"   # 剛 /babysit 過，要看新值，不吃看板的 60 秒快取
        mr="$(printf '%s' "$mrj" | "$OPSX_PY" -I -c 'import json,sys; print(json.load(sys.stdin)["state"])')"
        case "$mr" in
          ready)
            # 跟看板的「可以合併」同一套判斷：卡還有擋的條件就寫第一個，不寫可以合併；查本身失敗時不當成沒擋
            blocker="$(printf '%s' "$mrj" | mr_card_blocker "$d" "$slug")" || blocker="查不到擋的條件"
            say "drive: $slug MR 五條件全綠，${blocker:-可以合併}，停在這裡等人"; opsx_status_quiet "$top" "$slug" pr 5/5 "${blocker:-可以合併}"
            DRIVE_ENDED="${blocker:-可以合併}"; coordinate_kick "$slug"; return 0 ;;
          none)  say "drive: $slug report.md 有 MR 但 glab 讀不到，等 $poll 秒再看"; drive_sleep "$poll"; settled=0 ;;
          *)
             local why head step
             why="$(printf '%s' "$mrj" | "$OPSX_PY" -I -c 'import json,sys; print(json.load(sys.stdin)["stuck"] or "")')"
             head="$(printf '%s' "$mrj" | "$OPSX_PY" -I -c 'import json,sys; print(json.load(sys.stdin)["head_sha"] or "")')"
             case "$why" in
               "CI 紅"|衝突|要求修改) ;;
               # CI 還在跑，或 draft、已關閉這類 agent 修不了的：後者由協調者通知使用者
               *) say "drive: $slug MR 是 ${mr}，agent 沒有事可做，等 $poll 秒再看"; drive_sleep "$poll"; settled=0; continue ;;
             esac
             if [ "$(pane_state "$repo" "$slug")" = error ]; then
               say "drive: $slug 的 pane 顯示用量上限或 API 錯誤，不叫 babysit，等 $poll 秒"; drive_sleep "$poll"; settled=0; continue
             fi
             step="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/attempts.py" next "$OPSX_STATE_DIR" "$repo/$slug" "$d" "$head" "$why" "$(st_mr_url "$d")")" || die "drive: 算不出叫過幾次 babysit（上面是原因）"
             # babysit-stuck 題撞鎖跟 drive_append_gate 同一個上限（design D14）
             if [ "$step" = busy ]; then
               BABYSIT_BUSY=$((BABYSIT_BUSY + 1))
               [ "$BABYSIT_BUSY" -lt "${OPSX_DRIVE_GATE_TRIES:-3}" ] || drive_gate_giveup "$d/gates.md" "$BABYSIT_BUSY"
             else
               BABYSIT_BUSY=0
             fi
             case "$step" in
               gate) say "drive: $slug MR 卡在${why}，同一個版本叫過兩次 babysit，開了 gate 等使用者"; coordinate_kick "$slug"; continue ;;
               hold) say "drive: $slug MR 卡在${why}，使用者說自己處理，等 $poll 秒再看"; drive_sleep "$poll"; settled=0; continue ;;
               busy) say "drive: $slug MR 卡在${why}，要開 gate 但 gates.md 的鎖被占著，等 $poll 秒再看"; drive_sleep "$poll"; settled=0; continue ;;
             esac
             say "drive: $slug MR 卡在 $mr → /opsx-workflow:babysit"; herdr_step "$slug" runtime_prompt "$DRIVE_REPO/$slug" "/opsx-workflow:babysit $slug" wait || return 0
             # 沒送進去時 herdr_step 已退避過或人剛處理完 pane，不再等 CI
             if [ "$HERDR_STEP_OK" = 1 ] || [ "$HERDR_STEP_TIMEOUT" = 1 ]; then
               "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/attempts.py" took "$OPSX_STATE_DIR" "$repo/$slug" "$head" "$why" || die "drive: 記不下叫過 babysit（上面是原因）"
               drive_sleep "$poll"
             fi
             settled=0 ;;
        esac ;;
      explore|grill|propose|apply|review|pr|archive)
        # 上一輪送出後 pane 有背景工作：不重送。指紋動了就照常往下；還在跑就再等；不跑了指紋仍沒動才算卡住
        if [ -n "$bg_fp" ]; then
          if [ "$(stage_fingerprint "$top" "$slug")" != "$bg_fp" ]; then bg_fp=""
          elif [ -n "$(pane_dialog "$repo" "$slug")" ]; then
            bg_fp=""; write_stuck_gate "$d" "$stage" "$repo" "$slug"; coordinate_kick "$slug"; continue
          elif [ "$(pane_state "$repo" "$slug")" = busy ]; then
            say "drive: $slug 的 pane 還有背景工作或 subagent 在跑，不重送 /opsx-workflow:${stage}，等 $poll 秒"; drive_sleep "$poll"; settled=0; continue
          else
            if drive_args_lost "$repo" "$slug"; then return 0; fi
            bg_fp=""; write_stuck_gate "$d" "$stage" "$repo" "$slug"; say "drive: $slug 背景工作結束後階段還是沒動，寫了 gate 等人"
            coordinate_kick "$slug"; continue
          fi
        fi
        # 同階段相鄰兩次送出之間至少隔 poll 秒；階段前進的那一輪不受限
        local gap
        if [ "$stage" = "$last_stage" ]; then
          gap=$((poll - ($(date +%s) - last_at)))
          # 睡醒後 agent 的 turn 可能還在跑、階段、gate、歸檔也可能變了：重等 agent 閒下來，回迴圈頂端重算，不送睡前算的站
          if [ "$gap" -gt 0 ]; then drive_sleep "$gap"; last_at=$(($(date +%s) - poll)); settled=0; continue; fi
        fi
        say "drive: $slug → /opsx-workflow:$stage"
        local before sent_at; before="$(stage_fingerprint "$top" "$slug")"; sent_at="$(date +%s)"
        herdr_step "$slug" runtime_prompt "$DRIVE_REPO/$slug" "/opsx-workflow:$stage $slug" wait || return 0
        # prompt 已送、只是沒在時限內 settle：算一次送出（下一輪受間隔下限），但沒 settle 不驗
        if [ "$HERDR_STEP_OK" = 1 ] || [ "$HERDR_STEP_TIMEOUT" = 1 ]; then last_stage="$stage"; last_at="$sent_at"; fi
        [ "$HERDR_STEP_OK" = 1 ] || continue   # 沒送進去的不驗、不算一次送出（herdr_step 已經退避過）
        if [ "$(stage_fingerprint "$top" "$slug")" != "$before" ]; then backoff=0
        elif [ -n "$(pane_dialog "$repo" "$slug")" ]; then
          # 對話框裡的 diff 或指令會帶 API 錯誤、still running 這類字樣，先判對話框，不當成錯誤退避或背景工作
          write_stuck_gate "$d" "$stage" "$repo" "$slug"; coordinate_kick "$slug"
        else
          case "$(pane_state "$repo" "$slug")" in
            error)
              # shortcut: [已評估] 沒有 usage-limit-pause 的重置時間，從 poll 秒起每次翻倍、上限 3600 秒；有那張卡之後改等重置時間
              if [ "$backoff" -eq 0 ]; then backoff="$poll"; else backoff=$((backoff * 2 > 3600 ? 3600 : backoff * 2)); fi
              say "drive: $slug 送了 /opsx-workflow:$stage 之後 agent 立刻失敗（pane 尾巴有 API 錯誤），不重送、不寫 gate，退避 $backoff 秒"
              drive_sleep "$backoff"; settled=0 ;;
            busy)
              bg_fp="$before"
              say "drive: $slug 送了 /opsx-workflow:$stage 之後階段沒動，但 pane 有背景工作或 subagent 在跑，不寫 gate、不重送，等 $poll 秒"
              drive_sleep "$poll"; settled=0 ;;
            *)
              if drive_args_lost "$repo" "$slug"; then return 0; fi
              write_stuck_gate "$d" "$stage" "$repo" "$slug"; say "drive: $slug 送了 /opsx-workflow:$stage 之後階段沒動，寫了 gate 等人"
              coordinate_kick "$slug" ;;   # shell 附加寫的 gate 不經過 gate-timestamp hook
          esac
        fi ;;
      *) die "drive: 不認得的階段 $stage" ;;
    esac
  done
  say "drive: 跑滿 $max 輪，結束"
}

# 在背景跑一個指令再 wait：前景子程序跑著時 bash 要等它結束才執行 TERM 的 trap，wait 則會被打斷。stdout 丟掉，stderr 寫進 <檔>
drive_bg() { # <stderr 檔> <指令…>
  local errf="$1" rc=0; shift
  "$@" 2>"$errf" >/dev/null & DRIVE_CHILD=$!
  wait "$DRIVE_CHILD" || rc=$?
  DRIVE_CHILD=""
  return "$rc"
}
drive_sleep() { # <秒>
  drive_bg /dev/null sleep "$1"
}

# 跑一個 runtime 呼叫（stderr 就是 herdr 的）。回 1 表示 pane 沒了、drive 該結束；其他情況回 0，HERDR_STEP_OK 說這次呼叫本身成不成功。
# 錯誤一律先等過再回，迴圈才不會在同一個錯誤上空轉。
# 睡過就把呼叫者 opsx_drive 的 local settled 設回 0（bash 動態作用域，跟讀 $poll 一樣）：睡的時候 agent 可能起了新 turn，回迴圈頂端要重等。
herdr_step() { # <slug> <runtime 函式> <參數…>
  local slug="$1" err code errf rc=0; shift
  HERDR_STEP_OK=0; HERDR_STEP_TIMEOUT=0
  errf="$(mktemp "${TMPDIR:-/tmp}/drive-herdr.XXXXXX")"
  drive_bg "$errf" "$@" || rc=$?
  err="$(cat "$errf")"; rm -f "$errf"
  if [ "$rc" = 0 ]; then HERDR_STEP_OK=1; return 0; fi
  code="$(printf '%s' "$err" | jq -r '.error.code // empty' 2>/dev/null || true)"
  case "$code" in
    timeout)
      HERDR_STEP_TIMEOUT=1; return 0 ;;
    agent_prompt_stalled)
      # herdr 收下了，只是 5 秒內沒看到 agent 動（指令馬上出錯、hook 擋掉）。算送過，送出後的驗證才跑得到
      say "drive: $slug 的 prompt 送進去了但 agent 沒動（agent_prompt_stalled）"; HERDR_STEP_OK=1
      # wait 模式只有這個結果字可能還留在輸入框
      [ "$1" != runtime_prompt ] || runtime_submit_check "$2" "$3" || warn "drive: $slug 送出後的輸入框檢查失敗（見上面的錯誤）"
      return 0 ;;
    agent_not_found)
      say "drive: $slug 的 pane 沒了（herdr agent_not_found），結束"; coordinate_kick "$slug"; return 1 ;;
    agent_blocked)
      say "drive: $slug 在終端機等待輸入，等人在 pane 處理完"
      coordinate_kick "$slug"
      drive_bg /dev/null runtime_wait "$DRIVE_REPO/$slug" --until working && drive_bg /dev/null runtime_wait "$DRIVE_REPO/$slug" || { drive_sleep "$poll"; settled=0; }
      return 0 ;;
    *)
      # relaunch 讓 claude /exit 的空窗：結束，relaunch 結束時會起新的 drive，不睡完再送階段指令
      if [ "$code" = agent_not_running ] && drive_relaunching "$DRIVE_REPO" "$slug"; then
        say "drive: $slug 的 claude 在 relaunch 空窗（agent_not_running，relaunching_at 未過期），結束，relaunch 會起新的 drive"; return 1
      fi
      say "drive: $1 回 ${code:-$err}，等 $poll 秒"; drive_sleep "$poll"; settled=0; return 0 ;;
  esac
}

# dispatch.json 該卡的 relaunching_at 不到 10 分鐘、不晚於現在 1 分鐘（與 coordinate.py 的 RELAUNCH_MINUTES、CLOCK_SKEW_MINUTES 同值）才算 relaunch 進行中。
# 缺或過期回 1；格式不合在 stderr 印欄位名與原值再回 1（格式由 coordinate 驗證並通知，drive 照沒標記處理）
drive_relaunching() { # <repo> <slug>
  [ -f "$OPSX_STATE_DIR/dispatch.json" ] || return 1
  OPSX_KEY="$1/$2" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import datetime, json, os, sys
key = os.environ["OPSX_KEY"]
at = (json.load(open(sys.argv[1])).get(key) or {}).get("relaunching_at")
if at is None:
    sys.exit(1)
try:
    age = datetime.datetime.now(datetime.timezone.utc) - datetime.datetime.fromisoformat(at)
except (TypeError, ValueError) as e:
    sys.exit("drive: %s 的 relaunching_at=%r 不是帶時區的 ISO 8601（%s），當成沒有標記" % (key, at, e))
sys.exit(0 if datetime.timedelta(minutes=-1) <= age < datetime.timedelta(minutes=10) else 1)
PY
}

# agent 的 claude 沒帶這張卡的 --settings（hooks/_lib.sh args_lost_status 判出後留標記）：agent 寫不了檔，階段不會動，
# 寫 gate 只會堆。回 0 並印一行說明，呼叫者就結束 drive。
drive_args_lost() { # <repo> <slug>
  [ -f "$OPSX_STATE_DIR/args-lost/$1-$2" ] || return 1
  say "drive: $2 的 claude 啟動參數遺失（沒帶 --settings），階段不會動，不寫 gate、不 kick，結束；跑 opsx relaunch $2"
}

pane_lines() { # <repo> <slug>：pane 最後 20 行原文；pane 讀不到印空
  runtime_read "$1/$2" 2>/dev/null | tail -20 || true
}
pane_tail() { # <repo> <slug>：pane 最後 20 行壓成一行；pane 讀不到印空
  pane_lines "$1" "$2" | tr '\n' ' '
}
pane_dialog() { # <repo> <slug>：pane 停在的對話框種類（信任、權限），不是對話框印空
  dialog_kind "$(pane_lines "$1" "$2")"
}
pane_state() { # <repo> <slug>：pane 尾巴是 API 錯誤（error）、有背景工作或 subagent 在跑（busy），或都不是（idle）
  # shortcut: [已評估] busy 只認 inbox 證據裡見過的兩種畫面，沒在真 pane 上校正過，漏掉的樣式會退回開 gate，有需要再補
  case "$(pane_tail "$1" "$2")" in
    *rate_limit*|*"Usage limit reached"*|*"HTTP 429"*|*"API Error"*) echo error ;;
    *"still running"*|*"general-purpose "[0-9]*) echo busy ;;
    *) echo idle ;;
  esac
}
drive_gate_open() { # <card dir>：第一個 open 的 drive-<stage>-<n> 或 Stop hook 的「卡在接 /<stage>[ #<n>]」gate 的標題，沒有印空
  awk '/^## /{id = substr($0, 4)} /^status:[ \t]*open[ \t]*$/ && id ~ /^(drive-[a-z]+-[0-9]+|卡在接 \/[a-z]+( #[0-9]+)?)$/ {print id; exit}' "$1/gates.md"
}
# needs: run 的 gate 記下現在的內容指紋（記過的不動）：codex 卡與用 Bash 寫的 gates.md 不經 gate-timestamp hook。
# 記不下來只說一聲，opsx answer 那時不寫紀錄並說明
drive_gate_content() { # <card dir>
  local f
  for f in "$1/gates.md" "$1"/subs/*/gates.md; do
    [ -f "$f" ] && grep -qE '^needs:[[:blank:]]*run[[:blank:]]*$' "$f" || continue
    bash "$OPSX_ROOT/bin/opsx" test-record gate "$f" || say "drive: $f 開 gate 時的內容沒記下來"
  done
}
gate_field() { # <card dir> <gate id> <欄位>：該 gate 的欄位值，沒有印空
  awk -v id="$2" -v k="$3" '/^## /{cur = (substr($0, 4) == id)} cur && index($0, k ":") == 1 {sub(/^[^:]*:[ \t]*/, ""); print; exit}' "$1/gates.md"
}

write_stuck_gate() { # <card dir> <stage> <repo> <slug>：gates.md 加一個 open 的 decision gate，id 不跟舊的 drive gate 撞
  local d="$1" stage="$2" repo="$3" slug="$4" n lines tail_text kind
  lines="$(pane_lines "$repo" "$slug")"
  kind="$(dialog_kind "$lines")"
  if [ -n "$kind" ]; then write_dialog_gate "$d" "$kind" "$lines" "$repo" "$slug"; return; fi
  tail_text="$(printf '%s' "$lines" | tr '\n' ' ')"
  n=$(( $(grep -cE "^## drive-$stage-[0-9]+$" "$d/gates.md" 2>/dev/null || true) + 1 ))
  drive_append_gate "$d/gates.md" "$(
    printf '\n## drive-%s-%s\n' "$stage" "$n"
    printf 'type: decision\nstatus: open\n'
    printf '問題: drive 卡在 /opsx-workflow:%s：送出後階段沒動。可能跑到別的 skill（同名的內建指令），或 agent 沒做完這一步、做完了但沒寫出下一階段要的檔\n' "$stage"
    # 選項會變成看板的回覆按鈕，按下去的字直接送給 agent，所以寫成 agent 照著做得到的話
    printf '選項: 重做 /opsx-workflow:%s 一次，做不完就把卡在哪寫進 gates.md (Recommended) | 跳過這一步，在 decisions.tsv 寫下原因再往下走 | 停在這裡，把卡在哪寫進 gates.md 等人\n' "$stage"
    printf '建議: 先看 pane（板上開 pane）再回；要整張卡停掉用板上的「停止」\n'
    printf '證據: pane 最後 20 行：%s\n' "$tail_text"
    printf '預設: drive 停在這裡等，不再送 /opsx-workflow:%s\n' "$stage"
  )"
}

# opsx answer 讀整份再整份寫回：在鎖外 >> 的題會被它蓋掉，所以一律經鎖追加。
# 重試在 drive 自己的 shell 跑、睡覺經 drive_sleep，等鎖時 opsx stop 的 TERM、relaunch 的 USR1 照樣打斷得了。
# 試滿 OPSX_DRIVE_GATE_TRIES 次（預設 3）就停下 drive 並通知人（design D10）；trap 裡（DRIVE_IN_TRAP）只試一次、不睡。
# shortcut: 單次 opsx_append_gate 是前景 pipeline，TERM 最多晚 OPSX_GATES_LOCK_SECONDS 秒才處理；要更快就把這次呼叫也改走 drive_bg
drive_append_gate() { # <gates.md> <整段 gate>：寫成回 0；鎖以外的失敗回 1；trap 裡撞鎖回 3
  local tries="${OPSX_DRIVE_GATE_TRIES:-3}" n=0 rc
  while :; do
    n=$((n + 1))
    printf '%s\n' "$2" | opsx_append_gate "$1" && return 0
    rc=$?
    [ "$rc" = 3 ] || return 1
    [ -z "${DRIVE_IN_TRAP:-}" ] || return 3
    [ "$n" -lt "$tries" ] || drive_gate_giveup "$1" "$n"
    say "drive: 要開 gate 但 gates.md 的鎖被占著，等 ${poll:-0} 秒再試"
    drive_sleep "${poll:-0}"
  done
}
# 題開不出來時看板上看不到它，所以一定要通知人；drive_ended 讓協調者不再補一支 drive 撞同一把鎖
drive_gate_giveup() { # <gates.md> <試了幾次>：結束 drive（EXIT trap 寫 drive_ended）
  local slug; slug="$(basename "$(dirname "$1")")"
  DRIVE_ENDED="開不了 gate：gates.md 的鎖一直被占著"
  say "drive: $slug 要開 gate，但 gates.md 的鎖被占著，試了 $2 次，停下 drive 並通知人"
  runtime_notify "opsx：$slug 的 drive 停了" "要開 gate 但 gates.md 的鎖一直被占著（試了 $2 次）。查誰拿著 $1.lock，放掉後重開 drive" >/dev/null 2>&1 || say "drive: $slug 的通知沒送出"
  coordinate_kick "$slug"
  exit 0
}

# Claude Code 的對話框把 agent 卡住時，該做的是人到 pane 按 Yes，不是重做這一站。信任優先：兩種同時在畫面上時印信任。
# 只有問句不算：agent 的文字、grep 輸出、已經按掉的舊對話框都可能留著問句；對話框開著時最後的非空行是它的底列（Esc to …）。
# pane 窄時問句與底列會折行，所以看最後兩個非空行、問句接成一行再比
# shortcut: [已評估] 只認這四句加底列，信任那句與底列來自 skill-retrieval 的真畫面、權限兩句沒在真 pane 上校正過；漏掉的畫面照舊寫 drive-<站>-<n>，遇到再補
dialog_kind() { # <pane 最後 20 行原文>：信任、權限，或空
  case "$(printf '%s\n' "$1" | awk 'NF {prev = last; last = $0} END {print prev " " last}')" in
    *"Esc to "*) ;;
    *) return 0 ;;
  esac
  case "$(printf '%s' "$1" | tr '\n' ' ' | tr -s ' ')" in
    *"one you trust"*|*"trust this folder"*) echo 信任 ;;
    *"Do you want to proceed?"*|*"Do you want to make this edit"*) echo 權限 ;;
  esac
}

# id 不能是 drive-<站>-<n>：gaterule 會判成卡住題，needs: run 不生效，drive 也會把人的答覆當成「不是重做」而結束。
# drive 不讀這題的答案，答完就回迴圈頂端照常送站，所以只給一個選項；要停整張卡用板上的「停止」。
# herdr 自己認出 agent_blocked 時不走這裡，交給協調者的「在終端機等輸入」通知，人按完 Yes drive 就自己往下走。
# 呼叫者都是先讀到 pane 畫面才判出對話框，所以 dispatch.json 一定有 pane
write_dialog_gate() { # <card dir> <信任|權限> <pane 最後 20 行原文> <repo> <slug>
  local d="$1" kind="$2" lines="$3" repo="$4" slug="$5" n
  runtime_target "$repo/$slug" || return
  n=$(( $(grep -cE '^## dialog-[0-9]+$' "$d/gates.md" 2>/dev/null || true) + 1 ))
  drive_append_gate "$d/gates.md" "$(
    printf '\n## dialog-%s\n' "$n"
    printf 'type: decision\nneeds: run\nstatus: open\n'
    # needs: run 的題看板只顯示建議欄與一個回覆框，所以建議欄只寫人要做的動作
    printf '問題: pane %s 停在 Claude Code 的%s對話框，agent 在等人按，drive 送的指令進不去。到 pane 按完 Yes，在這題打任一字送出，drive 就往下走\n' "$RT_PANE" "$kind"
    printf '選項: 已在 pane 按 Yes，繼續做原本那一步 (Recommended)\n'
    printf '建議: 到 pane %s 按 Yes\n' "$RT_PANE"
    printf '證據: pane 最後 20 行：%s\n' "$(printf '%s' "$lines" | tr '\n' ' ')"
    printf '預設: drive 停在這裡等\n'
  )" || return
  say "drive: $slug 的 pane $RT_PANE 停在${kind}對話框，寫了 dialog-$n 等人到 pane 按 Yes"
}

# 手動 `opsx drive` 也要讓板上的「停止」殺得到，所以 pid 由 drive 自己寫，不靠 dispatch。
# 卡不在 dispatch.json 或已 stopped 時不寫（迴圈第一輪就會結束）。
drive_register() { # <repo/slug>
  [ -f "$OPSX_STATE_DIR/dispatch.json" ] || return 0
  OPSX_KEY="$1" OPSX_PID="$$" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import drivepid, jsonfile
key, me = os.environ["OPSX_KEY"], int(os.environ["OPSX_PID"])
def put(d):
    card = d.get(key)
    if card is None or card.get("mode") == "stopped":
        return
    other = card.get("drive_pid")
    # 舊 pid 被別的程序用了就覆寫；讀不到命令列時分不出來，當成還有一支在跑
    st = drivepid.state(other, *key.split("/", 1))[0] if other and other != me else None
    if st == drivepid.MINE:
        sys.exit("drive: %s 已經有一支 drive 在跑（pid %d）。要換就先 kill %d 或 opsx stop" % (key, other, other))
    if st == drivepid.UNKNOWN:
        sys.exit("drive: %s 的 drive_pid %d 還活著，但讀不到它的命令列，分不出是不是這張卡的 drive。要換就先 opsx stop" % (key, other))
    card["drive_pid"] = me
    card.pop("drive_ended", None)
    if card.get("mode") == "drive":
        card["mode"] = "autopilot"
jsonfile.update(sys.argv[1], put)
PY
}
# drive_pid 已空時也記收工原因：補 relaunch 前 drive 先放掉自己的 pid，之後刻意收工（撞鎖到上限、relaunch 題寫不進去）不記的話，協調者會每輪補 drive 重跑 relaunch
drive_unregister() { # <repo/slug>：只清自己的 pid，被 stop 或換人之後不動別人的；刻意收工的原因寫進 drive_ended
  [ -f "$OPSX_STATE_DIR/dispatch.json" ] || return 0
  OPSX_KEY="$1" OPSX_PID="$$" OPSX_ENDED="${DRIVE_ENDED:-}" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import jsonfile
def put(d):
    card = d.get(os.environ["OPSX_KEY"])
    if card is not None and card.get("drive_pid") in (None, int(os.environ["OPSX_PID"])):
        card["drive_pid"] = None
        if os.environ["OPSX_ENDED"]:
            card["drive_ended"] = os.environ["OPSX_ENDED"]
jsonfile.update(sys.argv[1], put)
PY
}
# needs: run 不加 by: coordinator：失敗原因要人看過才知道怎麼修，修好才跑得動那行指令
write_relaunch_gate() { # <card dir> <slug> <top> <證據>
  local d="$1" slug="$2" top="$3" err="$4" n
  n=$(( $(grep -cE '^## relaunch-failed-[0-9]+$' "$d/gates.md" 2>/dev/null || true) + 1 ))
  drive_append_gate "$d/gates.md" "$(
    printf '\n## relaunch-failed-%s\n' "$n"
    printf 'type: decision\nneeds: run\nstatus: open\n'
    printf '問題: 准了 MCP 工具後 drive 沒補上 relaunch，pane 讀不到新的 allow，叫不到那支工具。照證據修好原因後跑建議的指令，再回這題\n'
    printf '選項: 已修好並跑了 relaunch (Recommended)\n'
    printf '建議: opsx relaunch %s --repo %s\n' "$slug" "$top"
    printf '證據: %s\n' "$(printf '%s' "$err" | tr '\n' ' ')"
    printf '預設: pane 照舊沒有那支工具，drive 不再自己重試\n'
  )"
}
drive_clear_pending() { # <repo/slug>
  OPSX_KEY="$1" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import jsonfile
def put(d):
    card = d.get(os.environ["OPSX_KEY"])
    if card is not None:
        card.pop("relaunch_pending", None)
jsonfile.update(sys.argv[1], put)
PY
}
# relaunch 會先標 relaunching_at 再 kill drive，那時新 pane 馬上就讀到新的 allow，不要 gate。
# 十分鐘以上的標記是被強制終止的 relaunch 留下的殘留，跟 relaunch_mark set 同一條界線
# 題寫成才清記號：撞鎖沒寫成時記號留著，下一支 drive 或協調者還補得到
drive_pending_to_gate() { # <repo> <slug> <card dir> <top>
  OPSX_KEY="$1/$2" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY' || return 0
import datetime, json, os, sys
card = json.load(open(sys.argv[1])).get(os.environ["OPSX_KEY"]) or {}
at = card.get("relaunching_at")
relaunching = bool(at) and datetime.datetime.now(datetime.timezone.utc) - datetime.datetime.fromisoformat(at) < datetime.timedelta(minutes=10)
sys.exit(0 if card.get("relaunch_pending") and card.get("mode") != "stopped" and not relaunching else 1)
PY
  local rc=0
  write_relaunch_gate "$3" "$2" "$4" "drive 在補 relaunch 之前被人手動停（Ctrl-C 或 kill），協調者不補人停的 drive" || rc=$?
  # 寫不進去（撞鎖或鎖以外）：記號留著，下次起 drive 會補；看板上沒有這題，所以通知人一次（design D15、D17）
  if [ "$rc" != 0 ]; then
    local why="gates.md 寫不進去"
    [ "$rc" = 3 ] && why="gates.md 的鎖被占著"
    runtime_notify "opsx：$2 的 relaunch 還沒補" "drive 被手動停時要開 relaunch 題，但${why}。記號還在，處理好後重開 drive（opsx drive $2 --repo $4）就會補 relaunch" >/dev/null 2>&1 || say "drive: $2 的通知沒送出"
    return 0
  fi
  drive_clear_pending "$1/$2"
}
drive_relaunch_pending() { # <repo> <slug>
  OPSX_KEY="$1/$2" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import json,os,sys
c=json.load(open(sys.argv[1])).get(os.environ["OPSX_KEY"]) or {}; sys.exit(0 if c.get("relaunch_pending") else 1)
PY
}
drive_released() { # <repo> <slug>
  OPSX_KEY="$1/$2" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import json,os,sys
c=json.load(open(sys.argv[1])).get(os.environ["OPSX_KEY"]) or {}; sys.exit(0 if c.get("released_at") else 1)
PY
}
dispatched() { # <repo> <slug>
  [ -f "$OPSX_STATE_DIR/dispatch.json" ] || return 1
  OPSX_KEY="$1/$2" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import json,os,sys
d=json.load(open(sys.argv[1])); c=d.get(os.environ["OPSX_KEY"]); sys.exit(0 if c is not None and c.get("mode") != "stopped" else 1)
PY
}

# 代管卡（via）與已交接的父卡（handed_to）的 herdr_name 是 session 或子卡的 agent，drive 對它送話會打到別人的 pane。
# 是這兩種就印一行說明並回 0，呼叫者結束 drive；不 kick coordinate，因為沒有東西壞掉
drive_not_own_agent() { # <repo> <slug>
  OPSX_KEY="$1/$2" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import json, os, sys
key = os.environ["OPSX_KEY"]
e = json.load(open(sys.argv[1]))[key]
if e.get("via"):
    print("drive: %s 由 %s 代管，沒有自己的 agent，結束" % (key, e["via"]))
elif e.get("handed_to"):
    print("drive: %s 已交接給 %s，結束" % (key, "、".join(e["handed_to"])))
else:
    sys.exit(1)
PY
}

# 要人的時刻叫 coordinate 馬上跑一輪（重派、通知人），不等 launchd 的 5 分鐘。失敗只記一行，drive 照原本的路走
coordinate_kick() { # <slug>
  local err
  err="$(opsx coordinate --kick 2>&1 >/dev/null)" || say "drive: $1 叫不動 opsx coordinate --kick：$err"
}

opsx_status_quiet() { # <top> <slug> <phase> <n/t> <label>
  ( cd "$1" && bash "$OPSX_ROOT/bin/opsx" status "$3" "$4" "$5" --change "$2" >/dev/null 2>&1 ) || true
}
