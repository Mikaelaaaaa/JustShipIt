#!/usr/bin/env bash
# opsx merge-card <來源> --into <目標> --repo <path>：把同 repo 的收件卡併進另一張卡。
# 先驗目標與來源，把來源的 kind_of_work / impact / evidence 併進目標 frontmatter（等級不低於兩張卡各自的），再用 opsx_drop
# 捨棄來源（理由「併入 <repo>/<目標>」），最後在目標 inbox.md 的 ## 證據 段尾端追加一行、decisions.tsv 記一列。捨棄會歸檔、退不回來，所以能驗的都在捨棄之前驗完。
# specs/board-actions「併進既有的卡」。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/drop.sh"

# 印 inbox.md frontmatter 裡 <key> 的值；沒有這個欄就什麼都不印
frontmatter_field() { # <inbox.md> <key>
  awk -v k="$2" 'NR==1 && !/^---/{exit} NR>1 && /^---/{exit} index($0, k ":") == 1 {v = substr($0, length(k) + 2); sub(/^ +/, "", v); sub(/\r$/, "", v); print v; exit}' "$1"
}

opsx_merge-card() {
  local src="" into="" top=""
  local usage="merge-card: 用法 opsx merge-card <來源> --into <目標> --repo <path>"
  while [ $# -gt 0 ]; do
    case "$1" in
      --into) [ $# -ge 2 ] || die "$usage"; into="$2"; shift 2 ;;
      --repo) [ $# -ge 2 ] || die "$usage"; top="$2"; shift 2 ;;
      -*) die "merge-card: 不認得的選項 $1" ;;
      *) [ -z "$src" ] || die "$usage"; src="$1"; shift ;;
    esac
  done
  [ -n "$src" ] && [ -n "$into" ] && [ -n "$top" ] || die "$usage"
  [[ "$src" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || die "merge-card: 來源 slug 不合格：$src"
  [[ "$into" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || die "merge-card: 目標 slug 不合格：$into"
  [ "$into" != "$src" ] || die "merge-card: 目標 $into 就是來源本身"

  top="$(opsx_repo_top "$top")"
  local repo ch; repo="$(basename "$top")"; ch="$top/openspec/changes"
  local s_inbox="$ch/$src/inbox.md" t_inbox="$ch/$into/inbox.md"
  [ -f "$s_inbox" ] || die "merge-card: 來源沒有 inbox.md：$s_inbox"
  [ -f "$t_inbox" ] || die "merge-card: 目標 $into 不存在：$t_inbox"
  grep -q '^## 證據$' "$t_inbox" || die "merge-card: 目標 $into 的 inbox.md 沒有 ## 證據 段，先手動補上：$t_inbox"
  local source url
  source="$(frontmatter_field "$s_inbox" source)"
  [ -n "$source" ] || die "merge-card: 來源 $src 的 inbox.md frontmatter 沒有 source:：$s_inbox"
  url="$(frontmatter_field "$s_inbox" upstream_url)"

  # 事實欄位：捨棄之前只驗（來源的 impact 沒有 evidence、目標沒有 frontmatter 會在這裡失敗，兩張卡都沒動），
  # 捨棄成功之後才寫進目標；來源 inbox 先複製出來，因為捨棄會把它歸檔
  MERGE_CARD_COPY="$(mktemp "${TMPDIR:-/tmp}/opsx-merge-card.XXXXXX")" || die "merge-card: 開不了暫存檔"
  trap 'rm -f "$MERGE_CARD_COPY"' EXIT   # opsx_drop 拒絕時走 die 離開，暫存檔也要收
  cp "$s_inbox" "$MERGE_CARD_COPY" || die "merge-card: 複製來源 inbox 失敗：$s_inbox"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" carry-check "$ch/$into" "$MERGE_CARD_COPY" "$src" || die "merge-card: 來源 $src 的事實欄位併不進 ${into}，兩張卡都沒動"

  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" open-check "$ch/$into" || die "merge-card: 目標 $into 不收併入，兩張卡都沒動"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" summary-check "$MERGE_CARD_COPY" "$src" \
    || die "merge-card: 來源 $src 併進去拆不回來（上面是原因），兩張卡都沒動"
  # 標題被刪、目錄還在時附件一樣會隨來源歸檔；.DS_Store 是 Finder 寫的，跟 file.sh 一樣可以丟
  local att="$ch/$src/attachments" files=""
  [ ! -d "$att" ] || files="$(find "$att" ! -type d ! -name .DS_Store)" \
    || die "merge-card: 讀不了來源 $src 的 attachments/（上面是原因），不知道有沒有附件，兩張卡都沒動"
  [ -z "$files" ] || die "merge-card: 來源 $src 的 attachments/ 有附件，附件隨來源歸檔，併進去拆不回來，兩張卡都沒動：${files}"

  opsx_drop "$src" --repo "$top" -- "併入 $repo/$into"
  local mid   # 目標已有同 id 的段時會是 <src>-2，carry 要記進這次寫的那段
  mid="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" append-full "$ch/$into" "$MERGE_CARD_COPY" "$src" "$(now_iso)")" \
    || die "merge-card: $repo/$src 已歸檔，但全文寫不進 ${t_inbox}；請手動把 $src 的一句話與證據以 ## 併入： 段補進去"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" carry "$ch/$into" "$MERGE_CARD_COPY" "$src" "$mid" \
    || die "merge-card: $repo/$src 已歸檔，但事實欄位寫不進 ${t_inbox}；請手動把來源的 kind_of_work / impact / evidence 補進去"

  local line="- 併進：$repo/$src · source: $source"
  [ -z "$url" ] || line="$line · $url"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" evidence "$ch/$into" "$line" \
    || die "merge-card: $repo/$src 已併進並歸檔，但寫不進 ${t_inbox}；請手動在 ## 證據 段補上：$line"
  log_row "$ch/$into" 你 已決定 "併進：$repo/$src"
  say "merge-card: $repo/$src 已併進 $repo/$into"
}
