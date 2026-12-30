---
name: logic-map
description: Turn the code one PR changed into a logic map the user can judge the work by — a numbered feature list, a flowchart whose decision nodes are numbered D1…Dn, and a condition table that gives each node its exact condition in FEEL with the file:line it came from. When producing a map, it reads only the code in the PR's diff range, never the spec, the chat, or the commit messages, so the map shows what the code does rather than what anyone meant it to do; only after the condition tables are final does it read the card's project spec and the change's design.md, to sort each ⚠ mark against the spec first and then against design.md's decisions. Use when a PR is finished and the user wants to check the development work, when the opsx pr stage asks for a logic map, or when someone says "logic map", "邏輯表", "程式邏輯", "畫這支 PR 的邏輯", "他用了哪些邏輯", or "讓我判斷他的開發工作". Also use when the user quotes a line of an existing logic map (a D node, a condition-table row, a Review Findings row, or a sentence of its PR Overview) and asks what a line means, e.g. 「這是啥意思」「邏輯表的 D3 是什麼」「業務說明這句是什麼意思」.
---

# Logic map

When producing a map, you produce one document: `logic-map.md`. The user reads it to decide whether the code in one PR does what they wanted. They will not read the code. Every condition you write is the thing they judge, so a wrong or softened condition is the worst mistake you can make here.

Write in the user's language (Traditional Chinese unless the request is in another language). Follow `../technical-writing/SKILL.md`: short sentences, the real symbol names, one name per thing, no metaphors. The PR Overview paragraph and the Business Model are the exception to real symbol names (see The business parts).

## Inputs

This section is for producing a map. You get a repo path and a diff range, either `<base>...<head>` or `<base>..<head>`, and an output path. If any of the three is missing, stop and say which one. Use the range exactly as given in every git command: a two-dot range starts at a base commit built to leave out the code of other PRs this branch is stacked on, and turning it into three dots would bring that code back. An optional fourth line, `design: <path>`, names the change's design.md. A missing `design:` line is not a reason to stop. An optional `spec: <path>, <path>` line names the card's project spec: one or more files or directories, comma-separated. A missing `spec:` line is not a reason to stop. An optional `mr: <short number>` line gives the MR of this branch for the title (see The business parts). A missing `mr:` line is not a reason to stop.

Do not read `openspec/`, `report.md`, PR descriptions, or commit messages. They say what the author intended. The map exists to show what the code does, so the user can see where the two differ. Reading intent first makes you describe the intent. The exceptions are the file the `design:` line names, the grill.md or explore.md item a design Dn's 理由 line cites (to see who answered it), and the paths the `spec:` line names: read them only in step 6, after every condition table is final.

Besides the changed code, you may read the schema or type definitions a branch depends on, even outside the diff, to tell whether the branch can be reached. They are code, not intent.

## Steps

