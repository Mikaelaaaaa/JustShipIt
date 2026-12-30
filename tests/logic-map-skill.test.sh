#!/usr/bin/env bash
# skills/logic-map 的結構：禁讀清單、新格式範本（PR Overview、Review Findings、Business Model、每功能 # Fnn｜）、
# 七欄條件表、名詞寫在列上、Review Findings 的決定欄與最後回報、technical-writing 指向既有 skill。
# 只證明規則寫在對的段落；agent 守不守由 eval 驗。對應 openspec/changes/logic-map-findings-format/subs/map-new-format/specs/logic-map。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
DIR="$OPSX_ROOT/skills/logic-map"
SK="$DIR/SKILL.md"
EX="$DIR/references/examples.md"
assert_file "$SK"; assert_file "$EX"; assert_file "$DIR/references/feel.md"; assert_file "$DIR/evals/evals.json"

assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
assert_not_fixed() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $(basename "$2")"; }

section() { awk -v h="## $1" 'index($0,h)==1{on=1;print;next} /^## /{on=0} on' "$SK"; }
INPUTS="$FX/inputs"; STEPS="$FX/steps"; TPL="$FX/template"
section "Inputs" > "$INPUTS"; section "Steps" > "$STEPS"
# 範本段裡有 markdown 的 `## PR Overview`，不能在下一個 `## ` 切斷：一路取到檔尾
awk 'index($0,"## Output template")==1{on=1} on' "$SK" > "$TPL"
for f in "$INPUTS" "$STEPS" "$TPL"; do [ -s "$f" ] || fail "section missing: $f"; done

# --- 輸入只有三樣，少一樣就停並說哪一樣 ---
assert_fixed 'If any of the three is missing, stop and say which one' "$INPUTS"

# --- 範圍兩種寫法都收（map-diff-range「logic-map 接受兩種範圍」）：..HEAD 是 opsx map-range 合成基準時給的 ---
assert_fixed 'a diff range, either `<base>...<head>` or `<base>..<head>`' "$INPUTS"
assert_fixed 'Use the range exactly as given in every git command' "$INPUTS"
assert_fixed 'git diff --name-only <range>' "$STEPS"
# 範本的範圍行照輸入原樣寫：寫死三點會把合成基準的兩點範圍抄錯
assert_fixed '範圍：`<range，照輸入原樣>`' "$DIR/SKILL.md"
assert_not_fixed '範圍：`<base>...<head>`' "$DIR/SKILL.md"

# --- 禁讀清單四項與理由（只讀程式碼）---
for k in '`openspec/`' '`report.md`' 'PR descriptions' 'commit messages'; do assert_fixed "$k" "$INPUTS"; done
assert_fixed 'Reading intent first makes you describe the intent' "$INPUTS"

# --- 選填的 design: 行：缺了不停，只在分類步讀；走不走得到要讀的 schema／型別定義可讀 ---
assert_fixed 'An optional fourth line, `design: <path>`' "$INPUTS"
assert_fixed 'A missing `design:` line is not a reason to stop' "$INPUTS"
assert_fixed 'read them only in step 6' "$INPUTS"

# --- 選填的 spec: 行（logic-map-spec-sort）：缺了不停，跟 design.md 一樣只在第 6 步讀 ---
assert_fixed 'An optional `spec: <path>, <path>` line' "$INPUTS"
assert_fixed 'A missing `spec:` line is not a reason to stop' "$INPUTS"
assert_fixed 'the paths the `spec:` line names' "$INPUTS"
assert_fixed 'schema or type definitions' "$INPUTS"

# --- ⚠ 對照 design 分類：分類規則不變（六種、兩條邊界、agent 自定與協調者代決怎麼認）---
WARN="$FX/warn"
awk 'index($0,"### ⚠ marks")==1{on=1} /^## /{on=0} on' "$SK" > "$WARN"
[ -s "$WARN" ] || fail "section missing: ⚠ marks"
for k in '`照 design Dn`' '`照 design Dn（agent 自定）`' '`bug：違反 design Dn`' '`沒經過決定`' '`程式整理`' \
  'A ⚠ that matches a D only in part is `沒經過決定`' \
  'Dn is not a user'"'"'s Dn' \
  '`協調者代決：design Dn`' 'its 理由 line says the coordinator decided it' '協調者代決, 協調者代答, 協調者 … 代決 or 協調者 … 代答' \
  'or the 理由 line starts with 協調者判斷： or 協調者 <日期> 判斷' \
  'A 理由 that has 協調者 and 判斷 anywhere else, such as 協調者判斷不了，使用者選 A, is not the coordinator'; do
  assert_fixed "$k" "$WARN"
done
# 理由中間出現「協調者」「判斷」不算協調者判斷（design D17）
assert_not_fixed '協調者 … 判斷' "$WARN"
assert_fixed '照 design D：' "$TPL"

# --- ⚠ 先對規格再對 design（logic-map-spec-sort D2、D4、D5、D7）---
for k in '#### Sorting ⚠ marks against the spec' \
  '`照規格 <source>`: the code does what the entry says, and no user'"'"'s Dn says otherwise.' \
  'When a user'"'"'s Dn does say otherwise, the mark is `bug：違反 design Dn`' \
  '`bug：違反規格 <source>`: the code does the opposite of what the entry says, and no user'"'"'s Dn decides the same behavior' \
  '`照 design Dn，改規格 <source>`' \
  'Any other Dn never overrides the spec' \
  'whose 理由 line says the user answered or chose it, such as 「使用者 12-08 回邏輯表 ⚠ 選 1A」 or 「使用者定匯出上限 5000」, or cites grill.md or explore.md' \
  'A 使用者 that means the product'"'"'s end user, as in 「使用者常一次匯出很多筆」, does not count.' \
  'even when it goes on to say 依據使用者…, is never a user'"'"'s Dn' \
  '(協調者代決, 協調者判斷 or 協調者代答, or 協調者 … 代決 or 協調者 … 代答; 代答 means the same as 代決)' \
  'An entry that covers it only in part is `沒經過決定`' \
  'do not read it whole' \
  '`spec-F4.r149 AC4-21`' '`spec-appendix 決策 165`' \
  'Write the same source the same way every time' \
  '「要改：違反規格 <source>」 for a `bug：違反規格 <source>` mark' \
  'one line after that feature'"'"'s condition table, `照規格：D2 照 spec-F4.r149 AC4-21' \
  '`改規格：spec-F4.r149 AC4-21（D4 照 design D9）`' \
  'with a `spec:` line, the marks the spec settles'; do
  assert_fixed "$k" "$WARN"
