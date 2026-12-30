#!/usr/bin/env bash
# mr: none 卡的逐子句出處與衝突比對：opsx check 對 delta 規格每個子句與每個新需求印缺項。
# 驗收：openspec/changes/apply-spec-only-clause-check/specs/spec-only-clause-check/spec.md
# 「mr: none 卡每個子句都要有出處」「子句引用的行要存在」「新需求要寫衝突比對」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

R="$(mk_repo specco)"; cd "$R"; git branch main
mk_change "$R" c
C="$R/openspec/changes/c"
# 只驗這項檢查，不驗 Gherkin
printf 'schema: opsx\ncreated: 2026-12-30\nkind: dev\nspec_format: when-then\n' > "$C/.openspec.yaml"
wp() { # <mr 欄位行，空字串就不寫>
  { printf 'features:\n  - name: f\n    prs:\n      - name: c\n        branch: feat/c/mikaela\n        status: pending\n'
    [ -z "$1" ] || printf '        %s\n' "$1"
    printf '        changes:\n          - name: c\n            status: pending\n'
  } > "$R/openspec/workplan.yaml"
}
wp "mr: none"

# 子句引用的程式與斷言：SKILL.md 40 行、測試 10 行
mkdir -p "$R/skills/logic-map" "$R/tests"
seq 1 40 > "$R/skills/logic-map/SKILL.md"
seq 1 10 > "$R/tests/logic-map-skill.test.sh"

mkdir -p "$R/openspec/specs/logic-map" "$C/specs/logic-map"
printf '## Purpose\nx\n\n## Requirements\n\n### Requirement: 只讀程式碼\nx SHALL y\n\n#### Scenario: a\n- **WHEN** a\n- **THEN** b\n\n### Requirement: 輸出格式\nx SHALL z\n\n#### Scenario: b\n- **WHEN** a\n- **THEN** b\n\n### Requirement: 條件表\nx SHALL w\n\n#### Scenario: c\n- **WHEN** a\n- **THEN** b\n' > "$R/openspec/specs/logic-map/spec.md"

# 來源卡 logic-map-spec-title-stale 被 review 退回前的 delta：AND 子句沒有斷言
RULE='logic-map skill SHALL 輸出標題 `# PR Review｜<MR 編號> <一句話>（<分支名>）`，沒開 MR 時是已知缺口 → 卡 logic-map-mr-number-source。'
W1='讀 `skills/logic-map/SKILL.md` 的 Output template'
T1='標題行是 `# PR Review｜<MR 編號> <一句話>（<分支名>）`'
A1='MR 編號取自 report.md 的 `## MR` 網址：GitLab 寫 `!<iid>`，GitHub 寫 `#<number>`'
G2='這條分支還沒開 MR'
W2='讀 `skills/logic-map/SKILL.md` 的標題規則'
T2='規則寫明省略 MR 編號和它後面的空格'
{
  printf '## MODIFIED Requirements\n\n### Requirement: 輸出格式\n%s\n\n' "$RULE"
  printf '#### Scenario: 標題帶 MR 編號（正例）\n- **WHEN** %s\n- **THEN** %s\n- **AND** %s\n\n' "$W1" "$T1" "$A1"
  printf '#### Scenario: 沒開 MR 不寫編號（反例）\n- **GIVEN** %s\n- **WHEN** %s\n- **THEN** %s\n' "$G2" "$W2" "$T2"
} > "$C/specs/logic-map/spec.md"

