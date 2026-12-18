#!/usr/bin/env bash
# references/work-split.md 的段落與入口連結。只證明文件寫了、入口指得到；內容對不對由 review 對照 subchange-fanout D1–D8。
# 驗收：openspec/changes/split-plan/specs/work-split-docs/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
DOC="$OPSX_ROOT/references/work-split.md"
assert_file "$DOC"

# --- Scenario：文件段落齊全 ---
for h in '## 四層' '## 殼的位置' '## 三層依賴' '## 什麼時候拆' '## 確認一次' '## 看板' '## 跟 fan-out 的差別'; do
  grep -qxF -- "$h" "$DOC" || fail "work-split.md 少段落：$h"
done
for k in 'features' 'prs' 'changes' 'depends-on' 'subs/' 'split_into' 'opsx check'; do
  grep -qF -- "$k" "$DOC" || fail "work-split.md 沒提到 $k"
done
for layer in 派工 session '主 change' '子 change'; do
  awk '/^## 四層/{f=1;next} /^## /{f=0} f' "$DOC" | grep -qF -- "$layer" || fail "四層段沒有 $layer"
done

# --- Scenario：work-split 寫明多 PR feature 走 session（openspec/changes/root-feature-session/subs/session-rule-docs）---
for k in '2 個以上 PR' '拆成不同 feature'; do
  awk '/^## 三層依賴/{f=1;next} /^## /{f=0} f' "$DOC" | grep -qF -- "$k" || fail "三層依賴段沒有 $k"
done
! grep -rqF -- '根 feature SHALL 不自動開 session' "$OPSX_ROOT/references" || fail "references/ 還有根 feature 不自動開 session 的句子"

# --- Scenario（me-20261122-1148 specs/work-split）：什麼時候拆 段寫明 D5 只決定要不要拆，預設一張主 change 加子 change ---
WHEN="$FX/when"; awk '/^## 什麼時候拆/{f=1;next} /^## /{f=0} f' "$DOC" > "$WHEN"
for k in '只決定要不要拆' '一張主 change 加子 change' '同時能獨立上線、又必須分開審' '不當子 change' '已經有 subs/、自己有非空的 split_into 或 split_off，或列在母卡 split_into 或 split_off 的主 change 不再拆' '建議 行也不寫'; do
  grep -qF -- "$k" "$WHEN" || fail "什麼時候拆 段沒有 $k"
done
! grep -qF 'D5 改看每個子 change' "$WHEN" || fail "沒有步驟會對子 change 跑 D5"

# --- map-once-at-mr specs/card-size-limits「大的段切成子 change」「不再寫一個殼超過 6 個就拆」「併進來的是段不是子 change」「高風險的卡不併」；work-split「併進來的卡跨子系統不拆」 ---
for k in '一段超過 6 個 task，或整張卡超過 5 段' '共 30 個 task' '切成同一支 PR 的子 change' '其他段照舊留在主卡' '把多的段移到新卡' '併進來的每張來源卡是 tasks.md 的一段' '不因為跨子系統就拆成子 change' '改資料庫或權限的卡不跟別張併' '不改變一張卡自己怎麼拆'; do
  grep -qF -- "$k" "$WHEN" || fail "什麼時候拆 段沒有 $k"
done
! grep -qE '一個殼的 tasks (會)?超過 6 個' "$DOC" || fail "不再用一個殼超過 6 個 task 當拆卡判準"
awk '/^## 確認一次/{f=1;next} /^## /{f=0} f' "$DOC" | grep -qF -- '`spec:`' || fail "建殼要帶母卡的 spec:"

# --- Scenario（split-keep-original-main specs/work-split）：拆工文件寫原卡留作主 change ---
CONFIRM="$FX/confirm"; awk '/^## 確認一次/{f=1;next} /^## /{f=0} f' "$DOC" > "$CONFIRM"
SHELLS="$FX/shells"; awk '/^## 殼的位置/{f=1;next} /^## /{f=0} f' "$DOC" > "$SHELLS"
for k in '原卡就是主 change' 'openspec/changes/<原卡>/subs/<子>/' '`split_off: <新主1>, <新主2>`' '寫好它那塊的 explore.md'; do
  grep -qF -- "$k" "$CONFIRM" || fail "確認一次 段沒有 $k"
done
grep -qF -- '原卡就是主 change' "$SHELLS" || fail "殼的位置 段沒寫原卡就是主 change"
for k in '原卡的 explore.md 不含拆到新主卡那塊' '抄進新主卡自己的已知段' '（取自母卡 <原卡> 的 explore）' 'skip：<原因>（母卡 <原卡>）' 'opsx split-out <原卡> <id>' 'opsx merge-card'; do
  grep -qF -- "$k" "$CONFIRM" || fail "確認一次 段沒有 ${k}（R1.1／R3.1–R3.3）"
done
! grep -qF '搬進新主卡的 inbox.md' "$CONFIRM" || fail "併入段不能手搬（R3.1）"
! grep -qF '不可以寫 skip' "$CONFIRM" || fail "母卡 skip 的步驟照抄 skip（R3.3）"

# --- Scenario：拆工文件不再叫原卡變 split（反例）：split_into 只留在舊卡的說明 ---
! grep -qF '原來的大卡 inbox frontmatter 加 `split_into' "$DOC" || fail "確認一次 段還叫原卡寫 split_into"
! grep -qF '這張卡的 stage 從此是 `split`' "$DOC" || fail "確認一次 段還叫原卡停在 split"
grep -F 'split_into' "$CONFIRM" | grep -qF '舊卡' || fail "確認一次 段提到 split_into 時要寫成舊卡的讀法"
grep -F 'split_into' "$CONFIRM" | grep -vqF '舊卡' && fail "確認一次 段有一行提到 split_into 卻不是講舊卡"

# --- Scenario：README 與需求檔有連結 ---
for f in README.md docs/rewrite-requirements-pstack-grill.md; do
  grep -qF 'references/work-split.md' "$OPSX_ROOT/$f" || fail "$f 沒連到 references/work-split.md"
done
echo ok
