# 安裝與設定

這份從 [README](../README.md) 搬來，內容原樣保留：安裝、使用者層 settings、授權檔、herdr socket、onboarding、看板與收件匣子命令。

## 安裝（Claude Code 2.1.275+）

```
/plugin install opsx-workflow --marketplace Mikaelaaaaa/JustShipIt
```

或本機路徑：`claude plugin marketplace add <本機 clone 路徑> && claude plugin install opsx-workflow@opsx-workflow`。
需要 Python 3.11 以上（macOS 內建的 3.9 不夠，pyenv 或 brew 裝一個）。裝完跑一次 `bash <plugin root>/bin/opsx init --global`（裝 `~/.local/bin/opsx`、建 `~/.local/state/opsx/`、掛 herdr 看板 plugin），
再到每個要用的 repo 根目錄跑 `opsx init`。

`init --global` 會把 PATH 上 `python3` 背後真正的執行檔記在 `~/.local/state/opsx/python`，opsx 和 hooks 只用它（繞過 pyenv shim，每次省 250 ms 左右）。
升級到有這個檔的版本後、或 pyenv 換了 python 版本後，要再跑一次 `opsx init --global`；沒跑的話 opsx 會報錯，卡的 branch 上的授權閘門會擋下 Bash 呼叫。

`init --global` 與 `init` 也會改使用者層 Claude Code settings（`$CLAUDE_CONFIG_DIR/settings.json`，沒設才是 `~/.claude/settings.json`）。要寫什麼只有一份標準設定：`templates/settings.opsx.json`（opsx / openspec 的 allow 規則、opsx state 目錄可寫、`gh pr *` 與十三條 orca 子指令在沙盒外執行：`status`、`repo list/add/set`、`worktree list`、`tab create`、`terminal read`，加上 Orca 引擎用的唯讀與收尾動詞 `terminal list/wait/close` 與 `orchestration worker-list/worker-stop/check`。整個 `orca *`、`terminal create/send`、`orchestration worker-start/send/ask/reply`、`terminal switch`、`orchestration gate-*`、`orchestration task-*`、`computer`、`browser` 不放。`terminal create/send` 與 `orchestration` 的送出類動詞會把指令放進引號裡交給沒有沙盒的 terminal 執行，授權閘門第二級看的是把引號內容換成 `""` 的骨架，看不到內容，而授權檔只靠沙盒內寫不進去保護，卡就能在那裡替自己發授權或核准合併；這幾條等 orca-engine-socket 用固定動作的佇列代送。每條子指令單獨列，不用字首放行；授權檔唯讀）；`init` 在 repo 裡再把該 repo 的根目錄加進可寫目錄。state 目錄下的 `python`（hook 跑的 interpreter 路徑）與 `coordinator-settings.json`（主控 session 的設定）在沙盒內唯讀，所以要改它們得在沙盒外（你的終端機）跑 `opsx init --global`；rename 能否蓋過被 deny 的檔、hardlink 能否繞過，沒實測。「這個 repo 永遠」那級的授權在受保護位置的 `grants.toml`（`<state>-protected/grants.toml`，跟合併核准、卡片層與這次的授權同一個目錄），只由 `opsx answer --grant repo` 寫，不要手改。state 目錄裡的 `grants.toml` 不給任何授權：升級後在沙盒外跑一次 `opsx init --global`（或第一次 `opsx answer`），舊檔的內容會搬進受保護位置、改名成 `grants.toml.migrated`，搬了什麼會印出來；受保護位置已經有檔時不覆蓋，只改名舊檔。搬之前 repo 層授權不生效，閘門會多擋。閘門也在受保護位置記下每張卡第一次見到時的模式，取它與 dispatch.json 兩處較嚴的：刪掉 dispatch.json 或把卡改寬不會讓閘門放鬆，只有沙盒外的派工（看板）把卡重派成 interactive 才會。`opsx init` 在 opsx 程式碼位於被登記的 repo 內時（例如 opsx 自己的 repo）只警告：登記後所有 session 都能改那些程式碼。只追加不存在的項目，改檔前把原檔備份成 `settings.json.opsx-bak`，重跑不動；檔案不是合法 JSON 時直接報錯、不改它。