done
# 跑不到的分支看有沒有跑得到的路徑做到 Dn 或規格條目：沒有就算違反（不論分支照做或做錯），有才算程式整理，看不出來算沒經過決定；使用者的 Dn 改過的條目改看那個 Dn（logic-map-rebuild-converge D1、D2、D4，review R1.1、R1.2）
SPEC_SORT="$FX/spec-sort"; DESIGN_SORT="$FX/design-sort"
awk 'index($0,"#### Sorting ⚠ marks against the spec")==1{on=1} index($0,"#### Sorting ⚠ marks against design.md")==1{on=0} on' "$SK" > "$SPEC_SORT"
awk 'index($0,"#### Sorting ⚠ marks against design.md")==1{on=1} /^## /{on=0} on' "$SK" > "$DESIGN_SORT"
[ -s "$SPEC_SORT" ] && [ -s "$DESIGN_SORT" ] || fail "section missing: Sorting ⚠ marks"
# 使用者的 Dn 改過條目時，同一條三分判斷改看那個 Dn：有跑得到的路徑照做也算程式整理、看不出來也算沒經過決定（邏輯表 R01、R02）
assert_fixed 'An unreachable branch is sorted by whether a path that can run in the diff does what the rule asks for.' "$SPEC_SORT"
assert_fixed 'The rule is the entry, or, when a user'"'"'s Dn decides the same behavior, that Dn, as the bullets above say.' "$SPEC_SORT"
assert_fixed 'When no path that can run does what the rule asks for, the mark is `bug：違反規格 <source>`, or `bug：違反 design Dn` when the rule is a user'"'"'s Dn, whether the unreachable branch does what the rule asks for or the opposite: the rule is not done.' "$SPEC_SORT"
assert_fixed 'When a path that can run does what the rule asks for, the unreachable branch is `程式整理`, because it never runs.' "$SPEC_SORT"
assert_fixed 'When you cannot tell whether a path that can run does what the rule asks for, the mark is `沒經過決定`, so the user sees it.' "$SPEC_SORT"
# 跑得到的路徑照使用者的 Dn 做時不再寫「改規格」：那會把一條只該整理的分支放上表
assert_not_fixed 'when a path that can run does what that Dn says' "$SPEC_SORT"
assert_fixed 'An unreachable branch is sorted by whether a path that can run in the diff does what Dn asks for.' "$DESIGN_SORT"
assert_fixed 'When none does, the mark is `bug：違反 design Dn`, whether the unreachable branch does what Dn asks for or the opposite: Dn is not done.' "$DESIGN_SORT"
assert_fixed 'When one does, the unreachable branch is `程式整理`, because it never runs.' "$DESIGN_SORT"
assert_fixed 'When you cannot tell whether a path that can run does what Dn asks for, the mark is `沒經過決定`, so the user sees it.' "$DESIGN_SORT"
assert_fixed '`程式整理`: the branch cannot be reached, for example the type is wider than the schema allows, and a path that can run does what every design Dn and spec entry it touches asks for.' "$DESIGN_SORT"
# 換個說法加回「跑不到就算程式整理」會多出 unreachable：兩段各只准 3 處
[ "$(grep -o -i 'nreachable' "$SPEC_SORT" | wc -l | tr -d ' ')" -eq 3 ] || fail "規格段的 unreachable 不是 3 處：$(grep -n -i 'nreachable' "$SPEC_SORT")"
[ "$(grep -o -i 'nreachable' "$DESIGN_SORT" | wc -l | tr -d ' ')" -eq 3 ] || fail "design 段的 unreachable 不是 3 處：$(grep -n -i 'nreachable' "$DESIGN_SORT")"
# 舊的「唯一的實作」說法不在：它看分支是不是實作，漏掉跑不到又做錯、Dn 也沒別條實作的情況
assert_not_fixed 'is the only implementation of' "$SK"
assert_not_fixed 'is implemented only by it' "$SK"
# 跑得到的分支不套這條（反例）：兩段都寫明
for f in "$SPEC_SORT" "$DESIGN_SORT"; do
  assert_fixed 'A branch that can run is sorted by the rules above, never by this one.' "$f"
done
# 舊句「跑不到就算程式整理，即使跟規格或 D 相反」不在
assert_not_fixed 'An unreachable branch is `程式整理` even when it contradicts the spec' "$SK"
assert_not_fixed 'An unreachable branch is `程式整理` even when it contradicts a D' "$SK"
# 舊句叫違反規格寫成違反 design，跟 D7 衝突；部分涵蓋不再改對 design.md（D2）
assert_not_fixed 'do not invent a separate label for it' "$SK"
assert_not_fixed 'or an entry covers it only in part: sort it against design.md' "$SK"
assert_fixed 'A code that does the opposite of a spec entry is `bug：違反規格 <source>`, not `bug：違反 design Dn`' "$WARN"
# design 段用同一個「使用者的 Dn」定義；協調者判斷算代決（D10）；自動採用的 D 不是使用者的（D4）
assert_fixed '`照 design Dn`: the code does what Dn says, and Dn is a user'"'"'s Dn (see Sorting ⚠ marks against the spec).' "$WARN"
assert_fixed '(代答 means the same as 代決), or the 理由 line starts with 協調者判斷： or 協調者 <日期> 判斷, even when it goes on to say 依據使用者' "$WARN"
assert_fixed 'Nor is a Dn with a `自動採用：` line under it, whatever its 理由 line says' "$WARN"
assert_fixed '`照 design Dn（agent 自定）`: the code does what Dn says, the coordinator did not decide Dn, autopilot did not pick it, and Dn is not a user'"'"'s Dn (see Sorting ⚠ marks against the spec), such as a Dn whose 理由 line names neither the user nor the coordinator, does not say 代答, and has no `自動採用：` line under it.' "$WARN"
# 理由只寫「代答」、沒寫協調者的 Dn 也標協調者代決（D34）
assert_fixed 'or its 理由 line says only 代答 with no 協調者 in front of it, since someone still answered for the user,' "$WARN"
# 引用的題找不到：照實標，不猜是 agent 或協調者（D35）
assert_fixed '- `照 design Dn（引用的題找不到）`: the code does what Dn says, its 理由 line neither says the coordinator decided it nor says 代答, no `自動採用：` line sits under Dn, and it cites a grill.md or explore.md item that cannot be found there, so nothing shows who decided it, even when the 理由 line says the user chose it. A Dn that the coordinator decided, whose 理由 line says 代答, or that has a `自動採用：` line under it gets `協調者代決：design Dn` even when the item it cites cannot be found.' "$WARN"
# 自動採用與代答是明寫的事實，先於「引用的題找不到」（D41）
assert_not_fixed 'A 理由 line that says the coordinator decided it gets `協調者代決：design Dn` even when' "$WARN"
# 條目沒寫日期時寫「日期不明」，不拿 rev 或匯出時間比（D42）
assert_fixed 'which one is dated later, or 日期不明 when an entry carries no date of its own (a file'"'"'s rev and export time are not an entry'"'"'s date), and that neither revises the other.' "$WARN"
# 理由寫使用者選的但引用的題找不到，也標引用的題找不到（D40）
assert_not_fixed 'its 理由 line names nobody who decided it, and it cites' "$WARN"
assert_not_fixed 'and its 理由 line cites a grill.md or explore.md item that cannot be found there, so nothing shows who decided it.' "$WARN"
# 讀檔限制要准分類規則打開 Dn 引的 grill/explore 那一題（D20）
assert_fixed 'The exceptions are the file the `design:` line names, the grill.md or explore.md item a design Dn'"'"'s 理由 line cites (to see who answered it), and the paths the `spec:` line names: read them only in step 6, after every condition table is final.' "$SK"
# Dn 底下直接有自動採用，跟被引的題底下有自動採用一樣，標協調者代決（D33）
assert_fixed 'or a `自動採用：` line sits under Dn itself or under the item it cites: autopilot picked it for the user, as the coordinator would.' "$WARN"
assert_not_fixed 'such as a Dn with a `自動採用：` line under it.' "$WARN"
assert_not_fixed 'names neither 使用者 nor grill.md' "$SK"
# 規格兩處相反：明文修訂的照修訂後那條，沒修訂的標沒經過決定（D25）
assert_fixed 'When two entries say opposite things, check whether one revises the other in writing, such as an appendix decision that says 修訂 F4-12: then the revising entry is the rule, and nothing is asked. Otherwise, when a user'"'"'s Dn decides the same behavior, the user has already chosen between them: the mark is `照 design Dn，改規格 <source>` when the code does what that Dn says, and `bug：違反 design Dn` when it does not. Only when no user'"'"'s Dn decides it is the mark `沒經過決定`, and its 問題 cell names both sources, which one is dated later' "$WARN"
# 規格兩處相反但使用者的 Dn 定過：照 Dn 分，不再列待決定（D29）
assert_not_fixed 'Otherwise the mark is `沒經過決定`, and its 問題 cell names both sources' "$WARN"
assert_not_fixed "and Dn's 理由 line names the user or cites grill.md or explore.md." "$WARN"
# 同一條規則有好幾個條目時，出處有固定先後（D7）
assert_fixed 'When several entries say the same rule, cite the feature file'"'"'s entry; cite spec-appendix only when no feature file speaks to it, spec-shared only when neither does, and spec-design-full only when none of those does.' "$WARN"
# 沒有 design.md 時，違反規格的列照樣要改（D14）
assert_fixed '「待決定（沒有 design.md）」 for a `沒經過決定` mark in a map with no design.md' "$SK"
assert_not_fixed '「待決定（沒有 design.md）」 for every row of a map with no design.md' "$SK"
# 規格段排在 design 段前面：先對規格
spec_at=$(grep -nF '#### Sorting ⚠ marks against the spec' "$SK" | cut -d: -f1)
design_at=$(grep -nF '#### Sorting ⚠ marks against design.md' "$SK" | cut -d: -f1)
[ -n "$spec_at" ] && [ -n "$design_at" ] && [ "$spec_at" -lt "$design_at" ] || fail "規格分類段要排在 design 分類段前面"
for k in '照規格：D<n> 照 <規格出處>' '改規格：<規格出處>（D<n> 照 design D<n>）' '要改：違反規格 <規格出處>'; do assert_fixed "$k" "$TPL"; done

