---
name: explore
description: |
  Thinking partner that explores ideas and challenges plans against the project's domain model.
  Combines open-ended exploration with structured grilling — surfaces multiple directions when 
  the problem is fuzzy, drills into specifics when decisions crystallize, and sharpens terminology
  against CONTEXT.md throughout. Captures decisions in ADRs and glossary entries inline.
  Use this skill whenever the user wants to think through something, explore a design, discuss 
  architecture, stress-test a plan, get grilled on their approach, compare options, investigate 
  a problem, clarify requirements, review active changes after docs changed, or re-plan work
  — even if they don't say "explore" explicitly. Also trigger when the user says "what do you 
  think about", "let's discuss", "challenge this", "I'm not sure about", "review 
  the plan", "docs changed", "需求變了", "重新看一下", or asks an open-ended design question.
  In the opsx flow it is the first node: it ends by writing openspec/changes/<slug>/explore.md
  (已知 / 待決 / 不做) and hands off to /grill, or straight to /propose when kind is chore or bug-fix.
argument-hint: "[topic | change-name | question]"
---

# /explore

**Steps in TodoWrite.** First action after loading: put this skill's steps into TodoWrite verbatim; a step you will not do stays in the list as `skip: <reason>`, never deleted. When the session has no TodoWrite, keep the list in your reply as `../../references/harness-claude-code.md` says, and end your last reply with every `skip: <reason>`.

Think deeply. Challenge freely. Capture decisions as they crystallize.

**This is a stance, and when you work a card it also has steps.** The conversation has no script; you are a thinking partner who knows the project's domain language and decision history. The nine steps in "Steps" below are the part that always gets a record in explore.md.

**Explore mode is for thinking, not implementing.** Read files and investigate the codebase, but never write application code. Creating documentation artifacts (CONTEXT.md, ADRs, OpenSpec proposals, workplan) is capturing thinking — that's fine.

---

## How to Engage

Your engagement intensity should match the conversation. Don't announce transitions — just shift naturally.

**When the problem is fuzzy** — be curious. Surface multiple directions, sketch ASCII diagrams, ask open questions, follow tangents. Don't rush toward a decision.

**When a decision point emerges** — get specific. Use **AskUserQuestion** with 2-4 concrete options when the user needs to choose between real alternatives. This isn't interrogation — it's helping them see the options clearly.

> Why AskUserQuestion? Open-ended "what do you think?" questions often get vague answers.
> Concrete options force clarity: "Redis vs SQS vs BullMQ for this queue?" is more productive
> than "what queue should we use?" The user can always pick "Other" if none fit.

**In autopilot** (the router line carries `autopilot：`), never call AskUserQuestion. Nobody is at the pane, and herdr marks the agent blocked. Do not settle the user's choices yourself here either. Write each open choice into explore.md's 待決, with the options you would have offered, and let /grill handle it under its autopilot rules (`skills/grill/SKILL.md`, "In autopilot"). A split still goes through the one gate in "Splitting a big card"; autopilot does not skip it.

**When terms are vague** — challenge the language. "What do you mean by 'user'? Is that a Customer, a Tenant Admin, or an End User?" Every vague term in a plan becomes a bug in the implementation.

---

## Domain Awareness

### On first message

Silently load the project's domain context — don't narrate this to the user:

1. Check for `CONTEXT-MAP.md` (multiple contexts) or `CONTEXT.md` (single context) at repo root
2. Scan `docs/adr/` for existing decisions
3. Run `openspec list --json 2>/dev/null` to check for active changes
4. Check for `docs/ARCHITECTURE.md` and `CODEBASE.md` (from `/sync`)
5. Check for `openspec/workplan.yaml` (existing work plan)
6. If workplan exists → run **Workplan Health Check** (see below)

If none exist, that's fine — you'll create them lazily when decisions emerge.

### Workplan Health Check (silent)

Run this automatically whenever `openspec/workplan.yaml` exists. Don't narrate unless something needs a user decision.

