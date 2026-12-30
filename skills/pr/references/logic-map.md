# The logic map: built once, after the MR opens

`/opsx-workflow:pr` step 5c reads this file. A card gets one map. The user judges the PR by it, so it is built when review is done and the MR exists, and nobody builds it again when the head moves: not after main is merged, not after CI is fixed, not after the user's rulings are applied. Rebuilding on every push is what used to keep cards looping before the user had seen any version. What the card changed between the map's sha and the version handed to the user is listed in the message of `/opsx-workflow:pr` step 6, from `opsx post-review <slug> --from-map`, not by a new map. What changes after the user has approved is checked by `opsx post-review`, not by a new map.

## Contents

- Build the map
- When it fails
- Handle the rows
- What the marks mean

## Build the map

Skip this section when the line under `## 邏輯表` in report.md is `openspec/changes/<slug>/logic-map.md · <sha>` for this card, whatever the sha, or starts with `skip：`. The card already has its map, or the user waived it. The one exception is a card the user has not approved yet whose logic-map.md is gone from its directory: build the map again then, because the card does not reach 等你審 without a map the user can open.

When the line under `## 邏輯表` is missing but logic-map.md is still in the card's directory, `logic-map.started` exists and holds a full 40-character sha, logic-map.md is newer than it, and no `logic-map-failed-<n>` gate is open, the map was built and only its line was lost: write the line back as `openspec/changes/<slug>/logic-map.md · <the first 7 characters of the sha in logic-map.started>` and skip the rest of this section. Do not build the map again: a new map would drop the ` · 已修`, ` · 已裁` and ` · 開卡` marks already written in its 決定 cells, and the user would be asked to rule on those rows a second time. When any of these fails, a missing or empty sentinel included, build the map as below. A shell test such as `-nt` counts a missing sentinel as older, so check that the sentinel exists first.

Look first at the newest `## logic-map-failed-<n>` gate in gates.md. When it is open, repeat its question and stop; open no new gate. When it is answered and the line under `## 邏輯表` is a `產表失敗：` line, continue by that answer (see "When it fails") instead of starting at step 1: after a relaunch the answer arrives only as a prompt, and starting over would fetch again and drop a waiver.

