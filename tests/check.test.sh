#!/usr/bin/env bash
# opsx check <主 change>：子殼齊不齊。Stop hook 有 subs/ 時擋不齊的子殼。
# 驗收：openspec/changes/split-plan/specs/subchange-propose/spec.md「opsx check 檢查子殼」「Stop hook 擋子殼不齊」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"; export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

R="$(mk_repo r)"; cd "$R"; git branch main   # check_blast 拿 main...HEAD 當 diff 基準
# 主殼 <m>，子殼 subs/a 齊全：四個檔、spec 有 Scenario、task 兩行、D-id 對得到、parent 對
mk_main() { # <m>
  local m="$R/openspec/changes/$1" s="$R/openspec/changes/$1/subs/a"
  mkdir -p "$s/specs/cap"
  printf 'schema: opsx\nkind: dev\nspec_format: when-then\n' > "$m/.openspec.yaml"   # 這些測試驗子殼齊不齊，不驗 Gherkin
  printf '## Decisions\n\n- D1 x\n- D2 y\n' > "$m/design.md"
  printf 'schema: opsx\nkind: dev\nparent: %s\n' "$1" > "$s/.openspec.yaml"
  printf '## Why\n\nx\n' > "$s/proposal.md"
  printf '## Decisions\n\n引用主殼 D1、D2。\n' > "$s/design.md"
  printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: s1\n- **WHEN** a\n- **THEN** b\n\n### Requirement: R2\nz\n\n#### Scenario: s2\n- **WHEN** a\n- **THEN** b\n' > "$s/specs/cap/spec.md"
  printf '## 1. x\n\n- [ ] 1.1 a\n  - 驗收：s1\n  - 測試：tests/a.test.sh\n- [x] 1.2 b\n  - 驗收：s2\n  - 測試：無 · 文件\n' > "$s/tasks.md"
  sync_main "$s"
  printf '%s' "$s"
}
# 主殼 specs/ 是子殼 spec 的合集：改了子殼 spec 又要它通過的 fixture 再抄一次
sync_main() { mkdir -p "$1/../../specs"; cp -R "$1/specs/cap" "$1/../../specs/"; }
chk() { opsx check "$1" 2>&1; }

# --- Scenario：完整子殼通過 ---
mk_main ok >/dev/null
out="$(chk ok)" || fail "完整子殼要回 0: $out"
mkdir -p "$R/openspec/changes/plain"; printf 'schema: opsx\n' > "$R/openspec/changes/plain/.openspec.yaml"
out="$(chk plain)" || fail "沒有 subs/ 回 0: $out"
assert_rc 2 opsx check nope
assert_rc 2 opsx check
# --repo：在別的目錄帶 --repo（正例）檢查那個 repo 的卡；卡不在 --repo 指的 repo（反例）報沒有這張卡
out="$(cd "$FX" && opsx check ok --repo "$R" 2>&1)" || fail "在 repo 外帶 --repo 檢查完整子殼要回 0: $out"
out="$(cd "$FX" && opsx check --repo "$R" nofiles-later 2>&1)"; assert_eq $? 2 "--repo 放前面也認，沒這張卡退出 2: $out"
out="$(cd "$FX" && opsx check zzz --repo "$R" 2>&1)"; assert_eq $? 2 "--repo 的 repo 沒有 zzz 要退出 2: $out"
printf '%s' "$out" | grep -qF "沒有這張卡：$R/openspec/changes/zzz" || fail "要說 --repo 的 repo 沒有這張卡: $out"
assert_rc 2 opsx check ok --repo
assert_rc 2 opsx check ok nope

# --- Scenario：opsx check 也列出沒抄進主殼的（正例）；沒有子殼的卡不多印（反例）---
S="$(mk_main unsynced)"; rm -rf "$R/openspec/changes/unsynced/specs"
out="$(chk unsynced)" && fail "子殼需求沒抄進主殼要非零: $out"
printf '%s' "$out" | grep -qF 'subs/a/specs/cap: "R1" 沒抄進主殼 specs/cap' || fail "要列出 R1 沒抄進主殼: $out"
printf '%s' "$out" | grep -qF 'subs/a/specs/cap: "R2" 沒抄進主殼 specs/cap' || fail "要列出 R2 沒抄進主殼: $out"
out="$(chk plain)"
! printf '%s' "$out" | grep -qF '沒抄進主殼' || fail "沒有 subs/ 不該印沒抄進主殼: $out"
# check_subs 只比子殼漏抄（--unsynced）：主殼 MODIFIED 少了主規格的 scenario 是歸檔時的事，opsx check 不印
S="$(mk_main dropped)"
printf '## MODIFIED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: s1\n- **WHEN** a\n- **THEN** b\n' > "$S/specs/cap/spec.md"; sync_main "$S"
mkdir -p "$R/openspec/specs/cap"
printf '## Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: s1\n- **WHEN** a\n- **THEN** b\n\n#### Scenario: sX\n- **WHEN** a\n- **THEN** b\n' > "$R/openspec/specs/cap/spec.md"
out="$(opsx scenario-check dropped 2>&1)"
printf '%s' "$out" | grep -qF '"R1" 少了 scenario "sX"' || fail "fixture：預設模式要印少了 sX: $out"
out="$(chk dropped)"
! printf '%s' "$out" | grep -qF '少了 scenario' || fail "opsx check 不該印少了 scenario: $out"
rm -rf "$R/openspec/specs"
# 子殼 spec 讀不了：印一行比對沒跑成
S="$(mk_main unreadable)"; printf '\377\n' > "$S/specs/cap/spec.md"
out="$(chk unreadable)" && fail "子殼 spec 讀不了要非零: $out"
assert_eq "$(printf '%s\n' "$out" | grep -c 'subs/a/specs/cap/spec.md 讀不了')" 1 "讀不了印一行: $out"
# 找不到 python：有 subs/ 的卡印一行沒比，不無聲跳過（design D6）；沒有 subs/ 的不印
mk_main nopy > /dev/null
assert_eq "$(bash -c 'source "$1/bin/lib/stage.sh"; OPSX_PY=""; check_subs "$2"' _ "$OPSX_ROOT" "$R/openspec/changes/nopy" 2>&1)" "沒比漏抄：找不到 python" "沒有 python 印一行"
assert_eq "$(bash -c 'source "$1/bin/lib/stage.sh"; OPSX_PY=""; check_subs "$2"' _ "$OPSX_ROOT" "$R/openspec/changes/plain" 2>&1)" "" "沒有 subs/ 不印"
# 同一份清單答了刻意不收：opsx check 不再印（design D4、D8）；別的答案照印；清單換了照印
mk_main waived > /dev/null; rm -rf "$R/openspec/changes/waived/specs"
WLIST="$(printf 'subs/a/specs/cap: "R1" 沒抄進主殼 specs/cap\nsubs/a/specs/cap: "R2" 沒抄進主殼 specs/cap')"
WID="scenario-subs-$(printf '%s' "$WLIST" | shasum -a 1 | cut -c1-8)"
printf '## %s\ntype: decision\nstatus: answered\nanswer: 已把主殼 specs/ 補齊或刪掉，協調者下一輪重新比對\n' "$WID" > "$R/openspec/changes/waived/gates.md"
out="$(chk waived)" && fail "答了抄齊、其實沒抄要照印: $out"
printf '%s' "$out" | grep -qF '"R1" 沒抄進主殼' || fail "答了抄齊要照印 R1: $out"
printf '\n## %s-r2\ntype: decision\nstatus: answered\nanswer: 刻意不收進主規格：照樣歸檔\n' "$WID" >> "$R/openspec/changes/waived/gates.md"
out="$(chk waived)" || fail "第 2 輪答了刻意不收要回 0: $out"
! printf '%s' "$out" | grep -qF '沒抄進主殼' || fail "答了刻意不收不該再印: $out"
printf '\n### Requirement: R3\nz\n\n#### Scenario: s3\n- **WHEN** a\n- **THEN** b\n' >> "$R/openspec/changes/waived/subs/a/specs/cap/spec.md"
out="$(chk waived)" && fail "清單換了要照印: $out"
printf '%s' "$out" | grep -qF '"R3" 沒抄進主殼' || fail "清單換了要印 R3: $out"

# --- Scenario：缺 specs ---
S="$(mk_main nospec)"; rm -r "$S/specs"
out="$(chk nospec)" && fail "缺 specs 要非零"
printf '%s' "$out" | grep -q 'subs/a/specs: ' || fail "要指出 subs/a/specs: $out"

# --- 缺 proposal / design / tasks 各一行 ---
S="$(mk_main nofiles)"; rm "$S/proposal.md" "$S/tasks.md"
out="$(chk nofiles)" && fail "缺檔要非零"
printf '%s' "$out" | grep -q 'subs/a/proposal.md: ' || fail "缺 proposal: $out"
printf '%s' "$out" | grep -q 'subs/a/tasks.md: ' || fail "缺 tasks: $out"
! printf '%s' "$out" | grep -q 'subs/a/design.md' || fail "design 在，不該報: $out"

# --- Scenario：task 缺測試行 ---
S="$(mk_main notest)"; printf '## 1. x\n\n- [ ] 1.1 a\n  - 驗收：s1\n  - 測試：tests/a.test.sh\n- [ ] 1.2 b\n  - 驗收：s2\n- [ ] 1.3 c\n  - 測試：tests/c.test.sh\n' > "$S/tasks.md"
out="$(chk notest)" && fail "task 缺測試行要非零"
printf '%s' "$out" | grep 'subs/a/tasks.md: ' | grep '1.2' | grep -q '測試' || fail "要指出 1.2 缺 測試：$out"
printf '%s' "$out" | grep 'subs/a/tasks.md: ' | grep '1.3' | grep -q '驗收' || fail "要指出 1.3 缺 驗收：$out"
! printf '%s' "$out" | grep -q '1\.1' || fail "1.1 齊全不該報: $out"

