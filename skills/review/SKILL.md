---
name: review
description: |
  Spec-driven code review of an OpenSpec change before it becomes an MR. Refuses to start unless
  every task has its test and the change's tests are green, then runs three reviewers in parallel
  (one merged reviewer on a small chore or bug-fix card), once per card; a later run only confirms the fixes
  (A: spec conformance against design.md D-ids and tasks; B: code quality using the ponytail six
  categories; C: adversarial, attacks the premise and checks the tests prove the acceptance
  criteria), merges their findings with lead judgment into four buckets, sends every verified Bug and Must-fix
  that this change caused back to `/opsx-workflow:apply`, files the rest as inbox cards, and writes report.md. Use when the user says "review", "code review", "check my changes",
  "審一下", gives a change slug or MR number, or when the opsx router injects `review · <slug>`.
argument-hint: "[change slug | MR number]"
compatibility: Spawns three Agent subagents (A and B on claude-sonnet-5-5, C on claude-opus-5-5).
---

# /review

**Steps in TodoWrite.** First action after loading: put this skill's steps into TodoWrite verbatim; a step you will not do stays in the list as `skip: <reason>`, never deleted. When the session has no TodoWrite, keep the list in your reply as `../../references/harness-claude-code.md` says, and end your last reply with every `skip: <reason>`.

Three readers who do not share context, one lead who decides. The report they leave is what `/opsx-workflow:pr` and the board build on.

## Step 0: the gate

Read `openspec/changes/<slug>/tasks.md`. For every checked task, the `測試：` file must exist (or the line says `測試：無 · <reason>`). Then run `opsx test-record verdict <slug> --repo <worktree root> <files>` over every file the `測試：` and `相關：` lines name; it reads the records the test hook wrote from real output, not the agent's own `status.json`. Every file must come back `green`: a skipped test or zero cases is FAIL, and a file with no record on the current content (`missing`) is FAIL too. If either check fails, do not review: say which tasks lack tests or which files are not green and why, and that `/opsx-workflow:apply <slug>` has to finish first. A review of untested code is a review of a guess.

No CI: CI runs only on the primary remote (`gitlab` when the repo has that remote, otherwise `origin`), and the forge is the host in `git remote get-url <primary>`: a host with `gitlab` in its name is GitLab, `github.com` is GitHub. A GitLab primary has CI when the repo has a committed `.gitlab-ci.yml`, one `git ls-files` lists; a file only in the working tree is no CI; a GitHub primary has CI when `.github/workflows/` itself holds a `.yml` or `.yaml` file; one in a subdirectory of it does not count (a README or `.gitkeep` alone is no CI). No remote at all, a primary remote that does not exist (neither `gitlab` nor `origin`, only `upstream`, say), or a primary on any other host, is no CI. Any other CI file (a Jenkinsfile, `.circleci/`) does not count. Look with `git ls-files .gitlab-ci.yml .github/workflows` at the repo root. Without CI, review runs no test before it starts and does not run the whole suite. The whole suite runs once after the user approves the MR, in step 6b of `../babysit/SKILL.md`, and its result is a merge condition, not a review condition.

With CI: CI runs the whole suite, so do not run the whole suite here; run only the static guards whose scan covers a file this change touched. List the touched files the way the Test agent section of `../apply/SKILL.md` lists them (`git diff --name-only --no-renames <primary remote>/main...HEAD`, so a renamed file's old path counts as touched, plus the uncommitted ones, untracked new files included; when the local `<primary remote>/main` ref does not exist, `git fetch <primary remote> main` first), and find the guards by the rules for finding static guards in the Test agent section of `../apply/SKILL.md`. Run the guards in the background as that section says and read the output file, so the Bash tool's timeout never cuts a guard short. Apply's Test agent runs them too; this is the last local check before the MR opens. All guards green: start review. When none is found, start review and keep the line `找不到靜態守門，沒跑` for `## 測試` in Step 5. A guard that cannot run for an environment reason (command not found, a dependency not installed) is neither red nor green: do not review, do not reinstall anything, and do not send it back to `/opsx-workflow:apply <slug>`; quote the first line of its stderr and write a `type: decision` gate with `needs: run` whose evidence holds that line and the results of the other guards, then stop. A file or module that cannot be found is red only when it is one of the touched files, such as `Cannot find module` for a file this change deleted; any other command, file, package or module that cannot be found, the repo's own package included, is an environment reason. When that gate is answered, run the whole of Step 0 again, not only the guards that could not run. This comes first: it holds even when another guard is red only here. A red guard is compared with the base exactly as the Test agent section of `../apply/SKILL.md` says from `When a static guard is red, compare it with the base`: the merge-base, failure by failure, and every case that section counts as this change's failure; review runs no fix cycle. The borrowing ends at `count that guard as green`: the fix cycles and ratchet baselines after it are apply's alone. A guard with a failure the base does not have is this change's failure: do not review, list only those guards, each with its first error line, and send it back to `/opsx-workflow:apply <slug>`. A guard whose every failure is also on the base does not block review: keep it for `## 測試` in Step 5 as already red on main, and open a card to fix main with `opsx new`, the way Step 4's 範圍外 line opens one. Before opening a card for a guard red on main, look for a card whose `openspec/changes/*/inbox.md` already names that guard's file (apply's Test agent may have opened one); when one does, reuse it and run no `opsx new`. With several red guards, one guard that is this change's failure still blocks review. The ones red on main too are still carded and named in the reply that sends the card back, but not written to report.md: review writes report.md only when it starts. Step 0 never creates or writes report.md.