# --- 規格讀不到就停，不改成只對 design.md（D6）---
grep -m1 '^6\. ' "$STEPS" > "$FX/step6"
for k in 'first check that every path on it exists and can be read' \
  'stop, write no `logic-map.md`, and make the first line of your reply `產表失敗：規格讀不到 <path>`' \
  'Do not sort against design.md alone instead.' \
  'sort every ⚠ mark against the spec' \
  'sort every ⚠ mark the spec does not settle against its decisions'; do
  assert_fixed "$k" "$FX/step6"
done
# 空目錄也算讀不到（D11）；只有 spec-*.md 算規格檔（D18）
assert_fixed 'When one cannot, or a file on it has a name that does not match `spec-*.md`, or a directory on it holds no file whose name matches `spec-*.md` (only those are spec exports), stop' "$FX/step6"
assert_not_fixed 'no file other than hidden ones' "$SK"
# 規格沒命中時列出搜過的詞（D19）
assert_fixed 'write the words you searched for on one line under that feature'"'"'s condition table, `規格沒命中：D3 搜過 匯出上限、5000`, so the user can tell a wording mismatch from a spec that says nothing' "$WARN"
assert_fixed '規格沒命中：D<n> 搜過 <詞>、<詞>' "$TPL"
assert_fixed 'the line 規格沒命中：' "$STEPS"
assert_fixed 'the 規格沒命中 line' "$SK"
# 程式、規格、使用者的 Dn 三方都不同：照使用者的 Dn 改（D26）
assert_fixed '`bug：違反 design Dn`: the code does the opposite of what the entry says, a user'"'"'s Dn decides the same behavior, and the code does not do what that Dn says either. The user'"'"'s Dn is the rule now, so the code is changed to follow it.' "$WARN"
# 只寫「代答」也不是使用者的 Dn（D10）；搜條目只搜 spec-*.md（D18）
assert_fixed 'A Dn whose 理由 line says 代答, with or without 協調者 in front of it, is not a user'"'"'s Dn either.' "$WARN"
assert_fixed 'grep the files on the `spec:` paths whose names match `spec-*.md`' "$WARN"
assert_not_fixed 'grep the `spec:` paths for' "$SK"
# 引到協調者代答那一題的 Dn 歸協調者代決行（D23）
assert_fixed 'or its 理由 line cites grill.md or explore.md and the item it cites was answered by the coordinator, or a `自動採用：` line sits under Dn itself or under the item it cites' "$WARN"
assert_not_fixed 'do not open grill.md' "$SK"
# 引 grill.md、explore.md 的 Dn 要看實際回答的人（D20）
assert_fixed 'When the 理由 line cites grill.md or explore.md, open the item it cites, next to design.md: when the answer recorded there was given by the coordinator (協調者代決, 協調者判斷 or 協調者代答) or has a `自動採用：` line under it, the Dn is not a user'"'"'s Dn.' "$WARN"
# 被引的那一題找不到時，不算使用者的 Dn（D31）
assert_fixed 'When the item it cites cannot be found there (a wrong item number, an item since deleted), the Dn is not a user'"'"'s Dn either: nothing shows who answered it.' "$WARN"
# 被引的題找得到但沒人回答（還在待決）時，也不算使用者的 Dn，照實標（D43）
assert_fixed 'When the item it cites is there but records no answer (it is still listed under 待決, or nothing under it answers it), the Dn is not a user'"'"'s Dn either: nobody has answered it yet.' "$WARN"
assert_fixed '- `照 design Dn（引用的題沒人回答）`: the code does what Dn says, its 理由 line neither says the coordinator decided it nor says 代答, no `自動採用：` line sits under Dn, and the grill.md or explore.md item it cites is there but records no answer, so nobody has decided it yet, even when the 理由 line says the user chose it.' "$WARN"
assert_fixed 'A Dn whose cited item cannot be found or records no answer gets the label below that says so, not this one.' "$WARN"
assert_fixed '- `照 design Dn`, `照 design Dn（agent 自定）`, `照 design Dn（引用的題找不到）` and `照 design Dn（引用的題沒人回答）`: one line after that feature'"'"'s condition table' "$WARN"
# 第 6 步的順序：先檢查路徑，再對規格，最後對 design.md
python3 - "$FX/step6" <<'PY' || fail "第 6 步順序要是 檢查路徑 → 對規格 → 對 design.md"
import sys
s = open(sys.argv[1], encoding="utf-8").read()
marks = ["first check that every path on it exists", "sort every ⚠ mark against the spec", "sort every ⚠ mark the spec does not settle against its decisions"]
at = [s.find(m) for m in marks]
assert -1 not in at and at == sorted(at), at
PY
# unslop 不准改的行包含照規格與改規格
assert_fixed 'the line 照規格：, the line 改規格：' "$STEPS"
# 標籤帶 design，不跟流程圖的 D 節點撞名
! grep -qE '(照|違反) D[0-9n]' "$SK" "$EX" || fail "分類標籤要寫 design Dn：$(grep -nE '(照|違反) D[0-9n]' "$SK" "$EX")"