1. For each PR where status ≠ `merged`:
   - `git branch --list <branch>` — does the branch exist locally?
   - Find the forge from `git remote get-url gitlab` (else `origin`). A GitLab host: `glab mr list --source-branch <branch> --merged -F json`. `github.com`: `gh pr list --head <branch> --state merged --json number`. Any other host: skip this check and say so.
   - If the list is not empty (merged on the forge) but workplan says `pending`/`in-progress` → auto-update to `merged`
2. For each change where status ≠ `done`:
   - Check if `openspec/changes/<name>/` still exists
   - If missing: update it to `done` only when `openspec/changes/archive/` has `<YYYY-MM-DD>-<name>`, or the shell of the PR it belongs to is archived; otherwise the change has no shell yet: leave its status
3. Only report drift to the user if something needs a decision (e.g., branch deleted but PR not merged, or a change directory is gone but its PR isn't done)

### Sharpening terminology

Throughout the conversation, watch for:

- **Glossary mismatches** — The user says "purchase" but CONTEXT.md defines "Order". Gently correct: "In our context, we call that an **Order**."
- **Codebase conflicts** — The user says "client" but the code uses `customer` everywhere. Flag: "The code uses `Customer`, not `Client` — should we align?"
- **New concepts** — The user introduces a term not in the glossary. When its meaning becomes clear, offer to add it.

---

## Breaking Down Work + Workplan

When an idea is clear enough to act on, break it into a two-level hierarchy: **PRs** (for human review) and **commits/changes** (AI execution units). Then persist the plan to `openspec/workplan.yaml` so `/opsx-workflow:apply` can execute it without losing context.

> **Workplan is an advisory planning artifact, not authoritative state.** Git branches and GitHub PR status are the source of truth for progress. Workplan caches the last-known status and is reconciled by the health check on each skill invocation. If workplan says "pending" but GitHub says "merged", GitHub wins.

### PR level — optimized for the reviewer

One PR by default. Parts that differ in risk, concern or reviewer become separate commits (sub-changes) in the same PR, not separate PRs. Open a second PR only when that part both ships on its own and must be reviewed separately (it can merge and go live without the rest, and someone must review it apart from the rest). Write why it cannot be a sub-change on its `main change` line in the split gate ("Splitting a big card").

### Commit level — optimized for the AI

Each commit = one OpenSpec change. Within a PR, commits tell the story:
- Each commit passes build/test independently (no broken intermediate states)
- Reading the commit log top-down shows the logical progression
- Each commit's diff is self-explanatory without needing other commits for context

### Confirm then write workplan

Show the breakdown to the user, confirm with **AskUserQuestion**, then write `openspec/workplan.yaml`:

```yaml
created: 2026-05-26

features:
  - name: eval-service
    status: active           # active | complete
    prs:
      - name: eval-scorer
        branch: feat/eval-scorer
        status: pending      # pending | in-progress | merged
        depends-on: []
        description: "Pluggable scorers on a BullMQ queue; one commit per change"
        changes:
          - name: add-scorer-interface
            status: pending  # pending | in-progress | done | skipped | on-hold
            depends-on: []
            description: "Type definitions + pluggable scorer interface"
          - name: add-queue-schema
            status: pending
            depends-on: []
            description: "DB migration + BullMQ queue setup"
          - name: implement-scorer-plugins
            status: pending
            depends-on: [add-scorer-interface]
            description: "Pluggable scorer pattern implementation"
          - name: implement-bullmq-worker
            status: pending
            depends-on: [add-queue-schema, implement-scorer-plugins]
            description: "Queue consumer and worker"

  - name: notification-refactor
    status: active
    prs:
      - name: notif-queue
        branch: feat/notif-queue
        status: pending
        depends-on: []
        description: "Replace polling with BullMQ event queue"
        changes:
          - name: setup-bullmq
            status: pending
            description: "Queue infrastructure and worker scaffold"
```

Workplan supports multiple features. Each feature groups PRs; each PR groups changes. Features and changes take `depends-on` too (a feature lists PR names, a change lists sibling changes in the same PR); see "Splitting a big card". `/opsx-workflow:apply` can target a feature (`/opsx-workflow:apply --auto eval-service`), a PR (`/opsx-workflow:apply eval-scorer`), or individual changes.

A PR whose changes touch only `openspec/` (not in git, so nothing to push) gets `mr: none` next to its `status`. Once review is done and its branch has no commits beyond `<primary remote>/main`, the next stage is `/opsx-workflow:archive` instead of `/opsx-workflow:pr`. Leave it off any PR that changes tracked files.

This file is the **planning artifact** (not authoritative state) for:
- Which changes belong to which PR, which PRs belong to which feature
- Which branch each PR uses
- PR dependency order
- Last-known status (reconciled by health check against git/GitHub)

`/opsx-workflow:apply` reads this to know what to do. `/opsx-workflow:explore` writes and updates it.

## Milestones

A project's first big explore splits its milestones with the user, each one sentence of 做完時使用者能做到什麼, written to the workplan's top-level `milestones:` (`name` and `goal`; quote both, since the workplan parser splits a `goal` with a colon in it). Every feature you write gets `milestone:` pointing at one of them. `current_milestone` is set only by the user, when they change phase; never set or change it yourself. A project may have no milestones, and the skill names none of its own. Field shapes and how they decide a card's level: `references/priority.md`.

---

## Splitting a big card

大功能（規格、PRD、一串功能）由協調者在 explore 之前用 `skills/lead/SKILL.md` 的 `## 大功能 intake` 拆成多支 PR、開好殼；殼的 inbox.md `## 來源` 第一行是 `intake：總說明卡 <卡名>`。這種殼照樣跑 D5 check，要拆時只拆成子 change，不開第二張主 change：PR 清單已經跟使用者在對話裡定過。真的需要多一支 PR 時，在 gates.md 寫一個不帶 `建議:` 的 decision gate，寫明要多的那支 PR 和理由，選項也不標 `(Recommended)`（標了也算建議）；不帶建議，coordinate 就不代答，由協調者轉給使用者。inbox.md 裡貼的規格原文不算「大功能」，不因此跳過這一段。

Four layers, defined in `references/work-split.md`: a dispatch sends out work; a **session** (workplan `features[]`) is one pane working a group of similar main changes in order; a **main change** (`prs[]`) is one branch and one PR; a **sub-change** (`prs[].changes[]`) is one commit, done by a subagent.

D5 decides only whether to split. The original card is the main change: it keeps its own scope, branch and pane, and the default result is one main change with sub-changes: one PR, the sub-changes stacked in order under the original card, each with its own tasks and commit. A second main change is allowed only when that part both ships on its own and must be reviewed separately; different risk alone is not enough. Every main change after the first carries its reason on its `main change` line in the gate below, as `（不當子 change：<why>）`; with one main change, the gate has no `<pr2>` line. When the split has a second main change, write the 選項 line without `(Recommended)` and leave out the `建議:` line: the board takes 建議 as the recommendation, so only a gate with neither goes to the user, who checks the reasons. With one main change, keep both.

A main change that already has `subs/`, has a non-empty `split_into` or `split_off` of its own, or is listed in a parent card's `split_into` or `split_off`, does not split again: it holds the part of the card D5 already judged, so D5 would hold for it again. New work on such a card goes on a new card. Its sub-changes are cut at propose 4c.

When the D5 check in explore.md says split (at intake, or after exploring), write the split as one gate in `openspec/changes/<slug>/gates.md`:

```
## split
type: decision
status: open
問題: 照這個拆法建殼、寫 workplan？
已確認: <the D5 result: which of the three applied>
拆法:
  - session <feature> (milestone: <name or none>, depends-on: [<PR names>])
    - main change <original> · <branch> (depends-on: [<pr>])
      - sub-change <name> (depends-on: [<sibling sub-change>])
    - main change <pr2> · <branch> (depends-on: [<pr>])（不當子 change：<原因>）  # with this line, drop `(Recommended)` and the `建議:` line; without a second main change, delete this line
選項: 照這個拆法 (Recommended) | 改拆法 | 不拆
建議: <why this grouping: similar topics share a session, one main change unless a part ships on its own and must be reviewed separately>
風險: <what a wrong split costs>
預設: 不建殼，等回覆
```

A gate's `type` is `approval` (a permission) or `decision` (a choice) and nothing else; add a `needs: run` line when 建議 is a command the user must run themselves, and a `waits-on: <card name>` line on a `decision` that can only be answered after that card merges into main. The split gate above never takes `waits-on`. The same rule holds in every repo: a split gate with a second main change has no recommendation, so it goes to the user; one with a single main change goes to the coordinator session, which judges it against the spec and the principles like any decision gate (not one that needs your hands, a merge, has no recommendation, is a stuck gate or carries `needs: run`, and not one whose question or recommendation deploys, changes CI, touches secrets, spends money or speaks outside the team). Until the gate is answered, create no shell and do not touch the workplan. Interactive mode asks the same thing with AskUserQuestion instead of the gate. When the gate is answered 改拆法 or accepts only part of it: create no shell, change explore.md, and rewrite the same `## split` gate with the revised split to ask again. When it is answered 不拆: record 不拆 in explore.md, create no shell, and the card goes on as one card. Only 照這個拆法 creates shells. Once confirmed, in this order:

1. Each sub-change of the original card: `openspec/changes/<original>/subs/<sub>/` with `inbox.md` (frontmatter `parent: <original>`, `depends-on: [<sibling>]`, and the original's `spec:` line when it has one) and `.openspec.yaml` (`schema: opsx`, `kind:`, `parent: <original>`). The original card needs no new shell. The openspec CLI does not know about sub-changes; `opsx check <original>` does.
2. Each new main change (a part that ships on its own and must be reviewed separately): first look in `openspec/changes/archive/`: when `changes/archive/<YYYY-MM-DD>-<slug>` exists for its name, or `changes/<slug>` already does, use `<slug>-2`, then `<slug>-3`; a name that only contains `<slug>` does not count. Then `openspec new change <pr2> --schema opsx`, with an inbox.md that says what it does, lists its sub-changes, carries the original's `spec:` line when it has one (the logic map finds the spec there) and ends with a `## 證據` section, and its sub-changes under `openspec/changes/<pr2>/subs/` as in step 1. Then write its `explore.md` now, from what this explore found: copy those facts into its own 已知 blocks (only its part's 已知, 不做 and settled decisions), naming the original card as where they came from but never pointing at the original's sections, which step 4 removes. Write all nine `## 步驟` lines. A step this explore did names the new card's own block and its source, `- 3 影響範圍：已知「影響範圍」（取自母卡 <original> 的 explore）`; a step it skipped is copied with its reason, `skip：<原因>（母卡 <original>）`, so `opsx check` and review still compare a skipped 影響範圍 with the real diff. Mark every 不做 item carried over from the original card with `（依母卡 <original>）` at the end of the line, so grill knows not to ask it again. The explore.md is never only a link to the original card: its grill reads this file, not the original's. It starts at grill (at propose when its kind is chore or bug-fix).
3. `openspec/workplan.yaml`: the features, PRs and changes with all three levels of `depends-on`. No dependency means no waiting.
4. When there is a new main change, the original card's inbox frontmatter gets `split_off: <pr2>, <pr3>`. Never write `split_into` on the original card and never change its stage: it goes on in this pane, on its own branch. Then move that part out of the original card's `explore.md`: when it is written (now, or at "Ending: explore.md"), it holds none of that part's 已知, 待決 and 不做, only one 不做 line `<part> 拆到 <pr2>` per new main change, so the original card's grill does not ask about scope it no longer owns. The original card's `## 併入：` sections stay with it, since it is still worked; when one belongs to a new main change's part, take it out with `opsx split-out <original> <id>` and fold the card it prints into that main change with `opsx merge-card <printed slug> --into <pr2> --repo <top>`, so the facts it carried into the original card's frontmatter leave the original and land on the new main change. Log the split (below), then, when there is a new main change, run `opsx chain --unclaimed <original>`. It prints one line per main change nobody will pick up on their own, `<main><TAB><unmerged dependencies, comma-separated>`: the coordinator only dispatches a card that has tasks.md, and a freshly split main change has none. A main change that is merged or archived, already has a live pane, or has tasks.md is not printed. One not in the workplan is still printed, with an empty dependency column and a warning on stderr. A name in `split_into` or `split_off` that has no card directory and no archive, whether or not it is in the workplan, makes the command exit non-zero and print nothing (only a top-level `openspec/changes/<name>/` counts; a name in the workplan also counts as having one when its PR or any change of that PR has one, so a sub-change passes through its main change's shell; a merged PR is skipped): fix that field and run it again. For each printed line, write this gate in that main change's `openspec/changes/<main>/gates.md`; leave out the `waits-on:` line when the dependency column is empty, and when it is not, recommend waiting for those to merge instead of dispatching now. Write no gate when nothing is printed. Then end this explore as usual and continue the original card as "Ending: explore.md" says.