# --- Scenario：Requirement 沒有 Scenario ---
S="$(mk_main noscen)"; printf '## ADDED Requirements\n\n### Requirement: R1\nx\n\n#### Scenario: s1\n- a\n\n### Requirement: Lonely\ny\n' > "$S/specs/cap/spec.md"
out="$(chk noscen)" && fail "Requirement 沒有 Scenario 要非零"
printf '%s' "$out" | grep 'subs/a/specs/cap/spec.md: ' | grep -q 'Lonely' || fail "要指出 Lonely: $out"
! printf '%s' "$out" | grep -q 'R1' || fail "R1 有 Scenario 不該報: $out"

# --- Scenario：子殼 REMOVED 與 RENAMED 段的 Requirement 不要 Scenario（Scenario Outline，正例）兩列 ---
S="$(mk_main removed)"; printf '## REMOVED Requirements\n\n### Requirement: Old\n**Reason**: x\n**Migration**: y\n' > "$S/specs/cap/spec.md"; sync_main "$S"
out="$(chk removed)" || fail "子殼 spec 只有 REMOVED 段要回 0: $out"
! printf '%s' "$out" | grep -qF '沒有 #### Scenario:' || fail "REMOVED 段不該報缺 Scenario: $out"
S="$(mk_main renamed)"; printf '## RENAMED Requirements\n\n### Requirement: Old\n- FROM: `### Requirement: Old`\n- TO: `### Requirement: New`\n' > "$S/specs/cap/spec.md"; sync_main "$S"
out="$(chk renamed)" || fail "子殼 spec 只有 RENAMED 段要回 0: $out"
! printf '%s' "$out" | grep -qF '沒有 #### Scenario:' || fail "RENAMED 段不該報缺 Scenario: $out"

# --- Scenario：REMOVED 段後面的 ADDED Requirement 照查（反例）---
S="$(mk_main removedthenadded)"; printf '## REMOVED Requirements\n\n### Requirement: Old\n**Reason**: x\n\n## ADDED Requirements\n\n### Requirement: New\nz SHALL w\n' > "$S/specs/cap/spec.md"
out="$(chk removedthenadded)" && fail "REMOVED 段後接沒 Scenario 的 ADDED 要非零"
printf '%s' "$out" | grep 'subs/a/specs/cap/spec.md: ' | grep -qF 'Requirement「New」沒有 #### Scenario:' || fail "要指出 New: $out"
! printf '%s' "$out" | grep -qF 'Requirement「Old」' || fail "REMOVED 段的 Old 不該報: $out"
# ``` 區塊裡的 ## REMOVED 是範例不是段標題（design D6）：區塊後沒 Scenario 的 Requirement 照報
S="$(mk_main fencedremoved)"; printf '## ADDED Requirements\n\n```\n## REMOVED Requirements\n### Requirement: Example\n```\n\n### Requirement: After\nz SHALL w\n' > "$S/specs/cap/spec.md"
out="$(chk fencedremoved)" && fail "程式碼區塊後沒 Scenario 的 Requirement 要非零"
printf '%s' "$out" | grep -qF 'Requirement「After」沒有 #### Scenario:' || fail "要指出 After: $out"
! printf '%s' "$out" | grep -qF 'Requirement「Example」' || fail "程式碼區塊裡的 Example 不該報: $out"
# ``` 沒收尾（design D7）：讀到檔尾要報，句子同 check_gherkin；主殼是 when-then，check_gherkin 不會替它報
S="$(mk_main unclosedfence)"; printf '## ADDED Requirements\n\n### Requirement: Fine\nz SHALL w\n\n#### Scenario: ok\n- **WHEN** a\n- **THEN** b\n\n```\n### Requirement: Swallowed\nz SHALL w\n' > "$S/specs/cap/spec.md"
out="$(chk unclosedfence)" && fail "子殼 spec 的程式碼區塊沒收尾要非零"
printf '%s' "$out" | grep -qF 'subs/a/specs/cap/spec.md: 第 10 行的 ``` 沒有收尾，之後整段沒檢查' || fail "要報沒收尾的程式碼區塊與行號: $out"
S="$(mk_main closedfence)"; printf '## ADDED Requirements\n\n### Requirement: Fine\nz SHALL w\n\n#### Scenario: ok\n- **WHEN** a\n- **THEN** b\n\n```\nexample\n```\n' > "$S/specs/cap/spec.md"; sync_main "$S"
out="$(chk closedfence)" || fail "收尾完整的程式碼區塊不該報: $out"
! printf '%s' "$out" | grep -qF '沒有收尾' || fail "收尾完整的程式碼區塊不該報沒收尾: $out"

# --- Scenario：D-id 對不到 ---
S="$(mk_main badd)"; printf '引用主殼 D1、D12，還有 ADD12 不是 D-id。\n' > "$S/design.md"
out="$(chk badd)" && fail "D-id 對不到要非零"
printf '%s' "$out" | grep 'subs/a/design.md: ' | grep -q 'D12' || fail "要指出 D12: $out"
assert_eq "$(printf '%s\n' "$out" | grep -c 'design.md')" 1 "只報 D12 一行（D1 對得到、ADD12 不算）: $out"

# --- Scenario：parent 不符 ---
S="$(mk_main badparent)"; printf 'schema: opsx\nparent: q\n' > "$S/.openspec.yaml"
out="$(chk badparent)" && fail "parent 不符要非零"
printf '%s' "$out" | grep 'subs/a/.openspec.yaml: ' | grep -q 'parent' || fail "要指出 parent: $out"

# --- Scenario：Stop hook 擋子殼不齊 ---
S="$(mk_main stopper)"; rm "$S/tasks.md"
git -C "$R" checkout -q -b feat/stopper/mikaela
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$R/openspec/changes/stopper/tasks.md"
out="$(printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>"$FX/stop.err")"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // ""')" block "stop: 子殼不齊要擋（stderr: $(cat "$FX/stop.err")）"
printf '%s' "$out" | jq -r '.reason' | grep -q 'subs/a/tasks.md' || fail "stop: 理由要含缺項: $out"
mk_main stopper >/dev/null   # 補齊後回到原本的判斷（tasks 沒勾）
out="$(printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null)"
printf '%s' "$out" | jq -r '.reason' | grep -q 'task 沒勾' || fail "stop: 子殼齊了就照舊擋未勾: $out"
# 主殼沒抄：Stop hook 擋子殼不齊
rm -rf "$R/openspec/changes/stopper/specs"
out="$(printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null)"
printf '%s' "$out" | jq -r '.reason' | grep -q '子殼不齊' || fail "stop: 主殼沒抄要擋子殼不齊: $out"
mk_main stopper >/dev/null
# Stop hook 呼叫 check_subs 帶 --hook：讀不到 python 時不印那行，不拿 agent 補不了的事擋停（design D10）；其餘缺項照印
grep -qF 'check_subs "$d" --hook' "$H/openspec-stop-gate.sh" || fail "Stop hook 要帶 --hook 呼叫 check_subs"
assert_eq "$(bash -c 'source "$1/bin/lib/stage.sh"; OPSX_PY=""; check_subs "$2" --hook' _ "$OPSX_ROOT" "$R/openspec/changes/nopy" 2>&1)" "" "--hook 讀不到 python 不印"
rm "$R/openspec/changes/nopy/subs/a/proposal.md"
assert_eq "$(bash -c 'source "$1/bin/lib/stage.sh"; OPSX_PY=""; check_subs "$2" --hook' _ "$OPSX_ROOT" "$R/openspec/changes/nopy" 2>&1)" "subs/a/proposal.md: 缺檔" "--hook 其餘缺項照印"
# 比對沒跑成（子殼 spec 讀不了）：--hook 不印、不擋停，opsx check 照印（design D16）
out="$(bash -c 'source "$1/bin/lib/stage.sh"; opsx_python_load || exit 9; check_subs "$2" --hook' _ "$OPSX_ROOT" "$R/openspec/changes/unreadable" 2>&1)"
! printf '%s' "$out" | grep -qF '子殼 spec 沒比對主殼' || fail "--hook 比對沒跑成不該印: $out"
out="$(bash -c 'source "$1/bin/lib/stage.sh"; opsx_python_load || exit 9; check_subs "$2"' _ "$OPSX_ROOT" "$R/openspec/changes/unreadable" 2>&1)"
printf '%s' "$out" | grep -qF '子殼 spec 沒比對主殼' || fail "不帶 --hook 比對沒跑成要印: $out"