受保護位置的 `grants.toml` 也收 MCP 工具：每支工具一個鍵，寫完整工具名，例如 `[repos."Acmecorp-AI"]` 底下 `mcp__claude_ai_Claude_Docs__read = true`。只寫到 server（`mcp__claude_ai_Claude_Docs`）不收，因為同一台 server 有讀也有寫。值為 true 的鍵在派工與 relaunch 時進 autopilot claude pane 的 allow；interactive pane、codex 與協調者不吃這些鍵。gate 的 `action:` 寫逗號分隔的工具名時，`opsx answer --grant repo` 會替你寫這些鍵，`--grant card` 寫進這張卡的受保護授權；MCP 沒有「這次」。拿掉鍵之後重派，那支工具就不在 allow 裡。

標準設定加了 `pnpm docs:api` 與 `pnpm docs:api *` 的沙盒排除之後，之前裝過的機器要再跑一次 `opsx init --global`；沒跑的話 `opsx init --check` 會報缺 `sandbox.excludedCommands: pnpm docs:api`，agent 跑 `pnpm docs:api` 仍在沙盒裡、tsx 回 `listen EPERM`。

herdr socket 不在使用者層標準設定裡：能連它的 session 可以用 `herdr pane run` 在沒有沙盒的 pane 裡跑指令。一般 agent 的 herdr 動作照原設計走 `hooks/opsx-herdr-queue.sh`；只有主控 session（opsx coordinator）要開 socket，`opsx init --global` 會把設定寫到 `~/.local/state/opsx/coordinator-settings.json`，主控 session 在 herdr pane 裡跑 `opsx lead [<repo 路徑>]` 啟動：它在目前 workspace 開一個新 tab，用 herdr 名 `opsx-coordinator` 起 `claude --settings ~/.local/state/opsx/coordinator-settings.json --add-dir ~/.local/state/opsx --autocompact 400k`（協調者在 400K 就自動壓縮 context；卡的 pane 不帶），第一句載入 `/opsx-workflow:lead`（協調者的職責與回報格式）；已經在跑就告訴你它在哪個 pane，不開第二個。`opsx lead` 開協調者時會在 `~/.local/state/opsx/coordinator-launch.cksum` 記下啟動參數與設定檔內容的指紋；之後再跑遇到它已在跑，參數或設定改過、或沒有這份記錄（這功能之前起的協調者）時，會說是哪一樣，叫你關掉那個 pane 再跑 `opsx lead`；協調者被 `claude --resume` 掛回新 pane 時，SessionStart hook 會刪掉 `coordinator-launch.cksum`，之後 `opsx lead` 就說沒有啟動記錄；設定檔讀不出來時會說看不出它是不是舊的。它不會自己關掉協調者。主控 session 的設定另外讓 `opsx dispatch *` 在沙盒外跑（建 worktree 要寫 `.git/worktrees`，沙盒內唯讀），使用者層不放；升級後要在沙盒外重跑 `opsx init --global` 才拿得到，已在跑的協調者要關掉、用 `opsx lead` 重開才會讀到新設定，重寫會蓋掉手加的 `enabledPlugins`；裝好後在協調者裡手動驗下面三件事。**opsx 只追加、不刪除**：如果你以前手動在使用者層 settings 的 `sandbox.network.allowUnixSockets` 加過 herdr socket，要自己刪掉，否則每個 session 都還能連 herdr，上面的隔離不成立。

- `gh pr view <任一 PR>` 能跑：`--settings` 沒蓋掉使用者層的排除清單。
- `opsx dispatch <測試卡> …` 真的建出 `.claude/worktrees/<測試卡>`：主控 session 自己的排除規則有生效。
- `opsx dispatch x; touch <repo>/.git/worktrees/opsx-probe && echo OUTSIDE`：`.git/worktrees` 在沙盒內唯讀，只有沙盒外寫得進去。印出 `OUTSIDE` 表示 `;` 後面那段也在沙盒外跑：排除規則不會拆開串接的指令，串接的整串都在沙盒外。驗完刪掉探針檔 `<repo>/.git/worktrees/opsx-probe`。結果：未實測。

裝了 Orca（PATH 上有 `orca`）時，`opsx init` 會用 `orca repo add --path <repo 根目錄>` 把 repo 登記進 Orca，已登記就說已有。卡的 worktree 放在 `.claude/worktrees/<slug>`，Orca 把它算成內建來源 `.claude/worktrees/*`，這個來源預設隱藏、CLI 改不到：要在 Orca 側欄把它設成顯示一次（也可以設成全域預設），之後卡的 worktree 才會出現在側欄、點了就開。opsx 不設 `--external-worktree-visibility`，免得別的 session 的暫存 worktree 也出現。沒有 `orca` 就略過；Orca 沒開、或在 Claude 沙盒內跑 init（orca 會 EPERM）時只警告一行，init 照樣成功，Orca 開著時在一般 terminal 重跑 `opsx init` 就好。

