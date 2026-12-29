#!/usr/bin/env bash
# babysit 遇到衝突與 stale base 自己把 main 合進 PR 分支解，只有語意矛盾才開 gate。
# 對應 babysit-merge-main 的 specs/babysit-conflict-resolve。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SKILL="$OPSX_ROOT/skills/babysit/SKILL.md"
assert_file "$SKILL"
# 每一步在 SKILL.md 裡是一行，拆成單獨的檔案，斷言才落在對的那一步
grep '^1\. ' "$SKILL" > "$FX/step1"
grep '^5\. ' "$SKILL" > "$FX/step5"
grep '^7\. ' "$SKILL" > "$FX/step7"
grep '^10\. ' "$SKILL" > "$FX/step10"

# 衝突自己合 main 解
assert_grep "git fetch <remote>" "$FX/step5"
assert_grep "git merge <remote>/main" "$FX/step5"
# 只有 check 合 main；threads-only 照步 1 什麼都不動
assert_grep "In \`check\` mode, resolve a conflict yourself" "$FX/step5"
assert_grep "in \`threads-only\` mode, report the conflict and leave the branch alone" "$FX/step5"
# gitlab 為主的 repo 裡 origin 只是鏡像，remote 照 pr 步 1 選
assert_not_grep "origin/main" "$FX/step5"
assert_grep "the way the \`pr\` skill's step 1 does" "$FX/step5"
assert_grep "\`gitlab\` in Acmecorp-AI and Acmecorp-Infrastructure, where \`origin\` is only a mirror" "$FX/step5"
assert_not_grep "report rather than resolve" "$SKILL"
assert_not_grep "Say which branch needs the rebase" "$SKILL"
assert_grep "commits and pushes" "$FX/step1"
# 步 4 不 rebase、不 force-push 保留
assert_grep "No base retarget, rebase, stack-wide submit, or force-push" "$SKILL"

# 禁止整檔取一邊
assert_grep "hunk by hunk" "$FX/step5"
assert_grep "Never settle a file with \`git checkout --ours\` or \`git checkout --theirs\`" "$FX/step5"

# 合併收尾不開編輯器，只在有衝突時收尾；沒衝突時 git merge 已經自己 commit
assert_grep "When git reports a conflict, resolve the conflict markers hunk by hunk" "$FX/step5"
assert_grep "stage each resolved file by name and finish the merge with \`git commit --no-edit\`" "$FX/step5"
assert_grep "when git reports no conflict, the merge has already committed itself and there is nothing to finish" "$FX/step5"

# 推送：有 upstream 不帶參數，沒有就 -u；沒授權寫 gate；UNKNOWN 照實回報不輪詢
assert_grep "\`git push\` when the branch has an upstream" "$FX/step5"
assert_grep "\`git push -u <remote> <branch>\` when it has none" "$FX/step5"
assert_grep "A push without a grant is a level-two action, so write a gate for it" "$FX/step5"
assert_grep "when GitHub reports mergeable as \`UNKNOWN\` right after the push, report it as it is and do not poll" "$FX/step5"

# 語意矛盾才開 gate
assert_grep "only when the two sides contradict each other" "$FX/step5"

# 合併後轉紅：只補合併本身弄紅的；main 上也紅、相依套件或環境的錯、補不綠都寫 gate
assert_grep "first run the failing test on \`<remote>/main\` alone" "$FX/step5"
# 在 main 上怎麼跑紅檔指向 6b，接在上一句後面，不在步驟 5 另抄 stash 步驟；只看錯誤訊息像不算（babysit-step5-main-red-run D1）
# 指向句緊接在對齊 commit 那句之後，不用代名詞：搬到步驟 5 後段這條要紅
assert_grep "first run the failing test on \`<remote>/main\` alone.*the test that is already red)\. Run the failing test on \`<remote>/main\` the way step 6b runs a red file there" "$FX/step5"
assert_grep "the gate step 6b writes when the file cannot run on \`<remote>/main\` here" "$FX/step5"
# 6b 的 gate 照 6b 讀答案；步驟 5 自己「exit 0 算綠」不套在它身上，開著時合併 commit 不推
assert_grep "how step 6b reads that gate's answer, with \`<sha7>\` here the first 7 characters of \`git rev-parse HEAD\`" "$FX/step5"
assert_grep "The rule above that an answer with exit 0 counts as green does not apply to that gate" "$FX/step5"
assert_grep "while it is open the merge commit stays local and unpushed" "$FX/step5"
assert_grep "A test whose error text only looks like one seen on main, without having run on \`<remote>/main\`, does not count as red on \`<remote>/main\`, and it still blocks the push" "$FX/step5"
assert_not_grep "without CI it still blocks the push" "$FX/step5"
assert_not_grep "Run it there" "$FX/step5"
assert_not_grep "stash" "$FX/step5"
assert_grep "only a failure the merge itself caused gets aligning commits on the branch, each with red-first evidence" "$FX/step5"
assert_grep "When the test also fails on \`<remote>/main\`, when the failure comes from a dependency or the environment, or when the checks are still red after aligning, write a gate" "$FX/step5"
assert_grep "the merge commit stays local and unpushed" "$FX/step5"
# 有衝突跟沒衝突兩條路都要推送前檢查綠才推
assert_grep "Whether or not git reported a conflict, push only when the pre-push checks are green" "$FX/step5"
assert_not_grep "push only when the full suite is green" "$FX/step5"

