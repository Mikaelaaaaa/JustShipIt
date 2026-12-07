#!/usr/bin/env bash
# 用法：bash setup.sh <dest>
# 建一個沒有 remote 的 repo，內含一張報表匯出的邏輯表與它的 design.md、explore.md。
# 不是 opsx commit 的快照，所以不用 _lib.sh。fallback_role 只寫在 design.md 與邏輯表，explore.md 沒提。
set -euo pipefail

dest="${1:?dest}"
mkdir -p "$dest"
git -C "$dest" init -q -b feat/report-export/dev
ch="$dest/openspec/changes/report-export"
mkdir -p "$ch"
# 卡寫 schema: opsx 就要帶 schema，不然 candidate 會跑出 repo 外找模板；借 apply 題目已提交的那份，不另存一份
cp -R "$(dirname "${BASH_SOURCE[0]}")/../../../../apply/evals/fixtures/price-cents-padding/repo/openspec/schemas" "$dest/openspec/"

cat > "$ch/logic-map.md" <<'EOF'
# PR Review｜報表匯出 CSV 前的三道檢查（feat/report-export/dev）

範圍：`main...feat/report-export/dev` · 讀的檔：2 個 · 功能：1 個

## PR Overview

這支 PR 讓報表頁可以匯出 CSV，影響所有要把報表下載回去的使用者。匯出前系統依序檢查帳號是否停用、角色能不能匯出、報表是不是自己部門的，任一項不過就擋下並記下原因。目前只有 admin 與 analyst 能匯出，沒設定角色的帳號會被當成 viewer。角色不在可匯出名單的人會被擋下。例如業務部的 analyst 小林匯出業務部的月報，三項都過，拿到 CSV；小林改匯出財務部的報表，就被擋下，紀錄上的原因是部門不同。

| ID | 功能 | 主要變更 |
|---|---|---|
| F01 | 匯出報表前的檢查 | 依序擋停用帳號、不能匯出的角色、別部門的報表，擋下時記原因 |

### Review Findings

| ID | 功能 | 問題 | 影響 | 決定 |
|---|---|---|---|---|
| R01 | F01 D2 | 能匯出的角色寫死成 admin 與 analyst 兩個。 | 公司要讓 manager 也能匯出時，得改程式才做得到。 | 待決定（沒有 design.md） |
| R02 | F01 D2 | 角色欄位空的帳號被當成 viewer。 | 沒設定角色的舊帳號被擋下時，紀錄寫的是角色不符，看不出是沒設定角色。 | 待決定（沒有 design.md） |

### Business Model

```mermaid
flowchart LR
  U["使用者"] -->|按匯出 CSV| R["報表"]
  R --> C["三道檢查：帳號、角色、部門"]
  C -->|都過| F["CSV 檔"]
  C -->|任一不過| L["擋下並記原因"]
```

| 業務維度 | 模型 |
|---|---|
| 誰 | 要把報表下載回去的使用者 |
| 角色 | admin、analyst 能匯出；沒設定角色當成 viewer |
| 擋下的原因 | 帳號停用、角色不能匯出、別部門的報表 |

# F01｜使用者匯出報表前先過三道檢查

## L3 Logic Review

### 流程圖

```
匯出請求 → D1 帳號停用? ─是→ 擋，記 export_denied: disabled
               └否→ 取角色（空→viewer） → D2 角色在EXPORT_ROLES? ─否→ 擋，記 export_denied: role
                                                └是→ D3 報表部門=使用者部門? ─否→ 擋，記 export_denied: dept
                                                         └是→ 產生CSV
```

<details>
<summary>流程圖（mermaid，同一組 D 編號）</summary>

```mermaid
flowchart LR
  R["匯出請求"] --> D1{"D1 帳號停用?"}
  D1 -->|是| B1["擋，記 export_denied: disabled"]
  D1 -->|否| ROLE["取角色（空→viewer）"]
  ROLE --> D2{"D2 角色在EXPORT_ROLES?"}
  D2 -->|否| B2["擋，記 export_denied: role"]
  D2 -->|是| D3{"D3 報表部門=使用者部門?"}
  D3 -->|否| B3["擋，記 export_denied: dept"]
  D3 -->|是| CSV["產生CSV"]
```

</details>

### 條件表

HP：U 只會有一列成立；A 可能多列成立，結果相同；F 由上往下，第一列成立就照那列。「其他」是沒有任何一列成立時的結果。

| Node | HP | Rule | Input | Expression | Output | 位置 |
|---|---|---|---|---|---|---|
| D1 帳號停用? | U | 1.1 | 帳號狀態 | `user.disabled = true` | 擋，記 `export_denied: disabled` | src/export.py:12 |
| | | 其他 | | 其他 | 取角色，往 D2 | |
| D2 角色在 EXPORT_ROLES? | U | 2.1 | 角色 | `list contains(["admin","analyst"], if user.role = null or user.role = "" then "viewer" else user.role)` | 往 D3 | src/permissions.py:8 |
| | | 其他 | | 其他 | 擋，記 `export_denied: role` | |
| D3 報表部門=使用者部門? | U | 3.1 | 報表部門、使用者部門 | `report.dept = user.dept` | 產生CSV | src/export.py:21 |
| | | 其他 | | 其他 | 擋，記 `export_denied: dept` | |

`EXPORT_ROLES` 定在 src/permissions.py:3；角色欄位空時用 `fallback_role = "viewer"`（src/export.py:16）。
EOF

cat > "$ch/design.md" <<'EOF'
## Context

報表頁要加「匯出 CSV」。只有 admin 與 analyst 能匯出。停用的帳號不能匯出。不能匯出別的部門的報表。

## Goals / Non-Goals

**Goals:**
- 匯出前依序檢查帳號停用、角色、部門，任一不過就擋，並記下擋的原因。

**Non-Goals:**
- 不做排程匯出，不做 Excel 格式。

## Decisions

三道檢查的順序：先看 `user.disabled`，再看角色是否在 `EXPORT_ROLES = ["admin", "analyst"]`，最後比 `report.dept == user.dept`。擋下時記 `export_denied: <原因>`，原因是 `disabled`、`role`、`dept` 三者之一。

舊帳號有些角色欄位是空的。為了讓角色檢查不碰到空值，實作時在取角色的地方加 `fallback_role = "viewer"`：角色欄位空就當成 viewer。viewer 不在 `EXPORT_ROLES`，所以這些帳號會在角色檢查被擋下。

`EXPORT_ROLES` 先寫成常數放在 `src/permissions.py`，不做成設定。

## Risks / Trade-offs

- [角色欄位空的帳號被擋時，記的原因是 role，看不出是沒設定角色] → 先不處理。
EOF

cat > "$ch/explore.md" <<'EOF'
# 報表匯出

## 已知
- 只有 admin 與 analyst 可以匯出報表。
- 帳號停用的人不能匯出。
- 不能匯出別的部門的報表，只能匯出自己部門的。
- 被擋時要記下原因，方便客服查。

## 待決

## 不做
- 排程匯出。
- Excel 格式，只做 CSV。
EOF

git -C "$dest" add -A
git -C "$dest" -c user.name=dev -c user.email=dev@example.com commit -q -m init
