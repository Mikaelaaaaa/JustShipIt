#!/usr/bin/env bash
# 大功能 intake：lead skill 的 ## 大功能 intake 段，explore 與 work-split 的分流句。只證明文件寫了；內容對不對由 review 對照 big-feature-intake 的 D1–D11。
# 驗收：openspec/changes/big-feature-intake/specs/big-feature-intake/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
LEAD="$OPSX_ROOT/skills/lead/SKILL.md"
EXPLORE="$OPSX_ROOT/skills/explore/SKILL.md"
SPLIT="$OPSX_ROOT/references/work-split.md"
assert_file "$LEAD"

INTAKE="$FX/intake"; awk '/^## 大功能 intake$/{f=1;next} /^## /{f=0} f' "$LEAD" > "$INTAKE"
[ -s "$INTAKE" ] || fail "lead skill 沒有 ## 大功能 intake 段"
has() { grep -qF -- "$2" "$1" || fail "$3 缺：$2"; }

# --- 匯出檔名帶 spec- 前綴，產表只認 spec-*.md（logic-map-spec-sort D22）---
has "$INTAKE" '檔名 `spec-<章節>.r<rev>.<YYYYMMDD-HHMM>.md`' "intake 匯出檔名"
! grep -qF '檔名 `<章節>.r<rev>' "$INTAKE" || fail "intake 匯出檔名少了 spec- 前綴"
! grep -qF 'attachments/<章節>.r<rev>' "$INTAKE" || fail "intake 第 3 步範例附件路徑少了 spec- 前綴（D27）"
has "$INTAKE" 'attachments/spec-<章節>.r<rev>.<YYYYMMDD-HHMM>.md' "intake 第 3 步範例附件路徑"

# --- Scenario：lead skill 有 intake 段（正例） ---
for k in '單一需求' '不先開一張大卡' '能獨立上線、要分開審' '`## split` gate'; do has "$INTAKE" "$k" "intake 段"; done

# --- Scenario：既有職責編號不變（反例） ---
grep -qF '10. **Send the inbox to explore.**' "$LEAD" || fail "職責 10 的開頭變了"
grep -qF '19. **No patrol of your own.**' "$LEAD" || fail "職責 19 的開頭變了"
! grep -E '^[0-9]+\. ' "$LEAD" | grep -qF '總說明卡不拆' || fail "intake 不該插成一條職責"
grep -qE '^20\. \*\*Pass on the user' "$LEAD" || fail "職責 20 是轉達使用者審，不是 intake"
! grep -qE '^21\. ' "$LEAD" || fail "intake 不該插成職責 21"

# --- Scenario：先開殼再寫 workplan（正例） ---
step() { grep -E "^$1\. " "$INTAKE"; }
step_line() { grep -nE "^$1\. " "$INTAKE" | cut -d: -f1; }
S3="$(step 3)"; S4="$(step 4)"; S5="$(step 5)"; S6="$(step 6)"
[ -n "$S3" ] && [ -n "$S4" ] && [ -n "$S5" ] && [ -n "$S6" ] || fail "intake 段要有編號 3 到 6 的步驟"
printf '%s\n' "$S4" | grep -qF 'opsx new --name' || fail "第 4 步要用 opsx new --name 開殼"
printf '%s\n' "$S4" | grep -qF '<PR名>-2' || fail "第 4 步要寫明撞名會變成 <PR名>-2"
printf '%s\n' "$S5" | grep -qF '改寫 workplan' || fail "第 5 步才改寫 workplan"
[ "$(step_line 4)" -lt "$(step_line 5)" ] || fail "開殼（第 4 步）要在改寫 workplan（第 5 步）之前"
for k in '總說明卡' '不掛成 PR'; do has "$INTAKE" "$k" "intake 段"; done
# R1.1：用 opsx priority 驗 workplan；opsx check 在新殼上不解析 workplan
printf '%s\n' "$S5" | grep -qF 'opsx priority <' || fail "第 5 步要用 opsx priority 驗 workplan"
! printf '%s\n' "$S5" | grep -qF 'opsx check' || fail "第 5 步不能拿 opsx check 驗 workplan"
# R1.4：milestone 在第 5 步才寫；總說明卡的自動 feature 也刪
printf '%s\n' "$S5" | grep -qF 'milestones:' || fail "第 5 步要寫新增 milestone"
printf '%s\n' "$S5" | grep -qF '總說明卡自動掛的' || fail "第 5 步要刪總說明卡自動掛的 feature"
# R2.3（D19）：每張殼留在自己的單 PR feature，不合併；priority 只證明讀得進來，依賴用 opsx deps 對
for k in '單 PR feature' '不合併成一個 feature' 'session 代管' 'opsx deps <'; do
  printf '%s\n' "$S5" | grep -qF -- "$k" || fail "第 5 步缺：$k"
