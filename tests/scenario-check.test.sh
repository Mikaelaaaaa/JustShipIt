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

# --- 子殼需求沒抄進主殼時印出來（Scenario Outline，正例）：先 delta 寫主殼，再 sub 寫子殼 s ---
sub() { mkdir -p "$C/subs/s/specs/cap"; printf '%b' "$1" > "$C/subs/s/specs/cap/spec.md"; }
main_spec '## Requirements\n\n### Requirement: R\n\n#### Scenario: A\n- **WHEN** a\n'
# 一般場景：ADDED 沒抄
delta '## ADDED Requirements\n\n### Requirement: 別的\n\n#### Scenario: A\n'
sub '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
check; assert_eq "$?" 1 "ADDED 沒抄退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" 'subs/s/specs/cap: "R" 沒抄進主殼 specs/cap' "ADDED 沒抄只印需求那一行"
# 一般場景：MODIFIED 少一個 scenario
delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
sub '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
check; assert_eq "$?" 1 "MODIFIED 少 scenario 退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" 'subs/s/specs/cap: "R" 的 scenario "B" 沒抄進主殼 specs/cap' "MODIFIED 少 scenario 印一行"
# 一般場景：REMOVED 沒抄
delta '## ADDED Requirements\n\n### Requirement: 別的\n\n#### Scenario: A\n'
sub '## REMOVED Requirements\n\n### Requirement: 舊\n**Reason**: x\n'
check; assert_eq "$?" 1 "REMOVED 沒抄退出 1"
assert_eq "$(cat "$OUT")" 'subs/s/specs/cap: "舊" 沒抄進主殼 specs/cap' "REMOVED 沒抄印一行"
# 一般場景：RENAMED 沒抄，印 TO 的名字
sub '## RENAMED Requirements\n\n- FROM: `### Requirement: 舊`\n- TO: `### Requirement: 新`\n'
check; assert_eq "$?" 1 "RENAMED 沒抄退出 1"
assert_eq "$(cat "$OUT")" 'subs/s/specs/cap: "新" 沒抄進主殼 specs/cap' "RENAMED 沒抄印 TO 名"
# 邊界場景：主殼有同名需求但在 MODIFIED 段
delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
sub '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
check; assert_eq "$?" 1 "段不同退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" 'subs/s/specs/cap: "R" 沒抄進主殼 specs/cap' "段不同算沒抄"
# 邊界場景：主殼整個沒有 specs/cap
rm -rf "$C"; sub '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
check; assert_eq "$?" 1 "整個 capability 沒抄退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" 'subs/s/specs/cap: "R" 沒抄進主殼 specs/cap' "整個 capability 沒抄"

# --- 子殼都抄齊就不印（反例）：四段都抄齊、scenario 內文不同、``` 區塊裡的需求 ---
ALL='## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n- **WHEN** a\n\n## REMOVED Requirements\n\n### Requirement: 舊\n\n## RENAMED Requirements\n\n- FROM: `### Requirement: 甲`\n- TO: `### Requirement: 乙`\n'
delta "$ALL"
sub "$ALL"
check; assert_eq "$?" 0 "抄齊退出 0：$(cat "$OUT")$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "" "抄齊不印"
sub '## ADDED Requirements\n\n### Requirement: R\n子殼的寫法\n\n#### Scenario: A\n- **WHEN** 子殼的步驟\n- **THEN** 不同\n'
check; assert_eq "$?" 0 "內文不同不算沒抄：$(cat "$OUT")"
sub '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n範例：\n```\n### Requirement: 範例\n#### Scenario: Z\n```\n'
check; assert_eq "$?" 0 "程式碼區塊裡的需求不算：$(cat "$OUT")"
# 子殼 spec 讀不了：退出 2
printf '\377\n' > "$C/subs/s/specs/cap/spec.md"
check; assert_eq "$?" 2 "子殼 spec 不是 UTF-8 要退出 2：$(cat "$OUT")"
assert_grep 'subs/s/specs/cap/spec.md' "$ERR"