# 推送前檢查看有沒有 CI：有 CI 相關測試加 typecheck／build、全套交 CI；沒 CI 跑全套
assert_grep "the way \`../review/SKILL.md\` decides it" "$FX/step5"
# 有 CI 那一段要連成一句：typecheck 被搬到沒 CI 那段時這條要紅
assert_grep "with CI, run the related tests[^;]*plus the repo's typecheck or build[^;]*SKIPPED when none of these exists, and leave the full suite to CI; without CI, run the full suite" "$FX/step5"
# 相關測試只算本分支動到的、解衝突與對齊時改的，加 tasks.md 列的；main 帶進來沒碰的不算（D11）
assert_grep "the tests of the files this branch changes against \`<remote>/main\`, of the files whose conflicts you resolved and of the files you changed while aligning, plus the test files the card's tasks.md names, not the files main brought in that this branch never touched" "$FX/step5"
assert_not_grep "the files the merge or fix touched" "$FX/step5"
# 檔案對到測試照 apply 挑測試的做法（D15）
assert_grep "where a test belongs to a file when tasks.md names it or its file name or content mentions that file's path, as apply picks related tests" "$FX/step5"
# typecheck 照 apply Test agent 的觸發與找法，script 名要正好是 typecheck；找不到時只在有 tsconfig.json 的 repo 對動到的套件與依賴它們的套件跑 tsc，再退 build（D16、D17、D21）
assert_grep "the typecheck runs when its rules trigger it, with the command it finds (only a script named exactly \`typecheck\` counts, not a \`typecheck:\*\` script), else, only in a repo with a \`tsconfig.json\`, \`tsc --noEmit\` on each package the branch touched and on the packages that depend on them (through the workspace filter in a monorepo, such as pnpm \`--filter \"...<pkg>\"\`), else the package.json \`build\` script there" "$FX/step5"
assert_not_grep "the typecheck command the repo's CLAUDE.md names" "$FX/step5"
# 只有裝不到 tsc 才改跑 build；tsc 被擋是跑不了，不是改跑 build 的理由（D22）
assert_grep "else the package.json \`build\` script there when \`node_modules/.bin/tsc\` does not exist (a tsc that dontAsk or the sandbox blocks is a check that cannot run, not a reason to build)" "$FX/step5"
# build 是 package.json 的 build script，都沒有就 SKIPPED（D24）
assert_grep "not a reason to build), and SKIPPED when none of these exists" "$FX/step5"
assert_not_grep "else the build there" "$FX/step5"
# 沒 CI 的全套也跑同一條 typecheck（D17）
assert_grep "without CI, run the full suite and that typecheck" "$FX/step5"
assert_not_grep "the repo's \`typecheck\` script, else" "$FX/step5"
assert_not_grep "found the way apply finds its test command" "$FX/step5"
# 空檢查照推、report 寫明（D8）
assert_grep "When the checks come out empty (with CI, no typecheck or build and no related test; without CI, no test command found the way apply finds it), push and write \`沒有可跑的推送前檢查\` in report.md" "$FX/step5"
# 跑不了就開 gate、不推
assert_grep "When a pre-push check cannot run here (dontAsk denies it, the sandbox blocks it), do not push: write a \`type: decision\` gate with \`needs: run\` and \`by: coordinator\`" "$FX/step5"
# 每項跑不了的檢查各一個 gate，建議帶當時的 HEAD（D12、R4.1）
assert_grep "gate with \`needs: run\` and \`by: coordinator\` for each check that cannot run, whose 建議 is that one command, the worktree's absolute path and the full output of \`git rev-parse HEAD\`, keep the unpushed commits local, and stop" "$FX/step5"
# 回 exit 0 只算那一項綠、只在 HEAD 沒動時算；其他檢查照跑（R4.1、R4.2）
assert_grep "When such a gate comes back answered with exit 0 and HEAD is still the sha it names, that check counts as green without running it again; run the pre-push checks not yet run and push only when all are green" "$FX/step5"
# HEAD 動過時任何回覆都不算，不只 exit 0（D19）
assert_grep "When HEAD has moved since (another merge of main, a step-8 commit), no answer counts, whatever it carries: run the checks again, or write a new gate" "$FX/step5"
assert_not_grep "that answer does not count" "$FX/step5"
assert_not_grep "the check is green: push without running it again" "$FX/step5"
# 協調者代跑沒過、回的是編譯輸出：照型別錯處理（D12）
assert_grep "When it comes back with the compiler's output instead, handle that output as a red typecheck or build below" "$FX/step5"
# 貼回測試失敗輸出照紅的測試處理；只有 exit 非 0 沒輸出：那一項不算綠，重跑一次拿輸出，跑不了再開 gate 要輸出（D18）
assert_grep "When it comes back with a failing test's output, handle it as a red test below" "$FX/step5"
# 輸出不是編譯錯也不是測試失敗（command not found、EPERM）時照沒附輸出處理（D20）
assert_grep "When it comes back with a non-zero exit and no output, or with an output that is neither a compiler error nor a failing test (\`command not found\` or EPERM, say), that check is not green: run it once more here to get the output, and when it still cannot run, write a new gate that asks for the output or names the error" "$FX/step5"
# 同一項第二次開 gate 不再請協調者代跑（D23）
# 第二個只算同一個 HEAD sha、上一個回覆不是 exit 0 的；HEAD 變了從頭算（D25）
assert_grep "A gate is the second for the same check only when an earlier gate for that check names the same HEAD sha and its answer was not exit 0; that second gate carries no \`by: coordinator\` line, so the user runs it" "$FX/step5"
assert_not_grep "The second gate for the same check carries" "$FX/step5"
# 型別錯一律照 apply Test agent 的規則逐個跟 main 比對，取代 D9、D13 的分檔判法（D17）
assert_not_grep "without running anything on \`<remote>/main\`" "$FX/step5"
assert_not_grep "neither side touched" "$FX/step5"
# 測試在 pane 跑不了時，main 上的對照也請協調者在同一個 gate 跑（D26）
assert_grep "the gate's 建議 also asks, when it fails, to run the same test on \`<remote>/main\` and paste that output too; with a failing test's output, compare against that \`<remote>/main\` output below instead of running it here" "$FX/step5"

