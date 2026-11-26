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
assert_grep "only a failure the merge itself caused gets aligning commits on the branch, each with red-first evidence" "$FX/step5"
assert_grep "When the test also fails on \`<remote>/main\`, when the failure comes from a dependency or the environment, or when the checks are still red after aligning, write a gate" "$FX/step5"
assert_grep "the merge commit stays local and unpushed" "$FX/step5"
# 有衝突跟沒衝突兩條路都要推送前檢查綠才推
assert_grep "Whether or not git reported a conflict, push only when the pre-push checks are green" "$FX/step5"
assert_not_grep "push only when the full suite is green" "$FX/step5"

# 推送前檢查看有沒有 CI：有 CI 相關測試加 typecheck／build、全套交 CI；沒 CI 跑全套
assert_grep "the way \`../review/SKILL.md\` decides it" "$FX/step5"
# 有 CI 那一段要連成一句：typecheck 被搬到沒 CI 那段時這條要紅
assert_grep "with CI, run the related tests[^;]*plus the repo's typecheck or build[^;]*skipped when the repo has none, and leave the full suite to CI; without CI, run the full suite" "$FX/step5"
# 相關測試只算本分支動到的、解衝突與對齊時改的，加 tasks.md 列的；main 帶進來沒碰的不算（D11）
assert_grep "the tests of the files this branch changes against \`<remote>/main\`, of the files whose conflicts you resolved and of the files you changed while aligning, plus the test files the card's tasks.md names, not the files main brought in that this branch never touched" "$FX/step5"
assert_not_grep "the files the merge or fix touched" "$FX/step5"
# typecheck 先找 script，再對動到的套件跑 tsc，最後才 build（D10）
assert_grep "the repo's \`typecheck\` script, else \`tsc --noEmit\` on each package the branch touched (through the workspace filter in a monorepo), else the build" "$FX/step5"
assert_not_grep "found the way apply finds its test command" "$FX/step5"
# 空檢查照推、report 寫明（D8）
assert_grep "When the checks come out empty (with CI, no typecheck or build and no related test), push and write \`沒有可跑的推送前檢查\` in report.md" "$FX/step5"
# 跑不了就開 gate、不推
assert_grep "When a pre-push check cannot run here (dontAsk denies it, the sandbox blocks it), do not push: write a \`type: decision\` gate with \`needs: run\` and \`by: coordinator\`" "$FX/step5"
assert_grep "the worktree's absolute path, keep the unpushed commits local, and stop" "$FX/step5"
# 協調者代跑回 exit 0 就算綠，不重跑
assert_grep "When that gate comes back answered with exit 0, the check is green: push without running it again" "$FX/step5"
# 型別錯：編譯輸出就是紅的證據，直接在分支上修（D9）
assert_grep "a typecheck or build error in a file the merge or this branch touched counts as caused by the merge, and its compiler output is the red evidence: fix it on the branch without running anything on \`<remote>/main\`" "$FX/step5"

# 修 review 的推送指回 step 5 的檢查，不另訂範圍
grep '^8\. ' "$SKILL" > "$FX/step8"
assert_grep "after step 5's pre-push checks are green" "$FX/step8"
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
