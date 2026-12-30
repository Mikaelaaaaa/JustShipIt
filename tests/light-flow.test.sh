#!/usr/bin/env bash
# 依 kind 減輕流程：router 跳過 grill、continue.md 的 Light flow 段、grill / propose / review 的文字契約。
# 只證明規則寫在對的地方且沒被反向改寫；agent 守不守由 eval 驗。驗收：openspec/changes/kind-light-flow/specs/light-flow/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$(dirname "$2")")/$(basename "$2")"; }
assert_not_fixed() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $(basename "$2")"; }
bash_fn() { ( source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/stage.sh"; "$@" ); }

# --- 1.1 chore 與 bug-fix 待決非空也不經 grill；其他 kind 照舊 ---
R="$(mk_repo light)"
mk_card() { # mk_card <slug> <kind>
  local d="$R/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\nkind: %s\n' "$2" > "$d/.openspec.yaml"
  printf '## 已知\n- x\n\n## 待決\n- 要不要 A？\n\n## 不做\n' > "$d/explore.md"
}
mk_card c-chore chore; mk_card c-bug bug-fix; mk_card c-dev dev; mk_card c-ops ops
assert_eq "$(bash_fn stage_name "$R" c-chore)" propose "chore 有待決 → propose"
assert_eq "$(bash_fn stage_name "$R" c-bug)" propose "bug-fix 有待決 → propose"
assert_eq "$(bash_fn stage_name "$R" c-dev)" grill "dev 有待決 → grill"
assert_eq "$(bash_fn stage_name "$R" c-ops)" grill "ops 有待決 → grill"

# --- explore 之後的下一站：spec Examples 七列，待決空的非 chore／bug-fix 也進 grill ---
mk_empty() { # mk_empty <slug> <kind>：待決段只有空白與註解
  mk_card "$1" "$2"
  printf '## 已知\n- x\n\n## 待決\n<!-- 無 -->\n\n## 不做\n- y\n' > "$R/openspec/changes/$1/explore.md"
}
mk_empty e-chore chore; mk_empty e-dev dev; mk_empty e-perf perf; mk_empty e-bug bug-fix
while IFS='|' read -r slug want; do
  assert_eq "$(bash_fn stage_name "$R" "$slug")" "$want" "explore 之後 [$slug]"
done <<'TABLE'
c-chore|propose
c-bug|propose
c-dev|grill
c-ops|grill
e-dev|grill
e-chore|propose
e-perf|grill
e-bug|propose
TABLE
mk_empty e-grilled dev; printf '# grill\n' > "$R/openspec/changes/e-grilled/grill.md"
assert_eq "$(bash_fn stage_name "$R" e-grilled)" propose "已有 grill.md 不再進 grill"
# 有 grill.md：待決裡有標明等哪個 gate 的題才回 grill，答過留著的題不算
mk_card c-left dev; printf '# grill\n' > "$R/openspec/changes/c-left/grill.md"
assert_eq "$(bash_fn stage_name "$R" c-left)" propose "有 grill.md、待決留著答過的題 → propose"
printf '## 已知\n- x\n\n## 待決\n- 要不要 B？\n  - waits on gate: g1\n\n## 不做\n' > "$R/openspec/changes/c-left/explore.md"
assert_eq "$(bash_fn stage_name "$R" c-left)" grill "有 grill.md、待決有 waits on gate → grill"
# 沒 grill.md、有 proposal.md：待決空留在 propose，待決非空進 grill
mk_empty e-legacy dev; printf '# proposal\n' > "$R/openspec/changes/e-legacy/proposal.md"
assert_eq "$(bash_fn stage_name "$R" e-legacy)" propose "有 proposal.md、待決空 → propose"
mk_card c-legacy dev; printf '# proposal\n' > "$R/openspec/changes/c-legacy/proposal.md"
assert_eq "$(bash_fn stage_name "$R" c-legacy)" grill "有 proposal.md、待決非空 → grill"

CONT="$OPSX_ROOT/references/continue.md"
GRILL="$OPSX_ROOT/skills/grill/SKILL.md"
PROP="$OPSX_ROOT/skills/propose/SKILL.md"
REV="$OPSX_ROOT/skills/review/SKILL.md"
for f in "$CONT" "$GRILL" "$PROP" "$REV"; do assert_file "$f"; done
section() { awk -v h="## $1" 'index($0,h)==1{on=1;print;next} /^## /{on=0} on' "$2"; }

# --- 1.2 grill 與 propose 的文字；continue.md 的 explore 兩列 ---
assert_fixed '| explore | `/opsx-workflow:grill <slug>` | kind is not chore or bug-fix, whether 待決 is empty or not' "$CONT"
assert_fixed '| explore | `/opsx-workflow:propose <slug>` | kind is chore or bug-fix |' "$CONT"
assert_fixed 'kind is chore or bug-fix' "$GRILL"
assert_fixed 'kind is chore or bug-fix' "$PROP"
assert_fixed '假設' "$PROP"
assert_fixed 'The exception is a card whose kind is chore or bug-fix' "$PROP"

# --- 2.1 continue.md 的 Light flow 段 ---
section "Light flow" "$CONT" > "$FX/sec-light"; [ -s "$FX/sec-light" ] || fail "continue.md has no '## Light flow' section"
assert_fixed 'tasks.md has at most 3 tasks' "$FX/sec-light"
assert_fixed 'first path component' "$FX/sec-light"
assert_fixed 'test paths' "$FX/sec-light"
assert_fixed 'Only kind chore or bug-fix' "$FX/sec-light"
assert_fixed 'Consider never blocks the flow' "$FX/sec-light"
assert_fixed 'The user marks each item when they review the MR, and only the merge waits for that.' "$FX/sec-light"

# --- board-driven-automation/subs/docs-lead-reflect-text specs/light-flow：README reviewer 那條寫明小卡例外 ---
# 兩份 README 是同一首頁的兩種語言，各自要寫明小卡例外；印出問題，沒問題時不印。
readme_rev_problem() { # <file> <那一條的開頭> <小卡例外的字樣>...
  local f="$1" line phrase; line="$(grep -F -- "$2" "$f")"
  [ -n "$line" ] || { echo "$(basename "$f") 找不到 reviewer 那一條（$2）"; return; }
  shift 2
  for phrase in "$@"; do
    case "$line" in *"$phrase"*) ;; *) echo "$(basename "$f") 的 reviewer 那一條沒寫小卡例外（${phrase}）" ;; esac
  done
  case "$line" in *'對抗式審查平行跑，範圍內的問題退回 apply'*) echo "$(basename "$f") 的 reviewer 那一條還是舊句" ;; esac
}
while IFS='|' read -r file head merged noadv; do
  p="$(readme_rev_problem "$OPSX_ROOT/$file" "$head" "$merged" "$noadv")"
  [ -z "$p" ] || fail "$p"
