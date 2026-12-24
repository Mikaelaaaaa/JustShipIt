# 把進行中的卡併成一張

`opsx merge-card --in-progress` 只搬卡片檔案：來源的 inbox.md 變成目標的一段 `## 併入`，task 接到目標後面，依賴來源的卡改成依賴目標，最後把來源卡歸檔。來源分支上的程式與測試不會跟著過去；來源還有 design.md 或 spec 時，指令不跑，要先整理進目標再帶 `--folded`。所以併卡分兩段：第一段在跑指令之前，由協調者做；第二段在指令跑完之後，由目標卡的 pane 做。兩段做完才算併好。

各卡自己的測試都綠，缺陷仍可能在卡與卡之間：一張卡的測試只看得到它自己的改動。dispatch-sandbox-error-hint 的反省第 11 條記的三個缺陷都在卡與卡之間，三張卡各自的測試都是綠的。

## 第一段：跑指令之前，協調者做

### 1. 決定併入順序

列出每張來源卡的分支與它改到的檔案（`git diff --name-only <remote>/main...<來源分支>`）。依賴別張的排在被依賴的後面；沒有依賴時，改到共用檔較少的先併，共用檔衝突留給後併的那張解。先寫下順序再動手，併到一半才發現順序不對時，已經套上去的要整段退掉重來。

例：map-once-at-mr 跟 untested-tests-cannot-pass 都改了 `bin/lib/stage.sh` 與 stop-gate，當時定的是先合的那邊在前、後合的解衝突。

### 2. 併 design 與 spec，帶 --folded

來源卡的 D 接在目標 design.md 最大的 D 後面重新編號，每條的 理由／否決／依據 照抄，再加一行 `來源：<來源卡> D<n>`，讓 review 對得回原本的決定。兩張卡的 D 互相矛盾時不自己挑，寫一個 `type: decision` gate 問使用者。

來源卡的 `specs/<capability>/spec.md` 搬進目標的 specs/；兩張卡改同一個 capability 時，把 Requirement 併成一份，同名 Scenario 不能留兩條。併完跑 `opsx check <目標>`，它沒有輸出才往下；`openspec validate <目標> --strict` 看退出碼：退出 0 才往下，它成功時也會印一行。整理完才帶 `--folded` 跑 `opsx merge-card --in-progress`，沒帶時指令會列出還要整理的檔並拒跑。

例：沒有實例。

### 3. 確認來源分支沒有落下的 commit

對每張來源卡，記下要交給目標的 `<來源 sha>`（來源分支最後一個 commit），再跑 `git fetch <remote> <來源分支>` 與 `git merge-base --is-ancestor <remote>/<來源分支> <來源 sha>`：退出 0 代表遠端分支沒有比這個 sha 新的 commit。指令最後會歸檔來源卡，所以沒過就不跑指令：開一個 `type: decision` gate，寫出來源分支、`<remote>/<來源分支>` 的 sha 與 `<來源 sha>`，問要交哪一個。歸檔後就沒人會再找來源分支，落下的 commit 會一起丟掉。

跑完指令後，用 `opsx note <目標> --repo <top>` 把第二段交給目標卡的 pane，寫明每張來源卡的分支與 `<來源 sha>`、第 1 步定的順序，以及「Read references/absorb-cards.md 的第二段照做」。

例：沒有實例。

## 第二段：指令跑完之後，目標卡的 pane 做

照 note 寫的順序，一張來源卡做完 4 再做下一張；全部做完再做 5。

### 4. 先套測試、看紅，再套程式

`<base>` 是 `git merge-base HEAD <來源 sha>`。先只取來源的測試改動：`git diff --output=<scratch>/<來源卡>-tests.patch <base> <來源 sha> -- <測試檔…>`，測試檔是來源卡 tasks.md 的 `測試：` 列的那些；再 `git apply --3way <scratch>/<來源卡>-tests.patch` 套到目標分支，不整檔 checkout 來源的測試檔，目標分支對同一個檔的改動才不會被蓋掉。跑這些測試檔一次：套上去就已經綠的測試，證明不了它守得住目標分支上的行為：停下，先改測試讓它在目標分支上紅，再往下。

看過紅之後，用 `git restore --staged --worktree -- <測試檔…>` 拿掉剛套的測試（`git merge` 不收工作目錄裡跟它改同一個檔的改動），再 `git merge <來源 sha>` 套程式與測試，跑到綠。衝突時照第 1 步的順序由後套的那張解，不在衝突標記上直接挑一邊。最後 `git merge-base --is-ancestor <來源 sha> HEAD` 退出 0，才算這張來源卡進了目標分支；沒過就開 `type: decision` gate 寫出 `<來源 sha>` 與目標分支的 HEAD。

例：map-once-at-mr 併入 ee2d1e73 前跑了 `git merge-tree --write-tree HEAD ee2d1e73`，退出 0，沒有衝突。

### 5. 檢查一張卡寫、另一張卡讀的狀態

列出每張卡寫的狀態（status.json 欄位、frontmatter 欄位、workplan 欄位、檔案路徑、環境變數），再 grep 另一張卡讀這些狀態的每個地方。一張卡改了欄位的意思或寫法，讀它的地方要在目標卡同一個 task 一起改；找不到讀的地方就在回覆寫「查過，沒有」。

例：dispatch-sandbox-error-hint 加了新欄位來定義「哪些卡要你回」，看板的列表與 TUI 的張數卻還在讀舊欄位（那張卡的反省採納第 7 條）。

最後跑每張來源卡 tasks.md 列的所有測試檔，加上目標卡自己的，全部在目標分支上跑綠才算併好。
