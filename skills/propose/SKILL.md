---
name: propose
description: |
  Propose a new change with all artifacts generated in one step. Use when the user wants to
  quickly describe what they want to build and get a complete proposal with design, specs,
  and tasks ready for implementation. Triggers on "propose", "new change", "plan a feature",
  "I want to build", or similar intent to start structured work.
argument-hint: "[change name or description]"
compatibility: Requires openspec CLI.
---

# /propose

**Steps in TodoWrite.** First action after loading: put this skill's steps into TodoWrite verbatim; a step you will not do stays in the list as `skip: <reason>`, never deleted. When the session has no TodoWrite, keep the list in your reply as `../../references/harness-claude-code.md` says, and end your last reply with every `skip: <reason>`.

Propose a new change — create the change and generate all artifacts in one step.

Creates a change with artifacts:
- proposal.md (what & why)
- design.md (how)
- tasks.md (implementation steps)

When the artifacts are done it continues straight into `/opsx-workflow:apply` (`../../references/continue.md`).

**Input**: The user's request should include a change name (kebab-case) OR a description of what they want to build.

## Steps

### 0. Workplan Health Check (silent)

If `openspec/workplan.yaml` exists, silently verify it matches reality before proceeding:

1. For each PR where status ≠ `merged`:
   - Find the forge from `git remote get-url gitlab` (else `origin`). A GitLab host: `glab mr list --source-branch <branch> --merged -F json`. `github.com`: `gh pr list --head <branch> --state merged --json number`. Any other host: skip this check and say so.
   - If the list is not empty (merged on the forge) but workplan says `pending`/`in-progress` → auto-update to `merged`
2. For each change where status ≠ `done`:
   - Check if `openspec/changes/<name>/` still exists
   - If missing: update it to `done` only when `openspec/changes/archive/` has `<YYYY-MM-DD>-<name>`, or the shell of the PR it belongs to is archived; otherwise the change has no shell yet: leave its status
3. Only report drift to the user if something needs a decision

### 1. If no clear input provided, ask what they want to build

Use the **AskUserQuestion tool** to ask what change they want to work on.

From their description, derive a kebab-case name (e.g., "add user authentication" → `add-user-auth`).

Do NOT proceed without understanding what the user wants to build.

### 2. Create the change directory (if it does not exist yet)

A dispatch worktree has no `openspec/` (it is not in git). Run every `openspec` command here as `cd <主 checkout absolute path> && openspec …` and `cd <worktree root>` back in the next command (the `cd` stays for every later Bash call, and tests, `opsx`, git and the router all read the cwd), and read and write the card's files at the 主 checkout's `openspec/changes/<name>/`. When the repo has `tests/run.sh` (only the file name counts, not its content), run tests only as `bash tests/run.sh <file-name filter>`, with no `VAR=…` or `export` in front of the command; without it, use the repo's own test command (CLAUDE.md first, then package.json / pyproject, then the usual `pnpm test`, `pytest`, `go test ./...`).

Before creating it, look in `openspec/changes/archive/`: when `changes/archive/<YYYY-MM-DD>-<slug>` exists for the name, or `changes/<slug>` already does, use `<slug>-2`, then `<slug>-3`; a name that only contains `<slug>` does not count.

```bash
openspec new change "<name>" --schema opsx
```

