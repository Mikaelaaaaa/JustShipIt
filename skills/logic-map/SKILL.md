---
name: logic-map
description: Turn the code one PR changed into a logic map the user can judge the work by — a numbered feature list, a flowchart whose decision nodes are numbered D1…Dn, and a condition table that gives each node its exact condition in FEEL with the file:line it came from. When producing a map, it reads only the code in the PR's diff range, never the spec, the chat, or the commit messages, so the map shows what the code does rather than what anyone meant it to do; only after the condition tables are final does it read the change's design.md, to sort each ⚠ mark against its decisions. Use when a PR is finished and the user wants to check the development work, when the opsx pr stage asks for a logic map, or when someone says "logic map", "邏輯表", "程式邏輯", "畫這支 PR 的邏輯", "他用了哪些邏輯", or "讓我判斷他的開發工作". Also use when the user quotes a line of an existing logic map (a D node, a condition-table row, a ⚠ item, or a sentence of its business sections) and asks what a line means, e.g. 「這是啥意思」「邏輯表的 D3 是什麼」「業務說明這句是什麼意思」.
---

# Logic map

When producing a map, you produce one document: `logic-map.md`. The user reads it to decide whether the code in one PR does what they wanted. They will not read the code. Every condition you write is the thing they judge, so a wrong or softened condition is the worst mistake you can make here.

Write in the user's language (Traditional Chinese unless the request is in another language). Follow `../technical-writing/SKILL.md`: short sentences, the real symbol names, one name per thing, no metaphors. The two business sections are the exception to real symbol names (see The business summary).

## Inputs

This section is for producing a map. You get a repo path and a diff range (`<base>...<head>`), and an output path. If any of the three is missing, stop and say which one. An optional fourth line, `design: <path>`, names the change's design.md. A missing `design:` line is not a reason to stop.

Do not read `openspec/`, `report.md`, PR descriptions, or commit messages. They say what the author intended. The map exists to show what the code does, so the user can see where the two differ. Reading intent first makes you describe the intent. The one exception is the file the `design:` line names: read it only in step 6, after every condition table is final.

Besides the changed code, you may read the schema or type definitions a branch depends on, even outside the diff, to tell whether the branch can be reached. They are code, not intent.

## Steps

1. Run `cd <repo>` as its own Bash call; every git command below runs from there. List the changed files: `git diff --name-only <base>...<head>`. Skip tests, fixtures, docs, and lockfiles. Keep source, hooks, scripts, and skill files whose text is executed as instructions.
2. For each kept file, read the diff, then read every changed function in full. A condition often sits outside the changed lines but decides whether they run.
3. Group the changes into features. A feature is one behavior someone outside the code would notice ("the commit gate picks the repo from `git -C`"). One PR usually has one to three.
4. For each feature, write the three parts below.
5. Take the title from the branch name only. If `<head>` is a branch name, use it; otherwise run `git rev-parse --abbrev-ref HEAD`. Do not read the commit message or the PR description to name the map: a PR title is intent too.
6. If the prompt has a `design:` line and that file exists, read it now and sort every ⚠ mark against its decisions (see Sorting ⚠ marks against design.md). Do not change a condition table or a flowchart while sorting: they say what the code does, and the design says what someone meant. Without a usable design.md, skip the sorting.
7. Once every feature's three parts are written and its ⚠ marks sorted, write the business sections last: each feature's section, then the glossary, then the summary at the top. They still go first in the file. Written earlier, they describe what you expected the code to do, not the conditions you translated.
8. Write `logic-map.md` to the output path.
9. Read `../technical-writing/SKILL.md` and `../unslop/SKILL.md` with the Read tool (unslop cannot be loaded as a skill), then rewrite the prose of the whole file in place by their rules. The prose is the business sections, the glossary, 做了什麼, and the bold title and field text of every ⚠ item. Do not change: FEEL conditions and their literals, `path:line`, D numbers, node names, backticked function and file names, every heading line (`#`, `##`, `###`, with their words), the line 沒有 design.md，未分類, the line 照 design D：…, the line `- 無`, the status label at the start of a ⚠ item, the node after the label, the A and B markers in `選項`, the `（建議）` marker, the `- **詞**：` lead of each glossary line. The five field names (情境, 現在, 規格, 選項, 位置) are the format, not the bold-label tell of unslop rule 16. Then print the path and the number of features, nodes, and ⚠ marks. Do this step every time.

## The business summary

The map opens with `## 這支 PR 在做什麼（業務說明）`, and every feature opens with `### 業務上在做什麼`. They are for a reader who does not know the code. Write them only from the code in the diff range, like the rest of the map.