# --- 範本是新格式：段落順序、整份一個 Business Model、流程圖先文字版再收合的 mermaid ---
grep -E '^(# PR Review｜|## PR Overview$|### Review Findings$|### Business Model$|# F01｜|## L3 Logic Review$|### 流程圖$|### 條件表$)' "$TPL" | sed -E 's/｜.*/｜/' > "$FX/tpl-heads"
assert_eq "$(cat "$FX/tpl-heads")" "# PR Review｜
## PR Overview
### Review Findings
### Business Model
# F01｜
## L3 Logic Review
### 流程圖
### 條件表" "範本的段落順序"
awk '/^### 流程圖$/{on=1;next} /^### 條件表$/{on=0} on' "$TPL" > "$FX/tpl-flow"
python3 -I - "$FX/tpl-flow" <<'PY' || fail "範本的 ### 流程圖 要先純文字區塊、再 <details> 包 mermaid：$(cat "$FX/tpl-flow")"
import sys

s = [l for l in open(sys.argv[1], encoding="utf-8").read().splitlines() if l.strip()]
i = s.index("<details>")
assert s[0] == "```" and "```" in s[1:i], s
assert s[i + 1] == "<summary>流程圖（mermaid，同一組 D 編號）</summary>", s
assert s[i + 2] == "```mermaid" and s[i + 3] == "flowchart LR", s
PY
assert_fixed 'collapsed by default' "$SK"
assert_not_fixed 'not Mermaid' "$SK"

# --- 沒有舊段名：範本與範例 ---
for k in '# 邏輯表：' '## 這支 PR 在做什麼（業務說明）' '### 業務上在做什麼' '### ⚠ 要看的地方' '## 名詞' '### 做了什麼'; do
  assert_not_fixed "$k" "$TPL"
  assert_not_fixed "$k" "$EX"
done
assert_not_fixed 'Shared Definitions' "$EX"

# --- 標題不用 PR 標題：範本與範例都沒有 `<PR 標題`，括號裡是分支名，Steps 寫明分支名怎麼取 ---
assert_not_fixed '<PR 標題' "$SK"
assert_not_fixed '<PR 標題' "$EX"
assert_fixed '# PR Review｜<MR 編號> <一句話>（<分支名>）' "$TPL"
assert_fixed 'rev-parse --abbrev-ref' "$STEPS"
grep '^# PR Review｜' "$EX" > "$FX/titles"
[ "$(grep -c . "$FX/titles")" -eq 3 ] || fail "examples.md 應有三個 PR Review 標題：$(cat "$FX/titles")"
! grep -qvE '^# PR Review｜[^（）]+（[a-z]+/[a-z0-9-]+/[a-z0-9-]+）$' "$FX/titles" || fail "範例標題括號裡不是 <type>/<slug>/<user> 分支名：$(cat "$FX/titles")"

# --- git 指令先切到 <repo> 再跑：`git -C <repo> …` 對不到 autopilot allow 的 git diff / git rev-parse 前綴 ---
assert_fixed 'cd <repo>' "$STEPS"
assert_fixed 'git diff --name-only' "$STEPS"
assert_not_fixed 'git -C <repo>' "$STEPS"

# --- 業務段：標題一句話、PR Overview 段落與 F 表、整份一個 Business Model ---
BIZ="$FX/business"
section "The business parts" > "$BIZ"
[ -s "$BIZ" ] || fail "section missing: The business parts"
for k in '`# PR Review｜<MR 編號> <一句話>（<分支名>）`' 'with no MR yet, leave it and the space after it out' '3 to 5 sentences' 'a concrete example' 'No function names, file paths, or FEEL' \
  'only from the code in the diff range' '使用者看不到差別' '`| ID | 功能 | 主要變更 |`' 'appears once in the whole document' '`| 業務維度 | 模型 |`' \
  'The business parts never contradict a condition-table row, a note under the table, or a Review Findings row.'; do
  assert_fixed "$k" "$BIZ"
done
# logic-map-mr-number-source：MR 編號只從 prompt 的 mr: 行取，不讀 report.md；沒有 mr: 行照沒開 MR 省略
assert_fixed 'An optional `mr: <short number>` line' "$INPUTS"
assert_fixed 'A missing `mr:` line is not a reason to stop' "$INPUTS"
for k in 'The MR 編號 is the `mr:` line of the prompt, written as it is: `!<iid>` on GitLab, `#<number>` on GitHub.' \
  'Without an `mr:` line, treat it as no MR yet: with no MR yet, leave it and the space after it out.'; do
  assert_fixed "$k" "$BIZ"
done
assert_not_fixed 'taken from the `## MR` URL' "$SK"
grep -F '## MR' "$BIZ" | grep -qF 'report.md' && fail "The business parts 不能寫從 report.md 的 ## MR 取編號"
for k in '| ID | 功能 | 主要變更 |' '| 業務維度 | 模型 |'; do assert_fixed "$k" "$TPL"; done
assert_eq "$(grep -c '^### Business Model$' "$TPL")" 1 "範本只有一個 ### Business Model"

# --- 名詞：沒有名詞段，判斷條件寫在第一次用到的列或條件表上一行；禁用的比喻與術語 ---
TERMS="$FX/terms"
section "Terms" > "$TERMS"
[ -s "$TERMS" ] || fail "section missing: Terms"
for k in 'There is no glossary section' 'in the Expression of the first row that uses it' \
  'on one line above that feature'"'"'s condition table, `<名詞>：<判斷條件>`' '讀取腿' '極機密閘' 'principal' '缺省 false'; do
  assert_fixed "$k" "$TERMS"
done
assert_fixed '<名詞>：<判斷條件>' "$TPL"
assert_eq "$(grep '^## ' "$SK" | grep -A1 -x '## The business parts' | tail -1)" '## Terms'
assert_eq "$(grep '^## ' "$SK" | grep -A1 -x '## Terms' | tail -1)" '## The parts of a feature'

