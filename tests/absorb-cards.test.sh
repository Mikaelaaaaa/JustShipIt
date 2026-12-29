#!/usr/bin/env bash
# references/absorb-cards.md：把進行中的卡併成一張的兩段步驟（指令前協調者做、指令後目標卡的 pane 做），以及讀它的兩個入口。
# 驗收：openspec/changes/reflect-skill-rules/subs/absorb-cards/specs/absorb-cards/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
REF="$OPSX_ROOT/references/absorb-cards.md"
assert_file "$REF"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
# 取 ## 標題底下到下一個 ## 之前的段落
part() { awk -v h="$1" 'index($0,h)==1{on=1;next} on && /^## /{on=0} on' "$REF" > "$2"; [ -s "$2" ] || fail "absorb-cards.md 少「${1}」"; }

# 兩段與五個步驟依序寫出（正例）
prev=0
for h in '## 第一段：跑指令之前，協調者做' '### 1. 決定併入順序' '### 2. 確認來源分支沒有落下的 commit' '### 3. 併 design 與 spec，帶 --folded' '## 第二段：指令跑完之後，目標卡的 pane 做' '### 4. 先套測試、看紅，再套程式' '### 5. 檢查一張卡寫、另一張卡讀的狀態'; do
  n="$(grep -nF -- "$h" "$REF" | head -1 | cut -d: -f1)"
  [ -n "$n" ] || fail "absorb-cards.md 少「${h}」"
  [ "$n" -gt "$prev" ] || fail "「${h}」順序不對"
  prev="$n"
done
assert_fixed '各卡自己的測試都綠，缺陷仍可能在卡與卡之間' "$REF"
P1="$FX/p1"; P2="$FX/p2"
part '## 第一段：跑指令之前，協調者做' "$P1"
part '## 第二段：指令跑完之後，目標卡的 pane 做' "$P2"

