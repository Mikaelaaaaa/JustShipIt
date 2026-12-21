#!/usr/bin/env bash
# skills/logic-map/evals/check_map.py：位置的行存在且是判斷行、D 節點流程圖與條件表一一對應、文字版與 mermaid 版的 D 節點一致且每個功能都有 mermaid 版。
# 對應 openspec/changes/logic-map-skill/subs/eval-fixtures/specs/logic-map「離線檢查邏輯表」。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
CHECK="$OPSX_ROOT/skills/logic-map/evals/check_map.py"
assert_file "$CHECK"

repo="$(mk_repo hookrepo)"
printf '#!/usr/bin/env bash\nx="$1"\nif [ -z "$x" ]; then\n  exit 0\nfi\n' > "$repo/hook.sh"
git -C "$repo" add hook.sh
git -C "$repo" commit -q -m add

# 新格式：PR Overview、Review Findings、Business Model（有自己的 mermaid，不屬於任何功能）在前，功能以 # F01｜ 開頭；
# D1 兩列規則加一列其他，位置寫在 D1 第一列
write_map() { # write_map <file> <位置> <流程圖額外一行> <mermaid 內文；空字串用預設，NONE 不放 mermaid 版>
  local mm="$4" details=""
  [ -n "$mm" ] || mm=$'flowchart LR\n  D1{"D1 是空的?"}'
  [ "$mm" = NONE ] || details=$'\n<details>\n<summary>流程圖（mermaid，同一組 D 編號）</summary>\n\n```mermaid\n'"$mm"$'\n```\n\n</details>\n'
  printf '# PR Review｜空參數放行（fix/x/dev）\n\n範圍：`a...b` · 讀的檔：1 個 · 功能：1 個\n\n## PR Overview\n\n沒參數就結束。\n\n| ID | 功能 | 主要變更 |\n|---|---|---|\n| F01 | 空參數放行 | 沒參數就結束 |\n\n### Review Findings\n\n沒有待改的項目\n\n### Business Model\n\n```mermaid\nflowchart LR\n  U["使用者"] --> D9{"D9 不屬於任何功能"}\n```\n\n| 業務維度 | 模型 |\n|---|---|\n| 參數 | 空或有值 |\n\n# F01｜空參數放行\n\n## L3 Logic Review\n\n### 流程圖\n```\n參數 → D1 是空的? ─是→ 結束\n%s\n```\n%s\n### 條件表\n\nHP：U 只會有一列成立。\n\n| Node | HP | Rule | Input | Expression | Output | 位置 |\n|---|---|---|---|---|---|---|\n| D1 是空的? | F | 1.1 | x | `x = ""` | 結束 | %s |\n| | | 1.2 | x | `x = " "` | 結束 | |\n| | | 其他 | | 其他 | 跑 | |\n' "$3" "$details" "$2" > "$1"
}
run_check() { python3 -I "$CHECK" "$repo" HEAD "$1" 2> "$FX/err"; }

# --- 合格的邏輯表通過（正例）---
write_map "$FX/good.md" hook.sh:3 "" ""
run_check "$FX/good.md" || fail "合格的邏輯表被拒：$(cat "$FX/err")"

