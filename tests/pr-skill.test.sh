#!/usr/bin/env bash
# skills/pr：開好 MR 之後邏輯表只產一次、違反規格或 design 的列在本卡修、待決定的列列給使用者、停在等你審。
# skill 是文字，只能檢查 skill 寫了什麼；agent 守不守由 eval 驗。對應 openspec/changes/map-once-at-mr/specs 的 user-review-stage、review-logic-map。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/pr/SKILL.md"
assert_file "$SK"

assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
assert_not_fixed() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $(basename "$2")"; }

step() { awk -v a="^$1\\\\. " -v b="^$2\\\\. " '$0~a{on=1} $0~b{on=0} on' "$SK"; }
STEP="$FX/step5c"; step 5c 6 > "$STEP"
HAND="$FX/step6"; awk '/^6\. /{on=1} /^## Guardrails/{on=0} on' "$SK" > "$HAND"
MAP="$OPSX_ROOT/skills/pr/references/logic-map.md"
assert_file "$MAP"
for f in "$STEP" "$HAND"; do [ -s "$f" ] || fail "skills/pr/SKILL.md 沒有 $(basename "$f")"; done
part() { awk -v h="## $1" '$0==h{on=1;next} /^## /{on=0} on' "$MAP"; }
part 'Build the map' > "$FX/build"; part 'When it fails' > "$FX/failed"; part 'Handle the rows' > "$FX/rows"; part 'What the marks mean' > "$FX/marks"
for f in build failed rows marks; do [ -s "$FX/$f" ] || fail "references/logic-map.md 缺 $f 段"; done

# --- 邏輯表在開好 MR 之後產一次 ---
assert_fixed 'After the MR URL is in report.md, `Read references/logic-map.md` and follow it' "$STEP"
assert_fixed 'build nothing, however far the head has moved since' "$STEP"
# step 5c 與 references/logic-map.md 的例外要一致：使用者還沒審過、logic-map.md 不見了就重產
assert_fixed 'a card the user has not approved yet whose logic-map.md is gone from its directory' "$STEP"
assert_fixed 'a card the user has not approved yet whose logic-map.md is gone from its directory' "$FX/build"
assert_fixed 'Skip this section when the line under `## 邏輯表` in report.md is `openspec/changes/<slug>/logic-map.md · <sha>` for this card, whatever the sha, or starts with `skip：`.' "$FX/build"
assert_fixed 'Run no map check here' "$SK"
# 上一個 pane 停在開 MR 與產表之間：直接補產
assert_fixed 'When nothing is left to push and `## 邏輯表` has no finished line' "$SK"
# 舊的重產與待決定 gate 寫法不能回來
for k in 'step 1b' 'logic-map-undecided' '**Logic map, must fix**' 'Logic map gate answered'; do assert_not_fixed "$k" "$SK"; assert_not_fixed "$k" "$MAP"; done

# --- 產表的 prompt：五行，卡有 spec: 多一行，mr-ref 印出編號再多一行 mr:；sentinel 在派之前 ---
python3 -I - "$FX/build" <<'PY' || fail "產表的 prompt 區塊不對，或順序不對"
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
order = ["git fetch <remote> main", "opsx map-range", "opsx spec-paths", "opsx mr-ref <slug> --repo <main checkout>", "Write the sentinel file `logic-map.started`", "Spawn one fresh subagent"]
pos = [text.index(k) for k in order]
if pos != sorted(pos):
    sys.exit("順序：%r" % pos)
blocks = [b for b in re.findall(r"```\n(.*?)```", text, re.S) if b.lstrip().startswith("repo: ")]
if len(blocks) != 1:
    sys.exit("找不到 prompt 區塊")
lines = [l.strip() for l in blocks[0].strip().splitlines()]
want = ["repo: ", "range: <the line `opsx map-range <slug> --repo <main checkout>` printed>", "output: <map path>", "design: <absolute path of", "spec: <only when", "mr: <only when `opsx mr-ref` printed a line: that line>", "Load "]
if len(lines) != 7 or not all(l.startswith(w) for l, w in zip(lines, want)) or "logic-map/SKILL.md" not in lines[6]:
    sys.exit("prompt：%r" % lines)