Every card: also run `opsx check <slug>`. Any line it prints (a sub-change shell that is incomplete, a missing fact field) stops review the same way; name the lines. A line pointing at a `spec.md` is a spec that breaks the Gherkin rules: stop the same way, list those lines, and send it back to `/opsx-workflow:apply <slug>`. The `opsx init` hint line that may follow them goes along with them. A `Must-fix 候選` line is not an incomplete shell: leave it for Step 3. Neither is a `"<requirement>" 少了 scenario "<title>"` or `在主規格 <cap> 找不到` line: treat each as a Must-fix 候選 in Step 3, and confirm it unless design.md says why that scenario is dropped. A 依據 line (`缺依據`, `依據沒點名原則檔或規格`, `照建議代答，沒有判斷`, `找不到「- D<數字>」或「### D<數字>」寫法的決定`) does not stop review: copy it under `## 依據提示` in report.md. 依據 is checked where the decision is written (propose, lead), and review cannot supply the 依據 of a decision the user made. A `照建議代答，沒有判斷` gate is cleared only by the coordinator judging it again (`../lead/SKILL.md` duty 2), never by review editing its answer. A line starting `explore.md 步驟` goes back to `/opsx-workflow:explore <slug>`, not to `/opsx-workflow:apply`. A line starting `workplan.yaml: mr:` is not code and not yours to settle: write a `type: decision` gate (set that PR's `mr:` to `none` and archive without an MR, or delete the line and open one) and stop; when the answer arrives, edit `openspec/workplan.yaml` accordingly, run the check again, and carry on.

A card is reviewed once. Read report.md to see which of these this run is:

| report.md | This run |
|---|---|
| missing, or its first line is not `# Review · <slug> · 第 <N> 輪` | the review: Steps 1 to 5. It rewrites such a report from the template and keeps its `## MR` section, its `## 邏輯表` line and its unfinished `### 待修（範圍內）` items, as Step 5 says |
| has the title, and an item under `### 待修（範圍內）` has an unchecked `R` task | nothing to confirm yet: continue to `/opsx-workflow:apply <slug>` |
| has the title, and every `R` task is checked | the confirm pass in Step 4. Spawn no reviewer |

A second set of reviewers reads the same diff with fresh eyes and finds new things to argue about, so the card never settles. What a fix needs is someone checking that it fixed the item and broke nothing, which is the confirm pass. The user reads the logic map after the MR opens and catches what review missed.

Decide small or not by `../../references/continue.md`, "Light flow" (kind chore or bug-fix, at most 3 tasks, one first path component outside tests, no Requirement about stored data or a migration). A small card runs one merged reviewer in step 2; any other card runs three.

`opsx status review 1/7 "gate 過了" --change <slug>`.

## Step 1: shared inputs

```bash
git fetch <remote> main
opsx map-range <slug> --repo <main checkout>
git diff --output=<scratch>/review-<slug>-diff.txt <range>
git diff --name-only --output=<scratch>/review-<slug>-files.txt <range>
git log --oneline --output=<scratch>/review-<slug>-commits.txt <range>
```

`<scratch>` is an absolute path in the session's scratch directory. Write these files with `--output=`, never with `>`, which dontAsk denies in autopilot.

`<remote>` is the primary remote by `/opsx-workflow:pr` step 1's rule; a stale local `main` pulls other people's merged commits into the diff. `opsx map-range` fetches the target branch itself, every time, and exits non-zero when that fetch fails, so a stale local weekly branch does the same no harm. `<range>` is the one line `opsx map-range` printed, run as its own Bash call: it is based on the card's target branch, the branch `opsx target-branch <slug>` names (the MR's target, else the newest `YYMMW[1-5]` weekly branch, else `main`), so other people's work already on a weekly branch is not reviewed as this card's; and it leaves out the code of the card's workplan dependencies that have not merged, so a card stacked on an open MR is reviewed on its own changes, the same range the logic map uses. When it exits non-zero, stop the way the logic map does (`../pr/references/logic-map.md` step 3): say `產表失敗：<the first line of its stderr>` and do not fall back to a range against the target branch alone, since that diff would hand the dependencies' code to the reviewers as this card's. When the card's PR in `openspec/workplan.yaml` has `mr: none`, the diff is the `openspec/` files tasks.md names: hand their full text to every reviewer in place of the three files above.

