#!/usr/bin/env bash
# opsx check <slug> [--repo <path>]：不給 --repo 看目前目錄的 repo。檢查 openspec/changes/<slug>/subs/ 底下每個子殼齊不齊（openspec CLI 只管主殼，子殼靠這支），
# explore.md 的 ## 步驟 九行齊不齊、有沒有 ## 會改的檔案，task 有沒有超過上限，agent 開的卡的事實欄位（本卡是 agent 開的，或本卡開出去的卡），併入項目有沒有去處，workplan 所屬 PR 的 mr 值認不認得，以及主殼與子殼 spec 的 Gherkin 寫法；歸檔時會掉的 scenario 照印但不算缺項。
# 一個缺項一行「subs/<子>/<檔>: <缺什麼>」或「explore.md 步驟 <號> <名>: <缺什麼>」，有缺項退出 1。只用 bash 與 awk：Stop hook 直接 source 它，不能依賴 python。
# 驗收：openspec/changes/split-plan/specs/subchange-propose/spec.md「opsx check 檢查子殼」；board-actions「agent 開的卡要帶事實欄位」。

opsx_check() {
  local top="" args=()
  while [ $# -gt 0 ]; do
    case "$1" in --repo) [ $# -ge 2 ] || die "check: --repo 要接路徑"; top="$2"; shift 2 ;; *) args+=("$1"); shift ;; esac
  done
  [ "${#args[@]}" -eq 1 ] || die "check: 用法 opsx check <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "check: 不在 git repo 裡，或給 --repo"
  local slug="${args[0]}" dir="$top/openspec/changes/${args[0]}"
  [ -d "$dir" ] || die "check: 沒有這張卡：$dir"
  local out cand gherkin; out="$(check_explore "$dir"; check_subs "$dir"; check_facts "$dir"; check_merged "$dir"; check_mr "$top" "$slug"; check_clauses "$top" "$slug"; check_basis "$dir"; ! created_after "$dir" "$SIZE_SINCE" || check_size "$dir")"; cand="$(check_blast "$top" "$dir")" || exit 2
  gherkin="$(check_gherkin "$dir")" || exit 2
  # 歸檔時會掉的 scenario 只印不擋（propose 補回或在 design.md 寫明為什麼刪）；比對跑不成（0、1 以外的退出碼）算缺項。
  # 只在這裡叫：Stop hook source 這個檔但不跑 opsx_check，不能依賴 python
  local scen rc=0
  scen="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/scenariocheck.py" "$top" "$slug" 2>&1)" || rc=$?
  case "$rc" in
    0) ;;
    1) printf '%s\n' "$scen" ;;
    2) out="${out:+$out$'\n'}$scen" ;;
    *) out="${out:+$out$'\n'}scenario-check 退出 $rc${scen:+：$scen}" ;;
  esac
  [ -z "$cand" ] || printf '%s\n' "$cand"
  [ -z "$out$gherkin" ] && return 0
  [ -z "$out" ] || printf '%s\n' "$out"
  [ -z "$gherkin" ] || printf '%s\n' "$gherkin"
  exit 1
}

