# 把進行中的卡併成一張

`opsx merge-card --in-progress` 只搬卡片檔案：來源的 inbox.md 變成目標的一段 `## 併入`，task 接到目標後面，依賴來源的卡改成依賴目標。來源分支上的程式、測試、design 與 spec 都不會跟著過去。這份檔寫的是那之後要做的五件事，依序做完才算併好。

各卡自己的測試都綠，缺陷仍可能在卡與卡之間：一張卡的測試只看得到它自己的改動。dispatch-sandbox-error-hint 的反省第 11 條記的三個缺陷都在卡與卡之間，三張卡各自的測試都是綠的。

## 1. 決定併入順序

列出每張來源卡的分支與它改到的檔案（`git diff --name-only <remote>/main...<來源分支>`）。依賴別張的排在被依賴的後面；沒有依賴時，改到共用檔較少的先併，共用檔衝突留給後併的那張解。先寫下順序再動手，併到一半才發現順序不對時，已經套上去的要整段退掉重來。

例：map-once-at-mr 跟 untested-tests-cannot-pass 都改了 `bin/lib/stage.sh` 與 stop-gate，當時定的是先合的那邊在前、後合的解衝突（openspec/changes/archive/2026-12-18-map-once-at-mr/explore.md:65）。

## 2. 先套測試再套程式

每張來源卡分兩步套到目標分支：先只套它的測試檔，跑一次，確認在目標分支上是紅的；再套程式，跑到綠。先套程式的話，測試一套上就是綠的，證明不了它守得住目標分支上的行為。

套之前用 `git merge-tree --write-tree HEAD <來源 sha>` 看會不會衝突：退出 0 就是沒衝突。衝突時照第 1 步的順序由後套的那張解，不在衝突標記上直接挑一邊。

例：map-once-at-mr 併入 ee2d1e73 前跑了 `git merge-tree --write-tree HEAD ee2d1e73`，退出 0（openspec/changes/archive/2026-12-18-map-once-at-mr/explore.md:61）。

## 3. 併 design 與 spec

來源卡的 D 接在目標 design.md 最大的 D 後面重新編號，每條的 理由／否決／依據 照抄，再加一行 `來源：<來源卡> D<n>`，讓 review 對得回原本的決定。兩張卡的 D 互相矛盾時不自己挑，寫一個 `type: decision` gate 問使用者。

來源卡的 `specs/<capability>/spec.md` 搬進目標的 specs/；兩張卡改同一個 capability 時，把 Requirement 併成一份，同名 Scenario 不能留兩條。併完跑 `opsx check <目標>` 與 `openspec validate <目標> --strict`，兩個都沒有輸出才往下。

## 4. 證明來源分支是目標分支的祖先

每張來源卡的最後一個 commit 都要進到目標分支，用 `git merge-base --is-ancestor <來源 sha> <目標分支>` 證明：退出 0 才算進了。cherry-pick 過去的 commit sha 不同，這個檢查不會過；這時改成逐一比對來源分支每個 commit 改的檔案，在目標分支上的內容都一樣，並在回覆寫出比對了哪些檔。

這一步沒過就不歸檔來源卡：來源分支上只有它自己有的 commit，歸檔後就沒人會再找它。

## 5. 檢查一張卡寫、另一張卡讀的狀態

列出每張卡寫的狀態（status.json 欄位、frontmatter 欄位、workplan 欄位、檔案路徑、環境變數），再 grep 另一張卡讀這些狀態的每個地方。一張卡改了欄位的意思或寫法，讀它的地方要在目標卡同一個 task 一起改；找不到讀的地方就在回覆寫「查過，沒有」。

例：dispatch-sandbox-error-hint 加了新欄位來定義「哪些卡要你回」，看板的列表與 TUI 的張數卻還在讀舊欄位（openspec/changes/archive/2026-12-16-dispatch-sandbox-error-hint/reflect.md 採納 7）。

最後跑每張來源卡 tasks.md 列的所有測試檔，加上目標卡自己的，全部在目標分支上跑綠才算併好。
