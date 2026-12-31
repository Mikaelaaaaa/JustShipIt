# 拆工：派工、session、主 change、子 change

一張卡太大時，explore 把它拆成幾個主 change 與子 change，拆法 gate 確認一次，之後照 workplan 自動做。規則的出處是 subchange-fanout 的 grill.md（D1–D8，使用者 2026-11-10 定）；這份講怎麼用。

例子貫穿全文：subchange-fanout 拆成 session `fanout-flow`（主 change `split-plan`、`apply-fanout`）與 session `fanout-board`（主 change `board-tree`）。

## 四層

| 層 | 是什麼 | workplan 欄位 |
|---|---|---|
| 派工 | 一次送出一批工作（使用者按，或 propose 完自動），可以開多個 session | workplan 裡依賴都滿足、可以開工的部分 |
| session | 一個 Claude pane，依序做一組主題相近的主 change，共用讀過的 context | `features[]` |
| 主 change | 一件完整、可單獨 review 的事：一條 branch、一個 PR | `features[].prs[]` |
| 子 change | 主 change 拆出的一小塊，可單獨測試；一個子 change 一個 commit，由 subagent 實作 | `features[].prs[].changes[]` |

一個 PR 只有一個 change 時，主 change 與子 change 同名，跟以前的卡一樣。

## 殼的位置

原卡就是主 change：拆卡不另建一張主殼來接原卡的範圍，原卡自己的殼就是主殼，子殼建在它底下。

- 主殼：`openspec/changes/<主>/`。inbox / explore / grill / proposal / design 涵蓋整件事；tasks.md 一個子 change 一項，格式 ``- [ ] 1.1 `<子 change 名>`：<說明>``，子名一定要用反引號包住，`opsx stack` 靠它對項目；勾起來代表那個子 change 已經疊進 PR 分支；specs/ 是各子殼 spec 的合集（openspec archive 只併主殼的 specs）。
- 子殼：`openspec/changes/<主>/subs/<子>/`。各自完整的 inbox / proposal / specs / design / tasks，`.openspec.yaml` 寫 `parent: <主>`，design 引用主殼的 D-id。
- openspec CLI 只認 `changes/<name>/` 一層，`openspec validate` / `status` 只管主殼。子殼齊不齊由 `opsx check <主>` 檢查：四個檔、每個 Requirement 有 Scenario、每個 task 有 `驗收：` 與 `測試：`、D-id 對得到主殼、`parent` 對。
- 讀主殼就讀得到全部子殼；archive 整包一起搬。

## 三層依賴

三層都寫在 workplan，規則一樣：沒依賴就不等，有依賴才等。

```yaml
features:
  - name: fanout-flow            # session
    depends-on: []
    prs:
      - name: split-plan         # 主 change
        branch: feat/split-plan/mikaela-lin
        depends-on: []
        changes:
          - name: workplan-depends   # 子 change
            depends-on: []
          - name: explore-split
            depends-on: [workplan-depends]
      - name: apply-fanout
        depends-on: [split-plan]
  - name: fanout-board
    depends-on: [split-plan]     # 列 PR 名：這些 PR 合併後，這個 session 才開工
```

- session 之間：`features[].depends-on`，列前一個 session 裡相關的 PR 名，全部 merged 才開工。
- feature 有 `depends-on`，或底下有 2 個以上 PR（已合的也算）時，由一個 session 依序做；只有 1 個 PR 又沒有依賴的照舊單卡派。想讓 PR 同時做，就在 workplan 拆成不同 feature。
- 主 change 之間：`prs[].depends-on`。沒依賴的從 main 開新 branch；有依賴的等前一個 PR 合併。
- 子 change 之間：`changes[].depends-on`，列同一個 PR 底下的子 change，也可以列別支 PR 的卡（外部卡），只有需要它的子 change 才寫。沒依賴的各給一個 subagent 平行做，有依賴的依序做。外部卡要合進 main 或已歸檔（不是被捨棄的）才算滿足，MR 開了還不算，因為它的分支不會 merge 進這支 PR 的分支；`opsx stack` 照這個規則拒絕。

用子 change 名派工時，branch 與「是否已合併」都看它所屬的 PR。

## 什麼時候拆

大功能（規格、PRD、一串功能）的 PR 清單不在這裡定：協調者在 explore 之前照 `skills/lead/SKILL.md` 的 `## 大功能 intake` 跟使用者談好拆法、開好殼。intake 開出的每張殼仍照下面判斷要不要拆成子 change，只是不另開主 change。需求正本在 Claude Docs 或 artifact 時，intake 把相關章節匯出成帶 revision 的檔，放在總說明卡的 `attachments/`，殼的 `## 來源` 指到那個檔；拆子 change 時讀附件，不讀線上正本。

由 explore 拆，時間點有兩個：收件時就看得出很大，或 explore 做完才發現很大。「很大」符合任一條就拆：

1. 跨超過一個子系統（例如 CLI、skill、看板、文件）。
2. 風險不同的混在一起：資料遷移、權限、對外 API 跟一般邏輯在同一個改動。
3. tasks.md 有一段超過 6 個 task，或整張卡超過 5 段。

