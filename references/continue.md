# Continue to the next node

Every node of the main flow ends by starting the next one in the same session. Nobody types the next command. This holds for every kind and for both modes: interactive changes how permissions are asked, not whether the flow continues.

| Node done | Next | Condition to continue |
|---|---|---|
| explore | `/opsx-workflow:grill <slug>` | kind is not chore or bug-fix, whether 待決 is empty or not |
| explore | `/opsx-workflow:propose <slug>` | kind is chore or bug-fix |
| grill | `/opsx-workflow:propose <slug>` | every branch resolved, no gate open |
| propose | `/opsx-workflow:apply <slug>` | tasks.md written, every applyRequires artifact done |
| apply | `/opsx-workflow:review <slug>` | every task checked, tests green |
| review | `/opsx-workflow:apply <slug>` | `待修（範圍內）` has items |
| review | `/opsx-workflow:pr <slug>` | no `待修（範圍內）` item left open (Consider does not count) |
| pr | `/opsx-workflow:apply <slug>` | the logic map has a row that contradicts design.md or the spec, now a task |
| pr | stop（等你審） | MR opened, logic map built, message written: the user reviews now |
| 等你審 | `/opsx-workflow:babysit <slug>` | the user approved (`opsx approve <slug> --sha <審的版本>`, or 「審過了」 on the board); with a ruling still to build, babysit sends it to apply first |
| babysit | stop | the five merge conditions are green: merging is the user's |

How:

1. Check `openspec/changes/<slug>/gates.md`. Any entry with `status: open` → stop, reply with the gate's question. The user's answer resumes the flow.
2. The condition in the table is not met → stop, say which condition failed and what fixes it.
3. Otherwise invoke the next skill with the Skill tool (`opsx-workflow:<next>`, args `<slug>`) in this turn. Do not ask "shall I continue", do not just name the next step.

The 派工指示 「做到 propose 完成就停」 binds only the work before propose: only once the card has tasks.md, whoever invokes apply (the coordinator's dispatch, review sending tasks back, a manual /apply), treat it as done, do not stop for it, and open no gate. Propose itself is the one exception: for every card with that note, whatever its priority, propose step 6b runs `opsx release <name>` and stops without invoking apply, because the coordinator dispatches its apply in a new pane.

Merging is never part of this chain. The flow stops twice for the user: at 等你審 after pr, and at "waiting for merge" after babysit.

等你審 is not a gate. Nothing is asked in gates.md, the pane closes, the card holds no slot, and nobody watches the MR: CI and conflicts wait until the user has approved. Do not open a gate to say the card is waiting for review.

A feature session (`opsx dispatch --feature`, the card's dispatch.json entry has `feature`) runs several main changes in one pane. When the card stops at 等你審 after pr, or at "waiting for merge" after babysit, run `opsx next` in the session's worktree: the pane is free then, and no prompt will come to start the next one. It prints `/<stage> <主>` for the next main change of the same feature that has no MR yet, or `none`. On a command, invoke it now: switch to that main change's PR branch (apply step 2 does) and continue. On `none`, stop. Main changes that wait on a merge are woken by `opsx chain` later.

When a feature session receives `[<slug>] stop`, the user stopped that one main change on the board. If you are working on it, stop at once. If the worktree has uncommitted changes, make one `wip:` commit of them on that main change's branch, with `[no-change]` in the message (the commit gate refuses any other commit while no task is checked), so the worktree is clean before anything switches branch; otherwise the next main change's checkout fails or carries the half-done work into the wrong PR. Do not pick that main change up again; `opsx next` skips it because its dispatch.json entry is `stopped`. Then run `opsx next` and continue with what it prints, or stop on `none`. The card comes back only when the user runs `opsx dispatch <slug>`, which sends `[<slug>] /<stage> <slug>` to this session; then switch back to its branch, and if HEAD is that `wip:` commit, run `git reset --soft HEAD^` before continuing, so the main change still ends in one commit.

## The Stop hook enforces it

The text above is not enough on its own, so `hooks/openspec-stop-gate.sh` checks the card's node (`stage_of`) whenever you try to stop. If the next node is grill, propose, apply, review, pr, or babysit and no gate is blocking, it blocks the stop and tells you to invoke that node. At 等你審 it lets you stop.

- A gate that asks 要不要接 / 要不要派 / 要不要繼續 does not count as open. Asking whether to continue is a violation of step 3, not a reason to stop. Only a question the user alone can answer (a product choice, a grant, a conflict) belongs in a gate.
- The hook blocks the same node at most 3 times. On the next stop it writes a gate titled 卡在接 /<node> itself and lets you stop. `stop_hook_active` does not release it.
- Babysit leaves `babysit: <ISO time>` under `## MR` in `report.md`; without it the hook keeps asking for `/opsx-workflow:babysit`.

## Light flow

Small changes do not carry the full ceremony.

- **Skip grill.** A card of kind chore or bug-fix goes from explore straight to propose even when 待決 is non-empty; propose writes each open item into proposal.md as an assumption. Every other kind goes through grill, even when 待決 is empty. The router (`bin/lib/stage.sh`) says the same. Grill runs before tasks.md exists, so only the kind can decide this.
- **A small card** has all of: tasks.md has at most 3 tasks (not counting the `## R<N>.` groups review adds), and the changed files, test paths left out (`tests/` and any file named `*.test.*` or `*_test.*`), share the same first path component in `git diff --name-only <remote>/main...HEAD`, after `git fetch <remote> main` (`<remote>` by `/opsx-workflow:pr` step 1's rule). Only kind chore or bug-fix can be small. A card whose spec has a Requirement describing stored data or the behavior of a migration is not small, whatever its kind or size. Review measures it, because only then do tasks and the diff exist.
- **Review of a small card** runs one merged reviewer (spec conformance and code quality together) and no adversarial one. Any other card runs three.
- **Review runs once.** Reviewers are spawned one time per card. After that, review runs only a confirm pass over the items it sent back and writes `確認: <sha>` in report.md. An item still wrong at its first confirmation goes back to apply once more; at its second it becomes a gate.
- **Consider never blocks the flow.** Consider never opens a gate and never sends the card back to apply. Only an in-scope Bug or Must-fix that needs a user decision and cannot be fixed opens a gate. The user marks each item when they review the MR, and only the merge waits for that.
