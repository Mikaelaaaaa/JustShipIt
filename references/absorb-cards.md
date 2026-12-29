# 把進行中的卡併成一張

`opsx merge-card --in-progress` 只搬卡片檔案：來源的 inbox.md 變成目標的一段 `## 併入`，task 接到目標後面，依賴來源的卡改成依賴目標，最後把來源卡歸檔。來源分支上的程式與測試不會跟著過去；來源還有 design.md 或 spec 時，指令不跑，要先整理進目標再帶 `--folded`。所以併卡分兩段：第一段在跑指令之前，由協調者做；第二段在指令跑完之後，由目標卡的 pane 做。兩段做完才算併好。

各卡自己的測試都綠，缺陷仍可能在卡與卡之間：一張卡的測試只看得到它自己的改動。dispatch-sandbox-error-hint 的反省第 11 條記的三個缺陷都在卡與卡之間，三張卡各自的測試都是綠的。

## 第一段：跑指令之前，協調者做

### 1. 決定併入順序

列出每張來源卡的分支與它改到的檔案（`git diff --name-only <remote>/main...<來源分支>`）。依賴別張的排在被依賴的後面；沒有依賴時，workplan 有排的先併，照 workplan 裡的順序；workplan 沒排到的排在它們後面，照卡開出來的先後（inbox.md 的 `found`）。共用檔衝突留給後併的那張解。先寫下順序再動手，併到一半才發現順序不對時，已經套上去的要整段退掉重來。

例：map-once-at-mr 跟 untested-tests-cannot-pass 都改了 `bin/lib/stage.sh` 與 stop-gate，當時定的是先合的那邊在前、後合的解衝突。

### 2. 確認來源分支沒有落下的 commit

這一步在動目標的 design.md 與 specs/ 之前做：沒過時目標卡還沒改，什麼都不用退。先比對每張來源卡與目標卡的 design.md：兩張卡的 D 互相矛盾時不自己挑，寫一個 `type: decision` gate，停下不跑 `opsx merge-card`，答了照答案往下。兩邊都是使用者定的 D（`skills/logic-map/SKILL.md` 定義的 user's Dn）時，這題不寫 `建議:`、不標 `(Recommended)`，只等使用者答；其他照一般 decision gate 寫 `建議:`、第一個選項標 `(Recommended)`，協調者可以代答。這時還沒停來源卡的 pane，兩張卡也都還沒被改，什麼都不用退。接著對每張來源卡，先用 `opsx stop <來源> --repo <top>` 停掉來源卡的 pane，再看 `git -C <來源 worktree> status --porcelain`：要沒有輸出。有輸出代表 pane 還有沒 commit 的改動，記下 sha 之後它們不會跟過去：不跑指令，開一個 `type: decision` gate 寫出那些檔。接著記下要交給目標的 `<來源 sha>`（`git rev-parse <來源分支>`）。先 `git fetch <remote>`。`git fetch <remote>` 失敗時不跑指令：開一個 `type: decision` gate 寫出 fetch 的錯誤，本機記得的遠端分支可能是舊的。fetch 成功再跑 `git rev-parse --verify --quiet refs/remotes/<remote>/<來源分支>`：沒有輸出代表沒推過，遠端沒有落下的 commit，直接用 `<來源 sha>`。有輸出時再跑 `git merge-base --is-ancestor <remote>/<來源分支> <來源 sha>`：退出 0 代表遠端分支沒有比這個 sha 新的 commit。指令最後會歸檔來源卡，所以沒過就不跑指令：開一個 `type: decision` gate，寫出來源分支、`<remote>/<來源分支>` 的 sha 與 `<來源 sha>`，問要交哪一個。歸檔後就沒人會再找來源分支，落下的 commit 會一起丟掉。停掉來源卡的 pane 之後，任何一項沒過而開 gate 時，gate 裡寫明來源卡的 pane 已經停掉，不併時要用 `opsx dispatch` 把它派回來。

例：沒有實例。

### 3. 併 design 與 spec，帶 --folded

來源卡的 D 接在目標 design.md 最大的 D 後面重新編號，每條的 理由／否決／依據 照抄，再加一行 `來源：<來源卡> D<n>`，讓 review 對得回原本的決定。D 有沒有矛盾第 2 步已經比對過，這裡照比對的結果與答案整理。

來源卡的 `specs/<capability>/spec.md` 搬進目標的 specs/；兩張卡改同一個 capability 時，把 Requirement 併成一份，同名 Scenario 不能留兩條。併完跑 `opsx check <目標>`，它沒有輸出才往下；`openspec validate <目標> --strict` 看退出碼：退出 0 才往下，它成功時也會印一行。`opsx check` 有輸出或 `openspec validate` 退出非 0 時，先修掉再跑；同一行修了兩輪還在，就開 `type: decision` gate 寫出那一行與試過的做法，停下不跑指令。整理完才帶 `--folded` 跑 `opsx merge-card --in-progress`，沒帶時指令會列出還要整理的檔並拒跑。

跑完指令後，用 `opsx note <目標> --repo <top>` 把第二段交給目標卡的 pane，寫明每張來源卡的分支與 `<來源 sha>`、第 1 步定的順序，以及「Read references/absorb-cards.md 的第二段照做」。

例：沒有實例。