# --- 疊起來的子殼改同一條需求：主殼照最終狀態收成 ADDED 就算抄了（R1.1）---
subn() { mkdir -p "$C/subs/$1/specs/cap"; printf '%b' "$2" > "$C/subs/$1/specs/cap/spec.md"; }
plan() { printf 'features:\n  - name: f\n    prs:\n      - name: c\n        changes:\n' > "$A/openspec/workplan.yaml"; local n; for n in "$@"; do printf '          - name: %s\n' "$n" >> "$A/openspec/workplan.yaml"; done; }
# 不在 workplan 的 a、b 都改 R：疊的順序是猜的，印一行要求寫進 changes[]（R6.1）；主殼本身是對的
main_spec '## Requirements\n\n### Requirement: 別的\n\n#### Scenario: A\n'
delta '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
subn a '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn b '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
check; assert_eq "$?" 1 "不在 workplan 的兩個子殼改同一條要退出 1：$(cat "$OUT")"
assert_eq "$(cat "$OUT")" 'subs/a、subs/b: 都改了 "R"（cap），不在 workplan 的 changes[]，疊的順序照目錄名猜；寫進 workplan 的 changes[] 再比' "印猜順序的那一行"
# 只有 b 不在 workplan：順序確定（列出的先疊），不印
plan a
check; assert_eq "$?" 0 "只有一個不在 workplan：$(cat "$OUT")"
# 後面的疊加案例都寫進 workplan
plan a b c
main_spec '## Requirements\n\n### Requirement: 別的\n\n#### Scenario: A\n'
# a ADDED R、b MODIFIED R 多一個 scenario B，主殼 ADDED R 含 A、B：不印
delta '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
subn a '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn b '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
check; assert_eq "$?" 0 "ADDED 後 MODIFIED、主殼收成 ADDED：$(cat "$OUT")$(cat "$ERR")"
# b 刻意拿掉 a 的 scenario A：照 b 比，不印 A
delta '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: B\n'
subn a '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn b '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: B\n'
check; assert_eq "$?" 0 "後面的 MODIFIED 換掉整條：$(cat "$OUT")"
# 主殼 ADDED R 只有 A：印 b 的 scenario B 沒抄
delta '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn a '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn b '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
check; assert_eq "$?" 1 "最終狀態少 scenario 要退出 1"
assert_eq "$(cat "$OUT")" 'subs/b/specs/cap: "R" 的 scenario "B" 沒抄進主殼 specs/cap' "印 b 少的 scenario"
# a ADDED R、b REMOVED R，主殼沒有 R：不印；主殼還留著 R：印
delta '## ADDED Requirements\n\n### Requirement: 別的二\n\n#### Scenario: A\n'
subn a '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn b '## REMOVED Requirements\n\n### Requirement: R\n**Reason**: x\n'
check; assert_eq "$?" 0 "ADDED 後 REMOVED、主殼不收：$(cat "$OUT")"
delta '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn a '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn b '## REMOVED Requirements\n\n### Requirement: R\n**Reason**: x\n'
check; assert_eq "$?" 1 "子殼拿掉了、主殼還留著要退出 1"
assert_eq "$(cat "$OUT")" 'subs/b/specs/cap: "R" 子殼拿掉了，主殼 specs/cap 還留著' "印主殼還留著"
# a ADDED R、b RENAMED R→S，主殼 ADDED S：不印
delta '## ADDED Requirements\n\n### Requirement: S\n\n#### Scenario: A\n'
subn a '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn b '## RENAMED Requirements\n\n- FROM: `### Requirement: R`\n- TO: `### Requirement: S`\n'
check; assert_eq "$?" 0 "ADDED 後 RENAMED、主殼收成新名：$(cat "$OUT")"