- The top summary is 3 to 5 sentences: who is affected, what changed for them, and a concrete example (one person, one input, what happens).
- A feature's section is 2 to 4 sentences, in this order: 誰做什麼 → 系統怎麼判斷 → 對方看到什麼.
- No function names, file paths, or FEEL: no backticks, no `path:line`. The three parts below carry the real names.
- Write the example along a path the code really takes, with the condition the code really checks, not a softened version. A reader who stops here judges the PR by it.
- The business sections never contradict a condition-table row, a note under the table, or a ⚠ item.
- When the PR changes nothing a user can see, still write both sections: say 使用者看不到差別, then say in business words what internal behavior changed.

## The glossary

Right after the summary, write `## 名詞`: one line per term, `- **詞**：定義`. It exists so the sections below can reuse a word without explaining it again.

- Define a term only when two or more places in the map use it: a feature section, a condition row, a ⚠ item. A term used once is explained where it appears.
- Write the definition in business words, from the code in the diff range, with the exact condition (which roles, which folders, what counts). No backticks, no `path:line`, no FEEL.
- No metaphors (讀取腿, 極機密閘, 被點名) and no programmer terms (principal, 缺省 false, 謂詞, fallback). Say what a person sees or can do.
- When nothing repeats, write `無`.

## The three parts of a feature

### 1. Feature list

Number the steps the code takes, in execution order, in plain words. Each step names the function or file it lives in. Four to eight steps; merge trivial ones.

### 2. Flowchart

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

### 3. Condition table

One node per group of rows, same numbers as the chart. Use a plain Markdown table, never an HTML `<table>` or `rowspan`: Orca opens HTML in code-only mode. Put one line above the table that says what U, A and F mean in plain words, such as 「命中欄：U 只有是或否兩種；A 規則可能重疊但結果相同；F 照列的順序，第一條符合的算數」.

| 節點 | 命中 | 規則 | 條件 | 結果 | 位置 |
|---|---|---|---|---|---|

- **節點** is the D number followed by the question, such as `D5 是公司成員?`. It sits on the node's first row only. From the second row of the same node on, leave 節點, 命中 and 位置 blank; the check reads a row with a blank 節點 as another rule of the node above.
- **命中** is the DMN hit policy of the node. `U`: a yes/no node, exactly one rule matches. `A`: several rules may match, all give the same result. `F`: the first matching rule wins, and the row order is the order the code decides in. Use `P` (the highest priority wins) or `C` (every matching rule adds to the result) only when the code really does that.
- **規則** is the rule's own number. A yes/no node has one row and writes `D1`. A node with several rules is split into one row per rule, `D5.1`, `D5.2`, and so on.
- **條件** is the code's condition rewritten in FEEL. Keep every literal: numbers, strings, word lists, regexes. If a list has more than five items, write the constant's name and put the full list in a note under the table.
- Translate faithfully, not charitably. If the code checks a substring, write `contains(…)`, not "is a merge question". If the code checks only the first match, say so. `references/feel.md` maps common shell and Python idioms to FEEL.
- **結果** names what each branch does, using the action names from the chart.
- **位置** is `path:line` of the condition, the line where the `if`, `case`, or `[[ ]]` starts. It sits on the node's first row. A node whose rules sit on different lines writes every line there, `file:12、file:15`.
- The last row of every node is `其他`, in the 規則 column: the result when no rule above matches, with a blank 節點, 命中 and 位置. A yes/no node writes the no branch there.
- When the order of the checks changes the result (an earlier check swallows cases a later one was meant for), mark the node `F` and keep the rows in the code's order.

### ⚠ marks

After the table, list what a careful reviewer would question. Each item tells the user what to look at without making them open the code. Write it in this shape:

```
- <狀態標籤>。<節點>。**<對人的後果，一句>**
  - 情境：<具名角色與物件，一個具體例子>
  - 現在：<程式現在怎麼做，對那個例子的結果>
  - 規格：<引 design Dn 或規格的 AC；沒有就寫「沒寫」>
  - 選項：A（建議）…；B …
  - 位置：<file:line>
```

- The first line starts at the left edge with `- ` and the status label from the classes below. The label goes first because the merge check reads it, and whoever handles the item appends ` · 開卡 <slug>` or ` · gate <id>` to the end of this first line, so write nothing after the bold title. `<節點>` is the D node the item is about, such as `D4。`, or `D2、D5。` for several, or `無節點。` when no node applies. Review matches an item across rebuilds by its node and text, so keep the node on the first line.
- The bold title says what happens to a person, such as 「組織管理員打開得到的文件，在知識樹上卻看不到」. It does not name a function, a variable, or a mechanism.
- The five fields come in the order shown, each as an indented `  - ` line. `位置` is last. Add `選項` only to a `沒經過決定` item or an unlabeled item of a map with no design.md, because those are the ones the user decides; `bug：`, `程式整理` and `協調者代決：` items have no `選項`. In `選項`, A is the one you recommend.
- Use the words defined in `## 名詞`. Do not use metaphors (讀取腿, 極機密閘, 被點名) or programmer terms (principal, 缺省 false, 謂詞) in any field.