## 第二段：指令跑完之後，目標卡的 pane 做

照 note 寫的順序，一張來源卡做完 4 再做下一張；全部做完再做 5。開始第 4 步前先看 `git status --porcelain`：要沒有輸出。有輸出代表目標卡還有沒 commit 的改動，第 4 步用 `git checkout HEAD --` 拿掉測試時會一起蓋掉：不往下，開 `type: decision` gate 寫出那些檔。

### 4. 先套測試、看紅，再套程式

`<base>` 是 `git merge-base HEAD <來源 sha>`。先只取來源的測試改動：`git diff --output=<scratch>/<來源卡>-tests.patch <base> <來源 sha> -- <測試檔…>`，測試檔是來源卡 tasks.md 的 `測試：` 列的那些。來源卡 tasks.md 沒列任何測試檔時，不跑這個 `git diff`（沒有檔名時它會取到來源分支的全部改動）：跳過看紅，直接 `git merge <來源 sha>`，並在回覆寫明這張來源卡沒看紅。有測試檔時，取完再 `git apply --3way <scratch>/<來源卡>-tests.patch` 套到目標分支，不整檔 checkout 來源的測試檔，目標分支對同一個檔的改動才不會被蓋掉。`git apply` 不在 autopilot 的允許清單：被拒時開 `type: decision`、`needs: run`、`by: coordinator` 的 gate，建議是那行完整的 `git apply` 指令，等答覆再往下。`git apply --3way` 有衝突時停下：開 `type: decision` gate 寫出衝突的檔，不往下 merge，也不把這張記成看過紅。跑這些測試檔一次，照結果分三種：

- 紅：確認紅的原因是被測的行為（斷言失敗），不是載入錯誤、語法錯誤或找不到檔案。是後者時先補上缺的東西再跑，看到斷言失敗才算看過紅。
- 綠，而且 pane 認為目標分支已經做了同一件事：被併的卡本來就是同一件事，這種綠是常見的。在回覆逐條列出「來源測試 ↔ 目標分支上守同一行為的測試」，把配到的目標測試各跑一次，結果也寫進回覆。配到而且跑綠的那條，保留目標的測試，丟掉重複的來源測試。找不到配對，或配到的目標測試不綠的那條來源測試不丟，照下一個列點（其他的綠）停下，先改測試讓它在目標分支上紅。
- 其他的綠：套上去就已經綠的測試，證明不了它守得住目標分支上的行為：停下，先改測試讓它在目標分支上紅，再往下。改好之後用 `git diff --output=<scratch>/<來源卡>-fixed.patch -- <測試檔…>` 存下，下一步拿掉測試時它會跟著被拿掉。

看過紅之後拿掉剛套的測試（`git merge` 不收工作目錄裡跟它改同一個檔的改動）：已有的測試檔用 `git checkout HEAD -- <已有的測試檔…>`，patch 新加的測試檔用 `git rm -f <新測試檔…>`。再 `git merge <來源 sha>` 套程式與測試，跑到綠。衝突時照第 1 步的順序由後套的那張解，不在衝突標記上直接挑一邊。有存下改過的測試時，merge 之後用 `git apply --3way <scratch>/<來源卡>-fixed.patch` 套回，跑一次看它是綠的；它在 merge 前的目標分支上是紅的，上面已經看過。套回有衝突時停下：開 `type: decision` gate 寫出衝突的檔，不在衝突標記上挑一邊。配對成功的來源測試：來源卡新加的測試檔裡每條都配對成功時，merge 之後用 `git rm <測試檔>` 拿掉整檔；有一條沒配對成功，就用 Edit 只拿掉配對成功的那幾個案例。主線原本就有的測試檔，只用 Edit 拿掉配對成功的那幾個案例，不刪整檔。兩種都在回覆寫出拿掉了哪些。最後 `git merge-base --is-ancestor <來源 sha> HEAD` 退出 0，才算這張來源卡進了目標分支；沒過就開 `type: decision` gate 寫出 `<來源 sha>` 與目標分支的 HEAD。每張來源卡做完第 4 步就 commit 一次（`git commit -m "<訊息>" -- <這張改到的檔…>`），套回的改過測試與拿掉的重複測試才不會被下一張來源卡拿掉測試那一步蓋掉。

例：map-once-at-mr 併入 ee2d1e73 前跑了 `git merge-tree --write-tree HEAD ee2d1e73`，退出 0，沒有衝突。

### 5. 檢查一張卡寫、另一張卡讀的狀態

列出每張卡寫的狀態（status.json 欄位、frontmatter 欄位、workplan 欄位、檔案路徑、環境變數），再 grep 另一張卡讀這些狀態的每個地方。一張卡改了欄位的意思或寫法，讀它的地方要在目標卡同一個 task 一起改；找不到讀的地方就在回覆寫「查過，沒有」。

例：dispatch-sandbox-error-hint 加了新欄位來定義「哪些卡要你回」，看板的列表與 TUI 的張數卻還在讀舊欄位（那張卡的反省採納第 7 條）。

最後跑每張來源卡 tasks.md 列的所有測試檔，加上目標卡自己的，全部在目標分支上跑綠才算併好。有紅時開 `type: decision` gate 寫出紅的檔與第一行錯誤並停下，不算併好，也不回報做完。
