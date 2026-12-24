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
grep -qF 'A scenario the main spec has and the delta lacks is dropped at sync, because MODIFIED replaces the whole requirement' "$S4" || fail "步驟 4 要說明 MODIFIED 漏掉的 scenario 同步時會丟掉"
grep -qF 'When the list is not empty, interactive mode asks whether to add the scenarios back to the delta or drop them on purpose before any sync option; autopilot writes a `type: decision` gate with the list and stops. When it is empty, the prompt options below stay as they are.' "$S4" || fail "步驟 4 要寫漏 scenario 時 interactive 先問、autopilot 開 gate，沒漏照舊"
# autopilot 怎麼判斷要寫明，不然 autopilot 會停在沒人回的 AskUserQuestion（design D15）
grep -qF 'You are in autopilot when the card'"'"'s dispatch mode is `autopilot` (the opsx router line in your context says so) or AskUserQuestion is not available to you.' "$S4" || fail "步驟 4 要寫明怎麼判斷 autopilot"
# 選加回由 agent 自己補回 delta 再重比，沒有「少了 scenario」行才出同步選項（design D17、D21）
grep -qF 'When the user picks adding them back, add each listed scenario back to its MODIFIED requirement in the delta yourself, run this step'"'"'s comparison again, and offer the sync options only when no `少了 scenario` line is left.' "$S4" || fail "步驟 4 要寫加回由 agent 補回 delta、重比、沒有少了 scenario 才出同步選項"
# 選故意丟掉就照常給同步選項，不停在步驟 4（design D20）
grep -qF 'When the user picks dropping them on purpose, offer the sync options below as usual.' "$S4" || fail "步驟 4 要寫選故意丟掉就照常給同步選項"