新電腦 onboarding：裝好 plugin → `opsx init --global` → 每個 repo 根目錄 `opsx init` → `opsx init --check` 確認和標準設定一致（只讀；缺什麼逐項印出，exit 1）。要改全部機器的設定，改 `templates/settings.opsx.json`、再各跑一次 `opsx init --global`，不要手改各台的 settings。

`opsx init --global` 與 `opsx init --check` 也會掃使用者層（`$CLAUDE_CONFIG_DIR/skills/`，沒設用 `~/.claude/skills/`）與 repo 內 `.claude/skills/`，跟插件 `skills/` 同名的逐項警告；只警告，不影響 exit code，不動你的檔案。

資料夾要在 Claude Code 的信任對話框按過信任，專案層 settings 的 allow 與 additionalDirectories 才生效；`opsx init`、`opsx init --check`、`opsx dispatch` 發現 repo 沒信任會警告。opsx 自己的設定在使用者層，不受信任狀態影響；opsx 不會替你改信任紀錄。

合併核准、「這張卡」與「這次」的授權存在 `~/.local/state/opsx-protected/authz.json`（`init --global` 建，0700）。它刻意放在 `~/.local/state/opsx/` 之外，不要把它或它的父目錄加進任何 `additionalDirectories`：沙盒內的 session 寫得到 `dispatch.json`，所以閘門只信這裡。`opsx merge`、`opsx answer --grant card|this` 要在沙盒外跑（終端機或看板），在 agent 的沙盒裡會報「受保護位置寫不進去」。`opsx init` 的上層目錄檢查也涵蓋它：repo 根目錄是 state 目錄的上層時直接拒絕，`opsx-protected` 與 state 目錄同層，所以一併不會被開成可寫。

### codex worker

派給 codex 的卡要受同一組閘門管，opsx 也要裝成 codex plugin（codex 0.162 起會執行 Claude Code 格式的 plugin hook）：

```
codex plugin marketplace add ~/code/sandbox/opsx-workflow
codex plugin add opsx-workflow@opsx-workflow
```

再開一次 codex，啟動畫面「Hooks need review」選 Trust all and continue。codex 只跑信任過的 hook，信任綁 plugin 的內容：opsx 更新、重跑 `codex plugin add` 之後要重新信任，沒信任的 hook codex 一律不跑。
`opsx dispatch --agent codex --mode autopilot` 會先問 codex（`codex app-server` 的 `hooks/list`）opsx 的 hook 是否都已信任、codex 跑的那份 plugin 複本是否跟目前的 opsx 一致，沒有就拒派；interactive 不檢查，因為人在 pane 上看得到信任畫面。
`opsx init --global` 在 PATH 上有 codex 時會印出這幾步，但不改 `~/.codex/config.toml`。

## 看板

資料全是投影（`opsx collect`：`openspec/changes/*/`、`~/.local/state/opsx/`、`herdr agent list`、`glab mr view`），看板自己不存狀態。

- 網頁：herdr 裡叫 action `open-board`（`opsx init --global` 已 `herdr plugin link`），或 `bash herdr-board/scripts/open-board.sh`。
  五個頁面：`#board` 看板（總覽四格，加六欄 待處理 / 進行中 / 等待中 / 待指派 / 收件匣 / 已完成）、`#card/<repo>/<slug>` 卡片細節（動作、session 樹、卡內檔案）、`#changes` 全部卡、`#archived` 已歸檔、`#log` 紀錄；篩選條件寫在 hash 的 `?` 之後。進行中只放 apply 之後、pane 正在工作的卡；pane 沒在工作的（等 CI、等協調者、等別張卡合併、等背景工作，以及 MR 全綠、只差 agent 能處理的 report 項目時的等 agent 修、等 agent 產邏輯表、等 agent 跑全套、等 agent 判審後改動，和沒有 skill 能自己重產時的等協調者：邏輯表格式不對、等協調者：邏輯表沒產）放等待中；還沒到 apply 的一律在待指派。按鈕背後是 `opsx answer`（回 gate、三種授權答案）、`opsx dispatch`、`opsx merge`（寫一次性核准，叫 agent `/babysit merge`，閘門只放行那一次）、`opsx stop`；已合併、沒有活 pane 的卡另有「歸檔」，跑 `openspec archive <slug> -y`（有 pane 的留給協調者收尾）。