1. Run `cd <repo>` as its own Bash call; every git command below runs from there. List the changed files: `git diff --name-only <range>`. Skip tests, fixtures, docs, and lockfiles. Keep source, hooks, scripts, and skill files whose text is executed as instructions.
2. For each kept file, read the diff, then read every changed function in full. A condition often sits outside the changed lines but decides whether they run.
3. Group the changes into features. A feature is one behavior someone outside the code would notice ("the commit gate picks the repo from `git -C`"). Number them F01, F02, and so on. One PR usually has one to three.
4. For each feature, write the two parts below.
5. Take the branch name for the title from the branch name only. If `<head>` is a branch name, use it; otherwise run `git rev-parse --abbrev-ref HEAD`. Do not read the commit message or the PR description to name the map: a PR title is intent too.
6. Sort every ⚠ mark now, after every condition table is final. If the prompt has a `spec:` line, first check that every path on it exists and can be read. When one cannot, or a file on it has a name that does not match `spec-*.md`, or a directory on it holds no file whose name matches `spec-*.md` (only those are spec exports), stop, write no `logic-map.md`, and make the first line of your reply `產表失敗：規格讀不到 <path>`. Do not sort against design.md alone instead. Then sort every ⚠ mark against the spec (see Sorting ⚠ marks against the spec). If the prompt has a `design:` line and that file exists, read it and sort every ⚠ mark the spec does not settle against its decisions (see Sorting ⚠ marks against design.md). Do not change a condition table or a flowchart while sorting: they say what the code does, and the spec and the design say what someone meant. Without a usable design.md, pick out only the `程式整理` marks among the ones the spec does not settle.
7. Once every feature's two parts are written and its ⚠ marks sorted, write the business parts last: the Review Findings rows, the Business Model, the PR Overview paragraph and its feature table, then the one sentence of the title. They still go first in the file. Written earlier, they describe what you expected the code to do, not the conditions you translated.
8. Write `logic-map.md` to the output path.
9. Read `../technical-writing/SKILL.md` and `../unslop/SKILL.md` with the Read tool (unslop cannot be loaded as a skill), then rewrite the prose of the whole file in place by their rules. The prose is the one sentence of the title, the PR Overview paragraph, the 功能 and 主要變更 cells, the 問題 and 影響 cells of Review Findings, the 模型 cells of the Business Model, the term lines above a condition table, and the notes under a table. Do not change: FEEL in the Expression column and its literals, `path:line`, D, F and R numbers, node names, backticked function and file names, every heading line (`#`, `##`, `###`, with their words, `# PR Review｜` and `# Fnn｜` included), every table header row, the Rule column, `其他`, `原本就有`, the HP line, the 功能 cell of a Review Findings row, the 決定 cell, the line 沒有待改的項目, the line 照 design D：…, the line 照規格：, the line 改規格：, the line 規格沒命中：, the line 協調者代決：design Dn, the `<名詞>：` lead of a term line. Then print the path and the number of features, nodes, and Review Findings rows. Do this step every time.
10. End your reply with the final report: for every Review Findings row its ID, node, 位置 (`path:line`), class, and 2 to 4 options with A recommended for a 待決定 row, one line per row in table order, such as `R02 · F01 D4 · memory/policy.py:23 · 沒經過決定 · A（建議）有否定詞時改問使用者；B 維持現狀`. Then one line for every `程式整理` mark with its node and 位置 and why the branch cannot run. The pr skill takes these from your reply; the file does not carry them. Do this step every time.

## The business parts

The map opens with the title, the range line, `## PR Overview`, `### Review Findings`, and `### Business Model`. They are for a reader who does not know the code. Write them only from the code in the diff range, like the rest of the map.

- The title is `# PR Review｜<MR 編號> <一句話>（<分支名>）`. The MR 編號 is the `mr:` line of the prompt, written as it is: `!<iid>` on GitLab, `#<number>` on GitHub. Without an `mr:` line, treat it as no MR yet: with no MR yet, leave it and the space after it out. The 一句話 names in a few business words what the PR does, such as 知識文件權限重構. The branch name comes from step 5.
- The `## PR Overview` paragraph is 3 to 5 sentences: who is affected, what changed for them, and a concrete example (one person, one input, what happens). No function names, file paths, or FEEL: no backticks, no `path:line`.
- Write the example along a path the code really takes, with the condition the code really checks, not a softened version. A reader who stops here judges the PR by it.
- Under the paragraph, the table `| ID | 功能 | 主要變更 |` has one row per feature: its F number, a short name, and one sentence on what changed. The IDs and names match the `# Fnn｜<名稱>` headings below.
- `### Review Findings` comes next (see ⚠ marks).
- `### Business Model` appears once in the whole document. It is a Mermaid `flowchart LR` of the people, things, and actions the PR touches, with no D nodes, then a table `| 業務維度 | 模型 |` with one row per dimension, such as 區域, 身分, 動作, in business words.
- The business parts never contradict a condition-table row, a note under the table, or a Review Findings row.
- When the PR changes nothing a user can see, still write the paragraph: say 使用者看不到差別, then say in business words what internal behavior changed.

## Terms

There is no glossary section: no `## 名詞` and no Shared Definitions. When a condition uses a term, write the term's exact condition (which roles, which folders, what counts) in the Expression of the first row that uses it, or on one line above that feature's condition table, `<名詞>：<判斷條件>`. Later rows use the term without explaining it again.

No metaphors (讀取腿, 極機密閘, 被點名) and no programmer terms (principal, 缺省 false, 謂詞, fallback) anywhere in the map's prose. Say what a person sees or can do.

## The parts of a feature

Each feature is a section `# Fnn｜<名稱>`, then `## L3 Logic Review`, then the two parts as `### 流程圖` and `### 條件表`.

### 1. Flowchart

Draw it twice, with the same D numbers. The plain text version comes first, in a fenced block: the user reads it in a terminal and in a PR comment, and text reads the same in both. Under it, put the same chart as a Mermaid `flowchart LR` inside a `<details>` block that is collapsed by default, so Orca and GitLab render it and a terminal shows a block of code that stays out of the way. Both versions have the same D nodes and the same branches; a node in one and not the other is a mistake.

Text version rules:

- Read left to right, top to bottom, in execution order.
- A decision is `D<n> <短問句>?`, numbered in execution order. An action is a short verb phrase.
- The main path goes right with `─→`. A branch drops down with `└` and carries its label: `─是→`, `└否→`, or the value for a multi-way choice (`─問用戶→`).
- Where two paths join, end both with `─┐` / `─┤` on the same column and continue below with `▼`.
- A loop writes `(回D<n>)` at the end of the path that returns, instead of drawing the line back.
- Use only `─ │ └ ┐ ┤ ┘ ▼ →`. Keep lines under about 100 characters; split a long chart into two blocks at a decision and say where the second one starts.

Keep the chart to the logic the PR added or changed, plus every existing decision on the path from the entry of the enclosing function to it, including checks that return early before the new code runs for some input. A reader who cannot see the earlier checks will think the new code runs in cases it never reaches. Mark an existing decision with `（既有）` after its question so the user knows not to judge it as new work.

```
訊息 → D1 已登入? ─是→ 讀DB ─┐
             └否→ 讀session ─┤
                              ▼
       抽取候選 → 還有c? ─有→ D2 可信? ─否→(回)
                    │          └是→ D3 可存? ─否→(回)
                    │                  └是→ D4 怎麼存? ─問用戶→(回)
                    │                          └存→ D5 到期 →(回)
                    └沒了→ 排序 → D6 超預算? ─是→ 移除最低 →(回D6)
                                        └否→ 注入並回答
```

Mermaid version rules, shown for the first three decisions of the chart above:

- Put it directly under the text version, in this wrapper, with a blank line after `<summary>` and before `</details>`.
- A decision is `D<n>{"D<n> 問句"}`; an action is `id["動作"]`, where the id is uppercase ASCII and never `end` (Mermaid reads a lowercase `end` as a keyword and refuses to render). Quote every label. Write a line break inside a label as `<br/>`, and a double quote inside a label as `#quot;`.
- A branch is `-->|是|`, `-->|否|`, or the value for a multi-way choice. A loop points back at the decision it returns to.
- Keep `（既有）` after an existing decision's question, the same as in the text version.

````
<details>
<summary>流程圖（mermaid，同一組 D 編號）</summary>

```mermaid
flowchart LR
  M["訊息"] --> D1{"D1 已登入?"}
  D1 -->|是| DB["讀DB"]
  D1 -->|否| S["讀session"]
  DB --> C["抽取候選"]
  S --> C
  C --> D2{"D2 可信?"}
  D2 -->|否| C
  D2 -->|是| D3{"D3 可存?"}
```

</details>
````

### 2. Condition table

One node per group of rows, same numbers as the chart. Use a plain Markdown table, never an HTML `<table>` or `rowspan`: Orca opens HTML in code-only mode. Put this line above the table, so the reader knows what HP and 其他 mean: 「HP：U 只會有一列成立；A 可能多列成立，結果相同；F 由上往下，第一列成立就照那列。「其他」是沒有任何一列成立時的結果。」

| Node | HP | Rule | Input | Expression | Output | 位置 |
|---|---|---|---|---|---|---|

- **Node** is the D number followed by the question, such as `D5 是公司成員?`. It sits on the node's first row only. From the second row of the same node on, leave Node and HP blank; the check reads a row with a blank Node as another rule of the node above.
- **HP** is the DMN hit policy of the node. `U`: exactly one rule matches. `A`: several rules may match, all give the same result. `F`: the first matching rule wins, and the row order is the order the code decides in. Use `P` (the highest priority wins) or `C` (every matching rule adds to the result) only when the code really does that.
- **Rule** is the node's number, a dot, and the rule's number: `1.1`, `1.2` for D1, `5.1`, `5.2` for D5. The last row of every node writes `其他` there and in Expression: the result when no rule above matches. A yes/no node has two rows, `1.1` for yes and `其他` for no.
- **Input** names the values the rule reads, in the map's words, such as 角色 or 文件的分享.
- **Expression** is the code's condition rewritten in FEEL. Keep every literal: numbers, strings, word lists, regexes. If a list has more than five items, write the constant's name and put the full list in a note under the table.
- Translate faithfully, not charitably. If the code checks a substring, write `contains(…)`, not "is a merge question". If the code checks only the first match, say so. `references/feel.md` maps common shell and Python idioms to FEEL.
- Do not write a condition that another part of the same Expression already covers. 「宣告長度 > 0」 covers 「不是空」, so write `宣告長度 > 0`, not `宣告長度 ≠ 空 AND 宣告長度 > 0`.
- Parentheses never carry an ordering remark such as 「排在 D5–D8 之前」. The flowchart and the D numbers show the order.
- A node whose condition existed before this PR (marked `（既有）` in the chart) gets one row and no `其他` row: its Expression says 「原本就有」 plus a reference to the existing check, its function or constant name, such as 「原本就有，`card_dir`」, and its Output gives both branches. Do not expand it. Never write 「這支 PR 沒改」.
- **Output** names what the rule does, using the action names from the chart.
- **位置** is `path:line` of the condition, the line where the `if`, `case`, or `[[ ]]` starts. The node's first row must have it; a rule row may give its own line. A node whose rules sit on different lines writes every line there, `file:12、file:15`.
- When the order of the checks changes the result (an earlier check swallows cases a later one was meant for), mark the node `F` and keep the rows in the code's order.

