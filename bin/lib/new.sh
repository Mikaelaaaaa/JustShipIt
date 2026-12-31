#!/usr/bin/env bash
# opsx new --name <卡名> [--repo <path>] [--source <me|agent:<slug>>] [--type <bug|功能|想法|技術債|待定>] [--kind-of-work <incident|planned>] [--impact <值,…>] [--evidence <一行>] [--not-security <理由>] [--attach <file>]… -- <一句話>：＋新增一張收件卡，印出 slug。
# 給了 repo 就在那裡建殼；沒給就寫 <state>/unfiled/<slug>.md，等 opsx file 選 repo（board-inbox D6）。
# slug 就是 --name，誰開的都不加前綴，同名依序加 -2。specs/board-actions「新增到收件匣」「新增時附檔」「agent 開的卡標明來源」「卡名由 --name 指定」。
# --attach 的檔複製進卡的 attachments/（待分類是 unfiled/<slug>/attachments/），有附件時 source: paste。
# 環境變數 OPSX_CARD 有值（dispatch 啟動的 claude agent 都帶），或在 dispatch 的 worktree（<top>/.claude/worktrees/<slug>）裡呼叫，是 agent 開的：source: agent:<slug>；這時帶 --source me 報錯，--source agent:<slug> 照收。
# agent 開的卡必帶 --kind-of-work；incident 還要 --impact 與 --evidence（references/priority.md 的事實欄位）。使用者開的卡不強制，沒帶是 planned。
# type 沒帶時 agent 開的卡是 bug、其他是待定。
# 提到同一個 repo 檔案、還沒開發的卡列在新卡的 ## 候選，併不併由 explore 判斷（specs/card-folding「開卡列出候選不自動併」）。
# 派出去的 agent 沒帶 --standalone "<為什麼在本卡範圍外>" 時不開新卡：寫回自己的卡（子 change 寫回主卡），stdout 印自己的卡名。
# 寫回帶 incident 事實時，事實照 merge-card 的規則併進自己卡的 frontmatter，算出 P0 在 stderr 提示開 p0-review gate；planned 寫回不動 frontmatter。
# 卡已合併、已封存或找不到時沒有地方寫回，照開新卡；--repo 是別的 repo 時也開新卡，不帶自己卡的 spec:（路徑在那邊讀不到）。specs/card-folding「agent 替自己的卡開卡時寫回自己的卡」。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/note.sh"

OPSX_ATTACH_MAX=10485760

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# 事實欄位（references/priority.md）：值域、incident 要 impact 與 evidence、planned 不填 impact；agent 開的卡一定要有 kind。
check_fact_flags() { # <source> <kind> <impact> <evidence>
  local src="$1" kind="$2" impact="$3" evidence="$4" v
  case "$src" in agent:*) [ -n "$kind" ] || die "new: agent 開的卡要帶 --kind-of-work incident|planned（incident 還要 --impact 與 --evidence）" ;; esac
  case "$kind" in ""|incident|planned) ;; *) die "new: --kind-of-work 要是 incident 或 planned，拿到：$kind" ;; esac
  case "$impact$evidence" in *$'\n'*|*$'\r'*) die "new: --impact 與 --evidence 不能有換行" ;; esac
  for v in $(printf '%s' "$impact" | tr ',' ' '); do
    case "$v" in security|data|prod_or_main|workaround_exists|blocks_all_agents) ;; *) die "new: --impact 不認得「${v}」，要是 security、data、prod_or_main、workaround_exists、blocks_all_agents 之一" ;; esac
  done
  [ "$kind" = incident ] || [ -z "${impact//[[:space:],]/}" ] || die "new: --impact 只有 incident 填（kind 是「${kind:-planned}」）"
  if [ "$kind" = incident ]; then
    [ -n "${impact//[[:space:],]/}" ] || die "new: incident 要帶 --impact"
    [ -n "${evidence//[[:space:]]/}" ] || die "new: incident 要帶 --evidence（沒有證據不能填 impact）"
  fi
}

