# Logic map examples

Three complete maps. The first two are real opsx code at `main` 6312881, produced without a `design:` line, so every Review Findings row reads 待決定（沒有 design.md）. The third is a product feature, to show the format outside opsx, with its ⚠ marks sorted against a spec and then a design.md; it ends with the final report of step 10.

---

## Example 1: a Bash hook (PR #100, commit gate)

# PR Review｜commit 閘門改用 commit 實際作用的 repo 對卡（fix/commit-gate-cwd/mikaela-lin）

範圍：`58f3045...7b30eef` · 讀的檔：1 個 · 功能：1 個

## PR Overview

這支 PR 影響在 opsx 裡做卡、要 commit 的使用者或 agent。以前 commit 閘門拿 session 所在的 repo 找卡，現在改從指令裡切換的目錄算出 commit 寫進的 repo。例：session 開在主目錄，指令先切到卡的 worktree 再 commit，閘門就用那個 worktree 的分支找卡，看卡上有沒有勾掉的 task。目錄寫成變數或家目錄符號這類讀不出的寫法時，閘門算不出目標，改看 session 所在的 repo：那個 repo 有用 opsx 就擋下，請對方改寫成實際路徑；沒用 opsx 就放行。

| ID | 功能 | 主要變更 |
|---|---|---|
| F01 | commit 閘門對卡 | 從指令裡的 cd 與 -C 算出 commit 寫進的 repo，用它的分支找卡；目錄讀不出時擋下 |

### Review Findings

| ID | 功能 | 問題 | 影響 | 決定 |
|---|---|---|---|---|
| R01 | F01 D2 | 指令裡連續兩個 cd 時，閘門只認最後一個來算目標目錄。 | agent 先切到相對路徑 a、再切到 a 底下的 b 才 commit，閘門把目標算成目前目錄下的 b，用錯 repo 的分支找卡。 | 待決定（沒有 design.md） |
| R02 | F01 D2 | 一個指令裡有兩個 -C 時，閘門只取第一個。 | agent 用兩個相對路徑的 -C 指定 a 底下的 b 來 commit，git 在 b 做 commit，閘門卻用 a 的分支找卡。 | 待決定（沒有 design.md） |
| R03 | F01 無節點 | 目標目錄不存在時，閘門不報錯，改看 session 所在的 repo。 | agent 切到一個還沒建立的目錄再 commit，閘門用 session 所在 repo 的卡判斷，agent 看不到任何提示。 | 待決定（沒有 design.md） |

### Business Model

```mermaid
flowchart LR
  A["agent 或使用者"] -->|下 commit 指令| G["commit 閘門"]
  G -->|算出| R["目標 repo"]
  R -->|目前的分支| K["卡"]
  K -->|tasks.md 有勾| P["放行"]
  K -->|找不到卡或沒勾| B["擋下，說明怎麼改"]
```

| 業務維度 | 模型 |
|---|---|
| 誰 | 在 opsx 裡做卡、要 commit 的使用者或 agent |
| 目標 repo | 指令裡 commit 前面最後一個切換目錄，再接上 git 指定的目錄；兩者都沒有就是 session 所在的 repo |
| 有用 opsx 的 repo | repo 裡有 openspec/workplan.yaml；沒有的 repo 一律放行 |
| 結果 | 放行；擋下並說明怎麼改；帶不需要卡的標記時放行並記一筆 |

# F01｜commit 閘門用 commit 實際作用的 repo 來對卡

## L3 Logic Review

### 流程圖

```
Bash 指令 → D1 是 git commit? ─否→ 放行
                 └是→ D2 目錄讀得出? ─是→ 目標 = cwd + cd + -C ─┐
                          └否→ 記 bad_dirs ───────────────────┤
                                                                ▼
D3 有 workplan.yaml?（既有） ─否→ 放行，提示未啟用
     └是→ D4 有 bad_dirs? ─是→ 擋：改用字面路徑
              └否→ D5 有 [no-change]?（既有） ─是→ 放行，記 bypass.log
                       └否→ D6 branch 對得到卡?（既有） ─否→ 擋：先開卡
                                └是→ D7 tasks.md 有勾?（既有） ─否→ 擋：先做完一個 task
                                         └是→ 放行
```

<details>
<summary>流程圖（mermaid，同一組 D 編號）</summary>