# --- 條件表：七欄 markdown 表、HP 照 DMN、Rule 1.1、最後一列其他、原本就有、不寫被涵蓋的條件、括號不放排序 ---
HEADER7='| Node | HP | Rule | Input | Expression | Output | 位置 |'
HPLINE='HP：U 只會有一列成立；A 可能多列成立，結果相同；F 由上往下，第一列成立就照那列。「其他」是沒有任何一列成立時的結果。'
TABLE="$FX/table"
awk 'index($0,"### 2. Condition table")==1{on=1} index($0,"### ⚠ marks")==1{on=0} on' "$SK" > "$TABLE"
[ -s "$TABLE" ] || fail "section missing: Condition table"
for k in "$HEADER7" "$HPLINE" 'never an HTML `<table>` or `rowspan`' 'leave Node and HP blank' \
  '`U`' '`A`' '`F`' '`P`' '`C`' '`1.1`, `1.2`' 'writes `其他` there' \
  '「原本就有」' 'Never write 「這支 PR 沒改」' \
  '「宣告長度 > 0」 covers 「不是空」' 'Parentheses never carry an ordering remark such as 「排在 D5–D8 之前」'; do
  assert_fixed "$k" "$TABLE"
done
assert_not_fixed '| 節點 | 命中 |' "$SK"
for k in "$HEADER7" "$HPLINE" '| | | 其他 | | 其他 |' '原本就有'; do assert_fixed "$k" "$TPL"; done

# --- Review Findings：五欄、功能欄、不放的欄、決定欄起始值、不進表的分類、沒有項目 ---
for k in '`| ID | 功能 | 問題 | 影響 | 決定 |`' '`F01 D3`' '`F01 無節點`' 'no 位置, 選項, 現在 or 規格 column' \
  'starts as 「要改：違反規格 <source>」 for a `bug：違反規格 <source>` mark, 「要改：違反 design Dn」 for a `bug：違反 design Dn` mark, 「待決定」 for a `沒經過決定` mark, and 「待決定（沒有 design.md）」 for a `沒經過決定` mark in a map with no design.md' \
  '` · 已修 <sha>`, ` · 已裁 D<n>` or ` · 開卡 <slug>`' 'the merge check reads it' \
  'With no rows, the whole section is the one line 沒有待改的項目.' \
  'gets no Review Findings row' 'A `程式整理` mark is not written into the file' \
  'every other mark becomes a row whose 決定 is 「待決定（沒有 design.md）」'; do
  assert_fixed "$k" "$WARN"
done
assert_fixed '| R01 | F01 D3 |' "$SK"
for k in '| ID | 功能 | 問題 | 影響 | 決定 |' '要改：違反 design D<n>' '| 待決定 |' '協調者代決：design D<n>'; do assert_fixed "$k" "$TPL"; done

# --- 最後回報：Review Findings 每列的 ID、節點、位置、分類、選項，加上程式整理項 ---
grep -m1 '^10\. ' "$STEPS" > "$FX/step10"
[ -s "$FX/step10" ] || fail "Steps 沒有第 10 步"
for k in 'for every Review Findings row its ID, node, 位置 (`path:line`), class, and 2 to 4 options with A recommended for a 待決定 row' \
  'every `程式整理` mark with its node and 位置' 'the file does not carry them'; do
  assert_fixed "$k" "$FX/step10"
done

# --- 範例：三份都是新格式，結構、決定欄、條件表、業務段逐項對 ---
python3 -I - "$EX" > "$FX/ex-check" <<'PY' || fail "examples.md：$(cat "$FX/ex-check")"
import re, sys

HEADER7 = "| Node | HP | Rule | Input | Expression | Output | 位置 |"
FINDINGS = "| ID | 功能 | 問題 | 影響 | 決定 |"
DECISION = re.compile(r"^(要改：違反 design D\d+|要改：違反規格 spec-[A-Za-z0-9-]+(\.r\d+|\.multi-rev)? \S+( \d+)?|待決定|待決定（沒有 design.md）)$")
# 出處去掉匯出時間與 .md：完整檔名不算
assert DECISION.match("要改：違反規格 spec-F3.r12 AC3-11")
assert DECISION.match("要改：違反規格 spec-appendix 決策 165")
assert not DECISION.match("要改：違反規格 spec-F3.r12.20261201-1717.md AC3-11")
assert not DECISION.match("要改：違反規格 spec-F3.r12.20261201-1717 AC3-11")
FEATURE_CELL = re.compile(r"^F\d\d (D\d+(、D\d+)*|無節點)$")
IDENT = re.compile(r"[A-Za-z_]\w*\(|(?<![A-Za-z0-9_])[a-z]+_[a-z_]+(?![A-Za-z0-9_])|\b\w+\.(?:py|sh|md|ts|js|json|yaml)\b|[\w./-]+\.\w+:\d+")
FENCE = re.compile(r"```.*?```", re.S)
# PR Overview 段落要寫到的條件，對應同一份範例的條件表
PINS = {1: ["session 所在的 repo", "沒用 opsx 就放行"], 2: ["只看動作和問題", "沒有在等別張卡"], 3: ["之前沒記過", "今天"]}
# 每份範例的條件表裡一定抽得到的符號：抽不到代表反引號配對又壞了
KNOWN = {1: 'bad_dirs != ""', 2: 'gate.needs = "run"', 3: "c.confidence >= 0.7"}


def table_symbols(text):
    """Backticked code-shaped spans, paired per line with fenced blocks removed."""
    out = set()
    for line in FENCE.sub("", text).splitlines():
        out |= {s.strip() for s in re.findall(r"`([^`]+)`", line) if len(s.strip()) > 2 and re.search(r"[A-Za-z_]", s)}
    return out


def leaks(body, symbols):
    """Identifiers in a business paragraph: backticks, code-shaped words, or a symbol the same map backticks elsewhere."""
    found = ["`"] if "`" in body else []
    found += IDENT.findall(body)
    found += [s for s in symbols if s in body]
    return found


def cells(line):
    return [c.strip() for c in line.strip().strip("|").split("|")]


def section(text, head):
    m = re.search(r"^" + re.escape(head) + r"\n(.*?)(?=^#{1,3} |\Z)", text, flags=re.M | re.S)
    return m.group(1) if m else None


def check_table(i, fid, body):
    bad = []
    rows = [l for l in body.splitlines() if l.startswith("|")]
    if HEADER7 not in rows:
        return ["範例 %d %s 的條件表表頭不是七欄" % (i, fid)]
    rows = rows[rows.index(HEADER7) + 2:]
    nodes = []
    for r in rows:
        c = cells(r)
        if re.match(r"D\d+ ", c[0]):
            nodes.append([c])
        elif c[0] == "" and nodes:
            nodes[-1].append(c)
    if not nodes:
        return ["範例 %d %s 的條件表沒有節點" % (i, fid)]
    # Expression 裡的 regex 可能帶 |，所以只信前三格與最後一格
    for group in nodes:
        n = re.match(r"D(\d+)", group[0][0]).group(1)
        if not group[0][-1]:
            bad.append("範例 %d %s D%s 第一列沒有位置" % (i, fid, n))
        if any("原本就有" in c for c in group[0][3:-1]):
            if len(group) != 1:
                bad.append("範例 %d %s D%s 原本就有的節點要只寫一列" % (i, fid, n))
            continue
        if group[-1][2] != "其他":
            bad.append("範例 %d %s D%s 最後一列不是其他" % (i, fid, n))
        want = ["%s.%d" % (n, k) for k in range(1, len(group))]
        if [g[2] for g in group[:-1]] != want:
            bad.append("範例 %d %s D%s 的 Rule 是 %s，要 %s" % (i, fid, n, [g[2] for g in group[:-1]], want))
        if any(g[1] for g in group[1:]):
            bad.append("範例 %d %s D%s 第二列起 HP 要留白" % (i, fid, n))
    return bad


