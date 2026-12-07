#!/usr/bin/env bash
# skills/logic-map 的結構：禁讀清單、四段範本、純文字圖、標題只用分支名、technical-writing 指向既有 skill。
# 只證明規則寫在對的段落；agent 守不守由 eval 驗。對應 openspec/changes/logic-map-skill/subs/skill-files/specs/logic-map。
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
# 範本段裡有 markdown 的 `## 功能 1`，不能在下一個 `## ` 切斷：一路取到檔尾
awk 'index($0,"## Output template")==1{on=1} on' "$SK" > "$TPL"
for f in "$INPUTS" "$STEPS" "$TPL"; do [ -s "$f" ] || fail "section missing: $f"; done

# --- 輸入只有三樣，少一樣就停並說哪一樣 ---
assert_fixed 'If any of the three is missing, stop and say which one' "$INPUTS"

# --- 禁讀清單四項與理由（只讀程式碼）---
for k in '`openspec/`' '`report.md`' 'PR descriptions' 'commit messages'; do assert_fixed "$k" "$INPUTS"; done
assert_fixed 'Reading intent first makes you describe the intent' "$INPUTS"

# --- 選填的 design: 行：缺了不停，只在分類步讀；走不走得到要讀的 schema／型別定義可讀 ---
assert_fixed 'An optional fourth line, `design: <path>`' "$INPUTS"
assert_fixed 'A missing `design:` line is not a reason to stop' "$INPUTS"
assert_fixed 'read it only in step 6' "$INPUTS"
assert_fixed 'schema or type definitions' "$INPUTS"

# --- ⚠ 對照 design 分類：五種標籤、兩條邊界、沒有 design 的寫法、agent 自定怎麼認 ---
WARN="$FX/warn"
awk 'index($0,"### ⚠ marks")==1{on=1} /^## /{on=0} on' "$SK" > "$WARN"
[ -s "$WARN" ] || fail "section missing: ⚠ marks"
for k in '`照 design Dn`' '`照 design Dn（agent 自定）`' '`bug：違反 design Dn`' '`沒經過決定`' '`程式整理`' \
  'A ⚠ that matches a D only in part is `沒經過決定`' \
  'An unreachable branch is `程式整理` even when it contradicts a D' \
  '沒有 design.md，未分類' \
  'its 理由 line names neither 使用者 nor grill.md or explore.md'; do
  assert_fixed "$k" "$WARN"
done
# 協調者代答的 D 照樣標 ⚠、註明協調者代決，留在清單給人看（gate logic-map-proxy-warn）
# 理由寫「代答」也算（D82）
for k in '`協調者代決：design Dn`' 'its 理由 line says the coordinator decided it' '`協調者代決：design Dn` items stay in the list' '協調者代決 or 協調者代答' '代答 means the same as 代決'; do
  assert_fixed "$k" "$WARN"
done
assert_fixed '照 design D：' "$TPL"
# 標籤帶 design，不跟流程圖的 D 節點撞名
! grep -qE '(照|違反) D[0-9n]' "$SK" "$EX" || fail "分類標籤要寫 design Dn：$(grep -nE '(照|違反) D[0-9n]' "$SK" "$EX")"

# --- 範例：opsx 的兩份沒有 design.md，寫未分類；產品範例有 design.md，五種標籤都在 ---
grep -A1 -F '### ⚠ 要看的地方' "$EX" | grep -cF '沒有 design.md，未分類' > "$FX/ex-unsorted"
assert_eq "$(cat "$FX/ex-unsorted")" "2" "範例 1、2 的 ⚠ 第一行寫未分類"
EX3="$FX/ex3"
awk 'index($0,"## Example 3")==1{on=1} on' "$EX" > "$EX3"
for k in '照 design D：' '（agent 自定）' '- bug：違反 design D' '- 沒經過決定' '- 程式整理'; do assert_fixed "$k" "$EX3"; done
assert_not_fixed '沒有 design.md，未分類' "$EX3"