PY
assert_not_fixed 'the prompt is five lines' "$FX/build"
# logic-map-mr-number-source R1.1：mr-ref 不在 spec: 的條件裡，沒有 spec: 的卡也要跑
assert_fixed 'Whether or not the card has `spec:`, run `opsx mr-ref <slug> --repo <main checkout>` as its own Bash call.' "$FX/build"
# logic-map-mr-number-source D2：mr-ref 印空時不寫 mr: 行，產表照常
assert_fixed 'When `opsx mr-ref` printed nothing, leave the `mr:` line out and build the map anyway: a missing MR number is not a failure.' "$FX/build"
for k in 'Without `spec:`, leave that line out.' 'no proposal, report, tasks, explore, grill, conversation, PR title or description' \
  'Never fall back to the `<remote>/main` already on disk' 'Never fall back to `<remote>/<target branch>...HEAD`' 'opsx target-branch <slug>' 'spawn nothing and fail with `產表失敗：規格讀不到 <path>`' \
  'openspec/changes/<slug>/logic-map.md · <head sha 前 7 碼>'; do
  assert_fixed "$k" "$FX/build"
done
# map-range-weekly-branch：範圍的基準是卡的目標分支（opsx target-branch），不寫死 main
assert_not_fixed '<remote>/main...HEAD' "$FX/build"
# R1.1：目標分支由 map-range 自己 fetch，step 1 不只講 stale main
assert_fixed '`opsx map-range` fetches the target branch itself' "$FX/build"

# --- 產表失敗停在 gate（Examples 每列）、答完怎麼接 ---
row() { grep -F -- "$1" "$FX/failed" > "$FX/row"; [ -s "$FX/row" ] || fail "失敗段缺：$1"; shift; for k in "$@"; do assert_fixed "$k" "$FX/row"; done; }
row '- `產表失敗：fetch 失敗`:' '`type: decision` with `needs: run`' 'git -C <absolute path of this checkout> fetch <remote> main'
row '- `產表失敗：無 Agent 工具`:' '`派一個 claude pane 重產 (Recommended)` | `這張不要表，直接放行`'
row '- `產表失敗：規格讀不到 <path>`:' '`修 inbox.md 的 spec: 再重跑 (Recommended)` | `這張不要表，直接放行`'
row '- any other `產表失敗：<reason>`:' '`重跑產表 (Recommended)` | `這張不要表，直接放行`'
row '- fetch gate:' 'git rev-parse --git-path FETCH_HEAD' '`opened_at`' 'skip step 1' 'FETCH_HEAD 不存在'
row '- 這張不要表，直接放行:' '`skip：使用者放行（logic-map-failed-<n>）`' 'Only the user waives a map'
for k in 'never build the map in this session' 'does not exist or is not newer than `logic-map.started`' 'Never drop the `spec:` line and spawn again' \
  'one more than the largest number among the `## logic-map-failed-<n>` gates' 'The card stays at pr'; do
  assert_fixed "$k" "$FX/failed"
done
assert_fixed 'When the map failed, its gate is open: stop here and do not go on to step 6.' "$STEP"

# --- 表上的列：先判範圍，違反規格或 design 的讀過程式在本卡修，待決定的不開 gate ---
for k in 'is 範圍外: open a card for it' 'Read the code at the 位置' 'the decision was made already, so nobody is asked' 'continue to `/opsx-workflow:apply <slug>`' \
  'Open no gate. Leave the row as it is and list it in the message to the user' 'When the code does not contradict it, do not fix anything'; do
  assert_fixed "$k" "$FX/rows"
done
for k in '` · 已修 <sha>`' '` · 已裁 D<n>`' '` · 開卡 <slug>`'; do assert_fixed "$k" "$FX/marks"; done
assert_fixed 'Nothing may follow the mark in the cell' "$FX/marks"
assert_fixed 'append ` · 已修 <sha>` to the 決定 cell of every row whose task is now checked' "$STEP"

# --- 給使用者審的訊息：六樣寫齊，CI 五種寫法，沒有待裁也要說；停下不接 babysit ---
for k in '<MR 網址>' '邏輯表：' '這支改了什麼' '要你裁的' '確認時看到的其他 bug' 'review 留下的建議' '`沒有要你裁的項目`' \
  'CI 還在跑' 'CI 紅，and the red jobs' 'CI 綠' '沒有 CI，and the result of this card'"'"'s related tests' 'CI 狀態查不到，and the error' \
  'under `## 給使用者審` in report.md' 'Red CI is reported, not fixed' 'Open no gate and do not continue to `/opsx-workflow:babysit <slug>`'; do
  assert_fixed "$k" "$HAND"