Usually the shell already exists (收件 made it, explore and grill wrote into it). Then skip this and read what is there: `inbox.md`, `explore.md` (已知 / 待決 / 不做), `grill.md` (D1…Dn). If `explore.md` exists and there is neither `grill.md` nor `proposal.md`, stop: `/opsx-workflow:grill <name>` first, even when 待決 is empty. If `grill.md` exists but an item in 待決 still carries `waits on gate:`, stop the same way. If there is no `grill.md` but `proposal.md` exists and 待決 still lists an item, stop the same way: a 待決 added after propose started still needs grill. The router says the same. The exception is a card whose kind is chore or bug-fix (`../../references/continue.md`, "Light flow"): do not stop; write each open 待決 item as one 假設 sentence at the end of proposal.md's What Changes, and carry on. Before you write a 假設, read the user's rulings: the sentences in inbox.md that `../grill/SKILL.md` counts as rulings, and the decisions.tsv rows the plugin's `bin/lib/rulings.py` counts as user rulings: who 你 and tag 已決定, but not a row with 代跑結果, 依使用者裁示： or 使用者既定規則 in it, not a 併進： row, and not the answer to a gate with `needs: run` or `by: coordinator` (its fifth column names that gate), since those are pasted command output or the coordinator's paraphrase. A 假設 never contradicts a ruling; where it would, write the 假設 the way the ruling says. Confirm the kind in 2b first: if 2b changes it to anything else while there is neither `grill.md` nor `proposal.md`, stop and route to `/opsx-workflow:grill <name>`.

### 2b. Confirm the kind

`.openspec.yaml` has `kind:` (chosen at dispatch, one of dev / bug-fix / refactoring / perf / experiment / ops / chore). Read explore.md and inbox.md; if the kind is wrong for what the change actually is, change it and record it with `opsx log <name> <your agent name> 已決定 "kind 改 <new>：<reason>"`. The board shows the change. If `kind` is missing (shell made by hand), set it and say so. Apply loads its playbook from this value.

### 3. Get the artifact build order

```bash
openspec status --change "<name>" --json
```

Parse the JSON to get:
- `applyRequires`: array of artifact IDs needed before implementation (e.g., `["tasks"]`)
- `artifacts`: list of all artifacts with their status and dependencies

### 4. Create artifacts in sequence until apply-ready

Loop through artifacts in dependency order (artifacts with no pending dependencies first):