# --- 範例：三份都有名詞段、每個功能都有收合的 mermaid、⚠ 項都是新格式 ---
assert_eq "$(grep -c '^## 名詞$' "$EX")" "3" "三份範例各有 ## 名詞"
assert_eq "$(grep -c '^<details>$' "$EX")" "$(grep -c '^## 功能' "$EX")" "每個功能一個 <details>"
assert_eq "$(grep -c '^<summary>流程圖（mermaid，同一組 D 編號）</summary>$' "$EX")" "$(grep -c '^## 功能' "$EX")" "每個 <details> 的 summary 文字"
awk '/^## 名詞$/{on=1;next} /^## /{on=0} on' "$EX" > "$FX/ex-gloss"
[ -s "$FX/ex-gloss" ] || fail "範例的名詞段是空的"
! grep -q '`' "$FX/ex-gloss" || fail "範例的名詞段有反引號：$(grep -n '`' "$FX/ex-gloss")"
! grep -qE '[A-Za-z0-9_./-]+:[0-9]+' "$FX/ex-gloss" || fail "範例的名詞段有 path:line：$(grep -nE '[A-Za-z0-9_./-]+:[0-9]+' "$FX/ex-gloss")"
awk '/^### ⚠ 要看的地方$/{on=1;next} /^#|^---$/{on=0} on && /^- /' "$EX" > "$FX/ex-items"
[ -s "$FX/ex-items" ] || fail "範例沒有 ⚠ 項"
assert_eq "$(grep -c '^  - 情境：' "$EX")" "$(grep -c . "$FX/ex-items")" "每個 ⚠ 項有一行 情境"
assert_eq "$(grep -c '^  - 現在：' "$EX")" "$(grep -c . "$FX/ex-items")" "每個 ⚠ 項有一行 現在"
assert_eq "$(grep -c '^  - 規格：' "$EX")" "$(grep -c . "$FX/ex-items")" "每個 ⚠ 項有一行 規格"
assert_eq "$(grep -c '^  - 位置：' "$EX")" "$(grep -c . "$FX/ex-items")" "每個 ⚠ 項有一行 位置"
FIRST_LINE='^- (沒經過決定。|bug：違反 design D[0-9]+。|程式整理。|協調者代決：design D[0-9]+。)?(D[0-9]+(、D[0-9]+)*。|無節點。)\*\*'
! grep -qvE "$FIRST_LINE" "$FX/ex-items" || fail "⚠ 項第一行要是 標籤、節點、粗體標題：$(grep -vE "$FIRST_LINE" "$FX/ex-items")"

# --- 四段範本與分支名標題 ---
for k in '### 做了什麼' '### 流程圖' '### 條件表' '### ⚠ 要看的地方' '# 邏輯表：<分支名>'; do assert_fixed "$k" "$TPL"; done

# --- 條件表：六欄 markdown 表、命中欄照 DMN、規則列拆開、最後一列其他、不用 HTML ---
HEADER6='| 節點 | 命中 | 規則 | 條件 | 結果 | 位置 |'
assert_fixed "$HEADER6" "$SK"
assert_fixed "$HEADER6" "$TPL"
assert_not_fixed '| 節點 | 決策 |' "$SK"
assert_fixed 'never an HTML `<table>` or `rowspan`' "$SK"
assert_fixed 'leave 節點, 命中 and 位置 blank' "$SK"
assert_eq "$(grep -cF -- "$HEADER6" "$EX")" 4 "範例的每個條件表都是六欄表頭（三個範例共四個功能）"
assert_eq "$(grep -c '^命中欄：U 只有是或否兩種' "$EX")" 4 "每個條件表上方有一行命中欄說明"
assert_eq "$(grep -c '^|  |  | 其他 |' "$EX")" "$(grep -c '^| D[0-9]* .* | [UAFPC] | D[0-9.]* |' "$EX")" "範例的節點各有一列其他（多規則節點在最後一列）"
assert_not_fixed '<table' "$EX"
assert_fixed 'D5.1' "$SK"
for k in '`U`' '`A`' '`F`' '`P`' '`C`' '其他' '命中欄：U 只有是或否兩種'; do assert_fixed "$k" "$SK"; done
assert_fixed '命中欄：U 只有是或否兩種' "$TPL"
assert_fixed '|  |  | 其他 |' "$TPL"