1. Run `git fetch <remote> main`, with `<remote>` from pr step 1. A stale local `main` gives an old merge-base, and the map would include other people's commits. When the fetch exits non-zero, fail with `產表失敗：fetch 失敗`. Never fall back to the `<remote>/main` already on disk, since nothing shows it is current. `opsx map-range` fetches the target branch itself in step 3, every time, and fails when that fetch fails, so a stale local weekly branch cannot widen the range either.
2. `<map path>` is the absolute path of `openspec/changes/<slug>/logic-map.md` in the checkout that holds `openspec/`. In a dispatch worktree that is the main checkout, not the current directory.
3. Run `opsx map-range <slug> --repo <main checkout>` from this checkout as its own Bash call. It prints the range against the card's target branch, the branch `opsx target-branch <slug>` names (the MR's target, else the newest `YYMMW[1-5]` weekly branch on the remote, else `main`), and leaves out the code of the card's workplan dependencies that have not merged. When it exits non-zero, fail with `產表失敗：<the first line of its stderr>`. Never fall back to `<remote>/<target branch>...HEAD`: that map would list the dependencies' code as this card's.
4. When the card's inbox.md frontmatter has `spec:`, run `opsx spec-paths <slug> --repo <main checkout>`. It expands the field and prints one absolute path per line. When it exits non-zero, spawn nothing and fail with `產表失敗：規格讀不到 <path>`, the path its stderr names. Whether or not the card has `spec:`, run `opsx mr-ref <slug> --repo <main checkout>` as its own Bash call. It prints the short number of the first URL under `## MR` in report.md, `!<n>` for a GitLab merge request and `#<n>` for a GitHub pull request, and prints nothing when it cannot tell which. The subagent never reads report.md, so this line is the only way the map's title gets the MR number.
5. For every item under `### Consider` in report.md whose line ends with `· 接受`, alone or followed by one full-width `（…）` note, add a D to design.md unless a D already quotes that item's full text. Compare by the full text, not by file:line: an item may have no file:line, and two items may share one, so a rerun of this step adds nothing twice and each item gets its own D. Number it after the largest D there. The D states that the current behavior the item describes is kept. Its 理由 line reads `<使用者|協調者代決> report.md Consider 已標接受：<the item's full text>`, and under it goes the line `依據：規格 report.md「Consider」——<使用者|協調者>標接受`. Write 使用者 only when decisions.tsv shows the user added the mark; otherwise write it as 協調者代決, so the map shows it to the user as the coordinator's pick and never treats it as the user's ruling over the spec. The map sorts its ⚠ marks only against design.md's D, so an accepted item without one would be put in front of the user again. An item that ends with `· 開卡 <slug>`, or carries no mark, adds nothing to design.md.
6. Write the sentinel file `logic-map.started` next to `<map path>`, holding the head sha. Only a map newer than the sentinel counts as this run's.
7. Spawn one fresh subagent with the Agent tool (general-purpose). The prompt is exactly these lines, with absolute paths written in:

   ```
   repo: <absolute path of this checkout>
   range: <the line `opsx map-range <slug> --repo <main checkout>` printed>
   output: <map path>
   design: <absolute path of `openspec/changes/<slug>/design.md` in the same checkout as `<map path>`>
   spec: <only when the card's inbox.md has `spec:`: the paths `opsx spec-paths` printed, comma-separated>
   mr: <only when `opsx mr-ref` printed a line: that line>
   Load <absolute path of ../../logic-map/SKILL.md, next to the pr skill> and follow it.
   ```

   Without `spec:`, leave that line out. When `opsx mr-ref` printed nothing, leave the `mr:` line out and build the map anyway: a missing MR number is not a failure. Nothing else goes into the prompt: no proposal, report, tasks, explore, grill, conversation, PR title or description. The map exists to show where the code and the intent differ, and an agent that has read the intent describes the intent. design.md and the card's spec are the two exceptions, and the logic-map skill reads them only after the condition tables are final, to sort the ⚠ marks.
8. When the subagent succeeds and `<map path>` is newer than `logic-map.started`, write one line under `## 邏輯表` in report.md, replacing whatever line is there and adding the heading when it is missing:

   ```
   ## 邏輯表
   openspec/changes/<slug>/logic-map.md · <head sha 前 7 碼>
   ```

## When it fails

Without the Agent tool (codex, for example), never build the map in this session: it has read the intent. The failure line is `產表失敗：無 Agent 工具`. When the subagent fails, or `<map path>` does not exist or is not newer than `logic-map.started` afterwards, it is `產表失敗：<the first line of its report>`; a first line `產表失敗：規格讀不到 <path>` is such a failure. Never drop the `spec:` line and spawn again.

Write the failure line as the one line under `## 邏輯表`, then write a gate in gates.md and stop. The card stays at pr: there is nothing for the user to review without a map. Name the gate `logic-map-failed-<n>`, where `<n>` is one more than the largest number among the `## logic-map-failed-<n>` gates already in gates.md, so two gates never share a name. Its shape depends on the failure line:

- `產表失敗：fetch 失敗`: `type: decision` with `needs: run`. 建議 is the command `git -C <absolute path of this checkout> fetch <remote> main`, run in the user's own terminal, then answer the gate.
- `產表失敗：無 Agent 工具`: `type: decision`, options `派一個 claude pane 重產 (Recommended)` | `這張不要表，直接放行`.
- `產表失敗：規格讀不到 <path>`: `type: decision`, options `修 inbox.md 的 spec: 再重跑 (Recommended)` | `這張不要表，直接放行`. A wrong path is mechanical: rerunning without fixing it fails the same way.
- any other `產表失敗：<reason>`: `type: decision`, options `重跑產表 (Recommended)` | `這張不要表，直接放行`.

