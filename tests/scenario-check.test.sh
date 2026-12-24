#!/usr/bin/env bash
# opsx scenario-check <卡>：delta 的 MODIFIED 比主規格少掉的 scenario。驗收：specs/archive-scenario-drop-check「scenario 比對是 archive skill 與協調者共用的子指令」。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
A="$(mk_repo a)"; cd "$A" || fail "cd"
C="$A/openspec/changes/c"; OUT="$FX/out"; ERR="$FX/err"
main_spec() { mkdir -p "$A/openspec/specs/cap"; printf '%b' "$1" > "$A/openspec/specs/cap/spec.md"; }
delta() { rm -rf "$C"; mkdir -p "$C/specs/cap"; printf '%b' "$1" > "$C/specs/cap/spec.md"; }
check() { opsx scenario-check c > "$OUT" 2> "$ERR"; }
MAIN_R='## Requirements\n\n### Requirement: R\nR 的內容\n\n#### Scenario: A\n- **WHEN** a\n\n#### Scenario: B\n- **WHEN** b\n'

# --- 少 scenario 時印出來（正例）---
main_spec "$MAIN_R"
delta '## MODIFIED Requirements\n\n### Requirement: R\nR 的新內容\n\n#### Scenario: A\n- **WHEN** a\n'
check; assert_eq "$?" 1 "少 scenario 退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" '"R" 少了 scenario "B"' "少 scenario 印一行"

# --- 改名的 requirement 照新名比（正例）---
main_spec '## Requirements\n\n### Requirement: 舊\n\n#### Scenario: A\n- **WHEN** a\n\n#### Scenario: B\n- **WHEN** b\n'
delta '## RENAMED Requirements\n\n- FROM: `### Requirement: 舊`\n- TO: `### Requirement: 新`\n\n## MODIFIED Requirements\n\n### Requirement: 新\n新的內容\n\n#### Scenario: A\n- **WHEN** a\n'
check; assert_eq "$?" 1 "改名後少 scenario 退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" '"新" 少了 scenario "B"' "照新名比、不印找不到"
# RENAMED 寫在 MODIFIED 後面也照樣對得上；沒有反引號的寫法也認得
delta '## MODIFIED Requirements\n\n### Requirement: 新\n\n#### Scenario: A\n#### Scenario: B\n\n## RENAMED Requirements\n\n- FROM: ### Requirement: 舊\n- TO: ### Requirement: 新\n'
check; assert_eq "$?" 0 "RENAMED 在後面、scenario 齊：$(cat "$OUT")"

# --- 沒少就不印（反例）---
main_spec "$MAIN_R"
delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n- **WHEN** a\n\n#### Scenario: B\n- **WHEN** b\n\n#### Scenario: C\n- **WHEN** c\n'
check; assert_eq "$?" 0 "沒少退出 0：$(cat "$OUT")$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "" "沒少不印"
# ADDED、REMOVED 段的同名 requirement 不比；圍起來的範例裡的 Requirement 不算
delta '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n\n## REMOVED Requirements\n\n### Requirement: X\n'
check; assert_eq "$?" 0 "ADDED、REMOVED 不比：$(cat "$OUT")"
delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n範例：\n```\n### Requirement: R\n#### Scenario: Z\n```\n'
check; assert_eq "$?" 0 "範例裡的標題不算：$(cat "$OUT")"
# 沒有 delta specs：不印、退出 0
rm -rf "$C"; mkdir -p "$C"
check; assert_eq "$?" 0 "沒有 delta specs：$(cat "$ERR")"; assert_eq "$(cat "$OUT")" ""
# 新的 capability 只有 ADDED：主規格不在也沒事
rm -rf "$C"; mkdir -p "$C/specs/newcap"; printf '## ADDED Requirements\n\n### Requirement: N\n\n#### Scenario: A\n' > "$C/specs/newcap/spec.md"
check; assert_eq "$?" 0 "只有 ADDED 的新 capability：$(cat "$ERR")"

