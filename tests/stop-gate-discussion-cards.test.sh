#!/usr/bin/env bash
# 討論卡（派工指示含「做到 propose 完成就停」）propose 完、一個 task 都沒勾時：跑了 opsx release（條目有 released_at）Stop hook 放行，沒放掉照擋。
# 驗收：openspec/changes/propose-done-to-queue/specs/coordinate-discussion-cards/spec.md「放掉的討論卡 Stop hook 放行」「沒放掉的討論卡 Stop hook 照擋」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

R="$(mk_repo Acmecorp-AI git@gitlab.example.com:acmecorp/Acmecorp-AI.git)"
C="$R/openspec/changes/talk"; mk_change "$R" talk
printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$C/.openspec.yaml"
printf '## 已知\n- x\n\n## 待決\n\n## 不做\n' > "$C/explore.md"
printf -- '- [ ] 1.1 a\n- [ ] 1.2 b\n- [ ] 1.3 c\n' > "$C/tasks.md"
note() { printf '## 一句話\n\n討論\n\n## 派工指示\n\n- 2026-11-17T10:00 %s\n' "$1" > "$C/inbox.md"; }
stop() { rm -rf "$OPSX_STATE_DIR/stop-chain"; printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null || true; }

# --- 沒放掉的討論卡 Stop hook 照擋（反例）：沒有條目、條目沒有 released_at ---
note '做到 propose 完成就停（留在待指派），不要 apply'
out="$(stop)"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // "allow"')" block "帶指示、0 個勾了、沒有 gate、沒有條目要擋: $out"
printf '{"Acmecorp-AI/talk":{"mode":"autopilot","pane":"w1:p1"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(stop)"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // "allow"')" block "條目沒放掉要照擋: $out"

# --- 放掉的討論卡 Stop hook 放行（Scenario Outline，兩列）---
for n in '做到 propose 完成就停（留在待指派），不要 apply' '做到 propose 完成就停（協調者補卡）'; do
  note "$n"
  printf '{"Acmecorp-AI/talk":{"mode":"autopilot","pane":"w1:p1","released_at":"2026-11-22T10:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
  rm -f "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-talk"
  out="$(stop)"
  assert_eq "$out" "" "指示「${n}」、放掉的卡停下要放行（不印 block）"
  grep -q 'reap' "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-talk" || fail "指示「${n}」：停住紀錄要寫等 reap 收 pane"
done

# --- 子殼分支看得到主卡的 released_at（sub-branch-autopilot-mode）---
# 驗收：openspec/changes/sub-branch-autopilot-mode/specs/hook-card-lookup/spec.md「子殼分支看得到主卡的 released_at（正例）」
S="$C/subs/s"; mkdir -p "$S"
cp "$C/.openspec.yaml" "$C/explore.md" "$C/tasks.md" "$S/"
git -C "$R" checkout -q -b 'feat/talk--s/u'
printf '{"Acmecorp-AI/talk":{"mode":"autopilot","pane":"w1:p1","released_at":"2026-11-22T10:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
rm -rf "$OPSX_STATE_DIR/stop-said"
out="$(stop)"
assert_eq "$out" "" "子殼分支、主卡放掉：停下要放行（不印 block）"
assert_eq "$(sed -n 1p "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-talk" 2>/dev/null)" "propose 完放掉，等 reap 收 pane" "子殼分支的停住紀錄寫在主卡 talk，看板用主卡名讀"
assert_no_file "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-talk--s"
printf '{"Acmecorp-AI/talk":{"mode":"autopilot","pane":"w1:p1"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(stop)"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // "allow"')" block "子殼分支、主卡沒放掉要照擋: $out"
echo "stop-gate-discussion-cards ok"
