---
name: review
description: |
  Spec-driven code review of an OpenSpec change before it becomes an MR. Refuses to start unless
  every task has its test and the change's tests are green, then runs three reviewers in parallel
  (one merged reviewer on a small chore or bug-fix card, at most two rounds)
  (A: spec conformance against design.md D-ids and tasks; B: code quality using the ponytail six
  categories; C: adversarial, attacks the premise and checks the tests prove the acceptance
  criteria), merges their findings with lead judgment into four buckets, sends every verified Bug and Must-fix
  that this change caused back to `/opsx-workflow:apply`, files the rest as inbox cards, and writes report.md. Use when the user says "review", "code review", "check my changes",
  "審一下", gives a change slug or MR number, or when the opsx router injects `review · <slug>`.
argument-hint: "[change slug | MR number]"
compatibility: Spawns three Agent subagents (A and B on claude-sonnet-5-5, C on claude-opus-5-5).
---

# /review

**Steps in TodoWrite.** First action after loading: put this skill's steps into TodoWrite verbatim; a step you will not do stays in the list as `skip: <reason>`, never deleted.

Three readers who do not share context, one lead who decides. The report they leave is what `/opsx-workflow:pr` and the board build on.

## Step 0: the gate

Read `openspec/changes/<slug>/tasks.md`. For every checked task, the `測試：` file must exist (or the line says `測試：無 · <reason>`). Then run `opsx test-record verdict <slug> --repo <worktree root> <files>` over every file the `測試：` and `相關：` lines name; it reads the records the test hook wrote from real output, not the agent's own `status.json`. Every file must come back `green`: a skipped test or zero cases is FAIL, and a file with no record on the current content (`missing`) is FAIL too. If either check fails, do not review: say which tasks lack tests or which files are not green and why, and that `/opsx-workflow:apply <slug>` has to finish first. A review of untested code is a review of a guess.

No CI: CI runs only on the primary remote (`gitlab` when the repo has that remote, otherwise `origin`), and the forge is the host in `git remote get-url <primary>`: a host with `gitlab` in its name is GitLab, `github.com` is GitHub. A GitLab primary has CI when the repo has a committed `.gitlab-ci.yml`, one `git ls-files` lists; a file only in the working tree is no CI; a GitHub primary has CI when `.github/workflows/` itself holds a `.yml` or `.yaml` file; one in a subdirectory of it does not count (a README or `.gitkeep` alone is no CI). No remote at all, a primary remote that does not exist (neither `gitlab` nor `origin`, only `upstream`, say), or a primary on any other host, is no CI. Any other CI file (a Jenkinsfile, `.circleci/`) does not count. Look with `git ls-files .gitlab-ci.yml .github/workflows` at the repo root. Without CI, review runs no test before it starts and does not run the whole suite. The whole suite runs once after the MR opens, in step 6b of `../babysit/SKILL.md`, and its result is a merge condition, not a review condition.

With CI: CI runs the whole suite, so do not run the whole suite here; run only the static guards whose scan covers a file this change touched. List the touched files the way the Test agent section of `../apply/SKILL.md` lists them (`git diff --name-only --no-renames <primary remote>/main...HEAD`, so a renamed file's old path counts as touched, plus the uncommitted ones, untracked new files included; when the local `<primary remote>/main` ref does not exist, `git fetch <primary remote> main` first), and find the guards by the rules for finding static guards in the Test agent section of `../apply/SKILL.md`. Run the guards in the background as that section says and read the output file, so the Bash tool's timeout never cuts a guard short. Apply's Test agent runs them too; this is the last local check before the MR opens with auto-merge. All guards green: start review. When none is found, start review and keep the line `找不到靜態守門，沒跑` for `## 測試` in Step 5. A guard that cannot run for an environment reason (command not found, a dependency not installed) is neither red nor green: do not review, do not reinstall anything, and do not send it back to `/opsx-workflow:apply <slug>`; quote the first line of its stderr and write a `type: decision` gate with `needs: run` whose evidence holds that line and the results of the other guards, then stop. A file or module that cannot be found is red only when it is one of the touched files, such as `Cannot find module` for a file this change deleted; any other command, file, package or module that cannot be found, the repo's own package included, is an environment reason. When that gate is answered, run the whole of Step 0 again, not only the guards that could not run. This comes first: it holds even when another guard is red only here. A red guard is compared with the base exactly as the Test agent section of `../apply/SKILL.md` says from `When a static guard is red, compare it with the base`: the merge-base, failure by failure, and every case that section counts as this change's failure; review runs no fix cycle. The borrowing ends at `count that guard as green`: the fix cycles and ratchet baselines after it are apply's alone. A guard with a failure the base does not have is this change's failure: do not review, list only those guards, each with its first error line, and send it back to `/opsx-workflow:apply <slug>`. A guard whose every failure is also on the base does not block review: keep it for `## 測試` in Step 5 as already red on main, and open a card to fix main with `opsx new`, the way Step 4's 範圍外 line opens one. Before opening a card for a guard red on main, look for a card whose `openspec/changes/*/inbox.md` already names that guard's file (apply's Test agent may have opened one); when one does, reuse it and run no `opsx new`. With several red guards, one guard that is this change's failure still blocks review. The ones red on main too are still carded and named in the reply that sends the card back, but not written to report.md: review writes report.md only when it starts. Step 0 never creates or writes report.md.