done
# --- logic-map-own-diff-rebuild specs/user-review-stage「交審訊息列出邏輯表沒涵蓋的改動」 ---
# 交審訊息列出表沒涵蓋的改動：寫訊息前單獨跑 --from-map，列出檔就加「邏輯表停在」一段，照業務一項一行，不重產表
assert_fixed 'Before you write the message, run `opsx post-review <slug> --from-map --repo <main checkout>` from this checkout as its own Bash command.' "$HAND"
assert_fixed '邏輯表停在 <sha>，之後改了：' "$HAND"
# R1.3：讀 diff 排除 main 帶進來的改動，不用兩點 git diff
assert_fixed 'When it lists files, read what the card changed in them (`git log -p --no-merges <map sha>..HEAD ^<remote>/main -- <file>`, and `git show --remerge-diff <merge>` for a conflict) and add the part that starts `邏輯表停在 <sha>，之後改了：`, with one line per change in business language.' "$HAND"
assert_not_fixed 'git diff <map sha>..HEAD' "$HAND"
assert_fixed 'Do not rebuild the map for these changes, and leave the `## 邏輯表` line as it is.' "$HAND"
[ "$(grep -nF 'opsx post-review <slug> --from-map' "$SK" | head -1 | cut -d: -f1)" -lt "$(grep -nF '<MR 網址>' "$SK" | head -1 | cut -d: -f1)" ] || fail "--from-map 要在訊息樣板之前跑"
# 表之後沒有改動就不加這一段
assert_fixed 'When it lists nothing, leave that part out.' "$HAND"
# 算不出改動就停下：decision gate 附 stderr，不寫 ## 給使用者審
assert_fixed 'A non-zero exit is not "nothing changed": write a `type: decision` gate with its stderr and stop, and do not write `## 給使用者審`.' "$HAND"
# references/logic-map.md 開頭指向這一步，HEAD 往前走仍不重產
assert_fixed 'What the card changed between the map'"'"'s sha and the version handed to the user is listed in the message of `/opsx-workflow:pr` step 6, from `opsx post-review <slug> --from-map`, not by a new map.' "$MAP"
assert_fixed 'nobody builds it again when the head moves' "$MAP"

# --- logic-map-own-diff-rebuild specs/user-review-stage「交審訊息列出過期的實跑」「沒有過期的實跑不加這一段」---
assert_fixed '不算數的實跑（要重跑嗎？回「重跑」或「不用」）' "$HAND"
assert_fixed '- <實跑的 sha> · <涵蓋的檔> · <過期標的 sha> 之後改過，沒重跑' "$HAND"
assert_fixed 'List under 不算數的實跑 every line under `## 實跑` in report.md that ends with `過期（…）`, one line each, and ask whether to rerun them.' "$HAND"
# R1.5（design D5）：MR 開了不再進 review，交審前自己搬子行、標過期
assert_fixed 'Before you write the message, bring `## 實跑` up to date yourself, since the card does not go back to review once the MR is open: copy the `實跑：` sub-lines of tasks.md into it and mark the stale lines exactly as the **Real runs gone stale** bullet of `../review/SKILL.md` Step 4 says.' "$HAND"
assert_not_fixed "The review's confirm pass marked them" "$HAND"
# R3.1（design D9）：第二次交審不把已在報告裡的實跑再搬一次
assert_fixed 'Copy only a sub-line that is not already under `## 實跑`, by the same rule as Step 5 of `../review/SKILL.md`: same sha and same covered files, the result and a trailing ` · 過期（…）` or ` · 不重跑` mark not compared, a sha inside a ` · 過期（…）` mark not counted.' "$HAND"
# 回過「不用」的、以及同一組涵蓋檔有較新沒過期實跑的舊行，不列
assert_fixed 'Leave out a line that ends with ` · 不重跑`, and a stale line whose covered files are all covered by a newer line that is not stale.' "$HAND"
# 「較新」用祖先關係判斷
assert_fixed 'A line is newer when its run sha descends from the other line'"'"'s (`git merge-base --is-ancestor <older sha> <newer sha>` exits 0).' "$HAND"
assert_fixed 'When nothing is left to list, or report.md has no `## 實跑`, leave that part out.' "$HAND"
# 使用者的兩種回答
assert_fixed 'When the user answers 「不用」, append ` · 不重跑` to the end of every line listed.' "$HAND"
assert_fixed 'When the user answers 「重跑」, add one task per listed line to a new `## R<k>. 實跑重跑` group in tasks.md, numbered after the largest `## R<k>.` group already there, with `驗收：` naming the run and `測試：無 · 實跑`, and continue to `/opsx-workflow:apply <slug>`.' "$HAND"
[ "$(grep -nF 'bring `## 實跑` up to date yourself' "$SK" | head -1 | cut -d: -f1)" -gt "$(grep -nF '不算數的實跑（要重跑嗎' "$SK" | head -1 | cut -d: -f1)" ] || fail "搬實跑的規則寫在訊息樣板之後的說明段"

