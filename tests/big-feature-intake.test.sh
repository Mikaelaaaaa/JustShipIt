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
for k in 'opsx new --name' '-2' '總說明卡' '不掛成 PR'; do has "$INTAKE" "$k" "intake 段"; done
NEW="$(grep -nF 'opsx new --name' "$INTAKE" | head -1 | cut -d: -f1)"
WP="$(grep -nF '改寫 workplan' "$INTAKE" | head -1 | cut -d: -f1)"
[ -n "$WP" ] || fail "intake 段沒有「改寫 workplan」"
[ "$NEW" -le "$WP" ] || fail "opsx new 開殼（第 $NEW 行）要寫在改寫 workplan（第 $WP 行）之前"

# --- Scenario：沒有先寫 workplan 的順序、不碰 current_milestone（反例） ---
! grep -qF '先寫 workplan 再開殼' "$INTAKE" || fail "intake 段不能叫人先寫 workplan 再開殼"
has "$INTAKE" '不設、不改 `current_milestone`' "intake 段"

# --- Scenario Outline：初始需求六段（正例） ---
for k in '## 來源' '## 原始需求' '## 驗收' '## 依賴' '## 範圍外' '## 已知待確認'; do has "$INTAKE" "\`$k\`" "intake 段"; done
# --- Scenario：不要求固定來源格式（反例） ---
has "$INTAKE" '不綁需求來源的格式' "intake 段"

# --- Scenario：第一批由協調者派（正例） ---
for k in '第一批' 'opsx dispatch' '--queue'; do has "$INTAKE" "$k" "intake 段"; done
D10="$(grep -E '^10\. ' "$LEAD")"
printf '%s\n' "$D10" | grep -qF '大功能 intake' || fail "職責 10 要提到大功能 intake 的例外"
printf '%s\n' "$D10" | grep -qF 'P2' || fail "職責 10 的例外要說是 P2 殼"

# --- Scenario：後面批次不自動派（反例） ---
has "$INTAKE" '後面批次' "intake 段"
! grep -qF 'opsx priority' "$INTAKE" || fail "intake 段不能叫協調者跑 opsx priority 升級"

# --- Scenario：讀不到來源就列進報告 ①（正例）／不反推（反例） ---
for k in '讀不到' '列進報告 ①' '不從別處反推'; do has "$INTAKE" "$k" "intake 段"; done

# --- Scenario：開殼失敗不寫 workplan（反例） ---
for k in '不改寫 workplan' '已開與沒開'; do has "$INTAKE" "$k" "intake 段"; done

# --- Scenario：explore 與 work-split 分流指向 lead（正例） ---
SPL="$FX/splitting"; awk '/^## Splitting a big card$/{f=1;next} /^## /{f=0} f' "$EXPLORE" > "$SPL"
WHEN="$FX/when"; awk '/^## 什麼時候拆$/{f=1;next} /^## /{f=0} f' "$SPLIT" > "$WHEN"
for f in "$SPL" "$WHEN"; do
  has "$f" '大功能 intake' "分流句"
  has "$f" 'skills/lead/SKILL.md' "分流句"
done
echo ok