# 第一段：--folded、validate 看退出碼、祖先檢查沒過就不跑指令
assert_fixed '整理完才帶 `--folded` 跑 `opsx merge-card --in-progress`' "$P1"
assert_fixed '`openspec validate <目標> --strict` 看退出碼：退出 0 才往下，它成功時也會印一行' "$P1"
! grep -qF '兩個都沒有輸出才往下' "$P1" || fail "validate 成功也有輸出，不能看有沒有輸出"
assert_fixed 'git merge-base --is-ancestor <remote>/<來源分支> <來源 sha>' "$P1"
assert_fixed '指令最後會歸檔來源卡，所以沒過就不跑指令：開一個 `type: decision` gate，寫出來源分支、`<remote>/<來源分支>` 的 sha 與 `<來源 sha>`' "$P1"
assert_fixed '跑完指令後，用 `opsx note <目標> --repo <top>` 把第二段交給目標卡的 pane，寫明每張來源卡的分支與 `<來源 sha>`' "$P1"
# 第 1 步的規則句（不只標題）
assert_fixed '依賴別張的排在被依賴的後面' "$P1"
# 互不依賴時照 workplan 順序或開卡先後（D30）
assert_fixed '沒有依賴時，workplan 有排的先併，照 workplan 裡的順序；workplan 沒排到的排在它們後面，照卡開出來的先後（inbox.md 的 `found`）' "$P1"
! grep -qF '改到共用檔較少的先併' "$P1" || fail "第 1 步不能再用共用檔多寡排序"
# 套測試有衝突就停下（D31）
assert_fixed '`git apply --3way` 有衝突時停下：開 `type: decision` gate 寫出衝突的檔，不往下 merge，也不把這張記成看過紅' "$P2"
# 第 2 步：先停來源 pane、看來源 worktree；沒推過的分支不算沒過
assert_fixed '先用 `opsx stop <來源> --repo <top>` 停掉來源卡的 pane，再看 `git -C <來源 worktree> status --porcelain`：要沒有輸出' "$P1"
assert_fixed '`git rev-parse --verify --quiet refs/remotes/<remote>/<來源分支>`：沒有輸出代表沒推過，遠端沒有落下的 commit，直接用 `<來源 sha>`' "$P1"
! grep -qF 'git ls-remote' "$P1" || fail "git ls-remote 不在 autopilot 允許清單"
# 先查來源分支再動目標的 design 與 spec（D51）
assert_fixed '這一步在動目標的 design.md 與 specs/ 之前做：沒過時目標卡還沒改，什麼都不用退。' "$P1"
# 檢查沒過開 gate 時寫明要把來源 pane 開回來（D54）
assert_fixed '停掉來源卡的 pane 之後，任何一項沒過而開 gate 時，gate 裡寫明來源卡的 pane 已經停掉，不併時要用 `opsx dispatch` 把它派回來。' "$P1"
# 第二段開始前確認目標 worktree 乾淨（D55）
assert_fixed '開始第 4 步前先看 `git status --porcelain`：要沒有輸出。有輸出代表目標卡還有沒 commit 的改動，第 4 步用 `git checkout HEAD --` 拿掉測試時會一起蓋掉：不往下，開 `type: decision` gate 寫出那些檔。' "$P2"
# 主線原本就有的測試檔只拿掉來源卡加的案例（D59）；拿掉只拿配對成功的，新檔每條都配對成功才整檔刪
assert_fixed '配對成功的來源測試：來源卡新加的測試檔裡每條都配對成功時，merge 之後用 `git rm <測試檔>` 拿掉整檔；有一條沒配對成功，就用 Edit 只拿掉配對成功的那幾個案例。主線原本就有的測試檔，只用 Edit 拿掉配對成功的那幾個案例，不刪整檔。兩種都在回覆寫出拿掉了哪些。' "$P2"
! grep -qF '來源卡新加的測試檔，merge 之後用 `git rm <測試檔>` 拿掉' "$P2" || fail "新檔裡有沒配對成功的案例時不能整檔 git rm"
# D 互相矛盾時開題就停、不跑併卡（D63）；這個檢查在第 2 步最前面、停來源 pane 與動目標卡之前（D68）
S2D="$FX/s2d"; awk 'index($0,"### 2. ")==1{on=1;next} on && /^##/{on=0} on' "$REF" > "$S2D"
assert_fixed '先比對每張來源卡與目標卡的 design.md：兩張卡的 D 互相矛盾時不自己挑，寫一個 `type: decision` gate，停下不跑 `opsx merge-card`，答了照答案往下。' "$S2D"
assert_fixed '這時還沒停來源卡的 pane，兩張卡也都還沒被改，什麼都不用退。' "$S2D"
# 矛盾題只有兩邊都是使用者定的 D 才不附建議（D72）
assert_fixed '兩邊都是使用者定的 D（`skills/logic-map/SKILL.md` 定義的 user'"'"'s Dn）時，這題不寫 `建議:`、不標 `(Recommended)`，只等使用者答；其他照一般 decision gate 寫 `建議:`、第一個選項標 `(Recommended)`，協調者可以代答。' "$S2D"
! grep -qF '互相矛盾時不自己挑，寫一個 `type: decision` gate 問使用者' "$S2D" || fail "矛盾題不能一律寫成問使用者"
S3D="$FX/s3d"; awk 'index($0,"### 3. ")==1{on=1;next} on && /^##/{on=0} on' "$REF" > "$S3D"
! grep -qF '互相矛盾時不自己挑' "$S3D" || fail "D 矛盾檢查要在第 2 步，不能留在第 3 步動目標 design.md 之後"
order4="$(awk '{ if (index($0, "互相矛盾時不自己挑") && !d) d = NR; if (index($0, "opsx stop <來源>") && !s) s = NR } END { print (d && s && d <= s) ? "yes" : "no" }' "$S2D")"
order4b="$(awk '{ i = index($0, "互相矛盾時不自己挑"); j = index($0, "opsx stop <來源>"); if (i && j) print (i < j) ? "yes" : "no" }' "$S2D" | grep -c no)"
assert_eq "$order4" yes "D 矛盾檢查要在停來源 pane 之前"
[ "$order4b" -eq 0 ] || fail "D 矛盾檢查要在停來源 pane 之前（同一行）"
# 每張來源卡做完第 4 步就 commit（D64）
assert_fixed '每張來源卡做完第 4 步就 commit 一次（`git commit -m "<訊息>" -- <這張改到的檔…>`），套回的改過測試與拿掉的重複測試才不會被下一張來源卡拿掉測試那一步蓋掉。' "$P2"
# 來源卡沒列測試檔時不跑 git diff、跳過看紅並寫明（D65）
assert_fixed '來源卡 tasks.md 沒列任何測試檔時，不跑這個 `git diff`（沒有檔名時它會取到來源分支的全部改動）：跳過看紅，直接 `git merge <來源 sha>`，並在回覆寫明這張來源卡沒看紅。' "$P2"
# 套回改過的測試有衝突時停下開 gate（D66）
assert_fixed '套回有衝突時停下：開 `type: decision` gate 寫出衝突的檔，不在衝突標記上挑一邊。' "$P2"
# 併完 check 有輸出時先修再跑，兩輪修不掉開 gate（D47）
assert_fixed '`opsx check` 有輸出或 `openspec validate` 退出非 0 時，先修掉再跑；同一行修了兩輪還在，就開 `type: decision` gate 寫出那一行與試過的做法，停下不跑指令' "$P1"
# fetch 失敗不憑本機記得的遠端分支判斷（D35）
assert_fixed '`git fetch <remote>` 失敗時不跑指令：開一個 `type: decision` gate 寫出 fetch 的錯誤，本機記得的遠端分支可能是舊的' "$P1"
order3="$(awk '{ if (index($0, "opsx stop <來源>")) s = NR; if (index($0, "git merge-base --is-ancestor <remote>/<來源分支>")) m = NR } END { print (s && m && s <= m) ? "yes" : "no" }' "$P1")"
assert_eq "$order3" yes "先停來源 pane，再做祖先檢查"

