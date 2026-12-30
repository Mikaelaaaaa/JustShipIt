---
name: archive
description: |
  Archive a completed change after implementation is done. Use when the user wants to
  finalize, close, or archive a change. Triggers on "archive", "close change", "done with
  this change", "finalize", or similar completion intent.
argument-hint: "[change name]"
compatibility: Requires openspec CLI.
---

# /archive

**Steps in TodoWrite.** First action after loading: put this skill's steps into TodoWrite verbatim; a step you will not do stays in the list as `skip: <reason>`, never deleted. When the session has no TodoWrite, keep the list in your reply as `../../references/harness-claude-code.md` says, and end your last reply with every `skip: <reason>`.

Archive a completed change.

**Input**: Optionally specify a change name. If omitted, check if it can be inferred from conversation context. If vague or ambiguous you MUST prompt for available changes.

## Steps

### 0. Workplan Health Check (silent)

If `openspec/workplan.yaml` exists, silently verify it matches reality before proceeding:

1. For each PR where status ≠ `merged`:
   - Find the forge from `git remote get-url gitlab` (else `origin`). A GitLab host: `glab mr list --source-branch <branch> --merged -F json`. `github.com`: `gh pr list --head <branch> --state merged --json number`. Any other host: skip this check and say so. Run each `glab` and `gh` call as 自成一個 Bash 指令, never chained with `cd … &&`, `;`, `|` or `$(…)`: the sandbox exclusions are the patterns `glab mr *` and `gh pr *`, and a chained command does not match them, stays inside the sandbox and fails with `x509 … OSStatus -26276`.
   - If the list is not empty (merged on the forge) but workplan says `pending`/`in-progress` → auto-update to `merged`, except the PR that holds the change you are archiving: step 6 marks that one, after step 4b's `opsx late` has passed (marking it here would release the cards that depend on it while commits pushed after the merge are still not in main)
2. For each change where status ≠ `done`:
   - Check if `openspec/changes/<name>/` still exists
   - If missing: update it to `done` only when `openspec/changes/archive/` has `<YYYY-MM-DD>-<name>`, or the shell of the PR it belongs to is archived; otherwise the change has no shell yet: leave its status
3. Only report drift to the user if something needs a decision

### 1. If no change name provided, prompt for selection

Run `openspec list --json` to get available changes. Use the **AskUserQuestion tool** to let the user select.

Show only active changes (not already archived). Include the schema used for each change if available.

Do NOT guess or auto-select a change. Always let the user choose.

### 2. Check artifact completion status

```bash
openspec status --change "<name>" --json
```

Parse the JSON to understand:
- `schemaName`: The workflow being used
- `artifacts`: List of artifacts with their status (`done` or other)

**If any artifacts are not `done`:**
- Display warning listing incomplete artifacts
- Use **AskUserQuestion tool** to confirm user wants to proceed
- Proceed if user confirms

### 3. Check task completion status

Read the tasks file (typically `tasks.md`) to check for incomplete tasks.

Count tasks marked with `- [ ]` (incomplete) vs `- [x]` (complete).

**If incomplete tasks found:**
- Display warning showing count of incomplete tasks
- Use **AskUserQuestion tool** to confirm user wants to proceed
- Proceed if user confirms

**If no tasks file exists:** this is a card being closed without being built (declined at explore or grill, or a duplicate). Before moving it, make sure `explore.md`'s 不做 section says **why** in a paragraph a stranger can follow in six months (what it would take, why that does not fit, what a requester should do instead), and add `outcome: declined` to `.openspec.yaml`. A declined card with no reason is re-litigated the next time someone pastes the same request; the archive is the memory that stops that, and 收件 greps it.

### 3b. Reflect on a long card