a. **For each artifact that is `ready` (dependencies satisfied)**:
   - Get instructions:
     ```bash
     openspec instructions <artifact-id> --change "<name>" --json
     ```
   - The instructions JSON includes:
     - `context`: Project background (constraints for you — do NOT include in output)
     - `rules`: Artifact-specific rules (constraints for you — do NOT include in output)
     - `template`: The structure to use for your output file
     - `instruction`: Schema-specific guidance for this artifact type
     - `outputPath`: Where to write the artifact
     - `dependencies`: Completed artifacts to read for context
   - Read any completed dependency files for context
   - Create the artifact file using `template` as the structure
   - Apply `context` and `rules` as constraints — but do NOT copy them into the file
   - Show brief progress: "Created <artifact-id>"; `opsx status propose <n>/<total> "<artifact-id>" --change <name>`

   Rules specific to opsx:
   - **proposal.md uses the opsx template's sections, not the fork's instruction text.** The `instruction` JSON still lists the four stock sections; the template on disk adds `Acceptance`, `Testing Decisions`, `Out of Scope`, and all three are filled, never left as comments. Write it as a brief that survives the card sitting unpicked for weeks: interfaces, types and behavior, not file paths or line numbers; what the system should do, not which function to edit. `Acceptance` lines are each independently runnable (command + expected output, or a spec Scenario name) and are what tasks.md's `驗收：` lines point at. An Acceptance line for text being removed asserts what the file says now, not that a grep for the old text prints nothing. `Out of Scope` carries explore.md's 不做 plus anything excluded in this round, so the agent that picks the card up does not gold-plate the neighbors.
   - **design.md Decisions = grill.md's D-ids, verbatim and in order.** Copy `D1 … Dn` with their 理由 / 否決 / 依據 lines and any `已被 D<n> 取代` line; every D has a `依據：` line naming a principle file or the spec it rests on (`../grill/SKILL.md` Output). After writing design.md, run `opsx check <name>` and fill in every D it lists as 缺依據 or 依據沒點名原則檔或規格 before going on. A `找不到「- D<數字>」或「### D<數字>」寫法的決定` line means the check could not read any D in that file: rewrite each D as `- D<n>` or a `### D<n>` heading, then run the check again; do not go on while it prints. A line about a gate (缺依據 or 依據沒點名原則檔或規格 after a gate id, or 照建議代答，沒有判斷) or a `decisions.tsv 第 N 列` line is the coordinator's to clear: list it in your reply as a hint and go on. Never renumber, never merge two Ds, never add a D the user did not decide (an implementation choice you make goes in the prose, not as a D). Review checks each D by id. Before you 寫 design.md 每個 D, Read in full the files in the propose row of `../../references/principles/INDEX.md` 固定讀的清單, once per session.
   - **tasks.md: every task carries two sub-lines**, in the template's shape:
     ```
     - [ ] 1.1 <task>
       - 驗收：<specs/<capability>/spec.md 的 Requirement / Scenario 名>
       - 測試：<the test file apply writes first, e.g. packages/db/src/kb-export.test.ts>
     ```
     A task with no verifiable behavior (moving files, pure config, docs) writes `測試：無 · <reason>`, and you must be able to say why. Apply writes that test before the code and review refuses a task whose test is missing, so a vague 驗收 here becomes a blocked review later. When the Scenario a task's 驗收 names has an Examples table, its 測試 covers every row of that table (the instruction's 與 tasks 的關係 says the same), because review checks the table row by row and a row with no test is a finding.
   - **Specs follow the Gherkin rules in the specs instruction.** Write each spec.md from the `instruction` that `openspec instructions specs --change <name> --json` returns, and open `references/gherkin.md` when you want a worked example; this line does not repeat either of them. The rules exist for the people who check the work later. The instruction asks for a positive and a negative Scenario per Requirement so the spec says what must not happen as well as what must, and when one rule has to hold for several sets of values it asks for a Scenario Outline whose Examples table carries the boundary values, so review can match each row to a test instead of trusting that "the edges" were covered. Scenario names are still what 驗收 points at. Every failure branch grill settled (error, unmet precondition, audit, what the user sees) gets its own negative Scenario and a task whose 測試 asserts it, so apply writes that test before the code.
   - **Merged items in inbox.md.** Each `## 併入：<time> <source>` section in inbox.md is a problem another agent's card was merged into this one. Before writing tasks.md, every such section either becomes a task (name its `- id:` in the task line) or is split out with `opsx split-out <name> <id>` when it does not belong in this change. One left in place with no task is lost once the card archives.
   - **Keep the card within its size limits.** A section holds at most 6 tasks, and a card holds at most 5 sections and 30 tasks; a larger card is too much for one review and one logic map. A sub-change counts as a section and its tasks count toward the 30; a `## R<N>.` section sent back by review or pr does not count. Each card folded into this one is a section, whatever subsystem it touches, and tasks about the same thing go in the same section. When a section runs over 6, cut it into a sub-change in the same PR (5b steps 2 to 4, for that section only) and leave the other sections on this card as they are. When the card runs over 5 sections, move the extra sections to a new card (`opsx new` with `--standalone "超過一張卡的上限"`, copying those sections' 已知, decisions and tasks and naming this card as the source), then write a `type: decision` gate that tells the user what moved where and why. Leave out its `建議:` line so it reaches the user instead of the coordinator. `opsx check <name>` names every limit the card breaks.
   - **Cut tasks as tracer bullets, not layers.** Each task is a thin vertical slice through every layer it touches (schema, API, UI, test), demoable or verifiable on its own, in the order a user would hit it. "All the schema, then all the API, then all the UI" is the shape that leaves nothing testable until the end and nothing shippable if the card stops halfway. Mark a task that needs a human decision mid-way (design review, product call) as such so apply writes a gate instead of guessing; prefer tasks that do not.
   - proposal.md and design.md go through `../technical-writing/SKILL.md` then `../unslop/SKILL.md` before you move on.

b. **Continue until all `applyRequires` artifacts are complete**
   - After creating each artifact, re-run `openspec status --change "<name>" --json`
   - Check if every artifact ID in `applyRequires` has `status: "done"` in the artifacts array
   - Stop when all `applyRequires` artifacts are done

c. **If an artifact requires user input** (unclear context):
   - Use **AskUserQuestion tool** to clarify
   - Then continue with creation

d. **In autopilot** (the router line carries `autopilot：`), never use AskUserQuestion. Unclear context that is a product choice, or a decision that is hard to undo, becomes a gate in `gates.md` in grill's format (`../grill/SKILL.md`, "In autopilot"), and you stop there. Anything else, make the call, say it in design.md's prose (not as a D), and log it in decisions.tsv. A change missing from the workplan gets its own feature and PR named after the slug (when 5b applies, that PR is the main change's PR and its sub-changes go into its `changes[]`), instead of a question about which PR group it belongs to.

### 4c. Sub-change shells

When `openspec/changes/<name>/subs/` exists, `<name>` is a main change (`../../references/work-split.md`). The openspec CLI sees only the main shell, so:

- The main shell's tasks.md has one item per sub-change, in workplan `depends-on` order. Write each as ``- [ ] 1.1 `<子 change 名>`：<說明>``, the sub-change name wrapped in backticks (反引號) right after the number: `opsx stack` finds the item by that name and refuses a bare one. Each item's `驗收：` points at that sub-change's spec and its `測試：` at the test files the sub-change's tasks name. Checking it off means that sub-change is committed on the PR branch.
- Each `subs/<sub>/` gets proposal.md, specs/<capability>/spec.md, design.md and tasks.md from the same templates and rules as above. Its design.md cites the main shell's D-ids rather than inventing new ones; it holds at most 6 tasks, like any section.
- The main shell's specs/ holds the union of the sub-change specs, because archive merges only the main shell's specs. A sub spec that changes is copied to the main shell.
- Last, run `opsx check <name>`. Any line it prints, except the gate lines step 4 lets through and the `少了 scenario` lines below, is a missing piece: fix it and run again. A `"<requirement>" 少了 scenario "<title>"` line does not fail the check: archive would drop that scenario from the main spec, because a MODIFIED requirement replaces the main one whole. Copy the scenario back into the MODIFIED requirement, or, when dropping it is deliberate, say in design.md which scenario goes and why; a `"<requirement>" 在主規格 <cap> 找不到` line on the same output usually means a rename without a RENAMED section. While it fails, do not continue to `/opsx-workflow:apply`. A line starting `workplan.yaml: mr:` is not yours to fix: write a `type: decision` gate (set that PR's `mr:` to `none` and archive without an MR, or delete the line and open one) and stop; when the answer arrives, edit `openspec/workplan.yaml` accordingly and run the check again.

Run `opsx check <name>` for every change, not only a main change with `subs/`: it also checks the card's fact fields (`kind_of_work`, and `impact` plus `evidence` for an incident) when an agent opened the card, and for every card this one opened.

### 5. Update workplan

If `openspec/workplan.yaml` exists, check whether this change is already listed:
- **Listed** → verify status is `pending`, no action needed
- **Not listed** → ask which PR group it belongs to (show existing PR groups from workplan), then add it. PR name must match `[a-z][a-z0-9_-]{0,31}` (it becomes the herdr agent name); branch `{feat|fix|chore|refactor|docs|sec}/<slug>/mikaela`; `depends-on` from design.md. When the change touches only `openspec/`, add `mr: none` to the PR (`../explore/SKILL.md`, after the workplan example).

If no workplan exists, create it with this one feature / PR / change; the commit gate turns on once the file exists.

### 5b. Several changes from one discussion

When this proposal produced more than one change, make them sub-changes of one main change by default, in one PR:

1. The card you are proposing is the main shell (`<main>`); do not create another one, since 4d and step 5 already gave this card its PR.
2. Each change goes under `openspec/changes/<main>/subs/<sub>/` with `inbox.md` (frontmatter `parent: <main>`, `depends-on: [<sibling>]`) and `.openspec.yaml` (`schema: opsx`, `kind:`, `parent: <main>`), the same as `../explore/SKILL.md` "Splitting a big card" step 1.
3. In `openspec/workplan.yaml`, add the sub-changes to its existing PR's `changes[]` with their sibling `depends-on`, and remove only this card's own entry; other changes in that PR stay.
4. Write the sub shells per 4c and rewrite `<main>`'s tasks.md in 4c's one-item-per-sub-change form, then run `opsx check <main>`.

Give a change its own PR only when it both ships on its own and must be reviewed separately, and write why it cannot be a sub-change in its proposal.md (copy the reason from the split gate's `main change` line when explore wrote one). Separate PRs name in `depends-on` only what they really need. `opsx chain` uses exactly that field: children that depend on the same merged parent are fanned out to subagents by the parent's pane (`../../references/fan-out.md`); a chain of `depends-on` is worked one after the other in one pane.

### 6. Show final status

```bash
openspec status --change "<name>"
```

Then check whether main already holds the same work: run `git fetch <primary remote> main` (the remote the `pr` skill's step 1 picks; when the fetch is denied or fails, say so and go on with the local ref), then `opsx overlap <name> --repo <主 checkout absolute path>`. It prints one line `<sha>\t<subject>\t<shared files>` for every commit merged into main since the card's branch point (or its `created` date when it has no branch yet) that touches a file the new tasks.md names.

- It prints nothing: carry on, no gate.
- It prints lines: write a `type: decision` gate in gates.md with the output pasted in, asking whether to carry on as planned or stop and narrow the scope. Recommend carrying on when the only shared file is one that many changes touch (a `SKILL.md`, say) and the commit subjects are about something else; recommend narrowing when a commit's subject describes this card's problem.
- It exits non-zero: stdout is empty then too, so this is not "nothing overlaps". Write a `type: decision` gate with its stderr pasted in, asking whether to carry on without the check or stop until it runs.

### 6b. Release the pane for a card that stops at propose

Every card whose inbox.md `## 派工指示` has 「做到 propose 完成就停」 takes this step, whatever its priority, including a card the coordinator filled from the inbox; it replaces the Output section's hand-over. Such a card was dispatched only to get it proposed, and `opsx coordinate` dispatches its apply later in a fresh pane, ranked by priority and held by the same slot limits as every other 待指派 card. So once the artifacts are written and `opsx check <name>` prints no line other than the gate lines and `decisions.tsv 第 N 列` lines step 4 lets through, run `opsx release <name>` and stop: 不接 apply, and open no gate asking whether to dispatch it. The release marks the dispatch entry so that the Stop hook lets this pane stop, `opsx reap` closes it once the agent is idle, and the board puts the card back in 待指派. Continuing to apply here would hold a pane the coordinator did not budget for; running `opsx stop` instead would mark the card as stopped by a human, and the coordinator never dispatches it again.

A card without that note continues to apply as usual.

## Output

After completing all artifacts, summarize:
- Change name and location
- PR group (from workplan, if exists)
- List of artifacts created with brief descriptions
- What's ready: "All artifacts created! Ready for implementation."

Then continue to `/opsx-workflow:apply <name>` per `../../references/continue.md`: invoke it now unless a gate is open, `opsx check <name>` still prints lines other than the gate lines step 4 lets through, or step 6b released the pane. Apply switches to the PR's branch itself.

## Artifact Creation Guidelines

- Follow the `instruction` field from `openspec instructions` for each artifact type
- The schema defines what each artifact should contain — follow it
- Read dependency artifacts for context before creating new ones
- Use `template` as the structure for your output file — fill in its sections
- `context` and `rules` are constraints for YOU, not content for the file. Do NOT copy `<context>`, `<rules>`, `<project_context>` blocks into the artifact.

## Guardrails

- Create ALL artifacts needed for implementation (as defined by schema's `apply.requires`)
- Always read dependency artifacts before creating a new one
- If context is critically unclear, ask the user — but prefer making reasonable decisions to keep momentum
- If a change with that name already exists, ask if user wants to continue it or create a new one
- Verify each artifact file exists after writing before proceeding to next