done
# R2.1（D15）：印出的 slug 要等於 PR 名；重跑只開還沒開的；PR 名的限制
printf '%s\n' "$S4" | grep -qF '印出的 slug 不等於 `<PR名>`' || fail "第 4 步要比對 opsx new 印出的 slug"
printf '%s\n' "$S4" | grep -qF '只開還沒開的' || fail "第 4 步要寫重跑只開還沒開的殼"
printf '%s\n' "$(step 2)" | grep -qF '最多 32 字' || fail "第 2 步要提醒 PR 名最多 32 字"
# R2.2（D16）：OK 前改了清單要重寫暫存檔；不說 explore 有特別照段名讀
printf '%s\n' "$S4" | grep -qF '重寫或刪掉' || fail "第 4 步要先照最後的 PR 清單重寫或刪掉暫存檔"
! grep -qF '照這六個段名讀卡' "$INTAKE" || fail "intake 段不能說 explore 有照六段名讀卡的特別處理"
# R2.6：intake 段在 Report format 之後，不落在 Duties 範圍裡
[ "$(grep -n '^## Report format$' "$LEAD" | cut -d: -f1)" -lt "$(grep -n '^## 大功能 intake$' "$LEAD" | cut -d: -f1)" ] || fail "intake 段要放在 ## Report format 之後"
! printf '%s\n' "$(step 2)" | grep -qF 'milestones:' || fail "第 2 步談話時不寫 workplan 的 milestones"

# --- Scenario：沒有先寫 workplan 的順序、不碰 current_milestone（反例） ---
! grep -qF '先寫 workplan 再開殼' "$INTAKE" || fail "intake 段不能叫人先寫 workplan 再開殼"
has "$INTAKE" '不設、不改 `current_milestone`' "intake 段"

# --- Scenario Outline：初始需求六段（正例） ---
for k in '## 來源' '## 原始需求' '## 驗收' '## 依賴' '## 範圍外' '## 已知待確認'; do has "$INTAKE" "\`$k\`" "intake 段"; done
# --- Scenario：不要求固定來源格式（反例） ---
has "$INTAKE" '不綁需求來源的格式' "intake 段"
# --- Scenario：初始需求寫在殼外、不改 frontmatter（反例） ---
printf '%s\n' "$S3" | grep -qF '不碰 `openspec/changes/`' || fail "第 3 步要寫明初始需求不寫進 openspec/changes/"
printf '%s\n' "$S4" | grep -qF '不改 frontmatter' || fail "第 4 步要寫明不改 frontmatter"

# --- Scenario：殼的 frontmatter 標規格位置（logic-map-spec-sort specs/big-feature-intake）---
for k in '第 1 步有匯出檔時，總說明卡開好、印出的 slug 對上之後' \
  '每張殼只列它涵蓋的每一個功能的規格檔，再加共用檔' \
  '殼併進了別的功能的小項時，那個功能的規格檔也列' \
  '沒有殼認領的單一功能規格檔，列進報告 ①' \
  '共用檔只認固定清單：檔名以 `spec-appendix`、`spec-shared`、`spec-design-full` 開頭的匯出檔' \
  '不在清單上、也不是單一功能的匯出檔不算共用檔，不寫進 `spec:`，列進報告 ①' \
  '總說明卡只列共用檔，不寫整個目錄' \
  '沒有共用檔時總說明卡不寫 `spec:`，列進報告 ①' \
  '對不出殼是哪個功能的規格檔時，列進報告 ①' \
  'frontmatter 的其他行不動' '沒有匯出檔時不寫 `spec:`'; do
  printf '%s\n' "$S4" | grep -qF -- "$k" || fail "第 4 步缺：$k"