A card is long when `tasks.md` has an `## R1.` review group, meaning review sent work back at least once. For a long card, `Read ../reflect/SKILL.md` and follow it: three reviewers and a synthesizer sort what went wrong into Accepted, Rejected and Backlog. Nothing in opsx's own skills changes until the user approves an Accepted item; each approved change goes through `/opsx-workflow:propose` as its own card. Do not wait for that approval here, so skip step 5 of that skill: file each Accepted item as an inbox card (`opsx new --name <描述性卡名> --kind-of-work planned --standalone "<為什麼在本卡範圍外>" -- "<item>"`; a card an agent opens has to carry its name and its kind, and without `--standalone` the item is written back into this card, which is about to be archived), change no skill, and go on to step 4. A card without an R group skips this step.

### 4. Assess delta spec sync state

Check for delta specs at `openspec/changes/<name>/specs/` and sub-change specs at `openspec/changes/<name>/subs/*/specs/`. If neither exists, proceed without sync prompt.

**If delta specs exist:**
- Compare each delta spec with its corresponding main spec at `openspec/specs/<capability>/spec.md`
- Determine what changes would be applied (adds, modifications, removals, renames)
- A scenario the main spec has and the delta lacks is dropped at sync, because MODIFIED replaces the whole requirement. To find them, run `opsx scenario-check <name>` as its own Bash command. It compares the `#### Scenario:` titles of each requirement under `## MODIFIED Requirements` with the requirement of the same name in the main spec, after following the FROM and TO pairs of `## RENAMED Requirements`, and prints one line for each scenario the delta drops. List every line it prints in the combined summary as it is. A non-zero exit with no line on stdout means the comparison did not run: do not sync or archive; autopilot writes a `type: decision` gate with its stderr and stops, and interactive mode shows the stderr and stops.
- Show a combined summary before prompting

When the list is not empty, interactive mode asks whether to add the scenarios back to the delta or drop them on purpose before any sync option; autopilot writes a `type: decision` gate with the list and stops. When it is empty, the prompt options below stay as they are. When the user picks adding them back, add each listed scenario back to its MODIFIED requirement in the delta yourself, run this step's comparison again, and offer the sync options only when no `少了 scenario` line is left. When the user picks dropping them on purpose, offer the sync options below as usual. You are in autopilot when the card's dispatch mode is `autopilot` (the opsx router line in your context says so) or AskUserQuestion is not available to you.

Sub-change specs under `subs/<sub>/specs/` reach the main specs only through the main shell's `specs/`, because `openspec archive` syncs only the main shell. `opsx scenario-check <name>` also prints a `沒抄進主殼` line for each sub-change requirement or scenario title missing from the main shell's `specs/`, so run it when the card has `subs/` even if the main shell has no `specs/`. List those lines in the combined summary as they are. When a line starting with `subs/` is listed, interactive mode asks whether to copy them into the main shell's `specs/` or leave them out of the main specs on purpose (`刻意不收進主規格：照樣歸檔`) before any sync option; autopilot writes a `type: decision` gate whose id is the line `opsx scenario-check <name> --subs-gate` prints, with those lines and the same two options, copies nothing, and stops. When the user picks copying them, copy each listed requirement or scenario from the sub-change spec into the main shell's `specs/` yourself, and for a `子殼拿掉了，主殼 specs/<capability> 還留著` line delete that requirement from the main shell's `specs/` instead, and for a `疊的順序照目錄名猜` line add the listed sub-changes to the `changes[]` of this card's PR in `openspec/workplan.yaml`; then run this step's comparison again, and offer the sync options only when no line starting with `subs/` is left. When the user picks leaving them out, record the choice in the card's `gates.md` as an answered `type: decision` gate under that same id, with `answer: 刻意不收進主規格：照樣歸檔`, so that `opsx check` in step 5 stops listing them, then offer the sync options below as usual. For the autopilot gate and the recorded choice alike, that same id means its first round: when `gates.md` already has an answered gate under the id, use `<id>-r2`, then `<id>-r3` and so on, up to the first round that is not in `gates.md` yet or is still open, the same rounds `opsx coordinate` uses. When that round is still open, autopilot writes nothing and stops, and interactive mode records the choice as that gate's answer.

**Prompt options:**
- If changes needed: "Sync now (recommended)", "Archive without syncing"
- If already synced: "Archive now", "Sync anyway", "Cancel"

### 4b. Check the branch for commits pushed after the merge