# --- 標題不用 PR 標題（D1）：範本與範例都沒有 `<PR 標題`，Steps 寫明分支名怎麼取、不讀訊息 ---
assert_not_fixed '<PR 標題' "$SK"
assert_not_fixed '<PR 標題' "$EX"
assert_fixed 'rev-parse --abbrev-ref' "$STEPS"
grep -F '# 邏輯表：' "$EX" > "$FX/titles"
[ "$(grep -c . "$FX/titles")" -eq 3 ] || fail "examples.md 應有三個邏輯表標題：$(cat "$FX/titles")"
! grep -qE '^# 邏輯表：[a-z]+(\([^)]*\))?!?: ' "$FX/titles" || fail "範例標題是 conventional-commit 句子：$(cat "$FX/titles")"
! grep -qvE '^# 邏輯表：[a-z]+/[a-z0-9-]+/[a-z0-9-]+$' "$FX/titles" || fail "範例標題不是 <type>/<slug>/<user> 分支名：$(cat "$FX/titles")"

# --- git 指令先切到 <repo> 再跑：`git -C <repo> …` 對不到 autopilot allow 的 git diff / git rev-parse 前綴 ---
assert_fixed 'cd <repo>' "$STEPS"
assert_fixed 'git diff --name-only' "$STEPS"
assert_not_fixed 'git -C <repo>' "$STEPS"

# --- 兩版流程圖：文字版加收合的 mermaid 版，skill 不再有「不用 Mermaid」的說明句 ---
assert_not_fixed 'not Mermaid' "$SK"
assert_fixed '<summary>流程圖（mermaid，同一組 D 編號）</summary>' "$TPL"
assert_fixed 'flowchart LR' "$TPL"
assert_fixed 'collapsed by default' "$SK"

# --- 名詞段：位置、規則、禁用的比喻與術語 ---
GLOSS="$FX/gloss"
section "The glossary" > "$GLOSS"
[ -s "$GLOSS" ] || fail "section missing: The glossary"
for k in '## 名詞' 'two or more places' '讀取腿' '極機密閘' 'principal' '缺省 false' 'No backticks'; do assert_fixed "$k" "$GLOSS"; done
assert_fixed '## 名詞' "$TPL"

# --- ⚠ 項的寫法：第一行標籤加粗體標題，五個欄位依序，標記加在第一行行尾 ---
for k in '情境：' '現在：' '規格：' '選項：' '位置：' '` · 開卡 <slug>` or ` · gate <id>`' 'Add `選項` only to a `沒經過決定` item'; do assert_fixed "$k" "$WARN"; done
for k in '  - 情境：' '  - 現在：' '  - 規格：' '  - 選項：' '  - 位置：'; do assert_fixed "$k" "$TPL"; done

# --- 最後一步：寫檔之後 Read technical-writing 與 unslop，印路徑排在它之後 ---
STEP_WRITE='8. Write `logic-map.md` to the output path.'
STEP_UNSLOP='9. Read `../technical-writing/SKILL.md` and `../unslop/SKILL.md`'
grep -nF -- "$STEP_WRITE" "$STEPS" | cut -d: -f1 > "$FX/step-write"
grep -nF -- "$STEP_UNSLOP" "$STEPS" | cut -d: -f1 > "$FX/step-unslop"
[ -s "$FX/step-write" ] || fail "Steps 沒有整句：$STEP_WRITE"
[ -s "$FX/step-unslop" ] || fail "Steps 沒有整句：$STEP_UNSLOP"
[ "$(cat "$FX/step-unslop")" -gt "$(cat "$FX/step-write")" ] || fail "unslop 步要排在寫檔之後"
for k in 'FEEL conditions and their literals' '`path:line`' 'D numbers' 'status label' 'not the bold-label tell of unslop rule 16' 'Then print the path and the number of features' \
  'the node after the label' 'backticked function and file names' 'the `- **詞**：` lead of each glossary line' 'the `（建議）` marker'; do assert_fixed "$k" "$STEPS"; done
assert_not_fixed '12-04 maps' "$STEPS"
# ⚠ 第一行的節點：review 步驟 1b 搬標記要節點與文字都相同
for k in '<節點>' '`D4。`' '`無節點。`' 'or an unlabeled item of a map with no design.md' 'the merge check reads it'; do assert_fixed "$k" "$WARN"; done
assert_fixed '#quot;' "$SK"
assert_fixed 'never `end`' "$SK"
# step 9 不改清單：mergeready 照字面比對的標題與固定行
for k in 'every heading line' '沒有 design.md，未分類' '照 design D：' '`- 無`'; do assert_fixed "$k" "$STEPS"; done
# SKILL.md 內的 ⚠ 範例行也要有節點
assert_fixed '- bug：違反 design D8。D3。**' "$SK"
# eval 3 沒有 design: 行：⚠ 斷言照未分類寫
assert_fixed '這題沒有 design.md：' "$DIR/evals/evals.json"