done
# 殼不寫整個 attachments 目錄：會比到別的功能的驗收條目（D13）。抽出講殼的那句，裡面的 spec: 範例都要指到檔案
printf '%s\n' "$S4" | grep -o '每張殼只列[^。]*。' > "$FX/shell-spec"
[ -s "$FX/shell-spec" ] || fail "第 4 步找不到「每張殼只列…」那句"
grep -qE 'attachments`' "$FX/shell-spec" && fail "殼那句的 spec: 不能停在整個 attachments 目錄：$(cat "$FX/shell-spec")"
grep -qF 'attachments/spec-' "$FX/shell-spec" || fail "殼那句要舉一個指到規格檔的例子"
# 總說明卡也不寫整個目錄，只列共用檔（D32）
printf '%s\n' "$S4" | grep -qF '`spec: openspec/changes/<總說明卡>/attachments`' && fail "總說明卡的 spec: 不能寫整個 attachments 目錄（D32）"
# 殼不是只記自己功能的檔：併進來的小項的功能檔也記（D45）
printf '%s\n' "$S4" | grep -qF '每張殼只列它自己功能的規格檔' && fail "殼要記它涵蓋的每一個功能的規格檔，不只自己功能的（D45）"
# 共用檔是固定清單，不是舉例（D44）
printf '%s\n' "$S4" | grep -qF 'appendix、shared 這種共用檔' && fail "共用檔要寫固定清單，不能只舉例（D44）"
# 加 spec: 是「不改 frontmatter」的唯一例外，寫明了才不會被跳過
printf '%s\n' "$S4" | grep -qF '這一行是前面「不改 frontmatter」的唯一例外' || fail "第 4 步要寫明 spec: 是不改 frontmatter 的例外"

# --- Scenario：第一批由協調者派（正例） ---
for k in '第一批' 'opsx dispatch' '--queue'; do printf '%s\n' "$S6" | grep -qF -- "$k" || fail "第 6 步缺：$k"; done
# R1.5：派工指示的字面要是 coordinate 認得的記號；寫明第一批 propose 完會接著派 apply
printf '%s\n' "$S6" | grep -qF -- "$(cat "$OPSX_ROOT/bin/lib/propose-stop-note.txt")" || fail "第 6 步的派工指示要含 propose-stop-note.txt 的字面"
printf '%s\n' "$S6" | grep -qF '接著派 apply' || fail "第 6 步要寫明第一批 propose 完由 coordinate 接著派 apply"
D10="$(grep -E '^10\. ' "$LEAD")"
printf '%s\n' "$D10" | grep -qF '大功能 intake' || fail "職責 10 要提到大功能 intake 的例外"
# D90：coordinate 照補 P2，只跳過 intake 殼與總說明卡（看 ## 來源 記號，不看等級）
printf '%s\n' "$D10" | grep -qF '`## 來源` 第一行是 `intake：總說明卡` 的卡，coordinate 不補，不看等級' || fail "職責 10 的例外句要說 intake 殼與總說明卡 coordinate 不補、不看等級"
! printf '%s\n' "$D10" | grep -qF 'coordinate 不補 P2 收件匣卡' || fail "職責 10 不能再說 coordinate 不補 P2 收件匣卡（D90）"

# --- Scenario：後面批次不自動派（反例） ---
printf '%s\n' "$S6" | grep -qF '後面批次' || fail "第 6 步要寫後面批次"
# R2.4（D17）：後面批次等使用者說開，派法同第一批；名額滿照職責 18；gate 照職責 2
for k in '等使用者說開才派' '同一行' '職責 18' '職責 2'; do
  printf '%s\n' "$S6" | grep -qF -- "$k" || fail "第 6 步缺：$k"
done
! printf '%s\n' "$S6" | grep -qF '中間不停下等使用者' || fail "第 6 步不能說中間不停下等使用者（grill 的 gate 照樣轉）"
! grep -qF 'opsx priority --set' "$INTAKE" || fail "intake 段不能叫協調者跑 opsx priority --set 升級"

# --- Scenario：讀不到來源就列進報告 ①（正例）／不反推（反例） ---
for k in '讀不到' '列進報告 ①' '不從別處反推'; do has "$INTAKE" "$k" "intake 段"; done

# --- Scenario：開殼失敗不寫 workplan（反例） ---
for k in '不改寫 workplan' '已開與沒開' '沒掛進 workplan'; do has "$INTAKE" "$k" "intake 段"; done

# --- Scenario：intake 殼只拆成子 change（正例）／不開第二張主 change（反例） ---
has "$INTAKE" 'intake：總說明卡' "intake 段"

# --- Scenario：explore 與 work-split 分流指向 lead（正例） ---
SPL="$FX/splitting"; awk '/^## Splitting a big card$/{f=1;next} /^## /{f=0} f' "$EXPLORE" > "$SPL"
WHEN="$FX/when"; awk '/^## 什麼時候拆$/{f=1;next} /^## /{f=0} f' "$SPLIT" > "$WHEN"
for f in "$SPL" "$WHEN"; do
  has "$f" '大功能 intake' "分流句"
  has "$f" 'skills/lead/SKILL.md' "分流句"
