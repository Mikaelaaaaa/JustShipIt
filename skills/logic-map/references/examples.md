# Logic map examples

Three complete maps. The first two are real opsx code at `main` 6312881, produced without a `design:` line, so their ⚠ marks are not sorted. The third is a product feature, to show the format outside opsx, with its ⚠ marks sorted against a design.md.

---

## Example 1: a Bash hook (PR #100, commit gate)

# 邏輯表：fix/commit-gate-cwd/mikaela-lin

範圍：`58f3045...7b30eef` · 讀的檔：1 個 · 功能：1 個

## 這支 PR 在做什麼（業務說明）
這支 PR 影響在 opsx 裡做卡、要 commit 的使用者或 agent。以前 commit 閘門拿 session 所在的 repo 找卡，現在改從指令裡切換的目錄算出 commit 寫進的 repo。例：session 開在主目錄，指令先切到卡的 worktree 再 commit，閘門就用那個 worktree 的分支找卡，看卡上有沒有勾掉的 task。目錄寫成變數或家目錄符號這類讀不出的寫法時，閘門算不出目標，改看 session 所在的 repo：那個 repo 有用 opsx 就擋下，請對方改寫成實際路徑；沒用 opsx 就放行。

## 名詞
- **目標 repo**：這次 commit 真正落在的 repo。由指令裡 commit 前面最後一個 cd，再加上 git 的 -C 目錄算出；兩者都沒有就是 session 所在的 repo。
- **讀不出的目錄**：cd 或 -C 後面的目錄含引號、變數、家目錄符號或萬用字元，閘門沒辦法在執行前知道它是哪個目錄。
- **有用 opsx 的 repo**：repo 裡有 openspec/workplan.yaml 這個檔案。

## 功能 1：commit 閘門用 commit 實際作用的 repo 來對卡

### 業務上在做什麼
agent 在卡的 worktree 下 commit 指令。閘門先從指令算出目標 repo；那個 repo 沒用 opsx，或 commit 訊息帶了不需要卡的標記，就放行，否則用它的分支找卡，找不到卡或卡上沒有勾掉的 task 就擋。agent 看到被擋的原因與該怎麼改；目錄讀不出時，閘門改看 session 所在的 repo，有用 opsx 才擋，並請對方改用實際路徑。

### 做了什麼
1. 從 Bash 指令取出骨架，不是 `git commit` 就放行（`hooks/openspec-commit-gate.sh`）。
2. 從骨架找 `git -C <目錄>` 與它前面最後一個 `cd <目錄>`。
3. 目錄含引號、變數、`~` 或萬用字元時記成「讀不出」。
4. 讀得出時，以 session 目錄為起點接上 `cd` 再接 `-C`，得到 commit 的目標目錄。
5. 目標 repo 沒有 `openspec/workplan.yaml` 就放行；有的話，讀不出的目錄直接擋。
6. commit 訊息有 `[no-change]` 就放行並記 `bypass.log`。
7. 用目標 repo 的 branch 找卡；找不到卡或 tasks.md 沒勾就擋。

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
命中欄：U 只有是或否兩種；A 規則可能重疊但結果相同；F 照列的順序，第一條符合的算數。