OK='程式 skills/logic-map/SKILL.md:37 · 斷言 tests/logic-map-skill.test.sh:5'
# tasks.md：每個子句一行；第一個參數是 AND 子句那一行的寫法（none 就不寫），第二個是衝突比對那一行（none 就不寫）
tasks() { # <A1 的尾巴|none> <衝突比對那一行|none> [W2 的尾巴]
  { printf '## 1. x\n\n- [x] 1.1 改 delta 規格\n  - 驗收：s\n  - 測試：無 · 規格\n'
    printf '  - 子句：%s → %s\n' "$RULE" "$OK" "$W1" "$OK" "$T1" "$OK" "$G2" "$OK" "$T2" "$OK"
    [ "$1" = none ] || printf '  - 子句：%s → %s\n' "$A1" "$1"
    [ "${3:-$OK}" = none ] || printf '  - 子句：%s → %s\n' "$W2" "${3:-$OK}"
    [ "$2" = none ] || printf '  - %s\n' "$2"
  } > "$C/tasks.md"
}
FULL='衝突比對：輸出格式：只讀程式碼、條件表'
# 只看這項檢查印的行：opsx check 其他檢查的行不算
chk() { opsx check c 2>&1 | grep -E '^tasks\.md (子句|衝突比對)' || true; }
count() { # <輸出> <子句原文>：輸出裡提到這個子句的行數
  printf '%s' "$1" | grep -cF -- "$2" || true
}

# --- Scenario：每個子句都有程式與斷言時不印（正例）---
tasks "$OK" "$FULL"
assert_eq "$(chk)" "" "每個子句都有程式與斷言、衝突比對列齊時不印"

# --- Scenario Outline：子句缺斷言時印一行（一般場景）---
tasks '程式 skills/logic-map/SKILL.md:37' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" "$A1")" 1 "只有程式、沒有斷言印一行：$out"
printf '%s' "$out" | grep -F "$A1" | grep -qF '缺斷言' || fail "只有程式的那一行要說缺斷言：$out"
tasks '斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" "$A1")" 1 "只有斷言、沒有程式印一行：$out"
printf '%s' "$out" | grep -F "$A1" | grep -qF '缺程式' || fail "只有斷言的那一行要說缺程式：$out"
tasks '已知缺口 → 卡 logic-map-mr-number-source' "$FULL"; out="$(chk)"
assert_eq "$out" "" "寫成已知缺口 → 卡不印"
# 已知缺口後面沒寫卡名不算
tasks '已知缺口 → 卡' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" "$A1")" 1 "已知缺口沒寫卡名要印：$out"
tasks "$OK" "$FULL" none; out="$(chk)"
assert_eq "$(count "$out" "$W2")" 1 "沒有這一行印一行：$out"
printf '%s' "$out" | grep -F "$W2" | grep -qF 'specs/logic-map/spec.md:' || fail "缺項要指出 delta 規格的位置：$out"
assert_eq "$(printf '%s\n' "$out" | grep -c .)" 1 "其他子句都有出處時只印這一行：$out"

# --- Scenario Outline 邊界場景：來源卡實際漏掉的 AND 子句 ---
tasks none "$FULL"; out="$(chk)"
assert_eq "$(count "$out" "$A1")" 1 "來源卡的 AND 子句沒有子句行要印一行：$out"
printf '%s' "$out" | grep -F "$A1" | grep -qF '子句：' || fail "缺項要說缺「子句：」行：$out"

# 規則句本身也是子句
tasks "$OK" "$FULL"; sed 's/^  - 子句：logic-map skill SHALL.*$//' "$C/tasks.md" > "$FX/t"; cp "$FX/t" "$C/tasks.md"
out="$(chk)"; assert_eq "$(count "$out" "$RULE")" 1 "規則句沒有子句行要印：$out"

# --- Scenario：不是 mr: none 的卡不檢查（反例）---
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：s\n  - 測試：無 · 規格\n' > "$C/tasks.md"
wp ""
assert_eq "$(chk)" "" "沒有 mr 欄位的卡不檢查"
wp "mr: none"
out="$(chk)"; [ -n "$out" ] || fail "同一份 tasks.md 換成 mr: none 要印缺項"