Paths to hand every agent: project root, branch, `proposal.md`, `design.md` (D-ids), `tasks.md`, `grill.md` if present, `CLAUDE.md`, `ARCHITECTURE.md`, `CONTEXT.md` when they exist. Agent C also gets the absolute path of the card's `gates.md` in the main checkout, so it can name the gate that handles each input on a trust boundary; in a dispatch worktree `openspec/` is not in the tree. Scope from `$ARGUMENTS`: a slug, an MR number (`glab mr diff <n>`), or auto-detect the one in-progress change; several → **AskUserQuestion**.

## Step 2: three agents, one message

A small card spawns one merged reviewer (model `claude-sonnet-5-5`) instead: it gets both the Agent A brief and the Agent B brief below and returns one list in the shape below with `AGENT: AB`; Agent C does not run. Any other card spawns all three in a single message so they run concurrently. None of them sees the others' output. Each reads the diff and every changed file in full, plus two or three sibling files per changed file for the local pattern. Before spawning, the lead writes the base side of every changed file with `git diff -U999999 --output=<scratch>/base-<n>.diff <remote>/main -- <path>`, whose context and `-` lines hold the whole base file (`git show --output=` writes nothing for a single file, and `>` is denied in autopilot), and puts those paths in every brief; a file the base does not have is listed as new. A reviewer does not fetch the base side itself: the sandbox does not allow it. Every brief also says that Bash may be denied in the reviewer's sandbox, so a finding it could not run is marked 未重現 in its evidence, and the lead keeps that word in `--evidence` when it opens a card and in report.md.

**Agent A, spec conformance** (model `claude-sonnet-5-5`). For each D-id in design.md: the file:line that implements it, or a finding. A D with an `已被 D<n> 取代` line is not checked: its D_TABLE row says superseded and points at the D that replaced it. Before it skips one, it checks that the D named in that line exists in design.md and is not the same D; when it does not, that is a MUST_FIX finding against the skipped D. Goals have code; non-goals have none (scope creep is a finding). Each `- [x]` task does what it says, and its `測試：` file tests the `驗收：` scenario it names. Risks in design.md have their stated mitigation. Agent A also checks, for each D, whether its 理由 still holds and whether a trigger named in design.md Risks has already happened in this diff (a D that says 「再發生就走 pre-push」 while the diff shows it happening again), and lists each such D under `D_PREMISE:` with the D-id and the evidence, never as a BUG or MUST_FIX finding. Classification: BUG = task checked and the diff has no code for it (cite task number, plus the D-id it serves); MUST_FIX = the diff has code for the task or goal but it contradicts a decision (cite D-id), even if the task feels unfinished. For a Scenario with an Examples table (a Scenario Outline), every row needs a matching case in the `測試：` file; a missing row is MUST_FIX, since the task's code is there but the tests do not prove every row its `驗收：` points at, and the finding names the missing row. Do not flag trade-offs design.md already acknowledges, unless the trigger its Risks line names has already happened in this diff: that one goes under `D_PREMISE:`. When proposal.md's What Changes ends in 假設 sentences (the light flow of a chore or bug-fix card), check each 假設 against the user's rulings: the sentences in inbox.md that `../grill/SKILL.md` counts as rulings, and the decisions.tsv rows the plugin's `bin/lib/rulings.py` counts as user rulings: who 你 and tag 已決定, but not a row with 代跑結果, 依使用者裁示： or 使用者既定規則 in it, not a 併進： row, and not the answer to a gate with `needs: run` or `by: coordinator` (its fifth column names that gate), since those are pasted command output or the coordinator's paraphrase. A 假設 that contradicts a ruling is MUST_FIX, and the finding quotes the ruling. The lead writes the main checkout paths of inbox.md and decisions.tsv into the brief. When the card has `spec:`, code that follows a spec entry does not violate a Dn that says otherwise unless that Dn is a user's Dn, as `../logic-map/SKILL.md` defines it; only a user's Dn overrides the spec. The lead writes the paths `opsx spec-paths <slug> --repo <main checkout>` prints into the brief, since a relative path does not resolve in a dispatch worktree. Also return `D_TABLE`: one row per D-id in design.md, followed as well as violated; a followed D gets its file:line, a violated D points at its finding. On a spec-only card (its PR has `mr: none`), every SHALL sentence is checked 逐子句附 file:line: each clause cites the code line that does it, an exact message is confirmed by tracing the control flow to the line that prints it, and a test covers a row only when its assertion can tell that row apart from the others. A known security gap written as SHALL or MAY is a MUST_FIX finding: the spec states it as 已知缺口 → 卡, naming the card that fixes it.