# 比對改跑 opsx scenario-check，照 RENAMED 對應，不再手比（specs/archive-scenario-drop-check「archive skill 用子指令比」，design D12）
grep -qF 'run `opsx scenario-check <name>` as its own Bash command. It compares the `#### Scenario:` titles of each requirement under `## MODIFIED Requirements` with the requirement of the same name in the main spec, after following the FROM and TO pairs of `## RENAMED Requirements`, and prints one line for each scenario the delta drops.' "$S4" || fail "步驟 4 要改跑 opsx scenario-check 並說明它照 RENAMED 對應"
grep -qF 'List every line it prints in the combined summary as it is.' "$S4" || fail "步驟 4 要照 scenario-check 的輸出列少掉的 scenario"
grep -qF 'A non-zero exit with no line on stdout means the comparison did not run: do not sync or archive; autopilot writes a `type: decision` gate with its stderr and stops, and interactive mode shows the stderr and stops.' "$S4" || fail "步驟 4 要寫 scenario-check 跑不成時怎麼辦"
grep -qF 'compare its `#### Scenario:` titles with those of the requirement of the same name' "$S4" && fail "步驟 4 不能再叫 agent 自己逐條比 scenario"
grep -qF 'is not compared: list it as `<requirement> 在主規格找不到，沒比 scenario`' "$S4" && fail "步驟 4 不能再把改名的需求當成沒比"
# 子殼 spec 只經主殼 specs/ 進主規格，沒抄進主殼的列進摘要、補齊才同步（specs/archive-scenario-drop-check「archive skill 寫明子殼 spec 怎麼進主規格」）
grep -qF 'Sub-change specs under `subs/<sub>/specs/` reach the main specs only through the main shell'"'"'s `specs/`, because `openspec archive` syncs only the main shell.' "$S4" || fail "步驟 4 要寫子殼 spec 只經主殼 specs/ 進主規格"
grep -qF '`opsx scenario-check <name>` also prints a `沒抄進主殼` line for each sub-change requirement or scenario title missing from the main shell'"'"'s `specs/`, so run it when the card has `subs/` even if the main shell has no `specs/`. List those lines in the combined summary as they are.' "$S4" || fail "步驟 4 要寫 scenario-check 印沒抄進主殼的行並列進摘要"
grep -qF 'When a line starting with `subs/` is listed, interactive mode asks whether to copy them into the main shell'"'"'s `specs/` or leave them out of the main specs on purpose (`刻意不收進主規格：照樣歸檔`) before any sync option; autopilot writes a `type: decision` gate whose id is the line `opsx scenario-check <name> --subs-gate` prints, with those lines and the same two options, copies nothing, and stops.' "$S4" || fail "步驟 4 要寫沒抄進主殼時先問抄進或刻意不收（design D8）"
grep -qF 'When the user picks copying them, copy each listed requirement or scenario from the sub-change spec into the main shell'"'"'s `specs/` yourself, and for a `子殼拿掉了，主殼 specs/<capability> 還留著` line delete that requirement from the main shell'"'"'s `specs/` instead, and for a `疊的順序照目錄名猜` line add the listed sub-changes to the `changes[]` of this card'"'"'s PR in `openspec/workplan.yaml`; then run this step'"'"'s comparison again, and offer the sync options only when no line starting with `subs/` is left. When the user picks leaving them out, record the choice in the card'"'"'s `gates.md` as an answered `type: decision` gate under that same id, with `answer: 刻意不收進主規格：照樣歸檔`, so that `opsx check` in step 5 stops listing them, then offer the sync options below as usual.' "$S4" || fail "步驟 4 要寫選抄進才抄、「還留著」行從主殼刪掉、選刻意不收照常同步（design D8、D11）"
# 反向守門看語意不看舊句子：子殼段的 autopilot 句要說不抄，改寫措辭也守得住（design D8）
AP="$(grep -oE 'autopilot [^.]*' "$S4" | grep -F -- '--subs-gate')"
[ -n "$AP" ] || fail "步驟 4 子殼段要有 autopilot 句"
printf '%s' "$AP" | grep -qF 'copies nothing' || fail "步驟 4 子殼段 autopilot 不能抄: $AP"
# 記 scenario-subs 題跟協調者同一套輪次，答案才落在協調者認得的那一題（design D15）
grep -qF 'that same id means its first round: when `gates.md` already has an answered gate under the id, use `<id>-r2`, then `<id>-r3` and so on, up to the first round that is not in `gates.md` yet or is still open, the same rounds `opsx coordinate` uses. When that round is still open, autopilot writes nothing and stops, and interactive mode records the choice as that gate'"'"'s answer.' "$S4" || fail "步驟 4 要寫記題跟協調者同一套輪次（design D15）"
# 沒有 delta specs 也沒有 subs/ 才不提示同步（design D9）
grep -qF 'Check for delta specs at `openspec/changes/<name>/specs/` and sub-change specs at `openspec/changes/<name>/subs/*/specs/`. If neither exists, proceed without sync prompt.' "$S4" || fail "步驟 4 第一句要把 subs/ 算進去（design D9）"

# forge 呼叫各自一個 Bash 指令（specs/skill-text-fixes「archive skill 寫了這句」）
S0="$FX/s0"; sec "### 0. Workplan Health Check" > "$S0"; [ -s "$S0" ] || fail "archive 少步驟 0"
grep -qF 'Run each `glab` and `gh` call as 自成一個 Bash 指令, never chained with `cd … &&`, `;`, `|` or `$(…)`: the sandbox exclusions are the patterns `glab mr *` and `gh pr *`, and a chained command does not match them, stays inside the sandbox and fails with `x509 … OSStatus -26276`.' "$S0" || fail "步驟 0 要寫 gh／glab 呼叫各自一個 Bash 指令"
# 反例：pr 與 babysit 原有的同一句不動
grep -qF 'Run every `opsx mr-update`, `glab` and `gh` call here, in step 4b and in step 5 as its own Bash command, never chained with `;`, `&&`, `||`, `|`, `$(…)` or a trailing `echo exit=$?`' "$OPSX_ROOT/skills/pr/SKILL.md" || fail "pr skill 的同一句要還在"
grep -qF 'Run each `glab` call as its own Bash command, never chained with `;`, `&&`, `||`, `|` or `$(…)`' "$OPSX_ROOT/skills/babysit/SKILL.md" || fail "babysit skill 的 glab 那句要還在"
grep -qF 'Run each `gh` call as its own Bash command, never chained with `;`, `&&`, `||`, `|`, `$(…)` or a trailing `echo exit=$?`' "$OPSX_ROOT/skills/babysit/SKILL.md" || fail "babysit skill 的 gh 那句要還在"
echo ok
