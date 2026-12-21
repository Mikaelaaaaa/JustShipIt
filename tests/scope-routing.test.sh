#!/usr/bin/env bash
# skill 的範圍規則：卡範圍內同一張修，範圍外開卡帶「做到 propose 就停」派工指示，範圍題不開 gate。
# 只證明規則寫在對的段落；agent 守不守由 eval 驗。對應 openspec/changes/scope-routing-skills/specs/scope-routing。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

has() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
hasnt() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $(basename "$2")"; }

APPLY="$OPSX_ROOT/skills/apply/SKILL.md"
REVIEW="$OPSX_ROOT/skills/review/SKILL.md"
GRILL="$OPSX_ROOT/skills/grill/SKILL.md"
EXPLORE="$OPSX_ROOT/skills/explore/SKILL.md"
LMAP="$OPSX_ROOT/skills/logic-map/SKILL.md"
LEAD="$OPSX_ROOT/skills/lead/SKILL.md"
PROPOSE="$OPSX_ROOT/skills/propose/SKILL.md"
CONTINUE="$OPSX_ROOT/references/continue.md"
NOTE='做到 propose 完成就停（留在待指派），不要 apply'

grep -F '| 6 |' "$APPLY" > "$FX/apply6"
grep -F -- '- **範圍外.**' "$REVIEW" > "$FX/review-oos"
MAPREF="$OPSX_ROOT/skills/pr/references/logic-map.md"
awk '/^## Handle the rows/{on=1;next} /^## /{on=0} on' "$MAPREF" > "$FX/map-rows"
grep -F 'Then scope every BUG and MUST_FIX' "$REVIEW" > "$FX/review-scope"
grep -F "outside this card's scope" "$GRILL" > "$FX/grill-oos"
grep -F "outside this card's scope" "$EXPLORE" > "$FX/explore-oos"
awk '/^## Answering questions about a map/{on=1} /^## Output template/{on=0} on' "$LMAP" > "$FX/lmap-qa"
grep -F '2. **Judge the decision gates' "$LEAD" > "$FX/lead2"
awk '/^## 怎麼問 gate/{on=1;next} /^## /{on=0} on' "$LEAD" > "$FX/lead-ask"
awk '/^### 6b\./{on=1;next} /^##/{on=0} on' "$PROPOSE" > "$FX/propose-6b"
grep -F 'binds only the work before propose' "$CONTINUE" > "$FX/expiry"
grep -F '| 5 |' "$APPLY" > "$FX/apply5"
grep -F '5c. **Logic map, once.**' "$OPSX_ROOT/skills/pr/SKILL.md" > "$FX/pr5c"
for f in apply6 review-oos map-rows review-scope grill-oos explore-oos lmap-qa lead2 lead-ask propose-6b expiry apply5 pr5c; do
  [ -s "$FX/$f" ] || fail "段落找不到：$f"
done
[ "$(wc -l < "$FX/grill-oos" | tr -d ' ')" = 1 ] || fail "grill 的範圍出口要剛好一段"
[ "$(wc -l < "$FX/explore-oos" | tr -d ' ')" = 1 ] || fail "explore 的範圍出口要剛好一段"

# --- apply 以卡範圍判開卡（正例／反例）---
has "this card's scope" "$FX/apply6"
has 'add a task' "$FX/apply6"
hasnt "outside this task's scope" "$FX/apply6"

# --- 開卡的 skill 都寫派工指示（Scenario Outline：review、apply、grill、explore）---
for f in "$FX/apply6" "$FX/review-oos" "$FX/grill-oos" "$FX/explore-oos"; do
  has 'opsx note' "$f"
  has "$NOTE" "$f"
done