# 審的是哪個版本要寫在訊息裡；推之前先拿掉舊訊息，斷在半路的卡才會回 pr，不會停在等你審
assert_fixed "審的版本：<MR head sha 前 7 碼>" "$HAND"
assert_fixed "While the user has not approved this MR, delete the \`## 給使用者審\` section from report.md before the push" "$SK"
# feature session 寫完訊息接下一張
assert_fixed "in a feature session, run \`opsx next\`" "$HAND"
assert_fixed 'nobody touches the MR, not for CI, not for a conflict, until the user has approved it with `opsx approve`' "$SK"
assert_fixed 'Never run `opsx approve` or write `審過：` yourself.' "$SK"

# 開 MR 時附代決清單（board-column-owners D7）：步 3 的 Reviewer notes 列協調者代答的 gate，來源跟可以合併通知的代決行同一份
S3="$FX/step3"
awk '/^3\. /{on=1} /^4\. /{on=0} on' "$SK" > "$S3"
[ -s "$S3" ] || fail "skills/pr/SKILL.md 沒有步 3"
assert_fixed '代決 list' "$S3"
assert_fixed '`<gate id> <題目> → <答案>`' "$S3"
assert_fixed 'whose who column is 協調者 and whose text starts with `自動採用：`' "$S3"
assert_fixed 'an answer that starts with 「協調者判斷：」 is kept whole, 依據 included' "$S3"
assert_fixed 'drop the old 「協調者代決，照建議：」 or 「照建議：」 prefix and the 「（套用 ponytail 原則：最小改動、不加沒人要的東西）」 tail' "$S3"
assert_fixed '`subs/<子>/decisions.tsv`' "$S3"
# 協調者在 pane 回 AskUserQuestion 後 opsx log 的列也列（coordinate-no-auto-answer design D12）
assert_fixed 'the rows whose who column is `coordinator` and whose text contains 「 → 協調者判斷：」, each written `pane <text>`' "$S3"
assert_fixed 'except a row that starts 「補依據 <gate id> 」, which replaces that gate'"'"'s answer with the text after 「 → 」' "$S3"
assert_fixed '`代決：無`' "$S3"
# lead 依 rules.md 答掉的 gate 也列（D21）
assert_fixed 'whose text starts with `依使用者既定規則：`' "$S3"
# 同一個殼同一個 gate id 只列一筆、答案取最後一列；gates.md 對不到題目的不列（proxy-list-dedup D3）
assert_fixed 'one line per gate id within a shell' "$S3"
assert_fixed 'the last row wins' "$S3"
assert_fixed 'no `問題:` line' "$S3"

# 推之前先合 main（drive-hand-back-ci-conflict）：步 1c 合主 remote 的 main、跑相關測試，紅就不推；不用 rebase、不 force push
S1B="$FX/step1c"
awk '/^1c\. /{on=1} /^2\. /{on=0} on' "$SK" > "$S1B"
[ -s "$S1B" ] || fail "skills/pr/SKILL.md 沒有步 1c"
# map-range-weekly-branch R1.4：合的是新 MR 要開去的目標分支，不寫死 main
assert_fixed 'opsx target-branch <slug> --repo <main checkout>' "$S1B"
assert_fixed 'git fetch <primary remote> +refs/heads/<target>:refs/remotes/<primary remote>/<target>' "$S1B"
assert_fixed 'git merge <primary remote>/<target>' "$S1B"
assert_not_fixed 'git merge <primary remote>/main' "$S1B"
# D12：target-branch 或目標分支 fetch 失敗時寫 gate 停，不 merge 本機的 ref、不 push
assert_fixed 'When `opsx target-branch` exits non-zero or that fetch fails' "$S1B"
assert_fixed 'write a `type: decision` gate with its stderr pasted in and stop: do not merge the local' "$S1B"
S4="$FX/step4"; awk '/^4\. /{on=1} /^4b\. /{on=0} on' "$SK" > "$S4"
[ -s "$S4" ] || fail "skills/pr/SKILL.md 沒有步 4"
assert_not_fixed 'from the current branch to main' "$S4"
# D10：新 MR 開到 opsx target-branch 印的分支，跟 1c merge 的同一條
assert_fixed 'from the current branch to the branch `opsx target-branch <slug>` prints' "$S4"
assert_fixed 'the same branch step 4 opens the MR to' "$S1B"
assert_not_fixed 'the newest `YYMMW[1-5]` weekly branch on the remote, else `main`, the branch step 4 opens the MR to' "$S1B"
assert_fixed "related tests" "$S1B"
assert_fixed 'do not push' "$S1B"
assert_fixed 'never rebase, never force push' "$S1B"
! grep -qE 'git rebase|push --force|push -f' "$S1B" || fail "步 1c 不能有 rebase 或 force push 指令"
# pr-confirm-routing-and-map-reuse D5：相關測試前景跑、帶 timeout，不放背景（背景輸出不進測試紀錄）
assert_fixed 'Run them in the foreground with `timeout: 600000` on the Bash call' "$S1B"
assert_fixed 'never with `run_in_background`: background output never reaches the test record the Stop hook reads' "$S1B"
# R1.1：超過 600 秒的出路，照 apply 步 8：分多次呼叫；單一檔超過就開 needs: run gate、答覆貼回輸出
assert_fixed 'splitting the files over several calls when one would run longer' "$S1B"
assert_fixed 'A single file that runs longer than 600 seconds gets a `needs: run` gate whose answer carries the pasted output' "$S1B"