# 主殼與子殼 specs 的 Gherkin 四條：Requirement 有正例與反例、Scenario Outline 底下有 Examples:、沒有禁用模糊詞、Background 沒有 THEN。
# 正反例與 Outline 認 Scenario 名稱結尾的五種標記（schemas/opsx/artifacts-specs.yaml 的 specs instruction）。
# 引號、反引號、表格列與 """ 區塊裡是資料，不比對模糊詞；英文模糊詞要整個字出現，不分大小寫。
# ```區塊整段不查，到檔尾還沒收尾就報；REMOVED / RENAMED 段的 Requirement 沒有 Scenario，不查。
# 主殼 .openspec.yaml 有 spec_format: when-then 就整張卡（含子殼）跳過；傳進來的是子殼目錄時也看主殼。
check_gherkin() { # <卡目錄，主殼或子殼>：一個問題一行「<相對路徑>: <問題>」；有問題且 repo schema 是舊版時，最後多一行叫人跑 opsx init
  local main="$1"
  [ "$(basename "$(dirname "$1")")" = subs ] && main="$(dirname "$(dirname "$1")")"
  grep -qE '^[[:space:]]*spec_format:[[:space:]]*when-then[[:space:]]*$' "$main/.openspec.yaml" 2>/dev/null && return 0
  local f specs=() words out list="$OPSX_ROOT/schemas/opsx/artifacts-specs.yaml"
  for f in "$1"/specs/*/spec.md "$1"/subs/*/specs/*/spec.md; do
    [ -f "$f" ] && specs+=("$f")
  done
  [ ${#specs[@]} -gt 0 ] || return 0
  words="$(sed -n 's/^[[:space:]]*禁用模糊詞：//p' "$list" | head -1)"
  [ -n "$words" ] || die "check: $list 沒有「禁用模糊詞：」那一行"
  out="$(awk -v base="$1/" -v words="$words" '
    function flushoutline() {
      if (outline != "" && !examples) printf "%s: Scenario「%s」是 Scenario Outline，底下沒有 Examples:\n", rel, outline
      outline = ""
    }
    function flushreq() {
      if (req != "" && !pos) printf "%s: Requirement「%s」沒有正例\n", rel, req
      if (req != "" && !neg) printf "%s: Requirement「%s」沒有反例\n", rel, req
      req = ""
    }
    # 英文詞要整個字出現：incorrectly 裡的 correctly 不算
    function hasword(s, x,   p, off, b, a) {
      off = 0
      while ((p = index(substr(s, off + 1), x)) > 0) {
        p += off
        b = (p == 1) ? "" : substr(s, p - 1, 1)
        a = substr(s, p + length(x), 1)
        if (b !~ /[A-Za-z0-9_]/ && a !~ /[A-Za-z0-9_]/) return 1
        off = p
      }
      return 0
    }
    BEGIN {
      nw = split(words, w, "、")
      for (i = 1; i <= nw; i++) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", w[i]); ascii[i] = (w[i] ~ /^[A-Za-z.]+$/); lw[i] = tolower(w[i]) }
    }
    function flushfence() {
      if (fence) printf "%s: 第 %d 行的 ``` 沒有收尾，之後整段沒檢查\n", rel, fenceat
      if (doc) printf "%s: 第 %d 行的 \"\"\" 沒有收尾，之後整段沒檢查\n", rel, docat
    }
    FNR == 1 { flushfence(); flushoutline(); flushreq(); rel =substr(FILENAME, length(base) + 1); fence = 0; doc = 0; bg = 0; skip = 0 }
    /^```/ { fence = !fence; fenceat = FNR; next }
    fence { next }
    /^[ \t]*"""[ \t\r]*$/ { doc = !doc; docat = FNR; next }
    doc { next }
    !/^[ \t]*\|/ {
      line = $0; gsub(/"[^"]*"/, "", line); gsub(/`[^`]*`/, "", line); low = tolower(line)
      for (i = 1; i <= nw; i++) if (ascii[i] ? hasword(low, lw[i]) : index(line, w[i])) printf "%s: 第 %d 行有模糊詞「%s」\n", rel, FNR, w[i]
    }
    /^#/ { bg = 0 }
    /^[ \t]*Background:/ { bg = 1; next }
    bg && /^[ \t]*- \*\*THEN\*\*/ { printf "%s: 第 %d 行 Background 含 THEN\n", rel, FNR; next }
    /^## / { flushoutline(); flushreq(); skip = ($0 ~ /^## (REMOVED|RENAMED) /); next }
    /^### / {
      flushoutline(); flushreq()
      if (!skip && $0 ~ /^### Requirement:/) { req = $0; sub(/^### Requirement:[ \t]*/, "", req); pos = 0; neg = 0 }
      next
    }
    /^#### Scenario:/ {
      flushoutline()
      if (req == "") next
      name = $0; sub(/^#### Scenario:[ \t]*/, "", name); sub(/[ \t\r]+$/, "", name)
      if (name ~ /（(Scenario Outline，)?正例）$/ || name ~ /（Scenario Outline，正例＋反例）$/) pos = 1
      if (name ~ /（(Scenario Outline，)?反例）$/ || name ~ /（Scenario Outline，正例＋反例）$/) neg = 1
      if (name ~ /（Scenario Outline，(正例|反例|正例＋反例)）$/) { outline = name; examples = 0 }
      next
    }
    outline != "" && /^[ \t]*Examples:/ { examples = 1 }
    END { flushfence(); flushoutline(); flushreq() }
  ' "${specs[@]}")"
  [ -n "$out" ] || return 0
  printf '%s\n' "$out"
  grep -q '禁用模糊詞：' "$main/../../schemas/opsx/schema.yaml" 2>/dev/null \
    || printf '%s\n' "spec 規則是舊版：先跑 opsx init 拿插件版 specs instruction，再照它改 spec"
}

# workplan 所屬 PR 的 mr 有值又不是 none 時印一行。已 merged 的 PR 與 report.md 已有 MR 網址的卡不報：它們走 MR，用不到 mr（同 st_no_mr_why）
check_mr() { # <top> <slug>
  local mr; mr="$(wp_pr_field "$1" "$2" mr)"
  [ -z "$mr" ] || [ "$mr" = none ] || st_workplan_merged "$1" "$2" || st_mr_in_report "$1/openspec/changes/$2" \
    || printf 'workplan.yaml: mr: %s 不認得，只認 none\n' "$mr"
}