# --- 不合格的邏輯表失敗（Scenario Outline，反例）---
expect_bad() { # expect_bad <map> <訊息>
  if run_check "$1"; then fail "$(basename "$1") 應該失敗"; fi
  grep -qF -- "$2" "$FX/err" || fail "stderr 沒有 '$2'：$(cat "$FX/err")"
}
write_map "$FX/missing.md" hook.sh:99 "" ""
expect_bad "$FX/missing.md" "hook.sh:99 不存在"
write_map "$FX/shebang.md" hook.sh:1 "" ""
expect_bad "$FX/shebang.md" "hook.sh:1 不是判斷行"
write_map "$FX/extra-node.md" hook.sh:3 "        └否→ D2 有值? ─是→ 跑" ""
expect_bad "$FX/extra-node.md" "F01 D2"
write_map "$FX/no-mermaid.md" hook.sh:3 "" NONE
expect_bad "$FX/no-mermaid.md" "mermaid"
write_map "$FX/mermaid-extra.md" hook.sh:3 "" $'flowchart LR\n  D1{"D1 是空的?"} --> D2{"D2 有值?"}'
expect_bad "$FX/mermaid-extra.md" "D2 在 mermaid 版、不在文字版"
write_map "$FX/mermaid-short.md" hook.sh:3 "" $'flowchart LR\n  X["結束"]'
expect_bad "$FX/mermaid-short.md" "D1 在文字版、不在 mermaid 版"
# mermaid 區塊沒包在 <details> 裡：當作沒有 mermaid 版
awk '!/^<\/?details>$/ && !/^<summary>/' "$FX/good.md" > "$FX/bare-mermaid.md"
expect_bad "$FX/bare-mermaid.md" "details"
# fence 行尾有空白、用 ~~~：照樣認得
awk '$0=="```mermaid"{print "```mermaid  "; next} {print}' "$FX/good.md" > "$FX/fence-trailing.md"
run_check "$FX/fence-trailing.md" || fail "fence 行尾有空白被拒：$(cat "$FX/err")"
awk '$0=="```mermaid"{print "~~~mermaid"; inm=1; next} inm && $0=="```"{print "~~~"; inm=0; next} {print}' "$FX/good.md" > "$FX/fence-tilde.md"
run_check "$FX/fence-tilde.md" || fail "~~~ fence 被拒：$(cat "$FX/err")"
# 條件表多一列、流程圖沒有：也要點名
awk '{print} /^\| D1 /{print "| D3 多的? | U | 3.1 | y | `y` | 跑 | hook.sh:3 |"}' "$FX/good.md" > "$FX/extra-row.md"
expect_bad "$FX/extra-row.md" "F01 D3"
# 位置只寫在規則列、節點列留空：D1 要被點名
awk '/^\| D1 /{print "| D1 是空的? | F | 1.1 | x | `x = \"\"` | 結束 |  |"; next} /^\| \| \| 1\.2 /{print "| | | 1.2 | x | `x = \" \"` | 結束 | hook.sh:3 |"; next} {print}' "$FX/good.md" > "$FX/multi-nopos.md"
expect_bad "$FX/multi-nopos.md" "F01 D1 的位置沒有 path:line"
# 檔案在 head 不存在
write_map "$FX/nofile.md" nope.sh:3 "" ""
expect_bad "$FX/nofile.md" "nope.sh:3 不存在"
# 位置欄空著：不能悄悄當作通過，stderr 帶功能與節點
write_map "$FX/nopos.md" "" "" ""
expect_bad "$FX/nopos.md" "F01 D1"
# 舊格式（## 功能 1：）切不出功能：要說找不到 # Fnn｜ 段，不能當作通過
printf '# 邏輯表：fix/x/dev\n\n## 功能 1：空參數放行\n\n### 流程圖\n```\n參數 → D1 是空的? ─是→ 結束\n```\n\n### 條件表\n| 節點 | 命中 | 規則 | 條件 | 結果 | 位置 |\n|---|---|---|---|---|---|\n| D1 是空的? | U | D1 | `x = ""` | 是 → 結束 | hook.sh:3 |\n' > "$FX/old-format.md"
expect_bad "$FX/old-format.md" "# Fnn｜"
# 兩個功能：第二個功能的錯誤帶 F02，不混進 F01
awk '{print} END{print ""; print "# F02｜第二個"; print ""; print "## L3 Logic Review"; print ""; print "### 流程圖"; print "```"; print "x → D1 有值? ─是→ 跑"; print "```"; print ""; print "<details>"; print "<summary>流程圖（mermaid，同一組 D 編號）</summary>"; print ""; print "```mermaid"; print "flowchart LR"; print "  D1{\"D1 有值?\"}"; print "```"; print ""; print "</details>"; print ""; print "### 條件表"; print ""; print "| Node | HP | Rule | Input | Expression | Output | 位置 |"; print "|---|---|---|---|---|---|---|"; print "| D1 有值? | U | 1.1 | x | `x != \"\"` | 跑 |  |"; print "| | | 其他 | | 其他 | 結束 | |"}' "$FX/good.md" > "$FX/two-features.md"
expect_bad "$FX/two-features.md" "F02 D1 的位置沒有 path:line"
! grep -q 'F01' "$FX/err" || fail "F01 沒有錯卻被點名：$(cat "$FX/err")"

# --- 校正：第一輪 eval 的真 PR 裡被誤判的判斷寫法（awk 樣式行、推導式的 if、jq -e）---
printf '%s\n' 'awk '"'"'' '/^status:[ \t]*open[ \t]*$/ { open = 1 }' 'named = [i for i in titled if title_of(parts[i]) == gate]' '  jq -e --argjson now "$now" '"'"'' 'cp a b' 'print("if you like")' > "$repo/more.sh"
git -C "$repo" add more.sh
git -C "$repo" commit -q -m more
judged() { # judged <行號> <期望 0|1>
  write_map "$FX/j.md" "more.sh:$1" "" ""
  if run_check "$FX/j.md"; then got=0; else got=1; fi
  assert_eq "$got" "$2" "more.sh:$1 $(sed -n "$1p" "$repo/more.sh") — $(cat "$FX/err")"
}
judged 2 0
judged 3 0
judged 4 0
judged 5 1
judged 6 1