# --- Scenario：還有 task 沒勾時不檢查（反例）---
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：s\n  - 測試：無 · 規格\n- [ ] 1.2 b\n  - 驗收：s\n  - 測試：無 · 規格\n' > "$C/tasks.md"
assert_eq "$(chk)" "" "還有 task 沒勾時不檢查"
# 縮排的子 task 沒勾也算沒勾
printf '## 1. x\n\n- [x] 1.1 a\n  - [ ] 1.1.1 b\n' > "$C/tasks.md"
assert_eq "$(chk)" "" "縮排的 task 沒勾也不檢查"

# --- Scenario：引用的行都在時不印（正例）---
tasks "$OK" "$FULL"
out="$(chk)"; printf '%s' "$out" | grep -qF '引用' && fail "SKILL.md:37 在 40 行內不該報引用：$out"
# 第 40 行是最後一行，也算在
tasks '程式 skills/logic-map/SKILL.md:40 · 斷言 tests/logic-map-skill.test.sh:10' "$FULL"
assert_eq "$(chk)" "" "引用最後一行不印"

# --- Scenario：引用的行不存在時印一行（反例）---
tasks '程式 nope/x.md:3 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" 'nope/x.md:3')" 1 "檔不存在要印那個路徑：$out"
tasks '程式 skills/logic-map/SKILL.md:41 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" 'skills/logic-map/SKILL.md:41')" 1 "行號超過行數要印：$out"
tasks '程式 skills/logic-map/SKILL.md:37,41 · 斷言 tests/logic-map-skill.test.sh:11' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" 'skills/logic-map/SKILL.md:37,41')" 1 "逗號列的行號有一個超過就印：$out"
assert_eq "$(count "$out" 'tests/logic-map-skill.test.sh:11')" 1 "斷言的行號超過也印：$out"
tasks '程式 skills/logic-map/SKILL.md:0 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" 'skills/logic-map/SKILL.md:0')" 1 "行號 0 不存在：$out"

# --- Scenario：衝突比對列齊時不印（正例）---
tasks "$OK" '衝突比對：輸出格式：條件表、只讀程式碼'
assert_eq "$(chk)" "" "順序不同也算列齊"

# --- Scenario：衝突比對少一條時印一行（反例）---
tasks "$OK" '衝突比對：輸出格式：條件表'; out="$(chk)"
assert_eq "$(printf '%s\n' "$out" | grep -c .)" 1 "少一條印一行：$out"
printf '%s' "$out" | grep -F '輸出格式' | grep -qF '只讀程式碼' || fail "要寫出輸出格式少比對只讀程式碼：$out"
# 名稱要整個對上：「只讀」不算列了「只讀程式碼」
tasks "$OK" '衝突比對：輸出格式：只讀、條件表'; out="$(chk)"
assert_eq "$(count "$out" '只讀程式碼')" 1 "名稱的一部分不算列了：$out"
tasks "$OK" none; out="$(chk)"
assert_eq "$(printf '%s\n' "$out" | grep -c .)" 1 "沒有衝突比對行印一行：$out"
printf '%s' "$out" | grep -qF '衝突比對：輸出格式' || fail "缺行要寫出要補的開頭：$out"

# --- Scenario：新 capability 不要求衝突比對（反例）---
NEWR='newcap SHALL 做一件事。'
mkdir -p "$C/specs/newcap"
printf '## ADDED Requirements\n\n### Requirement: 新需求\n%s\n\n#### Scenario: n（正例）\n- **WHEN** 跑新功能\n- **THEN** 印結果\n' "$NEWR" > "$C/specs/newcap/spec.md"
tasks "$OK" "$FULL"; printf '  - 子句：%s → %s\n' "$NEWR" "$OK" 跑新功能 "$OK" 印結果 "$OK" >> "$C/tasks.md"
out="$(chk)"; assert_eq "$out" "" "主規格不存在的 capability 不要求衝突比對：$out"
# 同一個 capability 有主規格時 ADDED 也要比：全部主規格需求都要列
mkdir -p "$R/openspec/specs/newcap"; printf '## Requirements\n\n### Requirement: 舊需求\nx SHALL y\n' > "$R/openspec/specs/newcap/spec.md"
out="$(chk)"; printf '%s' "$out" | grep -F '新需求' | grep -qF '衝突比對' || fail "有主規格的 ADDED 也要衝突比對：$out"
rm -rf "$R/openspec/specs/newcap" "$C/specs/newcap"