# 點名守衛檔或說到繞過的卡，開卡的人要說是不是安全問題（specs/guard-finding-intake）；守衛檔與字眼只列在這裡
GUARD_FINDING_RE='grant-gate|security-guard|cmdsegments|bypass|繞過|放行|symlink'
check_guard_finding() { # <一句話> <evidence> <kind> <impact> <有沒有帶 --not-security> <理由> [<附件>…]
  local said="$1" ev="$2" kind="$3" impact="$4" set="$5" reason="$6" attached=""; shift 6
  # 繞過的重現內容常貼成附件，不只寫在一句話裡。不用 pipe 餵 grep：grep -q 一找到就關掉，
  # 寫的那端收到 SIGPIPE，pipefail 會讓整段當成沒找到
  if [ $# -gt 0 ]; then
    attached="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/attachtext.py" "$@")" || die "new: 讀不出附件的文字，沒辦法做守衛字眼檢查"
  fi
  grep -qiE "$GUARD_FINDING_RE" <<< "$said"$'\n'"$ev"$'\n'"$attached" || return 0
  [ "$kind" = incident ] && [[ ",${impact//[[:space:]]/}," == *,security,* ]] && return 0
  [ -n "$set" ] && [ -n "${reason//[[:space:]]/}" ] && return 0
  die "new: 一句話、--evidence 或附件點名守衛（grant-gate、security-guard、cmdsegments）或說到 bypass／繞過／放行／symlink，要說是不是安全問題：守衛放行了該擋的就帶 --kind-of-work incident --impact security --evidence \"<重現指令>\"；不是就帶 --not-security \"<為什麼不是>\"（不能是空的）"
}

# 寫回自己的卡：派工指示多一條；propose 過的卡（有 tasks.md）再多一個沒勾的 task。不送 prompt：寫的人就是這張卡的 agent
write_back() { # <卡目錄> <一句話> <type> <kind> <impact> <evidence> <不是安全問題的理由> [<附件路徑，相對於卡目錄>…]
  local d="$1" text="$2" kind="$4" impact="$5" evidence="$6" facts="" tid lv; shift 2
  [ -z "$1" ] || facts="；type: $1"
  [ -z "$2" ] || facts="${facts}；kind_of_work: $2"
  [ -z "$3" ] || facts="${facts}；impact: $3"
  [ -z "$4" ] || facts="${facts}；證據：$4"
  [ -z "$5" ] || facts="${facts}；不是安全問題：$5"
  shift 5
  [ $# -eq 0 ] || facts="${facts}；附件：$*"
  [ -z "$facts" ] || facts="（${facts#；}）"
  note_append "$d" "$(note_oneline "$text$facts")" || die "new: 寫不進 $d/inbox.md"
  if [ -f "$d/tasks.md" ]; then
    tid="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cardtasks.py" add "$d" "$text")" || die "new: inbox.md 已寫，但 task 加不進 $d/tasks.md（上面是原因），請手動加一個沒勾的 task：$text"
  fi
  # planned 寫回不動本卡事實，evidence 只留在派工指示（self-incident-writeback D5）
  if [ "$kind" = incident ]; then
    if ! "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" write-back "$d" "$kind" "$impact" "$evidence"; then
      log_row "$d" 系統 已決定 "寫回本卡：${text}（事實沒併進 frontmatter）" "${tid:+task $tid}"
      die "new: 派工指示${tid:+與 task $tid}已寫，但事實併不進 $d/inbox.md 的 frontmatter（上面是原因）。不要重跑 opsx new；請手動併進 frontmatter，impact 跟原有的取聯集、evidence 用「 ; 」接在原有的後面，不要覆蓋：kind_of_work: incident；impact: ${impact}；evidence: ${evidence}"
    fi
    # 等級算不出不擋寫回：內容已經寫好了
    if lv="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/priority.py" get "${d%/openspec/changes/*}" "$(basename "$d")")"; then
      # 使用者覆寫的 P0 不審：references/priority.md「P0 審核」
      case "$lv" in P0$'\t'P0：使用者：*) ;; P0*) printf 'opsx: new: 本卡 %s 已是 P0（%s），照 references/priority.md 的「P0 審核」在本卡 gates.md 開 p0-review gate\n' "$(basename "$d")" "${lv#*$'\t'}" >&2 ;; esac
    else
      warn "new: 事實已併進本卡，但等級算不出來（上面是原因）"
    fi
  fi
  # 超過上限也照樣寫回，內容不能丟；讓 agent 現在就知道要移段，不等到下次 opsx check
  ! created_after "$d" "$SIZE_SINCE" || check_size "$d" | sed "s/^/opsx: new: /" >&2
  log_row "$d" 系統 已決定 "寫回本卡：$text" "${tid:+task $tid}"
  printf 'opsx: new: 寫回自己的卡 %s%s，沒有開新卡；在本卡範圍外的才開新卡，重跑並帶 --standalone "<為什麼在本卡範圍外>"\n' "$(basename "$d")" "${tid:+（task ${tid}）}" >&2
  printf '%s\n' "$(basename "$d")"
}

