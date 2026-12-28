---
name: pr
description: |
  Open or update the merge request for the current change: reads the change's report.md and
  tasks.md, writes the description in the mr-note format (English section headers, Chinese
  tables with 編號 / 程式碼改動 / 業務層邏輯 / 對應測試, real test file names), pushes the branch,
  creates the MR on GitLab (glab) or the PR on GitHub (gh) depending on the repo's primary remote,
  verifies the description landed, writes the MR URL back into report.md, builds the card's one
  logic map, then hands the MR to the user for review and stops. Use when the user
  says "pr", "open MR", "開 MR", "create PR", "submit", "送審", or when the opsx router injects
  `pr · <slug>` after review. Does not merge; merge is always the user's.
argument-hint: "[change slug] [title hint]"
compatibility: Requires glab (GitLab repos) or gh (GitHub repos). Push and MR creation are level-two actions; in autopilot the grant hook decides.
---

# /pr

**Steps in TodoWrite.** First action after loading: put this skill's steps into TodoWrite verbatim; a step you will not do stays in the list as `skip: <reason>`, never deleted.

Turn a reviewed change into a merge request the reviewer and the PM can both read.

## Where you are

`openspec/changes/<slug>/report.md` exists (review ran) and has no MR URL yet. If report.md is missing, stop and say `/opsx-workflow:review <slug>` comes first; the Stop hook will say the same. If report.md still lists items under `待修（範圍內）`, stop. Use the same rule as Step 0 of `../review/SKILL.md`: when an item's `R` task in tasks.md is still unchecked, say `/opsx-workflow:apply <slug>` comes first; when every `R` task is checked, say `/opsx-workflow:review <slug>` comes first, for its confirm pass, since apply would have nothing to do. The Stop hook will say the same. If it already has an MR URL, this is an update: push as in step 4, then update the description by step 4b instead of opening an MR. When nothing is left to push and `## 邏輯表` has no finished line, the last pane stopped between opening the MR and building the map: go straight to step 5c. If that MR is already merged (its `state` from `gh pr view <n> --json state` or `glab mr view <iid> --output json` is `MERGED` or `merged`), as with a follow-up fix on the branch of a merged MR, this is a new MR, not an update: open it by step 4 with `--title`, never by step 4b. If it is closed or locked (`CLOSED`, `closed` or `locked`), someone closed it on purpose: push nothing and open no MR; write a `type: decision` gate that names the MR and its state and asks whether to reopen it or open a new MR, and stop. If the state cannot be read or is any other value, stop and say so; open no MR. `opsx mr-update` refuses to change the description of such an MR and opens a new one only when given `--title`. Such a follow-up MR does not run step 5b: report.md already had an MR URL, and the issue already links the first MR. The update path never comments on the issue; step 5b runs only for a new MR.

The chain stops here for the user. After this skill nobody touches the MR, not for CI, not for a conflict, until the user has approved it with `opsx approve`: they are judging a version, and it should hold still while they do.

## Steps

1. **Pre-flight.** Not on `main` / `master`. `git status` clean, or say what is uncommitted and stop. Which forge: `git remote -v`; in Acmecorp-AI and Acmecorp-Infrastructure the primary is the `gitlab` remote, `origin` is only a mirror, so push to `gitlab`; elsewhere `origin`. Read `references/mr-note.md`.