def check_map(i, m):
    bad = []
    for head in ("## PR Overview", "### Review Findings", "### Business Model"):
        n = len(re.findall("^" + re.escape(head) + "$", m, flags=re.M))
        if n != 1:
            bad.append("範例 %d 有 %d 個 %s" % (i, n, head))
    feats = re.findall(r"^# (F\d+)｜", m, flags=re.M)
    if feats != ["F%02d" % k for k in range(1, len(feats) + 1)] or not feats:
        bad.append("範例 %d 的功能標題是 %s" % (i, feats))
    head = re.split(r"^# F\d+｜", m, maxsplit=1, flags=re.M)[0]
    overview = section(head, "## PR Overview") or ""
    ids = [cells(l)[0] for l in overview.splitlines() if re.match(r"\| F\d+ \|", l)]
    if "| ID | 功能 | 主要變更 |" not in overview or ids != feats:
        bad.append("範例 %d 的 PR Overview 功能表 %s 對不上功能標題 %s" % (i, ids, feats))
    para = "\n".join(l for l in overview.split("| ID |")[0].splitlines() if l.strip())
    findings = section(head, "### Review Findings") or ""
    if findings.strip() != "沒有待改的項目":
        rows = [l for l in findings.splitlines() if l.startswith("|")]
        if not rows or rows[0] != FINDINGS:
            bad.append("範例 %d 的 Review Findings 表頭是 %r" % (i, rows[:1]))
        for r in rows[2:]:
            c = cells(r)
            if len(c) != 5 or not re.match(r"R\d\d$", c[0]) or not FEATURE_CELL.match(c[1]) or not DECISION.match(c[4]):
                bad.append("範例 %d 的 Review Findings 列不合格式：%s" % (i, r))
        if "程式整理" in findings or "協調者代決" in findings:
            bad.append("範例 %d 的 Review Findings 有不進表的分類" % i)
    feature_text = m[len(head):]
    for part in re.split(r"^(?=# F\d+｜)", feature_text, flags=re.M)[1:]:
        fid = re.match(r"# (F\d+)", part).group(1)
        subs = re.findall(r"^#{2,3} (.+)$", part, flags=re.M)
        if subs[:3] != ["L3 Logic Review", "流程圖", "條件表"]:
            bad.append("範例 %d %s 的小節是 %s" % (i, fid, subs[:3]))
        flow = section(part, "### 流程圖") or ""
        if flow.count("<summary>流程圖（mermaid，同一組 D 編號）</summary>") != 1 or not flow.lstrip().startswith("```\n"):
            bad.append("範例 %d %s 的流程圖要先文字版、再一個收合的 mermaid 版" % (i, fid))
        table = section(part, "### 條件表") or ""
        if not table.lstrip().startswith("HP：U 只會有一列成立"):
            bad.append("範例 %d %s 的條件表上方沒有 HP 說明" % (i, fid))
        bad += check_table(i, fid, table)
    symbols = table_symbols(feature_text)
    if KNOWN[i] not in symbols:
        bad.append("範例 %d 抽不到條件表符號 %r" % (i, KNOWN[i]))
    n = para.count("。")
    if not 3 <= n <= 5:
        bad.append("範例 %d 的 PR Overview 段落 %d 句，要 3 到 5 句" % (i, n))
    if leaks(para, symbols):
        bad.append("範例 %d 的 PR Overview 段落有識別字：%s" % (i, leaks(para, symbols)))
    missing = [p for p in PINS[i] if p not in para]
    if missing:
        bad.append("範例 %d 的 PR Overview 段落少了條件：%s" % (i, missing))
    return bad, findings, feature_text


# 檢查本身先過自驗：裸函式名（含緊接中文）、路徑、表裡的符號要擋，時間不能誤判，fence 不打亂配對
assert leaks("系統呼叫 should_store(c, existing) 判斷。", set())
assert leaks("系統呼叫should_store判斷。", set())
assert leaks("讀 memory/policy.py 的設定。", set())
assert leaks("分數到 c.confidence 就存。", {"c.confidence"})
assert not leaks("當天 23:59 到期。", {"c.confidence"})
assert table_symbols("```\na ─→ b\n```\n| D1 | `x.y >= 1` |") == {"x.y >= 1"}

text = open(sys.argv[1], encoding="utf-8").read()
maps = re.split(r"^# PR Review｜", text, flags=re.M)[1:]
bad = [] if len(maps) == 3 else ["範例數 %d" % len(maps)]
parts = []
for i, m in enumerate(maps, 1):
    b, findings, feature_text = check_map(i, m)
    bad += b
    parts.append((findings, feature_text))
# 範例 1、2 沒有 design.md：每列決定欄是待決定（沒有 design.md）；範例 3 有 design.md：要改、待決定、照 design D、協調者代決都在
for i in (0, 1):
    decisions = [cells(l)[4] for l in parts[i][0].splitlines() if re.match(r"\| R\d", l)]
    if not decisions or set(decisions) != {"待決定（沒有 design.md）"}:
        bad.append("範例 %d 的決定欄要都是 待決定（沒有 design.md）：%s" % (i + 1, decisions))
if len(parts) == 3:
    for k in ("| 要改：違反 design D3 |", "| 待決定 |"):
        if k not in parts[2][0]:
            bad.append("範例 3 的 Review Findings 沒有 %s" % k)
    for k in ("照 design D：", "（agent 自定）", "協調者代決：design D", "照規格：", "改規格："):
        if k not in parts[2][1]:
            bad.append("範例 3 的條件表下沒有 %s" % k)
    if "| 要改：違反規格 spec-" not in parts[2][0]:
        bad.append("範例 3 的 Review Findings 沒有 要改：違反規格")
    if "Its `spec:` line points to" not in text:
        bad.append("範例 3 的說明沒寫 spec: 行")
    if "沒有 design.md" in maps[2]:
        bad.append("範例 3 有 design.md，不該寫沒有 design.md")
for k in ("這支 PR 沒改",):
    if k in text:
        bad.append("範例寫了 %s" % k)
if re.search(r"[（(][^）)]*排在[^）)]*[）)]", text):
    bad.append("範例的括號裡有排序說明")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
assert_eq "$(grep -c '^<details>$' "$EX")" "$(grep -c '^# F[0-9][0-9]｜' "$EX")" "每個功能一個 <details>"
assert_not_fixed '<table' "$EX"