done <<'TABLE'
README.md|**Three reviewers.**|one merged reviewer|no adversarial review
README.zh-TW.md|**三個 reviewer。**|只用一個合併版 reviewer|不做挑毛病的 review
TABLE
# 反例：拿掉小卡例外字樣、或整條不見，檢查要報出那個檔名
mkdir -p "$FX/readme-neg" "$FX/readme-gone"
printf '%s\n' '- **Three reviewers.** A spec-conformance reviewer, a code-quality reviewer, and an adversarial reviewer run in parallel.' > "$FX/readme-neg/README.md"
printf '%s\n' '- **三個 reviewer。** 一個看有沒有照 spec 做，一個看程式品質，一個專門挑毛病，三個同時跑。' > "$FX/readme-neg/README.zh-TW.md"
printf '%s\n' '- 其他功能' > "$FX/readme-gone/README.zh-TW.md"
case "$(readme_rev_problem "$FX/readme-neg/README.md" '**Three reviewers.**' 'one merged reviewer')" in
  *README.md*沒寫小卡例外*) ;; *) fail "README.md 少了 one merged reviewer 卻沒報" ;; esac
case "$(readme_rev_problem "$FX/readme-neg/README.zh-TW.md" '**三個 reviewer。**' '只用一個合併版 reviewer')" in
  *README.zh-TW.md*沒寫小卡例外*) ;; *) fail "README.zh-TW.md 少了 只用一個合併版 reviewer 卻沒報" ;; esac
case "$(readme_rev_problem "$FX/readme-gone/README.zh-TW.md" '**三個 reviewer。**' '只用一個合併版 reviewer')" in
  *README.zh-TW.md*找不到\ reviewer\ 那一條*) ;; *) fail "reviewer 那一條整條不見卻沒報找不到" ;; esac