Run `opsx late <name>` on every archive attempt, even when an earlier gate about it is answered: commits may have been pushed, acked or brought into main since, and only a fresh run sees that. Exit 0 (`none` or `acked <sha>`): continue. Exit 1 (`late <N> <sha> <branch>` and one line per commit): those commits are on the remote branch but not in main, since the PR merged without them. Show the output and stop: do not archive, do not touch the workplan. Exit 2: it could not tell (the message names the missing field), usually because the sandbox cannot reach the forge. `<sha7>` is the first 7 characters of `git rev-parse <remote>/<branch>` after `git fetch <remote> <branch>`, so a commit pushed to the branch later starts from fresh gates. Run that fetch first. Once it succeeds and `<sha7>` is known, look for `## late-check-<name>-<sha7>-archive` before anything else: when it is answered, archive or stop as its answer says; while it is open, stop. Then look in gates.md for `## late-check-<name>-<sha7>-user` first, then for `## late-check-<name>-<sha7>`. When that fetch fails, look for the `late-check-<name>-fetch-<n>` gate with the largest `<n>` that has no `用過:` line. When it has a `late-check-<name>-fetch-<n>-archive` gate, read that one instead: when it is answered, archive or stop as its answer says; while it is open, stop. Otherwise, while that fetch gate is open, write no new gate and stop; when it is answered with exit 0, continue; with exit 1, show it and stop. When it is answered with exit 2, write a `type: decision` gate with the id `late-check-<name>-fetch-<n>-archive`, the same `<n>`, that asks whether to archive without the late-commit check, and stop. An answer on this path holds for one archive attempt only: once you act on it, add the line `用過: <date>` under that `late-check-<name>-fetch-<n>` gate, so the next failed fetch opens a new one. Opening the `late-check-<name>-fetch-<n>-archive` gate is not acting on the exit-2 answer: add `用過:` only after that gate is answered and you have archived or stopped as it says. Otherwise (there is no such gate, or its answer gives no exit code), do not use any other answered `late-check-` gate: write a new `type: decision` gate with the id `late-check-<name>-fetch-<n>`, `<n>` one more than the largest such number in gates.md, with `needs: run` and the fetch and `opsx late <name>` as its 建議, and stop. When the gate it finds is still open, write no new gate and stop. When there is neither, write a `type: decision` gate with the id `late-check-<name>-<sha7>`, `needs: run` and `by: coordinator` whose 建議 is the full command `opsx late <name>`, and stop: do not archive, do not touch the workplan. When the coordinator's run exits non-zero, it deletes that gate's `by: coordinator` line and the same gate waits for the user (`../lead/SKILL.md` duty 2), so its answer may come from either. When `late-check-<name>-<sha7>` is answered with exit 0, continue; with exit 1, show it and stop. Before you show an exit-1 answer and stop, read the `<sha7>` on its `late <N> <sha7> <branch>` line: when gates.md has an answered `## late-<sha7>` gate, the user acked those commits, the same check `opsx late` makes, so treat the answer as exit 0 and continue, and add no `用過:` line. An exit-1 answer on any `late-check-` gate holds for one archive attempt only: after you show it and stop, add `用過: <date>` under that gate. A gate with a `用過:` line counts as absent: the next attempt writes a new gate with that id plus `-<n>`, `<n>` one more than the largest such number in gates.md, and reads the one with the largest `<n>` in its place by the same rules. When its answer carries exit 2 again, or no exit code, write a new `type: decision` gate with the id `late-check-<name>-<sha7>-user` and `needs: run` but no `by: coordinator`, saying the forge cannot be reached from the sandbox or by the coordinator, with the full command as its 建議, and stop; do not read the old answer again. When `late-check-<name>-<sha7>-user` is answered, handle its exit code the same way. When a `-user` answer gives no exit code, write a new gate with the id `late-check-<name>-<sha7>-user-<n>`, `<n>` one more than the largest such number in gates.md, that asks for the exit code, and stop; read the `-user-<n>` gate with the largest `<n>` in place of `-user`, by the same rules. When `late-check-<name>-<sha7>-user` is answered with exit 2 again, write a `type: decision` gate with the id `late-check-<name>-<sha7>-archive` that asks whether to archive without the late-commit check, and archive only when its answer says so. Both `-archive` gates, `late-check-<name>-<sha7>-archive` and `late-check-<name>-fetch-<n>-archive`, have no `建議:` line, no `(Recommended)` option and no `by: coordinator` line: archiving without the late-commit check lets through commits nobody has looked at, so only the user answers them, as with `-user`. A card with no MR yet has nothing merged, so skip this step.

