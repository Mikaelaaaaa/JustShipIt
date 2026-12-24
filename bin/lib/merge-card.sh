#!/usr/bin/env bash
# opsx merge-card <來源> --into <目標> --repo <path> [--folded] [--in-progress]：把同 repo 的卡併進另一張卡。
# 來源整份 inbox 變成目標的一段 ## 併入（來源自己的併入段也一起帶過去），目標有 tasks.md 時來源的 task 變成新的一段，
# workplan 裡依賴來源的改成依賴目標、來源的 PR 移除，最後歸檔來源（outcome: merged-into、merged_into: <目標>）。
# --folded：來源的 explore.md、grill.md、design.md、specs/、subs/ 已經由 agent 整理進目標。--in-progress：使用者說要併開發中的卡，卡的 pane 不能帶。
# 能驗的都在寫之前驗完；寫到一半失敗時再跑一次同一個指令會接著做完（bin/lib/cardmerge.py）。
# specs/board-actions「併進既有的卡」、specs/card-folding。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/drop.sh"

opsx_merge-card() {
  local src="" into="" top="" flags=""
  local usage="merge-card: 用法 opsx merge-card <來源> --into <目標> --repo <path> [--folded] [--in-progress]"
  while [ $# -gt 0 ]; do
    case "$1" in
      --into) [ $# -ge 2 ] || die "$usage"; into="$2"; shift 2 ;;
      --repo) [ $# -ge 2 ] || die "$usage"; top="$2"; shift 2 ;;
      --folded|--in-progress) flags="$flags,${1#--}"; shift ;;
      -*) die "merge-card: 不認得的選項 $1" ;;
      *) [ -z "$src" ] || die "$usage"; src="$1"; shift ;;
    esac
  done
  [ -n "$src" ] && [ -n "$into" ] && [ -n "$top" ] || die "$usage"
  [[ "$src" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || die "merge-card: 來源 slug 不合格：$src"
  [[ "$into" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || die "merge-card: 目標 slug 不合格：$into"
  [ "$into" != "$src" ] || die "merge-card: 目標 $into 就是來源本身"

  case "$flags," in
    *,in-progress,*) ! in_card_pane || die "merge-card: --in-progress 只有使用者或協調者能帶，派出去的卡的 pane 不行；開發中的卡不併，改用 workplan 的 depends-on" ;;
  esac

  top="$(opsx_repo_top "$top")"
  local repo ch; repo="$(basename "$top")"; ch="$top/openspec/changes"
  local s_inbox="$ch/$src/inbox.md" t_inbox="$ch/$into/inbox.md"
  [ -f "$s_inbox" ] || die "merge-card: 來源沒有 inbox.md：$s_inbox"
  [ -f "$t_inbox" ] || die "merge-card: 目標 $into 不存在：$t_inbox"
  grep -q '^## 證據$' "$t_inbox" || die "merge-card: 目標 $into 的 inbox.md 沒有 ## 證據 段，先手動補上：$t_inbox"
  [ -n "$(frontmatter_field "$s_inbox" source)" ] || die "merge-card: 來源 $src 的 inbox.md frontmatter 沒有 source:：$s_inbox"

  # 標題被刪、目錄還在時附件一樣會隨來源歸檔；.DS_Store 是 Finder 寫的，跟 file.sh 一樣可以丟
  local att="$ch/$src/attachments" files=""
  [ ! -d "$att" ] || files="$(find "$att" ! -type d ! -name .DS_Store)" \
    || die "merge-card: 讀不了來源 $src 的 attachments/（上面是原因），不知道有沒有附件，兩張卡都沒動"
  [ -z "$files" ] || die "merge-card: 來源 $src 的 attachments/ 有附件，附件隨來源歸檔，併進去拆不回來，兩張卡都沒動：${files}"
  closing_ready merge-card "$top" "$src"

  # 來源的使用者裁示要跟到目標：協調者答目標卡的 gate 時只讀目標的 decisions.tsv。哪些列算裁示照 rulings.py，
  # 代跑 gate 的指令輸出、轉述與併進紀錄不搬。歸檔會把來源整個搬走，所以先讀出來
  local rc=0 left rulings=""
  rulings="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/rulings.py" carry "$ch/$src" "$src")" \
    || die "merge-card: 讀不出來源 $src 的使用者裁示（上面是原因），兩張卡都沒動"
  closing_argv "$top" "$src" "併到 $repo/$into" merged-into
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cardmerge.py" "$top" "$src" "$into" "$(now_iso)" "${flags#,}" -- "${CLOSING_ARGV[@]}" || rc=$?
  case "$rc" in
    0) ;;
    3)
      left="$(closing_left "$top" "$src")"
      die "merge-card: $repo/$src 還沒收掉（上面是原因），$into 可能已寫了一部分；處理好原因後再跑一次同一個指令，會接著做完${left:+。歸檔區留有這次的副本，先把 $ch/$src 缺的檔從副本搬回來，再手動刪副本：$left}" ;;
    *) die "merge-card: 來源 $src 併不進 ${into}，兩張卡都沒動（上面是原因）" ;;
  esac
  closing_done merge-card "$repo" "$src"
  log_row "$ch/$into" 你 已決定 "併進：$repo/$src"
  [ -z "$rulings" ] || printf '%s\n' "$rulings" | opsx_append "$ch/$into/decisions.tsv" || die "merge-card: 來源的使用者裁示寫不進 $ch/$into/decisions.tsv"
  say "merge-card: $repo/$src 已併進 $repo/$into"
}