# mr: none 卡（只改規格、沒有紅轉綠）tasks.md 全勾後，delta 規格每個子句都要在 tasks.md 有一行出處，每個新需求要有一行衝突比對。
# 子句是需求內文（到第一個 Scenario 為止）的每個非空行與每個 GIVEN、WHEN、THEN、AND 步驟，比對的是去掉 `- **AND** ` 這類前綴後的原文：
#   - 子句：<原文> → 程式 <路徑>:<行> · 斷言 <路徑>:<行>　或　- 子句：<原文> → 已知缺口 → 卡 <卡名>
#   - 衝突比對：<需求名>：<同 capability 主規格其他每條需求名，用「、」隔開>
# 這兩種行寫在主殼或子殼的 tasks.md 都算。路徑相對程式所在的根（卡的 worktree），檔不存在、行號不在檔內、在 repo 外都算缺。
# 斷言分不分得出子句指令判斷不了，留給 apply 的規則與 review。Stop hook 也叫這支：只用 bash 與 awk。
check_clauses() { # <top> <slug> [<程式所在的根，預設卡的 worktree，找不到用 top>]：一個缺項一行
  local top="$1" d="$1/openspec/changes/$2" root="${3:-}" f specs=() mains=() tasks=() cap
  [ "$(wp_pr_field "$top" "$2" mr)" = none ] && [ -f "$d/tasks.md" ] || return 0
  # shortcut: 日期門檻，2026-12-30 之前建的 mr: none 卡寫的時候還沒有這條規則；那些卡都歸檔後拿掉
  created_after "$d" 2026-12-29 || return 0
  tasks=("$d/tasks.md")
  for f in "$d"/subs/*/tasks.md; do [ ! -f "$f" ] || tasks+=("$f"); done
  ! grep -qE '^[[:space:]]*- \[ \]' "${tasks[@]}" || return 0
  for f in "$d"/specs/*/spec.md; do
    [ -f "$f" ] || continue
    specs+=("$f"); cap="$(basename "$(dirname "$f")")"
    [ ! -f "$top/openspec/specs/$cap/spec.md" ] || mains+=("$top/openspec/specs/$cap/spec.md")
  done
  [ ${#specs[@]} -gt 0 ] || return 0
  [ -n "$root" ] || root="$(st_card_worktree "$top" "$2" 2>/dev/null)" || root="$top"
  awk -v delta="$d/specs/" -v root="${root%/}/" '
    function trim(s) { gsub(/^[ \t]+|[ \t\r]+$/, "", s); return s }
    # 不用 ==：macOS awk 的 == 走 locale 排序，不同的中文字串可能判成相等
    function same(a, b) { return length(a) == length(b) && index(a, b) == 1 }
    function capof(p) { sub(/\/spec\.md$/, "", p); sub(/.*\//, "", p); return p }
    # 檔的行數；讀不到回 -1。同一個檔只讀一次
    function nlines(p,   n, r, l) {
      if (p in cnt) return cnt[p]
      n = 0; while ((r = (getline l < p)) > 0) n++
      close(p); cnt[p] = (r < 0) ? -1 : n
      return cnt[p]
    }
    # 標籤（程式或斷言）後面那段非空白字，去掉反引號與結尾標點後要是 <路徑>:<行>[,<行>…]；有一段是就回 1，並驗它在 repo 裡、行號在檔內。
    # 有沒有寫與引用在不在用同一個取法，反引號或中文路徑才不會一邊認、一邊漏。repo 外的路徑不讀：/dev/zero 會讓 getline 讀不完
    function cite(tail, label, t,   rest, i, j, tok, path, nums, k, nk, n, ok) {
      rest = tail; ok = 0
      while ((i = index(rest, label " ")) > 0) {
        rest = substr(rest, i + length(label) + 1)
        tok = rest; sub(/[ \t].*/, "", tok); gsub(/`/, "", tok); sub(/[^0-9]+$/, "", tok)
        if (tok !~ /.:[0-9]+([,-][0-9]+)*$/) continue
        ok = 1
        path = tok; sub(/:[0-9,-]+$/, "", path); nums = substr(tok, length(path) + 2)
        if (path ~ /^\// || path ~ /(^|\/)\.\.(\/|$)/) { printf "tasks.md 子句引用不在 repo：%s（子句「%s」）\n", tok, t; continue }
        n = nlines(root path)
        nk = split(nums, k, /[,-]/)
        for (j = 1; j <= nk; j++) if (n < 0 || k[j] + 0 < 1 || k[j] + 0 > n) {
          printf "tasks.md 子句引用不存在：%s（子句「%s」）\n", tok, t; break
        }
      }
      return ok
    }
    function checkline(t, tail) {
      if (tail ~ /^已知缺口 → 卡 [^ \t]/) return
      if (tail ~ /^已知缺口/) { printf "tasks.md 子句已知缺口沒寫卡名：%s「%s」要寫成「已知缺口 → 卡 <卡名>」\n", loc[t], t; return }
      if (!cite(tail, "程式", t)) printf "tasks.md 子句缺程式：%s「%s」\n", loc[t], t
      if (!cite(tail, "斷言", t)) printf "tasks.md 子句缺斷言：%s「%s」\n", loc[t], t
    }
    function clause(t, ln) {
      if (length(t) == 0) return
      if (!(t in occ)) { order[++no] = t; loc[t] = rel ":" ln }
      occ[t]++
    }
    FILENAME ~ /\/tasks\.md$/ {
      if ($0 ~ /^[ \t]*- 子句：/) { s = $0; sub(/^[ \t]*- 子句：/, "", s); cl[++ncl] = trim(s) }
      else if ($0 ~ /^[ \t]*- 衝突比對：/) { s = $0; sub(/^[ \t]*- 衝突比對：/, "", s); cmp[++ncmp] = trim(s) }
      next
    }
    FNR == 1 { cap = capof(FILENAME); isdelta = (index(FILENAME, delta) == 1); rel = substr(FILENAME, length(delta) - 5); fence = 0; sec = ""; req = ""; rule = 0 }
    /^```/ { fence = !fence; next }
    fence { next }
    !isdelta { if ($0 ~ /^### Requirement:/) { s = $0; sub(/^### Requirement:/, "", s); mname[cap, ++nm[cap]] = trim(s) } next }
    /^## / { sec = $0; sub(/^## +/, "", sec); sub(/ .*/, "", sec); req = ""; rule = 0; next }
    # 同一份 delta 刪掉或改名前的需求，不用再列進衝突比對
    sec ~ /^REMOVED$/ && /^### Requirement:/ { s = $0; sub(/^### Requirement:/, "", s); excl[cap, trim(s)] = 1; next }
    sec ~ /^RENAMED$/ && /FROM:/ && /Requirement:/ { s = $0; sub(/.*Requirement:/, "", s); gsub(/`/, "", s); excl[cap, trim(s)] = 1; next }
    sec !~ /^(ADDED|MODIFIED)$/ { next }
    /^### Requirement:/ { req = $0; sub(/^### Requirement:/, "", req); req = trim(req); rcap[++nr] = cap; rname[nr] = req; rrel[nr] = rel; rule = 1; next }
    /^#/ { rule = 0; next }
    req != "" && rule && trim($0) != "" { clause(trim($0), FNR); next }
    req != "" && /^[ \t]*- \*\*(GIVEN|WHEN|THEN|AND)\*\*/ { s = $0; sub(/^[ \t]*- \*\*[A-Z]+\*\*/, "", s); clause(trim(s), FNR) }
    END {
      # 同一段文字出現幾次就要幾行，每行各自驗
      for (o = 1; o <= no; o++) {
        t = order[o]; head = t " → "; got = 0
        for (i = 1; i <= ncl; i++) if (index(cl[i], head) == 1) { got++; checkline(t, substr(cl[i], length(head) + 1)) }
        if (got < occ[t]) printf "tasks.md 子句缺出處：%s 沒有「子句：%s → …」（出現 %d 次，有 %d 行）\n", loc[t], t, occ[t], got
      }
      for (i = 1; i <= nr; i++) {
        c = rcap[i]; if (!(c in nm)) continue
        head = "衝突比對：" rname[i] "："; line = ""
        for (j = 1; j <= ncmp; j++) if (index("衝突比對：" cmp[j], head) == 1) { line = substr("衝突比對：" cmp[j], length(head) + 1); break }
        if (j > ncmp) { printf "tasks.md 衝突比對缺行：%s 需求「%s」沒有「%s<主規格其他需求名，用「、」隔開>」\n", rrel[i], rname[i], head; continue }
        # 需求名本身可能帶「、」，所以不切開，找前後都是「、」的整個名稱
        gsub(/[ \t]*、[ \t]*/, "、", line); line = trim(line); sub(/。$/, "", line); line = "、" line "、"
        for (k = 1; k <= nm[c]; k++) {
          m = mname[c, k]
          if (same(m, rname[i]) || ((c, m) in excl)) continue
          if (!index(line, "、" m "、")) printf "tasks.md 衝突比對少一條：%s 需求「%s」少比對「%s」\n", rrel[i], rname[i], m
        }
      }
    }
  ' "${tasks[@]}" ${mains[@]+"${mains[@]}"} "${specs[@]}"
}

# apply skill「spec-only 卡」一節的原文，Stop hook 擋停時附上：規則只存在 SKILL.md 一處
spec_only_rule() {
  awk '/^```/{fence=!fence} !fence && /^## /{ if (on) exit; on = ($0 ~ /^## spec-only 卡/) } on' "$OPSX_ROOT/skills/apply/SKILL.md"
}

# 併進這張卡的項目（inbox.md 的 ## 併入 段）要讀得懂，也要有去處：tasks.md 提到它的 id，或已經 opsx split-out。
# 讀不讀得懂由 inboxmerge.py 判斷（merge-card、split-out、看板同一份），每張卡都查：等到併卡才報，寫壞的人已經走了。
# 去處只在有 tasks.md（propose 寫完了）或 outcome: declined（archive 正要捨棄）時查；沒有 tasks.md 時一個 id 都不算提到。
check_merged() { # <卡目錄>：一段讀不懂或一個沒去處的 id 印一行
  local d="$1" slug id bad; slug="$(basename "$1")"
  grep -qE '^##[[:space:]]*併入' "$d/inbox.md" 2>/dev/null || return 0
  # Stop hook 也叫這支，沒有 python 時只查去處
  if [ -n "${OPSX_PY:-}" ]; then
    bad="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" bad "$d" 2>&1)" || bad="讀不了併入段：$bad"
    [ -z "$bad" ] || printf '%s\n' "$bad" | sed 's/^/inbox.md: /'
  fi
  [ -f "$d/tasks.md" ] || grep -q '^outcome: declined' "$d/.openspec.yaml" 2>/dev/null || return 0
  while IFS= read -r id; do
    [ -f "$d/tasks.md" ] && grep -qF -- "$id" "$d/tasks.md" && continue
    printf 'inbox.md: 併入 %s 沒有去處：寫成 tasks.md 的 task（帶這個 id），或 opsx split-out %s %s\n' "$id" "$slug" "$id"
  done < <(awk '/^##([^#]|$)/ { inside = ($0 ~ /^##[ \t]*併入/); next } inside && /^- id: [^ ]+ *$/ { sub(/^- id: /, ""); sub(/ +$/, ""); print }' "$d/inbox.md")
}

# 每個 D（grill.md、design.md）、協調者答的 gate 與協調者在 pane 回答後記的 decisions.tsv 列要有「依據：」，緊接著寫原則目錄裡的檔名（不含副檔名），或「規格 <含 / 或 .md 的路徑>」「規格「<段名>」」。
# 「規格沒寫」「規格 第三段」不是可定位的出處，不算。協調者照建議代答（舊開頭「協調者代決，照建議：」）的 gate 也列出來：那是沒判斷過的答案。其他答案是使用者自己的，不查。
# 只查 created 在 BASIS_SINCE 當天或之後的卡、answered_at 在那之後的 gate。Stop hook 不呼叫：缺依據不該擋人停。
# shortcut: [已評估] 日期門檻（2026-12-08 是使用者定下 gate 要判斷並寫依據的日子），之前建的卡不追溯；進行中的舊卡都歸檔後拿掉
BASIS_SINCE=2026-12-08
check_basis() { # <卡目錄>：一個缺項一行「<檔> <D 或 gate id>: <缺什麼>」
  [ -f "$1/.openspec.yaml" ] || return 0
  local created; created="$(sed -n 's/^created:[[:space:]]*//p' "$1/.openspec.yaml" | head -1)"
  [ -n "$created" ] && ! [[ "$created" < "$BASIS_SINCE" ]] || return 0
  local f names="" files=()
  for f in "$OPSX_ROOT"/references/principles/*.md; do
    f="$(basename "$f" .md)"; [ "$f" = INDEX ] || names="$names|$f"
  done
  # decisions.tsv 排在 gates.md 前面：awk 要先記下誰欄是協調者的 gate
  for f in "$1"/decisions.tsv "$1"/subs/*/decisions.tsv "$1/grill.md" "$1"/design.md "$1"/gates.md "$1"/subs/*/gates.md; do
    [ -f "$f" ] && files+=("$f")
  done
  [ ${#files[@]} -gt 0 ] || return 0
  local hasdec=0
  ! grep -qE '^## (Decisions|決定)[[:space:]]*$' "$1/design.md" 2>/dev/null || hasdec=1
  awk -v names="${names#|}" -v since="$BASIS_SINCE" -v base="$1/" -v hasdec="$hasdec" '
    BEGIN { n = split(names, nm, "|") }
    # 看第一個「依據：」；原則檔名外面的反引號、粗體星號不算字。規格要接含 / 或 .md 的路徑，或「」括起的段名
    function named(s,   i) {
      if (!match(s, /依據[：:]/)) return 0
      s = substr(s, RSTART + RLENGTH)
      sub(/^[ \t`*]+/, "", s)
      if (s ~ /^規格[ \t]*「[^」]+」/ || s ~ /^規格[ \t]+[^ \t「]*(\/|\.md)/) return 1
      for (i = 1; i <= n; i++) if (index(s, nm[i]) == 1) return 1
      return 0
    }
    # 只認「- D<數字>」與「### D<數字>」兩種寫法；整個檔兩種都沒有時讀不出 D，印提示，不猜其他寫法（design D32）
    function flushf() {
      if (dfile != "" && !seen) printf "%s: 找不到「- D<數字>」或「### D<數字>」寫法的決定，依據沒查\n", dfile
      dfile = ""; seen = 0
    }
    function flushd() {
      if (d == "") return
      if (!basis) printf "%s %s: 缺依據\n", file, d
      else if (!ok) printf "%s %s: 依據沒點名原則檔或規格\n", file, d
      d = ""
    }
    function flushg() {
      if (g != "" && ans != "") {
        if (index(ans, "協調者代決，照建議：") == 1) {
          # 讀不出回答時間就分不出是不是起算日前答的，照樣列出
          if (at !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ || substr(at, 1, 10) >= since) printf "%s %s: 照建議代答，沒有判斷\n", file, g
        } else if (index(ans, "協調者判斷：") == 1 || ((dir, g) in bycoord)) {
          if (ans !~ /依據[：:]/) printf "%s %s: 缺依據\n", file, g
          else if (!named(ans)) printf "%s %s: 依據沒點名原則檔或規格\n", file, g
        }
      }
      g = ""; ans = ""; at = ""
    }
    # 協調者答的 gate 有兩種送法：opsx answer --by coordinator（decisions.tsv 誰欄是協調者、末欄是 gate id），
    # 或在 pane 打字送出（誰欄記成你，答案以「協調者判斷：」開頭）。兩種都認
    FNR == 1 { flushd(); flushg(); flushf(); file = substr(FILENAME, length(base) + 1); dir = file; sub(/[^\/]*$/, "", dir)
               tsv = (file ~ /decisions\.tsv$/); gates = (file ~ /gates\.md$/); if (!tsv && !gates) dfile = file
               design = (file == "design.md"); indec = !design || !hasdec }
    # 比對用正規式不用 ==：macOS awk 的 == 走 locale 排序，不同的中文字串可能判成相等（「你」== 「協調者」）
    tsv { nf = split($0, col, "\t"); if (col[2] ~ /^協調者$/) bycoord[dir, col[nf]] = 1
          # 協調者在 pane 回 AskUserQuestion 後 opsx log 記的列（lead 職責 2）：沒有 gate，以列號指名
          if (col[2] ~ /^coordinator$/ && index(col[4], " → 協調者判斷：")) {
            if (col[4] !~ /依據[：:]/) printf "%s 第 %d 列: 缺依據\n", file, FNR
            else if (!named(col[4])) printf "%s 第 %d 列: 依據沒點名原則檔或規格\n", file, FNR
          }
          next }
    gates && /^## / { flushg(); g = substr($0, 4); sub(/[ \t\r]+$/, "", g); next }
    gates && /^answer:/ { ans = $0; sub(/^answer:[ \t]*/, "", ans); next }
    gates && /^answered_at:/ { at = $0; sub(/^answered_at:[ \t]*/, "", at); next }
    gates { next }
    # design.md 有 ## Decisions（中文寫 ## 決定）段時只有那段是決定，Context、Risks 裡提到 D 的散文行不算；
    # 沒有這兩種標題時整份找 D，寫在別的標題底下的決定照樣查依據
    design && hasdec && /^## / { flushd(); indec = ($0 ~ /^## (Decisions|決定)[ \t\r]*$/); next }
    indec && /^(- |### )D[0-9]+/ { flushd(); seen = 1; match($0, /D[0-9]+/); d = substr($0, RSTART, RLENGTH); basis = 0; ok = 0; next }
    /^#+ / { flushd(); next }
    # 「- D」的依據行縮排在它底下；「### D」標題底下的依據行從行首寫
    d != "" && /^[ \t]*- 依據[：:]/ { basis = 1; if (named($0)) ok = 1 }
    END { flushd(); flushg(); flushf() }
  ' "${files[@]}"
}

# 這一天之後（不含當天）開的卡才查 task 上限與 ## 會改的檔案
SIZE_SINCE=2026-12-16
# 逐行讀，不 fork：Stop hook 每次停都會叫到
created_after() { # <卡目錄> <日期>：.openspec.yaml 的 created: 晚於 <日期>；沒有檔或沒有這一行算不是
  local line
  [ -f "$1/.openspec.yaml" ] || return 1
  while IFS= read -r line; do
    case "$line" in created:*) line="${line#created:}"; [[ "${line# }" > "$2" ]]; return ;; esac
  done < "$1/.openspec.yaml"
  return 1
}

# 一段最多 6 個 task，一張卡最多 5 段、共 30 個（specs/card-size-limits）。子 change 自己算一段，它的 task 算進 30 個，
# 主卡裡代表它的那一項（編號後第一個反引號名是子 change）不另外算；`## R<N>.` 是 review 或 pr 退回的，不算。
# 不看卡的日期：opsx check 先看 created，merge-card 拿併完的 tasks.md 來問時一律查。
check_size() { # <卡目錄> [<tasks.md>，預設卡自己的]：超過的一條一行
  local tasks="${2:-$1/tasks.md}" f files=()
  [ -f "$tasks" ] || return 0
  for f in "$1"/subs/*/tasks.md; do [ ! -f "$f" ] || files+=("$f"); done
  awk '
    function subname(f) { sub(/\/tasks\.md$/, "", f); sub(/.*\//, "", f); return f }
    BEGIN { for (i = 2; i < ARGC; i++) sub_of[subname(ARGV[i])] = 1 }
    FNR == 1 { back = 0; head = ""; open = 0; name = (FILENAME == ARGV[1]) ? "" : subname(FILENAME) }
    /^## / { back = ($0 ~ /^## R[0-9]+\./); head = $0; sub(/^## */, "", head); open = 0; next }
    back || !/^[ \t]*- \[[ xX]\] / { next }
    name != "" { inside[name]++; total++; next }
    {
      if (!open) { open = 1; secs++; label[secs] = (head ~ /^[0-9]+\./) ? head + 0 : secs }
      t = $0; sub(/^[ \t]*- \[[ xX]\] +/, "", t); sub(/^[0-9.]+ +/, "", t)
      if (split(t, part, "`") > 2 && part[1] == "" && (part[2] in sub_of)) next
      n[secs]++; total++
    }
    END {
      for (i = 1; i <= secs; i++) if (n[i] > 6) printf "tasks.md: 第 %d 段超過 6 個，切成子 change（有 %d 個）\n", label[i], n[i]
      for (s in inside) if (inside[s] > 6) printf "tasks.md: 子 change 超過 6 個（subs/%s 有 %d 個）\n", s, inside[s]
      if (secs > 5) printf "tasks.md: 超過 5 段，把多的段移到新卡（有 %d 段）\n", secs
      if (total > 30) printf "tasks.md: 超過 30 個 task，把多的段移到新卡（共 %d 個）\n", total
    }
  ' "$tasks" ${files[@]+"${files[@]}"}
}

# 步驟名與順序要跟 skills/explore/SKILL.md 的 Steps 表、schemas/opsx/templates/explore.md 一致
# 新卡（created: 晚於 2026-11-10）才查；舊卡與沒有 created: 的卡不印。stage、Stop hook、opsx check 都走這裡。
# shortcut: [已評估] 日期門檻，進行中的舊卡都歸檔後拿掉（~/code 底下的 repo 還有數十張 2026-11-10 之前的進行中卡，現在拿掉會讓它們全部被擋）
check_explore() { # <卡目錄>：explore.md 不存在什麼都不印；存在就逐步檢查 ## 步驟，缺行、留白、skip 沒原因各印一行；SIZE_SINCE 之後的卡再查 ## 會改的檔案
  [ -f "$1/explore.md" ] && created_after "$1" 2026-11-10 || return 0
  ! created_after "$1" "$SIZE_SINCE" || awk '
    /^## / { on = ($0 ~ /^## 會改的檔案[ \t\r]*$/); next }
    on && !/^[ \t]*<!--/ { gsub(/[-* \t\r]/, ""); if ($0 != "") found = 1 }
    END { if (!found) print "explore.md: 缺 ## 會改的檔案（一行一個路徑，後面接要改的函式或段落）" }
  ' "$1/explore.md"
  awk '
    BEGIN { n = split("讀卡|how|影響範圍|why|prototype|查資料|對照 code|待決|unslop", names, "|") }
    # 用正規式不用 ==：macOS awk 的 == 走 locale 排序，「## 你」會被判成等於「## 步驟」
    /^## / { on = ($0 ~ /^## 步驟[ \t\r]*$/); next }
    on && /^- [0-9] / {
      num = substr($0, 3, 1); prefix = "- " num " " names[num]
      if (index($0, prefix) != 1) next
      rest = substr($0, length(prefix) + 1)
      if (!sub(/^：/, "", rest) && !sub(/^:/, "", rest)) next
      gsub(/^[ \t]+|[ \t]+$/, "", rest)
      seen[num] = (rest == "") ? "blank" : (rest ~ /^skip[：:][ \t]*$/ ? "noreason" : "ok")
    }
    END {
      for (i = 1; i <= n; i++) {
        if (seen[i] == "ok") continue
        why = (seen[i] == "blank") ? "該行沒有內容" : (seen[i] == "noreason") ? "skip 沒有原因" : "缺紀錄"
        printf "explore.md 步驟 %d %s: %s\n", i, names[i], why
      }
    }
  ' "$1/explore.md"
}

# 步驟 3 寫 skip，而 main...HEAD 動到的檔案被別的檔案引用時，印 Must-fix 候選。grep 檔名只是線索：漏 shell 變數與 config key，
# 也會對只被自己測試引用的檔誤報，成不成立由 review 判斷。只在 opsx check 跑，stage 與 hook 不跑。
check_blast() { # <top> <卡目錄>
  grep -qE '^- 3 影響範圍[：:][ 	]*skip[：:]' "$2/explore.md" 2>/dev/null || return 0
  local changed f hits base=main remote
  # 比主要 remote 的 main，跟 review、babysit 一樣：落後的本地 main 會把別人已合的檔算進來。這裡不 fetch（check 不打網路）；
  # repo 沒有任何 remote 時沒有別的 main 可比，用本地 main
  if [ -n "$(git -C "$1" remote)" ]; then
    remote="$(primary_remote "$1")"; base="$remote/main"
    git -C "$1" rev-parse -q --verify "refs/remotes/$base" >/dev/null || die "check: 找不到 ${base}，先 git fetch ${remote} main"
  fi
  changed="$(git -C "$1" diff --name-only "$base...HEAD")" || die "check: git diff $base...HEAD 失敗，無法對照影響範圍"
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$1/$f" ] || continue
    hits="$(git -C "$1" grep -lF -- "$(basename "$f")" -- . ":!$f" ":!openspec" | paste -sd, -)"
    [ -z "$hits" ] || printf 'explore.md 步驟 3 影響範圍: skip 但 %s 被 %s 引用（Must-fix 候選，由 review 判斷）\n' "$f" "$hits"
  done <<< "$changed"
}

check_subs() { # <主殼目錄> [--hook]：印缺項，一行一個；沒有 subs/ 或全齊什麼都不印
  local main="$1" hook="${2:-}" name; name="$(basename "$1")"
  local s rel f spec parent d
  for s in "$main"/subs/*/; do
    [ -d "$s" ] || continue
    s="${s%/}"; rel="subs/$(basename "$s")"
    for f in proposal.md design.md tasks.md; do
      [ -f "$s/$f" ] || printf '%s/%s: 缺檔\n' "$rel" "$f"
    done
    if ! ls "$s"/specs/*/spec.md >/dev/null 2>&1; then
      printf '%s/specs: 沒有 specs/<capability>/spec.md\n' "$rel"
    fi
    for spec in "$s"/specs/*/spec.md; do
      [ -f "$spec" ] || continue
      # REMOVED / RENAMED 段的 Requirement 只有 Reason、Migration 或 FROM／TO，沒有 Scenario，不查；```區塊是範例，整段不看（同 check_gherkin）
      awk -v p="$rel/${spec#"$s"/}" '
        function flush() { if (req != "" && !scen) printf "%s: Requirement「%s」沒有 #### Scenario:\n", p, req; req = "" }
        /^```/ { fence = !fence; fenceat = FNR; next }
        fence { next }
        /^## / { flush(); skip = ($0 ~ /^## (REMOVED|RENAMED) /); next }
        /^### Requirement:/ { flush(); if (skip) next; req = $0; sub(/^### Requirement: */, "", req); scen = 0; next }
        /^#### Scenario:/ { scen = 1 }
        END { flush(); if (fence) printf "%s: 第 %d 行的 ``` 沒有收尾，之後整段沒檢查\n", p, fenceat }
      ' "$spec"
    done
    if [ -f "$s/tasks.md" ]; then
      awk -v p="$rel/tasks.md" '
        function flush() {
          if (id == "") return
          if (!acc) printf "%s: task %s 缺 驗收：\n", p, id
          if (!tst) printf "%s: task %s 缺 測試：\n", p, id
        }
        /^[[:space:]]*- \[[ x]\] / { flush(); id = $0; sub(/^[[:space:]]*- \[[ x]\] */, "", id); sub(/ .*/, "", id); acc = 0; tst = 0; next }
        /^[[:space:]]*- 驗收：/ { acc = 1 }
        /^[[:space:]]*- 測試：/ { tst = 1 }
        END { flush() }
      ' "$s/tasks.md"
    fi
    if [ -f "$s/design.md" ]; then
      # LC_ALL=C：UTF-8 下中文字算 word 字元，「主殼D12」的 D12 會被 -w 漏掉
      for d in $(LC_ALL=C grep -owE 'D[0-9]+' "$s/design.md" | sort -u); do
        if [ ! -f "$main/design.md" ]; then printf '%s/design.md: 引用 %s，但主殼沒有 design.md\n' "$rel" "$d"
        elif ! LC_ALL=C grep -qwF "$d" "$main/design.md"; then printf '%s/design.md: 引用 %s，主殼 design.md 沒有\n' "$rel" "$d"; fi
      done
    fi
    parent=""; [ -f "$s/.openspec.yaml" ] && parent="$(sed -n 's/^parent: *//p' "$s/.openspec.yaml" | head -1)"
    [ "$parent" = "$name" ] || printf '%s/.openspec.yaml: parent 是「%s」，應該是「%s」\n' "$rel" "$parent" "$name"
  done
  # openspec archive 只同步主殼 specs/，子殼 spec 沒抄進主殼就進不了主規格
  # Stop hook 拿缺項擋停：找不到 python、比對沒跑成都可能不是這張卡補得了的，只有 opsx check 印（design D10、D16）
  if [ -d "$main/subs" ] && [ -z "${OPSX_PY:-}" ]; then
    [ "$hook" = --hook ] || printf '沒比漏抄：找不到 python\n'
  elif [ -d "$main/subs" ]; then
    local bad rc=0
    bad="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/scenariocheck.py" --unsynced "${main%/openspec/changes/*}" "$name" 2>&1)" || rc=$?
    if [ "$rc" -eq 2 ]; then
      if [ "$hook" = --hook ]; then bad=""; else bad="子殼 spec 沒比對主殼：$bad"; fi
    fi
    [ -z "$bad" ] || printf '%s\n' "$bad"
  fi
}

# 事實欄位（references/priority.md）：source 是 agent:* 的卡一定要有 kind_of_work；incident 要有 impact 與 evidence。
# 其他來源（me、paste、gitlab…）不強制，沒寫當 planned。impact 與 evidence 兩種寫法都認：同一行，或 impact: 底下縮排。
check_facts() { # <卡目錄>：印本卡與它開出去的卡（source: agent:<本卡> 或 agent:<本卡>--<子>）缺的欄位，一行一個
  local d="$1" slug c; slug="$(basename "$1")"
  facts_of_inbox "$d/inbox.md" inbox.md ""
  for c in "$(dirname "$d")"/*/; do
    c="${c%/}"
    [ "$c" != "$d" ] && [ -f "$c/inbox.md" ] || continue
    facts_of_inbox "$c/inbox.md" "$(basename "$c")/inbox.md" "agent:$slug"
  done
}

facts_of_inbox() { # <inbox.md> <顯示名> <只看這個 source，空字串是任何 agent:*>
  [ -f "$1" ] || return 0
  awk -v label="$2" -v only="$3" '
    function val(line) { sub(/^[^:]*:[ \t]*/, "", line); gsub(/<!--.*-->/, "", line); sub(/[ \t\r]+$/, "", line); gsub(/^["\047]|["\047]$/, "", line); return line }
    NR == 1 && $0 ~ /^---[ \t\r]*$/ { fm = 1; next }
    fm && $0 ~ /^---[ \t\r]*$/ { exit }
    !fm { next }
    /^source:/ { source = val($0); nested = 0; next }
    /^kind_of_work:/ { kind = val($0); nested = 0; next }
    /^impact:/ { v = val($0); nested = (v == ""); if (v != "") impact = 1; next }
    /^evidence:/ { if (val($0) != "") evidence = 1; nested = 0; next }
    nested && /^[ \t]+[A-Za-z_]+:/ {
      k = $0; sub(/^[ \t]+/, "", k); sub(/:.*/, "", k)
      if (k == "evidence") { if (val($0) != "") evidence = 1 } else if (val($0) == "true") impact = 1
      next
    }
    /^[^ \t]/ { nested = 0 }
    END {
      if (source !~ /^agent:/ || (only != "" && source != only && index(source, only "--") != 1)) exit   # 子殼 subagent 開的卡是 agent:<主>--<子>
      if (kind == "") { printf "%s: kind_of_work 沒填（要 incident 或 planned）\n", label; exit }
      if (kind != "incident" && kind != "planned") { printf "%s: kind_of_work 要是 incident 或 planned，拿到「%s」\n", label, kind; exit }
      if (kind == "incident" && !impact) printf "%s: incident 缺 impact\n", label
      if (kind == "incident" && !evidence) printf "%s: incident 缺 evidence\n", label
    }
  ' "$1"
}
