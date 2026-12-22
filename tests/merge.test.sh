#!/usr/bin/env bash
# opsx merge：重驗五條件 → dispatch.json 寫一次性核准 → decisions → herdr agent prompt "/babysit merge"。不自己跑 glab mr merge。
# 驗收：specs/board-actions/spec.md「核准合併」兩個 Scenario（herdr-board 3.2）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr glab
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
export OPSX_TEST_GLAB_JSON="$FX/mr.json"

R="$(mk_repo Acmecorp-AI)"; C="$R/openspec/changes/x"; mk_change "$R" x; mkdir -p "$OPSX_STATE_DIR"
UNAPPROVED='# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/Acmecorp-AI/-/merge_requests/431\n\n## 邏輯表\n%s\n'
# 使用者審過分支上的 commit，之後推的 abc1234def 判斷過沒變
REPORT="${UNAPPROVED/431\\n/431\\n審過：$(git -C "$R" rev-parse HEAD) 2026-11-10T13:00:00+08:00\\n審後：abc1234def · 沒變\\n}"
printf "$REPORT" 'openspec/changes/x/logic-map.md · abc1234' > "$C/report.md"; printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' > "$C/logic-map.md"
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"p4","agent_status":"idle"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
cd "$R"

# --- 全綠 ---
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
out="$(opsx merge x 2>&1)"; assert_eq "$?" 0 "merge: $out"
PD="${OPSX_STATE_DIR}-protected"
assert_eq "$(jq -r '."Acmecorp-AI/x".merge_approved' "$PD/authz.json")" abc1234def
jq -e '."Acmecorp-AI/x".merge_approved_at | startswith("20")' "$PD/authz.json" >/dev/null || fail "要有 merge_approved_at"
assert_eq "$(jq -r '."Acmecorp-AI/x" | has("merge_approved")' "$OPSX_STATE_DIR/dispatch.json")" false "dispatch.json 不再寫核准"
assert_eq "$(tail -1 "$C/decisions.tsv" | cut -f2-4)" $'你\t已允許\t核准合併 abc1234def'
tail -1 "$C/decisions.tsv" | cut -f5 | grep -q '^abc1234def · ' || fail "證據要是 sha · MR URL" 
assert_grep '^agent prompt x /opsx-workflow:babysit merge abc1234def$' "$OPSX_FAKE_LOG"
# 互動模式的卡：沒有閘門，拒絕並說去 pane
printf '{"Acmecorp-AI/x":{"mode":"interactive","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx merge x 2>&1)"; [ $? -ne 0 ] || fail "互動模式要拒絕"; echo "$out" | grep -q 'pane' || fail "要說去 pane: $out"
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"; : > "$OPSX_FAKE_LOG"
assert_not_grep '^mr merge' "$OPSX_FAKE_LOG"   # 不自己合

