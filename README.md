<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/justshipit-logo-dark.svg" />
    <img src="docs/assets/brand/justshipit-logo-light.svg" alt="JustShipIt" width="420" />
  </picture>
</p>

<p align="center"><b>A Claude Code plugin that takes each change from an inbox card to a reviewed pull request, tracks every card on one board, and leaves the merge to you.</b></p>

<p align="center"><a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="Licence: MIT" /></a></p>

<p align="center">English · <a href="#繁體中文">繁體中文</a></p>

<a href="docs/assets/board-demo.mp4"><img src="docs/assets/board-demo.gif" alt="Screen recording of the JustShipIt board. A card opens a drawer on the right, a gate is answered with Allow, then the Changes, Archived, and Log pages are shown. Click for the full-resolution MP4." width="100%" /></a>

## Why it exists

When several Claude Code agents work at the same time, the hard part is tracking how far each change has gone and which agent is waiting for you. JustShipIt gives every change a spec and tests written before the code. A pull request opens only after review passes. All cards sit on one board. An agent asks you something only when it needs permission or a decision, and it asks by writing a gate.

You always press merge yourself. Each pull request comes with a logic map drawn from the diff alone, so you judge the logic by what the code does, not by what the agent says it does.

## How it works

An idea starts as an inbox card. The card then passes through seven stations in order: explore, grill, propose, apply, review, pr, and babysit. Each station is a skill, and each skill writes its output to `openspec/changes/<card>/` in the target repository. Agents work in git worktrees. A card does not move on while its tests are red or its review has not passed. When an agent needs your permission or a choice, it writes a gate and moves on to other work.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.svg" />
  <img src="docs/assets/architecture-light.svg" alt="Architecture diagram. A card moves from the inbox through explore, grill, propose, apply, review, pr, and babysit, and is archived after a person merges it. opsx lead, drive, and coordinate move cards forward in the background. Agent panes write gates and status for the board. Pull requests open on GitHub or GitLab. The person only answers gates and presses merge." width="100%" />
</picture>

Three background roles move cards forward:

- `opsx drive` starts when you run `opsx dispatch <card> --mode autopilot`, which opens a worktree and a herdr pane. Each loop, it reads the card's state and sends the card to the next station. It runs from explore to an open merge request with a logic map, then stops for your review. After you approve, it runs babysit to resolve conflicts and fix CI. It waits while the card has an open gate. It stops when the merge request is open, is not a draft, has no conflicts, has green CI, and has no unresolved review threads.
- `opsx coordinate` runs every 5 minutes through launchd. It closes out merged cards, notifies you of gates waiting for an answer, re-dispatches cards whose pane has died, and dispatches P0 and P1 cards whose dependencies have merged. It does not move cards between stations, and it does not merge.
- `opsx lead` is the coordinator session. It receives a notification when a card stops and needs a person. It passes each gate to you with a recommendation and does not answer for you. It also lists the cards that are ready to merge and a merge order that avoids conflicts. After a merge, it stops the pane and archives the card.

You do two things:

- **Answer gates.** Actions that need permission, such as a push, opening a merge request, or installing a package, become gates. Choices that only you can make also become gates. Answer on the board or run `opsx answer <card> --gate <id> <text>`.
- **Merge.** Press **Merge** on the board or run `opsx merge <card>`. This writes a one-time approval, and an agent then performs that one merge. An agent cannot approve its own merge. Read the logic map before you merge to see what the pull request does.

## Features

- **A fixed sequence of stations.** Each station is one skill and leaves a document, so you can trace where every decision came from.
- **Tests first.** For each task, apply writes the test, runs it to see it fail, and then writes the code. Review refuses to start while tests are red.
- **Three reviewers.** A spec-conformance reviewer, a code-quality reviewer, and an adversarial reviewer run in parallel. Small chore and bug-fix cards get one merged reviewer and no adversarial review. Findings within the card's scope go back to apply. Findings outside the scope become new cards.
- **Logic map.** When the merge request opens, the logic-map skill reads only the diff and produces a feature list, a flowchart, and a condition table. It does not read the description or the commit messages. The card waits until you have reviewed the map.
- **Splitting large cards.** A card that is too large is split into a session, a main change, and sub-changes. You confirm the split once, and the work then follows the workplan. See [references/work-split.md](references/work-split.md).
- **Permission gate.** Any action that you have not granted becomes a gate. The agent does not sit waiting in the terminal.

### The board

`opsx collect` computes all board data from the card files, the state directory, herdr, and merge request status. The board stores no state of its own.

- The top bar has navigation (Board, Changes, Archived, Log), search, and a filter button.
- The overview shows the cards waiting for you, the spread of cards across stations, agents and merge requests, and progress per repository.
- Cards in each column are grouped by feature, and groups can collapse.
- Click a card to open a drawer from the right. You can answer a gate from the drawer.
- The card detail page shows the documents in the card's directory. From there you can stop the card, re-dispatch it, or change its priority.
- You can archive a merged card. The board runs `openspec archive` for you.
- A herdr side pane shows the same list in the terminal.