# --- 寫法指向既有 technical-writing，不帶副本 ---
assert_fixed '../technical-writing/SKILL.md' "$SK"
assert_not_fixed 'references/technical-writing.md' "$SK"
assert_no_file "$DIR/references/technical-writing.md"
assert_file "$DIR/../technical-writing/SKILL.md"

# --- 既有判斷的範圍：入口到新程式碼路上的每個判斷都要畫，含提前 return 的（第一輪 eval 1 漏了子殼齊的檢查）---
assert_fixed 'every existing decision on the path from the entry of the enclosing function' "$SK"
assert_fixed 'including checks that return early' "$SK"

# --- 兩段業務說明：範本位置 ---
BIZ_TOP='## 這支 PR 在做什麼（業務說明）'; BIZ_FEAT='### 業務上在做什麼'
for k in "$BIZ_TOP" "$BIZ_FEAT"; do assert_fixed "$k" "$TPL"; done
grep -n -e '^範圍：' -e "^$BIZ_TOP" -e '^## 功能 1' -e '^### ' "$TPL" | sed 's/^[0-9]*://' | head -4 > "$FX/tpl-order"
assert_eq "$(cat "$FX/tpl-order")" "範圍：\`<base>...<head>\` · 讀的檔：<n> 個 · 功能：<n> 個
$BIZ_TOP
## 功能 1：<一句話>
$BIZ_FEAT" "範本順序：範圍行、頂端業務說明、功能 1、功能的第一小節是業務段"

# --- 兩段業務說明：寫法規則 ---
BIZ="$FX/business"
section "The business summary" > "$BIZ"
[ -s "$BIZ" ] || fail "section missing: The business summary"
assert_eq "$(grep '^## ' "$SK" | grep -A1 -x '## The business summary' | tail -1)" '## The glossary'
assert_eq "$(grep '^## ' "$SK" | grep -A1 -x '## The glossary' | tail -1)" '## The three parts of a feature'
for k in '3 to 5 sentences' '2 to 4 sentences' 'a concrete example' '誰做什麼' '系統怎麼判斷' '對方看到什麼' \
  'No function names, file paths, or FEEL' 'only from the code in the diff range' '使用者看不到差別'; do
  assert_fixed "$k" "$BIZ"
done
assert_not_fixed '搬移' "$BIZ"
# 業務段要等三部分寫完才寫：先寫的話寫出來的是預期，不是條件表上的條件
STEP4='4. For each feature, write the three parts below.'
STEP6="7. Once every feature's three parts are written and its ⚠ marks sorted, write the business sections last: each feature's section, then the glossary, then the summary at the top."
grep -nF -- "$STEP4" "$STEPS" | cut -d: -f1 > "$FX/step4"; grep -nF -- "$STEP6" "$STEPS" | cut -d: -f1 > "$FX/step6"
[ -s "$FX/step4" ] || fail "Steps 沒有整句：$STEP4"
[ -s "$FX/step6" ] || fail "Steps 沒有整句：$STEP6"
[ "$(cat "$FX/step6")" -gt "$(cat "$FX/step4")" ] || fail "寫業務段的步驟要排在寫三部分之後"
# 分類步排在條件表之後、業務說明之前：先讀 design 會把條件寫成 design 的說法
STEP_CLS='6. If the prompt has a `design:` line and that file exists, read it now and sort every ⚠ mark'
grep -nF -- "$STEP_CLS" "$STEPS" | cut -d: -f1 > "$FX/step-cls"
[ -s "$FX/step-cls" ] || fail "Steps 沒有整句：$STEP_CLS"
[ "$(cat "$FX/step-cls")" -gt "$(cat "$FX/step4")" ] || fail "分類步要排在寫三部分之後"
[ "$(cat "$FX/step6")" -gt "$(cat "$FX/step-cls")" ] || fail "分類步要排在寫業務段之前"
assert_fixed 'Do not change a condition table or a flowchart while sorting' "$STEPS"
assert_fixed 'The business sections never contradict a condition-table row, a note under the table, or a ⚠ item.' "$BIZ"
# 句數上限照派工指示；「每條 ⚠ 都寫成業務話」會撐破上限，不收
assert_not_fixed 'say it in business words' "$BIZ"