# --- 五條件全綠，但 agent 還在改、使用者沒審過或 task 沒做完：拒絕、什麼都不寫（specs/board-actions「少一項就拒絕核准」） ---
refused() { # <訊息關鍵字> <說明> [訊息不該含的字]
  local out; out="$(opsx merge x 2>&1)" && fail "$2 要拒絕: $out"
  echo "$out" | grep -q "$1" || fail "$2 的訊息要含「$1」: $out"
  [ -z "${3:-}" ] || ! echo "$out" | grep -q "$3" || fail "$2 的訊息不該含「$3」: $out"
  assert_no_file "$PD/authz.json"
  cmp -s "$C/decisions.tsv" "$FX/before.tsv" || fail "$2：decisions 不該變"
  assert_eq "$(grep -c 'babysit merge' "$OPSX_FAKE_LOG" || true)" 0 "$2 不送 /babysit merge"
}
cp "$C/decisions.tsv" "$FX/before.tsv"; : > "$OPSX_FAKE_LOG"; rm -rf "$PD"
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"p4","agent_status":"working"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"
refused '還在改' "pane working" '等輸入'
# pane 停在權限框：不能把 /babysit merge 加 Enter 打進去
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"p4","agent_status":"blocked"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"
refused '等輸入' "pane blocked" '還在改'
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"p4","agent_status":"idle"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n' > "$C/gates.md"
refused 'gate' "open gate"
rm -f "$C/gates.md"
printf "$UNAPPROVED" 'openspec/changes/x/logic-map.md · abc1234' > "$C/report.md"
refused '使用者還沒審過' "沒有審過那一行"
printf "${REPORT/審後：abc1234def/審後：9f8e7d6abc}" 'openspec/changes/x/logic-map.md · abc1234' > "$C/report.md"
refused '審過之後的改動還沒判斷' "審過之後又推了 commit"
printf "$REPORT" 'openspec/changes/x/logic-map.md · abc1234' > "$C/report.md"; printf -- '- [ ] 1.1 x\n' > "$C/tasks.md"
refused '還有沒勾的 task' "tasks.md 有沒勾的 task"
printf -- '- [x] 1.1 x\n' > "$C/tasks.md"
# specs/board-mergeable-map「opsx merge 拒絕路徑是別張卡的邏輯表行」；本卡路徑的核准由上面「全綠」那段蓋
printf "$REPORT" 'openspec/changes/other/logic-map.md · abc1234' > "$C/report.md"
refused '邏輯表' "邏輯表路徑是別張卡"
printf "$REPORT" '產表失敗：無 Agent 工具' > "$C/report.md"
refused '邏輯表' "產表失敗"
printf "$REPORT" 'openspec/changes/x/logic-map.md · abc1234' > "$C/report.md"
mv "$C/logic-map.md" "$FX/logic-map.md"
refused '邏輯表' "卡目錄沒有 logic-map.md"
mv "$FX/logic-map.md" "$C/logic-map.md"
printf '\n## 四桶\n### Consider\n- a.ts:3 測試沒蓋到空字串\n' >> "$C/report.md"
refused '留給人決定' "Consider 有沒處理的項"
printf "$REPORT" 'openspec/changes/x/logic-map.md · abc1234' > "$C/report.md"
printf '\n## 四桶\n### 待修（範圍內）\n- a.ts:9 漏判 null · task R1.1\n' >> "$C/report.md"
refused '留給人決定' "待修有一項"
printf "$REPORT" 'openspec/changes/x/logic-map.md · abc1234' > "$C/report.md"
# Review Findings 有沒開卡的列（specs/logic-map-merge-check「Review Findings 列擋合併」：opsx merge 與 Stop hook 擋同一條）
FINDINGS='# PR Review｜x\n\n### Review Findings\n\n| ID | 功能 | 問題 | 影響 | 決定 |\n|---|---|---|---|---|\n| R01 | F01 D4 | 以後都照這個判斷。 | 管理員看不到。 | %s |\n'
printf "$FINDINGS" '待決定' > "$C/logic-map.md"
refused '邏輯表有沒經過決定的項目沒處理' "Review Findings 有待決定的列"
# 決定欄行尾是 gate：gate 答了也擋（design D4，寫回後要重產）
printf "$FINDINGS" '待決定 · gate logic-map-undecided-r1' > "$C/logic-map.md"
printf '## logic-map-undecided-r1\ntype: decision\nstatus: answered\nanswer: 1A\n寫回: design.md D9\n' > "$C/gates.md"
refused '邏輯表有沒經過決定的項目沒處理' "決定欄行尾是 gate"
rm -f "$C/gates.md"
# 舊格式（沒有 Review Findings）擋，要重產
printf '# 邏輯表\n\n### ⚠ 要看的地方\n- 沒經過決定。D4：以後都 判斷 · 開卡 a-1\n' > "$C/logic-map.md"
refused '邏輯表格式不對' "舊格式邏輯表"
printf "$FINDINGS" '待決定 · 開卡 agent-20261207-1800' > "$C/logic-map.md"
# herdr 叫不通不擋
out="$(OPSX_TEST_HERDR_LIST_FAIL='socket gone' opsx merge x 2>&1)"; assert_eq "$?" 0 "herdr 讀不到不擋: $out"
rm -rf "$PD"

# --- 有未解 thread：退出非零、什麼都不寫 ---
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
cp "$C/decisions.tsv" "$FX/before.tsv"; : > "$OPSX_FAKE_LOG"; rm -rf "$PD"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":2}' > "$OPSX_TEST_GLAB_JSON"
out="$(opsx merge x 2>&1)"; [ $? -ne 0 ] || fail "threads 要退出非零"
echo "$out" | grep -q 'threads' || fail "要說哪條沒過: $out"
assert_no_file "$PD/authz.json"
cmp -s "$C/decisions.tsv" "$FX/before.tsv" || fail "decisions 不該變"; assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG" || true)" 0