# --- explore.md 步驟紀錄（驗收：openspec/changes/node-steps-wired/specs/node-step-wiring/spec.md） ---
STEP_NAMES=("讀卡" "how" "影響範圍" "why" "prototype" "查資料" "對照 code" "待決" "unslop")
mk_explore() { # <slug> [<步驟號> <內容>]...：九步預設都填「已知」，後面成對參數覆寫某一步（內容空字串表示該行留白，內容 x 表示整行拿掉）
  local c="$R/openspec/changes/$1" i val; shift
  mkdir -p "$c"; printf 'schema: opsx\ncreated: 2026-11-12\nkind: bug-fix\n' > "$c/.openspec.yaml"
  { printf '## 已知\n\n- x\n\n## 待決\n\n- \n\n## 不做\n\n- \n\n## 步驟\n\n'
    for i in 1 2 3 4 5 6 7 8 9; do
      val="已知"; set -- "${@}"
      local rest=("$@"); while [ ${#rest[@]} -ge 2 ]; do [ "${rest[0]}" = "$i" ] && val="${rest[1]}"; rest=("${rest[@]:2}"); done
      [ "$val" = x ] && continue
      printf -- '- %s %s：%s\n' "$i" "${STEP_NAMES[$((i-1))]}" "$val"
    done; } > "$c/explore.md"
}
mk_explore steps-ok 3 "skip：沒有符號被別處引用"
out="$(chk steps-ok)" || fail "九步齊全（含有原因的 skip）要回 0: $out"

mk_explore steps-gap 3 x
out="$(chk steps-gap)" && fail "缺一步要非零"
printf '%s' "$out" | grep -q '3 影響範圍' || fail "要指出缺的是 3 影響範圍: $out"

mk_explore steps-noreason 4 "skip："
out="$(chk steps-noreason)" && fail "skip 沒原因要非零"
printf '%s' "$out" | grep -q '4 why' || fail "要指出 4 why: $out"

mk_explore steps-blank 2 ""
out="$(chk steps-blank)" && fail "該行留白要非零"
printf '%s' "$out" | grep -q '2 how' || fail "要指出 2 how: $out"

mkdir -p "$R/openspec/changes/steps-none"; printf 'schema: opsx\ncreated: 2026-11-12\n' > "$R/openspec/changes/steps-none/.openspec.yaml"
printf '## 已知\n\n- x\n\n## 待決\n\n無\n' > "$R/openspec/changes/steps-none/explore.md"
out="$(chk steps-none)" && fail "沒有 ## 步驟 段要非零"
printf '%s' "$out" | grep -q '1 讀卡' || fail "沒有步驟段要列出全部步驟: $out"

# 舊卡與沒有 created: 的卡不查步驟（日期門檻跟 stage 一樣）
printf 'schema: opsx\ncreated: 2026-11-05\n' > "$R/openspec/changes/steps-none/.openspec.yaml"
out="$(chk steps-none)" || fail "舊卡沒有 ## 步驟 要回 0: $out"
printf 'schema: opsx\n' > "$R/openspec/changes/steps-none/.openspec.yaml"
out="$(chk steps-none)" || fail "沒有 created: 的卡沒有 ## 步驟 要回 0: $out"

# 另一個中文標題（反例）：macOS awk 的字串 == 走 locale 排序，「## 你」可能判成等於「## 步驟」；
# 強制 UTF-8 locale 跑，## 你 段裡的步驟行不能補上 ## 步驟 段缺的那一步
mk_explore steps-cjk 1 x
{ printf '## 你\n\n- 1 讀卡：done\n\n'; cat "$R/openspec/changes/steps-cjk/explore.md"; } > "$FX/steps-cjk.md"
mv "$FX/steps-cjk.md" "$R/openspec/changes/steps-cjk/explore.md"
out="$(LC_ALL=en_US.UTF-8 chk steps-cjk)" && fail "## 你 段的步驟行不算，缺 1 讀卡要非零"
printf '%s' "$out" | grep -q '步驟 1 讀卡: 缺紀錄' || fail "要指出缺 1 讀卡: $out"
assert_eq "$(printf '%s\n' "$out" | grep -c '^explore.md 步驟')" 1 "只缺 1 讀卡一行: $out"
# 步驟段完整（正例）：同樣的 locale 下九行齊不印缺行；標題尾端空白照認
mk_explore steps-cjk-ok
{ printf '## 你\n\n- x\n\n'; sed 's/^## 步驟$/## 步驟 /' "$R/openspec/changes/steps-cjk-ok/explore.md"; } > "$FX/steps-cjk-ok.md"
mv "$FX/steps-cjk-ok.md" "$R/openspec/changes/steps-cjk-ok/explore.md"
out="$(LC_ALL=en_US.UTF-8 chk steps-cjk-ok)" || fail "九行齊全要回 0: $out"

# --- 影響範圍寫 skip 時，對 diff 的檔案 grep 別處引用，印 Must-fix 候選（驗收：node-steps-gates/specs/node-step-gates/spec.md「skip 影響範圍對照 diff」） ---
B="$(mk_repo blast)"; git -C "$B" branch -M main
printf 'echo lib\n' > "$B/lib.sh"; printf 'echo alone\n' > "$B/alone.sh"; printf 'source lib.sh\n' > "$B/user.sh"
git -C "$B" add . && git -C "$B" commit -qm base
git -C "$B" checkout -q -b feat/blast/mikaela
mkdir -p "$B/openspec/changes/blast"; printf 'schema: opsx\nkind: bug-fix\n' > "$B/openspec/changes/blast/.openspec.yaml"
mk_blast() { # <步驟 3 的內容>：九步齊全，只有步驟 3 變
  { printf '## 步驟\n\n'
    for i in 1 2 3 4 5 6 7 8 9; do
      val="已知"; [ "$i" = 3 ] && val="$1"
      printf -- '- %s %s：%s\n' "$i" "${STEP_NAMES[$((i-1))]}" "$val"
    done; } > "$B/openspec/changes/blast/explore.md"
}
mk_blast "skip：沒有符號被別處引用"
printf 'echo lib2\n' > "$B/lib.sh"; printf 'echo alone2\n' > "$B/alone.sh"
git -C "$B" commit -qam change
out="$(cd "$B" && opsx check blast 2>&1)" || fail "只有 Must-fix 候選時退出碼要 0（propose 與 review 讀退出碼）: $out"
printf '%s' "$out" | grep -q 'Must-fix 候選' || fail "要印 Must-fix 候選: $out"
printf '%s' "$out" | grep -q 'lib.sh.*user.sh' || fail "候選要點名被引用的檔與引用處: $out"
printf '%s' "$out" | grep -q 'alone.sh' && fail "沒被別處引用的 alone.sh 不該列: $out"
mk_blast "已知：沒有別的引用"
out="$(cd "$B" && opsx check blast 2>&1)" || fail "步驟 3 不是 skip 不跑對照: $out"
# status-router-check：有 remote 時比主要 remote 的 main；本地 main 落後時照 remote 的範圍點名
B="$(mk_repo blast-remote)"; git -C "$B" branch -M main
printf 'echo lib\n' > "$B/lib.sh"; printf 'source lib.sh\n' > "$B/user.sh"; printf 'echo util\n' > "$B/util.sh"; printf 'source util.sh\n' > "$B/run.sh"
git -C "$B" add . && git -C "$B" commit -qm base
git -C "$B" remote add origin "$FX/no-such-remote.git"
git -C "$B" checkout -q -b up; printf 'echo lib2\n' > "$B/lib.sh"; git -C "$B" commit -qam upstream
git -C "$B" update-ref refs/remotes/origin/main HEAD
git -C "$B" checkout -q -b feat/blast/mikaela; printf 'echo util2\n' > "$B/util.sh"; git -C "$B" commit -qam mine
mkdir -p "$B/openspec/changes/blast"; printf 'schema: opsx\nkind: bug-fix\n' > "$B/openspec/changes/blast/.openspec.yaml"
mk_blast "skip：沒有符號被別處引用"
out="$(cd "$B" && opsx check blast 2>&1)" || fail "remote 範圍只有候選時退出 0: $out"
printf '%s' "$out" | grep -q 'skip 但 util.sh 被 run.sh 引用' || fail "要照 origin/main 的範圍點名 util.sh: $out"
printf '%s' "$out" | grep -q 'lib.sh 被' && fail "本地 main 落後帶進來的 lib.sh 不該列: $out"
# remote 的 main 不存在時點名要 fetch
git -C "$B" update-ref -d refs/remotes/origin/main
err="$(cd "$B" && opsx check blast 2>&1 >/dev/null)" && fail "沒有 origin/main 要退出非零: $err"
case "$err" in *"先 git fetch origin main"*) ;; *) fail "stderr 要寫先 git fetch origin main: $err" ;; esac

# --- Scenario：agent 開的卡要有事實欄位（board-actions「agent 開的卡要帶事實欄位」）---
mk_inbox() { # <slug> <frontmatter 內容>；source 寫在內容裡
  mkdir -p "$R/openspec/changes/$1"; printf 'schema: opsx\n' > "$R/openspec/changes/$1/.openspec.yaml"
  printf -- '---\n%s\n---\n\n## 一句話\n\nx\n' "$2" > "$R/openspec/changes/$1/inbox.md"
}
NL=$'\n'
mk_inbox f-nokind 'source: agent:p'
out="$(chk f-nokind)" && fail "agent 卡沒有 kind_of_work 要非零"
printf '%s' "$out" | grep 'inbox.md: ' | grep -q 'kind_of_work' || fail "要指出 kind_of_work: $out"
mk_inbox f-badkind "source: agent:p${NL}kind_of_work: urgent"
out="$(chk f-badkind)" && fail "kind_of_work 值域外要非零"
printf '%s' "$out" | grep -q 'urgent' || fail "要指出值 urgent: $out"
mk_inbox f-inc "source: agent:p${NL}kind_of_work: incident"
out="$(chk f-inc)" && fail "incident 缺 impact 與 evidence 要非零"
printf '%s' "$out" | grep -q 'impact' || fail "要指出 impact: $out"
printf '%s' "$out" | grep -q 'evidence' || fail "要指出 evidence: $out"
mk_inbox f-inc2 "source: agent:p${NL}kind_of_work: incident${NL}impact: data"
out="$(chk f-inc2)" && fail "incident 缺 evidence 要非零"
printf '%s' "$out" | grep -q 'evidence' || fail "要指出 evidence: $out"
mk_inbox f-okinc "source: agent:p${NL}kind_of_work: incident${NL}impact: data${NL}evidence: tests/x.test.sh"
out="$(chk f-okinc)" || fail "incident 事實齊要通過: $out"
mk_inbox f-nested "source: agent:p${NL}kind_of_work: incident${NL}impact:${NL}  workaround_exists: true${NL}  evidence: \"log 在 ## 證據\""
out="$(chk f-nested)" || fail "巢狀寫法的 impact 與 evidence 要通過: $out"
mk_inbox f-planned "source: agent:p${NL}kind_of_work: planned"
out="$(chk f-planned)" || fail "planned 不需要 evidence: $out"
mk_inbox f-me 'source: me'
out="$(chk f-me)" || fail "使用者開的卡不強制: $out"
mk_inbox f-gitlab 'source: gitlab:a#1'
out="$(chk f-gitlab)" || fail "同步來的卡不強制: $out"
# 這張卡開出去的卡（source: agent:<這張卡>）也要齊
mk_inbox f-parent 'source: me'; mk_inbox f-child 'source: agent:f-parent'
out="$(chk f-parent)" && fail "它開的卡缺 kind 要非零"
printf '%s' "$out" | grep -q 'f-child/inbox.md: ' || fail "要指出 f-child/inbox.md: $out"
mk_inbox f-child "source: agent:f-parent${NL}kind_of_work: planned"
out="$(chk f-parent)" || fail "它開的卡補齊就通過: $out"