# --- 子殼依序疊加，改名帶著 scenario 走（R3.1）---
ADD_RAB='## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
R_TO_S='## RENAMED Requirements\n\n- FROM: `### Requirement: R`\n- TO: `### Requirement: S`\n'
# a ADDED R（A、B）、b RENAMED R→S，主殼 ADDED S 只有 A：B 沒進主規格，要印
delta '## ADDED Requirements\n\n### Requirement: S\n\n#### Scenario: A\n'
subn a "$ADD_RAB"; subn b "$R_TO_S"
check; assert_eq "$?" 1 "改名後少 scenario 要退出 1：$(cat "$OUT")"
assert_eq "$(cat "$OUT")" 'subs/b/specs/cap: "S" 的 scenario "B" 沒抄進主殼 specs/cap' "改名帶著 scenario 比"
# 主殼 ADDED S 含 A、B：不印
delta '## ADDED Requirements\n\n### Requirement: S\n\n#### Scenario: A\n#### Scenario: B\n'
subn a "$ADD_RAB"; subn b "$R_TO_S"
check; assert_eq "$?" 0 "改名後 scenario 齊：$(cat "$OUT")"
# b 改名後再 MODIFIED S，主殼 ADDED S 含 A、B：不印
subn b "$R_TO_S"'\n## MODIFIED Requirements\n\n### Requirement: S\n\n#### Scenario: A\n#### Scenario: B\n'
check; assert_eq "$?" 0 "改名後再改、主殼收成 ADDED：$(cat "$OUT")"
# 改名鏈 a ADDED R、b R→S、c S→T，主殼 ADDED T：不印
delta '## ADDED Requirements\n\n### Requirement: T\n\n#### Scenario: A\n#### Scenario: B\n'
subn a "$ADD_RAB"; subn b "$R_TO_S"
subn c '## RENAMED Requirements\n\n- FROM: `### Requirement: S`\n- TO: `### Requirement: T`\n'
check; assert_eq "$?" 0 "改名鏈收成最後的名字：$(cat "$OUT")"
# 主規格已有 R：a MODIFIED R、b RENAMED R→S，主殼 RENAMED R→S 加 MODIFIED S：不印
main_spec '## Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
delta "$R_TO_S"'\n## MODIFIED Requirements\n\n### Requirement: S\n\n#### Scenario: A\n#### Scenario: B\n'
subn a '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
subn b "$R_TO_S"
check; assert_eq "$?" 0 "既有需求改過再改名：$(cat "$OUT")"
# 主規格已有 R：a REMOVED R、b 重新 ADDED R（scenario N），主殼沒寫 R：印；主殼 REMOVED R 加 ADDED R（N）：不印
delta '## ADDED Requirements\n\n### Requirement: 別的\n\n#### Scenario: A\n'
subn a '## REMOVED Requirements\n\n### Requirement: R\n**Reason**: x\n'
subn b '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: N\n'
check; assert_eq "$?" 1 "拿掉再重新加、主殼沒寫要退出 1"
assert_eq "$(cat "$OUT")" 'subs/b/specs/cap: "R" 沒抄進主殼 specs/cap' "重新加的需求沒抄"
delta '## REMOVED Requirements\n\n### Requirement: R\n**Reason**: x\n\n## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: N\n'
subn a '## REMOVED Requirements\n\n### Requirement: R\n**Reason**: x\n'
subn b '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: N\n'
check; assert_eq "$?" 0 "拿掉再重新加、主殼照寫：$(cat "$OUT")"
# 主殼只寫 ADDED R、沒寫 REMOVED R：印（design D17）；主殼寫 MODIFIED R：不印
delta '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: N\n'
subn a '## REMOVED Requirements\n\n### Requirement: R\n**Reason**: x\n'
subn b '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: N\n'
check; assert_eq "$?" 1 "拿掉再重新加、主殼只寫 ADDED 要退出 1：$(cat "$OUT")"
assert_eq "$(cat "$OUT")" 'subs/b/specs/cap: "R" 主規格原本就有，主殼 specs/cap 只寫了 ADDED；寫成 MODIFIED，或 REMOVED 加 ADDED' "只寫 ADDED 印一行"
# 主規格的 R 原有 scenario A；MODIFIED 留著 A，免得少 scenario 的比對另外印
delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: N\n'
subn a '## REMOVED Requirements\n\n### Requirement: R\n**Reason**: x\n'
subn b '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: N\n'
check; assert_eq "$?" 0 "拿掉再重新加、主殼寫 MODIFIED：$(cat "$OUT")"
# 兩次 MODIFIED，後一次刻意拿掉 B，主殼 MODIFIED R 只有 A：不印
delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
subn a '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n#### Scenario: B\n'
subn b '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
check; assert_eq "$?" 0 "後一次 MODIFIED 為準：$(cat "$OUT")"
# 照 workplan 的 changes[] 順序疊，不照目錄名：z ADDED R（A）先、a MODIFIED R（A、B）後，主殼 ADDED R 只有 A：印 B
printf 'features:\n  - name: f\n    prs:\n      - name: c\n        changes:\n          - name: z\n          - name: a\n' > "$A/openspec/workplan.yaml"
delta '## ADDED Requirements\n\n### Requirement: 新需求\n\n#### Scenario: A\n'
subn z '## ADDED Requirements\n\n### Requirement: 新需求\n\n#### Scenario: A\n'
subn a '## MODIFIED Requirements\n\n### Requirement: 新需求\n\n#### Scenario: A\n#### Scenario: B\n'
check; assert_eq "$?" 1 "照 workplan 順序疊要退出 1：$(cat "$OUT")"
assert_eq "$(cat "$OUT")" 'subs/a/specs/cap: "新需求" 的 scenario "B" 沒抄進主殼 specs/cap' "照 workplan 順序，a 的 MODIFIED 在後"
rm -f "$A/openspec/workplan.yaml"