When the answer arrives:

- fetch gate: compare the modification time of the file `git rev-parse --git-path FETCH_HEAD` names with the gate's `opened_at`. When the file is newer, the user fetched into this worktree: skip step 1 and continue from step 2. When it is not newer, or the file does not exist, write another fetch gate that states the file's time (or `FETCH_HEAD 不存在`), and stop again.
- 重跑產表: start again from step 1.
- 修 inbox.md 的 spec: 再重跑: change the `spec:` line in the card's `inbox.md` frontmatter to the spec files that exist for this card (for a shell, the spec file of every feature it covers, features merged into it included, plus the shared files on lead's fixed list, spec-appendix, spec-shared and spec-design-full, the way lead's intake writes them), then start again from step 1. When you cannot find them, do not start again: the files are missing and only the user can export them. Write the next `logic-map-failed-<n>` gate, `type: decision`, options `你匯出規格檔、改好 spec: 後重跑` | `這張不要表，直接放行`, with no `建議:` line and no `(Recommended)` label, and stop.
- 你匯出規格檔、改好 spec: 後重跑: start again from step 1.
- 派一個 claude pane 重產: a session that has the Agent tool starts again from step 1. One without it runs `opsx log <slug> <your agent name> 已決定 "等 claude pane 重產"` and stops; the card is dispatched to claude again, and that pane builds the map.
- 這張不要表，直接放行: write `skip：使用者放行（logic-map-failed-<n>）` as the line under `## 邏輯表`, then go on to pr step 6. Only the user waives a map; a coordinator's answer does not count.

## Handle the rows

Read the map's `### Review Findings` rows and the subagent's final report, which gives each row's node, 位置, class and options; the file carries none of them. In a session that did not build the map there is no report: take the node from the row's 功能 cell and the 位置 from that node's row in the condition table, and write the options yourself.

Scope each row first, by the 範圍內／範圍外 rule of `../../review/SKILL.md` Step 3. A row whose node is marked （既有）, or whose scenario happens on main too, is 範圍外: open a card for it the way the 範圍外 bullet of that skill's Step 4 does, and append ` · 開卡 <slug>` to its 決定 cell. It is not put in front of the user as a ruling. Then, for the rows in scope:

- **「要改：違反 design Dn」 or 「要改：違反規格 <source>」.** Read the code at the 位置 and the D or spec entry it names. When the code really contradicts it, the decision was made already, so nobody is asked: add one task to a new `## R<k>. 邏輯表` group in tasks.md, numbered after the largest `## R<k>.` group there, with `驗收：` naming the D or the spec entry and a `測試：` regression test. When all such rows have their task, continue to `/opsx-workflow:apply <slug>`; apply comes back to pr, which pushes the fix and marks the row ` · 已修 <sha>`. When the code does not contradict it, do not fix anything: the map and the code reading disagree, so list the row for the user like a 「待決定」 row, with the options 改程式照 <Dn 或規格> | 改 <Dn 或規格> 照現在的程式 | 維持現狀.
- **「待決定」 or 「待決定（沒有 design.md）」.** Open no gate. Leave the row as it is and list it in the message to the user (pr step 6) with its 2 to 4 options, the first marked Recommended, so one reply answers them all.

A `程式整理` mark from the final report, a `協調者代決：design Dn` line, a 照 design D line, a 照規格 line and a 改規格 line are for the user to read. They are not rulings.

## What the marks mean

`opsx merge` and the board read the end of the 決定 cell. Nothing may follow the mark in the cell, or the row counts as unhandled and blocks the merge.

| Mark | Written when |
|---|---|
| ` · 已修 <sha>` | the fixing commit is pushed |
| ` · 已裁 D<n>` | the user's ruling is in design.md as D<n> (`../../babysit/SKILL.md` step 1) |
| ` · 開卡 <slug>` | `opsx new` printed that slug |

Write a mark only after its action landed, so a crash in between never leaves a mark pointing at something that does not exist.