```mermaid
flowchart LR
  IN["Bash 指令"] --> D1{"D1 是 git commit?"}
  D1 -->|否| PASS1["放行"]
  D1 -->|是| D2{"D2 目錄讀得出?"}
  D2 -->|是| T["目標 = cwd + cd + -C"]
  D2 -->|否| BAD["記 bad_dirs"]
  T --> D3{"D3 有 workplan.yaml?（既有）"}
  BAD --> D3
  D3 -->|否| PASS2["放行，提示未啟用"]
  D3 -->|是| D4{"D4 有 bad_dirs?"}
  D4 -->|是| BLOCK1["擋：改用字面路徑"]
  D4 -->|否| D5{"D5 有 [no-change]?（既有）"}
  D5 -->|是| PASS3["放行，記 bypass.log"]
  D5 -->|否| D6{"D6 branch 對得到卡?（既有）"}
  D6 -->|否| BLOCK2["擋：先開卡"]
  D6 -->|是| D7{"D7 tasks.md 有勾?（既有）"}
  D7 -->|否| BLOCK3["擋：先做完一個 task"]
  D7 -->|是| PASS4["放行"]
```

</details>

### 條件表

HP：U 只會有一列成立；A 可能多列成立，結果相同；F 由上往下，第一列成立就照那列。「其他」是沒有任何一列成立時的結果。

目標 repo：commit 前面最後一個 `cd` 的目錄，再接上 `git -C` 的目錄；兩者都沒有就是 session 所在的 repo

