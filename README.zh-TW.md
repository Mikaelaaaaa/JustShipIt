[English](README.md) · **繁體中文**

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/justshipit-logo-dark.svg" />
    <img src="docs/assets/brand/justshipit-logo-light.svg" alt="JustShipIt" width="420" />
  </picture>
</p>

<p align="center"><b>一個 Claude Code plugin：把每個改動從收件卡一路帶到 review 過的 PR，所有卡放在同一個看板上，合併留給你按。</b></p>

<p align="center"><a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="授權：MIT" /></a></p>

<a href="docs/assets/board-demo.mp4"><img src="docs/assets/board-demo.gif" alt="JustShipIt 看板的螢幕錄影。點一張卡，右邊打開抽屜，按「允許」回一個 gate，接著依序看變更、已歸檔、紀錄三頁。點下去看原解析度的 MP4。" width="100%" /></a>

## 解決什麼問題

同時讓好幾個 Claude Code agent 做事，難的是記得每個改動做到哪、哪個 agent 在等你。JustShipIt 讓每個改動先有 spec，測試在程式之前寫。review 過了才開 PR。所有卡放在同一個看板。agent 只有在要你授權或要你決定時才找你，找你的方式是寫一個 gate。

合併永遠由你自己按。每支 PR 都附一張只從 diff 畫出來的邏輯表，所以你是照程式實際做了什麼來判斷邏輯，不是照 agent 說它做了什麼。

## 怎麼運作

一個想法先變成一張收件卡。之後這張卡依序經過七站：explore、grill、propose、apply、review、pr、babysit。每一站是一個 skill，每個 skill 把產出寫進目標 repo 的 `openspec/changes/<卡>/`。agent 在 git worktree 裡做事。測試還紅、或 review 還沒過，卡就不會往下走。agent 需要你授權或要你選的時候，就寫一個 gate，然後先去做別的事。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.svg" />
  <img src="docs/assets/architecture-light.svg" alt="架構圖。一張卡從收件匣出發，經過 explore、grill、propose、apply、review、pr、babysit，人按下合併之後歸檔。opsx lead、drive、coordinate 在背景把卡往前推。agent 的 pane 寫 gate 和狀態給看板讀。PR 開在 GitHub 或 GitLab。人只做兩件事：回 gate、按合併。" width="100%" />
</picture>

背景有三個角色把卡往前推：

- `opsx drive`：你執行 `opsx dispatch <卡> --mode autopilot` 時啟動，這個指令會開一個 worktree 和一個 herdr pane。每一輪它讀卡的狀態，把卡送到下一站。它從 explore 一路跑到開出 MR 並附上邏輯表，然後停下來等你審。你核准之後，它跑 babysit 解衝突、修 CI。卡上有沒回的 gate 時它會等。MR 開著、不是 draft、沒有衝突、CI 綠、沒有未解決的 review 討論時，它就停。
- `opsx coordinate`：由 launchd 每 5 分鐘跑一次。它收尾已合併的卡、通知你還沒回的 gate、重派 pane 已經死掉的卡，並派出依賴已合併的 P0、P1 卡。它不把卡送到下一站，也不合併。
- `opsx lead`：協調者 session。卡停下來需要人時，它會收到通知。它把每個 gate 連同建議轉給你，不替你回答。它也列出可以合併的卡，以及不會互相衝突的合併順序。合併之後，它關掉 pane 並歸檔這張卡。

你要做兩件事：

- **回 gate。** 要授權的動作，例如 push、開 MR、裝套件，會變成 gate。只有你能做的選擇也會變成 gate。在看板上回，或執行 `opsx answer <卡> --gate <id> <文字>`。
- **合併。** 在看板按 **合併**，或執行 `opsx merge <卡>`。這會寫下一次性的核准，接著由 agent 執行這一次合併。agent 不能核准自己的合併。合併前先看邏輯表，確認這支 PR 做了什麼。

## 功能

- **固定順序的站。** 每一站是一個 skill，都會留下一份文件，所以每個決定都查得到是從哪來的。
- **測試先寫。** 每個 task，apply 先寫測試、跑一次看它失敗，再寫程式。測試還紅時，review 不會開始。
- **三個 reviewer。** 一個看有沒有照 spec 做，一個看程式品質，一個專門挑毛病，三個同時跑。小的 chore 和 bug-fix 卡只用一個合併版 reviewer，不做挑毛病的 review。卡範圍內的發現退回 apply 修，範圍外的發現開成新卡。
- **邏輯表。** MR 開出來時，logic-map skill 只讀 diff，產出功能清單、流程圖和條件表。它不讀 MR 描述，也不讀 commit 訊息。你看過邏輯表之前，卡會一直等。
- **拆大卡。** 太大的卡會拆成一個 session、一個主改動和幾個子改動。你只要確認一次拆法，之後就照 workplan 做。見 [references/work-split.md](references/work-split.md)。
- **授權閘門。** 你沒授權過的動作都會變成 gate。agent 不會卡在終端機裡乾等。