# pr-confirm-routing-and-map-reuse D2：待修還有項目時，下一站跟 review Step 0 同一條，看 R task 勾了沒
WHERE="$FX/where"; awk '/^## Where you are/{on=1;next} /^## /{on=0} on' "$SK" > "$WHERE"
[ -s "$WHERE" ] || fail "skills/pr/SKILL.md 沒有 Where you are"
assert_fixed 'when an item'"'"'s `R` task in tasks.md is still unchecked, say `/opsx-workflow:apply <slug>` comes first' "$WHERE"
assert_fixed 'when every `R` task is checked, say `/opsx-workflow:review <slug>` comes first, for its confirm pass' "$WHERE"
assert_not_fixed 'If report.md still lists items under `待修（範圍內）`, stop and say `/opsx-workflow:apply <slug>` comes first' "$WHERE"

# pr-confirm-routing-and-map-reuse D3：## 邏輯表 那一行不見、logic-map.md 還在且比 started 新：補回那一行，不重產
assert_fixed 'When the line under `## 邏輯表` is missing but logic-map.md is still in the card'"'"'s directory' "$FX/build"
# R1.2：sentinel 要存在、是 40 碼 sha，比 logic-map.md 舊，而且沒有 open 的 logic-map-failed gate
assert_fixed '`logic-map.started` exists and holds a full 40-character sha, logic-map.md is newer than it, and no `logic-map-failed-<n>` gate is open' "$FX/build"
assert_fixed 'write the line back as `openspec/changes/<slug>/logic-map.md · <the first 7 characters of the sha in logic-map.started>` and skip the rest of this section' "$FX/build"
assert_fixed 'Do not build the map again' "$FX/build"
# 檔案不見、sentinel 不見或不是 sha 時照舊重產
assert_fixed 'When any of these fails, a missing or empty sentinel included, build the map as below.' "$FX/build"
assert_not_fixed 'When either condition fails' "$FX/build"

# pr-confirm-routing-and-map-reuse D8：派產表 subagent 之前，已接受的 Consider 補成 design.md 的 D
# R1.3：· 接受 後可接一個全形註記；用 Consider 全文判斷補過沒，不看 file:line
assert_fixed 'whose line ends with `· 接受`, alone or followed by one full-width `（…）` note, add a D to design.md unless a D already quotes that item'"'"'s full text' "$FX/build"
assert_fixed 'Compare by the full text, not by file:line' "$FX/build"
assert_not_fixed 'cites by its file:line yet' "$FX/build"
# R1.4：D 寫成決定、理由寫誰標的、有依據行；查不到是使用者就寫協調者代決
assert_fixed 'report.md Consider 已標接受：<the item'"'"'s full text>' "$FX/build"
assert_fixed '`依據：規格 report.md「Consider」——<使用者|協調者>標接受`' "$FX/build"
assert_fixed 'Write 使用者 only when decisions.tsv shows the user added the mark; otherwise write it as 協調者代決' "$FX/build"
assert_fixed 'An item that ends with `· 開卡 <slug>`, or carries no mark, adds nothing to design.md.' "$FX/build"
[ "$(grep -nF 'report.md Consider 已標接受' "$MAP" | head -1 | cut -d: -f1)" -lt "$(grep -nF 'Spawn one fresh subagent' "$MAP" | head -1 | cut -d: -f1)" ] || fail "補 D 要在派產表 subagent 之前"