Under the table go, only when they have content: notes, the 照規格 line, the 改規格 lines, the 規格沒命中 line, the 照 design D line, and the 協調者代決 lines (see Sorting ⚠ marks against the spec and Sorting ⚠ marks against design.md).

### ⚠ marks

After the table, look for what a careful reviewer would question. Mark patterns such as:

- Matching intent by keyword or substring.
- A number with no name or comment (`0.7`, `500`, `300`).
- A branch that silently does nothing, or falls back to a default the caller cannot see.
- A check whose order hides a later check.
- A missing case: an `if` with no `else` where the input can take the other value.

Do not mark style. Do not invent a problem to fill the list. Sort every mark (see Sorting ⚠ marks against the spec, then Sorting ⚠ marks against design.md); its class decides where it is written.

`### Review Findings` lists only what still has to change in the code or still needs the user's decision. It is one table, `| ID | 功能 | 問題 | 影響 | 決定 |`:

| ID | 功能 | 問題 | 影響 | 決定 |
|---|---|---|---|---|
| R01 | F01 D3 | 管理員可以匯出別部門的成員名單。 | 業務部的管理員小陳匯出財務部的名單，拿得到檔案。 | 要改：違反 design D3 |

- **ID** is `R01`, `R02`, and so on, numbered across the whole map in feature order.
- **功能** is the feature and the node, such as `F01 D3`; `F01 D2、D5` for several nodes; `F01 無節點` when no node applies. Whoever handles the row names it by this cell and the 問題 text, so write both precisely.
- **問題** says in one sentence, in business words, what the code does. It does not name a function, a variable, or a mechanism.
- **影響** says what happens to a person, with a named role and object, such as 「部門區文件的擁有者在清單上看到能換擁有者，卻沒有地方可以換」.
- **決定** starts as 「要改：違反規格 <source>」 for a `bug：違反規格 <source>` mark, 「要改：違反 design Dn」 for a `bug：違反 design Dn` mark, 「待決定」 for a `沒經過決定` mark, and 「待決定（沒有 design.md）」 for a `沒經過決定` mark in a map with no design.md. Whoever handles the row appends ` · 已修 <sha>`, ` · 已裁 D<n>` or ` · 開卡 <slug>` to the end of this cell, and the merge check reads it, so write nothing after the starting value.
- The table has no 位置, 選項, 現在 or 規格 column. The final report (step 10) carries the node, 位置, class, and options of each row.
- With no rows, the whole section is the one line 沒有待改的項目.

#### Sorting ⚠ marks against the spec

Only with a `spec:` line. The spec is the project's own requirement document, exported to local files such as `spec-F4.r149.20261201-1717.md` (one feature's acceptance table) or `spec-appendix.20261201-1717.md` (numbered decisions). It is long, so do not read it whole: for each ⚠ mark, grep the files on the `spec:` paths whose names match `spec-*.md` for the table, field, action or word the mark is about, and read the passages that match. An entry is an item the spec numbers itself: an acceptance case (`AC4-21`), a decision (`決策 165`), a rule (`規則 7`), a feature item (`F14-4`).

The source of an entry is its file name without the export time and `.md`, a space, and the entry, such as `spec-F4.r149 AC4-21` for AC4-21 in `spec-F4.r149.20261201-1717.md`, or `spec-appendix 決策 165` for decision 165 in `spec-appendix.20261201-1717.md`. Write the same source the same way every time: the row, the 照規格 line and the fix task all quote it. When several entries say the same rule, cite the feature file's entry; cite spec-appendix only when no feature file speaks to it, spec-shared only when neither does, and spec-design-full only when none of those does. When two entries say opposite things, check whether one revises the other in writing, such as an appendix decision that says 修訂 F4-12: then the revising entry is the rule, and nothing is asked. Otherwise, when a user's Dn decides the same behavior, the user has already chosen between them: the mark is `照 design Dn，改規格 <source>` when the code does what that Dn says, and `bug：違反 design Dn` when it does not. Only when no user's Dn decides it is the mark `沒經過決定`, and its 問題 cell names both sources, which one is dated later, or 日期不明 when an entry carries no date of its own (a file's rev and export time are not an entry's date), and that neither revises the other.