Every card: also run `opsx check <slug>`. Any line it prints (a sub-change shell that is incomplete, a missing fact field) stops review the same way; name the lines. A line pointing at a `spec.md` is a spec that breaks the Gherkin rules: stop the same way, list those lines, and send it back to `/opsx-workflow:apply <slug>`. The `opsx init` hint line that may follow them goes along with them. A `Must-fix 候選` line is not an incomplete shell: leave it for Step 3. A 依據 line (`缺依據`, `依據沒點名原則檔或規格`, `照建議代答，沒有判斷`, `找不到「- D<數字>」或「### D<數字>」寫法的決定`) does not stop review: copy it under `## 依據提示` in report.md. 依據 is checked where the decision is written (propose, lead), and review cannot supply the 依據 of a decision the user made. A `照建議代答，沒有判斷` gate is cleared only by the coordinator judging it again (`../lead/SKILL.md` duty 2), never by review editing its answer. A line starting `explore.md 步驟` goes back to `/opsx-workflow:explore <slug>`, not to `/opsx-workflow:apply`. A line starting `workplan.yaml: mr:` is not code and not yours to settle: write a `type: decision` gate (set that PR's `mr:` to `none` and archive without an MR, or delete the line and open one) and stop; when the answer arrives, edit `openspec/workplan.yaml` accordingly, run the check again, and carry on.

Before reading the round: when the newest `logic-map-undecided-r*` gate is answered and has no `寫回:` line, the answers are not in design.md yet: run only the **Logic map gate answered** step of Step 4, which is not a round, then continue as that step says. When it is still open, the user has not answered: repeat its question and stop.

Read the round from report.md: its title is `# Review · <slug> · 第 <N> 輪 · …`; no report.md means N is 0, and this run is round N+1. A report.md whose first line is not `# Review · <slug> · 第 <N> 輪` counts as round 0: this run rewrites it from the template and keeps its `## MR` section, its `## 邏輯表` line and its unfinished `### 待修（範圍內）` items, as Step 5 says. When N is already 2 or more, two rounds are done (the confirm pass in Step 4 edits report.md in place, keeps the 第 2 輪 title and is not a round): review does not start a reviewer. If report.md still lists items under `### 待修（範圍內）` and their `R` tasks in tasks.md are not all checked, send them back to `/opsx-workflow:apply <slug>` (Step 4). If those tasks are checked, run the confirm pass in Step 4. Write a gate in `gates.md` (`type: decision`) only for an item that needs a user decision and cannot be fixed; if nothing is open, say the review budget is used up and continue to the next node.

Decide small or not by `../../references/continue.md`, "Light flow" (kind chore or bug-fix, at most 3 tasks, one first path component outside tests, no Requirement about stored data or a migration). A small card runs one merged reviewer in step 2; any other card runs three.

`opsx status review 1/7 "gate 過了" --change <slug>`.

## Step 1: shared inputs

```bash
git fetch <remote> main
git diff <remote>/main...HEAD > /tmp/review-<slug>-diff.txt
git diff --name-only <remote>/main...HEAD > /tmp/review-<slug>-files.txt
git log --oneline <remote>/main...HEAD > /tmp/review-<slug>-commits.txt
```

`<remote>` is the primary remote by `/opsx-workflow:pr` step 1's rule; a stale local `main` pulls other people's merged commits into the diff. When the card's PR in `openspec/workplan.yaml` has `mr: none`, the diff is the `openspec/` files tasks.md names: hand their full text to every reviewer in place of the three files above.

Paths to hand every agent: project root, branch, `proposal.md`, `design.md` (D-ids), `tasks.md`, `grill.md` if present, `CLAUDE.md`, `ARCHITECTURE.md`, `CONTEXT.md` when they exist. Scope from `$ARGUMENTS`: a slug, an MR number (`glab mr diff <n>`), or auto-detect the one in-progress change; several → **AskUserQuestion**.

## Step 1b: logic map

Every round builds the logic map of the current head before the reviewers start, so the bugs in it reach Agent A and the product decisions in it reach the user before the MR opens. Wait for the map before Step 2. The confirm pass and the base-merge confirm pass in Step 4 do not run this step. `/opsx-workflow:pr` step 5c and babysit run sub-steps 1–4 below when the head has moved since.

First, and also when `/opsx-workflow:pr` step 5c or babysit runs sub-steps 1–4, look at the newest `## logic-map-failed-<n>` gate in gates.md. When it is open, repeat its question and stop; open no new gate. When it is answered and the line under `## 邏輯表` is a `產表失敗：` line, or there is no such line yet, continue by that answer as the list under sub-step 3 says, instead of starting at sub-step 1: after a relaunch the answer arrives only as a prompt, and starting over would fetch again, drop a waiver and open a second gate.

Before sub-step 1: when the card's PR in `openspec/workplan.yaml` has `mr: none`, `git rev-parse --verify <remote>/main` succeeds, and `git log --oneline <remote>/main..HEAD` exits 0 and prints nothing, there is no diff to map, so spawn nothing and open no gate. The line under `## 邏輯表` is `skip：mr: none`, written where sub-step 4 writes its line; then go on to the caller's next step.

1. `git fetch <remote> main`. `<remote>` is the primary remote by pr step 1's rule: `gitlab` in Acmecorp-AI and Acmecorp-Infrastructure, otherwise `origin`. A stale local `main` gives an old merge-base, and the map would include other people's commits. When the fetch exits non-zero, the map would be built on that stale base: take the failure path of sub-step 3 with `產表失敗：fetch 失敗`. Never fall back to the `<remote>/main` already on disk: nothing shows it is current, and a map built on it mixes in other people's commits.
2. `<map path>` is the absolute path of `openspec/changes/<slug>/logic-map.md` in the checkout that holds `openspec/`. In a dispatch worktree that is the main checkout, not the current directory, so every command below uses the absolute `<map path>`, never a relative one. Before spawning, read the old map at `<map path>` and note every `### Review Findings` row with its 功能, 問題 and 決定 cells. Then write the sentinel file `logic-map.started` next to `<map path>`, holding the head sha: `openspec/` is not in git, so the previous run's map is still on disk, and only a map newer than the sentinel counts as this run's in sub-step 3. Run `opsx map-range <slug> --repo <main checkout>` from this checkout as its own Bash call: it prints the range, which leaves out the code of the card's workplan dependencies that have not merged, so a branch stacked on another open PR maps only its own changes. When `opsx map-range` exits non-zero, take the failure path of sub-step 3 with `產表失敗：<the first line of its stderr>`; never fall back to `<remote>/main...HEAD`, since that map would list the dependencies' code as this card's. Before spawning, when the card has `spec:`, make every path on it absolute under the main checkout (the checkout that holds `openspec/`), then check each: it exists, a file on it has a name that matches `spec-*.md`, and a directory on it holds at least one file whose name matches `spec-*.md`. When one fails, spawn nothing and take the failure path of sub-step 3 with `產表失敗：規格讀不到 <path>`. Spawn one fresh subagent with the Agent tool (general-purpose). The prompt is exactly these lines, with absolute paths written in:

   ```
   repo: <absolute path of this checkout>
   range: <the line `opsx map-range <slug> --repo <main checkout>` printed>
   output: <map path>
   design: <absolute path of `openspec/changes/<slug>/design.md` in the same checkout as `<map path>`>
   spec: <only when the card's inbox.md has `spec:`: those paths, absolute>
   Load <absolute path of ../logic-map/SKILL.md, next to this skill> and follow it.
   ```

   Write the `spec:` line only when the card's `inbox.md` frontmatter has `spec:`: its value is each path in that field made absolute under the main checkout, comma-separated. Without it, leave the line out and the prompt is five lines. Nothing else goes into the prompt: no proposal, report, tasks, explore, grill, conversation, PR title or description. The map exists to show where the code and the intent differ, and an agent that has read the intent describes the intent. design.md and the card's spec are the two exceptions, and the logic-map skill reads them only after the condition tables are final, to sort the ⚠ marks.
3. Without the Agent tool (codex, for example), never build the map in this session: it has read the intent. Write `產表失敗：無 Agent 工具`. When the subagent fails, or `<map path>` does not exist or is not newer than `logic-map.started` afterwards, write `產表失敗：<reason>` with the first line of its report. A first line `產表失敗：規格讀不到 <path>` is such a failure. Never drop the `spec:` line and spawn again. A failure line replaces the one line under `## 邏輯表` the same way sub-step 4 overwrites it, with the heading added when report.md has none; never write it as a second line. In round 1, when report.md does not exist yet, keep the failure line for Step 5 the same way. Then write a gate in gates.md and stop: the caller's next step does not run, so neither the reviewers, nor /pr step 6, nor a babysit verdict or reply comes after a failed map. Name the gate `logic-map-failed-<n>`, where `<n>` is one more than the largest number among the `## logic-map-failed-<n>` gates already in gates.md, so the first gate is `logic-map-failed-1` and an earlier gate deleted from the file never makes two gates share a name. Its shape depends on the failure line:
   - `產表失敗：fetch 失敗`: `type: decision` with `needs: run`. 建議 is the command `git -C <absolute path of this checkout> fetch <remote> main`, run in the user's own terminal, then answer the gate.
   - `產表失敗：無 Agent 工具`: `type: decision`, options `你在看板派一個 claude pane 重產` | `這張不要表，直接放行`, with no `建議:` line and no `(Recommended)` label. The coordinator answers only a decision gate that has a recommendation, and an answer this session cannot act on would leave the card stopped with nobody asked, so this gate always goes to the user.
   - `產表失敗：規格讀不到 <path>`: `type: decision`, options `修 inbox.md 的 spec: 再重跑 (Recommended)` | `這張不要表，直接放行`. A wrong path is mechanical: rerunning without fixing it fails the same way.
   - any other `產表失敗：<reason>`: `type: decision`, options `重跑產表 (Recommended)` | `這張不要表，直接放行`.

   When the answer arrives, continue by the gate it answers:
   - fetch gate: compare the modification time of the file `git rev-parse --git-path FETCH_HEAD` names with the gate's `opened_at`. When the file is newer, the user fetched into this worktree: skip the fetch of sub-step 1 and continue from sub-step 2 with the `<remote>/main` on disk. When it is not newer, or the file does not exist, write another fetch gate that states the file's time (or `FETCH_HEAD 不存在`), and stop again.
   - 重跑產表: start again from the `mr: none` check before sub-step 1.
   - 修 inbox.md 的 spec: 再重跑: change the `spec:` line in the card's `inbox.md` frontmatter to the spec files that exist for this card (for a shell, the spec file of every feature it covers, features merged into it included, plus the shared files on lead's fixed list, spec-appendix, spec-shared and spec-design-full, the way lead's intake writes them), then start again from the `mr: none` check before sub-step 1. When you cannot find them, do not start again: the files are missing and only the user can export them. Write the next `logic-map-failed-<n>` gate, `type: decision`, options `你匯出規格檔、改好 spec: 後重跑` | `這張不要表，直接放行`, with no `建議:` line and no `(Recommended)` label, and stop.
   - 你匯出規格檔、改好 spec: 後重跑: start again from the `mr: none` check before sub-step 1.
   - 你在看板派一個 claude pane 重產: A session that has the Agent tool starts again from the `mr: none` check before sub-step 1. Only a session without the Agent tool runs `opsx log <slug> <your agent name> 已決定 "等 claude pane 重產"` and stops; the user re-dispatches the card to claude on the board, and that pane builds the map.
   - 這張不要表，直接放行: the line under `## 邏輯表` is `skip：使用者放行（logic-map-failed-<n>）· <head sha 前 7 碼>`, written where sub-step 4 writes its line; then go on to the caller's next step.
4. For each row noted in sub-step 2 whose 決定 cell ends with a ` · gate <gate id>` or ` · 開卡 <slug>` mark, find the new row whose 功能 cell and 問題 cell are both identical, and append the old row's mark to the end of that new row's 決定 cell only when the new 決定 equals the old 決定 with the mark taken off, so it opens no second card or gate. Compare the two 問題 cells and the two 決定 cells with the `.r<rev>` of every spec source taken out, such as `spec-F4 AC4-21` for `spec-F4.r149 AC4-21`, so a row still matches after the spec is exported again under a new rev; the new row keeps the cells the map wrote. A ` · gate <gate id>` mark whose gate already has a `寫回:` line in gates.md is never moved: its answer is in design.md now, so the new map already judged the row against it. Every other new row keeps the 決定 the map wrote, and an old row that matches no new row is dropped. For example, an old row `F01 D3` 「側欄只看角色是不是 guest」 with 決定 「待決定 · gate logic-map-undecided-r1」 gives 「待決定 · gate logic-map-undecided-r1」 to a new row `F01 D3` 「側欄只看角色是不是 guest」 whose 決定 is 「待決定」 while that gate is open; a new row `F01 D4` with the same 問題, `F01 D3` 「側欄列上層部門時不看封存」, a matching row whose 決定 is 「要改：違反 design D12」, or any matching row once that gate has a `寫回:` line, keeps what the map wrote. `/opsx-workflow:pr` and babysit move the marks the same way, since they run these sub-steps. Write the `## 邏輯表` section of report.md. When report.md does not exist yet (round 1), do not create it here: keep the line and write it under `## 邏輯表` in Step 5. The router reads an existing report.md as "review ran", so a relaunch in the middle of the review would send the card to `/opsx-workflow:pr`. The same holds for a failure line from sub-step 3. The section holds one line, and a later run must overwrite the whole line, not append:

   ```
   ## 邏輯表
   openspec/changes/<slug>/logic-map.md · <head sha 前 7 碼>
   ```

Then read the map's `### Review Findings` rows and the map subagent's final report, which gives each row's node, 位置, class and options (the file carries none of them), for Step 2 and Step 4: a row whose 決定 is 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 goes to Agent A with the node and 位置 the report gives; a row whose 決定 is 「待決定」 or 「待決定（沒有 design.md）」 goes to Step 4: for all such rows, Step 4's rule, which scopes them first, puts the in-scope ones in the gate with the options the report gives, and opens a card for the out-of-scope ones. A row whose 決定 already ends with a ` · gate <gate id>` or ` · 開卡 <slug>` mark moved over in sub-step 4 was handled before and goes to neither. The `程式整理` marks, which only the final report lists, the `協調者代決：design Dn` line under a condition table and the 照 design D line never enter the gate; they stay for the user to read.

## Step 2: three agents, one message

A small card spawns one merged reviewer (model `claude-sonnet-5-5`) instead: it gets both the Agent A brief and the Agent B brief below and returns one list in the shape below with `AGENT: AB`; Agent C does not run. Any other card spawns all three in a single message so they run concurrently. None of them sees the others' output. Each reads the diff and every changed file in full, plus two or three sibling files per changed file for the local pattern. Before spawning, the lead writes the base side of every changed file with `git show <remote>/main:<path>` and puts those paths in every brief; a file the base does not have is listed as new. A reviewer does not fetch the base side itself: the sandbox does not allow it.

**Agent A, spec conformance** (model `claude-sonnet-5-5`). For each D-id in design.md: the file:line that implements it, or a finding. Goals have code; non-goals have none (scope creep is a finding). Each `- [x]` task does what it says, and its `測試：` file tests the `驗收：` scenario it names. Risks in design.md have their stated mitigation. Classification: BUG = task checked and the diff has no code for it (cite task number, plus the D-id it serves); MUST_FIX = the diff has code for the task or goal but it contradicts a decision (cite D-id), even if the task feels unfinished. For a Scenario with an Examples table (a Scenario Outline), every row needs a matching case in the `測試：` file; a missing row is MUST_FIX, since the task's code is there but the tests do not prove every row its `驗收：` points at, and the finding names the missing row. Do not flag trade-offs design.md already acknowledges. When the card has `spec:`, code that follows a spec entry does not violate a Dn that says otherwise unless that Dn is a user's Dn, as `../logic-map/SKILL.md` defines it; only a user's Dn overrides the spec. Also return `D_TABLE`: one row per D-id in design.md, followed as well as violated; a followed D gets its file:line, a violated D points at its finding. Also confirm every Review Findings row of the logic map whose 決定 is 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 that the lead hands over (Step 1b), with the node and 位置 the map subagent's final report gives for it: read the code at that 位置 and the design Dn or the spec entry it names (the spec at the absolute paths the lead writes into its brief (the card's `spec:` made absolute under the main checkout, as for the map prompt)), and return a finding with that `d_id`, or the spec source in its place, when the code really contradicts it; say so in SUMMARY when it does not.

**Agent B, code quality** (model `claude-sonnet-5-5`). Knows nothing about the spec. Reviews for the six ponytail categories, each finding with a concrete failure case or it is downgraded: bug (input → wrong output), 安全 (trust boundary crossed without validation), 負載 (what breaks at 10× rows or users), 沒測試的風險 (new branch / loop / parser / money / auth with no test), 慢 (N+1, unbounded scan, sync I/O in a hot path), 多餘 (dead code, unused dep, duplicate helper, abstraction with one caller). Plus the code-quality lens from `../interrogate/references/code-quality-review.md`. MUST_FIX requires quoting the convention line from CLAUDE.md / ARCHITECTURE.md. Read `references/ponytail-review.md` for the category definitions. Agent B's brief tells it to Read in full the files in the 「review Agent B」 row of `../../references/principles/INDEX.md` 固定讀的清單 before it starts; Agent C's brief tells it the same for the 「review Agent C」 row.

**Agent C, adversarial** (model `claude-opus-5-5`). Prompt from `../interrogate/references/reviewer-prompt.md` with `rubric.md`. Its stance is that this change is wrong: attack the premise in design.md, list the alternative it skipped and why that one might be better, name the input, load, or ordering that breaks it. Then the tests: for each task, does the test actually prove the `驗收：` scenario, which edge is missing (empty, limit, bad input, wrong tenant), would the test still pass if the implementation were subtly broken. Every finding needs a concrete failure scenario; without one it is not listed.

Every reviewer ends its report with `UNCHECKED:`, the files and parts it did not finish reading or verifying, or `none`; an unchecked part is not clean.

In round 2 every brief also carries a do-not-re-report list: the round 1 report.md's Dismissed items and every Consider item marked `· 接受` or `· 開卡 <slug>`, copied verbatim; the reviewer does not report them again. Round 1 has no such list.

All three return the same shape:

```
AGENT: <A|B|C>
D_TABLE:                      # agent A only
- d_id: <D1>
  status: <followed|violated>
  where: <file:line of the implementation, or of the finding it violates>
FINDINGS:
- severity: BUG|MUST_FIX|SUGGESTION
  file: <path>
  line: <n>
  d_id: <related D-id, or none>
  description: <one line>
  evidence: <failure scenario | D-id | convention quote>
  fix: <concrete instruction>
UNCHECKED: <file or part not finished, one per line, or none>
SUMMARY: <one paragraph>
```

## Step 3: lead judgment

Read `../interrogate/references/lead-judgment.md`. Merge: same file:line from two agents → one finding, keep the stronger evidence, mark it high-signal. Then every finding lands in one bucket, with a one-line reason:

- **Act on**: evidence verified by you (read the cited line, confirm the scenario), fix now.
- **Consider**: plausible but not proven, or a design question for the user; goes to the report, not to code.
- **Noted**: style or preference, no action.
- **Dismissed**: evidence does not hold; say why, citing a file:line you read in this session. When you cannot cite one, hand the finding's text to that reviewer for one more run; when it still gives none, the finding goes to Consider. Never dismiss from memory.

Evidence you cannot verify downgrades the finding one level, so an unverifiable finding in scope goes to Consider, not back to apply.

A reviewer's `UNCHECKED:` lines go into no bucket: copy them under `### 沒查完` in report.md, and never write those parts up as checked and clean.

Find every change in the diff to a number a guard test pins: a count, a ceiling or an allowlist entry, such as a census going from 78 to 79. Such a change is not folded into Act on as a routine fix: list each one under `## 守門數字` in report.md.

A logic-map bug item that Agent A confirms is an ordinary MUST_FIX against its design Dn or spec entry and goes through the scope rule below. A logic-map bug item that Agent A does not confirm goes to Dismissed, with Agent A's reason, and its row also goes into the Step 4 gate by the **Logic map, undecided** rule: the map and the reviewer disagree, so the user decides.

Then scope every BUG and MUST_FIX left in Act on. 範圍內 = the failure scenario cannot happen on main (a caller this change broke counts); run the scenario on main when you can. When it cannot be run, 範圍內 = the cited file:line is inside the added or changed lines of `git diff -U0 <remote>/main...HEAD` (after the Step 1 `git fetch <remote> main`; a stale local main pulls already-merged code into scope, and the "on main" scenario runs on the same base). 範圍外 = the scenario happens on main too. For a card whose PR has `mr: none`, 範圍內 = the finding falls in the `openspec/` files tasks.md names; a finding in any other file is 範圍外. Before the code is changed (explore, grill, or apply working on code not yet changed), 範圍內 is what this card's inbox.md, explore.md or proposal.md sets out to change; the on-main rule above applies only to findings against the implemented diff. Only 範圍內 BUG and MUST_FIX are sent back to `/opsx-workflow:apply`. This rule decides where a problem goes, and nobody is asked: 「另開卡」 is never a gate option. 範圍內的產品取捨 (whether or how to change something in scope) still gets a gate.

Run `opsx check <slug>` and read every `Must-fix 候選` line it prints: the card's explore.md wrote 影響範圍 as skip, yet the diff touches a file other files reference. A candidate is a grep hit, not proof: it misses shell variables and config keys, and it flags files only their own tests reference. Read the cited reference yourself; a candidate you confirm is a Must-fix, and review sends it back to explore (the `## R<N>. review 退回` group in tasks.md, so `/opsx-workflow:apply` and explore's 影響範圍 step redo it); one you cannot confirm goes to Consider.

Seed the report's D 對照 table from Agent A's `D_TABLE` (followed → 照做, violated → 偏離) and keep every row, followed ones included. After bucketing, a row whose finding you dismissed becomes 照做, and a row that a B or C finding in Act on or Consider contradicts becomes 偏離. Cite file:line, not a finding number. Agents B and C write `d_id: none`.

A BUG of the kind 「task 已勾但沒實作」 is 範圍內: the task is this change's own. Before routing it, read the diff yourself and confirm the task has no code at all; if it has code that contradicts a D, it is a MUST_FIX against that D. Both take the Step 4 path: the report line says 回 `/opsx-workflow:apply <slug>` 做完, and review itself never writes the missing code.

## Step 4: hand back, do not fix

In this step review changes no code: it touches only `tasks.md`, `report.md`, `gates.md`, `design.md` (for an answered logic-map gate) and the inbox.

- **範圍內, verified.** Append a group `## R<N>. review 退回` to tasks.md, one task per finding, each with the same `驗收：` and `測試：` sub-lines as any task (the `測試：` is the finding's regression test). List each under `### 待修（範圍內）` in report.md with its file:line. Then invoke `/opsx-workflow:apply <slug>` in this turn: apply writes the test first, fixes, checks the task off.
- **範圍外.** Do not fix it in this PR. A card is cut by feature, not by finding: out-of-scope findings in the same module or about the same feature go into one card, each finding as its own line in the one-line text or `--evidence`, not one card each. A seven-line fix still pays for a full explore, review, logic map and CI run, and every separate MR has to be re-merged with main each time another one lands. Run `opsx new --name <描述性卡名> --type <bug|技術債|功能|想法|待定> --kind-of-work planned --repo <top> -- "<finding, failure scenario, path:line, 優先度 P2>"` (a security or data-loss incident takes the priority workplan-priority gives it instead of P2: `--kind-of-work incident --impact <值,…> --evidence "<一行>"`). `opsx new` refuses a card without `--name` (the name becomes the card, PR and branch name) and a card from a worker without `--kind-of-work`, and marks its source `agent:<this card>` by itself, so 不要帶 `--source` (`--source me` is refused for a dispatch agent, wherever its cwd is). `--type` defaults to `bug`; only a P2 `bug` or `技術債` that names a file another unstarted card also names is merged, so write the file as `path:line` in the one line or in `--evidence`. Put everything about the finding into the one-line text and `--evidence` before you know whether it merges, because nothing can amend them afterwards. The printed slug may be an existing card that this finding was merged into (stderr says `併進 <target>（id <id>）`); never edit that card's `## 證據`, and when the evidence did not fit, give the finding its own card with `opsx split-out <target> <id>` and write the rest there. Then, only when the printed slug is a fresh card, run `opsx note <slug> --repo <top> -- "做到 propose 完成就停（留在待指派），不要 apply"`; skip `opsx note` when it merged. Append ` · 開卡 <slug>` at the end of the finding's line in Consider; nothing follows it.
- **Unverifiable or a design question.** Consider, as before.
- **Logic map, undecided.** First scope each Review Findings row whose 決定 is 「待決定」 or 「待決定（沒有 design.md）」 by the rule above, since unclassified items are scoped the same way: a row whose node is marked （既有）, or whose scenario happens on main too, is 範圍外 and opens a card instead of entering the gate, the same way as the 範圍外 bullet (`opsx new`, then `opsx note` unless it merged). Every other such row goes into one gate in `gates.md` with id `logic-map-undecided-r<N>`, where N is the largest existing `logic-map-undecided-r*` number plus 1, and at least this review round, and `type: decision`. `/opsx-workflow:pr` and babysit take N the same way when they run this rule after a rebuilt map. Never reuse an id: an earlier gate keeps its `answer:` and `寫回:` lines, and reusing its id would make a new answer look written back. The rows are not verified by you or the reviewers: they are product decisions, not defects. Number the rows, quote each one's 功能 and 問題 cells, and give each the 2 to 4 options the map subagent's final report gives for it, the first marked Recommended, so the user can answer them all at once (`1A 2B`). When this run did not build the map (babysit or pr running this rule on the existing map), there is no final report: take each row's node from its 功能 cell and its 位置 from that node's condition-table row, and write the 2 to 4 options yourself. A 「要改：違反 design Dn」 row that Agent A did not confirm goes into the same gate, quoting Agent A's reason, with the options 改程式照 design Dn | 改 design Dn 照現在的程式 | 維持現狀，這一列開卡移出. A 「要改：違反規格 <source>」 row that Agent A did not confirm is quoted with Agent A's reason and gets the options 改程式照規格 <source> | 改規格 <source> 照現在的程式 | 維持現狀，這一列開卡移出. Such a row does not go into that gate: it goes into its own gate, `logic-map-undecided-r<N+1>`, opened right after it, with no `建議:` line and no `(Recommended)` label, so it goes to the user: only the user can change the spec, and the coordinator answers only a gate with a recommendation. The other rows stay in the first gate with their recommendation, so the coordinator can still answer them. Until both gates are answered and written back, Step 0, `/opsx-workflow:pr` and babysit treat each of the two as the newest `logic-map-undecided-r*` gate. When no other row goes into a gate this round, there is no first gate: the row goes into `logic-map-undecided-r<N>` itself, still with no `建議:` line and no `(Recommended)` label, so no empty gate is opened and no number is skipped. Any other 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 row, a `程式整理` mark from the final report, the `協調者代決：design Dn` line, the 照 design D line, the 照規格 line and the 改規格 lines never go into the gate. With no such row, write no gate. Whoever handles the rows marks each one it handled: append ` · 開卡 <slug>` (card opened) or ` · gate <gate id>` (entered the gate) at the end of that row's 決定 cell under `### Review Findings` in logic-map.md; nothing follows it in the cell. So 「待決定」 becomes 「待決定 · gate logic-map-undecided-r3」 or 「待決定 · 開卡 agent-20261123-1200」, and 「待決定（沒有 design.md）」 becomes 「待決定（沒有 design.md） · gate logic-map-undecided-r1」. A 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 row gets a ` · gate` mark only when it entered the gate because Agent A did not confirm it; it gets ` · 開卡 <slug>` only when Step 3 put it 範圍外 and a card was opened for it. Mark a row only after its action landed: ` · gate <gate id>` after the gate is in gates.md and its `## <gate id>` heading reads back there, ` · 開卡 <slug>` after `opsx new` printed the slug. A mark never comes before its gate or card, so a crash in between leaves no mark pointing at a gate that does not exist.
- **Logic map, must fix.** When `/opsx-workflow:pr` or babysit rebuilds the map and a 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 row is left without a ` · 開卡 <slug>` mark, no reviewer looks at it, so it is handled here. Scope it by the rule above. 範圍外: open a card the way the 範圍外 bullet does and append ` · 開卡 <slug>` to its 決定 cell. 範圍內: add one task for it to a new `## R<k>. review 退回` group in tasks.md, numbered after the largest `## R<k>.` group already there, with `驗收：` naming design Dn or the spec entry and a `測試：` regression test; list it under `### 待修（範圍內）` in report.md with its task id; then continue to `/opsx-workflow:apply <slug>`. Once that task is checked and the map is rebuilt for the fixing head, a map that still lists the row means the code and the map disagree about Dn: the row goes into a `logic-map-undecided-r<N>` gate the way the **Logic map, undecided** rule writes an unconfirmed row, and gets its ` · gate <gate id>` mark.
- **Logic map gate answered.** When the answer to the newest `logic-map-undecided-r*` gate arrives, write each row's answer into design.md as a new D, numbered after its largest D, with the 理由 line `使用者 <日期> 回邏輯表 ⚠ 選 <選項>` and under it the 依據 line `依據：規格 gates.md <gate id>——使用者回答`. When the answer starts with 「協調者代決」, the coordinator chose it from the recommendation, not the user: write `協調者 <日期> 代決邏輯表 ⚠ 選 <選項>` instead, with the 依據 line `依據：規格 gates.md <gate id>——協調者照建議代決`. When it starts with 「協調者判斷：」, the coordinator judged it against the spec and the principles: write `協調者 <日期> 判斷邏輯表 ⚠ 選 <選項>`, and under it a `依據：` line copied from the answer's 依據. Either way design.md never records the coordinator's pick as the user's. An answer that changes the code becomes a task in a new `review 退回` group, numbered after the largest `## R<k>.` group already in tasks.md, not after the round, so it never shares a number with a group Step 4 wrote in the same round. Give the task `驗收：` and `測試：` like any task, and list it under `### 待修（範圍內）` in report.md with its task id: that line is what holds `/opsx-workflow:pr` and the Stop hook until a review confirms the fix. Then add one line under the gate in gates.md, `寫回: <日期> · <新的 D>`, so Step 0 and `/opsx-workflow:pr` know the answers are in design.md. Delete the whole `## 邏輯表` section from report.md: the map still lists these rows as 待決定, and with an unmoved head pr step 5c would keep it; with no section, 5c builds a new map. Then continue by Step 5's rule: `/opsx-workflow:apply <slug>` while `待修（範圍內）` has items or an `R` task is unchecked, otherwise `/opsx-workflow:pr <slug>`. This is not a round: the round count in report.md does not change.
- **Confirm pass** (round 2 is done and its R tasks are checked): re-read only the diff of the fixed items, not the whole change. Move each confirmed item from `待修（範圍內）` to Act on with the fixing commit, and write one line `確認: <sha>` (the current HEAD) in report.md. An item that is still wrong is not sent back to `/opsx-workflow:apply` (every R task is already checked, so apply would have nothing to do and the card would loop): it gets a `type: decision` gate, and the flow waits for the user. No third full review.
- **Base-merge confirm pass** (the branch merged the base branch, `origin/main` or the forge's main, after the last review round, and the merge commit is the only thing new): this does not count as a round, so it never uses up round 2. Re-read only the merge commit's conflict resolutions and the diff of the files the change touches, run the change's tests, then write one line `確認: <sha>` (the current HEAD) in report.md. The Stop hook treats `確認: <sha>` as covering HEAD when no ordinary commit of the branch itself (first-parent, merge commits excluded) lies between `<sha>` and HEAD, so the merge does not send the card back to review. The merged side must already be on a remote-tracking branch (`git branch -r --contains <second parent>`); a local side branch merged in carries unreviewed work and needs a real review round, like any commit the branch adds after the merge.

If a hook or safety check blocks any action here, follow `../../references/harness-claude-code.md`; do not reword the command to get past it. The suite is the test agent's job inside apply; review does not run a fix cycle.

## Step 5: report.md

```markdown
# Review · <slug> · 第 <N> 輪 · <date> · <commit>

## D 對照
| D | 狀態 | 位置 |
|---|---|---|
| D1 | 照做 / 偏離 | <file:line，或指向的 finding> |

## 四桶
### 待修（範圍內）
- <file:line> <description> · D-id <Dn|none> · 來源 <A|B|C> · task R<N>.<k>
### Act on（已修）
- <file:line> <description> · D-id <Dn|none> · 來源 <A|B|C> · 修前清單 <file:line> · commit <sha>
### Consider
- <file:line> <description> · D-id <Dn|none> · 來源 <A|B|C>（未實作的 task 寫：回 `/opsx-workflow:apply <slug>` 做完）
### Noted
- <file:line> <description> · D-id <Dn|none> · 來源 <A|B|C>
### Dismissed
- <file:line> <description> · D-id <Dn|none> · 來源 <A|B|C> · 因為 …
### 沒查完
- <file 或段落> · 來源 <A|B|C>（沒有就寫「無」）

確認: <sha>   <!-- 只在第 2 輪後的確認 pass 寫 -->

## 邏輯表
<Step 1b 寫的那一行；確認 pass 照抄上一輪的>

## 測試
<test agent 最後一次的摘要：N passed，lint 狀態>

## 守門數字
<file:line> <改前> → <改後> · <原因>

## 依據提示
<Step 0 的 opsx check 印的依據行，原樣>

## Ledger
<commit sha> · <what was verified and how> · verdict: <green|red>
```

`## 守門數字` holds one line per guard number Step 3 found. With no such change, report.md has no `## 守門數字` section. `## 依據提示` holds the 依據 lines Step 0 copied; with none, report.md has no `## 依據提示` section.

A later round rewrites the file from this template but keeps an existing `## MR` section verbatim: `/opsx-workflow:pr` appends it, and the router and merge read the URL from it. It also keeps the line under `## 邏輯表` (the map, failure or `skip：` line Step 1b wrote) and every item under `### 待修（範圍內）` whose `R` task in tasks.md is still unchecked: the first is what pr step 5c and babysit compare with the head, and the second is what holds `/opsx-workflow:pr` and the Stop hook until the fix is confirmed. It also keeps the `· 接受` or `· 開卡 <slug>` mark at the end of every Consider item that is still listed. The user accepts a Consider item by adding `· 接受` at the end of its line; while a Consider item has neither mark, the board does not list the card as mergeable.

`opsx status review 7/7 "report.md 寫好" --change <slug>`. Reply with the bucket counts, what was sent back to apply, which inbox cards were opened, what the user should look at in Consider, and the two closing lines. Then continue per `../../references/continue.md`: `/opsx-workflow:apply <slug>` while `待修（範圍內）` has items, otherwise `/opsx-workflow:pr <slug>`, in this turn, unless a gate is open. Consider never opens a gate and never sends the card back to apply. Only an item that needs a user decision and cannot be fixed opens a gate. A 「待決定」 row of the logic map's Review Findings is not Consider: its gate holds the card before `/opsx-workflow:pr`. While the newest `logic-map-undecided-r*` gate is open, reply with its question and stop.

## Guardrails

- Never skip step 0. The gate is the whole point of test-first.
- Three agents every time except a small card (one merged reviewer); on any other card C is not optional and not only for contested designs.
- Findings without evidence are not findings.
- Two rounds at most. Anything in scope is fixed by `/opsx-workflow:apply` in this session; anything out of scope is an inbox card; the rest is in the report for the human reviewer.
- Review never implements a task or fixes code. 已勾但沒實作 and every in-scope finding go back to `/opsx-workflow:apply`.