# --- Scenario：Stop hook 擋事實欄位不齊 ---
mk_inbox f-stop 'source: agent:q'; printf '## 1. x\n\n- [ ] 1.1 a\n' > "$R/openspec/changes/f-stop/tasks.md"
git -C "$R" checkout -q -b feat/f-stop/mikaela
out="$(printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null)"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // ""')" block "stop: 事實欄位缺要擋"
printf '%s' "$out" | jq -r '.reason' | grep -q 'kind_of_work' || fail "stop: 理由要含缺的欄位: $out"
mk_inbox f-stop "source: agent:q${NL}kind_of_work: planned"
out="$(printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null)"
printf '%s' "$out" | jq -r '.reason' | grep -q 'task 沒勾' || fail "stop: 事實欄位齊了就照舊判斷: $out"

# --- review 退回的邊界 ---
# 模板原樣的 incident：impact 與 evidence 還是 <!-- … -->
mk_inbox f-ph "source: agent:p${NL}kind_of_work: incident${NL}impact: <!-- incident 才填 -->${NL}evidence: <!-- 有 impact 就要 evidence -->"
out="$(chk f-ph)" && fail "模板佔位字不能算有填"
printf '%s' "$out" | grep -q 'incident 缺 impact' || fail "佔位的 impact 要報缺: $out"
printf '%s' "$out" | grep -q 'incident 缺 evidence' || fail "佔位的 evidence 要報缺: $out"
# 尾端空白、CRLF：開出去的卡仍被掃到
mk_inbox f-ws 'source: me'; mk_inbox f-ws-child "source: agent:f-ws "
out="$(chk f-ws)" && fail "source 尾端空白的卡缺 kind 要非零"
printf '%s' "$out" | grep -q 'f-ws-child/inbox.md: ' || fail "尾端空白: $out"
mk_inbox f-cr 'source: me'; mkdir -p "$R/openspec/changes/f-cr-child"
printf -- '---\r\nsource: agent:f-cr\r\n---\r\n\r\n## 一句話\r\n\r\nx\r\n' > "$R/openspec/changes/f-cr-child/inbox.md"
out="$(chk f-cr)" && fail "CRLF 的卡缺 kind 要非零"
printf '%s' "$out" | grep -q 'f-cr-child/inbox.md: ' || fail "CRLF: $out"
printf -- '---\r\nsource: agent:f-cr\r\nkind_of_work: planned\r\n---\r\n' > "$R/openspec/changes/f-cr-child/inbox.md"
out="$(chk f-cr)" || fail "CRLF 補齊要通過: $out"

stop() { printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null; }
# 它開出去的卡缺 kind：Stop 擋，理由含那張卡
mk_inbox f-sp 'source: me'; printf '## 1. x\n\n- [ ] 1.1 a\n' > "$R/openspec/changes/f-sp/tasks.md"; mk_inbox f-sp-child 'source: agent:f-sp'
git -C "$R" checkout -q -b feat/f-sp/mikaela
out="$(stop)"; assert_eq "$(printf '%s' "$out" | jq -r '.decision // ""')" block "stop: 開出去的卡缺欄位要擋"
printf '%s' "$out" | jq -r '.reason' | grep -q 'f-sp-child/inbox.md' || fail "stop: 理由要含子卡: $out"
# 等待中不擋：有會擋的 open gate、或 review 的 subagent 還在跑
mk_inbox f-wait 'source: agent:q'; printf '## 1. x\n\n- [ ] 1.1 a\n' > "$R/openspec/changes/f-wait/tasks.md"
git -C "$R" checkout -q -b feat/f-wait/mikaela
printf '## g1\ntype: decision\nstatus: open\n' > "$R/openspec/changes/f-wait/gates.md"
assert_eq "$(stop)" "" "stop: 有 open gate 時事實欄位不擋"
rm "$R/openspec/changes/f-wait/gates.md"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$R/openspec/changes/f-wait/tasks.md"   # review 在跑時 task 都已勾
printf '{"phase":"review","step":2,"total":7,"tests":"green"}' > "$R/openspec/changes/f-wait/status.json"
assert_eq "$(stop)" "" "stop: review 在跑時事實欄位不擋"
rm "$R/openspec/changes/f-wait/status.json"
# 擋滿 3 次：自動 gate 標題是 /facts，文字說的是事實欄位
mk_inbox f-loop 'source: agent:q'; printf '## 1. x\n\n- [ ] 1.1 a\n' > "$R/openspec/changes/f-loop/tasks.md"
git -C "$R" checkout -q -b feat/f-loop/mikaela
stop >/dev/null; stop >/dev/null; stop >/dev/null; stop >/dev/null
assert_grep '^## 卡在接 /facts #1$' "$R/openspec/changes/f-loop/gates.md"
assert_grep '^問題: .*事實欄位' "$R/openspec/changes/f-loop/gates.md"
assert_not_grep '沒有 invoke' "$R/openspec/changes/f-loop/gates.md"

# --- review 第 2 輪退回 ---
# 主殼掃得到子殼 subagent 開的卡（source: agent:<主>--<子>）
mk_inbox f-m 'source: me'; mk_inbox f-m-child 'source: agent:f-m--s'
out="$(chk f-m)" && fail "子殼 subagent 開的卡缺 kind 要非零"
printf '%s' "$out" | grep -q 'f-m-child/inbox.md: ' || fail "要指出子殼開的卡: $out"
# 子殼的 subagent 在跑：事實欄位不擋（只在 subagent 條件被拿掉時才會紅）
mk_main f-sub >/dev/null; mk_inbox f-sub 'source: agent:q'   # mk_inbox 重寫 .openspec.yaml，子殼仍齊全
printf 'schema: opsx\nkind: dev\nspec_format: when-then\n' > "$R/openspec/changes/f-sub/.openspec.yaml"   # 驗事實欄位，不驗 Gherkin
printf '## 1. x\n\n- [ ] 1.1 `a`：子殼\n' > "$R/openspec/changes/f-sub/tasks.md"
printf '{"phase":"apply","step":1,"total":3,"worker":"subagent-a","at":"%s"}' "$(date -u '+%Y-%m-%dT%H:%M:%S+00:00')" > "$R/openspec/changes/f-sub/subs/a/status.json"
git -C "$R" checkout -q -b feat/f-sub/mikaela
assert_eq "$(stop)" "" "stop: 子殼 subagent 在跑時事實欄位不擋"
# 補一張缺欄位的卡算進度：擋滿 3 次後補一張，仍然 block，不寫 /facts gate
mk_inbox f-prog 'source: me'; printf '## 1. x\n\n- [ ] 1.1 a\n' > "$R/openspec/changes/f-prog/tasks.md"
mk_inbox f-prog-1 'source: agent:f-prog'; mk_inbox f-prog-2 'source: agent:f-prog'; mk_inbox f-prog-3 'source: agent:f-prog'
git -C "$R" checkout -q -b feat/f-prog/mikaela
stop >/dev/null; stop >/dev/null; stop >/dev/null
mk_inbox f-prog-1 "source: agent:f-prog${NL}kind_of_work: planned"
out="$(stop)"; assert_eq "$(printf '%s' "$out" | jq -r '.decision // ""')" block "stop: 補了一張就是進度，不開 gate"
assert_no_file "$R/openspec/changes/f-prog/gates.md"
printf '%s' "$out" | jq -r '.reason' | grep -q 'gates.md' || fail "stop: 理由要提可以寫 gates.md: $out"