# REMOVED 段的需求不算子句、也不要求衝突比對
cp "$C/specs/logic-map/spec.md" "$FX/delta0"
printf '\n## REMOVED Requirements\n\n### Requirement: 條件表\n**Reason**: 不要了\n' >> "$C/specs/logic-map/spec.md"
tasks "$OK" '衝突比對：輸出格式：只讀程式碼'; out="$(chk)"
assert_eq "$out" "" "REMOVED 段不檢查，也不用列進衝突比對：$out"
cp "$FX/delta0" "$C/specs/logic-map/spec.md"

# --- R1.1：主規格需求名帶「、」時照樣能列 ---
SPEC0="$(cat "$R/openspec/specs/logic-map/spec.md")"
printf '\n### Requirement: 停下、依賴合了再派\nx SHALL v\n' >> "$R/openspec/specs/logic-map/spec.md"
tasks "$OK" '衝突比對：輸出格式：只讀程式碼、條件表、停下、依賴合了再派'
assert_eq "$(chk)" "" "名稱帶「、」照抄時不印"
tasks "$OK" "$FULL"; out="$(chk)"
assert_eq "$(count "$out" '少比對「停下、依賴合了再派」')" 1 "漏列帶「、」的名稱印一行、寫出完整名稱：$out"
# 只列名稱的一半不算
tasks "$OK" '衝突比對：輸出格式：只讀程式碼、條件表、停下'; out="$(chk)"
assert_eq "$(count "$out" '少比對「停下、依賴合了再派」')" 1 "只列一半不算：$out"
printf '%s\n' "$SPEC0" > "$R/openspec/specs/logic-map/spec.md"

# --- R1.2：程式與斷言用同一個寫法取路徑 ---
mkdir -p "$R/docs" "$R/app/[id]"; seq 1 5 > "$R/docs/規格.md"; seq 1 5 > "$R/app/[id]/page.tsx"
tasks '程式 `nope/x.md`:3 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" 'nope/x.md:3')" 1 "反引號包住的路徑照樣驗：$out"
tasks '程式 `skills/logic-map/SKILL.md`:37 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"
assert_eq "$(chk)" "" "反引號包住的存在路徑不印"
tasks '程式 docs/規格.md:3 · 斷言 app/[id]/page.tsx:4' "$FULL"
assert_eq "$(chk)" "" "中文與方括號路徑存在時不印"
tasks '程式 docs/規格.md:9 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
assert_eq "$(count "$out" 'docs/規格.md:9')" 1 "中文路徑行號超過要印完整路徑：$out"
tasks '程式 /etc/hosts:1 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
printf '%s' "$out" | grep -F '/etc/hosts:1' | grep -qF '不在 repo' || fail "絕對路徑要印不在 repo：$out"
tasks '程式 ../x/y.md:1 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
printf '%s' "$out" | grep -F '../x/y.md:1' | grep -qF '不在 repo' || fail "含 .. 的路徑要印不在 repo：$out"
tasks '程式 /dev/zero:1 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"; out="$(chk)"
printf '%s' "$out" | grep -qF '/dev/zero:1' || fail "/dev/zero 不讀、印不在 repo：$out"
tasks "${OK}（看板在 localhost:8791）" "$FULL"
assert_eq "$(chk)" "" "尾巴的 字:數字 不算引用"
# 標籤後面不是 路徑:行 時算缺
tasks '程式 「見上」 · 斷言 （同）' "$FULL"; out="$(chk)"
printf '%s' "$out" | grep -F "$A1" | grep -qF '缺程式' || fail "程式後面不是路徑:行要算缺程式：$out"
printf '%s' "$out" | grep -F "$A1" | grep -qF '缺斷言' || fail "斷言後面不是路徑:行要算缺斷言：$out"