Mark patterns such as:

- Matching intent by keyword or substring.
- A number with no name or comment (`0.7`, `500`, `300`).
- A branch that silently does nothing, or falls back to a default the caller cannot see.
- A check whose order hides a later check.
- A missing case: an `if` with no `else` where the input can take the other value.

Do not mark style. Do not invent a problem to fill the list. An empty list is a valid result; write `無`.

#### Sorting ⚠ marks against design.md

design.md numbers its decisions D1, D2, and so on, the same letters as the chart's nodes. Every label therefore says `design Dn`; a bare `Dn` always means a node. Compare each ⚠ mark with the decisions and give it one of these:

- `照 design Dn`: the code does what Dn says, and Dn's 理由 line names the user or cites grill.md or explore.md.
- `照 design Dn（agent 自定）`: the code does what Dn says, and its 理由 line names neither 使用者 nor grill.md or explore.md. Judge from Dn alone; do not open grill.md.
- `協調者代決：design Dn`: the code does what Dn says, and its 理由 line says the coordinator decided it (協調者代決 or 協調者代答, or 協調者 … 代決 or 協調者 … 代答; 代答 means the same as 代決). The user has not seen this decision; the coordinator answered for them.
- `bug：違反 design Dn`: the code does the opposite of what Dn says.
- `沒經過決定`: no D speaks to this behavior.
- `程式整理`: the branch cannot be reached, for example the type is wider than the schema allows. It is cleanup, not a risk.

Two boundary cases. A ⚠ that matches a D only in part is `沒經過決定`: the part no D covers is still for the user to look at. An unreachable branch is `程式整理` even when it contradicts a D, because it never runs.

A `照 design Dn` item leaves the ⚠ list. Record it in one line after the condition table, `照 design D：D2 照 design D6；D4 照 design D7（agent 自定）`; leave the line out when nothing goes there. The other four classes stay in the list, each item starting with its label: `- bug：違反 design D8。D3。**<標題>**`. A spec that already decides the behavior and a code that does the opposite is a `bug：違反 design Dn`; do not invent a separate label for it. `協調者代決：design Dn` items stay in the list so the user sees the coordinator's answer on the same map before merge; they are already decided, so they are for reading, not a question.

With no `design:` line, or a file that does not exist, the items keep no label (a first line reads `- <節點>。**<標題>**`), have a `選項` field like a `沒經過決定` item, and the first line under `### ⚠ 要看的地方` is 沒有 design.md，未分類.

## Answering questions about a map

