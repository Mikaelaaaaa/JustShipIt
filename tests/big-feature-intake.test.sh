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

# --- Scenario：lead skill 有 intake 段（正例） ---
for k in '單一需求' '不先開一張大卡' '能獨立上線、要分開審' '`## split` gate'; do has "$INTAKE" "$k" "intake 段"; done

# --- Scenario：既有職責編號不變（反例） ---
grep -qF '10. **Send the inbox to explore.**' "$LEAD" || fail "職責 10 的開頭變了"
grep -qF '19. **No patrol of your own.**' "$LEAD" || fail "職責 19 的開頭變了"
! grep -qE '^20\. ' "$LEAD" || fail "intake 不該插成職責 20"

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
# R1.4：milestone 在第 5 步才寫；PR 條目原樣搬；總說明卡的自動 feature 也刪
printf '%s\n' "$S5" | grep -qF 'milestones:' || fail "第 5 步要寫新增 milestone"
printf '%s\n' "$S5" | grep -qF '`changes`' || fail "第 5 步要保留 PR 條目的 changes"
printf '%s\n' "$S5" | grep -qF '總說明卡自動掛的' || fail "第 5 步要刪總說明卡自動掛的 feature"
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

# --- Scenario：第一批由協調者派（正例） ---
for k in '第一批' 'opsx dispatch' '--queue'; do printf '%s\n' "$S6" | grep -qF -- "$k" || fail "第 6 步缺：$k"; done
# R1.5：派工指示的字面要是 coordinate 認得的記號；寫明第一批 propose 完會接著派 apply
printf '%s\n' "$S6" | grep -qF -- "$(cat "$OPSX_ROOT/bin/lib/propose-stop-note.txt")" || fail "第 6 步的派工指示要含 propose-stop-note.txt 的字面"
printf '%s\n' "$S6" | grep -qF '接著派 apply' || fail "第 6 步要寫明第一批 propose 完由 coordinate 接著派 apply"
D10="$(grep -E '^10\. ' "$LEAD")"
printf '%s\n' "$D10" | grep -qF '大功能 intake' || fail "職責 10 要提到大功能 intake 的例外"
printf '%s\n' "$D10" | grep -qF 'P2' || fail "職責 10 的例外要說是 P2 殼"

# --- Scenario：後面批次不自動派（反例） ---
printf '%s\n' "$S6" | grep -qF '後面批次' || fail "第 6 步要寫後面批次等使用者"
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
echo ok