# --- R1.3：規則句每一行都算；同一段文字出現幾次就要幾行 ---
DELTA0="$(cat "$C/specs/logic-map/spec.md")"
RULE2='另外 SHALL 在沒開 MR 時省略編號。'
awk -v r="$RULE" -v r2="$RULE2" '{print} index($0, r) == 1 && length($0) == length(r) {print r2}' "$C/specs/logic-map/spec.md" > "$FX/d"; cp "$FX/d" "$C/specs/logic-map/spec.md"
tasks "$OK" "$FULL"; out="$(chk)"
assert_eq "$(count "$out" "$RULE2")" 1 "規則的第二行沒有子句行要印：$out"
printf '%s\n' "$DELTA0" > "$C/specs/logic-map/spec.md"
printf '\n#### Scenario: 再一次（正例）\n- **WHEN** %s\n- **THEN** %s\n' "$W2" "$T2" >> "$C/specs/logic-map/spec.md"
tasks "$OK" "$FULL"; out="$(chk)"
assert_eq "$(count "$out" "$W2")" 1 "同一段文字出現兩次只有一行要印：$out"
printf '  - 子句：%s → %s\n  - 子句：%s → %s\n' "$W2" "$OK" "$T2" "$OK" >> "$C/tasks.md"
assert_eq "$(chk)" "" "出現兩次寫兩行就不印"
printf '%s\n' "$DELTA0" > "$C/specs/logic-map/spec.md"

# --- R1.4：RENAMED 的舊名與 REMOVED 的名不用列；子殼 tasks.md 的行也算 ---
printf '\n## RENAMED Requirements\n\n- FROM: `### Requirement: 只讀程式碼`\n- TO: `### Requirement: 只讀改動的程式碼`\n' >> "$C/specs/logic-map/spec.md"
tasks "$OK" '衝突比對：輸出格式：條件表'; out="$(chk)"
assert_eq "$out" "" "RENAMED 的舊名不用列進衝突比對：$out"
printf '%s\n' "$DELTA0" > "$C/specs/logic-map/spec.md"
mkdir -p "$C/subs/a"
tasks none "$FULL"; printf '## 1. x\n\n- [x] 1.1 a\n  - 子句：%s → %s\n' "$A1" "$OK" > "$C/subs/a/tasks.md"
assert_eq "$(chk)" "" "子句行寫在子殼 tasks.md 時不印缺出處"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/subs/a/tasks.md"
assert_eq "$(chk)" "" "子殼還有沒勾的 task 時不檢查"
rm -rf "$C/subs"

# --- R1.5：舊卡不查 ---
tasks none "$FULL"
printf 'schema: opsx\ncreated: 2026-12-29\nkind: dev\nspec_format: when-then\n' > "$C/.openspec.yaml"
assert_eq "$(chk)" "" "2026-12-30 之前建的卡不查"
printf 'schema: opsx\ncreated: 2026-12-30\nkind: dev\nspec_format: when-then\n' > "$C/.openspec.yaml"
out="$(chk)"; [ -n "$out" ] || fail "2026-12-30 建的卡要查"

# 程式在卡的 worktree：路徑相對 worktree 根，不是主 checkout
git -C "$R" add skills tests; git -C "$R" commit -q -m code
git -C "$R" checkout -q -b other
WT="$FX/wt-c"; git -C "$R" worktree add -q "$WT" feat/c/mikaela
seq 1 50 > "$WT/skills/logic-map/SKILL.md"
tasks '程式 skills/logic-map/SKILL.md:45 · 斷言 tests/logic-map-skill.test.sh:5' "$FULL"
out="$(chk)"; assert_eq "$out" "" "引用的行在卡的 worktree 裡就算在：$out"

echo "spec-only-clause-check ok"