Only the user can change the spec. A user's Dn is a design Dn whose 理由 line says the user answered or chose it, such as 「使用者 12-08 回邏輯表 ⚠ 選 1A」 or 「使用者定匯出上限 5000」, or cites grill.md or explore.md, where the user answered. A 使用者 that means the product's end user, as in 「使用者常一次匯出很多筆」, does not count. It counts whichever of those files recorded the answer. When the 理由 line cites grill.md or explore.md, open the item it cites, next to design.md: when the answer recorded there was given by the coordinator (協調者代決, 協調者判斷 or 協調者代答) or has a `自動採用：` line under it, the Dn is not a user's Dn. When the item it cites cannot be found there (a wrong item number, an item since deleted), the Dn is not a user's Dn either: nothing shows who answered it. When the item it cites is there but records no answer (it is still listed under 待決, or nothing under it answers it), the Dn is not a user's Dn either: nobody has answered it yet. A Dn whose 理由 line says the coordinator decided it (協調者代決, 協調者判斷 or 協調者代答, or 協調者 … 代決 or 協調者 … 代答; 代答 means the same as 代決), even when it goes on to say 依據使用者…, is never a user's Dn. A Dn whose 理由 line says 代答, with or without 協調者 in front of it, is not a user's Dn either. Nor is a Dn with a `自動採用：` line under it, whatever its 理由 line says: autopilot picked it and words its 理由 as the user would. Nor is a Dn that is `（agent 自定）`.

Sort each mark against the spec first:

- `照規格 <source>`: the code does what the entry says, and no user's Dn says otherwise. When a user's Dn does say otherwise, the mark is `bug：違反 design Dn`: the user changed the rule after the spec was written.
- `bug：違反規格 <source>`: the code does the opposite of what the entry says, and no user's Dn decides the same behavior.
- `照 design Dn，改規格 <source>`: the code does the opposite of what the entry says, and does what a user's Dn says, such as one whose 理由 line is 「使用者 12-07 回邏輯表 ⚠ 選 B」. The user decided it after the spec was written. Any other Dn never overrides the spec: that mark is `bug：違反規格 <source>`.
- `bug：違反 design Dn`: the code does the opposite of what the entry says, a user's Dn decides the same behavior, and the code does not do what that Dn says either. The user's Dn is the rule now, so the code is changed to follow it.
- No entry speaks to this behavior: sort it against design.md (next section), and write the words you searched for on one line under that feature's condition table, `規格沒命中：D3 搜過 匯出上限、5000`, so the user can tell a wording mismatch from a spec that says nothing. An entry that covers it only in part is `沒經過決定`: the part no entry covers is still for the user to look at.

An unreachable branch is sorted by whether a path that can run in the diff does what the rule asks for. The rule is the entry, or, when a user's Dn decides the same behavior, that Dn, as the bullets above say. When no path that can run does what the rule asks for, the mark is `bug：違反規格 <source>`, or `bug：違反 design Dn` when the rule is a user's Dn, whether the unreachable branch does what the rule asks for or the opposite: the rule is not done. When a path that can run does what the rule asks for, the unreachable branch is `程式整理`, because it never runs. When you cannot tell whether a path that can run does what the rule asks for, the mark is `沒經過決定`, so the user sees it. A branch that can run is sorted by the rules above, never by this one.

#### Sorting ⚠ marks against design.md

design.md numbers its decisions D1, D2, and so on, the same letters as the chart's nodes. Every label therefore says `design Dn`; a bare `Dn` always means a node. Compare each ⚠ mark with the decisions and give it one of these:

- `照 design Dn`: the code does what Dn says, and Dn is a user's Dn (see Sorting ⚠ marks against the spec).
- `照 design Dn（agent 自定）`: the code does what Dn says, the coordinator did not decide Dn, autopilot did not pick it, and Dn is not a user's Dn (see Sorting ⚠ marks against the spec), such as a Dn whose 理由 line names neither the user nor the coordinator, does not say 代答, and has no `自動採用：` line under it. A Dn whose cited item cannot be found or records no answer gets the label below that says so, not this one.
- `照 design Dn（引用的題找不到）`: the code does what Dn says, its 理由 line neither says the coordinator decided it nor says 代答, no `自動採用：` line sits under Dn, and it cites a grill.md or explore.md item that cannot be found there, so nothing shows who decided it, even when the 理由 line says the user chose it. A Dn that the coordinator decided, whose 理由 line says 代答, or that has a `自動採用：` line under it gets `協調者代決：design Dn` even when the item it cites cannot be found.
- `照 design Dn（引用的題沒人回答）`: the code does what Dn says, its 理由 line neither says the coordinator decided it nor says 代答, no `自動採用：` line sits under Dn, and the grill.md or explore.md item it cites is there but records no answer, so nobody has decided it yet, even when the 理由 line says the user chose it.
- `協調者代決：design Dn`: the code does what Dn says, and its 理由 line says the coordinator decided it: the 理由 line has 協調者代決, 協調者代答, 協調者 … 代決 or 協調者 … 代答 (代答 means the same as 代決), or the 理由 line starts with 協調者判斷： or 協調者 <日期> 判斷, even when it goes on to say 依據使用者…, or its 理由 line says only 代答 with no 協調者 in front of it, since someone still answered for the user, or its 理由 line cites grill.md or explore.md and the item it cites was answered by the coordinator, or a `自動採用：` line sits under Dn itself or under the item it cites: autopilot picked it for the user, as the coordinator would. A 理由 that has 協調者 and 判斷 anywhere else, such as 協調者判斷不了，使用者選 A, is not the coordinator. The user has not seen this decision; the coordinator answered for them.
- `bug：違反 design Dn`: the code does the opposite of what Dn says.
- `沒經過決定`: no D speaks to this behavior.
- `程式整理`: the branch cannot be reached, for example the type is wider than the schema allows, and a path that can run does what every design Dn and spec entry it touches asks for. It is cleanup, not a risk.

Two boundary cases. A ⚠ that matches a D only in part is `沒經過決定`: the part no D covers is still for the user to look at. An unreachable branch is sorted by whether a path that can run in the diff does what Dn asks for. When none does, the mark is `bug：違反 design Dn`, whether the unreachable branch does what Dn asks for or the opposite: Dn is not done. When one does, the unreachable branch is `程式整理`, because it never runs. When you cannot tell whether a path that can run does what Dn asks for, the mark is `沒經過決定`, so the user sees it. A branch that can run is sorted by the rules above, never by this one.

Where each class goes:

- `bug：違反規格 <source>`: a Review Findings row.
- `照規格 <source>`: one line after that feature's condition table, `照規格：D2 照 spec-F4.r149 AC4-21；D5 照 spec-appendix 決策 165`. Leave the line out when nothing goes there.
- `照 design Dn，改規格 <source>`: Dn goes on the 照 design D line like any `照 design Dn`, and one more line after that feature's condition table names the entry the user overrode, such as `改規格：spec-F4.r149 AC4-21（D4 照 design D9）`, one line per entry, so the user can bring the spec in line.
- `bug：違反 design Dn` and `沒經過決定`: a Review Findings row. A code that does the opposite of a spec entry is `bug：違反規格 <source>`, not `bug：違反 design Dn`, unless a user's Dn changed the rule (see Sorting ⚠ marks against the spec).
- `照 design Dn`, `照 design Dn（agent 自定）`, `照 design Dn（引用的題找不到）` and `照 design Dn（引用的題沒人回答）`: one line after that feature's condition table, `照 design D：D2 照 design D6；D4 照 design D7（agent 自定）；D5 照 design D8（引用的題找不到）；D6 照 design D9（引用的題沒人回答）`. Leave the line out when nothing goes there.
- `協調者代決：design Dn`: one line after that feature's condition table, `協調者代決：design Dn`, so the user still sees the coordinator's answer on the map before merge. It is already decided, so it gets no Review Findings row.
- `程式整理`: A `程式整理` mark is not written into the file; the final report lists it.

With no `design:` line, or a file that does not exist, sort out only the `程式整理` marks and, with a `spec:` line, the marks the spec settles; every other mark becomes a row whose 決定 is 「待決定（沒有 design.md）」.

## Answering questions about a map