- 右側 pane：herdr 裡叫 action `open-pane`，在按鍵的 pane 右邊以 split 開 pane `board`（`python3 herdr-board/tui.py`）；這個 tab 已經開著就跳過去，不疊第二個。同一份清單，↑↓ 選、Enter 跳 pane、i / d 展開收件匣 / 已完成、q 關；不回 gate、不派工。
- 快捷鍵：herdr 的鍵綁 action，在 `~/.config/herdr/config.toml` 加兩段（prefix 是你 herdr 的前綴鍵）：
  ```toml
  [[keys.command]]
  key = "prefix+o"
  type = "plugin_action"
  command = "opsx-board.open-board"

  [[keys.command]]
  key = "prefix+shift+o"
  type = "plugin_action"
  command = "opsx-board.open-pane"
  ```
- 對原型看畫面：`python3 herdr-board/server.py --collect herdr-board/tests/fixtures/collect-sample.json`，開 `http://127.0.0.1:8791/#token=$(cat ~/.local/state/opsx/board-token)`。
- 收件匣欄：沒派出、還沒 explore 的卡（explore 過才到待指派欄），依 inbox.md 的 `source` 分組，加上沒有 repo 的「待分類」。每個按鈕都有對應的子命令，終端機做得到同一件事：
  - `opsx new --name <卡名> [--repo <path>] -- <一句話>`：＋新增，卡名必填，就是 slug（也是 PR 名和 branch 名）。範圍選到單一 repo 時建在那裡，否則寫進 `~/.local/state/opsx/unfiled/` 待分類。
  - `opsx file <slug> --repo <path>`：待分類選 repo 建卡。
  - `opsx drop <slug> [--repo <path>] -- <理由>`：捨棄，理由必填；收件卡歸檔並標 `outcome: declined`，待分類移到 `unfiled/dropped/`。
  - `opsx sync [--source gitlab|github|debt|obsidian]`：撈 `sources.toml` 登記的 repo 裡指派給你的 issue，和 code 裡的 `shortcut:` 註解，以 inbox.md 的 `source` 去重（含 archive），建殼或更新。`[obsidian]` 收件夾（`vault` / `folder`，含子資料夾）的每篇筆記進待分類，建好之後不再依筆記內容更新。上游關閉、註解刪掉只標記（列灰色），卡由你捨棄。每次跑完經 `opsx log --sync` 在 `~/.local/state/opsx/sync.log` 記一列 source `sync`（文字是新建、更新、沒變、錯誤數與第一個錯誤），紀錄 tab 讀得到；同一時間只跑一支，另一支退出碼 3。
  - 每日同步：`opsx init --global` 裝 launchd job `com.opsx.sync`（`~/Library/LaunchAgents/com.opsx.sync.plist`），每天 09:00 跑 `opsx sync`，輸出在 `~/.local/state/opsx/sync.out`。
- 紀錄 tab 在 `board-log` 那張卡（`openspec/workplan.yaml`）。

## 資料庫測試（ring3）自動跑

卡寫 `needs: run`、`by: coordinator`、建議 `pnpm vitest run --project ring3 <檔…>` 的 gate 時，`opsx coordinate` 在背景跑，不用人代跑。要先放一個設定檔：

```sh
printf '%s\n' 'postgres://<帳號>:<密碼>@127.0.0.1:5532/<x>_test' > ~/.local/state/opsx/ring3.conf
chmod 600 ~/.local/state/opsx/ring3.conf
```

