# Fan-out: one pane coordinating subagents

When a parent card merges and more than one child card is ready, `opsx chain <parent>` registers every child in `dispatch.json` with `via: <parent>` and `herdr_name: <this pane's herdr name>`, and prints one line per child: `chain: fan out <slug> · <branch> · <kind> · /<stage> · from <remote>/main`. `<remote>` is the repo's primary remote: `gitlab` when it exists (in Acmecorp-AI and Acmecorp-Infrastructure `origin` is only the GitHub mirror and can lag behind the merge), otherwise `origin`. From then on this pane does none of the cards itself. It spawns, relays and opens gates.

## What goes to a subagent, what stays in the pane

| Work | Who |
|---|---|
| A child card's apply, review and pr, when its tasks need nobody | a subagent |
| Anything that needs the user: a level-two action without a grant, a product choice | the pane, as a gate in that card's `gates.md` |
| Two cards where one depends on the other | the pane runs them one after the other, never in parallel |
| Merge (`/opsx-workflow:babysit merge <sha> <slug>`) | the subagent that owns the card, because the grant gate reads the card from the branch of the directory the command runs in |

A subagent has no herdr agent name. `opsx answer` and the board cannot reach it, so a subagent never waits for the user. It reports and stops.

## Spawning

One Agent call per child, `isolation: "worktree"`, `run_in_background: true`. The brief must contain:

- First commands: `git fetch <remote>` and `git switch --no-track -c <branch> <remote>/main` (both from the `chain:` line). Without `--no-track` git tries to write `.git/config`, the sandbox refuses, and the worktree is left half switched.
- Before anything else: read the `## 派工指示` section of `<top>/openspec/changes/<slug>/inbox.md` (write the main repo's real path in place of `<top>`: the parent of `git rev-parse --path-format=absolute --git-common-dir`, not `--show-toplevel`, which in a worktree points at a tree with no `openspec/`) and follow it. If `<top>/openspec/changes/<slug>/` does not exist, the path is wrong: report `NEEDS-USER <slug>` instead of starting. No section, or no entries in it, means start as usual. The router reminds a pane of these notes on every prompt, but a subagent's turns never reach the router, so a note written before the card was dispatched is read here or not at all. If a note contradicts a D in the card's `design.md`, do not pick a side: report `NEEDS-USER <slug>` with the note, the D id and the options.
- The workflow: call the `apply` skill for `<slug>`; it continues through `review`, `pr` and `babysit` itself (`continue.md`), so do not call them again. Name the skill; a subagent that is not told invents its own process.
- What the parent card changed: its file list (`git show --stat` of the merge) and the D-ids in its `design.md` that the child builds on. The subagent starts with none of this pane's context.
- For a sub-change that writes delta specs: the two delta rules of apply skeleton step 1 (a requirement that contradicts or repeats one in the main spec is a MODIFIED under the old name, or a RENAMED and then a MODIFIED when the old name is stale; a MODIFIED keeps the old scenario titles word for word, and when the requirement as a whole lacks a （正例） or a （反例） scenario it adds one new scenario for each missing mark), and the check before reporting: run `opsx scenario-check <主>` and `opsx check <主>`, and report `DONE` only when neither prints a line that points at your own sub-shell `subs/<子>/` or at a capability your sub-change writes. A 依據 line, a gate line, and a line about a dropped scenario whose reason design.md already states are not yours to fix: paste them into the `DONE` report as they were printed. Fix the lines that are yours; when one is still printed after two rounds, report `NEEDS-USER <子>` with the validators' raw output pasted in, never retyped as your own list. Bringing the whole card's output to nothing is the session's job once every sub-change is done.
- The report contract: finish with `DONE <slug> <MR url>`, or `NEEDS-USER <slug>` followed by the question, the options and the evidence. Commit and push before reporting, because the harness may remove the worktree once the subagent ends.

## Relaying

Prompts for a fanned-out card reach this pane prefixed with the card's slug:

| Prompt the pane receives | What the pane does |
|---|---|
| `[<slug>] 有新的派工指示，Read inbox.md 的 ## 派工指示` | SendMessage that card's subagent to read the `## 派工指示` section of `<top>/openspec/changes/<slug>/inbox.md`, with the real path written in; the relative `inbox.md` does not exist in its worktree. A card whose subagent is not spawned yet (it waits on another card) needs nothing: its brief reads the file when it starts. This is not the "cannot be reached" case below |
| `[<slug>] <answer text>` | SendMessage the answer to that card's subagent |
| `/opsx-workflow:babysit merge <sha> <slug>` | SendMessage the subagent: run `/opsx-workflow:babysit merge <sha>` in its own worktree |
| `[<slug>] stop` | stop that subagent (TaskStop); its branch and worktree stay |

If the subagent cannot be reached (it ended and the worktree is gone), write a gate (`type: decision`) in that card's `gates.md`: the card has to be re-dispatched (`opsx stop <slug>`, then 指派 on the board).

When a subagent reports `NEEDS-USER`, write the gate (`type: approval | decision`; add `needs: run` when the user must run a command; add `waits-on: <card name>` on a `decision` that waits for another card to merge) in **that card's** `gates.md`, not the parent's, then keep relaying for the others. The answer comes back as `[<slug>] …`.