# --- 範例的業務段跟自己的條件表一致：舊的矛盾句不在 ---
for k in '只要那個 repo 有用 opsx，閘門直接擋下' '如果 gate 裡出現「合併」，就算只是要把主線合進分支解衝突，協調者也不答' \
  '單一偏好就超過預算時，一個偏好都不會用上' '信心分數有到門檻時助理會存下這個偏好' '實際寫進'; do
  assert_not_fixed "$k" "$EX"
done

# --- 兩段業務說明：三份範例都有，句數對，關鍵條件釘在各自那段，內文沒有識別字 ---
python3 -I - "$EX" > "$FX/ex-biz" <<'PY' || fail "examples.md 的業務說明：$(cat "$FX/ex-biz")"
import re, sys

IDENT = re.compile(r"[A-Za-z_]\w*\(|(?<![A-Za-z0-9_])[a-z]+_[a-z_]+(?![A-Za-z0-9_])|\b\w+\.(?:py|sh|md|ts|js|json|yaml)\b|[\w./-]+\.\w+:\d+")
FENCE = re.compile(r"```.*?```", re.S)
# 每段業務說明要寫到的條件，對應同一份範例的表：段落以 (範例, "頂端") 或 (範例, 功能編號) 標
PINS = {
    (1, "頂端"): ["session 所在的 repo", "沒用 opsx 就放行"],
    (1, 1): ["沒用 opsx", "不需要卡的標記", "session 所在的 repo"],
    (2, "頂端"): ["只看動作和問題", "沒有在等別張卡"],
    (2, 1): ["只看動作和問題", "其他 gate 看全文"],
    (3, "頂端"): ["之前沒記過", "今天"],
    (3, 1): ["其他情況先問使用者"],
    (3, 2): ["優先度最高", "排到最後才被拿掉"],
}
# 每份範例的條件表裡一定抽得到的符號：抽不到代表反引號配對又壞了
KNOWN = {1: "card_dir(branch(目標repo)) != null", 2: 'gate.needs = "run"', 3: "c.confidence >= 0.7"}


def table_symbols(text):
    """Backticked code-shaped spans, paired per line with fenced blocks removed."""
    out = set()
    for line in FENCE.sub("", text).splitlines():
        out |= {s.strip() for s in re.findall(r"`([^`]+)`", line) if len(s.strip()) > 2 and re.search(r"[A-Za-z_]", s)}
    return out


def leaks(body, symbols):
    """Identifiers in a business section: backticks, code-shaped words, or a symbol the same map backticks elsewhere."""
    found = ["`"] if "`" in body else []
    found += IDENT.findall(body)
    found += [s for s in symbols if s in body]
    return found


def check_map(i, m):
    bad = []
    head = re.split(r"^## 功能", m, maxsplit=1, flags=re.M)[0]
    top = re.search(r"^## 這支 PR 在做什麼（業務說明）\n(.*?)(?=^## |\Z)", head, flags=re.M | re.S)
    if not top:
        bad.append("範例 %d 沒有頂端業務說明" % i)
    bodies = [("頂端", top.group(1), 3, 5)] if top else []
    for n_feat, f in enumerate(re.split(r"^## 功能", m, flags=re.M)[1:], 1):
        subs = re.findall(r"^### (.+)$", f, flags=re.M)
        if not subs or subs[0] != "業務上在做什麼":
            bad.append("範例 %d 的功能第一小節是 %r" % (i, subs[:1]))
            continue
        bodies.append((n_feat, re.search(r"^### 業務上在做什麼\n(.*?)(?=^### |\Z)", f, flags=re.M | re.S).group(1), 2, 4))
    rest = re.sub(r"^### 業務上在做什麼\n.*?(?=^### |\Z)", "", m.split("\n## 功能", 1)[-1], flags=re.M | re.S)
    symbols = table_symbols(rest)
    if KNOWN[i] not in symbols:
        bad.append("範例 %d 抽不到條件表符號 %r" % (i, KNOWN[i]))
    for key, b, lo, hi in bodies:
        n = b.count("。")
        if not lo <= n <= hi:
            bad.append("範例 %d 的%s業務段 %d 句，要 %d 到 %d 句" % (i, key, n, lo, hi))
        hit = leaks(b, symbols)
        if hit:
            bad.append("範例 %d 的%s業務段有識別字：%s" % (i, key, hit))
        missing = [p for p in PINS[(i, key)] if p not in b]
        if missing:
            bad.append("範例 %d 的%s業務段少了條件：%s" % (i, key, missing))
    return bad