1b. **Workplan said no MR.** When the `pr · <slug>` line ends with `（workplan mr: <value>，但 <reason>）`, the workplan expected no MR but the card does not qualify for archive. Reason `mr: <value> 不認得` or `workplan 沒寫 branch`: fix nothing on your own, write a `type: decision` gate in gates.md (question: open an MR or archive without one; evidence: the reason and, when the workplan names a branch, the output of `git rev-list --count <primary remote>/main..<branch>`, since archiving drops any commit it counts) and stop without opening an MR. Any other reason: first `git fetch <primary remote>`, because a stale `<primary remote>/main` makes main's commits look like the branch's own, then check again with `git show-ref --verify refs/heads/<branch>`, `git show-ref --verify refs/remotes/<primary remote>/main` and `git rev-list --count <primary remote>/main..<branch>`. Both refs exist and the count is above 0: the change touched tracked files after all, so open the MR as usual, and 刪掉 workplan 這個 PR 的 `mr: none` line before the step 4 push. Both refs exist and the count is 0: continue to `/opsx-workflow:archive <slug>` instead of this skill. A ref is still missing: write the same decision gate and stop without opening an MR. When the answer to that gate arrives, apply it to the workplan first, or the card comes back to this gate: to archive, set that PR's `mr:` to `none` and continue to `/opsx-workflow:archive <slug>`; to open an MR, delete the `mr:` line and go on with step 2.
1c. **Merge main before opening the MR.** Only when this run opens a new MR. An update before the user has approved pushes the card's own commits and nothing else; merging main then belongs to `/opsx-workflow:babysit`, after the approval. `git fetch <primary remote> main`, then `git merge <primary remote>/main` (merge, never rebase, never force push). Then run this card's related tests the way apply step 8 picks them (the test files tasks.md names; `bash tests/run.sh <name>` in a repo with `tests/run.sh`, otherwise the repo's own test command). Run them in the foreground with `timeout: 600000` on the Bash call, never with `run_in_background`: background output never reaches the test record the Stop hook reads, the merge has already turned every earlier record stale, and a background run would have to be repeated in the foreground anyway. Do as apply step 8 does, splitting the files over several calls when one would run longer. A single file that runs longer than 600 seconds gets a `needs: run` gate whose answer carries the pasted output, which `opsx answer` turns into a record; do not push until that answer is in. On a merge conflict, or a red test, do not push: fix it as an apply task, test first, one `fix:` commit, and run this step again.
1d. **Count the data a migration changes.** A migration with a RAISE guard check, or one that deletes or updates existing rows, needs dev／prod 唯讀計數 before the MR opens: a read-only count, on dev and on prod, of the rows the guard checks or the migration deletes or updates, pasted into the Reviewer notes of mr.md, because tests on an empty test database cannot show what real data does; without both counts the MR does not open: write a `type: decision` gate with `needs: run` whose 建議 is each count query and the environment it runs against, naming the connection only by its variable, and stop. A migration that only adds a column or a table and touches no existing data needs no count.
2. **Gather.** `git log <base>..HEAD --oneline`, `git diff <base>...HEAD --stat`, `report.md` (四桶 and ledger verdict), `tasks.md` (每 task 的 編號 and `測試：` path), `proposal.md` (Summary material), `design.md` (D-ids for Reviewer notes), `grill.md` if present. Migrations: anything under `drizzle/`, `alembic/`, `migrations/` in the diff.
3. **Write the description to a file** `openspec/changes/<slug>/mr.md` in the mr-note format. Title = the conventional-commit subject of the branch's main commit, `type(scope): summary`. Changes table rows = tasks, one per task, 編號 = task number, 對應測試 = that task's `測試：` file. Test plan = the test agent's last summary from report.md and the merge-gate command for this repo (`pnpm test:merge-gate` in Acmecorp-AI; see each repo's CLAUDE.md). Reviewer notes = 範圍、rollback / risk when ACL / schema / enforcement paths moved, D-ids that deviated, follow-ups as inbox card slugs, and a 代決 list: one line per gate the coordinator answered for the user, `<gate id> <題目> → <答案>`, taken from the rows of the card's decisions.tsv and each `subs/<子>/decisions.tsv` whose who column is 協調者 and whose text starts with `自動採用：` (the answer is what follows that prefix: an answer that starts with 「協調者判斷：」 is kept whole, 依據 included; for an older row, drop the old 「協調者代決，照建議：」 or 「照建議：」 prefix and the 「（套用 ponytail 原則：最小改動、不加沒人要的東西）」 tail), plus the rows whose who column is `coordinator` and whose text contains 「 → 協調者判斷：」, each written `pane <text>` (the coordinator answered an AskUserQuestion in the pane, no gate; `../lead/SKILL.md` duty 2), except a row that starts 「補依據 <gate id> 」, which replaces that gate's answer with the text after 「 → 」 (the coordinator added the missing 依據), plus the rows that name a gate and whose text starts with `依使用者既定規則：` (lead answered them from `openspec/rules.md`; keep that prefix in the answer). A sub-change's gate is written `<子>/<gate id>`. Write one line per gate id within a shell: when decisions.tsv has several rows for it, the last row wins and the line stays where the gate first appeared. Leave out a gate that the same shell's gates.md does not have, or whose section has no `問題:` line. Write `代決：無` when there are none. No emoji, no slogans, no bracketed explanations in headers. Before the file is final, `Read ../technical-writing/SKILL.md` and apply it to the description, then `Read ../unslop/SKILL.md` and apply that.
4. **Push and open.** Run no map check here: the map is built once, in step 5c, and a push never rebuilds it. While the user has not approved this MR, delete the `## 給使用者審` section from report.md before the push. A card counts as waiting for the user from the moment that section exists, so an old one left over would make a run that dies half way look finished, and nobody would come back to push the fix. When report.md already has an MR URL, read the MR's state again right before the push, as Where you are says: `opened` pushes and updates the description by step 4b; `merged` opens a new MR by step 4 with `--title`; `closed` or `locked` writes the gate Where you are names and stops without pushing; a state that cannot be read stops without pushing. Then `git push -u <remote> <branch>`. When it fails because it cannot write `.git/config` (`could not lock config file` or `Operation not permitted`), run `git push <remote> <branch>` once without `-u` and go on by its exit code; any other error is a failed push. Then `opsx mr-update <slug> --title "<title>"`. It opens the MR from the current branch to main with `mr.md` as the description, on GitLab or GitHub depending on the primary remote, reads the description back, and prints the MR URL. glab has no flag that reads the description from a file, and the hooks deny a description passed through a command substitution, so always go through `opsx mr-update`. Never `--fill`. Never turn auto-merge on here: it would merge behavior the user has not seen. Babysit does it after the approval, when the user asked for it. Run every `opsx mr-update`, `glab` and `gh` call here, in step 4b and in step 5 as its own Bash command, never chained with `;`, `&&`, `||`, `|`, `$(…)` or a trailing `echo exit=$?`: the sandbox exclusions that let them reach the forge are the patterns `opsx mr-update *`, `glab mr *` and `gh pr *`, and a chained command does not match them, stays inside the sandbox and fails with `x509 … OSStatus -26276`.
4b. **Update the description.** Runs on an update, and after every push babysit makes. Write mr.md again by step 3, then compare the (編號, 對應測試) pairs of its `## Changes` rows with those of the MR's current description (`glab mr view <iid> --output json`, or `gh pr view <n> --json body`), ignoring trailing whitespace; the other columns and the rest of mr.md are reworded on every run, so only those pairs decide. When the pairs are the same, there is no update and no gate. Otherwise run `opsx mr-update <slug>` without `--title`, on GitLab and GitHub alike: it replaces the description with mr.md and reads it back.
5. **Verify.** `opsx mr-update` in step 4 or 4b already read the description back and compared it with `mr.md`; a non-zero exit names the step that failed and is not retried. When it fails, write a gate with its full message, and never try another way of writing the description. On success, append to report.md:

   ```
   ## MR
   <url> · opened <date> · auto-merge: no
   ```

   Write no `全套：` line and do not run the whole suite. In a repo without CI, `../babysit/SKILL.md` step 6b runs it once after the approval, on the version that includes the user's rulings.

   When a gate for opening the MR is answered, look the MR up yourself with `glab mr list --source-branch <branch> --output json` or `gh pr list --head <branch>`: write the open one it finds to report.md as above; when none is open, write another gate with the query's output and do not write report.md. Never wait for someone to paste the URL.

   Then `opsx status pr 5/5 "MR 已開"`. When report.md already has a `## MR` section (the MR it names was merged or closed), do not add a second `## MR` section at the end of the file: put the new line as the first line under that heading, and keep the old URL's line below it, marked `已合併` or `已關閉`. Rewrite that old MR's `審過：` line as `舊審過：` and its `審後：` line as `舊審後：`: the approval was for the old MR, and the new one has not been reviewed. `opsx mr-update` reads the first MR URL under `## MR`, so the next update goes to the new MR.