# 收緊：命令串接、註解、字串裡的關鍵字都不算判斷；&& / || 左邊是測試才算
printf '%s\n' 'mkdir -p "$d" && cd "$d"' '# retry later || give up' 'echo "use a && b"' 'msg = "skip if empty else run"' 'log("for x in y if z")' '[ -d "$t" ] && export X="$t"' '! grep -q x f || exit 0' 'test -f a && rm a' 's="${s%/}"; [ -f "$s/status.json" ] || continue' 'is_open "$d" || [ "$g" = gated ] || write "$d"' > "$repo/tight.sh"
git -C "$repo" add tight.sh
git -C "$repo" commit -q -m tight
tight() { # tight <行號> <期望 0|1>
  write_map "$FX/t.md" "tight.sh:$1" "" ""
  if run_check "$FX/t.md"; then got=0; else got=1; fi
  assert_eq "$got" "$2" "tight.sh:$1 $(sed -n "$1p" "$repo/tight.sh") — $(cat "$FX/err")"
}
tight 1 1
tight 2 1
tight 3 1
tight 4 1
tight 5 1
tight 6 0
tight 7 0
tight 8 0
tight 9 0
tight 10 0

# 第 2 輪校正：註解（整行與行尾）不算；skills/ 底下 .md 的標題不算
printf '%s\n' '# skip if empty else run' 'n=3  # grep -q x' > "$repo/comments.sh"
git -C "$repo" add comments.sh
git -C "$repo" commit -q -m comments
write_map "$FX/c1.md" comments.sh:1 "" ""
expect_bad "$FX/c1.md" "comments.sh:1 不是判斷行"
write_map "$FX/c2.md" comments.sh:2 "" ""
expect_bad "$FX/c2.md" "comments.sh:2 不是判斷行"

# 真 PR 裡的判斷寫法：述詞呼叫接控制流程、行中的 case、awk 運算式樣式
real() { # real <commit> <path:line>
  write_map "$FX/real.md" "$2" "" ""
  python3 -I "$CHECK" "$OPSX_ROOT" "$1" "$FX/real.md" 2> "$FX/err" || fail "$1 $2 被拒：$(cat "$FX/err")"
}
real 8389924 hooks/openspec-stop-gate.sh:35
real 7b30eef hooks/openspec-commit-gate.sh:13
real 7b30eef hooks/openspec-commit-gate.sh:25
real 24b2c40 hooks/gate-timestamp.sh:69

# 一個 D 都沒有的功能：流程圖與條件表都空也不能通過
printf '# PR Review｜空（fix/x/dev）\n\n## PR Overview\n\n無。\n\n### Review Findings\n\n沒有待改的項目\n\n# F01｜空\n\n## L3 Logic Review\n\n### 流程圖\n```\n輸入 → 結束\n```\n\n### 條件表\n| Node | HP | Rule | Input | Expression | Output | 位置 |\n|---|---|---|---|---|---|---|\n' > "$FX/empty.md"
expect_bad "$FX/empty.md" "F01 沒有任何 D 節點"

# .md 例外只限 skills/ 底下的 skill 檔
mkdir -p "$repo/skills/x"
printf '# x\n\n1. When the report is not NEEDS-USER, mark it done.\n' > "$repo/skills/x/SKILL.md"
printf '# Title\n' > "$repo/README.md"
git -C "$repo" add skills/x/SKILL.md README.md
git -C "$repo" commit -q -m docs
write_map "$FX/skillmd.md" skills/x/SKILL.md:3 "" ""
run_check "$FX/skillmd.md" || fail "skills/ 底下的 SKILL.md 指示行被拒：$(cat "$FX/err")"
write_map "$FX/md-heading.md" skills/x/SKILL.md:1 "" ""
expect_bad "$FX/md-heading.md" "skills/x/SKILL.md:1 不是判斷行"
write_map "$FX/md-blank.md" skills/x/SKILL.md:2 "" ""
expect_bad "$FX/md-blank.md" "skills/x/SKILL.md:2 不是判斷行"
write_map "$FX/md-missing.md" skills/x/SKILL.md:30 "" ""
expect_bad "$FX/md-missing.md" "skills/x/SKILL.md:30 不存在"
write_map "$FX/readme.md" README.md:1 "" ""
expect_bad "$FX/readme.md" "README.md:1 不是判斷行"

# --- 校正：examples.md 的範例 1、2 對它們的 commit 要通過 ---
EX="$OPSX_ROOT/skills/logic-map/references/examples.md"
awk '/^## Example 1:/{on=1;next} /^## Example 2:/{on=0} on' "$EX" > "$FX/ex1.md"
awk '/^## Example 2:/{on=1;next} /^## Example 3:/{on=0} on' "$EX" > "$FX/ex2.md"
python3 -I "$CHECK" "$OPSX_ROOT" 7b30eef "$FX/ex1.md" 2> "$FX/err" || fail "範例 1 對 7b30eef 被拒：$(cat "$FX/err")"
python3 -I "$CHECK" "$OPSX_ROOT" 6312881 "$FX/ex2.md" 2> "$FX/err" || fail "範例 2 對 6312881 被拒：$(cat "$FX/err")"

# --- 參數錯：退出碼 2 ---
assert_rc 2 python3 -I "$CHECK" "$repo" HEAD
assert_rc 2 python3 -I "$CHECK" "$repo" HEAD "$FX/no-such.md"