# 檢查本身先過自驗：裸函式名（含緊接中文）、路徑、表裡的符號要擋，時間不能誤判，fence 不打亂配對
assert leaks("系統呼叫 should_store(c, existing) 判斷。", set())
assert leaks("系統呼叫should_store判斷。", set())
assert leaks("讀 memory/policy.py 的設定。", set())
assert leaks("分數到 c.confidence 就存。", {"c.confidence"})
assert not leaks("當天 23:59 到期。", {"c.confidence"})
assert table_symbols("```\na ─→ b\n```\n| D1 | `x.y >= 1` |") == {"x.y >= 1"}

text = open(sys.argv[1], encoding="utf-8").read()
maps = re.split(r"^# 邏輯表：", text, flags=re.M)[1:]
bad = [] if len(maps) == 3 else ["範例數 %d" % len(maps)]
for i, m in enumerate(maps, 1):
    bad += check_map(i, m)
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY

# --- frontmatter name 對得上目錄 ---
assert_eq "$(sed -n '2p' "$SK")" 'name: logic-map'

# --- 回答對既有邏輯表的提問：四部分、不代決、出處、跟產表模式分界 ---
ANS="$FX/answer"
section "Answering questions about a map" > "$ANS"
[ -s "$ANS" ] || fail "section missing: Answering questions about a map"
# 段落緊接在 Output template 前面（範本裡有 `## 功能 1`，所以不能看最後一個 `## `）
assert_eq "$(grep '^## ' "$SK" | grep -B1 -x '## Output template' | head -1)" '## Answering questions about a map'
# 第一個非標題的行寫分界，整句比對：只查關鍵字的話，把規則反寫也會過
sed -n '2,$p' "$ANS" | grep -m1 . > "$FX/answer-first"
assert_fixed 'When the prompt gives you a repo, a diff range, and an output path, you are producing a map, with or without a `design:` line (review'"'"'s map step adds one): skip this section and follow Steps.' "$FX/answer-first"
# 四條規則各自那一行要帶自己的表頭與整句：表頭也出現在範例裡，只查全段會讓刪掉的規則照樣過
grep -m1 '^1\. ' "$ANS" > "$FX/rule1"; grep -m1 '^2\. ' "$ANS" > "$FX/rule2"
grep -m1 '^3\. ' "$ANS" > "$FX/rule3"; grep -m1 '^4\. ' "$ANS" > "$FX/rule4"
assert_fixed '| 程式名 | 誰設定 | 業務上是什麼 | 被擋時記成 |' "$FX/rule1"
assert_fixed '| 你是誰 | 結果 |' "$FX/rule2"
assert_fixed 'every gate' "$FX/rule2"
assert_fixed 'product decision' "$FX/rule3"
assert_fixed '2 to 4 options' "$FX/rule3"
assert_fixed 'You never decide for the user. Do not mark any option as settled.' "$FX/rule3"
# 第 3 部分依分類回答：沒經過決定與未分類當產品決定，bug 說違反哪個 design Dn，照 design D 的不列
assert_fixed '`沒經過決定` item, and every other item of a map marked 沒有 design.md，未分類' "$FX/rule3"
assert_fixed 'For a `bug：違反 design Dn` item, say which design Dn it contradicts' "$FX/rule3"
assert_fixed 'Do not list what the map records under 照 design D' "$FX/rule3"
assert_fixed 'path:line' "$FX/rule4"
assert_fixed 'outside the table, on its own line' "$FX/rule4"
assert_fixed '文件都沒寫，只有程式這樣做' "$FX/rule4"
assert_fixed 'design.md mentions it, explore.md and grill.md do not' "$FX/rule4"
# 規則句整句比對：這些字在規則 4 與範例裡也有，只查關鍵字的話刪掉規則句照樣過
for k in 'Read the logic map, then the `design.md`, `explore.md`, and `grill.md` in the same change directory as the map. Do not read the code.' \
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