<table>
  <tr>
    <td width="50%"><img src="docs/assets/board-web-framed.png" alt="Board: navigation, search, and overview at the top, with columns by station below, grouped by feature" /><br /><sub>Board: which cards wait for you and how far each column has got</sub></td>
    <td width="50%"><img src="docs/assets/drawer-web-framed.png" alt="Drawer: opens from the right after a card is clicked, with the gate and its option buttons at the top and progress and card details below" /><br /><sub>Drawer: answer a gate and see progress without leaving the board</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/card-detail-web-framed.png" alt="Card detail page: gates, action buttons, and the list and contents of the card's documents" /><br /><sub>Detail page: read each document of the card, stop it, or re-dispatch it</sub></td>
    <td width="50%"><img src="docs/assets/changes-web-framed.png" alt="Changes page: every openspec change grouped by repository, with status, station, and priority" /><br /><sub>Changes: the station and priority of each change, by repository</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/archived-web-framed.png" alt="Archived page: finished cards grouped by repository, one line per card with title and slug" /><br /><sub>Archived: finished cards, by repository</sub></td>
    <td width="50%"><img src="docs/assets/log-web-framed.png" alt="Log page: a timeline grouped by date. Each row shows time, card, actor, content, and a category tag. Filters at the top select your answers, decisions made for you, dispatches, and merges." /><br /><sub>Log: your answers, decisions made for you, dispatches, and merges on one timeline</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/opsx-tui-demo-framed.png" alt="herdr side-pane board in the terminal: waiting for you, in progress, unassigned, inbox, and done, one card per line" /><br /><sub>herdr side pane: ▲ marks a gate waiting for you, ● marks a card an agent is working on, and Enter jumps to that card's pane</sub></td>
    <td width="50%"></td>
  </tr>
</table>

<sub>The projects and cards in the screenshots are made-up demo data. The interface text is in Traditional Chinese.</sub>

## Install

You need:

- Claude Code 2.1.275 or later, with the sandbox turned on in settings. The security model depends on it.
- Python 3.11 or later.
- The openspec CLI: `npm i -g @fission-ai/openspec`.
- `gh` or `glab`, to open pull requests and merge requests.
- herdr, a terminal workspace tool with workspaces, tabs, and panes. JustShipIt runs each agent in a herdr pane and adds the board as a herdr plugin.

Install the plugin from Claude Code:

```
/plugin install opsx-workflow --marketplace Mikaelaaaaa/JustShipIt
```

Run the global set-up once in a terminal, then initialise each repository you want to use from its root directory:

```
bash <plugin root>/bin/opsx init --global
opsx init
```

To open an inbox card, run `opsx new --name <card-name> -- "one sentence on what you want to do"`. The card name also becomes the pull request name and the branch name. Then press dispatch on the board, or run `/opsx-workflow:explore <card>` in Claude Code.

| Platform | Support |
|----------|---------|
| macOS | Full. `opsx init --global` uses launchd to install a daily `opsx sync` and a 5-minute `opsx coordinate`. |
| Linux | The skills and the `opsx` CLI work. There is no `launchctl`, so you schedule `opsx sync` and `opsx coordinate` yourself. |
| Windows | Not tested. `opsx` is a bash script. |

[docs/setup.md](docs/setup.md) covers user-level settings, the sandbox and grant files, the herdr socket, and setting up a new computer. That document is in Traditional Chinese.

## Common commands

| Command | What it does |
|---------|--------------|
| `opsx init --global` | One-time set-up: the CLI, the state directory, the board plugin, and global settings |
| `opsx init` | Install openspec and the opsx schema in the current repository |
| `opsx new --name <card> -- <sentence>` | Open an inbox card |
| `opsx dispatch <card>` | Hand the card to an agent: open a worktree and a pane, and send the first prompt |
| `opsx answer <card> --gate <id> <text>` | Answer a gate an agent left |
| `opsx approve <card> --sha <reviewed commit>` | Approve the reviewed merge request so the card moves on. Add `--auto-merge` to merge automatically. |
| `opsx merge <card>` | Write a one-time merge approval. Run it outside the sandbox. |
| `opsx stop <card>` | Stop a dispatched card |
| `opsx sync` | Pull issues assigned to you and `shortcut:` comments in the code into the inbox |
| `opsx lead` | Open the coordinator session, which reports progress on every card |

For the full list, run `opsx --help`.

## Security model

- With the Claude Code sandbox on, an agent can write only to the current repository, its worktrees, and the opsx state directory. JustShipIt does not turn the sandbox on for you.
- For actions such as a push, opening a merge request, or a database migration, the permission gate checks which grants you have given. If there is no grant, the action becomes a gate.
- Merge approvals are stored in a location that the sandbox cannot write to. Only you can write there, from a terminal outside the sandbox or from the board.
- Only the coordinator session can connect to the herdr socket. Other agents send their herdr actions through a restricted queue.

[docs/setup.md](docs/setup.md) lists the details and the parts not yet verified.

## Repository layout