# --- 子 change 的 delta spec 也比（spec-card-archive-mechanisms/subs/check-scenario-drop）---
sub_delta() { rm -rf "$C"; mkdir -p "$C/subs/sub1/specs/cap"; printf '%b' "$1" > "$C/subs/sub1/specs/cap/spec.md"; }
# 正例：子 change 的 MODIFIED 少了 scenario
main_spec "$MAIN_R"
sub_delta '## MODIFIED Requirements\n\n### Requirement: R\nR 的新內容\n\n#### Scenario: A\n- **WHEN** a\n'
check; assert_eq "$?" 1 "子 change 少 scenario 退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" '"R" 少了 scenario "B"' "子 change 少 scenario 印一行"
# 主殼 specs/ 是子殼規格的聯集（propose 複製過去）：同一行只印一次
mkdir -p "$C/specs/cap"; cp "$C/subs/sub1/specs/cap/spec.md" "$C/specs/cap/spec.md"
check; assert_eq "$(cat "$OUT")" '"R" 少了 scenario "B"' "主殼與子殼同一份規格只印一次"
# 反例：子 change 沒少
sub_delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n- **WHEN** a\n\n#### Scenario: B\n- **WHEN** b\n'
check; assert_eq "$?" 0 "子 change 沒少退出 0：$(cat "$OUT")$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "" "子 change 沒少不印"
# 一個子 change ADDED 新 capability、另一個 MODIFIED 同一個：主規格不在，拿 ADDED 的那份比
add_modify() {
  rm -rf "$C"; mkdir -p "$C/subs/sub1/specs/newcap" "$C/subs/sub2/specs/newcap"
  printf '## ADDED Requirements\n\n### Requirement: N\n\n#### Scenario: A\n#### Scenario: B\n' > "$C/subs/sub1/specs/newcap/spec.md"
  printf '%b' "$1" > "$C/subs/sub2/specs/newcap/spec.md"
}
add_modify '## MODIFIED Requirements\n\n### Requirement: N\n\n#### Scenario: A\n'
check; assert_eq "$?" 1 "ADDED＋MODIFIED 少 scenario 退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" '"N" 少了 scenario "B"' "ADDED＋MODIFIED 少 scenario 印一行"
add_modify '## MODIFIED Requirements\n\n### Requirement: N\n\n#### Scenario: A\n#### Scenario: B\n'
check; assert_eq "$?" 0 "ADDED＋MODIFIED 沒少退出 0：$(cat "$OUT")$(cat "$ERR")"

# --- MODIFIED 的 requirement 在主規格找不到：印出來、退出 1 ---
main_spec "$MAIN_R"
delta '## MODIFIED Requirements\n\n### Requirement: 沒這條\n\n#### Scenario: A\n'
check; assert_eq "$?" 1 "找不到要退出 1"
assert_eq "$(cat "$OUT")" '"沒這條" 在主規格 cap 找不到，沒比 scenario' "找不到印一行"

# --- 讀不了規格：退出 2，stderr 寫哪個檔 ---
delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
rm -f "$A/openspec/specs/cap/spec.md"
check; assert_eq "$?" 2 "主規格不在要退出 2：$(cat "$OUT")"
assert_grep 'openspec/specs/cap/spec.md' "$ERR"; assert_eq "$(cat "$OUT")" "" "讀不了 stdout 不印"
printf '\377\n' > "$A/openspec/specs/cap/spec.md"
check; assert_eq "$?" 2 "主規格不是 UTF-8 要退出 2"
check_none() { opsx scenario-check nope > "$OUT" 2> "$ERR"; }
check_none; assert_eq "$?" 2 "沒有這張卡要退出 2"; assert_grep '沒有這張卡' "$ERR"
out="$(opsx scenario-check 2>&1)"; [ $? -eq 2 ] || fail "沒給卡要退出 2：$out"
echo ok