# --- 引用業務說明的句子：觸發、對回節點、頂端標功能、不一致要明說 ---
assert_fixed 'a ⚠ item, or a sentence of its business sections' "$FX/description"
assert_fixed '「業務說明這句是什麼意思」' "$FX/description"
assert_fixed 'Use this section when the user quotes a D node, a condition-table row, a ⚠ item, or a sentence of a business section of an existing map and asks what it means.' "$FX/answer-first"
for k in 'When the quoted line is a sentence of `## 這支 PR 在做什麼（業務說明）` or of a feature'"'"'s `### 業務上在做什麼`, find the D nodes it summarizes from that feature'"'"'s 做了什麼, 流程圖, and 條件表, and open the reply with one line 「這句對到 D2、D4」 before the four parts.' \
  'Parts 1 to 4 cover only those nodes, and part 2 gives no row to a gate before them; this overrides the every-gate rule of part 2.' \
  'For a sentence of the top summary, search every feature'"'"'s 做了什麼, 流程圖, and 條件表, write each node as 「功能 n Dm」, and answer only the situations the sentence names, across features when it spans them.' \
  'When the sentence does not match the condition of a node it maps to, write 「這句跟 Dn 的條件不一致」 (「這句跟功能 n Dm 的條件不一致」 for a top-summary sentence) right after that line, quote the condition-table row, and list it in part 3 as a decision for the user with 2 to 4 options.' \
  'When part of the sentence maps to a node and part maps to none, write 「這句有一部分對不到任何 D 節點」 right after that line, quote that part, and list it in part 3 as a decision for the user with 2 to 4 options.' \
  'When the sentence maps to no D node but describes a step of 做了什麼 or an action in the flowchart, open the reply with 「這句對到 做了什麼第 n 步」 and answer from that step, with no decision.' \
  'When it claims a check or a result that no step and no node shows, open the reply with 「這句對不到任何 D 節點」, quote the sentence, and write only part 3, not parts 1, 2, and 4, listing it there as a decision for the user with 2 to 4 options; do not read the code to find one.'; do
  assert_fixed "$k" "$ANS"
done
# 業務句規則寫在讀檔規則之後、四部分之前
grep -nF 'Do not read the code.' "$ANS" | head -1 | cut -d: -f1 > "$FX/ans-read"
grep -nF 'When the quoted line is a sentence of' "$ANS" | cut -d: -f1 > "$FX/ans-biz"
grep -nF 'Answer in 繁體中文, in four parts' "$ANS" | cut -d: -f1 > "$FX/ans-four"
[ -s "$FX/ans-biz" ] || fail "回答段沒有業務句規則"
[ "$(cat "$FX/ans-biz")" -gt "$(cat "$FX/ans-read")" ] || fail "業務句規則要排在讀檔規則之後"
[ "$(cat "$FX/ans-four")" -gt "$(cat "$FX/ans-biz")" ] || fail "業務句規則要排在四部分之前"

# eval：question-reply fixture 的邏輯表有兩段業務說明，有一題引用業務句、斷言開頭那行對到 D2
QR="$DIR/evals/fixtures/question-reply/setup.sh"
assert_fixed '## 這支 PR 在做什麼（業務說明）' "$QR"
assert_fixed '### 業務上在做什麼' "$QR"
assert_fixed '角色不在可匯出名單的人會被擋下。' "$QR"
python3 -I - "$DIR/evals/evals.json" > "$FX/biz-eval" <<'PY' || fail "evals.json 沒有引用業務句的題：$(cat "$FX/biz-eval")"
import json, sys

evals = json.load(open(sys.argv[1], encoding="utf-8"))["evals"]
hits = [e for e in evals if "角色不在可匯出名單的人會被擋下" in e["prompt"] and e["files"] == ["fixtures/question-reply"]]
if len(hits) != 1:
    print("找到 %d 題" % len(hits))
    sys.exit(1)
text = " ".join(hits[0]["assertions"])
missing = [k for k in ("這句對到", "D2", "src/") if k not in text]
if missing:
    print("斷言少了：%s" % missing)
    sys.exit(1)
PY