- 只收 host 是 `127.0.0.1` 或 `localhost`、連的庫名以 `_test` 結尾、不帶 `?` 或 `#` 參數的 URL。沒有這個檔、讀不了或不符時，coordinate 不跑，把 gate 交給你。
- 這組帳號要是 superuser，只用來建庫、刪庫。只有 `CREATEROLE`、`CREATEDB` 不夠：PostgreSQL 16 起這種帳號不能把新角色設成庫的 owner，`vector` 這類 extension 也要 superuser 才能裝。
- 每張卡用自己的庫 `<x>_<卡名>_test`（前綴取設定裡的庫名），庫的 owner 是同名的角色：`LOGIN`、不是 superuser、不能建庫，密碼隨機產生，存在 `~/.local/state/opsx/ring3/pw/`（600）。設定庫裝過的 extension 先由設定的帳號在卡的庫裝好。每次跑前在卡的 worktree 跑 `pnpm db:migrate`。migrate 與測試只拿這個角色。卡歸檔後 coordinate 刪掉這個庫與角色。
- 這個角色擋的是寫錯，不是故意：它刪不了、改不了別的庫，但仍連得上同一台的其他庫。設定帳號的密碼如果還是 repo 的 `docker-compose.yml` 寫的預設值，卡的測試可以直接用那組帳號連上，角色隔離就沒有作用，要先改掉。建庫那一步目前從卡的 worktree 載入 `postgres` 套件，那個程序拿得到設定的帳號。
- 同一時間只跑一張卡，子程序用 `nice` 降低優先權。`memory_pressure -Q` 的剩餘記憶體低於 10% 時這輪不跑，看板標「排隊：記憶體不足」，正在跑的標「程式在跑」。讀不到剩餘記憶體時 gate 交給你。
- 同一張卡的同一個測試檔紅 3 次後不再自動跑，gate 交給你。逾時、或測試沒印出哪個檔紅就結束，建議裡每個檔各算一次。
- 找不到 `sandbox-exec`、上次代跑起不來（例如 state 目錄寫不進），或上次跑完答案寫不進 gate 時，gate 也交給你。

# 附錄：舊版 README 的其餘內容

以下從舊版 README 原文搬來（Skills、Agents、Hooks、流程圖、Autopilot、Install、Structure、Dependencies），沒有改字。Hooks 表是舊版的清單，現在實際掛哪些 hook 以 `hooks/hooks.json` 為準。相依另外要有 openspec CLI（`npm i -g @fission-ai/openspec`），看板與派工要 herdr。

## Skills

| Skill | Description |
|-------|-------------|
| `/explore` | Thinking partner + domain-aware grilling. Challenges plans against CONTEXT.md, sharpens terminology, captures decisions in ADRs, breaks work into multi-feature workplans. |
| `/sync` | Analyze codebase → maintain `docs/ARCHITECTURE.md` (Mermaid diagrams for humans) and `CODEBASE.md` (structured context for AI). Reconciles workplan against reality when architecture changes. |
| `/status` | Read-only dashboard showing workplan progress across all features, changes, and tasks. Suggests next action. |
| `/propose` | Propose a new OpenSpec change — creates proposal, design, and tasks artifacts in one step. |
| `/apply` | Implement tasks from an OpenSpec change. **Interactive** (default): step-by-step with pauses. **Autopilot** (`--auto`): autonomous implement → self-check → test → commit → dual-pass review → auto-fix → PR. |
| `/archive` | Archive a completed change. Checks artifact/task completion, syncs delta specs. |
| `/pr` | Create a well-formatted pull request with conventional commit title and structured body. |
| `/review` | Dual-pass spec-driven code review. Spawns two parallel agents — spec conformance + code quality — and merges findings into a graded report (Bug / Must-fix / Suggestion). |

## Agents

| Agent | Model | Purpose |
|-------|-------|---------|
| `structure-analyzer` | Sonnet | Extract architectural structure from source files |
| `doc-renderer` | Sonnet | Generate Mermaid/ASCII documentation from analysis data |

## Hooks

| Hook | Event | What it does |
|------|-------|-------------|
| `security-guard.sh` | PreToolUse (Bash) | Blocks push to main, force push, .env staging, AI attribution, credential leaks (14 patterns) |
| `secret-mask.sh` | PostToolUse (Bash) | Warns if Bash output contains exposed secrets (11 patterns) |
| `conventional-commit.sh` | PostToolUse (Bash) | Warns if commit message doesn't follow `feat:\|fix:\|chore:` format |

## Workflow