opsx_new() {
  local top="" text="" name="" name_set="" source="" type="" type_set="" kind="" impact="" evidence="" standalone="" standalone_set="" not_security="" not_security_set="" prefix=me files=() names=() f b stem ext cand n taken=$'\n' i wt mt="" conflict self="" home="" spec=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) top="$2"; shift 2 ;;
      --name) [ $# -ge 2 ] || die "new: --name 後面要給卡名"; name="$2"; name_set=1; shift 2 ;;
      --source) [ $# -ge 2 ] || die "new: --source 後面要給 me 或 agent:<slug>"; source="$2"; shift 2 ;;
      --kind-of-work) [ $# -ge 2 ] || die "new: --kind-of-work 後面要給 incident 或 planned"; kind="$2"; shift 2 ;;
      --impact) [ $# -ge 2 ] || die "new: --impact 後面要給值"; impact="$2"; shift 2 ;;
      --evidence) [ $# -ge 2 ] || die "new: --evidence 後面要給一行證據"; evidence="$2"; shift 2 ;;
      --attach) [ $# -ge 2 ] || die "new: --attach 後面要給檔案"; files+=("$2"); shift 2 ;;
      --type) [ $# -ge 2 ] || die "new: --type 後面要給 bug、功能、想法、技術債、待定 之一"; type="$2"; type_set=1; shift 2 ;;
      --standalone) [ $# -ge 2 ] || die "new: --standalone 後面要給為什麼在本卡範圍外"; standalone="$2"; standalone_set=1; shift 2 ;;
      --not-security) [ $# -ge 2 ] || die "new: --not-security 後面要給為什麼不是安全問題"; not_security="$2"; not_security_set=1; shift 2 ;;
      --) shift; text="$*"; break ;;
      *) die "new: 用法 opsx new --name <卡名> [--repo <path>] [--standalone <為什麼在本卡範圍外>] [--source <me|agent:<slug>>] [--type <bug|功能|想法|技術債|待定>] [--kind-of-work <incident|planned>] [--impact <值,…>] [--evidence <一行>] [--not-security <理由>] [--attach <file>]… -- <一句話>" ;;
    esac
  done
  if [ -n "$standalone_set" ]; then
    [ -n "${standalone//[[:space:]]/}" ] || die "new: --standalone 的理由不能是空的"
    case "$standalone" in *$'\n'*|*$'\r'*) die "new: --standalone 的理由不能有換行" ;; esac
  fi
  case "$not_security" in *$'\n'*|*$'\r'*) die "new: --not-security 的理由不能有換行" ;; esac
  if [ -n "$not_security_set" ] && [[ ",${impact//[[:space:]]/}," == *,security,* ]]; then
    die "new: --impact security 說是安全問題，--not-security 說不是，兩個只能帶一個"
  fi
  [ -n "$name_set" ] || die "new: 要補 --name <卡名>（kebab-case：小寫英文開頭，小寫英數以單一 - 連接，最多 32 字）"
  # 跟 openspec new change 收的名字同一套；單一 - 也擋掉子殼分隔 --
  local name_re='^[a-z][a-z0-9]*(-[a-z0-9]+)*$'
  [[ "$name" =~ $name_re ]] && [ ${#name} -le 32 ] || die "new: --name 要是 kebab-case（小寫英文開頭，小寫英數以單一 - 連接，最多 32 字），拿到：${name}"
  if [ -n "$type_set" ]; then
    case "$type" in bug|功能|想法|技術債|待定) ;; *) die "new: --type 要是 bug、功能、想法、技術債、待定 之一，拿到：${type}" ;; esac
  fi
  single_line "$text"
  wt="$(git_worktree_top)"
  # dispatch 的 claude 帶 OPSX_CARD（launch.sh 寫進 settings 的 env），agent cd 到哪都在。
  # shortcut: codex 沒有 env 通道，沿用 worktree 路徑判斷；codex 能注入環境變數時刪掉路徑判斷
  case "$wt" in
    */.claude/worktrees/*/*) wt="" ;;
    */.claude/worktrees/*) ;;
    *) wt="" ;;
  esac
  if [ -n "$wt" ] || [ -n "${OPSX_CARD:-}" ]; then
    [ "$source" != me ] || die "new: dispatch 的 agent 不要帶 --source me：agent 開的卡由系統標成 agent 來源，不能標成使用者開的"
    if [ -n "$wt" ]; then
      # 卡名比照 hooks/_lib.sh 的 card_slug：branch 對得到卡（含子殼 <主>--<子>）就用卡名，對不到才用資料夾名（Claude Code 自己開的 worktree 叫 agent-a<hex>）
      b="$(slug_from_branch "$(git_branch)")"; mt="$(git_toplevel)"
      # 分支被換到別張卡時照用分支卡，但在 stderr 警告
      if conflict="$(st_slug_conflict "$mt" "$b" "${wt##*/}")"; then
        warn "new: 注意：${conflict}，自己的卡算 ${b}"
      fi
      [ -n "$b" ] && [ -d "$(st_card_dir "$mt" "$b")" ] || b="${wt##*/}"
    else
      b="$OPSX_CARD"
    fi
    self="$b"; [ -n "$source" ] || source="agent:$b"
  fi
  [ -z "$source" ] || [[ "$source" =~ ^(me|agent:[A-Za-z0-9][A-Za-z0-9._-]*)$ ]] || die "new: --source 要是 me 或 agent:<slug>，拿到：$source"
  [ -z "$top" ] || top="$(opsx_repo_top "$top")"
  # 自己的卡在 worktree 所屬的 repo；只有 OPSX_CARD 時不知道是哪個 repo，用 --repo 給的
  self="${self%%--*}"; mt="${mt:-$top}"
  if [ -n "$self" ] && [ -n "$mt" ] && [ "${top:-$mt}" = "$mt" ] && [ -d "$mt/openspec/changes/$self" ]; then
    st_workplan_merged "$mt" "$self" || home="$mt/openspec/changes/$self"
    [ ! -f "$mt/openspec/changes/$self/inbox.md" ] || spec="$(frontmatter_field "$mt/openspec/changes/$self/inbox.md" spec)"
  fi
  if [ -n "$home" ] && [ -z "$standalone_set" ]; then
    check_fact_flags "" "$kind" "$impact" "$evidence"
    # 附件複製進自己的卡，原有的檔名算已經用掉
    for f in "$home"/attachments/*; do [ ! -e "$f" ] || taken+="$(lower "${f##*/}")"$'\n'; done
  else
    check_fact_flags "$source" "$kind" "$impact" "$evidence"
  fi
  for f in ${files[@]+"${files[@]}"}; do
    [ -f "$f" ] || die "new: --attach 不存在或不是一般檔案：$f"
    [ "$(( $(wc -c < "$f") ))" -le "$OPSX_ATTACH_MAX" ] || die "new: --attach $f 超過 10 MB"
    b="$(basename "$f")"
    # 檔名原樣寫進 inbox.md 的一行，帶換行就能插出新段落
    case "$b" in *[[:cntrl:]]*) die "new: --attach 檔名不能有控制字元：$(printf '%q' "$b")" ;; esac
    case "$b" in ?*.*) stem="${b%.*}"; ext=".${b##*.}" ;; *) stem="$b"; ext="" ;; esac
    cand="$b"; n=1
    # 不分大小寫比對：macOS 的檔案系統不分大小寫，A.png 與 a.png 會是同一個檔
    while [[ "$taken" == *$'\n'"$(lower "$cand")"$'\n'* ]]; do n=$((n+1)); cand="$stem-$n$ext"; done
    taken+="$(lower "$cand")"$'\n'; names+=("$cand")
  done
  # 附件先過上面的一般檔案與大小檢查才讀：FIFO 或終端機會讓讀檔卡住
  check_guard_finding "$text" "$evidence" "$kind" "$impact" "$not_security_set" "$not_security" ${files[@]+"${files[@]}"}

  text="$(printf '%s' "$text" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  if [ -n "$home" ] && [ -z "$standalone_set" ]; then
    if [ ${#names[@]} -gt 0 ]; then
      mkdir -p "$home/attachments" || die "new: 建不了 $home/attachments"
      for i in "${!files[@]}"; do cp "${files[$i]}" "$home/attachments/${names[$i]}" || die "new: 附件複製不進 $home/attachments"; done
    fi
    write_back "$home" "$text" "$type" "$kind" "$impact" "$evidence" "$not_security" ${names[@]+"${names[@]/#/attachments/}"}
    return
  fi
  case "$source" in
    agent:*) prefix=agent ;;
    *) source=me; [ ${#names[@]} -eq 0 ] || source=paste ;;
  esac
  [ -n "$type_set" ] || { [ "$prefix" = agent ] && type=bug || type=待定; }
  local slug body own="" near=""; slug="$name"
  # 子殼的 subagent 是 agent:<主>--<子>，它自己的卡是主殼
  case "$source" in agent:*) own="${source#agent:}"; own="${own%%--*}" ;; esac
  if [ -n "$top" ]; then
    near="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/mergematch.py" listed "$top" "$text" "$evidence" "$own")" || die "new: 找不出候選（上面是原因）"
  fi
  body="$(mktemp "${TMPDIR:-/tmp}/opsx-new.XXXXXX")"
  trap 'rm -f "$body"' RETURN
  printf -- '---\ntype: %s\nsource: %s\nfound: %s\nrelated:\nkind_of_work: %s\n' "$type" "$source" "$(date '+%Y-%m-%d')" "${kind:-planned}" > "$body"
  [ -z "$impact" ] || printf 'impact: %s\n' "$impact" >> "$body"
  [ -z "$evidence" ] || printf 'evidence: %s\n' "$evidence" >> "$body"
  [ -z "$not_security" ] || printf 'not_security: %s\n' "$not_security" >> "$body"
  # 從有規格的卡開出來的卡帶著同一份規格，pr 產邏輯表時才有得對
  [ -z "$spec" ] || printf 'spec: %s\n' "$spec" >> "$body"
  printf -- '---\n\n## 一句話\n\n%s\n\n' "$text" >> "$body"
  if [ ${#names[@]} -gt 0 ]; then
    printf '## 附件\n\n' >> "$body"
    printf -- '- attachments/%s\n' "${names[@]}" >> "$body"
    printf '\n' >> "$body"
  fi
  [ -z "$standalone" ] || printf '## 為什麼另開一張卡\n\n%s\n\n' "$standalone" >> "$body"
  [ -z "$near" ] || printf '## 候選\n\n%s\n\n' "$near" >> "$body"
  printf '## 證據\n\n' >> "$body"

  local s dest
  if [ -n "$top" ]; then
    s="$(new_shell "$top" "$slug" "$body")"
    dest="$top/openspec/changes/$s/attachments"
  else
    local dir="$OPSX_STATE_DIR/unfiled"
    s="$slug"; n=1
    mkdir -p "$dir"
    # set -C 讓重導向以 O_EXCL 建檔：建成功就是拿到這個 slug，並行的另一個呼叫只會建失敗再試下一號。
    # 附件資料夾 <slug>/ 已經在的 slug 也不能用，放掉剛建的空檔再換號。
    while :; do
      if ( set -C; : > "$dir/$s.md" ) 2>/dev/null; then
        [ -e "$dir/$s" ] || break
        rm -f "$dir/$s.md"
      elif [ ! -e "$dir/$s.md" ]; then
        die "new: 建不了 $dir/$s.md"
      fi
      n=$((n+1)); s="$(slug_candidate "$slug" "$n")"
    done
    cat "$body" > "$dir/$s.md" || { rm -f "$dir/$s.md"; die "new: 寫不進 $dir/$s.md"; }
    dest="$dir/$s/attachments"
  fi
  if [ ${#names[@]} -gt 0 ]; then
    mkdir -p "$dest"
    for i in "${!files[@]}"; do cp "${files[$i]}" "$dest/${names[$i]}"; done
  fi
  [ "$s" = "$slug" ] || printf '已有同名卡 %s，新卡叫 %s\n' "$slug" "$s" >&2
  printf '%s\n' "$s"
}