# --- new-auto-merge：## 併入 的 id 要有去處（tasks.md 提到它，或先 opsx split-out）---
mk_merged() { # <slug> <tasks.md 內容，空字串是沒有 tasks.md>：inbox.md 有一段 id 為 <slug>-m1 的併入
  local d="$R/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\nkind: dev\n' > "$d/.openspec.yaml"
  printf -- '---\nsource: me\nkind_of_work: planned\n---\n\n## 一句話\n\nx\n\n## 證據\n\n- id: fake-1\n\n## 併入：2026-11-11T10:40:00+08:00 agent:foo\n\n- id: %s-m1\n- kind_of_work: planned\n- area: hooks\n\n別人的問題\n' "$1" > "$d/inbox.md"
  [ -z "$2" ] || printf '%s\n' "$2" > "$d/tasks.md"
}
mk_merged mg-explore ""
out="$(chk mg-explore)" || fail "還在 explore（沒有 tasks.md、沒有 outcome）不擋：$out"
mk_merged mg-miss '- [ ] 1.1 別的事'
out="$(chk mg-miss)" && fail "tasks.md 沒提到併入 id 要退出 1：$out"
case "$out" in *mg-miss-m1*split-out*) ;; *) fail "要列出 id 並提示 split-out：$out" ;; esac
case "$out" in *fake-1*) fail "## 證據 裡的 - id: 不是併入段：$out" ;; esac
mk_merged mg-ok '- [ ] 1.1 修別人的問題（併入 mg-ok-m1）'
out="$(chk mg-ok)" || fail "tasks.md 提到 id 就過：$out"
mk_merged mg-drop ""; printf 'outcome: declined\n' >> "$R/openspec/changes/mg-drop/.openspec.yaml"
out="$(chk mg-drop)" && fail "捨棄的卡還有併入要退出 1：$out"
case "$out" in *mg-drop-m1*) ;; *) fail "要列出 id：$out" ;; esac
# 手打的變體標題也算併入段（card-auto-merge「opsx check 也查變體標題段的 id」）
mk_merged mg-variant '- [ ] 1.1 別的事'
sed -i.bak 's/^## 併入：2026/## 併入 ：2026/' "$R/openspec/changes/mg-variant/inbox.md"; rm "$R/openspec/changes/mg-variant/inbox.md.bak"
grep -q '^## 併入 ：2026' "$R/openspec/changes/mg-variant/inbox.md" || fail "fixture 沒改成變體標題"
out="$(chk mg-variant)" && fail "變體標題段的 id 沒有去處也要退出 1：$out"
case "$out" in *mg-variant-m1*split-out*) ;; *) fail "要列出變體段的 id 並提示 split-out：$out" ;; esac
# 標題寫錯的段就算 id 有去處也點名；寫對且有去處時不印（gaterule-merge-heading）
mk_merged mg-twosp '- [ ] 1.1 修別人的問題（併入 mg-twosp-m1）'
sed -i.bak 's/^## 併入：2026/##  併入：2026/' "$R/openspec/changes/mg-twosp/inbox.md"; rm "$R/openspec/changes/mg-twosp/inbox.md.bak"
out="$(chk mg-twosp)" && fail "標題寫錯的併入段要退出 1：$out"
case "$out" in *"inbox.md: 併入段標題寫錯：##  併入：2026-11-11T10:40:00+08:00 agent:foo"*) ;; *) fail "要點名寫錯的標題：$out" ;; esac
mk_merged mg-nosp '- [ ] 1.1 修別人的問題（併入 mg-nosp-m1）'
sed -i.bak 's/^## 併入：2026/##併入：2026/' "$R/openspec/changes/mg-nosp/inbox.md"; rm "$R/openspec/changes/mg-nosp/inbox.md.bak"
out="$(chk mg-nosp)" && fail "## 後沒空白的併入段要退出 1：$out"
case "$out" in *"併入段標題寫錯：##併入："*) ;; *) fail "要點名沒空白的標題：$out" ;; esac
out="$(chk mg-ok)"
case "$out" in *併入*) fail "標題寫對且有去處時不印併入：$out" ;; esac
# 內文寫壞的段也點名，還沒有 tasks.md 的卡也查：縮排形狀裡手打一行沒縮排（2026-12-16 map-once-at-mr 的真實錯法），等到併卡才報就晚了
mk_merged mg-body ""
printf -- '\n## 併入：2026-12-15T10:00:00+08:00 agent:bar\n\n- id: mg-body-m2\n- kind_of_work: planned\n- type: 技術債\n\n  ---\n  source: me\n  ---\n\n  ## 一句話\n\n  別張卡的問題\n\n- 使用者 2026-12-15（同一張卡要做）：手打的一行\n' >> "$R/openspec/changes/mg-body/inbox.md"
# Stop hook 也叫這支：沒有 python 時只查去處，不能把叫不動 python 說成併入段寫壞
assert_eq "$(OPSX_PY="" bash -c 'source "$1/bin/lib/stage.sh"; OPSX_PY=""; check_merged "$2"' _ "$OPSX_ROOT" "$R/openspec/changes/mg-ok" 2>&1)" "" "沒有 python、有去處"
case "$(bash -c 'source "$1/bin/lib/stage.sh"; OPSX_PY=""; check_merged "$2"' _ "$OPSX_ROOT" "$R/openspec/changes/mg-miss" 2>&1)" in *"併入 mg-miss-m1 沒有去處"*) ;; *) fail "沒有 python 也要查去處" ;; esac
out="$(chk mg-body)" && fail "內文寫壞的併入段要退出 1：$out"
case "$out" in *"inbox.md: 併入段內文寫錯："*mg-body-m2*) ;; *) fail "要點名寫壞的那一段：$out" ;; esac
case "$out" in *mg-body-m1*) fail "寫對的段不點名：$out" ;; esac
sed -i.bak 's/^- 使用者 2026/  - 使用者 2026/' "$R/openspec/changes/mg-body/inbox.md"; rm "$R/openspec/changes/mg-body/inbox.md.bak"
out="$(chk mg-body)" || fail "補上縮排就過：$out"

# --- gherkin-check：spec 的 Gherkin 四條（驗收：openspec/changes/gherkin-check/subs/check-rules/specs/spec-gherkin-check/spec.md）---
G="$(mk_repo gh)"
mkdir -p "$G/openspec/schemas/opsx"
NEW_SCHEMA='instruction: |\n  禁用模糊詞：正確的、適當的\n'
printf "$NEW_SCHEMA" > "$G/openspec/schemas/opsx/schema.yaml"
REF="$FX/ref-spec.md"
awk '/^## 對應到 openspec/ { on = 1 } inb && /^```$/ { exit } inb { print } on && /^```markdown$/ { inb = 1 }' "$OPSX_ROOT/skills/propose/references/gherkin.md" > "$REF"
grep -q '（Scenario Outline，正例＋反例）' "$REF" || fail "reference「對應到 openspec / opsx」範例抽不出來: $(cat "$REF")"
mk_g() { # <slug> <spec 檔>：只有主殼 specs/cap/spec.md 的卡
  local c="$G/openspec/changes/$1"; mkdir -p "$c/specs/cap"
  printf 'schema: opsx\nkind: dev\n' > "$c/.openspec.yaml"; cp "$2" "$c/specs/cap/spec.md"
}
gchk() { (cd "$G" && opsx check "$1" 2>&1); }
SP="$FX/spec.md"
ok_req() { # <名稱>：一正一反都齊的 Requirement
  printf '### Requirement: %s\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n\n' "$1"
}

# Scenario：合格的 Gherkin spec 通過（正例）——reference 範例與本卡自己的 spec
mk_g g-ref "$REF"
out="$(gchk g-ref)" || fail "reference 範例要回 0: $out"
printf '%s' "$out" | grep -q 'spec.md' && fail "reference 範例不該有指向 spec.md 的行: $out"
cat > "$SP" <<'EOF'
## ADDED Requirements

### Requirement: opsx check 擋不合 Gherkin 寫法的 spec
`opsx check <slug>` SHALL 對卡的主殼與每個子殼的 `specs/**/spec.md` 檢查四條。

#### Scenario: 合格的 Gherkin spec 通過（正例）
- **GIVEN** 卡的 spec 是 reference「對應到 openspec / opsx」一節的範例
- **WHEN** 執行 `opsx check <slug>`
- **THEN** exit code 為 0

#### Scenario: Requirement 缺反例被擋（反例）
- **GIVEN** 卡的 spec 有一個 Requirement "R1"，底下只有 `（正例）` 結尾的 Scenario
- **WHEN** 執行 `opsx check <slug>`
- **THEN** exit code 為 1

#### Scenario: 檢查一條規則（Scenario Outline，正例＋反例）
- **GIVEN** 卡的 spec 除了 "<寫法>" 之外都合格
- **WHEN** 執行 `opsx check <slug>`
- **THEN** exit code 為 <exit>
- **AND** 輸出含 "<訊息>"

Examples: 一般場景
| 寫法 | exit | 訊息 |
|---|---|---|
| Requirement 只有反例 | 1 | 沒有正例 |
| Scenario 名稱帶 `（Scenario Outline，正例）` 但沒有 `Examples:` | 1 | 沒有 Examples |
| THEN 步驟寫 "回傳正確的價格" 但不加引號 | 1 | 模糊詞 |
| Background 底下有 `- **THEN**` | 1 | Background 含 THEN |
EOF
mk_g g-own "$SP"
out="$(gchk g-own)" || fail "本卡自己的 spec 要回 0: $out"

# Scenario：Requirement 缺反例被擋（反例）
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n' > "$SP"; mk_g g-noneg "$SP"
out="$(gchk g-noneg)" && fail "缺反例要退出 1: $out"
printf '%s' "$out" | grep 'specs/cap/spec.md: ' | grep 'R1' | grep -q '沒有反例' || fail "要指出 R1 沒有反例: $out"
printf '%s' "$out" | grep -q '沒有正例' && fail "R1 有正例不該報: $out"

# Scenario Outline「檢查一條規則」各列
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n' > "$SP"; mk_g g-nopos "$SP"
out="$(gchk g-nopos)" && fail "只有反例要退出 1: $out"
printf '%s' "$out" | grep 'R1' | grep -q '沒有正例' || fail "要指出 R1 沒有正例: $out"

printf '## ADDED Requirements\n\n%s\n\n### Requirement: R2\nx SHALL y\n\n#### Scenario: o（Scenario Outline，正例）\n- **WHEN** "<a>"\n- **THEN** "<b>"\n\n#### Scenario: n（反例）\n- **WHEN** c\n- **THEN** d\n' "$(ok_req R1)" > "$SP"; mk_g g-noex "$SP"
out="$(gchk g-noex)" && fail "Outline 沒有 Examples 要退出 1: $out"
printf '%s' "$out" | grep 'specs/cap/spec.md: ' | grep -q '沒有 Examples' || fail "要指出沒有 Examples: $out"

printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: o（Scenario Outline，正例）\n- **WHEN** "<a>"\n- **THEN** "<b>"\n\n#### Scenario: n（反例）\n- **WHEN** c\n- **THEN** d\n\nExamples:\n| a | b |\n|---|---|\n| 1 | 2 |\n' > "$SP"; mk_g g-exlate "$SP"
out="$(gchk g-exlate)" && fail "Examples 在下一個 Scenario 之後要退出 1: $out"
printf '%s' "$out" | grep -q '沒有 Examples' || fail "Examples 不在自己底下要報: $out"

printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** 回傳正確的價格\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n' > "$SP"; mk_g g-vague "$SP"
out="$(gchk g-vague)" && fail "含模糊詞要退出 1: $out"
printf '%s' "$out" | grep 'specs/cap/spec.md: ' | grep '第 8 行' | grep '模糊詞' | grep -q '正確的' || fail "要指出第 8 行的模糊詞「正確的」: $out"

printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\nBackground:\n- **GIVEN** g\n- **THEN** t\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n' > "$SP"; mk_g g-bg "$SP"
out="$(gchk g-bg)" && fail "Background 有 THEN 要退出 1: $out"
printf '%s' "$out" | grep '第 8 行' | grep -q 'Background 含 THEN' || fail "要指出第 8 行 Background 含 THEN: $out"
assert_eq "$(printf '%s\n' "$out" | grep -c 'Background')" 1 "Scenario 裡的 THEN 不算 Background: $out"

printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: o（Scenario Outline，正例＋反例）\n- **WHEN** "<a>"\n- **THEN** "<b>"\n\nExamples:\n| a | b |\n|---|---|\n| 1 | 2 |\n' > "$SP"; mk_g g-both "$SP"
out="$(gchk g-both)" || fail "唯一的 Scenario 標正例＋反例且有 Examples 要回 0: $out"

printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** 輸出含 "回傳正確的價格" 與 `適當的`\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n' > "$SP"; mk_g g-quoted "$SP"
out="$(gchk g-quoted)" || fail "模糊詞只在引號裡要回 0: $out"