# --- 四個 skill 開範圍外的卡都帶理由（map-once-at-mr specs/card-folding）---
for f in "$FX/apply6" "$FX/review-oos" "$FX/grill-oos" "$FX/explore-oos"; do
  has '--standalone "<為什麼在本卡範圍外>"' "$f"
  has '--type' "$f"
  has 'path:line' "$f"
  has 'Without `--standalone`, the content is written back into this card' "$f"
  # opsx new 不再自動併進別張卡，也就沒有「併了就不寫指示」的分支
  hasnt 'when it merged' "$f"
  hasnt '併進 <target>' "$f"
  hasnt 'opsx split-out' "$f"
done
has '--standalone "' "$OPSX_ROOT/skills/archive/SKILL.md"

# --- skill 明寫範圍不問人（Scenario Outline：review、apply、grill、explore）---
for f in "$FX/apply6" "$FX/review-scope" "$FX/grill-oos" "$FX/explore-oos"; do
  has 'never a gate option' "$f"
  has '範圍內的產品取捨' "$f"
done

# --- 範圍內的產品取捨仍開 gate（反例）---
has 'is still bucket 3' "$FX/grill-oos"

# --- 改程式前以卡打算改的東西判範圍（正例／反例）---
has 'inbox.md, explore.md or proposal.md sets out to change' "$FX/review-scope"
has 'only to findings against the implemented diff' "$FX/review-scope"

# --- pr 先判邏輯表每一列的範圍，範圍外開卡，不拿去問使用者 ---
has '（既有）' "$FX/map-rows"
has 'happens on main too, is 範圍外' "$FX/map-rows"
has 'It is not put in front of the user as a ruling.' "$FX/map-rows"
has '範圍外 rows open cards' "$FX/pr5c"
has 'unclassified items are scoped the same way' "$FX/lmap-qa"

# --- logic-map 問答標範圍外／不開卡 ---
has '範圍外，pr 會開卡' "$FX/lmap-qa"
hasnt 'opsx new' "$FX/lmap-qa"
has 'Do not write or change any file' "$FX/lmap-qa"

# --- 另開卡題在每個 repo 交協調者判斷，協調者 session 不判範圍（coordinate-answer-all-repos D5）／approval 仍不代答 ---
has '④' "$FX/lead2"
has 'never run `opsx answer` on a gate that was not handed to you' "$FX/lead2"
has '要不要另開卡／併進這張' "$FX/lead2"
hasnt '協調者判定：範圍內' "$FX/lead2"
hasnt '協調者判定：範圍外' "$FX/lead2"
hasnt 'In other repos, a gate that asks whether to open another card' "$FX/lead2"
has 'each `approval` gate waits for the user' "$FX/apply5"
hasnt 'every gate in other repos' "$FX/apply5"
has '要不要另開卡／併進這張' "$FX/apply5"
hasnt '協調者判定' "$FX/apply5"
has 'open the card by row 6' "$FX/apply5"
has '不代答' "$FX/lead-ask"

# --- 討論卡不分等級 propose 完 opsx release 放掉 pane、不開派工 gate；沒帶指示的照常接 apply ---
has '做到 propose 完成就停' "$FX/propose-6b"
has 'opsx release <name>' "$FX/propose-6b"
has 'whatever its priority' "$FX/propose-6b"
has 'open no gate asking whether to dispatch it' "$FX/propose-6b"
hasnt 'dispatch-<name>' "$FX/propose-6b"
hasnt '要派 apply 嗎' "$FX/propose-6b"
has 'A card without that note continues to apply as usual' "$FX/propose-6b"

# --- propose-stop 指示在有 tasks.md 時失效（寫在 continue.md，apply 不再自己寫）---
has '做到 propose 完成就停' "$FX/expiry"
has 'only once the card has tasks.md' "$FX/expiry"
has 'whoever invokes apply' "$FX/expiry"
has 'open no gate' "$FX/expiry"
hasnt 'still opens its gate for a P2 card' "$FX/expiry"
has 'propose step 6b runs `opsx release <name>`' "$FX/expiry"
hasnt 'binds only the work before propose' "$APPLY"

echo "scope-routing OK"