When the prompt gives you a repo, a diff range, and an output path, you are producing a map, with or without a `design:` line (pr's map step adds one): skip this section and follow Steps. Use this section when the user quotes a D node, a condition-table row, a Review Findings row, or a sentence of the PR Overview or the Business Model of an existing map and asks what it means.

In this mode, answer in the reply. Do not write or change any file. The map is the version the user judges, and `openspec/` is not in git, so an overwritten map is lost.

Find maps at `openspec/changes/*/logic-map.md` in the checkout that holds `openspec/`. In a dispatch worktree that is the main checkout, not the current directory; `git worktree list` prints it first. If the question names no map path or card and the search does not find exactly one map, ask which card before reading any map. If the map the question is about no longer exists, say so, quote the `## 邏輯表` line of that card's `report.md`, and stop. Do not answer from `design.md` or the code.

Read the logic map, then the `design.md`, `explore.md`, and `grill.md` in the same change directory as the map, and the card's project spec. To find the spec, run `opsx spec-paths <slug> --repo <that checkout>`: it expands the `spec:` line of the card's `inbox.md` and prints one absolute path per line, or nothing when the card has no spec. The spec is long, so grep it for the entry the map's 照規格, 改規格 or 要改：違反規格 cites, and for the words of the line you were asked about, and read only the passages that match. When the command exits non-zero, its stderr names the paths it cannot read: say in the reply 「規格讀不到 <path>」, and for a behavior no other file settles write 「規格讀不到，沒辦法確認」 instead of 「文件都沒寫」, since the spec may well say it. Do not read the code. The map is the version the user judges by, and conditions re-derived from code make a second account that can disagree with it. When a file is missing, or none of them says something, such as who sets a value, write 「沒寫」 in the table cell. Do not guess.

When the quoted line is a sentence of `## PR Overview` (its paragraph or a 主要變更 cell) or a row of `### Business Model`, find the D nodes it summarizes from the features' 流程圖 and 條件表, write each node as 「F01 D2」, and open the reply with one line 「這句對到 F01 D2、F02 D4」 before the four parts. Parts 1 to 4 cover only those nodes, and part 2 gives no row to a gate before them; this overrides the every-gate rule of part 2. Answer only the situations the sentence names, across features when it spans them. When the sentence does not match the condition of a node it maps to, write 「這句跟 F01 D2 的條件不一致」 right after that line, quote the condition-table row, and list it in part 3 as a decision for the user with 2 to 4 options. When part of the sentence maps to a node and part maps to none, write 「這句有一部分對不到任何 D 節點」 right after that line, quote that part, and list it in part 3 as a decision for the user with 2 to 4 options. When the sentence maps to no D node but describes an action in a flowchart, open the reply with 「這句對到 F01 流程圖的「<動作>」」 and answer from that action, with no decision. When it claims a check or a result that no action and no node shows, open the reply with 「這句對不到任何 D 節點」, quote the sentence, and write only part 3, not parts 1, 2, and 4, listing it there as a decision for the user with 2 to 4 options; do not read the code to find one.

Answer in 繁體中文, in four parts, in this order:

1. A table `| 程式名 | 誰設定 | 業務上是什麼 | 被擋時記成 |`. Add one row per function or constant the question touches. 誰設定 says who controls the value. 業務上是什麼 says what it means for a person. 被擋時記成 is what the system records or shows when it blocks.
2. One concrete setting, such as what an admin configured, and a table `| 你是誰 | 結果 |`. Give every gate on the path at least one row that reaches it.
3. The Review Findings rows of the map, by their R ID, and its 協調者代決 lines. A 待決定 row whose node is marked （既有）, or whose scenario happens on main too, is out of this card's scope: mark it 「範圍外，pr 會開卡」 and do not list it as the user's product decision; unclassified items are scoped the same way, so a 「待決定（沒有 design.md）」 row on a （既有） node, or whose scenario happens on main too, is also marked 「範圍外，pr 會開卡」. Mark every other 「待決定」 row, and every other 「待決定（沒有 design.md）」 row, as the user's product decision and give 2 to 4 options. For a 「要改：違反 design Dn」 row, say which design Dn it contradicts and what the code does instead. For a 「要改：違反規格 <source>」 row, say which spec entry it contradicts and what the code does instead. A 協調者代決：design Dn line gets one sentence on what the coordinator chose; it is not a question for the user. Do not list what the map records under 照 design D, nor what it records under 照規格 or 改規格. You never decide for the user. Do not mark any option as settled.
4. Sources as `path:line`. For each behavior, give one of four sources: the project spec decided it (規格定的), cited as the spec file's `path:line` and the entry, such as AC4-21; the discussion record (`explore.md`, `grill.md`) decided it; the agent added it on its own in `design.md` (design.md mentions it, explore.md, grill.md and the spec do not); or, when only the map shows it and neither the spec, explore.md, grill.md nor design.md mentions it, write 「文件都沒寫，只有程式這樣做」 and cite the map's 位置 cell. When a user's Dn changed what the spec says (the map's 改規格 line), the Dn is the rule now: say what the spec says, what the user changed it to and by which Dn, and cite both places. Put each path outside the table, on its own line. A terminal does not make a path inside a table cell clickable.