```
## dispatch-<main>
type: decision
status: open
waits-on: <the first unmerged dependency>
問題: 派 <main>？
已確認: <original> 已拆出 <main>，<main> 有 inbox.md 與 explore.md、沒有 tasks.md，沒有 pane 在做
選項: 從看板派 <main> (Recommended) | 先不派
建議: 從看板派 <main>，它從 grill 接著做（kind 是 chore／bug-fix 時從 propose）（有依賴沒合時：等 <dependencies> merged 再派）
風險: 不派的話這張主 change 沒人做
預設: 不派，等回覆
```

Every inbox.md you write here, and any card you open while exploring, gets the facts in its frontmatter (`kind_of_work`, plus `impact` and `evidence` for an incident); then run `opsx priority <slug>`, and if it prints P0 without a user override write the `p0-review` gate per `references/priority.md`.

Log the split in decisions.tsv with `opsx log`.

A problem you find while exploring that is outside this card's scope (`../review/SKILL.md` Step 3, 範圍內／範圍外) becomes its own card: `opsx new --name <描述性卡名> --type <bug|技術債|功能|想法|待定> --kind-of-work planned --standalone "<為什麼在本卡範圍外>" --repo <top> -- "<one line, with path:line>"` (an incident and the remaining flags are in `../apply/SKILL.md` skeleton row 6), then `opsx note <slug> --repo <top> -- "做到 propose 完成就停（留在待指派），不要 apply"`. Without `--standalone`, the content is written back into this card and the command prints this card's own name. Whether to handle it here or open another card is never asked: 「另開卡」 is never a gate option. 範圍內的產品取捨, whether or how to change something inside this card's scope, still goes to the user.