# ```區塊與 REMOVED Requirements 不查
printf '## ADDED Requirements\n\n%s\n\n```\n#### Scenario: 正確的（正例）\n```\n\n## REMOVED Requirements\n\n### Requirement: Old\n**Reason**: x\n' "$(ok_req R1)" > "$SP"; mk_g g-fence "$SP"
out="$(gchk g-fence)" || fail "程式碼區塊內與 REMOVED Requirement 不查: $out"

# 子殼 spec 缺反例，主殼 spec 合格
printf '## ADDED Requirements\n\n%s' "$(ok_req R1)" > "$SP"; mk_g g-sub "$SP"
GS="$G/openspec/changes/g-sub/subs/a"; mkdir -p "$GS/specs/cap"
printf 'schema: opsx\nkind: dev\nparent: g-sub\n' > "$GS/.openspec.yaml"
printf '## Why\n\nx\n' > "$GS/proposal.md"; printf '## Decisions\n\nx\n' > "$GS/design.md"
printf '## 1. x\n\n- [ ] 1.1 a\n  - 驗收：s1\n  - 測試：tests/a.test.sh\n' > "$GS/tasks.md"
printf '## ADDED Requirements\n\n### Requirement: S1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n' > "$GS/specs/cap/spec.md"
out="$(gchk g-sub)" && fail "子殼 spec 缺反例要退出 1: $out"
printf '%s' "$out" | grep '^subs/a/specs/cap/spec.md: ' | grep 'S1' | grep -q '沒有反例' || fail "要指出子殼 S1 沒有反例: $out"
assert_eq "$(printf '%s\n' "$out" | grep -c 'spec.md')" 1 "主殼合格不該報: $out"

# Requirement：標了舊寫法的卡跳過；沒標就擋（子殼跟主殼）
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: s1\n- **WHEN** a\n- **THEN** b\n\n### Requirement: R2\nz\n\n#### Scenario: s2\n- **WHEN** a\n- **THEN** b\n' > "$SP"
mk_g g-old "$SP"
out="$(gchk g-old)" && fail "沒標記的舊寫法卡要退出 1: $out"
assert_eq "$(printf '%s\n' "$out" | grep -c '沒有正例')" 2 "每個 Requirement 一行沒有正例: $out"
assert_eq "$(printf '%s\n' "$out" | grep -c '沒有反例')" 2 "每個 Requirement 一行沒有反例: $out"
printf 'spec_format: when-then \n' >> "$G/openspec/changes/g-old/.openspec.yaml"
out="$(gchk g-old)" || fail "標了 spec_format: when-then 要跳過: $out"
mkdir -p "$G/openspec/changes/g-old/subs/a"; cp -R "$GS/." "$G/openspec/changes/g-old/subs/a/"
printf 'schema: opsx\nkind: dev\nparent: g-old\n' > "$G/openspec/changes/g-old/subs/a/.openspec.yaml"
printf '\n### Requirement: S1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n' >> "$G/openspec/changes/g-old/specs/cap/spec.md"   # 主殼 specs/ 是子殼的合集
out="$(gchk g-old)" || fail "子殼跟主殼的豁免: $out"

# Requirement：repo schema 是舊版時提示 init
out="$(gchk g-noneg)"
printf '%s' "$out" | grep -q 'opsx init' && fail "新版 schema 不提示 init: $out"
printf 'instruction: |\n  寫 WHEN/THEN\n' > "$G/openspec/schemas/opsx/schema.yaml"
out="$(gchk g-noneg)" && fail "舊 schema 有問題仍要退出 1: $out"
printf '%s\n' "$out" | tail -1 | grep -q 'opsx init' || fail "舊 schema 最後一行要提示 opsx init: $out"
out="$(gchk g-ref)" || fail "舊 schema 但沒有問題要回 0: $out"
printf '%s' "$out" | grep -q 'opsx init' && fail "沒有問題不提示 init: $out"
printf "$NEW_SCHEMA" > "$G/openspec/schemas/opsx/schema.yaml"

# --- check-wiring：Stop hook 在 propose 之後跑 Gherkin 四條（驗收：openspec/changes/gherkin-check/subs/check-wiring/specs/spec-gherkin-check/spec.md）---
gstop() { printf '{"cwd":"%s","stop_hook_active":false}' "$G" | bash "$H/openspec-stop-gate.sh" 2>"$FX/gstop.err"; }
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n' > "$SP"

# Scenario：Stop hook 擋不合格的 spec（正例）——有 tasks.md、沒有 subs/
mk_g g-stop "$SP"; printf '## 1. x\n\n- [ ] 1.1 a\n' > "$G/openspec/changes/g-stop/tasks.md"
git -C "$G" checkout -q -b feat/g-stop/mikaela
out="$(gstop)"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // ""')" block "stop: spec 缺反例要擋（stderr: $(cat "$FX/gstop.err")）"
printf '%s' "$out" | jq -r '.reason' | grep 'spec.md: ' | grep -q '沒有反例' || fail "stop: 理由要含沒有反例: $out"
printf '%s' "$out" | jq -r '.reason' | grep -q 'opsx check g-stop' || fail "stop: 理由要含 opsx check g-stop: $out"
printf '%s' "$out" | jq -r '.reason' | grep -q 'task 沒勾' && fail "stop: spec 的問題排在未勾 task 之前: $out"
# 有會擋的 open gate 時不查 spec
printf '## g1\ntype: decision\nstatus: open\n' > "$G/openspec/changes/g-stop/gates.md"
out="$(gstop)"
printf '%s' "$out" | grep -q '沒有反例' && fail "stop: 有 open gate 時不查 spec: $out"
rm "$G/openspec/changes/g-stop/gates.md"
# 標了 spec_format: when-then 的卡照舊判斷
printf 'spec_format: when-then\n' >> "$G/openspec/changes/g-stop/.openspec.yaml"
out="$(gstop)"
printf '%s' "$out" | jq -r '.reason' | grep -q 'task 沒勾' || fail "stop: 豁免的卡照舊擋未勾: $out"

# Scenario：還沒有 tasks.md 時 Stop hook 不查 spec（反例）
mk_g g-prop "$SP"
git -C "$G" checkout -q -b feat/g-prop/mikaela
out="$(gstop)"
printf '%s' "$out" | grep -q '沒有反例' && fail "stop: 沒有 tasks.md 不查 spec: $out"