```
skills/        One skill per station (explore, grill, propose, apply, review, pr, babysit) plus lead, dispatch, logic-map, and others
bin/opsx       CLI entry point. `opsx <cmd>` loads bin/lib/<cmd>.sh
hooks/         Claude Code hooks: prompt router, commit gate, permission gate, stop gate (registered in hooks/hooks.json)
herdr-board/   Web board (server.py, web/index.html) and terminal pane (tui.py). Both only read `opsx collect` output.
schemas/opsx/  The openspec schema that `opsx init` installs in a target repository
templates/     Claude Code settings templates that `opsx init` merges in
references/    Shared rules: grant levels, priority, work splitting
tests/         Shell and Python tests (bash tests/run.sh)
```

## Documentation

All linked documents are in Traditional Chinese.

| Document | Contents |
|----------|----------|
| [docs/setup.md](docs/setup.md) | Installation, user-level settings, the sandbox and grant files, the herdr socket, new-computer set-up, and board and inbox subcommands |
| [references/work-split.md](references/work-split.md) | How a large card splits into a session, a main change, and sub-changes |
| [references/priority.md](references/priority.md) | How card priority P0, P1, and P2 is set |
| [references/grants.md](references/grants.md) | The three grant levels: what agents do directly, what needs a grant, and what only a person can do |
| [UPSTREAM.md](UPSTREAM.md) | Files copied or adapted from other projects, with source and version |

## Status

- **Working.** Every station, the web board and the herdr side pane, the permission gate, and background dispatch and coordination.
- **Partial.** Linux has no built-in scheduling. Windows is not tested.
- **Planned.** Version 1.0: any computer can run a card from inbox to pull request after installation. Version 2.0: card worktrees open in the Orca IDE, and Orca replaces herdr for running agents.
- **Language.** Skill prompts, generated documents, the board interface, and most documentation are in Traditional Chinese.

## Contributing

- Run the tests with `bash tests/run.sh [pattern]`. `pattern` filters by test file name. Without it, all tests run.
- Changes to this repository also go through the opsx flow: open a card, then explore, grill, propose, apply, review, and pr.
- [UPSTREAM.md](UPSTREAM.md) lists the files copied or adapted from elsewhere, including skills from pstack and templates from openspec. Diff each file against it when you upgrade an upstream version.

## Licence

[MIT](LICENSE)

---

## 繁體中文

<a href="#why-it-exists">English</a> · 繁體中文

### 解決什麼問題

同時讓好幾個 Claude Code agent 做事，難的是記得每件事做到哪、哪個 agent 在等你。JustShipIt 讓每個改動先有 spec 和先寫的測試，review 過了才開 PR，所有卡放在同一個看板，只有要授權或要你選的事才寫成 gate 找你。合併永遠由你按，每支 PR 附一張只從 diff 畫出的邏輯表。

### 怎麼運作

一個想法先變成一張收件卡，之後依序經過 explore、grill、propose、apply、review、pr、babysit，每一站是一個 skill，產出留在 `openspec/changes/<卡>/`。agent 在 worktree 裡做，測試沒綠、review 沒過就不會往下走。

- `opsx drive`：每張 autopilot 卡一個迴圈，送下一站，開出 MR 和邏輯表後停下等你審；審過接 babysit。
- `opsx coordinate`：launchd 每 5 分鐘一輪，收尾已合併的卡、通知 gate、重派死掉的 pane、派依賴已合併的 P0、P1 卡。不送站，不合併。
- `opsx lead`：協調者 session，把 gate 連同建議轉給你，列出可合併的卡與合併順序。

你要做的：回 gate（看板或 `opsx answer <卡> --gate <id> <文字>`），以及合併（看板按「合併」或 `opsx merge <卡>`，寫一次性核准，agent 自己合不了）。

### 安裝

需要 Claude Code 2.1.275 以上並開沙盒、Python 3.11 以上、openspec CLI（`npm i -g @fission-ai/openspec`）、`gh` 或 `glab`、herdr。

```
/plugin install opsx-workflow --marketplace Mikaelaaaaa/JustShipIt
bash <plugin root>/bin/opsx init --global
opsx init
```

開卡：`opsx new --name <卡名> -- "一句話說你要做什麼"`。macOS 全部支援；Linux 要自己排程 `opsx sync` 與 `opsx coordinate`；Windows 沒測過。細節見 [docs/setup.md](docs/setup.md)。

### 安全模型

- 開沙盒後 agent 只能寫目前 repo、worktree 與 opsx 狀態目錄。
- push、開 MR、遷移資料庫先看授權，沒給就寫成 gate。
- 合併核准存在沙盒寫不到的位置。
- 只有協調者 session 連得到 herdr socket。

### 狀態

可用：流程每一站、網頁看板與 herdr 右側 pane、授權閘門、背景派工與協調。部分：Linux 沒有內建排程，Windows 沒測過。規劃中：1.0 任一台電腦裝好就能從收件跑到 PR；2.0 執行層從 herdr 換成 Orca。

### 參與開發

`bash tests/run.sh [pattern]` 跑測試。這個 repo 自己的改動也走 opsx 流程。

### 授權

[MIT](LICENSE)