**Example.** The map shows 下載檢查 with D1 帳號鎖定?, D2 等級在 `PLAN_TIERS`?, D3 用量 < `MAX_JOBS`?. Its 條件表 has `PLAN_TIERS = ["pro"]`, explore.md says only pro can download, and design.md says an admin sets `MAX_JOBS`. The concrete setting: the admin set `MAX_JOBS` to 5.

| 程式名 | 誰設定 | 業務上是什麼 | 被擋時記成 |
|---|---|---|---|
| `account.locked` | 沒寫 | 帳號被鎖就不能下載 | `blocked: locked` |
| `PLAN_TIERS` | 寫死在程式 | 哪些方案能下載 | `blocked: tier` |
| `MAX_JOBS` | 管理員 | 一個人同時能跑幾個工作 | `blocked: quota` |

| 你是誰 | 結果 |
|---|---|
| 帳號被鎖的 pro 用戶 | D1 擋，記成 `blocked: locked` |
| free 用戶 | D2 擋，記成 `blocked: tier` |
| pro 用戶，已有 5 個工作在跑 | D3 擋，記成 `blocked: quota` |
| pro 用戶，有 2 個工作在跑 | 可以下載 |

R01：`PLAN_TIERS` 寫死。這是你的產品決定，選項：(a) 維持寫死；(b) 改成管理員可設定；(c) 改成每個組織各自設定。

出處：`PLAN_TIERS` 只有 pro，是 explore.md 定的。
openspec/changes/download-check/explore.md:7

`MAX_JOBS` 由管理員設定，是 agent 在 design.md 自己加的。
openspec/changes/download-check/design.md:12

`account.locked` 擋下載：文件都沒寫，只有程式這樣做。位置取自邏輯表：
src/download.py:9

## Output template

````markdown
# PR Review｜<MR 編號> <一句話>（<分支名>）

範圍：`<range，照輸入原樣>` · 讀的檔：<n> 個 · 功能：<n> 個

## PR Overview

<3 到 5 句：誰受影響、改了什麼、一個具體例子>

| ID | 功能 | 主要變更 |
|---|---|---|
| F01 | <名稱> | <一句話> |

### Review Findings

| ID | 功能 | 問題 | 影響 | 決定 |
|---|---|---|---|---|
| R01 | F01 D<n> | <程式怎麼做> | <對人的後果> | 要改：違反 design D<n> |
| R02 | F01 D<n> | <程式怎麼做> | <對人的後果> | 待決定 |
| R03 | F01 D<n> | <程式怎麼做> | <對人的後果> | 要改：違反規格 <規格出處> |

### Business Model

```mermaid
flowchart LR
  …
```

| 業務維度 | 模型 |
|---|---|
| <維度> | <模型> |

# F01｜<名稱>

## L3 Logic Review

### 流程圖

```
…
```

<details>
<summary>流程圖（mermaid，同一組 D 編號）</summary>

```mermaid
flowchart LR
  …
```

</details>

### 條件表

HP：U 只會有一列成立；A 可能多列成立，結果相同；F 由上往下，第一列成立就照那列。「其他」是沒有任何一列成立時的結果。

<名詞>：<判斷條件>

| Node | HP | Rule | Input | Expression | Output | 位置 |
|---|---|---|---|---|---|---|
| D1 <問句> | U | 1.1 | <輸入> | `<FEEL>` | <是的結果> | <file:line> |
| | | 其他 | | 其他 | <否的結果> | |
| D2 <問句> | F | 2.1 | <輸入> | `<FEEL>` | <結果> | <file:line> |
| | | 2.2 | <輸入> | `<FEEL>` | <結果> | |
| | | 其他 | | 其他 | <結果> | |
| D3 <問句>（既有） | U | 3.1 | <輸入> | 原本就有，`<既有判斷>` | <是的結果>；<否的結果> | <file:line> |

照規格：D<n> 照 <規格出處>；…

改規格：<規格出處>（D<n> 照 design D<n>）

規格沒命中：D<n> 搜過 <詞>、<詞>；…

照 design D：D<n> 照 design D<n>；…

協調者代決：design D<n>
````

Read `references/examples.md` before writing your first map. It has three complete maps: a Bash hook, a Python decision chain, and a product feature.