# --- 範例的業務段跟自己的條件表一致：舊的矛盾句不在 ---
for k in '只要那個 repo 有用 opsx，閘門直接擋下' '如果 gate 裡出現「合併」，就算只是要把主線合進分支解衝突，協調者也不答' \
  '單一偏好就超過預算時，一個偏好都不會用上' '信心分數有到門檻時助理會存下這個偏好' '實際寫進'; do
  assert_not_fixed "$k" "$EX"
done

# --- 業務段要等兩部分寫完才寫；分類步排在條件表之後、業務段之前 ---
STEP4='4. For each feature, write the two parts below.'
STEP7="7. Once every feature's two parts are written and its ⚠ marks sorted, write the business parts last:"
STEP_CLS='6. Sort every ⚠ mark now, after every condition table is final.'
grep -nF -- "$STEP4" "$STEPS" | cut -d: -f1 > "$FX/step4"
grep -nF -- "$STEP7" "$STEPS" | cut -d: -f1 > "$FX/step7"
grep -nF -- "$STEP_CLS" "$STEPS" | cut -d: -f1 > "$FX/step-cls"
[ -s "$FX/step4" ] || fail "Steps 沒有整句：$STEP4"
[ -s "$FX/step7" ] || fail "Steps 沒有整句：$STEP7"
[ -s "$FX/step-cls" ] || fail "Steps 沒有整句：$STEP_CLS"
[ "$(cat "$FX/step-cls")" -gt "$(cat "$FX/step4")" ] || fail "分類步要排在寫兩部分之後"
[ "$(cat "$FX/step7")" -gt "$(cat "$FX/step-cls")" ] || fail "分類步要排在寫業務段之前"
assert_fixed 'Do not change a condition table or a flowchart while sorting' "$STEPS"

# --- 第 9 步：寫檔之後 Read technical-writing 與 unslop，不改的清單換成新段名與欄位 ---
STEP_WRITE='8. Write `logic-map.md` to the output path.'
STEP_UNSLOP='9. Read `../technical-writing/SKILL.md` and `../unslop/SKILL.md`'
grep -nF -- "$STEP_WRITE" "$STEPS" | cut -d: -f1 > "$FX/step-write"
grep -nF -- "$STEP_UNSLOP" "$STEPS" | cut -d: -f1 > "$FX/step-unslop"
[ -s "$FX/step-write" ] || fail "Steps 沒有整句：$STEP_WRITE"
[ -s "$FX/step-unslop" ] || fail "Steps 沒有整句：$STEP_UNSLOP"
[ "$(cat "$FX/step-unslop")" -gt "$(cat "$FX/step-write")" ] || fail "unslop 步要排在寫檔之後"
for k in 'FEEL in the Expression column and its literals' '`path:line`' 'D, F and R numbers' 'backticked function and file names' \
  'every heading line' 'every table header row' 'the Rule column' 'the HP line' 'the 決定 cell' 'the line 沒有待改的項目' \
  'the line 照 design D：' 'the line 協調者代決：design Dn' 'the `<名詞>：` lead of a term line' \
  'Then print the path and the number of features, nodes, and Review Findings rows'; do
  assert_fixed "$k" "$STEPS"
done
assert_not_fixed '12-04 maps' "$STEPS"
assert_fixed '#quot;' "$SK"
assert_fixed 'never `end`' "$SK"
# eval 3 沒有 design: 行：Review Findings 斷言照未分類寫
assert_fixed '這題沒有 design.md：' "$DIR/evals/evals.json"

# --- 寫法指向既有 technical-writing，不帶副本 ---
assert_fixed '../technical-writing/SKILL.md' "$SK"
assert_not_fixed 'references/technical-writing.md' "$SK"
assert_no_file "$DIR/references/technical-writing.md"
assert_file "$DIR/../technical-writing/SKILL.md"

# --- 既有判斷的範圍：入口到新程式碼路上的每個判斷都要畫，含提前 return 的（第一輪 eval 1 漏了子殼齊的檢查）---
assert_fixed 'every existing decision on the path from the entry of the enclosing function' "$SK"
assert_fixed 'including checks that return early' "$SK"

# --- frontmatter name 對得上目錄 ---
assert_eq "$(sed -n '2p' "$SK")" 'name: logic-map'

# --- 回答對既有邏輯表的提問：四部分、不代決、出處、跟產表模式分界 ---
ANS="$FX/answer"
section "Answering questions about a map" > "$ANS"
[ -s "$ANS" ] || fail "section missing: Answering questions about a map"
# 段落緊接在 Output template 前面（範本裡有 `## PR Overview`，所以不能看最後一個 `## `）
assert_eq "$(grep '^## ' "$SK" | grep -B1 -x '## Output template' | head -1)" '## Answering questions about a map'
# 第一個非標題的行寫分界，整句比對：只查關鍵字的話，把規則反寫也會過
sed -n '2,$p' "$ANS" | grep -m1 . > "$FX/answer-first"
assert_fixed 'When the prompt gives you a repo, a diff range, and an output path, you are producing a map, with or without a `design:` line (pr'"'"'s map step adds one): skip this section and follow Steps.' "$FX/answer-first"
assert_fixed 'Use this section when the user quotes a D node, a condition-table row, a Review Findings row, or a sentence of the PR Overview or the Business Model of an existing map and asks what it means.' "$FX/answer-first"
# 四條規則各自那一行要帶自己的表頭與整句：表頭也出現在範例裡，只查全段會讓刪掉的規則照樣過
grep -m1 '^1\. ' "$ANS" > "$FX/rule1"; grep -m1 '^2\. ' "$ANS" > "$FX/rule2"
grep -m1 '^3\. ' "$ANS" > "$FX/rule3"; grep -m1 '^4\. ' "$ANS" > "$FX/rule4"
assert_fixed '| 程式名 | 誰設定 | 業務上是什麼 | 被擋時記成 |' "$FX/rule1"
assert_fixed '| 你是誰 | 結果 |' "$FX/rule2"
assert_fixed 'every gate' "$FX/rule2"
assert_fixed 'The Review Findings rows of the map' "$FX/rule3"
assert_fixed 'product decision' "$FX/rule3"
assert_fixed '2 to 4 options' "$FX/rule3"
assert_fixed 'You never decide for the user. Do not mark any option as settled.' "$FX/rule3"
# 第 3 部分依決定欄回答：待決定與未分類當產品決定，要改說違反哪個 design Dn，照 design D 的不列
assert_fixed 'every other 「待決定」 row, and every other 「待決定（沒有 design.md）」 row' "$FX/rule3"
assert_fixed 'For a 「要改：違反 design Dn」 row, say which design Dn it contradicts' "$FX/rule3"
assert_fixed 'Do not list what the map records under 照 design D' "$FX/rule3"
# 違反規格的列說出違反哪一條規格；照規格、改規格行不列成決定（logic-map-spec-sort）
assert_fixed 'For a 「要改：違反規格 <source>」 row, say which spec entry it contradicts and what the code does instead' "$FX/rule3"
assert_fixed 'nor what it records under 照規格 or 改規格' "$FX/rule3"
assert_fixed 'path:line' "$FX/rule4"
assert_fixed 'outside the table, on its own line' "$FX/rule4"
assert_fixed '文件都沒寫，只有程式這樣做' "$FX/rule4"
assert_fixed 'design.md mentions it, explore.md, grill.md and the spec do not' "$FX/rule4"
assert_fixed 'one of four sources' "$FX/rule4"
assert_fixed 'the project spec decided it (規格定的), cited as the spec file'"'"'s `path:line` and the entry' "$FX/rule4"
assert_fixed 'neither the spec, explore.md, grill.md nor design.md mentions it' "$FX/rule4"
assert_fixed 'say what the spec says, what the user changed it to and by which Dn, and cite both places' "$FX/rule4"
# 規則句整句比對：這些字在規則 4 與範例裡也有，只查關鍵字的話刪掉規則句照樣過
for k in 'Read the logic map, then the `design.md`, `explore.md`, and `grill.md` in the same change directory as the map, and the card'"'"'s project spec.' \
  'run `opsx spec-paths <slug> --repo <that checkout>`' \
  'write 「規格讀不到，沒辦法確認」 instead of 「文件都沒寫」' \
  'Do not read the code. The map is the version' \
  'When a file is missing, or none of them says something, such as who sets a value, write 「沒寫」 in the table cell. Do not guess.' \
  'In this mode, answer in the reply. Do not write or change any file.' \
  'In a dispatch worktree that is the main checkout, not the current directory' \
  'does not find exactly one map, ask which card before reading any map.' \
  'If the map the question is about no longer exists, say so, quote the `## 邏輯表` line of that card'"'"'s `report.md`, and stop' \
  '繁體中文'; do
  assert_fixed "$k" "$ANS"