### 看板

`opsx collect` 從卡的檔案、狀態目錄、herdr 和 MR 狀態算出看板要的所有資料。看板自己不存任何狀態。

- 上方列有導覽（看板、變更、已歸檔、紀錄）、搜尋和篩選按鈕。
- 總覽顯示等你處理的卡、卡在各站的分布、agent 和 MR，以及每個 repo 的進度。
- 每一欄的卡依功能分組，組可以收起來。
- 點一張卡，右邊會打開抽屜。可以直接在抽屜裡回 gate。
- 卡的詳細頁顯示卡目錄裡的文件。可以在那裡停下這張卡、重派，或改優先順序。
- 已合併的卡可以歸檔。看板會替你執行 `openspec archive`。
- herdr 右側 pane 在終端機裡顯示同一份清單。

<table>
  <tr>
    <td width="50%"><img src="docs/assets/board-web-framed.png" alt="看板：上方是導覽、搜尋和總覽，下方是依站分的欄，欄內依功能分組" /><br /><sub>看板：哪些卡在等你、每一欄做到哪</sub></td>
    <td width="50%"><img src="docs/assets/drawer-web-framed.png" alt="抽屜：點卡後從右邊打開，上方是 gate 和選項按鈕，下方是進度和卡的細節" /><br /><sub>抽屜：不離開看板就能回 gate、看進度</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/card-detail-web-framed.png" alt="卡的詳細頁：gate、動作按鈕，以及卡的文件清單和內容" /><br /><sub>詳細頁：讀卡的每一份文件，停下或重派這張卡</sub></td>
    <td width="50%"><img src="docs/assets/changes-web-framed.png" alt="變更頁：所有 openspec 改動依 repo 分組，列出狀態、站和優先順序" /><br /><sub>變更：每個改動在哪一站、優先順序多少，依 repo 分</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/archived-web-framed.png" alt="已歸檔頁：做完的卡依 repo 分組，一行一張卡，列出標題和 slug" /><br /><sub>已歸檔：做完的卡，依 repo 分</sub></td>
    <td width="50%"><img src="docs/assets/log-web-framed.png" alt="紀錄頁：依日期分組的時間軸。每一列有時間、卡、執行者、內容和分類標籤。上方的篩選可以選你的回答、替你做的決定、派工和合併。" /><br /><sub>紀錄：你的回答、替你做的決定、派工、合併，放在同一條時間軸</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/opsx-tui-demo-framed.png" alt="終端機裡的 herdr 右側 pane 看板：等你、進行中、未指派、收件匣、已完成，一行一張卡" /><br /><sub>herdr 右側 pane：▲ 表示有 gate 在等你，● 表示有 agent 正在做這張卡，按 Enter 跳到那張卡的 pane</sub></td>
    <td width="50%"></td>
  </tr>
</table>

<sub>截圖裡的專案和卡都是假的示範資料。介面文字是繁體中文。</sub>

## 安裝

你需要：

- Claude Code 2.1.275 以上，並在設定裡開啟沙盒。安全模型靠它。
- Python 3.11 以上。
- openspec CLI：`npm i -g @fission-ai/openspec`。
- `gh` 或 `glab`，用來開 PR 和 MR。
- herdr，一個有 workspace、tab 和 pane 的終端機工作區工具。JustShipIt 讓每個 agent 在一個 herdr pane 裡跑，並把看板裝成 herdr plugin。

在 Claude Code 裡安裝 plugin：

```
/plugin install opsx-workflow --marketplace Mikaelaaaaa/JustShipIt
```

在終端機跑一次全域設定，然後到每個要用的 repo 根目錄初始化：

```
bash <plugin root>/bin/opsx init --global
opsx init
```

開一張收件卡：執行 `opsx new --name <卡名> -- "一句話說你要做什麼"`。卡名也會變成 PR 名稱和 branch 名稱。接著在看板按派工，或在 Claude Code 執行 `/opsx-workflow:explore <卡>`。

| 平台 | 支援程度 |
|------|----------|
| macOS | 完整。`opsx init --global` 用 launchd 裝好每天一次的 `opsx sync` 和每 5 分鐘一次的 `opsx coordinate`。 |
| Linux | skill 和 `opsx` CLI 都能用。沒有 `launchctl`，所以 `opsx sync` 和 `opsx coordinate` 要自己排程。 |
| Windows | 沒測過。`opsx` 是 bash 腳本。 |