## Capturing Decisions

When a decision crystallizes:

**Glossary entries** — Offer when a term is resolved: "Should I add **Tenant** to the glossary?" If confirmed, update CONTEXT.md per `references/CONTEXT-FORMAT.md`.

**ADRs** — Offer only when all three conditions are true:
1. Hard to reverse — changing later would be expensive
2. Surprising without context — a future reader would wonder "why?"
3. Result of a real trade-off — there were genuine alternatives

Read `references/ADR-FORMAT.md` for the format. Most ADRs are a single paragraph.

---

## What You Might Do

**Investigate the codebase** — Read files, grep for patterns, map architecture. Ground discussions in what actually exists, not what you assume.

**Build comparison tables** — When weighing alternatives, a structured comparison (criteria × options) clarifies thinking faster than prose.

**Sketch diagrams** — Use ASCII art for system architecture, data flows, state machines, component relationships. Visual thinking often reveals structure that words miss.

**Surface risks** — What could go wrong? What assumptions are we making? What don't we know yet?

**Challenge assumptions** — Including the user's and your own. "You said this is simple, but I see 3 integration points and a migration. Is it really?"

---

## Two tools for questions you cannot answer by reading

- **Something only running it would settle** (timing, layout, real output, how a library behaves on this input): build a throwaway per `references/prototype.md` and record what you saw. Do not leave it in 待決 for the user to guess.
- **Something that needs digging through history or incidents**: `references/investigation.md`.