# 第二段：只套測試的 diff、綠就停、測試拿掉再 merge、merge 後才證明祖先、全部測試
assert_fixed 'git diff --output=<scratch>/<來源卡>-tests.patch <base> <來源 sha> -- <測試檔…>' "$P2"
assert_fixed 'git apply --3way <scratch>/<來源卡>-tests.patch' "$P2"
assert_fixed '不整檔 checkout 來源的測試檔' "$P2"
assert_fixed '套上去就已經綠的測試，證明不了它守得住目標分支上的行為：停下，先改測試讓它在目標分支上紅，再往下' "$P2"
assert_fixed 'git merge <來源 sha>' "$P2"
assert_fixed 'git merge-base --is-ancestor <來源 sha> HEAD' "$P2"
assert_fixed '最後跑每張來源卡 tasks.md 列的所有測試檔，加上目標卡自己的，全部在目標分支上跑綠才算併好。' "$P2"
# 紅要看原因（D24）
assert_fixed '確認紅的原因是被測的行為（斷言失敗），不是載入錯誤、語法錯誤或找不到檔案' "$P2"
# 目標已做到的綠要逐條配對、配到的目標測試跑綠才丟來源測試（absorb-green-source-tests D1）
assert_fixed '綠，而且 pane 認為目標分支已經做了同一件事：被併的卡本來就是同一件事，這種綠是常見的。在回覆逐條列出「來源測試 ↔ 目標分支上守同一行為的測試」，把配到的目標測試各跑一次，結果也寫進回覆。' "$P2"
assert_fixed '配到而且跑綠的那條，保留目標的測試，丟掉重複的來源測試。' "$P2"
! grep -qF '在回覆記下這幾個測試與目標分支上守同一行為的測試' "$P2" || fail "目標已做到的綠不能只憑 pane 判斷就丟來源測試"
# 配不上，或配到的目標測試不綠，那條照其他的綠停下改紅
assert_fixed '找不到配對，或配到的目標測試不綠的那條來源測試不丟' "$P2"
assert_fixed '照下一個列點（其他的綠）停下，先改測試讓它在目標分支上紅。' "$P2"
same="$(awk 'index($0, "逐條列出「來源測試") && index($0, "找不到配對") { n++ } END { print n + 0 }' "$P2")"
[ "$same" -eq 1 ] || fail "配對與配不上的處理要寫在同一個列點"
S4="$FX/s4"; awk 'index($0,"### 4. ")==1{on=1;next} on && /^##/{on=0} on' "$REF" > "$S4"
[ "$(grep -c '^- ' "$S4")" -eq 3 ] || fail "第 4 步的結果還是三個列點"
pair_n="$(grep -nF '逐條列出「來源測試' "$S4" | cut -d: -f1)"
other_n="$(grep -nF -- '- 其他的綠' "$S4" | cut -d: -f1)"
[ -n "$pair_n" ] && [ -n "$other_n" ] && [ "$((pair_n + 1))" -eq "$other_n" ] || fail "「下一個列點」要緊接著就是其他的綠"
# git apply 不在允許清單，被拒時開 gate
assert_fixed '`git apply` 不在 autopilot 的允許清單：被拒時開 `type: decision`、`needs: run`、`by: coordinator` 的 gate，建議是那行完整的 `git apply` 指令' "$P2"
# 改過的測試存下、merge 後套回（不被拿掉測試那步洗掉）
assert_fixed 'git diff --output=<scratch>/<來源卡>-fixed.patch -- <測試檔…>' "$P2"
assert_fixed 'git checkout HEAD -- <已有的測試檔…>' "$P2"
assert_fixed 'git apply --3way <scratch>/<來源卡>-fixed.patch' "$P2"
! grep -qF 'git restore' "$P2" || fail "git restore 不在 autopilot 允許清單"
# 順序：套測試 → 存改過的測試 → 拿掉測試 → merge → 套回改過的測試
order="$(awk '
  { if (index($0, "git apply --3way <scratch>/<來源卡>-tests.patch") && !a) a = NR
    if (index($0, "-fixed.patch -- <測試檔") && !s) s = NR
    if (index($0, "git checkout HEAD -- <已有的測試檔") && !c) c = NR
    if (index($0, "再 `git merge <來源 sha>` 套程式與測試") && !m) m = NR
    if (index($0, "git apply --3way <scratch>/<來源卡>-fixed.patch") && !r) r = NR }
  END { print (a && s && c && m && r && a <= s && s <= c && c <= m && m <= r) ? "yes" : "no" }' "$P2")"
