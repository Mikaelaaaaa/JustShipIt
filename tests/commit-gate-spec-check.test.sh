#!/usr/bin/env bash
# commit 閘門在 commit 前查規格格式：Gherkin 有錯擋下，訊息點名那個 Requirement；未勾的 task 不擋。
# 驗收：openspec/changes/open-tasks-hidden-by-mr/subs/cli-runtime-edges/specs/opsx-cli-edges/spec.md「commit 前查規格格式」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

run_hook() { printf '%s' "$2" | bash "$OPSX_ROOT/hooks/$1" 2>/dev/null; true; }
j() { python3 -I -c 'import json,sys;print(json.dumps(dict(cwd=sys.argv[1],tool_name="Bash",tool_input={"command":sys.argv[2]},hook_event_name="PreToolUse")))' "$1" "$2"; }
decision() { [ -z "$1" ] && { echo allow; return; }; printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecision // "allow"'; }
reason() { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // .hookSpecificOutput.additionalContext // ""'; }

R="$(mk_repo demo)"
printf 'openspec/\n' >> "$R/.git/info/exclude"
mkdir -p "$R/tests"
printf 'echo run\n' > "$R/tests/run.sh"; printf 'x\n' > "$R/tests/a.test.sh"
git -C "$R" add tests; git -C "$R" commit -qm tests
mk_change "$R" demo-card
printf 'prs:\n  - name: demo-card\n    status: in-progress\n' > "$R/openspec/workplan.yaml"
C="$R/openspec/changes/demo-card"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/a.test.sh\n- [ ] 1.2 b\n  - 測試：tests/a.test.sh\n- [ ] 1.3 c\n  - 測試：tests/a.test.sh\n- [ ] 1.4 d\n  - 測試：tests/a.test.sh\n' > "$C/tasks.md"
printf 'PASS a (1s)\npass=1 fail=0\n' | opsx test-record add --source answer --card demo-card --repo "$R" --cmd "bash tests/run.sh" >/dev/null || fail "紀錄寫不進去"
cg() { run_hook openspec-commit-gate.sh "$(j "$R" "git commit -m 'feat: a'")"; }

mkdir -p "$C/specs/cap"
good_spec() {
  printf '## ADDED Requirements\n\n### Requirement: 甲\n系統 SHALL 做甲。\n\n#### Scenario: 做甲（正例）\n- **WHEN** 叫甲\n- **THEN** 做了甲\n\n#### Scenario: 不做乙（反例）\n- **WHEN** 叫乙\n- **THEN** 沒有做甲\n' > "$C/specs/cap/spec.md"
}

# 規格都對，tasks.md 還有 3 個未勾：放行
good_spec
out="$(cg)"; assert_eq "$(decision "$out")" allow "規格對、只有未勾 task 時要放行：$(reason "$out")"

# Requirement 只有正例：擋下，訊息點名那個 Requirement
printf '## ADDED Requirements\n\n### Requirement: 只有正例的乙\n系統 SHALL 做乙。\n\n#### Scenario: 做乙（正例）\n- **WHEN** 叫乙\n- **THEN** 做了乙\n' > "$C/specs/cap/spec.md"
out="$(cg)"; assert_eq "$(decision "$out")" deny "規格格式錯要擋：$(reason "$out")"
reason "$out" | grep -qF '只有正例的乙' || fail "訊息要點名 Requirement：$(reason "$out")"
reason "$out" | grep -qF '沒有反例' || fail "訊息要說缺什麼：$(reason "$out")"

# 子殼的規格錯也擋
good_spec; mkdir -p "$C/subs/api/specs/cap"
printf '## ADDED Requirements\n\n### Requirement: 子殼的丙\n系統 SHALL 做丙。\n\n#### Scenario: 不做丙（反例）\n- **WHEN** 叫丁\n- **THEN** 沒有做丙\n' > "$C/subs/api/specs/cap/spec.md"
out="$(cg)"; assert_eq "$(decision "$out")" deny "子殼規格錯也要擋：$(reason "$out")"
reason "$out" | grep -qF '子殼的丙' || fail "訊息要點名子殼的 Requirement：$(reason "$out")"
reason "$out" | grep -qF '改好 spec 再 commit' || fail "主卡分支照舊叫它改好再 commit：$(reason "$out")"

# 子 change 分支：subagent 改不到 subs/ 的規格，要它停下回報主 session，不叫它改好再 commit
printf '## 1. s\n\n- [ ] 1.1 s\n  - 測試：tests/a.test.sh\n' > "$C/subs/api/tasks.md"
git -C "$R" checkout -q -b feat/demo-card--api/mikaela
out="$(cg)"; assert_eq "$(decision "$out")" deny "子 change 分支規格錯也要擋：$(reason "$out")"
reason "$out" | grep -qF '回報' || fail "子 change 分支要叫 subagent 回報：$(reason "$out")"
reason "$out" | grep -qF 'subs/api/specs/' || fail "子 change 分支要點名子殼 spec 路徑：$(reason "$out")"
reason "$out" | grep -qF '改好 spec 再 commit' && fail "子 change 分支不該叫它改好再 commit：$(reason "$out")"
git -C "$R" checkout -q feat/demo-card/mikaela
rm -rf "$C/subs"

# 規格檢查本身跑不起來（插件缺禁用詞清單）：放行，但提示沒查
BR="$FX/broken-root"; mkdir -p "$BR/schemas/opsx"
for e in "$OPSX_ROOT"/*; do [ "$(basename "$e")" = schemas ] || ln -s "$e" "$BR/$(basename "$e")"; done
grep -v '禁用模糊詞：' "$OPSX_ROOT/schemas/opsx/artifacts-specs.yaml" > "$BR/schemas/opsx/artifacts-specs.yaml"
out="$(printf '%s' "$(j "$R" "git commit -m 'feat: a'")" | CLAUDE_PLUGIN_ROOT="$BR" bash "$BR/hooks/openspec-commit-gate.sh" 2>"$FX/br.err"; true)"
assert_eq "$(decision "$out")" allow "清單讀不到要放行：$(reason "$out")"
reason "$out" | grep -qF '規格檢查沒跑' || fail "清單讀不到要提示規格檢查沒跑：[$out] $(cat "$FX/br.err")"
reason "$out" | grep -qF 'artifacts-specs.yaml' || fail "提示要帶原因第一行：$(reason "$out")"

# 清單正常、規格對：放行，沒有「沒跑」提示
out="$(cg)"; assert_eq "$(decision "$out")" allow "規格對要放行：$(reason "$out")"
reason "$out" | grep -qF '規格檢查沒跑' && fail "清單正常時不該提示沒跑：$(reason "$out")"

echo ok