# --- RENAMED 比 FROM 與 TO 一對（R1.2）：主殼把別的需求改成同一個新名也算沒抄 ---
delta '## RENAMED Requirements\n\n- FROM: `### Requirement: 別的`\n- TO: `### Requirement: 新`\n'
sub '## RENAMED Requirements\n\n- FROM: `### Requirement: 舊`\n- TO: `### Requirement: 新`\n'
check; assert_eq "$?" 1 "FROM 對不上要退出 1：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" 'subs/s/specs/cap: "新" 沒抄進主殼 specs/cap' "FROM 對不上算沒抄"

# --- --subs-gate 印這份沒抄清單的 gate id，跟協調者開的題同一個（R5.1）；沒有漏抄不印 ---
want="scenario-subs-$(printf '%s' 'subs/s/specs/cap: "新" 沒抄進主殼 specs/cap' | shasum -a 1 | cut -c1-8)"
assert_eq "$(opsx scenario-check c --subs-gate 2>&1)" "$want" "--subs-gate 印清單的 gate id"
# 預設模式也認得答過刻意不收的同一份清單，重跑不重問（R7.1）；答別的選項照印
printf '## %s\ntype: decision\nanswer: 刻意不收進主規格：照樣歸檔\n' "$want" > "$C/gates.md"
check; assert_eq "$?" 0 "答過刻意不收要退出 0：$(cat "$OUT")"
assert_eq "$(cat "$OUT")" "" "答過刻意不收的清單不印"
printf '## %s\ntype: decision\nanswer: 已把主殼 specs/ 補齊或刪掉，協調者下一輪重新比對\n' "$want" > "$C/gates.md"
check; assert_eq "$?" 1 "答補齊還沒補要退出 1"
assert_eq "$(cat "$OUT")" 'subs/s/specs/cap: "新" 沒抄進主殼 specs/cap' "答補齊還沒補照印"
rm -f "$C/gates.md"
sub '## RENAMED Requirements\n\n- FROM: `### Requirement: 別的`\n- TO: `### Requirement: 新`\n'
out="$(opsx scenario-check c --subs-gate 2>&1)"; assert_eq "$?" 0 "沒有漏抄退出 0"; assert_eq "$out" "" "沒有漏抄不印"

# --- workplan.yaml 壞掉：沒有子殼的卡照常比，有子殼的卡算比對沒跑成（design D18）---
printf 'features: [\n' > "$A/openspec/workplan.yaml"
main_spec "$MAIN_R"
delta '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
check; assert_eq "$?" 1 "沒有子殼、workplan 壞掉照常比：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" '"R" 少了 scenario "B"' "沒有子殼照常印少 scenario"
sub '## ADDED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n'
check; assert_eq "$?" 2 "有子殼、workplan 壞掉要退出 2：$(cat "$OUT")"
rm -f "$A/openspec/workplan.yaml"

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
