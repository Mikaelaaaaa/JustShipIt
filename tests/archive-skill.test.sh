#!/usr/bin/env bash
# archive skill：搬進 archive 之前要跑 opsx check，擋下還有 ## 併入 項目沒去處的卡（捨棄路徑也一樣）。
# 驗收：openspec/changes/new-auto-merge/specs/card-auto-merge/spec.md「併入項目要有去處」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/archive/SKILL.md"
sec() { awk -v h="$1" 'index($0,h)==1{on=1;print;next} on && /^#{2,3} /{on=0} on' "$SK"; }

S3="$FX/s3"; sec "### 3. Check task completion status" > "$S3"; [ -s "$S3" ] || fail "archive 少步驟 3"
S5="$FX/s5"; sec "### 5. Perform the archive" > "$S5"; [ -s "$S5" ] || fail "archive 少步驟 5"
grep -qF 'opsx check <name>' "$S5" || fail "步驟 5 搬檔前要跑 opsx check <name>"
grep -qF '## 併入' "$S5" || fail "步驟 5 要說明 opsx check 擋的是沒去處的 ## 併入 項目"
grep -qF 'opsx split-out' "$S5" || fail "步驟 5 要說明擋下時用 opsx split-out"
# 依據行不擋 archive，列成提示（coordinate-no-auto-answer design D9）
grep -qF 'A 依據 line (`缺依據`, `依據沒點名原則檔或規格`, `照建議代答，沒有判斷`, `找不到「- D<數字>」或「### D<數字>」寫法的決定`) does not stop archive' "$S5" || fail "步驟 5 要寫依據行不擋 archive"
# 捨棄路徑先寫 outcome: declined，check 才會檢查沒有 tasks.md 的卡
a="$(grep -nF 'outcome: declined' "$S3" | head -1 | cut -d: -f1)"
[ -n "$a" ] || fail "步驟 3 的捨棄路徑要寫 outcome: declined"
# MODIFIED 漏掉的 scenario 先列出等確認（me-20261120-1138-2，specs/archive-scenario-drop-check）
S4="$FX/s4"; sec "### 4. Assess delta spec sync state" > "$S4"; [ -s "$S4" ] || fail "archive 少步驟 4"
grep -qF 'For each requirement under `## MODIFIED Requirements`, compare its `#### Scenario:` titles with those of the requirement of the same name in the main spec. A scenario the main spec has and the delta lacks is dropped at sync, because MODIFIED replaces the whole requirement: list each one as `<requirement> 少了 scenario <title>` in the combined summary.' "$S4" || fail "步驟 4 要逐條比對 MODIFIED 的 scenario 並列出漏掉的"
grep -qF 'When the list is not empty, interactive mode asks whether to add the scenarios back to the delta or drop them on purpose before any sync option; autopilot writes a `type: decision` gate with the list and stops. When it is empty, the prompt options below stay as they are.' "$S4" || fail "步驟 4 要寫漏 scenario 時 interactive 先問、autopilot 開 gate，沒漏照舊"
# autopilot 怎麼判斷要寫明，不然 autopilot 會停在沒人回的 AskUserQuestion（design D15）
grep -qF 'You are in autopilot when the card'"'"'s dispatch mode is `autopilot` (the opsx router line in your context says so) or AskUserQuestion is not available to you.' "$S4" || fail "步驟 4 要寫明怎麼判斷 autopilot"
# 主規格找不到同名需求（例如先 RENAMED）也要列進清單，不默默跳過（design D11）
grep -qF 'A MODIFIED requirement with no requirement of the same name in the main spec (renamed in the same delta, say) is not compared: list it as `<requirement> 在主規格找不到，沒比 scenario` in the same list.' "$S4" || fail "步驟 4 要列出主規格找不到同名的 MODIFIED 需求"
# 選加回由 agent 自己補回 delta 再重比，沒有「少了 scenario」行才出同步選項（design D17、D21）
grep -qF 'When the user picks adding them back, add each listed scenario back to its MODIFIED requirement in the delta yourself, run this step'"'"'s comparison again, and offer the sync options only when no `少了 scenario` line is left.' "$S4" || fail "步驟 4 要寫加回由 agent 補回 delta、重比、沒有少了 scenario 才出同步選項"
# 選故意丟掉就照常給同步選項，不停在步驟 4（design D20）
grep -qF 'When the user picks dropping them on purpose, offer the sync options below as usual.' "$S4" || fail "步驟 4 要寫選故意丟掉就照常給同步選項"
echo ok