done
for k in 'intake：總說明卡' '只拆成子 change' '不開第二張主 change'; do has "$SPL" "$k" "explore 分流句"; done
# R2.5（D18）：多出的 PR 走不帶建議的 decision gate；work-split 不把 intake 殼排除在拆子 change 的判斷外
has "$SPL" '不帶 `建議:` 的 decision gate' "explore 分流句"
has "$INTAKE" '不帶 `建議:` 的 decision gate' "intake 段"
has "$WHEN" '仍照下面判斷要不要拆成子 change' "work-split 分流句"
! grep -qF '下面講的是單一需求的卡' "$WHEN" || fail "work-split 不能把 intake 殼排除在 D5 判斷外"

# --- Scenario：匯出檔帶版本（正例）／不讀線上正本（反例）（D20） ---
for k in '唯讀 export' 'format markdown' '<章節>.r<rev>.<YYYYMMDD-HHMM>.md' 'multi-rev' 'source URL' 'revision' '匯出時間' '一律讀附件'; do
  has "$INTAKE" "$k" "intake 段"
done
printf '%s\n' "$S4" | grep -qF -- '--attach' || fail "第 4 步要用 opsx new --attach 把匯出檔帶進總說明卡"
printf '%s\n' "$S3" | grep -qF '附件路徑與版本' || fail "第 3 步要寫各殼 ## 來源 寫附件路徑與版本"
has "$WHEN" 'attachments/' "work-split 分流句"

# --- 邏輯表 r3（D21–D24） ---
printf '%s\n' "$S4" | grep -qF '算已開，重跑不再對它跑 `opsx new`' || fail "第 4 步：殼已建但沒掛進 workplan 要算已開（D21）"
printf '%s\n' "$S4" | grep -qF '已開但沒掛進 workplan' || fail "第 4 步：要列進報告 ① 的已開但沒掛進 workplan（D21）"
printf '%s\n' "$S5" | grep -qF '對上才進第 6 步' || fail "第 5 步：依賴對上才進第 6 步（D22）"
printf '%s\n' "$S5" | grep -qF '改不對就停下、列進報告 ①' || fail "第 5 步：依賴改不對要停下（D22）"
has "$INTAKE" '不被併進別張卡' "intake 段（D33）"
# lead 不再蓋章、不判重複（職責 6）：intake 段不能叫 lead 去重時蓋章，殼的保護在 explore 第 1 步
! grep -qF '蓋章' "$INTAKE" || fail "intake 段不能再寫蓋章（職責 6 已不蓋章）"
has "$INTAKE" 'explore 第 1 步' "intake 段（殼不被併掉靠 explore 第 1 步）"
has "$INTAKE" '照職責 6 併進這張殼' "intake 段（D33）"
! grep -qF '只蓋章、不併卡' "$INTAKE" || fail "intake 段不能擋住別張新卡併進 intake 殼（D33）"
has "$INTAKE" '最後一張要做的殼合併後才歸檔' "intake 段（D36）"
has "$INTAKE" '把舊卡併進殼' "intake 段（D35）"

# --- 邏輯表 r4（D26、D27、D29） ---
printf '%s\n' "$S4" | grep -qF '總說明卡也一樣比對印出的 slug' || fail "第 4 步：總說明卡也要比對 slug（D26）"
printf '%s\n' "$S4" | grep -qF '沒有 `openspec/workplan.yaml` 就停下' || fail "第 4 步：沒有 workplan 要停下（D27）"
has "$SPL" '選項也不標 `(Recommended)`' "explore 分流句（D29）"
has "$INTAKE" '選項也不標 `(Recommended)`' "intake 段（D29）"

# --- 邏輯表 r5（D31、D32、D34） ---
printf '%s\n' "$S4" | grep -qF '改名開出的卡不自己刪' || fail "第 4 步：改名開出的卡不自己刪（D31）"
has "$INTAKE" '照第 4、5、6 步加殼並派' "intake 段（D32）"
printf '%s\n' "$S4" | grep -qF '總說明卡的 `## 來源` 第一行也寫 `intake：總說明卡 <自己的卡名>`' || fail "第 4 步：總說明卡要帶記號（D34）"
has "$INTAKE" '`## 來源` 第一行是 `intake：總說明卡`' "intake 段去重（D34）"
echo ok