done
assert_not_fixed 'before reading anything' "$ANS"
assert_not_fixed 'A missing file says nothing' "$ANS"
# 範例的出處有前提可循：說 explore.md 定的，前提就寫 explore.md 說了什麼
assert_fixed 'explore.md says only pro can download' "$ANS"
# 範例照自己的規則：不說讀了程式碼
assert_not_fixed 'The code has' "$ANS"
# 產表模式的禁讀句與理由句原文還在，Inputs 段首與開頭都說只管產表
assert_fixed 'This section is for producing a map' "$INPUTS"
assert_fixed 'When producing a map, you produce one document' "$SK"
# description：產表才只讀程式碼；回答的觸發綁在邏輯表上，不跟 grill/design 的 D 編號撞
sed -n '3p' "$SK" > "$FX/description"
assert_fixed 'asks what a line' "$FX/description"
assert_fixed 'When producing a map, it reads only the code' "$FX/description"
assert_fixed '「邏輯表的 D3 是什麼」' "$FX/description"
assert_not_fixed '「D3 是什麼」' "$FX/description"
assert_fixed 'a Review Findings row, or a sentence of its PR Overview' "$FX/description"
assert_fixed '「業務說明這句是什麼意思」' "$FX/description"

# --- 引用 PR Overview 或 Business Model 的句子：對回節點（寫 F 編號）、不一致要明說 ---
for k in 'When the quoted line is a sentence of `## PR Overview` (its paragraph or a 主要變更 cell) or a row of `### Business Model`, find the D nodes it summarizes from the features'"'"' 流程圖 and 條件表, write each node as 「F01 D2」, and open the reply with one line 「這句對到 F01 D2、F02 D4」 before the four parts.' \
  'Parts 1 to 4 cover only those nodes, and part 2 gives no row to a gate before them; this overrides the every-gate rule of part 2.' \
  'Answer only the situations the sentence names, across features when it spans them.' \
  'When the sentence does not match the condition of a node it maps to, write 「這句跟 F01 D2 的條件不一致」 right after that line, quote the condition-table row, and list it in part 3 as a decision for the user with 2 to 4 options.' \
  'When part of the sentence maps to a node and part maps to none, write 「這句有一部分對不到任何 D 節點」 right after that line, quote that part, and list it in part 3 as a decision for the user with 2 to 4 options.' \
  'When the sentence maps to no D node but describes an action in a flowchart, open the reply with 「這句對到 F01 流程圖的「<動作>」」 and answer from that action, with no decision.' \
  'When it claims a check or a result that no action and no node shows, open the reply with 「這句對不到任何 D 節點」, quote the sentence, and write only part 3, not parts 1, 2, and 4, listing it there as a decision for the user with 2 to 4 options; do not read the code to find one.'; do
  assert_fixed "$k" "$ANS"
done
for k in '做了什麼' '### 業務上在做什麼' '⚠ item'; do assert_not_fixed "$k" "$ANS"; done
# 業務句規則寫在讀檔規則之後、四部分之前
grep -nF 'Do not read the code.' "$ANS" | head -1 | cut -d: -f1 > "$FX/ans-read"
grep -nF 'When the quoted line is a sentence of' "$ANS" | cut -d: -f1 > "$FX/ans-biz"
grep -nF 'Answer in 繁體中文, in four parts' "$ANS" | cut -d: -f1 > "$FX/ans-four"
[ -s "$FX/ans-biz" ] || fail "回答段沒有業務句規則"
[ "$(cat "$FX/ans-biz")" -gt "$(cat "$FX/ans-read")" ] || fail "業務句規則要排在讀檔規則之後"
[ "$(cat "$FX/ans-four")" -gt "$(cat "$FX/ans-biz")" ] || fail "業務句規則要排在四部分之前"

# eval：question-reply fixture 的邏輯表是新格式，有一題引用 PR Overview 的句子、斷言開頭那行對到 F01 D2
QR="$DIR/evals/fixtures/question-reply/setup.sh"
for k in '# PR Review｜' '## PR Overview' '| ID | 功能 | 主要變更 |' '### Review Findings' '| ID | 功能 | 問題 | 影響 | 決定 |' '### Business Model' '# F01｜' '## L3 Logic Review' "$HEADER7" '角色不在可匯出名單的人會被擋下。'; do
  assert_fixed "$k" "$QR"
done
for k in '# 邏輯表：' '### 業務上在做什麼' '### ⚠ 要看的地方' '### 做了什麼'; do assert_not_fixed "$k" "$QR"; done
python3 -I - "$DIR/evals/evals.json" > "$FX/biz-eval" <<'PY' || fail "evals.json 沒有引用業務句的題：$(cat "$FX/biz-eval")"
import json, sys

evals = json.load(open(sys.argv[1], encoding="utf-8"))["evals"]
hits = [e for e in evals if "角色不在可匯出名單的人會被擋下" in e["prompt"] and e["files"] == ["fixtures/question-reply"]]
if len(hits) != 1:
    print("找到 %d 題" % len(hits))
    sys.exit(1)
text = " ".join(hits[0]["assertions"])
missing = [k for k in ("這句對到", "F01 D2", "src/") if k not in text]
if missing:
    print("斷言少了：%s" % missing)
    sys.exit(1)
PY