大小上限：一段最多 6 個 task，一張卡最多 5 段、共 30 個 task，由 `opsx check` 檢查。子 change 算一段，它的 task 算進 30 個；review 或 pr 退回的 `## R<N>.` 段不算。超過 6 個的段切成同一支 PR 的子 change，其他段照舊留在主卡；超過 5 段時把多的段移到新卡，並寫 gate 告訴使用者。

併進來的每張來源卡是 tasks.md 的一段，同一件事的放同一段，不因為跨子系統就拆成子 change，超過 6 個 task 才切。改資料庫或權限的卡不跟別張併，它的風險要單獨審；這條只管併卡，不改變一張卡自己怎麼拆。怎麼併見 `skills/explore/SKILL.md`「Folding a card」。

explore 每次都把這三條的判斷寫進 explore.md。不以預估行數判斷。

這三條只決定要不要拆，不決定拆成幾張主 change。拆出的預設是一張主 change 加子 change：一支 PR，子 change 依序 stack，各自有 tasks 與 commit。風險不同的部分分成不同子 change，不另開 PR。只有同時能獨立上線、又必須分開審的部分才另開主 change，拆法 gate 裡那張主 change 那行寫上 `（不當子 change：<原因>）`，選項不標 Recommended、建議 行也不寫（板子先拿 建議 當推薦），gate 才會交使用者看理由。已經有 subs/、自己有非空的 split_into 或 split_off，或列在母卡 split_into 或 split_off 的主 change 不再拆：它承接的是 D5 已判過的那部分，子 change 在 propose 4c 切。

## 確認一次

拆法寫成 gates.md 的一個 decision gate：列出 session、主 change、子 change 和三層依賴。gate 答掉前不建殼、不寫 workplan；autopilot 也一樣。有建議的拆法 gate（一張主 change）在任何 repo 都交協調者 session 判斷後作答，有些仍交使用者，例如建議或問題裡提到要人動手、MR 合併、第三級動作、花錢、對外、needs: run。判斷以 `bin/lib/gaterule.py` 的 `decide()` 為準，拆卡的寫法見 `skills/explore/SKILL.md`「Splitting a big card」。沒有建議的（有第二張主 change）交使用者。答成改拆法或不拆時，照答覆改 explore.md，不建殼。答成照這個拆法後，explore 依序：

1. 原卡就是主 change，不另建殼。原卡範圍裡的每個子 change 建 `openspec/changes/<原卡>/subs/<子>/`，含 inbox.md（frontmatter 寫 `parent: <原卡>`、`depends-on`，原卡有 `spec:` 就照抄）與 `.openspec.yaml`。
2. 要獨立上線又要分開審的部分，每張用 `openspec new change` 建新主卡，子殼建在它底下，inbox.md 帶 `## 證據` 段，原卡有 `spec:` 就照抄，並寫好它那塊的 explore.md：只放它那塊的已知、不做與已定的決定，事實抄進新主卡自己的已知段，只註明出處，不指向母卡的段（第 4 步會從母卡移走）。`## 步驟` 九行寫齊：這次做過的步驟寫成 `已知「影響範圍」（取自母卡 <原卡> 的 explore）` 這樣指自己的段，沒做的照抄 `skip：<原因>（母卡 <原卡>）`。從母卡帶過來的不做標上「（依母卡 <原卡>）」。不能只放一條連到母卡的連結。新主卡從 grill 開始（kind 是 chore／bug-fix 時從 propose）。
3. workplan 寫 feature / PR / change 與三層 `depends-on`。
4. 有新主卡時，原卡 inbox frontmatter 加 `split_off: <新主1>, <新主2>`，再跑 `opsx chain --unclaimed <原卡>`，沒人接的新主卡各寫一個 `dispatch-<main>` gate。原卡的 explore.md 不含拆到新主卡那塊的已知、待決、不做，每張新主卡留一條不做「<那塊> 拆到 <新主卡>」。原卡 `## 併入：` 裡屬於新主卡那塊的段落，用 `opsx split-out <原卡> <id>` 拆出，再 `opsx merge-card <拆出的卡> --into <新主卡> --repo <top>` 併進新主卡，它帶進原卡 frontmatter 的事實才會撤回、改記到新主卡。原卡的 stage 不變，留在原 pane 與原 branch，照 explore 的 Ending 接下一站。

舊卡的讀法：以前拆的卡在原卡寫 `split_into`，原卡 stage 變成 `split`、看板歸已完成，由 split_into 列的主 change 接手原卡範圍。這些舊卡照舊這樣認，不回頭搬；新拆的卡不寫 split_into。

之後全自動，合併仍是使用者。

## 看板

一個 session 一張卡。列表一行，例如「看板主題 · 主 change 1/2 · 子 change 4/7 · 在 review」；點開是一棵樹：主 change → 子 change，每行寫誰在做（session 或哪個 subagent）、到哪一站、卡在哪個 gate。使用者不需要任何操作。（樹狀顯示由 board-tree 實作。）

## 跟 fan-out 的差別

- 拆工（這份）：一張大卡在開工前拆成主 change 與子 change，依賴寫在 workplan，拆法 gate 確認一次。
- fan-out（`references/fan-out.md`）：一張卡合併後，`opsx chain` 找出依賴它、已經 propose 好的卡，交給同一個 pane 代管、由 subagent 做。它處理的是合併之後的續接，不決定怎麼拆。