# R1.1 card_dir 在 <主>--<子> branch 給的是子殼目錄：check_gherkin 拿到子殼目錄時豁免與 schema 版本都看主殼
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: s1\n- **WHEN** a\n- **THEN** b\n' > "$SP"
mk_g g-sx "$SP"
GX="$G/openspec/changes/g-sx/subs/a"; mkdir -p "$GX/specs/cap"
printf 'schema: opsx\nkind: dev\nparent: g-sx\n' > "$GX/.openspec.yaml"
cp "$SP" "$GX/specs/cap/spec.md"
gfn() { (source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/check.sh"; check_gherkin "$1") 2>&1; }
out="$(gfn "$GX")"
printf '%s' "$out" | grep -q '沒有正例' || fail "子殼目錄沒豁免要報: $out"
printf '%s' "$out" | grep -q 'opsx init' && fail "repo schema 是新版，子殼目錄也不該提示 init: $out"
printf 'spec_format: when-then\n' >> "$G/openspec/changes/g-sx/.openspec.yaml"
out="$(gfn "$GX")"
assert_eq "$out" "" "主殼豁免時子殼目錄也跳過"

# R1.2 插件缺「禁用模糊詞：」那行：Stop hook 不以 2 結束（2 是擋停），opsx check 以 2 結束
BR="$FX/broken-root"; mkdir -p "$BR/schemas/opsx"
for e in "$OPSX_ROOT"/*; do [ "$(basename "$e")" = schemas ] || ln -s "$e" "$BR/$(basename "$e")"; done
grep -v '禁用模糊詞：' "$OPSX_ROOT/schemas/opsx/artifacts-specs.yaml" > "$BR/schemas/opsx/artifacts-specs.yaml"
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n' > "$SP"
mk_g g-br "$SP"; printf '## 1. x\n\n- [ ] 1.1 a\n' > "$G/openspec/changes/g-br/tasks.md"
git -C "$G" checkout -q -b feat/g-br/mikaela
rc=0; printf '{"cwd":"%s","stop_hook_active":false}' "$G" | CLAUDE_PLUGIN_ROOT="$BR" bash "$BR/hooks/openspec-stop-gate.sh" >/dev/null 2>"$FX/br.err" || rc=$?
[ "$rc" -ne 0 ] && [ "$rc" -ne 2 ] || fail "stop: 插件壞掉要以非 0 非 2 結束，拿到 $rc: $(cat "$FX/br.err")"
grep -q 'artifacts-specs.yaml' "$FX/br.err" || fail "stop: stderr 要指出檔案: $(cat "$FX/br.err")"
rc=0; (cd "$G" && OPSX_ROOT="$BR" opsx check g-br) >/dev/null 2>&1 || rc=$?
assert_eq "$rc" 2 "opsx check 插件壞掉要 exit 2"

# R1.3 縮排的 Background 與 Examples
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n  Background:\n  - **GIVEN** g\n  - **THEN** t\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n' > "$SP"; mk_g g-ibg "$SP"
out="$(gchk g-ibg)" && fail "縮排 Background 有 THEN 要退出 1: $out"
printf '%s' "$out" | grep '第 8 行' | grep -q 'Background 含 THEN' || fail "要指出縮排 Background 含 THEN: $out"
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: o（Scenario Outline，正例＋反例）\n- **WHEN** "<a>"\n- **THEN** "<b>"\n\n  Examples:\n  | a | b |\n  |---|---|\n  | 1 | 2 |\n' > "$SP"; mk_g g-iex "$SP"
out="$(gchk g-iex)" || fail "縮排 Examples 要算: $out"

# R1.4 英文模糊詞有字邊界、不分大小寫；表格列與 docstring 不查
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** it fails incorrectly and is inappropriate\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n' > "$SP"; mk_g g-sub-word "$SP"
out="$(gchk g-sub-word)" || fail "incorrectly / inappropriate 不是模糊詞: $out"
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** Properly done\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n' > "$SP"; mk_g g-case "$SP"
out="$(gchk g-case)" && fail "Properly 要報: $out"
printf '%s' "$out" | grep '第 8 行' | grep -q 'properly' || fail "要指出第 8 行的 properly: $out"
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: o（Scenario Outline，正例＋反例）\n- **WHEN** "<a>"\n- **THEN** "<b>"\n\nExamples:\n| a | b |\n|---|---|\n| 正確的 | appropriate |\n\n#### Scenario: d（正例）\n- **WHEN** 送出\n  """\n  回傳正確的價格\n  """\n- **THEN** d\n' > "$SP"; mk_g g-data "$SP"
out="$(gchk g-data)" || fail "表格列與 docstring 裡的模糊詞不查: $out"

# R1.5 ``` 沒收尾要報，不能讓後半整段靜默通過
printf '## ADDED Requirements\n\n```\nx\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** b\n' > "$SP"; mk_g g-openfence "$SP"
out="$(gchk g-openfence)" && fail "程式碼區塊沒收尾要退出 1: $out"
printf '%s' "$out" | grep 'specs/cap/spec.md: ' | grep -q '沒有收尾' || fail "要指出程式碼區塊沒有收尾: $out"

# R1.6 引號排除不能貪婪：兩組引號中間的模糊詞要報
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n- **THEN** "a" 正確的 "b"\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n' > "$SP"; mk_g g-greedy "$SP"
out="$(gchk g-greedy)" && fail "引號之間的模糊詞要退出 1: $out"
printf '%s' "$out" | grep -q '正確的' || fail "要指出正確的: $out"

# R2.1 """ 沒收尾要報；同一行 """x""" 不是區塊開頭，之後照查
printf '## ADDED Requirements\n\n%s\n"""\nx\n' "$(ok_req R1)" > "$SP"; mk_g g-opendoc "$SP"
out="$(gchk g-opendoc)" && fail "docstring 沒收尾要退出 1: $out"
printf '%s' "$out" | grep 'specs/cap/spec.md: ' | grep -q '沒有收尾' || fail "要指出 docstring 沒有收尾: $out"
printf '## ADDED Requirements\n\n### Requirement: R1\nx SHALL y\n\n#### Scenario: a（正例）\n- **WHEN** a\n  """x"""\n- **THEN** b\n\n#### Scenario: b（反例）\n- **WHEN** c\n- **THEN** d\n\n### Requirement: R2\nx SHALL y\n\n#### Scenario: c（正例）\n- **WHEN** a\n- **THEN** b\n' > "$SP"; mk_g g-inlinedoc "$SP"
out="$(gchk g-inlinedoc)" && fail "一行 docstring 之後缺反例要退出 1: $out"
printf '%s' "$out" | grep 'R2' | grep -q '沒有反例' || fail "要指出 R2 沒有反例: $out"
printf '%s' "$out" | grep 'R1' && fail "R1 正反例都有不該報: $out"

# R2.2 只有不會擋的「要不要接」open gate 時 Stop hook 照查 spec（g-br：有 tasks.md、spec 缺反例，branch 還在 feat/g-br）
printf '## 要不要接 /apply？\ntype: decision\nstatus: open\n問題: 要不要接 /apply？\n' > "$G/openspec/changes/g-br/gates.md"
out="$(gstop)"
printf '%s' "$out" | jq -r '.reason' | grep -q '沒有反例' || fail "stop: 不會擋的 gate 不關掉 Gherkin 檢查: $out"
rm "$G/openspec/changes/g-br/gates.md"

# --- mr 值：驗收 openspec/changes/agent-20261116-1640/specs/no-mr-archive/spec.md「mr 值不認得時 opsx check 報錯」「mr 是 none 或沒寫時不報」 ---
M="$(mk_repo mr)"
mkdir -p "$M/openspec/changes/c"; printf 'schema: opsx\nkind: dev\n' > "$M/openspec/changes/c/.openspec.yaml"
mk_wp() { # <mr 欄位行，空字串就不寫>
  { printf 'features:\n  - name: f\n    prs:\n      - name: c\n        branch: feat/c/mikaela\n        status: pending\n'
    [ -z "$1" ] || printf '        %s\n' "$1"
  } > "$M/openspec/workplan.yaml"
}
mk_wp "mr: None"
rc=0; out="$(cd "$M" && opsx check c 2>&1)" || rc=$?
[ "$rc" -ne 0 ] || fail "mr: None 要以非 0 結束: $out"
case "$out" in *"mr: None 不認得，只認 none"*) ;; *) fail "mr: None 要報錯: $out" ;; esac
mk_wp "mr: none"
out="$(cd "$M" && opsx check c 2>&1)" || fail "mr: none 不報: $out"
mk_wp ""
out="$(cd "$M" && opsx check c 2>&1)" || fail "沒寫 mr 不報: $out"
# 已 merged 的 PR 留著錯的 mr 值：stage 走 merged 的 archive，不用改 mr，check 不報（否則 archive 卡住）
printf 'features:\n  - name: f\n    prs:\n      - name: c\n        branch: feat/c/mikaela\n        status: merged\n        mr: no\n' > "$M/openspec/workplan.yaml"
out="$(cd "$M" && opsx check c 2>&1)" || fail "merged 的 PR 帶 mr: no 不報: $out"
# D14：report.md 已有 MR 網址（MR 在 forge 合了、workplan 還沒標 merged）時不報
mk_wp "mr: 42"
out="$(cd "$M" && opsx check c 2>&1)" && fail "沒有 MR 網址時 mr: 42 照報: $out"
printf '## MR\nhttps://github.com/o/r/pull/42 · opened 2026-11-18 · auto-merge: no\n' > "$M/openspec/changes/c/report.md"
out="$(cd "$M" && opsx check c 2>&1)" || fail "report.md 有 MR 網址時 mr: 42 不報: $out"

# --- 依據檢查：驗收 openspec/changes/coordinate-no-auto-answer/subs/basis-check/specs/decision-basis-check/spec.md「依據檢查逐項」「舊卡不追溯」「Stop hook 不擋」 ---
B="$(mk_repo basis)"
mk_basis() { # <slug> <created>
  local d="$B/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\nkind: dev\ncreated: %s\n' "$2" > "$d/.openspec.yaml"
  printf '%s' "$d"
}
D="$(mk_basis nb 2026-12-09)"
printf '## Decisions\n\n- D1 用 A\n  - 理由：x\n  - 依據：model-the-domain——身分欄位\n- D2 用 B\n  - 理由：y\n- D5 用 C\n  - 依據：規格 attachments/知識庫.md §3\n- D6 用 D\n  - 依據：ponytail——同樣大小選對的\n- D7 用 E\n  - 依據：規格沒寫\n- D8 用 F\n  - 依據：不採 ponytail\n- D9 用 G\n  - 理由：使用者 2026-12-09 回邏輯表 ⚠ 選 1A\n  - 依據：規格 gates.md logic-map-undecided-r1——使用者回答\n- D10 用 H\n  - 依據：`ponytail`——反引號包住\n- D11 用 I\n  - 依據：規格 inbox.md「一句話」——段名\n- D12 用 J\n  - 依據：規格 第三段——沒有路徑\n- D13 用 K\n  - 依據：規格 沒寫——空話\n- D14 用 L\n  - 依據：**model-the-domain**——粗體\n- D15 用 M\n  - 依據：規格「一句話」——只有段名\n\n## Risks\n\n- 依據：這行不屬於任何 D\n' > "$D/design.md"
printf '## D\n\n- D3 用 E\n  - 依據：最小改動\n' > "$D/grill.md"
printf '%s\n' '## g1' 'type: decision' 'status: answered' 'answer: 協調者判斷：B。依據：boundary-discipline——A 跨界' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g2' 'type: decision' 'status: answered' 'answer: 協調者判斷：B' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g3' 'type: decision' 'status: answered' 'answer: 協調者代決，照建議：用 A' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g4' 'type: decision' 'status: answered' 'answer: 1 照建議' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g5' 'type: decision' 'status: answered' 'answer: 協調者代決，照建議：用 A' 'answered_at: 2026-12-01T10:00:00+08:00' '' \
  '## g6' 'type: decision' 'status: answered' 'answer: 協調者判斷：B。依據：最小改動' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g7' 'type: decision' 'status: open' '' \
  '## g8' 'type: decision' 'status: answered' 'answer: 協調者判斷：A。依據：規格沒寫——比較簡單' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g9' 'type: decision' 'status: answered' 'answer: 用 B，比較單純' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g10' 'type: decision' 'status: answered' 'answer: 用 B。依據：model-the-domain——x' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g11' 'type: decision' 'status: answered' 'answer: 協調者判斷：A。依據：規格 沒有——x；另見依據：ponytail' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## g12' 'type: decision' 'status: answered' 'answer: 協調者代決，照建議：用 A' > "$D/gates.md"
# design D7：decisions.tsv 誰欄是協調者的也算協調者答的（opsx answer --by coordinator 送出、沒寫開頭的答案）；誰欄是你的不算
printf '%s\t%s\t%s\t%s\t%s\n' 2026-12-09T10:00:00+08:00 協調者 已決定 '自動採用：用 B，比較單純' g9 \
  2026-12-09T10:00:00+08:00 協調者 已決定 '自動採用：用 B。依據：model-the-domain——x' g10 \
  2026-12-09T10:00:00+08:00 你 已決定 '1 照建議' g4 \
  2026-12-09T10:00:00+08:00 coordinator 已決定 '要改哪個檔？ → 協調者判斷：A' '' \
  2026-12-09T10:00:00+08:00 coordinator 已決定 '要改哪個檔？ → 協調者判斷：A。依據：ponytail——只動一處' '' \
  2026-12-09T10:00:00+08:00 coordinator 已決定 '要改哪個檔？ → 協調者判斷：A。依據：最小改動' '' \
  2026-12-09T10:00:00+08:00 coordinator 已決定 '併入 card-x' '' > "$D/decisions.tsv"
mkdir -p "$D/subs/s1"
printf '%s\n' '## h1' 'type: decision' 'status: answered' 'answer: 協調者判斷：A' 'answered_at: 2026-12-09T10:00:00+08:00' '' \
  '## h2' 'type: decision' 'status: answered' 'answer: 協調者判斷：A。依據：model-the-domain——x' 'answered_at: 2026-12-09T10:00:00+08:00' > "$D/subs/s1/gates.md"
rc=0; out="$(cd "$B" && opsx check nb 2>&1)" || rc=$?
assert_eq "$rc" 1 "缺依據要非零: $out"
assert_eq "$(printf '%s\n' "$out" | grep -E '^(subs/s1/)?(design|grill|gates)\.md |^decisions\.tsv ' | sort)" "$(printf '%s\n' 'decisions.tsv 第 4 列: 缺依據' 'decisions.tsv 第 6 列: 依據沒點名原則檔或規格' 'gates.md g12: 照建議代答，沒有判斷' 'design.md D2: 缺依據' 'design.md D7: 依據沒點名原則檔或規格' 'design.md D8: 依據沒點名原則檔或規格' 'design.md D12: 依據沒點名原則檔或規格' 'design.md D13: 依據沒點名原則檔或規格' 'gates.md g11: 依據沒點名原則檔或規格' 'gates.md g2: 缺依據' 'gates.md g3: 照建議代答，沒有判斷' 'gates.md g6: 依據沒點名原則檔或規格' 'gates.md g8: 依據沒點名原則檔或規格' 'gates.md g9: 缺依據' 'grill.md D3: 依據沒點名原則檔或規格' 'subs/s1/gates.md h1: 缺依據' | sort)" "依據逐項（含子殼 gate）: $out"
# design D32：認「- D<數字>」與「### D<數字>」兩種寫法，標題底下的依據行不必縮排
HD="$(mk_basis hd 2026-12-09)"
printf '## Decisions\n\n### D1 用 A\n\n- 理由：x\n- 依據：model-the-domain——x\n\n### 不是 D 的段\n\n- 依據：model-the-domain——不算 D2 的\n\n### D2 用 B\n\n- 理由：y\n\n### D3 用 C\n\n- 依據：最小改動\n' > "$HD/design.md"
printf '## D\n\n- D1 用 A\n  - 依據：model-the-domain——x\n' > "$HD/grill.md"
rc=0; out="$(cd "$B" && opsx check hd 2>&1)" || rc=$?
assert_eq "$rc" 1 "### D2 缺依據要非零: $out"
assert_eq "$(printf '%s\n' "$out" | grep -E '^(design|grill)\.md' | sort)" "$(printf '%s\n' 'design.md D2: 缺依據' 'design.md D3: 依據沒點名原則檔或規格' | sort)" "### 寫法逐個查依據: $out"
# 兩種寫法都沒有（粗體）：印一行提示，寫明認得的兩種寫法，不猜其他寫法
HN="$(mk_basis hn 2026-12-09)"
printf '## Decisions\n\n**D1** 用 A\n\n依據：model-the-domain——x\n' > "$HN/design.md"
rc=0; out="$(cd "$B" && opsx check hn 2>&1)" || rc=$?
assert_eq "$rc" 1 "D 寫法讀不出要非零: $out"
assert_eq "$(printf '%s\n' "$out" | grep -E '^design\.md')" 'design.md: 找不到「- D<數字>」或「### D<數字>」寫法的決定，依據沒查' "只提示讀不出 D 的那個檔: $out"
O="$(mk_basis ob 2026-12-01)"
printf '## Decisions\n\n- D1 用 A\n  - 理由：x\n' > "$O/design.md"
printf '%s\n' '## g3' 'type: decision' 'status: answered' 'answer: 協調者代決，照建議：用 A' 'answered_at: 2026-12-09T10:00:00+08:00' > "$O/gates.md"
out="$(cd "$B" && opsx check ob 2>&1)" || fail "舊卡不追溯: $out"
! grep -q 'check_basis' "$H/openspec-stop-gate.sh" || fail "Stop hook 不呼叫 check_basis"
# 只數 design.md ## Decisions 段的 D：散文裡的 D（反例）不報第二個缺依據；Decisions 段的 D 缺依據（正例）照報
PD="$(mk_basis prose 2026-12-09)"
printf '## Context\n\n- D3 在 context 提到\n\n## Decisions\n\n- D3 用 A\n  - 依據：ponytail——x\n\n## Risks\n\n- D3 那條的風險\n' > "$PD/design.md"
out="$(cd "$B" && opsx check prose 2>&1)" || fail "散文裡的 D 不算決定，D3 有依據要回 0: $out"
MD="$(mk_basis missing 2026-12-09)"
printf '## Decisions\n\n- D3 用 A\n  - 理由：x\n\n## Risks\n\n- D3 那條的風險\n  - 依據：ponytail——不是 D3 的依據\n' > "$MD/design.md"
rc=0; out="$(cd "$B" && opsx check missing 2>&1)" || rc=$?
assert_eq "$rc" 1 "Decisions 段的 D3 缺依據要非零: $out"
assert_eq "$(printf '%s\n' "$out" | grep -E '^design\.md')" 'design.md D3: 缺依據' "只報 Decisions 段的 D3 一行: $out"
# 中文標題「## 決定」也是 Decisions 段（design D21）：底下的 D 缺依據照報（正例）；別的中文標題底下的 D 不算（反例）
ZD="$(mk_basis zhdec 2026-12-09)"
printf '## 背景\n\n- D4 背景提到\n  - 理由：x\n\n## 決定\n\n- D4 用 A\n  - 理由：x\n' > "$ZD/design.md"
rc=0; out="$(cd "$B" && opsx check zhdec 2>&1)" || rc=$?
assert_eq "$rc" 1 "## 決定 段的 D4 缺依據要非零: $out"
assert_eq "$(printf '%s\n' "$out" | grep -E '^design\.md')" 'design.md D4: 缺依據' "## 決定 段的 D4 照報一行: $out"
# 沒有 Decisions／決定段（標題寫「決策」）時整份找 D（使用者 2026-12-23 1A）：D5 缺依據照報（正例），有依據的 D6 不報（反例）
ND="$(mk_basis nodec 2026-12-09)"
printf '## 背景\n\nx\n\n## 決策\n\n- D5 用 A\n  - 理由：x\n- D6 用 B\n  - 依據：ponytail——x\n' > "$ND/design.md"
rc=0; out="$(cd "$B" && opsx check nodec 2>&1)" || rc=$?
assert_eq "$rc" 1 "沒有決定段時 D5 缺依據要非零: $out"
assert_eq "$(printf '%s\n' "$out" | grep -E '^design\.md')" 'design.md D5: 缺依據' "沒有決定段時整份找 D，只報 D5: $out"

# --- 會掉的 scenario：驗收 openspec/changes/spec-card-archive-mechanisms/subs/check-scenario-drop/specs/archive-scenario-drop-check/spec.md「opsx check 提早印出會掉的 scenario」 ---
SC="$(mk_repo scen)"
SD="$SC/openspec/changes/sc"; mkdir -p "$SD/specs/cap" "$SC/openspec/specs/cap"
printf 'schema: opsx\nkind: dev\nspec_format: when-then\n' > "$SD/.openspec.yaml"
printf '## Requirements\n\n### Requirement: R\n\n#### Scenario: a\n- **WHEN** a\n\n#### Scenario: b\n- **WHEN** b\n' > "$SC/openspec/specs/cap/spec.md"
# 正例：MODIFIED 少了 b，只印不擋
printf '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: a\n- **WHEN** a\n' > "$SD/specs/cap/spec.md"
rc=0; out="$(cd "$SC" && opsx check sc 2>&1)" || rc=$?
assert_eq "$rc" 0 "少了 scenario 只印不算缺項: $out"
assert_eq "$out" '"R" 少了 scenario "b"' "印出會掉的 scenario"
# 反例：都保留時不多印
printf '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: a\n- **WHEN** a\n\n#### Scenario: b\n- **WHEN** b\n' > "$SD/specs/cap/spec.md"
out="$(cd "$SC" && opsx check sc 2>&1)" || fail "沒少 scenario 要回 0: $out"
case "$out" in *"少了 scenario"*) fail "沒少不該印: $out" ;; esac
# 反例：delta spec 讀不了，印原因並算缺項
printf '\377\n' > "$SD/specs/cap/spec.md"
rc=0; out="$(cd "$SC" && opsx check sc 2>&1)" || rc=$?
assert_eq "$rc" 1 "比對跑不成算缺項: $out"
case "$out" in *"specs/cap/spec.md"*"讀不了"*) ;; *) fail "要印讀不了的原因: $out" ;; esac
# 反例（R1.9）：比對丟出沒預期的例外、或以 0、1、2 以外的碼退出，一樣算缺項（design D4）
printf '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: a\n- **WHEN** a\n' > "$SD/specs/cap/spec.md"
FR="$FX/fake-root"; mkdir -p "$FR/bin/lib"
for e in hooks schemas references skills; do ln -s "$OPSX_ROOT/$e" "$FR/$e"; done
ln -s "$OPSX_ROOT/bin/opsx" "$FR/bin/opsx"
for f in "$OPSX_ROOT"/bin/lib/*; do [ "$(basename "$f")" = scenariocheck.py ] || ln -s "$f" "$FR/bin/lib/"; done
printf 'import sys\nsys.path.insert(0, %s)\nimport scenariocheck as s\ndef boom(*a):\n    raise RuntimeError("boom")\ns.missing = boom\ns.main()\n' "'$OPSX_ROOT/bin/lib'" > "$FR/bin/lib/scenariocheck.py"
rc=0; out="$(cd "$SC" && OPSX_ROOT="$FR" bash "$FR/bin/opsx" check sc 2>&1)" || rc=$?
assert_eq "$rc" 1 "比對丟出例外算缺項: $out"
case "$out" in *boom*) ;; *) fail "要印例外: $out" ;; esac
printf 'import sys\nsys.exit(5)\n' > "$FR/bin/lib/scenariocheck.py"
rc=0; out="$(cd "$SC" && OPSX_ROOT="$FR" bash "$FR/bin/opsx" check sc 2>&1)" || rc=$?
assert_eq "$rc" 1 "比對退出 5 算缺項: $out"
case "$out" in *"scenario-check 退出 5"*) ;; *) fail "要印退出碼: $out" ;; esac
echo ok