# --- 快取裡是舊的全綠，merge 也要重抓（TTL 不作數）---
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
OPSX_MR_CACHE_TTL=600 opsx collect --root "$FX" >/dev/null 2>&1 || true   # 把全綠灌進快取
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"failed"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
out="$(opsx merge x 2>&1)"; [ $? -ne 0 ] || fail "merge 要重抓，不吃快取: $out"

# --- 沒派出的卡：沒 agent 可執行，拒絕 ---
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx merge x 2>&1)"; [ $? -ne 0 ] || fail "沒派出要拒絕"; echo "$out" | grep -q '沒派出' || fail "要說沒派出: $out"
# --- pane 已經關掉：先重新起 pane，第一句就是合併這個版本；起不來不留核准（specs/post-review-babysit「沒有 pane 也能按合併」） ---
printf '[repos]\n"Acmecorp-AI" = "acmecorp-ai"\n' > "$OPSX_STATE_DIR/workspaces.toml"; git checkout -q -b main 2>/dev/null || git checkout -q main
cat > "$FX/fakebin/opsx" <<EOF
#!/usr/bin/env bash
case "\$1" in coordinate|collect) exec bash "$OPSX_ROOT/tests/fakes/opsx" "\$@" ;; esac
exec bash "$OPSX_ROOT/bin/opsx" "\$@"
EOF
chmod +x "$FX/fakebin/opsx"; printf '{"repo_paths":{},"cards":[],"errors":[],"orphans":[]}\n' > "$FX/collect-empty.json"
export OPSX_TEST_COLLECT_JSON="$FX/collect-empty.json" OPSX_DRIVE_MAX=0 OPSX_USER=mikaela
CLOSED='{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p9","agent":"claude","kind":"dev","grants":[],"reaped_at":"2026-12-16T10:00:00+08:00"}}'
printf '%s' "$CLOSED" > "$OPSX_STATE_DIR/dispatch.json"; rm -rf "$PD"; : > "$OPSX_FAKE_LOG"; cp "$C/decisions.tsv" "$FX/before.tsv"
out="$(OPSX_TEST_START_FAIL=agent_target_not_found opsx merge x 2>&1)" && fail "pane 起不來要退出非零：$out"
assert_eq "$(jq -r '."Acmecorp-AI/x" | has("merge_approved")' "$PD/authz.json")" false "起不來不留核准"
assert_not_grep '核准合併' <(diff "$FX/before.tsv" "$C/decisions.tsv")
printf '%s' "$CLOSED" > "$OPSX_STATE_DIR/dispatch.json"; : > "$OPSX_FAKE_LOG"
out="$(opsx merge x 2>&1)"; assert_eq "$?" 0 "重新起 pane 再合併: $out"
assert_grep '^agent start x ' "$OPSX_FAKE_LOG"
assert_eq "$(grep '^agent prompt x ' "$OPSX_FAKE_LOG" | head -1)" "agent prompt x /opsx-workflow:babysit merge abc1234def" "第一句是合併這個版本"
assert_eq "$(jq -r '."Acmecorp-AI/x".merge_approved' "$PD/authz.json")" abc1234def
# --- 代管卡（auto-dispatch）：送給 herdr_name，prompt 帶 slug ---
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"claude","grants":[],"via":"p","herdr_name":"p"}}' > "$OPSX_STATE_DIR/dispatch.json"; : > "$OPSX_FAKE_LOG"
out="$(opsx merge x 2>&1)"; assert_eq "$?" 0 "代管卡 merge: $out"
assert_grep '^agent prompt p /opsx-workflow:babysit merge abc1234def x$' "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."Acmecorp-AI/x".merge_approved' "$PD/authz.json")" abc1234def

# --- 受保護位置寫不進去（沙盒內）：非零退出、訊息含路徑，什麼都不改、不送 prompt ---
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
rm -rf "$PD"; mkdir -p "$PD"; chmod 500 "$PD"; : > "$OPSX_FAKE_LOG"
cp "$C/decisions.tsv" "$FX/before.tsv"; cp "$OPSX_STATE_DIR/dispatch.json" "$FX/dispatch.before"
out="$(opsx merge x 2>&1)"; [ $? -ne 0 ] || fail "受保護位置唯讀要非零退出"
echo "$out" | grep -qF "$PD" || fail "訊息要含受保護路徑: $out"
cmp -s "$C/decisions.tsv" "$FX/before.tsv" || fail "decisions 不該變"
cmp -s "$OPSX_STATE_DIR/dispatch.json" "$FX/dispatch.before" || fail "dispatch.json 不該變"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG" || true)" 0
chmod 700 "$PD"
echo ok