# 步 1c 只在開新 MR 時合主線；步 5 不跑全套、不寫全套行，留到審過後的 babysit
assert_fixed 'Only when this run opens a new MR.' "$S1B"
S5="$FX/step5"; step 5 5b > "$S5"
assert_fixed 'Write no `全套：` line and do not run the whole suite.' "$S5"
assert_fixed '`../babysit/SKILL.md` step 6b runs it once after the approval' "$S5"
# 後續 MR：舊 MR 的審過記號改名，不能當成新 MR 審過
assert_fixed 'Rewrite that old MR'"'"'s `審過：` line as `舊審過：` and its `審後：` line as `舊審後：`' "$S5"

# --- board-driven-automation/subs/pr-text specs/opsx-pr、specs/pr-logic-map ---
grep -E '^4\. ' "$SK" > "$FX/s4"; grep -E '^5\. ' "$SK" > "$FX/s5"; grep -E '^1b\. ' "$SK" > "$FX/s1b"
awk '/^5\. /{on=1} /^5b\. /{on=0} on' "$SK" > "$FX/s5all"
# Scenario：協調者代跑後 MR 已開；查不到 MR
assert_fixed 'When a gate for opening the MR is answered, look the MR up yourself with `glab mr list --source-branch <branch> --output json` or `gh pr list --head <branch>`' "$FX/s5all"
assert_fixed 'when none is open, write another gate with the query'"'"'s output and do not write report.md. Never wait for someone to paste the URL.' "$FX/s5all"
# Scenario：sandbox 寫不了 .git/config；遠端拒收
assert_fixed 'When it fails because it cannot write `.git/config` (`could not lock config file` or `Operation not permitted`), run `git push <remote> <branch>` once without `-u` and go on by its exit code; any other error is a failed push.' "$FX/s4"
# Scenario：讀 MR 狀態；短寫法殘留
assert_fixed 'glab mr view <iid> --output json' "$SK"
assert_not_fixed '-F json' "$SK"
assert_not_fixed '-F json' "$OPSX_ROOT/skills/babysit/SKILL.md"
# Scenario：要開 MR 的 mr: none 卡；push 後才刪
assert_fixed '刪掉 workplan 這個 PR 的 `mr: none` line before the step 4 push' "$FX/s1b"
assert_not_fixed 'in the same run, 刪掉' "$FX/s1b"
# Scenario：MR 狀態決定更新或開新（Examples 每一列）；closed／locked 是人關的，開 gate 問，不自動開新 MR（D85）
assert_fixed 'When report.md already has an MR URL, read the MR'"'"'s state again right before the push, as Where you are says: `opened` pushes and updates the description by step 4b; `merged` opens a new MR by step 4 with `--title`; `closed` or `locked` writes the gate Where you are names and stops without pushing; a state that cannot be read stops without pushing.' "$FX/s4"
assert_fixed 'If it is closed or locked (`CLOSED`, `closed` or `locked`), someone closed it on purpose: push nothing and open no MR; write a `type: decision` gate that names the MR and its state and asks whether to reopen it or open a new MR, and stop.' "$SK"
assert_not_fixed '`merged`, `closed` or `locked` opens a new MR' "$SK"

# --- data-migration-ring3-gate ①（specs/skill-text-fixes「pr skill 與 dev playbook 寫了」，design D15）：開 MR 前的步驟寫唯讀計數 ---
grep -E '^1d\. ' "$SK" > "$FX/s1d"; [ -s "$FX/s1d" ] || fail "skills/pr/SKILL.md 沒有步 1d"
assert_fixed 'A migration with a RAISE guard check, or one that deletes or updates existing rows, needs dev／prod 唯讀計數 before the MR opens' "$FX/s1d"
assert_fixed 'without both counts the MR does not open: write a `type: decision` gate with `needs: run`' "$FX/s1d"
# 反例：只加欄位、不碰既有資料的 migration 不用計數
assert_fixed 'A migration that only adds a column or a table and touches no existing data needs no count.' "$FX/s1d"
# 在 push 開 MR 的步 4 之前
[ "$(grep -nE '^1d\. ' "$SK" | cut -d: -f1)" -lt "$(grep -nE '^4\. ' "$SK" | cut -d: -f1)" ] || fail "步 1d 要在步 4 之前"