| 節點 | 命中 | 規則 | 條件 | 結果 | 位置 |
|---|---|---|---|---|---|
| D1 是 git commit? | U | D1 | `matches(骨架, "(^|\s|&&|\|\||;)git\s+(-C\s+\S+\s+)?commit(\s|$)")` | 是 → 看目錄 | hooks/openspec-commit-gate.sh:9 |
|  |  | 其他 | 其餘 | 否 → 放行 |  |
| D2 目錄讀得出? | U | D2 | `every d in [cd目錄, C目錄] satisfies not(d in ["\"\"", "''"]) and not(matches(d, "[\"'$`~\\*?\[{]"))` | 是 → 目標 = cwd + cd + -C | hooks/openspec-commit-gate.sh:23 |
|  |  | 其他 | 其餘 | 否 → 記 bad_dirs |  |
| D3 有 workplan.yaml?（既有） | U | D3 | `exists(file 目標repo + "/openspec/workplan.yaml")` | 是 → 往 D4 | hooks/openspec-commit-gate.sh:38 |
|  |  | 其他 | 其餘 | 否 → 放行並提示 |  |
| D4 有 bad_dirs? | U | D4 | `bad_dirs != ""` | 是 → 擋 | hooks/openspec-commit-gate.sh:42 |
|  |  | 其他 | 其餘 | 否 → 往 D5 |  |
| D5 有 no-change?（既有） | U | D5 | `contains(指令全文, "[no-change]")` | 是 → 放行並記 log | hooks/openspec-commit-gate.sh:46 |
|  |  | 其他 | 其餘 | 否 → 往 D6 |  |
| D6 branch 對得到卡?（既有） | U | D6 | `card_dir(branch(目標repo)) != null` | 是 → 往 D7 | hooks/openspec-commit-gate.sh:53 |
|  |  | 其他 | 其餘 | 否 → 擋 |  |
| D7 tasks.md 有勾?（既有） | U | D7 | `tasks_done(卡) > 0` | 是 → 放行 | hooks/openspec-commit-gate.sh:56 |
|  |  | 其他 | 其餘 | 否 → 擋 |  |

D2 只取「`git commit` 前面最後一個 `cd`」：`cd a && cd b && git commit` 只認 `b`，相對路徑時會接錯。D3 排在 D4 前面，所以沒有 workplan 的 repo，目錄讀不出也放行。

### ⚠ 要看的地方
沒有 design.md，未分類
- D2。**連續兩個 cd 的指令，閘門可能對錯卡**
  - 情境：agent 下 `cd a && cd b && git commit`，a 與 b 是相對路徑，b 在 a 底下。
  - 現在：閘門只認最後一個 cd，把目標 repo 算成目前目錄下的 b，實際 commit 寫進的是 a 底下的 b，所以用錯 repo 的分支找卡。
  - 規格：沒寫。
  - 選項：A（建議）把前面的 cd 也接進路徑；B 維持現狀，在文件註明只認最後一個。
  - 位置：hooks/openspec-commit-gate.sh:23
- D2。**一個指令裡有兩個 -C，第二個被略過**
  - 情境：agent 下 `git -C a -C b commit`，a 與 b 是相對路徑。
  - 現在：閘門只取第一個 -C，也就是 a，b 被略過；git 會把兩個 -C 接起來，實際在 a 底下的 b 做 commit，閘門就對錯 repo。
  - 規格：沒寫。
  - 選項：A（建議）取最後一個 -C；B 維持現狀。
  - 位置：hooks/openspec-commit-gate.sh:23
- 無節點。**目標目錄不存在時，閘門悄悄改看 session 所在的 repo**
  - 情境：agent 下的 commit 指令切到一個還沒建立的目錄。
  - 現在：目錄不存在時閘門不報錯，直接用 session 所在的 repo 判斷，agent 看不到提示。
  - 規格：沒寫。
  - 選項：A（建議）目錄不存在就擋，說明是哪個目錄；B 維持現狀。
  - 位置：hooks/openspec-commit-gate.sh:32

---

## Example 2: a Python decision chain (coordinator answers gates)

# 邏輯表：feat/opsx-coordinate/mikaela-lin

範圍：`<base>...6312881`（節錄 `handle_gate`）· 讀的檔：1 個 · 功能：1 個

## 這支 PR 在做什麼（業務說明）
這支 PR 影響在 opsx 裡做卡的 agent，以及要回答 gate 的使用者。agent 停下來開 gate 時，協調者照固定順序的規則，決定自己代答、轉給使用者，還是讓這張卡停著等別張卡。例：agent 開等待授權的 gate 問要不要開 PR，協調者只看動作和問題，裡面沒有「合併」或 merge，就直接回允許，agent 繼續做。其他 gate 若沒有在等別張卡，只要全文出現「合併」，就算只是要把主線合進分支解衝突，協調者也不答，改發桌面通知給使用者。

## 名詞
- **代答**：協調者替使用者回答 gate，答案是 gate 上寫的建議，或固定的「允許」。
- **不答**：協調者不回答，只發桌面通知，等使用者到看板回答。
- **合併類**：gate 的文字含「合併」或 merge，不分大小寫。
- **等待授權 gate**：agent 要執行一個需要授權的動作，gate 上有動作欄位。

## 功能 1：協調者決定代答、轉人，還是停 pane

### 業務上在做什麼
agent 開了 gate 等回覆。協調者由上往下比對規則，第一條成立就照它做，後面不看；等待授權的 gate 只看動作和問題有沒有「合併」或 merge，其他 gate 看全文。agent 收到代答就繼續，或被停住等別張卡；協調者不答時，使用者收到桌面通知，要去看板回答。

### 做了什麼
1. 讀這張卡第一個 open gate（`bin/lib/coordinate.py` `handle_gate`）。
2. 依序比對九條規則，第一條成立就結束，後面不看。
3. 不代答的情況記 `??` log 並發桌面通知（`notify_gate`）。
4. 都不成立時，照 gate 的建議代答（`answer`）。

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
命中欄：U 只有是或否兩種；A 規則可能重疊但結果相同；F 照列的順序，第一條符合的算數。

| 節點 | 命中 | 規則 | 條件 | 結果 | 位置 |
|---|---|---|---|---|---|
| D1 要人跑指令? | U | D1 | `gate.needs = "run"` | 是 → 不答，通知 | bin/lib/coordinate.py:356 |
|  |  | 其他 | 其餘 | 否 → 往 D2 |  |
| D2 等待授權? | U | D2 | `gate.type = "等待授權"` | 是 → D3 | bin/lib/coordinate.py:360 |
|  |  | 其他 | 其餘 | 否 → 往 D4 |  |
| D3 合併授權? | U | D3 | `some k in MERGE_WORDS satisfies contains(lower case(gate.action + " " + gate.question), k)` | 是 → 不答，通知 | bin/lib/coordinate.py:362 |
|  |  | 其他 | 其餘 | 否 → 回「允許」 |  |
| D4 type 不明 / 拆法確認? | U | D4 | `gate.type = "type 不明" or gate.id = "split"` | 是 → 不答，通知 | bin/lib/coordinate.py:374, :378 |
|  |  | 其他 | 其餘 | 否 → 往 D5 |  |
| D5 等別張卡? | U | D5 | `gate.waits_on != null` | 是 → 停 pane | bin/lib/coordinate.py:386 |
|  |  | 其他 | 其餘 | 否 → 往 D6 |  |
| D6 合併類? | U | D6 | `some k in MERGE_WORDS satisfies contains(lower case(gate 全文), k)`。比對的是全文，所以排在 D7 前面時，含「合併」的驗證題與授權題都在這裡被攔下 | 是 → 不答，通知 | bin/lib/coordinate.py:394 |
|  |  | 其他 | 其餘 | 否 → 往 D7 |  |
| D7 題型 | F | D7.1 | `some k in VERIFY_WORDS satisfies contains(gate.question, k)` | 驗證 → 固定答 | bin/lib/coordinate.py:398, :401 |
|  |  | D7.2 | `some k in GRANT_WORDS satisfies contains(gate.question, k)` | 授權 → 回「允許」 |  |
|  |  | 其他 | 其餘 | 其他 → 往 D8 |  |
| D8 有建議? | U | D8 | `gate.pick != null and gate.pick != ""` | 是 → 往 D9 | bin/lib/coordinate.py:404 |
|  |  | 其他 | 其餘 | 否 → 不答，通知 |  |
| D9 建議要人動手? | U | D9 | `(some k in HUMAN_WORDS satisfies contains(gate.pick, k)) or (some k in HUMAN_QUESTION satisfies contains(gate.question, k))` | 是 → 不答 | bin/lib/coordinate.py:408 |
|  |  | 其他 | 其餘 | 否 → 代答 |  |

詞表（bin/lib/coordinate.py:37–42）：`MERGE_WORDS = ["合併","merge"]`；`VERIFY_WORDS` 8 個（真機、實測、瀏覽器、resume…）；`GRANT_WORDS` 7 個（授權、開 PR、push、rebase…）；`HUMAN_WORDS` 10 個（你、使用者、沙盒外、跑指令…）。

### ⚠ 要看的地方
沒有 design.md，未分類
- D6。**要把主線合進分支解衝突的 gate，協調者不答，卡就停住**
  - 情境：agent 開 gate 問「要不要把 origin/main 合併進分支來解衝突」。
  - 現在：協調者看到全文有「合併」，當成合併類，不答只發通知，卡停到使用者回答。2026-11-11 有三個 gate 因此停住。
  - 規格：沒寫。
  - 選項：A（建議）合併類只看動作欄位，不看整段全文；B 維持現狀，要使用者回答每一個。
  - 位置：bin/lib/coordinate.py:394
- D6。**含 merge 的授權題，到不了授權那條規則**
  - 情境：agent 開授權題，問題寫「push 前要先 merge main 嗎」。
  - 現在：D6 排在 D7 前面，這題在 D6 被當成合併類，不答；D7 的授權分支永遠碰不到它。
  - 規格：沒寫。
  - 選項：A（建議）D6 排在 D7 之後，並限定只看動作欄位；B 維持現狀。
  - 位置：bin/lib/coordinate.py:394
- D9。**建議裡只要有「你」字，就當成要人動手**
  - 情境：gate 的建議寫「照你上一輪的做法」。
  - 現在：詞表有單字「你」，協調者當成要人動手，不代答。
  - 規格：沒寫。
  - 選項：A（建議）詞表改成完整詞，例如「請你」；B 維持現狀。
  - 位置：bin/lib/coordinate.py:408
- 無節點。**協調者不答時，只發桌面通知，沒有送到協調者 session**
  - 情境：使用者不在電腦前，桌面通知沒被看到。
  - 現在：不答的所有分支都只發桌面通知，協調者 session 沒收到這件事。
  - 規格：沒寫。
  - 選項：A（建議）同時送一行到協調者 session；B 維持現狀。
  - 位置：bin/lib/coordinate.py（notify_gate，所有標「不答，通知」的分支）

---

## Example 3: a product feature (remember user preferences)

The prompt's `design:` line points to a design.md with four decisions:

- D1 敏感類（health、religion、politics）要使用者明確同意才存。理由：使用者在 grill 選 A。
- D2 信心門檻 0.7。理由：抽取模型的分數到 0.7 以上誤判少。
- D3 只有訊息明講「只限今天」才設當天到期。理由：使用者在 explore 說「今天開始」是長期偏好。
- D4 超過預算時先移除沒明講、最久沒更新的偏好。理由：使用者在 grill 選 B。

D2 的理由沒有使用者，也沒引 grill 或 explore，所以照它做的標「agent 自定」。memory/schema.sql:9 把 `explicit_consent` 定成 `BOOLEAN NOT NULL`。

# 邏輯表：feat/remember-preferences/mikaela-lin

範圍：`a1b2c3d...e4f5a6b` · 讀的檔：3 個 · 功能：2 個

## 這支 PR 在做什麼（業務說明）
這支 PR 影響跟助理對話的使用者。助理會從對話裡挑出使用者的偏好記下來，之後回答時把相關的偏好帶進去。健康、宗教、政治類的偏好，要使用者明確同意才存。例：使用者說「我今天開始早上都喝黑咖啡」，之前沒記過這項偏好、信心分數也到門檻，助理就存下來；但句子裡有「今天」，到期時間就設成當天晚上 11 點 59 分，隔天的回答不會再帶到它。

## 名詞
- **候選偏好**：助理從一則訊息裡抽出、還沒決定要不要存的偏好，帶一個信心分數。
- **敏感類**：健康、宗教、政治三類偏好。
- **明確同意**：使用者在對話裡明講同意記下這項敏感類偏好。
- **預算**：一次回答最多帶進去的偏好總長度，500 個 token。

## 功能 1：決定要不要記住一個偏好

### 業務上在做什麼
助理從使用者的訊息抽出可能的偏好。系統先看信心分數夠不夠，敏感類還要有明確同意；已經有同一項偏好時，值相同只更新時間，值不同而訊息裡有「以後都」就覆蓋，其他情況先問使用者。使用者看到的是之後的回答有沒有用上這個偏好，或是被問一句要不要更新；訊息裡有「今天」的偏好，當晚就不再用。

### 做了什麼
1. `extract_prefs(msg)` 從訊息抽出候選偏好（`memory/extract.py`）。
2. `should_store(c, existing)` 逐個判斷存不存（`memory/policy.py`）。
3. 存下的偏好若只限今天，到期設成今天 23:59（`memory/store.py`）。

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
命中欄：U 只有是或否兩種；A 規則可能重疊但結果相同；F 照列的順序，第一條符合的算數。

| 節點 | 命中 | 規則 | 條件 | 結果 | 位置 |
|---|---|---|---|---|---|
| D1 可信? | U | D1 | `c.confidence >= 0.7` | 是 → 往 D2 | memory/policy.py:14 |
|  |  | 其他 | 其餘 | 否 → 丟掉 |  |
| D2 敏感類? | U | D2 | `c.category in ["health","religion","politics"]` | 是 → D3 | memory/policy.py:18 |
|  |  | 其他 | 其餘 | 否 → 往 D4 |  |
| D3 明確同意? | U | D3 | `c.explicit_consent = true` | 是 → 往 D4 | memory/policy.py:19 |
|  |  | 其他 | 其餘 | 否 → 不存 |  |
| D4 怎麼存? | F | D4.1 | `existing[c.key] = null` | 新增 | memory/policy.py:23 |
|  |  | D4.2 | `existing[c.key].value = c.value` | 更新時間 |  |
|  |  | D4.3 | `contains(msg, "以後都")` | 覆蓋 |  |
|  |  | 其他 | 其餘 | 問用戶 |  |
| D5 只限今天? | U | D5 | `contains(msg, "今天")` | 是 → 到期今天 23:59 | memory/store.py:41 |
|  |  | 其他 | 其餘 | 否 → 不設到期 |  |

照 design D：D1 照 design D2（agent 自定）

### ⚠ 要看的地方
- 沒經過決定。D4。**使用者說「以後都不要」，系統卻把舊偏好覆蓋掉**
  - 情境：使用者之前存過「早餐喝黑咖啡」，現在說「以後都不要喝黑咖啡了」。
  - 現在：訊息有「以後都」，系統判定是明講永久，用新值覆蓋舊值，沒有先問使用者。
  - 規格：沒寫。design 只寫了「明講永久」，沒寫否定句怎麼處理。
  - 選項：A（建議）有否定詞時改問使用者；B 維持現狀。
  - 位置：memory/policy.py:23
- bug：違反 design D3。D5。**「我今天開始吃素」是長期偏好，卻會在今晚過期**
  - 情境：使用者說「我今天開始吃素」。
  - 現在：訊息有「今天」，到期就設成今天 23:59，隔天助理不再用這項偏好。
  - 規格：design D3 寫只有明講「只限今天」才設當天到期，且「今天開始」是長期偏好。
  - 位置：memory/store.py:41
- 程式整理。D3。**使用者看不到的一個分支：同意欄位是空值時改問使用者**
  - 情境：不會發生，資料庫的同意欄位不允許空值。
  - 現在：同意欄位是空值時改問使用者的那一段走不到。
  - 規格：memory/schema.sql:9 把欄位定成不可為空。
  - 位置：memory/policy.py:20

## 功能 2：把偏好注入上下文

### 業務上在做什麼
使用者送出訊息，助理準備回答。系統先去掉過期的偏好，依跟訊息的相關度排序；總長度超過預算（500 個 token）時，從沒有明講、最久沒更新的偏好開始拿掉。使用者看到的回答只用上留下來的偏好；超長的那個偏好如果優先度最高，會排到最後才被拿掉，回答就一個偏好都沒用上，也沒有提示。

### 做了什麼
1. `build_context(prefs, msg)` 去掉 `expires_at < now()` 的偏好（`memory/context.py`）。
2. 依跟訊息的相關度排序。
3. 總 token 超過 500 時，從優先度最低的開始移除。
4. 剩下的接在 system prompt 後面。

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
命中欄：U 只有是或否兩種；A 規則可能重疊但結果相同；F 照列的順序，第一條符合的算數。

| 節點 | 命中 | 規則 | 條件 | 結果 | 位置 |
|---|---|---|---|---|---|
| D1 超過預算? | U | D1 | `sum(ctx[item].tokens) > 500`；移除順序 `sort(ctx, function(a,b) a.explicit < b.explicit or (a.explicit = b.explicit and a.updated_at < b.updated_at))` 的第一個 | 是 → 移除後再比 | memory/context.py:27 |
|  |  | 其他 | 其餘 | 否 → 全部帶入 |  |

照 design D：D1 的移除順序照 design D4

### ⚠ 要看的地方
- 沒經過決定。D1。**只有一個偏好就超過預算時，回答完全沒用上任何偏好，也沒有提示**
  - 情境：使用者只有一個偏好，內容很長，超過 500 個 token。
  - 現在：系統把清單移除到空，回答不帶任何偏好，也沒有記錄這件事。
  - 規格：沒寫。design D4 只寫移除順序，沒寫清單移光時怎麼辦。
  - 選項：A（建議）至少截短留下最高優先的一個，並記一筆；B 維持現狀。
  - 位置：memory/context.py:27