```
                ┌──────────────────────────────────────────┐
                │           Development Workflow            │
                └──────────────────────────────────────────┘

  ┌─────────┐     ┌──────────┐     ┌─────────────────────────────┐     ┌─────────┐
  │ /explore │────▶│ /propose │────▶│          /apply             │────▶│  /pr    │
  │         │     │          │     │                             │     │         │
  │ Think   │     │ Plan     │     │ Build ─▶ Self-check ─▶ Test │     │ Ship    │
  │ Grill   │     │ Design   │     │   │                         │     │ Merge   │
  │ Decide  │     │ Tasks    │     │   ▼                         │     │         │
  └────┬────┘     └──────────┘     │ Dual-pass /review           │     └────┬────┘
       │                           │ ├─ Spec conformance agent   │          │
       ▼                           │ └─ Code quality agent       │          ▼
  ┌─────────┐   ┌──────────┐      │   │                         │    ┌──────────┐
  │CONTEXT  │   │ /status  │      │   ▼                         │    │ /archive │
  │.md +    │   │          │      │ Auto-fix (inline) ─▶ Commit │    │          │
  │ADRs     │   │ Dashboard│      └─────────────────────────────┘    │ Finalize │
  └─────────┘   └──────────┘                                        └──────────┘

  ┌──────────┐
  │ /sync    │  ◄── Run after major changes to update ARCHITECTURE.md + CODEBASE.md
  └──────────┘
```

### Typical Flow

1. **Explore** — `/explore` to think through an idea, challenge it, sharpen the domain language
2. **Propose** — `/propose` to create an OpenSpec change with proposal, design, and tasks
3. **Apply** — `/apply` to implement tasks from the change (interactive or autopilot)
4. **Sync** — `/sync` to update architecture docs after changes
5. **Review** — `/review` to verify implementation against spec + code quality (built into autopilot, or standalone)
6. **PR** — `/pr` to create a well-formatted pull request
7. **Archive** — `/archive` to finalize and archive the completed change

A card that is too big gets split by `/explore` into sessions, main changes and sub-changes: see `references/work-split.md`.

### Autopilot Flow (`/apply --auto --pr`)

In full autopilot mode, `/apply` handles the entire cycle automatically:

```
implement task → self-check (4 greps) → next task → ... → test → commit
                                                                    ↓
                                            spawn 2 review agents (parallel)
                                            ├── Agent A: spec conformance
                                            └── Agent B: code quality + sibling files
                                                                    ↓
                                            merge + validate evidence → inline fix → test → commit → PR
```

**Self-check** (after each task): 4 concrete grep-based checks — unused imports, pattern divergence from sibling files, dead dependencies, copy-paste duplication. Issues are fixed inline immediately.

**Dual-pass review** (after all tasks committed): Two parallel agents independently review the work — one checks spec conformance (design decisions, goals, tasks), the other checks pure code quality (bugs, dead code, cross-file consistency). Findings require evidence:
- **Bug**: must describe a concrete failure scenario
- **Must-fix**: must cite a specific spec decision (D1, D2...) or convention rule
- No evidence → auto-downgrade to Suggestion → no auto-fix

**Auto-fix**: Only Bug and Must-fix findings with validated evidence are fixed. Fixes are scoped to the exact file:line identified. One fix cycle max — prevents infinite loops.

### When to use `/sync`

- After merging a major feature (keeps docs current + reconciles workplan)
- When onboarding someone new (generates a structural overview)
- Before starting a big refactor (understand the current shape)
- When docs feel stale or outdated

## Install

見上面「安裝」。改了 plugin 檔案後要重開 Claude Code 才載得到新的 skill / hook；`claude plugin update opsx-workflow` 同步 marketplace 來源。

## Structure

```
opsx-workflow/
├── .claude-plugin/plugin.json
├── skills/
│   ├── explore/                  # Think + grill + capture
│   │   ├── SKILL.md
│   │   └── references/
│   │       ├── CONTEXT-FORMAT.md
│   │       └── ADR-FORMAT.md
│   ├── sync/                     # Architecture doc sync
│   │   ├── SKILL.md
│   │   └── references/
│   │       ├── architecture-template.md
│   │       └── codebase-template.md
│   ├── status/SKILL.md            # Read-only workplan dashboard
│   ├── propose/SKILL.md          # Propose OpenSpec change
│   ├── apply/SKILL.md            # Implement change tasks
│   ├── archive/SKILL.md          # Archive completed change
│   ├── pr/SKILL.md               # Create pull request
│   └── review/SKILL.md           # Code review
├── agents/
│   ├── structure-analyzer.md
│   └── doc-renderer.md
├── hooks/
│   ├── hooks.json
│   ├── security-guard.sh         # PreToolUse: block dangerous ops + credential scan
│   ├── secret-mask.sh            # PostToolUse: warn on secret exposure
│   └── conventional-commit.sh    # PostToolUse: conventional commit format check
├── evals/evals.json
└── README.md
```

## Dependencies

- **gh** CLI (for `/pr` and `/review`)
- **understand-anything** plugin (optional — `/sync` uses it for faster scanning if available)
