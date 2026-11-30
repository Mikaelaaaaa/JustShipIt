---
name: pickup
description: "Resume or take over a prior agent's in-flight work from a transcript, a worktree, or a pushed branch. Read the prior trail, don't redo it. Use for 'pick up where X left off', 'take over this branch', 'continue the half-done change'."
---

# Pickup

(Upstream: pstack playbook `session-pickup.md`.)

**You own the resume point. Read the prior trail, don't redo it.**

1. Locate the prior trail. A local transcript under `$CLAUDE_CONFIG_DIR/projects/<slug>/` (`~/.claude/projects/<slug>/` only when `CLAUDE_CONFIG_DIR` is not set or empty; the slug rule is in the Paths table of `../../references/harness-claude-code.md`; do not glob across `projects/*/`, that crosses workspace boundaries and reads private chats from unrelated projects), a pushed branch, or a worktree with uncommitted edits and a `wip:` commit (see the `pause` skill). Read and Glob do not expand environment variables, so list the transcripts with `ls -t "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/"*.jsonl`. The newest file is usually this session's own transcript, named `$CLAUDE_CODE_SESSION_ID.jsonl`; skip it and read the newest of the rest. Read the metadata overview and last messages first, then scan back for the decision points. Parse a long transcript in a subagent and keep the reduced timeline in the main thread (the **principle-guard-the-context-window** skill). Pick each subagent's reasoning level for the job.
2. Reconstruct operational state. The branch and worktree, what already landed (`git log`, `git diff` against the base), the open todos, the decisions made. In this plugin that also means the change directory: `openspec/changes/<slug>/tasks.md` (what is ticked), `decisions.tsv`, `report.md`, and any gate the prior agent wrote. The prior trail is authoritative input. Resist the bias to re-derive it.
3. Diff done vs pending. Compare what shipped against what was planned, name the resume point, do not re-run the prior repro or redo completed work. A "let me verify from scratch" pass means you're treating the trail as untrustworthy when it's authoritative.
4. Route the remaining work to the matching playbook and pick the verdict: continue the execution, ship a finished recommendation, ratify or override a prior conclusion, or postmortem a failed run. The pickup skill ends here. The routed playbook (`apply` with the change's kind) owns the rest.
5. Verify the inherited claims against the original goal on the real artifact (the **principle-prove-it-works** skill). A passing prior self-report is not the proof.

**Reply:** where the prior agent stopped, what you inherited vs redid (ideally nothing redone), the resume point, and the outcome.