5b. **Back-link.** Leave the MR URL on the issue the card came from, only when this run opened a new MR (report.md had no MR URL before step 5) and the card's inbox.md `source:` starts with `gitlab:` or `github:`. Cards from any other source are skipped. Locate the issue through inbox.md's `upstream_url`, not through `source` (its `<repo>` is the local repo name).
   - GitLab: `glab issue note <n> -R <upstream_url without /-/issues/<n>> -m "<mr url>"`, where `<n>` is the `#<n>` at the end of `source`.
   - GitHub: `gh issue comment <upstream_url> --body "<mr url>"`, as its own Bash command for the same reason as step 4: the sandbox exclusion is `gh issue comment *`.

   The comment is the MR link and nothing else; never close the issue or change its labels. If the command exits non-zero, or inbox.md has no `upstream_url` (missing `upstream_url` counts as a failure; do not guess the project), add one line under `## MR` in report.md, `issue 回寫失敗：<reason>` (the first stderr line, or `缺 upstream_url`), and go on to step 6. A failed back-link does not stop /pr: the MR is already open. When the grant hook denies the command, that is a failure too: if the deny message carries `action: mr` (a one-time `mr` grant was used up by step 4), write `issue 回寫失敗：無 mr 授權`; for any other deny, use the first line of the deny message as the reason. Then go on; do not write a gate and do not retry, even though the deny message asks for a gate (apply step 5 names this exception).