# 反例：只拿掉「不跑對抗式審查」那半句；那一條含小卡例外卻還留著舊句
mkdir -p "$FX/readme-half" "$FX/readme-old"
printf '%s\n' '- **Three reviewers.** Three reviewers run in parallel. Small chore and bug-fix cards get one merged reviewer.' > "$FX/readme-half/README.md"
printf '%s\n' '- **三個 reviewer。** 三個同時跑。小的 chore 和 bug-fix 卡只用一個合併版 reviewer。' > "$FX/readme-half/README.zh-TW.md"
printf '%s\n' '- **三個 reviewer。** 對抗式審查平行跑，範圍內的問題退回 apply。小卡只用一個合併版 reviewer，不做挑毛病的 review。' > "$FX/readme-old/README.zh-TW.md"
case "$(readme_rev_problem "$FX/readme-half/README.md" '**Three reviewers.**' 'one merged reviewer' 'no adversarial review')" in
  *README.md*沒寫小卡例外*no\ adversarial\ review*) ;; *) fail "README.md 少了 no adversarial review 卻沒報" ;; esac
case "$(readme_rev_problem "$FX/readme-half/README.zh-TW.md" '**三個 reviewer。**' '只用一個合併版 reviewer' '不做挑毛病的 review')" in
  *README.zh-TW.md*沒寫小卡例外*不做挑毛病的\ review*) ;; *) fail "README.zh-TW.md 少了 不做挑毛病的 review 卻沒報" ;; esac
case "$(readme_rev_problem "$FX/readme-old/README.zh-TW.md" '**三個 reviewer。**' '只用一個合併版 reviewer' '不做挑毛病的 review')" in
  *README.zh-TW.md*還是舊句*) ;; *) fail "README.zh-TW.md 那一條還是舊句卻沒報" ;; esac

# --- 2.2 小卡只一個合併 reviewer，其他卡三個 ---
assert_fixed 'one merged reviewer' "$REV"
assert_fixed '../../references/continue.md' "$REV"
assert_fixed 'Light flow' "$REV"
assert_not_fixed 'Three agents every time;' "$REV"
assert_fixed 'Three agents every time except a small card' "$REV"

# --- 2.3 只 review 一次、Consider 不開 gate ---
assert_fixed '# Review · <slug> · 第 1 輪 · <date> · <commit>' "$REV"
section "Step 0" "$REV" > "$FX/sec-step0"; [ -s "$FX/sec-step0" ] || fail "review has no '## Step 0' section"
assert_fixed 'A card is reviewed once.' "$FX/sec-step0"
assert_fixed 'Spawn no reviewer' "$FX/sec-step0"
assert_fixed '**Review runs once.**' "$FX/sec-light"
assert_not_fixed 'two rounds' "$FX/sec-light"
assert_fixed 'Consider never opens a gate' "$REV"

# --- review 回歸：之後的確認保留 pr 附加的 ## MR ---
awk 'index($0,"## Step 5")==1{on=1;print;next} /^## (Step|Guardrails)/{on=0} on' "$REV" > "$FX/sec-step5"; [ -s "$FX/sec-step5" ] || fail "review has no '## Step 5' section"
assert_fixed 'above all an existing `## MR` section' "$FX/sec-step5"
assert_fixed 'Consider never opens a gate' "$CONT"

# --- review-fix-in-scope：範圍內退回 apply，修完只確認不重審 ---
assert_fixed 'confirm pass' "$FX/sec-step0"
assert_fixed '待修（範圍內）' "$FX/sec-step0"
assert_fixed '| review | `/opsx-workflow:apply <slug>` | `待修（範圍內）` has items |' "$CONT"
assert_fixed '| review | `/opsx-workflow:pr <slug>` | no `待修（範圍內）` item left open (Consider does not count) |' "$CONT"
assert_fixed '確認: <sha>' "$FX/sec-light"
assert_not_fixed 'a gate lists the Bug and Must-fix items still open' "$CONT"
# report.md 在、沒有 MR，但 review 退回的 R task 還沒勾 → apply，不是 pr
mk_card c-back dev
printf '## 1. x\n\n- [x] 1.1 a\n\n## R1. review 退回\n\n- [ ] R1.1 b\n' > "$R/openspec/changes/c-back/tasks.md"
printf '# Review · c-back · 第 1 輪\n### 待修（範圍內）\n- a.sh:1 x\n' > "$R/openspec/changes/c-back/report.md"
assert_eq "$(bash_fn stage_name "$R" c-back)" apply "report 在且 R task 未勾 → apply"
printf '## 1. x\n\n- [x] 1.1 a\n\n## R1. review 退回\n\n- [x] R1.1 b\n' > "$R/openspec/changes/c-back/tasks.md"
assert_eq "$(bash_fn stage_name "$R" c-back)" pr "report 在且 task 全勾 → pr"
