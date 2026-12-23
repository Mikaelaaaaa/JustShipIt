### Dev

(Upstream name: Feature. `dev` is the default kind for ordinary development: new behavior, changed behavior, additions.)

**You own the design. Plan, review, verify.** Delegate implementation. Stay in the lead.

1. `Read ../../../how/SKILL.md` and follow it over the affected subsystem.
2. `Read ../../../architect/SKILL.md` and follow it for the design sketch (single candidate in this plugin).
3. Write the throughput checkpoint as four todo items. A dimension that genuinely does not apply (single file, no fan-out) keeps its item with `n/a: <reason>` rather than being dropped:
   - **Blocking first steps.** Gates run before fan-out.
   - **Independent workstreams.** Disjoint files, services, or layers parallelize. Shared writes serialize.
   - **Shared mutable state.** Default to splitting the target (`Read ../../../../references/principles/separate-before-serializing-shared-state.md`). Serialize only for real invariants.
   - **Smallest safe decomposition.** If one worker is best, name why.
4. Delegate code-writing to a `general-purpose` subagent on the session model (upstream: the configured feature model, default `grok-4.7-xhigh-fast`) with a specific scope (file paths, named data shape and its organizing structure per `Read ../../../../references/principles/model-the-domain.md`, a state machine over scattered booleans, a table/registry over branching, a typed model over repeated shape assumptions, chosen before the delegate writes logic, and success criteria). Pick each subagent's reasoning level for the job. When the implementation admits multiple valid shapes (error handling, abstraction layer, test structure), have the delegate write the shapes down and pick one with a stated reason before it writes logic, and review that pick (upstream routes this through the `arena` skill; this plugin runs a single candidate). Mandatory: no skip-with-reason escape, and Laziness Protocol does not override it (the gain is review separation, not lines saved). A subagent forbidden to spawn satisfies this by owning the diff directly with the same review separation. No "standing by" reply that waits on a nested agent. Comments per `references/comments.md` at the plugin root. Surgical edits, re-ground against the source for upstream-derived files. Port shared-primitive improvements to all consumers and verify each. One change, one commit (upstream says "commit liberally"; here the change's commit lands when its tests are green).
5. Verify on the matching surface. "Inconclusive" or wrong-surface is not a pass. Flag it.
6. Build in small units, each verified green before the next (the Execution half of `Read ../../../../references/principles/sequence-verifiable-units.md`). The units are steps inside the change, not commits: the change still lands as one commit (step 4).
7. If the design is contested, `Read ../../../interrogate/SKILL.md` and follow it before shipping.

Code-coupled work (one feature, one migration) goes to a single owner with the checkpoint inline. That owner fans out internally after the blocking phase. Parent-level fan-out is for slices that produce independent artifacts (audits, cross-subsystem investigations, competing experiments). Rewrite the checkpoint at phase boundaries. Spawn a fresh owner rather than chaining interrupts.

A migration with a RAISE guard check, or one that deletes or updates existing rows, needs dev／prod 唯讀計數 before the MR opens: a read-only count, on dev and on prod, of the rows the guard checks or the migration deletes or updates, because tests on an empty test database cannot show what real data does. Get them while you still have the migration in hand, since `/opsx-workflow:pr` step 1d checks for them; without both counts the MR does not open: write a `type: decision` gate with `needs: run` whose 建議 is each count query and the environment it runs against, naming the connection only by its variable. A migration that only adds a column or a table and touches no existing data needs no count.

**Reply:** what you built, what you chose and why, the throughput checkpoint, open decisions. Tables for design alternatives.