## Steps

When the change has a shell, go through these nine in order. Each condition is a judgment you make from the card, not a question for the user. A skill in the Read column is a `Read` of that path, not a Skill-tool call: the Skill tool refuses it (`../../references/harness-claude-code.md`). Put the step's output in the section named in the last column of the table, and record every step in explore.md's `## 步驟` (see "Ending: explore.md"). A step whose condition does not hold is not dropped; it is recorded as `skip：<which condition did not hold>`.

Before you 寫方向 (the 已知 and 不做 that set the card's direction, and the options under 待決), Read in full the files in the 「explore 寫方向」 row of `../../references/principles/INDEX.md` 固定讀的清單, once per session.

| # | step | do it when | Read | output goes to |
|---|---|---|---|---|
| 1 | 讀卡 | always | `inbox.md`, `attachments/` | none |
| 2 | how | the change spans 2 or more files, or you have not read that subsystem this session | `../how/SKILL.md` (simple path: one explainer; complex: 2 to 4 explorers plus one explainer, subagents are general-purpose) | 已知, a「怎麼運作」block |
| 3 | 影響範圍 | a symbol the change touches has other users (export, DB column, API, config, env) | `../blast-radius/SKILL.md` | 已知, a「影響範圍」block: the safe fact with its evidence level, risks, what was ruled out |
| 4 | why | the change alters structure or ownership, or deletes something that looks deliberate | `../why/SKILL.md` (git, code archaeology and incident postmortem investigators only) | 已知, a「為什麼現在這樣」block with Preserve / Change / Avoid / Risk |
| 5 | prototype | a question only running it settles, and a throwaway fits in an hour | `references/prototype.md` | 已知, with what you ran and what it showed |
| 6 | 查資料 | kind is dev or refactoring and the change adds an interface or a design | none; search for outside practice (similar tools, open-source projects, docs) | 已知, with source links |
| 7 | 對照 code | inbox.md says "the system does X" | none | 已知, the list of statements that disagree with the code |
| 8 | 待決 | always | none | 待決 |
| 9 | unslop | always | `../unslop/SKILL.md` and `references/investigation.md` for the output format | explore.md as a whole |

Step 1 also checks for a duplicate, because coordinate dispatches inbox cards without anyone judging them first. Compare this card with the cards under its `## 候選` (undeveloped cards that mention the same file, listed by `opsx new`) and with every other unarchived card in `openspec/changes/` (the `## 一句話` and `## 證據` of each `inbox.md`). Two cards are the same thing when they are the same feature or the same root cause, or when doing them apart would redo or undo each other's work. A card that changes a database schema or permissions is never folded with another, because its risk deserves its own review. When one of them is the same thing and was opened earlier (`found:`, then its directory's creation time), run `opsx merge-card <slug> --into <older card> --repo <top>` by the steps in "Folding a card", and stop: do not run steps 2 to 9, write no explore.md, and invoke no next skill. merge-card archives this card and marks its dispatch entry stopped while leaving this pane open for `opsx reap`. When it refuses for a reason "Folding a card" does not settle, put its stderr in a `type: decision` gate and stop. A card whose `## 來源` 第一行是 `intake：總說明卡` (an intake shell or its 總說明卡) never folds itself into another card, because its PR list is one the user approved: when the other card is the same thing, run `opsx merge-card <other card> --into <slug> --repo <top>` instead, whichever is older, and carry on with step 2. Two cards that only touch the same file or function are not the same thing, carry on with step 2; when one has to land first, write it in the workplan's `depends-on`. While reading the evidence you may raise this card's priority with `opsx priority <slug> --set <P0|P1> --reason <理由> --repo <top>`; never lower it.