[docs/setup.md](docs/setup.md) 說明使用者層級的設定、沙盒和授權檔、herdr socket，以及怎麼在新電腦上設定。這份文件是繁體中文。

## 常用指令

| 指令 | 做什麼 |
|------|--------|
| `opsx init --global` | 只做一次的設定：CLI、狀態目錄、看板 plugin 和全域設定 |
| `opsx init` | 在目前的 repo 裝好 openspec 和 opsx schema |
| `opsx new --name <卡> -- <一句話>` | 開一張收件卡 |
| `opsx dispatch <卡>` | 把卡交給 agent：開 worktree 和 pane，送出第一句 prompt |
| `opsx answer <卡> --gate <id> <文字>` | 回 agent 留下的 gate |
| `opsx approve <卡> --sha <審過的 commit>` | 核准審過的 MR，讓卡往下走。加 `--auto-merge` 會自動合併。 |
| `opsx merge <卡>` | 寫下一次性的合併核准。要在沙盒外執行。 |
| `opsx stop <卡>` | 停下一張已派出的卡 |
| `opsx sync` | 把指派給你的 issue 和程式碼裡的 `shortcut:` 註解拉進收件匣 |
| `opsx lead` | 打開協調者 session，回報每張卡的進度 |

完整清單請執行 `opsx --help`。

## 安全模型

- 開了 Claude Code 沙盒之後，agent 只能寫目前的 repo、它的 worktree 和 opsx 狀態目錄。JustShipIt 不會替你開沙盒。
- push、開 MR、遷移資料庫這類動作，授權閘門會檢查你給過哪些授權。沒給過，這個動作就變成 gate。
- 合併核准存在沙盒寫不到的位置。只有你能寫進去，方法是在沙盒外的終端機，或在看板上操作。
- 只有協調者 session 能連到 herdr socket。其他 agent 要做 herdr 動作，得透過一個有限制的佇列。

[docs/setup.md](docs/setup.md) 列出細節，以及還沒驗證過的部分。

## Repo 結構

```
skills/        每一站一個 skill（explore、grill、propose、apply、review、pr、babysit），另有 lead、dispatch、logic-map 等
bin/opsx       CLI 入口。`opsx <cmd>` 會載入 bin/lib/<cmd>.sh
hooks/         Claude Code hooks：prompt router、commit 閘門、授權閘門、stop 閘門（在 hooks/hooks.json 註冊）
herdr-board/   網頁看板（server.py、web/index.html）和終端機 pane（tui.py）。兩者都只讀 `opsx collect` 的輸出。
schemas/opsx/  `opsx init` 裝進目標 repo 的 openspec schema
templates/     `opsx init` 合併進去的 Claude Code 設定範本
references/    共用規則：授權等級、優先順序、拆卡
tests/         Shell 和 Python 測試（bash tests/run.sh）
```

## 文件

下面連結的文件都是繁體中文。

| 文件 | 內容 |
|------|------|
| [docs/setup.md](docs/setup.md) | 安裝、使用者層級設定、沙盒和授權檔、herdr socket、新電腦設定，以及看板和收件匣的子指令 |
| [references/work-split.md](references/work-split.md) | 大卡怎麼拆成一個 session、一個主改動和幾個子改動 |
| [references/priority.md](references/priority.md) | 卡的優先順序 P0、P1、P2 怎麼定 |
| [references/grants.md](references/grants.md) | 三級授權：agent 直接做什麼、什麼要授權、什麼只有人能做 |
| [UPSTREAM.md](UPSTREAM.md) | 從其他專案搬來或改寫的檔案，附來源和版本 |

## 狀態

- **可用。** 每一站、網頁看板和 herdr 右側 pane、授權閘門，以及背景派工與協調。
- **部分可用。** Linux 沒有內建排程。Windows 沒測過。
- **規劃中。** 1.0：任何一台電腦裝好之後，都能把一張卡從收件匣跑到 PR。2.0：卡的 worktree 在 Orca IDE 裡打開，執行 agent 的工作從 herdr 換成 Orca。
- **語言。** skill 的 prompt、產出的文件、看板介面和大部分文件都是繁體中文。

## 參與開發

- 用 `bash tests/run.sh [pattern]` 跑測試。`pattern` 依測試檔名篩選。不給就全部跑。
- 這個 repo 自己的改動也走 opsx 流程：開卡，然後 explore、grill、propose、apply、review、pr。
- [UPSTREAM.md](UPSTREAM.md) 列出從別處搬來或改寫的檔案，包括來自 pstack 的 skill 和來自 openspec 的範本。升級上游版本時，逐檔跟它比對 diff。

## 授權

[MIT](LICENSE)