# 修 review 的推送指回 step 5 的檢查，不另訂範圍
grep '^8\. ' "$SKILL" > "$FX/step8"
assert_grep "after step 5's pre-push checks are green" "$FX/step8"
# step 8 自己的 commit 弄紅的，在分支上照 red-first 修，不開 gate（D27）
assert_grep "When a check is red because of this wave's own commits (it passes on \`<remote>/main\`), fix it on the branch with red-first evidence and run the checks again, with no gate" "$FX/step8"
assert_not_grep "related tests" "$FX/step8"
assert_not_grep "typecheck" "$FX/step8"

# stale base 合 main
assert_grep "git merge-base --is-ancestor" "$FX/step7"
assert_grep "merge main as in step 5" "$FX/step7"
assert_not_grep "needing a rebase" "$SKILL"

# merge 模式衝突寫 gate
assert_grep "do not resolve it in this mode" "$FX/step10"
assert_grep "run babysit to resolve the conflict" "$FX/step10"
assert_grep "press merge again" "$FX/step10"

# 上游紀錄：UPSTREAM.md 的 babysit 那一列記下合 main
grep '^| `skills/babysit/SKILL.md`' "$OPSX_ROOT/UPSTREAM.md" > "$FX/upstream_row"
assert_grep "合 main" "$FX/upstream_row"
assert_grep "推送前檢查" "$FX/upstream_row"