5c. **Logic map, once.** After the MR URL is in report.md, `Read references/logic-map.md` and follow it: it builds the map with one fresh subagent, says what to do when that fails, and how to handle each row. When `## 邏輯表` already names this card's map or starts with `skip：`, build nothing, however far the head has moved since; only handle the rows. The one exception is the one that file names: a card the user has not approved yet whose logic-map.md is gone from its directory gets its map built again. A row that contradicts design.md or the spec is fixed in this card: the file adds its task and sends the card to `/opsx-workflow:apply <slug>`, which comes back here to push. On the way back, after the push, append ` · 已修 <sha>` to the 決定 cell of every row whose task is now checked, where `<sha>` is the fixing commit. 範圍外 rows open cards. 「待決定」 rows open no gate; they go into the message of step 6. When the map failed, its gate is open: stop here and do not go on to step 6.
6. **Hand it to the user, then stop.** Read the CI state once (`glab mr view <iid> --output json`, or `gh pr checks <n>`, as its own Bash command). Write the message below under `## 給使用者審` in report.md, placed after the `## MR` section and replacing an earlier one, and send the same text as your reply. It goes into the file because this pane is closed once you stop, and the coordinator and the user read it there. Write it last, after every row is handled and every fix is pushed: the section is what puts the card in 等你審, and 審的版本 is the version the approval is checked against. `Read ../unslop/SKILL.md` and apply it first; the reader judges business behavior, so write that, not function names.

   Before you write the message, run `opsx post-review <slug> --from-map --repo <main checkout>` from this checkout as its own Bash command. It lists the files the card changed after the version the map was built from, with the same exclusions as after an approval, so commits that fixed map rows after the map was built show up here. When it lists files, read what the card changed in them (`git log -p --no-merges <map sha>..HEAD ^<remote>/main -- <file>`, and `git show --remerge-diff <merge>` for a conflict) and add the part that starts `邏輯表停在 <sha>，之後改了：`, with one line per change in business language. `<sha>` is the first 7 characters of the sha on the `## 邏輯表` line. When it lists nothing, leave that part out. A non-zero exit is not "nothing changed": write a `type: decision` gate with its stderr and stop, and do not write `## 給使用者審`. Do not rebuild the map for these changes, and leave the `## 邏輯表` line as it is.

   ```
   <MR 網址>
   審的版本：<MR head sha 前 7 碼>
   邏輯表：[logic-map.md](file://<map path>)

   這支改了什麼
   - <照業務寫，一項一行，取自邏輯表的 PR Overview 與功能清單>

   邏輯表停在 <sha>，之後改了：
   - <照業務寫，一項一行，讀那段範圍的 diff>

   要你裁的（回「1A 2B」就好）
   1. <情境，用誰做了什麼會看到什麼來寫> A. <選項>（建議） B. <選項>

   確認時看到的其他 bug
   2. <會發生什麼> A. 這支修（建議） B. 開卡 C. 接受

   review 留下的建議
   3. <照業務寫，不改會怎樣> A. 接受，不改（建議） B. 開卡 C. 這支修

   不算數的實跑（要重跑嗎？回「重跑」或「不用」）
   - <實跑的 sha> · <涵蓋的檔> · <過期標的 sha> 之後改過，沒重跑

   CI：<下表的寫法>

   審過請按看板的「審過了」，或回我「審過」加上面的答案；要不要 CI 綠了自動合併也一起說。
   ```

   Number the three lists together. They are the 「待決定」 rows without a mark, and the items under `### 確認時看到的其他 bug` and under `### Consider` in report.md without `· 接受` or `· 開卡 <slug>`. Each of them blocks the merge until it is marked, so one left out here would stop the card later with nobody asked. When all three are empty, write `沒有要你裁的項目` instead of leaving the part out, so the user knows it was checked. A 「待決定」 row is a product decision nobody has made, so say what happens today and what each option changes.

   Before you write the message, bring `## 實跑` up to date yourself, since the card does not go back to review once the MR is open: copy the `實跑：` sub-lines of tasks.md into it and mark the stale lines exactly as the **Real runs gone stale** bullet of `../review/SKILL.md` Step 4 says. Copy only a sub-line that is not already under `## 實跑`, by the same rule as Step 5 of `../review/SKILL.md`: same sha and same covered files, the result and a trailing ` · 過期（…）` or ` · 不重跑` mark not compared, a sha inside a ` · 過期（…）` mark not counted. List under 不算數的實跑 every line under `## 實跑` in report.md that ends with `過期（…）`, one line each, and ask whether to rerun them. A line marked so was changed by a later commit in a file the run covered, so the run no longer proves the version the user reviews. Leave out a line that ends with ` · 不重跑`, and a stale line whose covered files are all covered by a newer line that is not stale. A line is newer when its run sha descends from the other line's (`git merge-base --is-ancestor <older sha> <newer sha>` exits 0). When nothing is left to list, or report.md has no `## 實跑`, leave that part out. When the user answers 「不用」, append ` · 不重跑` to the end of every line listed. When the user answers 「重跑」, add one task per listed line to a new `## R<k>. 實跑重跑` group in tasks.md, numbered after the largest `## R<k>.` group already there, with `驗收：` naming the run and `測試：無 · 實跑`, and continue to `/opsx-workflow:apply <slug>`.

   | CI | 寫法 |
   |---|---|
   | running or pending | CI 還在跑 |
   | red | CI 紅，and the red jobs' names |
   | green | CI 綠 |
   | the repo has no CI (the `No CI:` paragraph of `../review/SKILL.md` Step 0) | 沒有 CI，and the result of this card's related tests |
   | cannot be read | CI 狀態查不到，and the error |

   Red CI is reported, not fixed: the user may rule on something that changes the same code, and babysit fixes both at once after the approval. Run `opsx status pr 6/6 "等使用者審" --change <slug>` and stop. Open no gate and do not continue to `/opsx-workflow:babysit <slug>`: per `../../references/continue.md` it starts when the user approves. Stopping is for this card only: in a feature session, run `opsx next` and go on with the next main change, as continue.md says, because no prompt will come to start it. The one case that does continue is an update of an MR the user has already approved (`opsx approve <slug> --show` prints a sha): there, go to `/opsx-workflow:babysit <slug>` instead of writing this message again.

## Guardrails

- Push and MR creation need a level-two grant in autopilot; without one, write a gate and stop here.
- No AI attribution in the title, body, or commits.
- Do not merge, turn on auto-merge, or resolve threads. After the approval, `/opsx-workflow:babysit` handles comments and auto-merge; the merge button is the user's.
- Never run `opsx approve` or write `審過：` yourself. That line means the user looked.