| Node | HP | Rule | Input | Expression | Output | 位置 |
|---|---|---|---|---|---|---|
| D1 是 git commit? | U | 1.1 | 指令骨架 | `matches(骨架, "(^|\s|&&|\|\||;)git\s+(-C\s+\S+\s+)?commit(\s|$)")` | 往 D2 | hooks/openspec-commit-gate.sh:9 |
| | | 其他 | | 其他 | 放行 | |
| D2 目錄讀得出? | U | 2.1 | cd 目錄、-C 目錄 | `every d in [cd目錄, C目錄] satisfies not(d in ["\"\"", "''"]) and not(matches(d, "[\"'$`~\\*?\[{]"))` | 目標 = cwd + cd + -C | hooks/openspec-commit-gate.sh:23 |
| | | 其他 | | 其他 | 記 bad_dirs | |
| D3 有 workplan.yaml?（既有） | U | 3.1 | 目標 repo | 原本就有，`exists(目標repo + "/openspec/workplan.yaml")` | 是：往 D4；否：放行並提示未啟用 | hooks/openspec-commit-gate.sh:38 |
| D4 有 bad_dirs? | U | 4.1 | 讀不出的目錄 | `bad_dirs != ""` | 擋：改用字面路徑 | hooks/openspec-commit-gate.sh:42 |
| | | 其他 | | 其他 | 往 D5 | |
| D5 有 [no-change]?（既有） | U | 5.1 | 指令全文 | 原本就有，`contains(指令全文, "[no-change]")` | 是：放行並記 bypass.log；否：往 D6 | hooks/openspec-commit-gate.sh:46 |
| D6 branch 對得到卡?（既有） | U | 6.1 | 目標 repo 的分支 | 原本就有，`card_dir` | 是：往 D7；否：擋：先開卡 | hooks/openspec-commit-gate.sh:53 |
| D7 tasks.md 有勾?（既有） | U | 7.1 | 卡的 tasks.md | 原本就有，`tasks_done` | 是：放行；否：擋：先做完一個 task | hooks/openspec-commit-gate.sh:56 |

D2 只取 `git commit` 前面最後一個 `cd`：`cd a && cd b && git commit` 只認 `b`。目錄讀不出、但目標 repo 沒有 workplan.yaml 時，D3 先放行，走不到 D4。

---

## Example 2: a Python decision chain (coordinator answers gates)

# PR Review｜協調者決定代答、轉人或停 pane（feat/opsx-coordinate/mikaela-lin）

範圍：`<base>...6312881`（節錄 `handle_gate`）· 讀的檔：1 個 · 功能：1 個

## PR Overview

這支 PR 影響在 opsx 裡做卡的 agent，以及要回答 gate 的使用者。agent 停下來開 gate 時，協調者照固定順序的規則，決定自己代答、轉給使用者，還是讓這張卡停著等別張卡。例：agent 開等待授權的 gate 問要不要開 PR，協調者只看動作和問題，裡面沒有「合併」或 merge，就直接回允許，agent 繼續做。其他 gate 若沒有在等別張卡，只要全文出現「合併」，就算只是要把主線合進分支解衝突，協調者也不答，改發桌面通知給使用者。

| ID | 功能 | 主要變更 |
|---|---|---|
| F01 | 協調者處理 gate | 依序比對九條規則，第一條成立就照它代答、不答並通知，或停 pane |

### Review Findings

| ID | 功能 | 問題 | 影響 | 決定 |
|---|---|---|---|---|
| R01 | F01 D6 | gate 全文出現「合併」就不答，不管是哪一種合併。 | agent 問要不要把主線合進分支來解衝突，協調者不答，卡停到使用者回答；2026-11-11 有三個 gate 因此停住。 | 待決定（沒有 design.md） |
| R02 | F01 D6 | 含 merge 的授權題在合併類那條就被攔下，到不了授權那條。 | agent 問「push 前要先 merge main 嗎」，協調者不答，這題永遠拿不到「允許」。 | 待決定（沒有 design.md） |
| R03 | F01 D9 | 建議裡只要有「你」字，就當成要人動手。 | gate 的建議寫「照你上一輪的做法」，協調者不代答，卡停到使用者回答。 | 待決定（沒有 design.md） |
| R04 | F01 無節點 | 協調者不答時只發桌面通知，沒有告訴協調者 session。 | 使用者不在電腦前、沒看到通知時，沒有人知道這張卡在等。 | 待決定（沒有 design.md） |

### Business Model

```mermaid
flowchart LR
  A["agent"] -->|開| G["gate"]
  G --> C["協調者"]
  C -->|代答| A
  C -->|不答| N["桌面通知"]
  N --> U["使用者"]
  U -->|在看板回答| G
  C -->|停 pane| W["等別張卡"]
```

| 業務維度 | 模型 |
|---|---|
| 誰 | agent 開 gate；協調者決定怎麼處理；使用者在看板回答 |
| gate 種類 | 等待授權（有動作欄位）、要人跑指令、type 不明、拆法確認、等別張卡、其他題 |
| 處理 | 代答（照 gate 的建議，或固定回「允許」）；不答並發桌面通知；停 pane 等別張卡 |
| 合併類 | gate 的文字含「合併」或 merge，不分大小寫 |

# F01｜協調者決定代答、轉人，還是停 pane

## L3 Logic Review

### 流程圖

```
open gate → D1 要人跑指令? ─是→ 不答，通知
               └否→ D2 等待授權? ─是→ D3 合併授權? ─是→ 不答，通知
                        │                 └否→ 回「允許」
                        └否→ D4 type 不明或拆法確認? ─是→ 不答，通知
                                 └否→ D5 等別張卡? ─是→ 停 pane
                                          └否→ D6 合併類? ─是→ 不答，通知
                                                   └否→ 接 D7（下一段）
```

```
D7 題型? ─驗證→ 回「等使用者驗」
   ├授權→ 回「允許」
   └其他→ D8 有建議? ─否→ 不答，通知
              └是→ D9 建議要人動手? ─是→ 不答，通知
                       └否→ 代答建議
```

<details>
<summary>流程圖（mermaid，同一組 D 編號）</summary>

```mermaid
flowchart LR
  G["open gate"] --> D1{"D1 要人跑指令?"}
  D1 -->|是| N1["不答，通知"]
  D1 -->|否| D2{"D2 等待授權?"}
  D2 -->|是| D3{"D3 合併授權?"}
  D3 -->|是| N2["不答，通知"]
  D3 -->|否| A1["回 允許"]
  D2 -->|否| D4{"D4 type 不明或拆法確認?"}
  D4 -->|是| N3["不答，通知"]
  D4 -->|否| D5{"D5 等別張卡?"}
  D5 -->|是| STOP["停 pane"]
  D5 -->|否| D6{"D6 合併類?"}
  D6 -->|是| N4["不答，通知"]
  D6 -->|否| D7{"D7 題型?"}
  D7 -->|驗證| A2["回 等使用者驗"]
  D7 -->|授權| A3["回 允許"]
  D7 -->|其他| D8{"D8 有建議?"}
  D8 -->|否| N5["不答，通知"]
  D8 -->|是| D9{"D9 建議要人動手?"}
  D9 -->|是| N6["不答，通知"]
  D9 -->|否| A4["代答建議"]
```

</details>

### 條件表

HP：U 只會有一列成立；A 可能多列成立，結果相同；F 由上往下，第一列成立就照那列。「其他」是沒有任何一列成立時的結果。

代答：協調者替使用者回答 gate，答案是 gate 上寫的建議，或固定的「允許」

| Node | HP | Rule | Input | Expression | Output | 位置 |
|---|---|---|---|---|---|---|
| D1 要人跑指令? | U | 1.1 | gate 的 needs | `gate.needs = "run"` | 不答，通知 | bin/lib/coordinate.py:356 |
| | | 其他 | | 其他 | 往 D2 | |
| D2 等待授權? | U | 2.1 | gate 的 type | `gate.type = "等待授權"` | 往 D3 | bin/lib/coordinate.py:360 |
| | | 其他 | | 其他 | 往 D4 | |
| D3 合併授權? | U | 3.1 | gate 的動作與問題 | `some k in MERGE_WORDS satisfies contains(lower case(gate.action + " " + gate.question), k)` | 不答，通知 | bin/lib/coordinate.py:362 |
| | | 其他 | | 其他 | 回「允許」 | |
| D4 type 不明或拆法確認? | U | 4.1 | gate 的 type 與 id | `gate.type = "type 不明" or gate.id = "split"` | 不答，通知 | bin/lib/coordinate.py:374, :378 |
| | | 其他 | | 其他 | 往 D5 | |
| D5 等別張卡? | U | 5.1 | gate 的 waits-on | `gate.waits_on != null` | 停 pane | bin/lib/coordinate.py:386 |
| | | 其他 | | 其他 | 往 D6 | |
| D6 合併類? | U | 6.1 | gate 全文 | `some k in MERGE_WORDS satisfies contains(lower case(gate 全文), k)`。比對全文，所以含「合併」的驗證題與授權題在這裡就被攔下，走不到 D7 | 不答，通知 | bin/lib/coordinate.py:394 |
| | | 其他 | | 其他 | 往 D7 | |
| D7 題型? | F | 7.1 | gate 的問題 | `some k in VERIFY_WORDS satisfies contains(gate.question, k)` | 回「等使用者驗」 | bin/lib/coordinate.py:398, :401 |
| | | 7.2 | gate 的問題 | `some k in GRANT_WORDS satisfies contains(gate.question, k)` | 回「允許」 | |
| | | 其他 | | 其他 | 往 D8 | |
| D8 有建議? | U | 8.1 | gate 的建議 | `gate.pick != null and gate.pick != ""` | 往 D9 | bin/lib/coordinate.py:404 |
| | | 其他 | | 其他 | 不答，通知 | |
| D9 建議要人動手? | U | 9.1 | gate 的建議與問題 | `(some k in HUMAN_WORDS satisfies contains(gate.pick, k)) or (some k in HUMAN_QUESTION satisfies contains(gate.question, k))` | 不答，通知 | bin/lib/coordinate.py:408 |
| | | 其他 | | 其他 | 代答建議 | |

詞表（bin/lib/coordinate.py:37–42）：`MERGE_WORDS = ["合併","merge"]`；`VERIFY_WORDS` 8 個（真機、實測、瀏覽器、resume…）；`GRANT_WORDS` 7 個（授權、開 PR、push、rebase…）；`HUMAN_WORDS` 10 個（你、使用者、沙盒外、跑指令…）。

---

## Example 3: a product feature (remember user preferences)

The prompt's `design:` line points to a design.md with five decisions:

- D1 敏感類（health、religion、politics）要使用者明確同意才存。理由：使用者在 grill 選 A。
- D2 信心門檻 0.7。理由：抽取模型的分數到 0.7 以上誤判少。
- D3 只有訊息明講「只限今天」才設當天到期。理由：使用者在 explore 說「今天開始」是長期偏好。
- D4 超過預算時先移除沒明講、最久沒更新的偏好。理由：使用者在 grill 選 B。
- D5 一次回答最多帶進 500 個 token 的偏好。理由：協調者代決，照建議。

Its `spec:` line points to the product spec export `spec-F3.r12.20261201-1717.md`, which has three entries that speak to this code:

- AC3-4 健康、宗教、政治類的偏好，使用者明確同意才存。
- AC3-9 超過預算時，先移除相關度最低的偏好。
- AC3-11 只有一個偏好就超過預算時，截短它、至少帶進一個。

The map sorts each ⚠ mark against the spec first. F01 D2 does what AC3-4 says, so it goes on the 照規格 line. F02 D1 removes by the order design D4 sets, not the one AC3-9 sets; D4's 理由 names the user, so it is 照 design D4 and the 改規格 line names AC3-9. F02 D1 also empties the list instead of shortening the one preference, the opposite of AC3-11, and no design D the user decided says otherwise, so R03 is 要改：違反規格. R01 and R02 are not in the spec and are sorted against design.md.

D2 的理由沒有使用者，也沒引 grill 或 explore，所以照它做的標「agent 自定」。D5 的理由寫協調者代決，所以照它做的寫在條件表下的協調者代決行，不進 Review Findings。memory/schema.sql:9 把 `explicit_consent` 定成 `BOOLEAN NOT NULL`，所以同意欄位是空值的分支是程式整理，不寫進檔案。

# PR Review｜記住使用者偏好（feat/remember-preferences/mikaela-lin）

範圍：`a1b2c3d...e4f5a6b` · 讀的檔：3 個 · 功能：2 個

## PR Overview

這支 PR 影響跟助理對話的使用者。助理會從對話裡挑出使用者的偏好記下來，之後回答時把相關的偏好帶進去。健康、宗教、政治類的偏好，要使用者明確同意才存。例：使用者說「我今天開始早上都喝黑咖啡」，之前沒記過這項偏好、信心分數也到門檻，助理就存下來；但句子裡有「今天」，到期時間就設成當天晚上 11 點 59 分，隔天的回答不會再帶到它。

| ID | 功能 | 主要變更 |
|---|---|---|
| F01 | 決定要不要記住一個偏好 | 看信心分數、敏感類要明確同意、已有同一項時決定新增、覆蓋、更新時間或先問使用者；訊息有「今天」就當天到期 |
| F02 | 把偏好帶進回答 | 去掉過期的偏好、依相關度排序，總長度超過預算就從沒明講、最久沒更新的開始拿掉 |

### Review Findings

| ID | 功能 | 問題 | 影響 | 決定 |
|---|---|---|---|---|
| R01 | F01 D4 | 訊息有「以後都」就直接覆蓋舊偏好，否定句也一樣。 | 使用者存過「早餐喝黑咖啡」，現在說「以後都不要喝黑咖啡了」，系統沒問就把舊偏好換掉。 | 待決定 |
| R02 | F01 D5 | 訊息有「今天」就把到期設成當天晚上。 | 使用者說「我今天開始吃素」，隔天助理就不再用這項偏好。 | 要改：違反 design D3 |
| R03 | F02 D1 | 一直移除到總長度不超過預算，清單移光也不提示。 | 使用者只有一個超過 500 個 token 的偏好時，回答一個偏好都沒用上，也沒有紀錄。 | 要改：違反規格 spec-F3.r12 AC3-11 |

### Business Model

```mermaid
flowchart LR
  U["使用者"] -->|送出訊息| A["助理"]
  A -->|挑出| C["候選偏好"]
  C -->|夠可信、可存| P["記住的偏好"]
  P -->|沒過期、排序後在預算內| R["回答"]
  R --> U
```

| 業務維度 | 模型 |
|---|---|
| 偏好 | 一個鍵與一個值，帶信心分數、是否明講、更新時間、到期時間 |
| 敏感類 | 健康、宗教、政治；要使用者明確同意才存 |
| 存法 | 新增、覆蓋、只更新時間，或先問使用者 |
| 預算 | 一次回答最多帶進 500 個 token 的偏好；超過時先拿掉沒明講、最久沒更新的 |

# F01｜決定要不要記住一個偏好

## L3 Logic Review

### 流程圖

```
候選偏好 c → D1 可信? ─否→ 丟掉
                └是→ D2 敏感類? ─是→ D3 明確同意? ─否→ 不存
                         │                 └是→ (到D4)
                         └否→ D4 怎麼存? ─問用戶→ 問用戶確認
                                  └新增、覆蓋或更新時間→ D5 只限今天? ─是→ 到期 = 今天 23:59
                                                             └否→ 不設到期
```

<details>
<summary>流程圖（mermaid，同一組 D 編號）</summary>

```mermaid
flowchart LR
  C["候選偏好 c"] --> D1{"D1 可信?"}
  D1 -->|否| DROP["丟掉"]
  D1 -->|是| D2{"D2 敏感類?"}
  D2 -->|是| D3{"D3 明確同意?"}
  D3 -->|否| NOSAVE["不存"]
  D3 -->|是| D4{"D4 怎麼存?"}
  D2 -->|否| D4
  D4 -->|問用戶| ASK["問用戶確認"]
  D4 -->|新增、覆蓋或更新時間| D5{"D5 只限今天?"}
  D5 -->|是| EXP["到期 = 今天 23:59"]
  D5 -->|否| NOEXP["不設到期"]
```

</details>

### 條件表

HP：U 只會有一列成立；A 可能多列成立，結果相同；F 由上往下，第一列成立就照那列。「其他」是沒有任何一列成立時的結果。

候選偏好：助理從一則訊息抽出、還沒決定要不要存的偏好，帶一個信心分數

| Node | HP | Rule | Input | Expression | Output | 位置 |
|---|---|---|---|---|---|---|
| D1 可信? | U | 1.1 | 信心分數 | `c.confidence >= 0.7` | 往 D2 | memory/policy.py:14 |
| | | 其他 | | 其他 | 丟掉 | |
| D2 敏感類? | U | 2.1 | 類別 | `c.category in ["health","religion","politics"]` | 往 D3 | memory/policy.py:18 |
| | | 其他 | | 其他 | 往 D4 | |
| D3 明確同意? | U | 3.1 | 同意欄位 | `c.explicit_consent = true` | 往 D4 | memory/policy.py:19 |
| | | 其他 | | 其他 | 不存 | |
| D4 怎麼存? | F | 4.1 | 已存的偏好 | `existing[c.key] = null` | 新增 | memory/policy.py:23 |
| | | 4.2 | 已存的偏好 | `existing[c.key].value = c.value` | 更新時間 | |
| | | 4.3 | 訊息 | `contains(msg, "以後都")` | 覆蓋 | |
| | | 其他 | | 其他 | 問用戶確認 | |
| D5 只限今天? | U | 5.1 | 訊息 | `contains(msg, "今天")` | 到期 = 今天 23:59 | memory/store.py:41 |
| | | 其他 | | 其他 | 不設到期 | |

照規格：D2 照 spec-F3.r12 AC3-4

照 design D：D1 照 design D2（agent 自定）

# F02｜把偏好帶進回答

## L3 Logic Review

### 流程圖

```
偏好清單 → 去掉過期 → 依相關度排序 → D1 超過預算? ─是→ 移除優先度最低 →(回D1)
                                           └否→ 接到 system prompt
```

<details>
<summary>流程圖（mermaid，同一組 D 編號）</summary>

```mermaid
flowchart LR
  L["偏好清單"] --> X["去掉過期"] --> S["依相關度排序"] --> D1{"D1 超過預算?"}
  D1 -->|是| RM["移除優先度最低"]
  RM --> D1
  D1 -->|否| INJ["接到 system prompt"]
```

</details>

### 條件表

HP：U 只會有一列成立；A 可能多列成立，結果相同；F 由上往下，第一列成立就照那列。「其他」是沒有任何一列成立時的結果。

| Node | HP | Rule | Input | Expression | Output | 位置 |
|---|---|---|---|---|---|---|
| D1 超過預算? | U | 1.1 | 清單裡偏好的 token 數 | `sum(ctx[item].tokens) > 500` | 移除優先度最低，回到 D1 | memory/context.py:27 |
| | | 其他 | | 其他 | 全部接到 system prompt | |

優先度最低的是 `sort(ctx, function(a,b) a.explicit < b.explicit or (a.explicit = b.explicit and a.updated_at < b.updated_at))` 的第一個。

改規格：spec-F3.r12 AC3-9（D1 照 design D4）

照 design D：D1 的移除順序照 design D4

協調者代決：design D5

The final report that ends the reply for this map (step 10):

```
R01 · F01 D4 · memory/policy.py:23 · 沒經過決定 · A（建議）有否定詞時改問使用者；B 維持現狀
R02 · F01 D5 · memory/store.py:41 · bug：違反 design D3
R03 · F02 D1 · memory/context.py:27 · bug：違反規格 spec-F3.r12 AC3-11
程式整理 · F01 D3 · memory/policy.py:20 · 同意欄位是空值時改問使用者的分支走不到：memory/schema.sql:9 把欄位定成不可為空
```