assert_eq "$order" yes "順序要是：套測試、存改過的測試、拿掉測試、merge、套回"
order2="$(awk '{ i = index($0, "-fixed.patch -- <測試檔"); j = index($0, "git checkout HEAD -- <已有的測試檔"); if (i && j) print (i < j) ? "yes" : "no" }' "$P2" | grep -c no)"
[ "$order2" -eq 0 ] || fail "存改過的測試要在拿掉測試之前"
# 第 5 步的規則句；最後有紅開 gate 停下（D25）
assert_fixed '一張卡改了欄位的意思或寫法，讀它的地方要在目標卡同一個 task 一起改' "$P2"
assert_fixed '有紅時開 `type: decision` gate 寫出紅的檔與第一行錯誤並停下，不算併好，也不回報做完。' "$P2"

# 例子不引 openspec/ 路徑；沒有實例的段寫「沒有實例」
! grep -qF 'openspec/' "$REF" || fail "absorb-cards.md 的例子不能引 openspec/ 路徑"
S3="$FX/s3"; awk 'index($0,"### 3. ")==1{on=1;next} on && /^##/{on=0} on' "$REF" > "$S3"
S2="$FX/s2"; awk 'index($0,"### 2. ")==1{on=1;next} on && /^##/{on=0} on' "$REF" > "$S2"
grep -qF '例：沒有實例' "$S2" || fail "第 2 段沒有實例要寫「沒有實例」"
grep -qF '例：沒有實例' "$S3" || fail "第 3 段沒有實例要寫「沒有實例」"

# 不是新 skill（反例）
[ ! -e "$OPSX_ROOT/skills/absorb-cards" ] || fail "absorb-cards 不該是 skill"

# 帶 --in-progress 要讀（正例），兩個入口照兩段分工
READ_LINE='Before running `opsx merge-card --in-progress`, Read `../../references/absorb-cards.md` and follow it.'
assert_fixed "$READ_LINE" "$OPSX_ROOT/skills/apply/SKILL.md"
assert_fixed "$READ_LINE" "$OPSX_ROOT/skills/lead/SKILL.md"
assert_fixed 'Do its first part yourself before the command, and once the command has run, hand its second part to the target card'"'"'s pane with `opsx note`; do not do the second part yourself.' "$OPSX_ROOT/skills/lead/SKILL.md"
assert_fixed 'The coordinator does its first part before the command. Its second part arrives in this pane as an `opsx note` once the fold has landed, and is yours: the command moves only the card files, not the source branch'"'"'s code or tests.' "$OPSX_ROOT/skills/apply/SKILL.md"
! grep -qF 'the five steps in that file are yours once the fold lands here' "$OPSX_ROOT/skills/apply/SKILL.md" || fail "apply 不能再叫目標 pane 做五步"
# 只有協調者跑 --in-progress（D23）
assert_fixed 'Only the coordinator runs the fold: this pane cannot pass `--in-progress`, and a fold the user runs leaves nobody to do the reference'"'"'s first part or send its second part here. When the user asks you to fold such a card, neither run it nor ask the user to: hand the request to the coordinator with a `type: decision` gate that names the card to fold into this one, and say in your reply that you handed it on and which gate holds it.' "$OPSX_ROOT/skills/apply/SKILL.md"
# 收到併卡要求要轉給協調者，不只回一句（D67）
! grep -qF 'say that the coordinator runs it' "$OPSX_ROOT/skills/apply/SKILL.md" || fail "apply 不能只回「由協調者跑」而不轉給協調者"
! grep -qF 'the coordinator or the user runs the fold' "$OPSX_ROOT/skills/apply/SKILL.md" || fail "apply 不能再說使用者也可以跑併卡"
# apply 那段要在「When the main change has subs/」之前
a="$(grep -nF -- "$READ_LINE" "$OPSX_ROOT/skills/apply/SKILL.md" | head -1 | cut -d: -f1)"
b="$(grep -nF '## When the main change has subs/' "$OPSX_ROOT/skills/apply/SKILL.md" | head -1 | cut -d: -f1)"
[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || fail "apply 的 Read 要在 When the main change has subs/ 之前"

# 一般併卡不用讀（反例）：explore 步驟 1 併重複卡那段不提這份檔
STEP1="$FX/step1"; grep -F 'Step 1 also checks for a duplicate' "$OPSX_ROOT/skills/explore/SKILL.md" > "$STEP1"
[ -s "$STEP1" ] || fail "explore 少步驟 1 的重複卡段"
! grep -qF 'absorb-cards.md' "$STEP1" || fail "explore 步驟 1 不該要求讀 absorb-cards.md"