### 5. Perform the archive

First run `opsx check <name>`. Among other things it lists every `## 併入` item in inbox.md (a problem another agent's card was merged into this one) that no task names, on a built card and on a declined one alike. A 依據 line (`缺依據`, `依據沒點名原則檔或規格`, `照建議代答，沒有判斷`, `找不到「- D<數字>」或「### D<數字>」寫法的決定`) does not stop archive: 依據 is checked where the decision is written (propose, lead), and archive cannot supply the 依據 of a decision the user made, so list those lines in the reply as a hint and leave them out of what follows. A `gate <id> 在 review 之後才答，答案還沒寫回` line means a decision was answered after review wrote report.md, so the card's content may not match the answer yet: do not archive, continue to `/opsx-workflow:review <name>` to write the answer back, and archive only once the check no longer prints it. An archived card's merged items are out of reach of `opsx split-out`, so while it prints anything else, stop: give each listed item its own card with `opsx split-out <name> <id>`, then run the check again. A line starting `workplan.yaml: mr:` is not a merged item and `split-out` does not clear it: write a `type: decision` gate (set that PR's `mr:` to `none`, or delete the line) and stop; when the answer arrives, edit `openspec/workplan.yaml` accordingly and run the check again.

Create the archive directory if it doesn't exist:
```bash
mkdir -p openspec/changes/archive
```

Generate target name using current date: `YYYY-MM-DD-<change-name>`

**Check if target already exists:**
- If yes: Fail with error, suggest renaming existing archive or using different date
- If no: Move the change directory to archive

```bash
mv openspec/changes/<name> openspec/changes/archive/YYYY-MM-DD-<name>
```

### 6. Update workplan

If `openspec/workplan.yaml` exists:
- Set this change's status to `done`
- If all changes in this PR group are `done`, set the PR status to `merged`
- If all PRs in the workplan are `merged`, set the feature status to `complete`

### 6b. Continue the chain

Run `opsx chain <change-name>`. It decides from the workplan and `dispatch.json` whether this pane goes on to a child card, and it exits 0 with one line of reason when there is none (no workplan, the card was not dispatched, no child is ready). Report that line and stop. A non-zero exit means the workplan is wrong for a ready child (for example its PR has no `branch:`); report the message, which names the PR, and stop without retrying.

- One child: `opsx chain` switches this worktree to the child's branch and the child's first command arrives as the next prompt. Do nothing more in this turn.
- Several children (`chain: fan out …` lines): this pane becomes their coordinator. Follow `../../references/fan-out.md`: spawn one worktree-isolated subagent per line, then relay.

### 7. Display summary

Show archive completion summary including:
- Change name
- Schema that was used
- Archive location
- Whether specs were synced (if applicable)
- Workplan status (if applicable)
- Note about any warnings (incomplete artifacts/tasks)

## Output On Success

```
## Archive Complete

**Change:** <change-name>
**Schema:** <schema-name>
**Archived to:** openspec/changes/archive/YYYY-MM-DD-<name>/
**Specs:** ✓ Synced to main specs (or "No delta specs" or "Sync skipped")

All artifacts complete. All tasks complete.
```

## Guardrails

- Always prompt for change selection if not provided
- Use artifact graph (openspec status --json) for completion checking
- Don't block archive on warnings — just inform and confirm
- Preserve .openspec.yaml when moving to archive (it moves with the directory)
- Show clear summary of what happened
- If delta specs exist, always run the sync assessment and show the combined summary before prompting
- Always update `openspec/workplan.yaml` after archiving