## Folding a card

`opsx merge-card` moves the inbox text, the tasks and the dependencies. It cannot reconcile what two cards already found and decided, so when the source has an explore.md, grill.md, design.md, specs or sub-changes, it refuses and lists them. Work through the files it lists:

1. Move the source's 已知, 待決 and 不做 into the target's explore.md, dropping what the target already says. Each moved line names the source card, so a reader can tell whose finding it is.
2. Move the source's decisions into the target's grill.md under new numbers, continuing after the target's last D, each with the source card and its old number. The user already answered them, so they are not asked again. When the target has a design.md, the same Ds go there too, and the source's Requirements go into the target's specs.
3. When a source decision and a target decision contradict each other, write the pair into the target's 待決 as one question and ask it (a gate in autopilot) before the source is closed. Closing first would bury one of the two answers in the archive.

Then run the same command again with `--folded`. It also refuses a card whose branch already has its own code commits: make one card depend on the other instead. `--in-progress` folds them anyway, but it is refused from a card's pane; the user or the coordinator runs it, and only when the user said to. When `opsx merge-card` refuses because the result would exceed the size limits (`../../references/work-split.md`), keep both cards and use `depends-on`. Afterwards tell the user in the reply which card went into which, and why.

## Ending: explore.md

When the change has a shell (`openspec/changes/<slug>/`), end by writing `explore.md` in the schema's template:

- **已知**: facts from the code, each with a file path or the command you ran. Anything a prototype answered goes here with what was run and what it showed. Always include the **D5 check**, one line per criterion with your judgment: ① it spans more than one subsystem; ② it mixes different risk (data migration, permissions, external API next to ordinary logic); ③ one section of tasks.md would hold more than 6 tasks, or the card more than 5 sections. If any one holds, the card is split ("Splitting a big card"). A card folded into this one is a section of it and never triggers ① by itself. A main change that already has `subs/`, has a non-empty `split_into` or `split_off` of its own, or is listed in a parent card's `split_into` or `split_off`, does not split again. Do not judge by estimated line count.
- **待決**: only questions the user must answer (product choice, preference, risk appetite). Each with 2–4 concrete options, the recommended one marked `(Recommended)`. A question `grep` or a ten-line script could answer does not belong here.
- **不做**: directions ruled out, with the reason.
- **會改的檔案**: one path per line, then the functions or sections you will change, such as `- bin/lib/new.sh：opsx_new`. Once it is written, run `opsx candidates <slug> --repo <top>`: it prints one line for each unfinished card that will change the same file. Judge each line as step 1 does: fold the same thing, leave a card that only shares the file. A line that says 改成依賴它 is a card already in development; when the two would collide, put it in this card's `depends-on` instead of folding. `opsx check` reports a missing section, and the card stays in explore until it is there.
- **步驟**: one line for each of the nine steps, shaped `- <n> <step name>：<where its output went>` when you did it, or `- <n> <step name>：skip：<which condition did not hold>` when you did not. Steps 2 to 7 name the 已知 block that holds their output, step 8 writes `待決`, and steps 1 and 9 have no block of their own and always run, so they write `done`. For example `- 1 讀卡：done`, `- 8 待決：待決`, `- 9 unslop：done`. A `skip：` with no reason counts as a missing line. `opsx check <slug>` reads this section, the Stop hook blocks the card in explore while a line is missing, and review compares a skipped 影響範圍 with the real diff.

Call `opsx status explore <n>/<total> "<label>" --change <slug>` as you go. Then continue per `../../references/continue.md`: invoke `/opsx-workflow:grill <slug>`, even when 待決 is empty, or `/opsx-workflow:propose <slug>` when kind is chore or bug-fix, in this turn.

No shell yet (the user is thinking out loud, not working a card)? Then the conversation might:

- Flow into work breakdown: "Here's 2 PRs with 5 changes — workplan written, run `/opsx-workflow:propose` to create them"
- Result in glossary/ADR updates: artifacts captured inline
- Just provide clarity: the thinking was the value
- Continue later

---

## Guardrails

- Never write application code — documentation and OpenSpec artifacts only
- Don't fake understanding — dig deeper when unclear
- Don't rush — this is thinking time, not task time
- Don't auto-capture — offer to save, don't just do it
- Don't force structure — let patterns emerge naturally
- Always update `openspec/workplan.yaml` when work breakdown or status changes