When the prompt gives you a repo, a diff range, and an output path, you are producing a map, with or without a `design:` line (review's map step adds one): skip this section and follow Steps. Use this section when the user quotes a D node, a condition-table row, a ⚠ item, or a sentence of a business section of an existing map and asks what it means.

In this mode, answer in the reply. Do not write or change any file. The map is the version the user judges, and `openspec/` is not in git, so an overwritten map is lost.

Find maps at `openspec/changes/*/logic-map.md` in the checkout that holds `openspec/`. In a dispatch worktree that is the main checkout, not the current directory; `git worktree list` prints it first. If the question names no map path or card and the search does not find exactly one map, ask which card before reading any map. If the map the question is about no longer exists, say so, quote the `## 邏輯表` line of that card's `report.md`, and stop. Do not answer from `design.md` or the code.

Read the logic map, then the `design.md`, `explore.md`, and `grill.md` in the same change directory as the map. Do not read the code. The map is the version the user judges by, and conditions re-derived from code make a second account that can disagree with it. When a file is missing, or none of them says something, such as who sets a value, write 「沒寫」 in the table cell. Do not guess.

When the quoted line is a sentence of `## 這支 PR 在做什麼（業務說明）` or of a feature's `### 業務上在做什麼`, find the D nodes it summarizes from that feature's 做了什麼, 流程圖, and 條件表, and open the reply with one line 「這句對到 D2、D4」 before the four parts. Parts 1 to 4 cover only those nodes, and part 2 gives no row to a gate before them; this overrides the every-gate rule of part 2. For a sentence of the top summary, search every feature's 做了什麼, 流程圖, and 條件表, write each node as 「功能 n Dm」, and answer only the situations the sentence names, across features when it spans them. When the sentence does not match the condition of a node it maps to, write 「這句跟 Dn 的條件不一致」 (「這句跟功能 n Dm 的條件不一致」 for a top-summary sentence) right after that line, quote the condition-table row, and list it in part 3 as a decision for the user with 2 to 4 options. When part of the sentence maps to a node and part maps to none, write 「這句有一部分對不到任何 D 節點」 right after that line, quote that part, and list it in part 3 as a decision for the user with 2 to 4 options. When the sentence maps to no D node but describes a step of 做了什麼 or an action in the flowchart, open the reply with 「這句對到 做了什麼第 n 步」 and answer from that step, with no decision. When it claims a check or a result that no step and no node shows, open the reply with 「這句對不到任何 D 節點」, quote the sentence, and write only part 3, not parts 1, 2, and 4, listing it there as a decision for the user with 2 to 4 options; do not read the code to find one.

Answer in 繁體中文, in four parts, in this order:

1. A table `| 程式名 | 誰設定 | 業務上是什麼 | 被擋時記成 |`. Add one row per function or constant the question touches. 誰設定 says who controls the value. 業務上是什麼 says what it means for a person. 被擋時記成 is what the system records or shows when it blocks.
2. One concrete setting, such as what an admin configured, and a table `| 你是誰 | 結果 |`. Give every gate on the path at least one row that reaches it.
3. The ⚠ items of the map, numbered. A `沒經過決定` item whose node is marked （既有）, or whose scenario happens on main too, is out of this card's scope: mark it 「範圍外，review 會開卡」 and do not list it as the user's product decision; unclassified items are scoped the same way, so an item of a map marked 沒有 design.md，未分類 on a （既有） node, or whose scenario happens on main too, is also marked 「範圍外，review 會開卡」. Mark every other `沒經過決定` item, and every other item of a map marked 沒有 design.md，未分類, as the user's product decision and give 2 to 4 options. For a `bug：違反 design Dn` item, say which design Dn it contradicts and what the code does instead. A `程式整理` item gets one sentence on why the branch cannot run. A `協調者代決：design Dn` item gets one sentence on what the coordinator chose; it is not a question for the user. Do not list what the map records under 照 design D. You never decide for the user. Do not mark any option as settled.
4. Sources as `path:line`. For each behavior, give one of three sources: the discussion record (`explore.md`, `grill.md`) decided it; the agent added it on its own in `design.md` (design.md mentions it, explore.md and grill.md do not); or, when only the map shows it and neither explore.md, grill.md nor design.md mentions it, write 「文件都沒寫，只有程式這樣做」 and cite the map's 位置 cell. Put each path outside the table, on its own line. A terminal does not make a path inside a table cell clickable.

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

⚠ 1：`PLAN_TIERS` 寫死。這是你的產品決定，選項：(a) 維持寫死；(b) 改成管理員可設定；(c) 改成每個組織各自設定。

出處：`PLAN_TIERS` 只有 pro，是 explore.md 定的。
openspec/changes/download-check/explore.md:7

`MAX_JOBS` 由管理員設定，是 agent 在 design.md 自己加的。
openspec/changes/download-check/design.md:12

`account.locked` 擋下載：文件都沒寫，只有程式這樣做。位置取自邏輯表：
src/download.py:9

## Output template

````markdown
# 邏輯表：<分支名>

範圍：`<base>...<head>` · 讀的檔：<n> 個 · 功能：<n> 個

## 這支 PR 在做什麼（業務說明）
…

## 名詞
- **<詞>**：<定義>

## 功能 1：<一句話>

### 業務上在做什麼
…

### 做了什麼
1. …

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
命中欄：U 只有是或否兩種；A 規則可能重疊但結果相同；F 照列的順序，第一條符合的算數。

| 節點 | 命中 | 規則 | 條件 | 結果 | 位置 |
|---|---|---|---|---|---|
| D1 <問句> | U | D1 | `<FEEL>` | <是的結果> | <file:line> |
|  |  | 其他 | 其餘 | <否的結果> |  |
| D2 <問句> | F | D2.1 | `<FEEL>` | <結果> | <file:line> |
|  |  | D2.2 | `<FEEL>` | <結果> |  |
|  |  | 其他 | 其餘 | <結果> |  |

照 design D：<節點> 照 design D<n>；…

### ⚠ 要看的地方
- <標籤>。<節點>。**<對人的後果>**
  - 情境：…
  - 現在：…
  - 規格：…
  - 選項：A（建議）…；B …
  - 位置：…
````

Read `references/examples.md` before writing your first map. It has three complete maps: a Bash hook, a Python decision chain, and a product feature.
