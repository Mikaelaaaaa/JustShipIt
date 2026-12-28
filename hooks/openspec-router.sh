#!/usr/bin/env bash
# SessionStart / UserPromptSubmit：看 changes/<slug>/ 的狀態，注入一行「階段 · slug · kind · Read 清單」，
# 卡派出去過的話後面再接這張卡模式的行為規則。沒對到卡時那一行只印進行中 change 的張數：
# 這行每句 prompt、每個背景通知都會注入且留在上下文，列出每張卡的 `/<stage> <slug>` 會讓協調者 session 每輪多背上千 token。
# 平行流程關鍵詞優先；prompt 說 tdd → apply 3b 只寫測試。要求檔 §8.3 Router 表、§8.5、§3.6 自主程度表。
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/rules.sh"

top="$(repo_top)"
[ -n "$top" ] && [ -d "$top/openspec" ] || exit 0   # 不是 opsx repo，什麼都不印

ev="$(hook_event)"; ev="${ev:-UserPromptSubmit}"
prompt="$(hook_prompt)"
lower="$(printf '%s' "$prompt" | tr '[:upper:]' '[:lower:]')"

# autopilot 的 agent 一在 pane 裡問，herdr 就判 blocked，drive 送不進下一句，所以每一句 prompt 都提醒
rule=""
slug="$(card_slug)"
# 子殼 <主>--<子> 跟主卡共用 pane，dispatch.json 只有主卡的條目
key="${slug%%--*}"
if [ -n "$slug" ]; then
  mode="$(card_mode "$(basename "$top")" "$key" 2>/dev/null || true)"
  case "$mode" in
    autopilot|drive)
      # 測試在 agent 所在的 worktree 跑，主 checkout 可能在別的分支，所以看 cwd 的 toplevel 不看 $top。
      # cwd 在 git 目錄裡時沒有 work tree，--show-toplevel 失敗。worktree 的 git 目錄（.git/worktrees/<名>/）有 gitdir 檔，
      # 內容是那棵 worktree 的 .git 檔路徑（--relative-paths 建的是相對於 git 目錄），用它找回 worktree 根；
      # 主 checkout 的 .git/ 沒有這個檔、或 worktree 目錄已刪還沒 prune 時，看主 checkout
      if ! test_root="$(git -C "$(hook_cwd)" rev-parse --show-toplevel 2>/dev/null)"; then
        gd="$(git -C "$(hook_cwd)" rev-parse --absolute-git-dir 2>/dev/null || true)"
        test_root="$top"
        if [ -n "$gd" ] && [ -f "$gd/gitdir" ]; then
          wt_git="$(cat "$gd/gitdir")"
          case "$wt_git" in /*) ;; *) wt_git="$gd/$wt_git" ;; esac
          [ -d "$(dirname "$wt_git")" ] && test_root="$(dirname "$wt_git")"
        fi
      fi
      rule=" · $(rule_autopilot "$test_root")"
      if [ "$ev" = SessionStart ]; then
        lost_rc=0; lost_why="$(args_lost_status "$(basename "$top")" "$key" "$mode")" || lost_rc=$?
        case "$lost_rc" in
          1) rule=" · 參數遺失，跑 opsx relaunch $key$rule" ;;
          2) rule=" · 無法判斷啟動參數：$lost_why$rule" ;;
        esac
      fi ;;
    interactive) rule=" · $(rule_interactive)" ;;
  esac
fi

# 第二站之後由 drive 送、重派由 coordinate 送，都不帶指示；只有這裡每句都跑，所以由這裡提醒。每句都跑，只用 awk 不起 python
card="$(card_dir)"
if [ -n "$card" ] && [ -f "$card/inbox.md" ]; then
  notes="$(awk '/^## 派工指示[[:space:]]*$/ { f = 1; next } /^## / { f = 0 } f && /^- / { n++ } END { print n + 0 }' "$card/inbox.md")"
  if [ "$notes" -gt 0 ]; then rule=" · 派工指示 $notes 條 · Read $card/inbox.md ## 派工指示 · 跟 D 衝突開 gate$rule"; fi
fi

if conflict="$(card_conflict)"; then
  rule=" · 注意：${conflict}，狀態與 commit 會被擋；先把 worktree 切回 pane 的卡的分支，或 opsx status 帶 --change$rule"
fi

# 背景通知的內文不是使用者在叫某個流程，不比平行流程與 tdd 關鍵字
notice=0
case "${prompt#"${prompt%%[![:space:]]*}"}" in "<task-notification>"*) notice=1 ;; esac
pkw=""
if [ "$notice" = 0 ]; then
  for kw in babysit pickup pause forensics correct reflect audit deepen dispatch; do
    case " $lower " in *"/$kw "*|*" $kw "*|*"/$kw"*|*"/opsx-workflow:$kw"*) pkw="$kw"; break ;; esac
  done
  case "$prompt" in
    *反思*) pkw="${pkw:-reflect}" ;;
    *糾正*) pkw="${pkw:-correct}" ;;
  esac
fi
if [ -n "$pkw" ]; then
  # 有卡資料夾才點名：card_slug 可能是分支推出、沒有資料夾的名字
  ctag=""; [ -n "$card" ] && ctag=" · 卡 $slug"
  ctx "$ev" "opsx 平行流程：$pkw$ctag · Read $OPSX_ROOT/skills/$pkw/SKILL.md；做完下一次 prompt 重讀主流程狀態$rule"; exit 0
fi

if [ -n "$card" ]; then stage="$(card_stage)"
else
  stage="$(active_changes "$top" | awk 'END { printf "explore · 沒有對到卡 · 未封存 %d 張 · 新工作先建殼 · skills/explore/SKILL.md", NR }')"
fi
[ "$notice" = 1 ] || case " $lower " in *" tdd "*|*"/tdd"*|*"tdd "*)
  ctx "$ev" "opsx：tdd · ${slug:-?} · 只做 apply 骨架 3b（照 tasks.md 的 驗收 / 測試 兩行寫測試含邊界，跑一次確認紅，不單獨 commit，測試留在工作區，之後跟實作同進該 change 的一個 commit），寫完停，不實作 · Read skills/apply/SKILL.md · skills/tdd/SKILL.md$rule"; exit 0 ;;
esac
ctx "$ev" "opsx：$stage$rule"