**Agent B, code quality** (model `claude-sonnet-5-5`). Knows nothing about the spec. Reviews for the six ponytail categories, each finding with a concrete failure case or it is downgraded: bug (input → wrong output), 安全 (trust boundary crossed without validation), 負載 (what breaks at 10× rows or users), 沒測試的風險 (new branch / loop / parser / money / auth with no test), 慢 (N+1, unbounded scan, sync I/O in a hot path), 多餘 (dead code, unused dep, duplicate helper, abstraction with one caller). Plus the code-quality lens from `../interrogate/references/code-quality-review.md`. MUST_FIX requires quoting the convention line from CLAUDE.md / ARCHITECTURE.md. Read `references/ponytail-review.md` for the category definitions. Agent B's brief tells it to Read in full the files in the 「review Agent B」 row of `../../references/principles/INDEX.md` 固定讀的清單 before it starts; Agent C's brief tells it the same for the 「review Agent C」 row.

**Agent C, adversarial** (model `claude-opus-5-5`). Prompt from `../interrogate/references/reviewer-prompt.md` with `rubric.md`. Its stance is that this change is wrong: attack the premise in design.md, list the alternative it skipped and why that one might be better, name the input, load, or ordering that breaks it. Then the tests: for each task, does the test actually prove the `驗收：` scenario, which edge is missing (empty, limit, bad input, wrong tenant), would the test still pass if the implementation were subtly broken. When the change crosses a trust boundary, list every input the lower-trust side can write, and for each one the card or gate that handles it: inputs scoped out by different gates add up to a threat nobody judged, so an input that no card or gate handles is a finding. Every finding needs a concrete failure scenario; without one it is not listed.

Every reviewer ends its report with `UNCHECKED:`, the files and parts it did not finish reading or verifying, or `none`; an unchecked part is not clean.

All three return the same shape:

```
AGENT: <A|B|C>
D_TABLE:                      # agent A only
- d_id: <D1>
  status: <followed|violated|superseded>
  where: <file:line of the implementation, or of the finding it violates>
D_PREMISE:                    # agent A only
- d_id: <D1>
  evidence: <the 理由 that no longer holds, or the Risks trigger that happened, with file:line>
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

- **Act on**: evidence verified by you (read the cited line, confirm the scenario), fix now. Before acting on a finding that removes a fallback, a default value or an error tolerance, 先 grep 規格與測試 for the situation it handles; when the spec states that situation, the finding is Dismissed 並引那一行, since the fallback is what the spec asks for.
- **Consider**: plausible but not proven, or a design question for the user; goes to the report, not to code.
- **Noted**: style or preference, no action.
- **Dismissed**: evidence does not hold; say why, citing a file:line you read in this session. When you cannot cite one, hand the finding's text to that reviewer for one more run; when it still gives none, the finding goes to Consider. Never dismiss from memory. A finding dismissed as an accepted trade-off needs a D or Risks line that names this very situation; when the cited line covers only a broader or different case, the finding goes to Consider.

Evidence you cannot verify downgrades the finding one level, so an unverifiable finding in scope goes to Consider, not back to apply.

A finding that a guard hook lets a command through (a bypass of `hooks/*grant-gate*`, `hooks/security-guard.sh` or the command splitting in `bin/lib/cmdsegments.py`) is reproduced before it is bucketed: run `opsx probe-hook <hook file name> --cwd <the card's worktree> -- '<the command>'`, which hands the command to that hook as one Bash PreToolUse and prints `allow` or `deny：<reason>` without running it, and copy its output into the finding's evidence. Wrap the whole command in single quotes as one argument: quoting is often what the bypass is about, and the probe refuses more than one argument after `--`. `allow：hook 沒有輸出` means the hook exited 0 without printing anything: a guard that lets a command through prints nothing, but so does a guard that skipped its check, so read the hook to tell which before you call the bypass confirmed. Claude Code blocks a command only when the hook exits 2 or prints a deny, so the probe reads exit codes the same way: an exit 2 prints `deny：<the hook's stderr>`, and any other non-zero exit prints `allow：hook 退出 <n>，指令照樣會執行` followed by the hook's stderr. A command that makes the guard exit with such a code runs in a real session, so the bypass is confirmed; quote the stderr in the evidence, because a hook that fails for a reason unrelated to the command (a missing dependency) shows it there. The probe runs the hooks of the `opsx` that runs it and names that file on stderr; for a card in the opsx-workflow repo itself, whose diff may change the hook, run `bash <the card's worktree>/bin/opsx probe-hook …` so the card's version is judged. When this session's own guard blocks the `opsx probe-hook` call itself, the finding stays unverified, as for an exit 2: that guard judged the whole `opsx probe-hook …` line, and may be a different hook from the one named, so the block is not that hook's verdict on the command. Write in the evidence which hook blocked it. A probe that exits 2 (the hook is missing, outside `hooks/`, not a PreToolUse Bash hook in `hooks/hooks.json`, cannot be started, or exits 0 with output that is not JSON) proves nothing either way, so the finding stays unverified.

A reviewer's `UNCHECKED:` lines go into no bucket: copy them under `### 沒查完` in report.md, and never write those parts up as checked and clean. When an `UNCHECKED:` line is a user of a shared file this change modified, check it yourself before writing report.md; when you cannot finish, name that file in your final reply. Other `UNCHECKED:` lines are only copied. A line you checked to the end does not go under `### 沒查完`: write what you read and found under `## Ledger` instead.

Find every change in the diff to a number a guard test pins: a count, a ceiling or an allowlist entry, such as a census going from 78 to 79. Such a change is not folded into Act on as a routine fix: list each one under `## 守門數字` in report.md.

Then scope every BUG and MUST_FIX left in Act on. 範圍內 = the failure scenario cannot happen on main (a caller this change broke counts); run the scenario on main when you can. When it cannot be run, 範圍內 = the cited file:line is inside the added or changed lines of `git diff -U0 <range>`, with the Step 1 `<range>` (after the Step 1 `git fetch <remote> main`; a stale local main pulls already-merged code into scope, and the "on main" scenario runs on the same base). Code that came from an unmerged dependency branch is outside that range, so it is 範圍外 here. A scenario that happens on main too is still 範圍內 when the diff 加了規格列或測試 for it, or when this change makes it 更常發生. 範圍外 = the scenario happens on main too, and the diff neither adds a spec line or test for it nor makes it happen more often. For a card whose PR has `mr: none`, 範圍內 = the finding falls in the `openspec/` files tasks.md names; a finding in any other file is 範圍外. On such a card a spec sentence whose clauses are not 逐子句附 file:line, or a known gap written as SHALL or MAY, is 範圍內. Before the code is changed (explore, grill, or apply working on code not yet changed), 範圍內 is what this card's inbox.md, explore.md or proposal.md sets out to change; the on-main rule above applies only to findings against the implemented diff. Only 範圍內 BUG and MUST_FIX are sent back to `/opsx-workflow:apply`. This rule decides where a problem goes, and nobody is asked: 「另開卡」 is never a gate option. 範圍內的產品取捨 (whether or how to change something in scope) still gets a gate.

Run `opsx check <slug>` and read every `Must-fix 候選` line it prints: the card's explore.md wrote 影響範圍 as skip, yet the diff touches a file other files reference. A candidate is a grep hit, not proof: it misses shell variables and config keys, and it flags files only their own tests reference. Read the cited reference yourself; a candidate you confirm is a Must-fix, and review sends it back to explore (the `## R<N>. review 退回` group in tasks.md, so `/opsx-workflow:apply` and explore's 影響範圍 step redo it); one you cannot confirm goes to Consider.

Seed the report's D 對照 table from Agent A's `D_TABLE` (followed → 照做, violated → 偏離, superseded → 已取代) and keep every row, followed ones included. After bucketing, a row whose finding you dismissed becomes 照做, and a row that a B or C finding in Act on or Consider contradicts becomes 偏離. Cite file:line, not a finding number. Agents B and C write `d_id: none`.

When Agent A lists a D under `D_PREMISE:`, first read the file:line it cites yourself; when what you read does not confirm that the 理由 no longer holds or that the trigger has happened, put it in Consider and write no gate. When a D's 理由 no longer holds or its Risks trigger has happened, write a `type: decision` gate that asks whether to change that D; do not only list it in Consider or open a card. While every D's 理由 and triggers still hold, no gate is written for it. A broken premise is not a MUST_FIX and is not sent back to `/opsx-workflow:apply`: the gate is the only thing written for it. When that D is a user's Dn, as `../logic-map/SKILL.md` defines it, only the user can overturn it: write that gate with no `建議:` line and no `(Recommended)` option, so the coordinator does not answer it and it waits for the user. Any other D (agent 自定, decided or judged by the coordinator, or with a `自動採用：` line) gets an ordinary decision gate with a `建議:` line and its first option marked `(Recommended)`, which the coordinator may answer. Once it is answered, write the answer into design.md as a new D, in the shape `../babysit/SKILL.md` step 1 writes a ruling, and when the answer asks for a code change, add an R task for it under `## R<N>. review 退回` in tasks.md.

A BUG of the kind 「task 已勾但沒實作」 is 範圍內: the task is this change's own. Before routing it, read the diff yourself and confirm the task has no code at all; if it has code that contradicts a D, it is a MUST_FIX against that D. Both take the Step 4 path: the report line says 回 `/opsx-workflow:apply <slug>` 做完, and review itself never writes the missing code.

## Step 4: hand back, do not fix

In this step review changes no code: it touches only `tasks.md`, `report.md`, `gates.md` and the inbox.

- **範圍內, verified.** Append a group `## R<N>. review 退回` to tasks.md, one task per finding, each with the same `驗收：` and `測試：` sub-lines as any task (the `測試：` is the finding's regression test). List each under `### 待修（範圍內）` in report.md with its file:line. Then invoke `/opsx-workflow:apply <slug>` in this turn: apply writes the test first, fixes, checks the task off.
- **範圍外.** A security hole, a data-loss path or a 閘門繞過 is opened as an incident, `--kind-of-work incident --impact <值,…> --evidence "<一行>"`, taking the priority workplan-priority gives it, never P2. Do not fix any 範圍外 finding in this PR. A card is cut by feature, not by finding: out-of-scope findings in the same module or about the same feature go into one card, each finding as its own line in the one-line text or `--evidence`, not one card each. A seven-line fix still pays for a full explore, review, logic map and CI run, and every separate MR has to be re-merged with main each time another one lands. Run `opsx new --name <描述性卡名> --type <bug|技術債|功能|想法|待定> --kind-of-work planned --standalone "<為什麼在本卡範圍外>" --repo <top> -- "<finding, failure scenario, path:line, 優先度 P2>"`; an incident swaps `--kind-of-work planned` for the incident flags above and drops `優先度 P2`. `opsx new` refuses a card without `--name` (the name becomes the card, PR and branch name) and a card from a worker without `--kind-of-work`, and marks its source `agent:<this card>` by itself, so 不要帶 `--source` (`--source me` is refused for a dispatch agent, wherever its cwd is). `--type` defaults to `bug`. Write the file as `path:line` in the one line or in `--evidence`, and put longer evidence under `## 證據` in the new card's `inbox.md`. Without `--standalone`, the content is written back into this card and the command prints this card's own name. Then run `opsx note <slug> --repo <top> -- "做到 propose 完成就停（留在待指派），不要 apply"`. Append ` · 開卡 <slug>` at the end of the finding's line in Consider; nothing follows it.
- **Unverifiable or a design question.** Consider, as before.
- **Confirm pass** (report.md has its review and every R task is checked): for each item under `待修（範圍內）`, decide whether the fix holds, reading what that item needs. An item whose cited file is under `openspec/`, which is not in git, has no diff on any card, `mr: none` or not: re-read the current full text of that file from the main checkout, the repo top that holds `openspec/` (the `<top>` of `opsx content-hash --repo <top>`), resolving a path relative to the card directory under `openspec/changes/<slug>/`. Every other item: re-read only the diff since the report's commit or its last `確認:` line. On a card whose PR in `openspec/workplan.yaml` has `mr: none`, also re-read the full text of the `openspec/` files tasks.md names.
  - Fixed: move it to Act on with the fixing commit, or `commit 無（openspec/ 不進 git）` for an item fixed under `openspec/`.
  - Not fixed, or this fix broke something else (an existing test turned red, a caller no longer works): the first time, uncheck the item's task in tasks.md, or add a task for what broke under the same `## R<N>.` group, append ` · 第 1 次確認沒過` to the item's line under `待修（範圍內）`, and continue to `/opsx-workflow:apply <slug>`. What the fix broke counts as the same item. An item that already carries that mark gets a `type: decision` gate instead: two attempts did not settle it, so a third is the user's call.
  - Another bug you notice, one this fix did not cause: write it under `### 確認時看到的其他 bug` with its file:line. Add no task and do not hold the MR for it. It goes into the message the user reviews, and they decide.

  When nothing is left under `待修（範圍內）`, write one line `確認: <sha>` (the current HEAD) in report.md, replacing an earlier one, and continue to `/opsx-workflow:pr <slug>`. Write it also when the review sent nothing back but HEAD has moved since: read those commits' diff first. The Stop hook asks for review until that line covers HEAD. While an item is still open, write no such line.

  On a card whose PR in `openspec/workplan.yaml` has `mr: none`, nothing is committed (openspec/ is not in git), so HEAD says nothing about what was reviewed. Write `確認: ` followed by the line `opsx content-hash <slug> --repo <top>` prints (`content:<hash>`), run as its own Bash call after the last edit to those files. Write it whenever nothing is left under `待修（範圍內）`, in the first round too: a round that sent nothing back is not a confirm pass, but without this line the Stop hook sends the card back to review. The hash covers every `openspec/…` file path that appears in tasks.md, deduplicated, in order of appearance, relative to the repo top that holds `openspec/`: one line per file, its path, a tab and its `git hash-object` output, and `git hash-object` of the whole list. A path inside backticks counts whole, which is how to name a file whose name has Chinese in it; any other path runs up to a space, a quote, a backtick, full-width punctuation or a Chinese character, so `openspec/specs/foo/spec.md的需求` counts as `openspec/specs/foo/spec.md`; directories, a path with `<`, `*` or `{` in it (a placeholder), and this card's report.md, status.json, decisions.tsv and gates.md are left out, since review writes them. `openspec/workplan.yaml` counts when tasks.md names it: a card that only reorders PR dependencies edits that file, so another card editing it also sends this card back to review once. That is the same set of files this review read as the diff. The Stop hook recomputes it with the same function and asks for review again when it differs, when any named file cannot be read, or when report.md has no `確認: content:` line while tasks.md names a file; when the command exits 1, it names the path it could not read: fix tasks.md's paths or the missing file instead of writing a line by hand.
- **Base-merge confirm pass** (the branch merged the base branch, `origin/main` or the forge's main, after the last review round, and the merge commit is the only thing new): this does not count as a round, and not as a confirmation of any item. Re-read only the merge commit's conflict resolutions and the diff of the files the change touches, run the change's tests, then write one line `確認: <sha>` (the current HEAD) in report.md. The Stop hook treats `確認: <sha>` as covering HEAD when no ordinary commit of the branch itself (first-parent, merge commits excluded) lies between `<sha>` and HEAD, so the merge does not send the card back to review. The merged side must already be on a remote-tracking branch (`git branch -r --contains <second parent>`); a local side branch merged in carries unreviewed work and needs the confirm pass to read its whole diff, like any commit the branch adds after the merge.
- **Real runs gone stale**: Before the stale check, copy every `實跑：` sub-line of tasks.md into `## 實跑` as Step 5 says, so a run recorded under an `R` task is checked too. Run this check whenever review writes report.md: in the review itself and in both confirm passes above, the ordinary one and the base-merge one. For every line under `## 實跑` in report.md, list the commits after the run that changed one of its covered files (the second field, comma-separated) with `git log --no-merges --format=%h <run sha>..HEAD ^<remote>/main -- <covered files>`. The commit the run was made on and every commit before it mark nothing, so a run made on the fix it verifies stays valid. When that command lists a commit, append ` · 過期（<sha> 後未重跑）` to the end of the line, where `<sha>` is the first 7 characters of the newest commit it lists. A line that already ends with ` · 過期（<old sha> 後未重跑）` gets only its sha replaced, so a line never has two `過期（`. A line for which it lists nothing stays as it is. When the command exits non-zero (the run's sha is not in this history), leave the line as it is and name it in the reply. A line that ends with ` · 不重跑` stays as it is, even when a later commit changes its covered files again: the user already chose not to rerun it. A test file is not rule text a real run covers, so a commit that changes only tests marks nothing. What a merge brought in from main is not this card's fix and marks nothing; a conflict resolution that changes a covered file does, so check each merge commit in `<run sha>..HEAD` with `git show --remerge-diff --format= <merge> -- <covered files>`, which prints nothing when the resolution left those files alone. Never dispatch the real run again: the mark is the record, and step 6 of `../pr/SKILL.md` asks the user whether to rerun it.

If a hook or safety check blocks any action here, follow `../../references/harness-claude-code.md`; do not reword the command to get past it. The suite is the test agent's job inside apply; review does not run a fix cycle.

## Step 5: report.md

```markdown
# Review · <slug> · 第 1 輪 · <date> · <commit>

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

### 確認時看到的其他 bug
- <file:line> <會發生什麼>   <!-- 只有確認 pass 寫；沒有就不寫這一段 -->

確認: <sha>   <!-- 只有確認 pass 寫；workplan mr: none 的卡待修清空就寫（第一輪也寫），內容是 opsx content-hash 印的 content:<hash> -->

## 測試
<test agent 最後一次的摘要：N passed，lint 狀態>

## 實跑
- <sha 前 7 碼> · <涵蓋的檔，逗號分隔> · <結果>   <!-- 從 tasks.md 的 實跑： 子行搬來；已有的行原樣保留 -->

## 守門數字
<file:line> <改前> → <改後> · <原因>

## 依據提示
<Step 0 的 opsx check 印的依據行，原樣>

## Ledger
<commit sha> · <what was verified and how> · verdict: <green|red>
```

`## 守門數字` holds one line per guard number Step 3 found. With no such change, report.md has no `## 守門數字` section. `## 依據提示` holds the 依據 lines Step 0 copied; with none, report.md has no `## 依據提示` section.

The review writes no `## 邏輯表` section: the map does not exist until the MR is open. The confirm pass edits this file in place and keeps everything else in it, above all an existing `## MR` section and `## 邏輯表` line, since the router and the merge check read both. When the review rewrites a report.md that had no title, it carries those two over, and every item under `### 待修（範圍內）` whose `R` task in tasks.md is still unchecked. Both the review and the confirm pass keep the `## 實跑` section as it is, the same way as `## MR` and `## 邏輯表`: a rewrite from the template carries it over line for line, and only the stale check of Step 4 and step 6 of `../pr/SKILL.md` change a line of it. Apply records a real run only in tasks.md. Whenever review writes report.md, in this step and in the confirm pass, copy every `- 實跑：<sha> · <files> · <result>` sub-line in tasks.md that is not already under `## 實跑` into that section as `- <sha> · <files> · <result>`. A sub-line is already there when a line under `## 實跑` starts with the same sha and the same covered files; the result and a trailing ` · 過期（…）` or ` · 不重跑` mark are not compared. A sha that appears only inside a ` · 過期（…）` mark does not count, and two runs on the same sha with different covered files are two lines. With no real run, report.md has no `## 實跑` section. It also keeps the `· 接受` or `· 開卡 <slug>` mark at the end of every Consider item that is still listed. The user accepts a Consider item by adding `· 接受` at the end of its line. No agent writes `· 接受` on a Consider item, whatever it judges the item to be; only the user's answer, written back by `../babysit/SKILL.md` step 1, adds it. An item with neither mark goes into the message the user reviews, and until it has one the board does not list the card as mergeable.

`opsx status review 7/7 "report.md 寫好" --change <slug>`. Reply with the bucket counts, what was sent back to apply, which inbox cards were opened, what the user should look at in Consider, and the two closing lines. Then continue per `../../references/continue.md`: `/opsx-workflow:apply <slug>` while `待修（範圍內）` has items, otherwise `/opsx-workflow:pr <slug>`, in this turn, unless a gate is open. Consider never opens a gate and never sends the card back to apply. Only an item that needs a user decision and cannot be fixed opens a gate.

## Guardrails

- Never skip step 0. The gate is the whole point of test-first.
- Three agents every time except a small card (one merged reviewer); on any other card C is not optional and not only for contested designs.
- Findings without evidence are not findings.
- One review per card, then only confirm passes. Anything in scope is fixed by `/opsx-workflow:apply` in this session; anything out of scope is an inbox card; the rest is in the report for the human reviewer.
- Review never implements a task or fixes code. 已勾但沒實作 and every in-scope finding go back to `/opsx-workflow:apply`.
