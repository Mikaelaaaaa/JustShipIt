#!/usr/bin/env bash
# MR 全綠、report.md 留了要人決定的項目、沒有 gate、pane 沒在改：waiting.type 是 report 待你決定，進待處理。
# 驗收：openspec/changes/me-20261120-1456/specs/board-collect/spec.md「report 留了要人決定的項目算待處理」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr glab gh
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
export OPSX_MR_CACHE_TTL=0
mkdir -p "$OPSX_STATE_DIR"

q() { printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
for k in sys.argv[1].split("."):
    d=d[int(k)] if isinstance(d,list) else d[k]
print(json.dumps(d,ensure_ascii=False,sort_keys=True) if isinstance(d,(dict,list,bool)) or d is None else d)' "$2"; }
card() { printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
c=[c for c in d["cards"] if c["repo"]==sys.argv[1] and c["slug"]==sys.argv[2]]
print(json.dumps(c[0],ensure_ascii=False) if c else "null")' "$2" "$3"; }

ROOT="$FX/code"; mkdir -p "$ROOT/r/.git"
export OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_TEST_GLAB_JSON_BY_IID="$FX/mr-"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$FX/mr-31.json"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"running"},"unresolved_discussions_count":0}' > "$FX/mr-32.json"
mk() { # <slug> <iid>：Consider 留一項沒處理、邏輯表對應 head
  local d="$ROOT/r/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-17\nkind: dev\n' > "$d/.openspec.yaml"
  printf '## 一句話\n\n%s\n' "$1" > "$d/inbox.md"
  printf '## 1\n\n- [x] 1.1 a\n' > "$d/tasks.md"
  printf '# Review\n\n## 四桶\n### 待修（範圍內）\n### Consider\n- a.ts:3 測試沒蓋到空字串\n\n## MR\nhttps://gitlab.example.com/acmecorp/r/-/merge_requests/%s\n\n## 邏輯表\nopenspec/changes/%s/logic-map.md · abc1234\n' "$2" "$1" > "$d/report.md"; fx_approve "$ROOT/r" "$1" abc1234def
  printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' > "$d/logic-map.md"
}
mk idle 31
mk working 31
mk running 32
mk nodisp 31
mk stopped 31
printf '{"r/idle":{"pane":"p1","mode":"autopilot"},"r/working":{"pane":"p2","mode":"autopilot"},"r/running":{"pane":"p1","mode":"autopilot"},"r/stopped":{"pane":"p1","mode":"stopped"}}' > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
printf '{"id":"cli:agent:list","result":{"agents":[{"pane_id":"p1","agent_status":"idle"},{"pane_id":"p2","agent_status":"working"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"

J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect rc: $J"

C="$(card "$J" r idle)"
assert_eq "$(q "$C" waiting.type)" "report 待你決定" "report 留了項目、pane 閒著：$C"
assert_eq "$(q "$C" section)" 待處理
assert_eq "$(q "$C" waiting.gate_id)" null "不是 gate"
assert_eq "$(q "$C" waiting.options)" '["開啟 pane"]'
assert_eq "$(q "$C" waiting.question)" "report.md 有留給人決定的項目"
C="$(card "$J" r working)"
assert_eq "$(q "$C" waiting)" null "agent 還在改不算待處理"
assert_eq "$(q "$C" section)" 進行中
assert_eq "$(q "$(card "$J" r running)" waiting)" null "MR 沒全綠不算 report 待你決定"
# 沒有 pane（沒派出、被停掉）：只有「開啟 pane」可按也沒用，不標
assert_eq "$(q "$(card "$J" r nodisp)" waiting)" null "沒派出的卡不標 report 待你決定"
assert_eq "$(q "$(card "$J" r stopped)" waiting)" null "停掉的卡不標 report 待你決定"
# herdr 讀不到：分不出 pane 在不在，也不標
J="$(OPSX_TEST_HERDR_LIST_FAIL='socket gone' opsx collect --root "$ROOT")"
assert_eq "$(q "$(card "$J" r idle)" waiting)" null "herdr 讀不到不標 report 待你決定"

# 邏輯表 Review Findings 的每一列都擋，決定欄行尾是「· 開卡 <slug>」的不擋（主 change design D4）
# 驗收：specs/logic-map-merge-check/spec.md「Review Findings 列擋合併」「沒有待改的項目不擋」「表頭與分隔列不算一列」「舊格式邏輯表擋合併」
mkm() { # <slug> <Review Findings 段的內容>：report 沒有待決項、邏輯表對應 head
  mk "$1" 31
  local d="$ROOT/r/openspec/changes/$1"
  printf '# Review\n\n## 四桶\n### 待修（範圍內）\n### Consider\n\n## MR\nhttps://gitlab.example.com/acmecorp/r/-/merge_requests/31\n\n## 邏輯表\nopenspec/changes/%s/logic-map.md · abc1234\n' "$1" > "$d/report.md"; fx_approve "$ROOT/r" "$1" abc1234def
  printf '# PR Review｜x\n\n### Review Findings\n\n%s\n\n### Business Model\n\n| 業務維度 | 模型 |\n|---|---|\n| 誰看得到 | 待決定 |\n\n# F01｜甲\n\n照 design D：D1 照 design D2\n\n協調者代決：design D3\n' "$2" > "$d/logic-map.md"
  printf '## logic-map-undecided-r1\ntype: decision\nstatus: answered\n寫回: 2026-11-23 · D9\n\n## logic-map-undecided-r3\ntype: decision\nstatus: answered\n寫回: 2026-11-23 · D10\n\n## logic-map-undecided-r5\ntype: decision\nstatus: answered\nanswer: 1A\n' > "$d/gates.md"
}
H=$'| ID | 功能 | 問題 | 影響 | 決定 |\n|---|---|---|---|---|'
row() { printf '| %s | F01 D4 | 以後都照這個判斷。 | 管理員看不到。 | %s |' "$1" "$2"; }
mkm ok-empty '沒有待改的項目'
mkm ok-header-only "$H"
mkm ok-card "$H"$'\n'"$(row R01 '待決定 · 開卡 agent-20261123-1200')"
mkm ok-bug-card "$H"$'\n'"$(row R01 '要改：違反 design D3 · 開卡 agent-20261123-1200')"
mkm ok-nodesign "$H"$'\n'"$(row R01 '待決定（沒有 design.md） · 開卡 agent-20261123-1200')"
mkm ok-multi "$H"$'\n'"$(row R01 '待決定 · 開卡 agent-20261123-1200')"$'\n'"$(row R02 '要改：違反 design D3 · 開卡 agent-20261123-1300')"
mkm no-plain "$H"$'\n'"$(row R01 '待決定')"
mkm no-bug "$H"$'\n'"$(row R01 '要改：違反 design D3')"
mkm no-nodesign "$H"$'\n'"$(row R01 '待決定（沒有 design.md）')"
mkm no-gate "$H"$'\n'"$(row R01 '待決定 · gate logic-map-undecided-r3')"
mkm no-unwritten "$H"$'\n'"$(row R01 '待決定 · gate logic-map-undecided-r5')"
mkm no-ghost "$H"$'\n'"$(row R01 '待決定 · gate logic-map-undecided-r9')"
mkm no-midline "$H"$'\n'"$(row R01 '待決定 · 開卡 agent-20261123-1200 之後再說')"
mkm no-multi "$H"$'\n'"$(row R01 '待決定 · 開卡 agent-20261123-1200')"$'\n'"$(row R02 '待決定')"
mkm no-fix-and-plain "$H"$'\n'"$(row R01 '要改：違反 design D3')"$'\n'"$(row R02 '待決定')"
mkm no-word "$H"$'\n'"| R01| F01 D4 | 描述裡寫著 · 開卡 agent-20261123-1200 | 管理員看不到。 | 待決定 |"
mk no-both 31
printf '# PR Review｜x\n\n### Review Findings\n\n%s\n%s\n' "$H" "$(row R01 '待決定')" > "$ROOT/r/openspec/changes/no-both/logic-map.md"
# 標題多行尾空白也認得到：是新格式，照列擋
mkm no-heading-space ''
printf '# PR Review｜x\n\n### Review Findings \n\n%s\n%s\n' "$H" "$(row R01 '待決定')" > "$ROOT/r/openspec/changes/no-heading-space/logic-map.md"
# 舊格式（沒有 Review Findings）：不是可以合併，要重產
mkm no-old-format ''
printf '# 邏輯表\n\n### ⚠ 要看的地方\n- 沒經過決定。D4：以後都 判斷 · 開卡 agent-20261123-1200\n' > "$ROOT/r/openspec/changes/no-old-format/logic-map.md"
DISP='{'
for s in ok-empty ok-header-only ok-card ok-bug-card ok-nodesign ok-multi no-plain no-bug no-fix-and-plain no-nodesign no-gate no-unwritten no-ghost no-midline no-multi no-word no-both no-heading-space; do DISP="$DISP\"r/$s\":{\"pane\":\"p1\",\"mode\":\"autopilot\"},"; done
printf '%s"r/no-old-format":{"pane":"p1","mode":"autopilot"}}' "$DISP" > "$OPSX_STATE_DIR/dispatch.json"
J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect rc: $J"
assert_eq "$(q "$(card "$J" r ok-empty)" waiting.type)" 可以合併 "只寫沒有待改的項目"
assert_eq "$(q "$(card "$J" r ok-header-only)" waiting.type)" 可以合併 "表頭與分隔列不算一列"
assert_eq "$(q "$(card "$J" r ok-card)" waiting.type)" 可以合併 "決定欄行尾 · 開卡"
assert_eq "$(q "$(card "$J" r ok-bug-card)" waiting.type)" 可以合併 "要改的列移到別張卡也算處理完"
assert_eq "$(q "$(card "$J" r ok-nodesign)" waiting.type)" 可以合併 "沒有 design.md 的列開了卡"
assert_eq "$(q "$(card "$J" r ok-multi)" waiting.type)" 可以合併 "每一列都開了卡"
C="$(card "$J" r no-plain)"
assert_eq "$(q "$C" waiting.type)" "report 待你決定" "待決定的列：$C"
assert_eq "$(q "$C" waiting.question)" "邏輯表有沒經過決定的項目沒處理"
assert_eq "$(q "$C" waiting.options)" '["開啟 pane"]'
assert_eq "$(q "$C" section)" 待處理
# 只剩要改的列沒開卡：該動手的是 agent，不標 report 待你決定，在等待中等 agent 修
# 驗收：opsx-runtime-fixes specs/collect-chain-workplan/spec.md「只剩要改列（正例）」「有待決定列仍標待你決定（反例）」
C="$(card "$J" r no-bug)"
assert_eq "$(q "$C" waiting)" null "只剩要改列不標待你決定：$C"
assert_eq "$(q "$C" section)" 等待中 "只剩要改列：$C"
assert_eq "$(q "$C" hold)" "等 agent 修" "只剩要改列：$C"
assert_eq "$(q "$C" needs_you)" false
C="$(card "$J" r no-fix-and-plain)"
assert_eq "$(q "$C" waiting.type)" "report 待你決定" "要改列旁邊還有待決定列：$C"
assert_eq "$(q "$C" waiting.question)" "邏輯表有要改的列沒處理、邏輯表有沒經過決定的項目沒處理"
assert_eq "$(q "$C" section)" 待處理
for s in no-nodesign no-gate no-unwritten no-ghost no-midline no-multi no-word no-heading-space; do
  C="$(card "$J" r "$s")"
  assert_eq "$(q "$C" waiting.type)" "report 待你決定" "$s 要擋：$C"
  assert_eq "$(q "$C" waiting.question)" "邏輯表有沒經過決定的項目沒處理" "$s"
done
# 跟 report 待決項同時存在：問題欄用「、」列出每一條
C="$(card "$J" r no-both)"
assert_eq "$(q "$C" waiting.type)" "report 待你決定" "兩條都在：$C"
assert_eq "$(q "$C" waiting.question)" "邏輯表有沒經過決定的項目沒處理、report.md 有留給人決定的項目"
# 舊格式只剩要重產：跟邏輯表過期一樣不標 report 待你決定，也不是可以合併
assert_eq "$(q "$(card "$J" r no-old-format)" waiting)" null "舊格式邏輯表不是可以合併"
assert_eq "$(q "$(card "$J" r no-old-format)" hold)" "等協調者：邏輯表格式不對" "舊格式邏輯表沒有 skill 能自己重產"

# 疊在還沒合的依賴上（design D12）：依賴沒合只擋合併，邏輯表待決定的列照樣標 report 待你決定
mkm stacked "$H"$'\n'"$(row R01 '待決定')"
mkm stacked-clean '沒有待改的項目'
mk upx 31
cat > "$ROOT/r/openspec/workplan.yaml" <<'EOF'
features:
  - name: f
    prs:
      - name: upx
        branch: feat/upx/m
        status: pending
        depends-on: []
        changes:
          - name: upx
            status: done
      - name: stacked
        branch: feat/stacked/m
        status: pending
        depends-on: [upx]
        changes:
          - name: stacked
            status: done
      - name: stacked-clean
        branch: feat/stacked-clean/m
        status: pending
        depends-on: [upx]
        changes:
          - name: stacked-clean
            status: done
EOF
printf '{"r/stacked":{"pane":"p1","mode":"autopilot"},"r/stacked-clean":{"pane":"p1","mode":"autopilot"}}' > "$OPSX_STATE_DIR/dispatch.json"
J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect rc: $J"
C="$(card "$J" r stacked)"
assert_eq "$(q "$C" waiting.type)" "report 待你決定" "依賴沒合、邏輯表有待決定的列：$C"
assert_eq "$(q "$C" waiting.question)" "依賴 upx 還沒合、邏輯表有沒經過決定的項目沒處理" "問題欄連同依賴那條列出"
# 只剩依賴沒合：不是可以合併，也沒有要人決定的事
assert_eq "$(q "$(card "$J" r stacked-clean)" waiting)" null "只有依賴沒合不標 report 待你決定"

# 每條 report 類條件都有處理者，hold 寫出該做的動作（suite-only-blocker-hidden design D1–D4）
# 驗收：suite-only-blocker-hidden specs/board-collect/spec.md「每條沒人認領的條件各有自己的 hold」一般與邊界場景、「旁邊有要人決定的項目時照舊要人看 report（反例）」
mkr() { # <slug> <審後 sha> <## MR 多加的行> <## 邏輯表那一行> <Review Findings 段的內容，空字串是舊格式> <Consider 的項目>
  mk "$1" 31
  local d="$ROOT/r/openspec/changes/$1"
  printf '# Review\n\n## 四桶\n### 待修（範圍內）\n### Consider\n%s\n\n## MR\nhttps://gitlab.example.com/acmecorp/r/-/merge_requests/31\n%s\n\n## 邏輯表\n%s\n' "$6" "$3" "$4" > "$d/report.md"; fx_approve "$ROOT/r" "$1" "$2"
  if [ -n "$5" ]; then printf '# PR Review｜x\n\n### Review Findings\n\n%s\n' "$5" > "$d/logic-map.md"
  else printf '# 邏輯表\n\n### ⚠ 要看的地方\n- 舊格式\n' > "$d/logic-map.md"; fi
}
OK_MAP() { printf 'openspec/changes/%s/logic-map.md · abc1234' "$1"; }
FAIL_SUITE='全套：pass=9 fail=1 · abc1234'
mkr h-suite abc1234def "$FAIL_SUITE" "$(OK_MAP h-suite)" '沒有待改的項目' ''
mkr h-after 9999999 '' "$(OK_MAP h-after)" '沒有待改的項目' ''
mkr h-map abc1234def '' "$(OK_MAP someone-else)" '沒有待改的項目' ''
mkr h-fix abc1234def '' "$(OK_MAP h-fix)" "$H"$'\n'"$(row R01 '要改：違反 design D3')" ''
mkr h-format abc1234def '' "$(OK_MAP h-format)" '' ''
mkr h-fix-suite abc1234def "$FAIL_SUITE" "$(OK_MAP h-fix-suite)" "$H"$'\n'"$(row R01 '要改：違反 design D3')" ''
mkr h-suite-format abc1234def "$FAIL_SUITE" "$(OK_MAP h-suite-format)" '' ''
mkr h-suite-review abc1234def "$FAIL_SUITE" "$(OK_MAP h-suite-review)" '沒有待改的項目' '- a.ts:3 測試沒蓋到空字串'
# 全套在背景跑（D6）：有「等背景」停住紀錄時維持等背景工作，沒有時交給 agent 跑全套
# 全套行讀不懂（mergeready FULL_SUITE_UNREADABLE）也交給 agent 跑全套：計數不是 pass= fail=、行尾的說明用半形括號
# （全形括號的說明 mergeready 已經放行）；旁邊有要改的列時照 D4 先送 pr
mkr h-suite-garbled abc1234def '全套：跑了一半 · abc1234' "$(OK_MAP h-suite-garbled)" '沒有待改的項目' ''
mkr h-suite-note abc1234def '全套：pass=10 fail=0 · abc1234 (main 上重跑過)' "$(OK_MAP h-suite-note)" '沒有待改的項目' ''
mkr h-fix-garbled abc1234def '全套：跑了一半 · abc1234' "$(OK_MAP h-fix-garbled)" "$H"$'\n'"$(row R01 '要改：違反 design D3')" ''
mkr h-bg abc1234def '全套：running · abc1234' "$(OK_MAP h-bg)" '沒有待改的項目' ''
mkr h-run abc1234def '全套：running · abc1234' "$(OK_MAP h-run)" '沒有待改的項目' ''
# 邏輯表那一行已經指到本卡時 pr 5c 不重產（D3）：檔案不見、行尾多了字，都交協調者
mkr h-map-gone abc1234def '' "$(OK_MAP h-map-gone)" '沒有待改的項目' ''
mv "$ROOT/r/openspec/changes/h-map-gone/logic-map.md" "$ROOT/r/openspec/changes/h-map-gone/logic-map.old"
mkr h-map-tail abc1234def '' "$(OK_MAP h-map-tail)（重產中）" '沒有待改的項目' ''
# 殘留的等背景紀錄只擋 babysit 處理的 hold，pr 處理的照常交回（D6）
mkr h-fix-bg abc1234def '' "$(OK_MAP h-fix-bg)" "$H"$'\n'"$(row R01 '要改：違反 design D3')" ''
mkdir -p "$OPSX_STATE_DIR/stop-said"
printf '等背景工作（babysit 站）\n2026-12-25T10:00:00+08:00\n' > "$OPSX_STATE_DIR/stop-said/r-h-bg"
printf '等背景工作（babysit 站）\n2026-12-25T10:00:00+08:00\n' > "$OPSX_STATE_DIR/stop-said/r-h-fix-bg"
DISP='{'
for s in h-suite h-after h-map h-fix h-format h-fix-suite h-suite-format h-suite-review h-suite-garbled h-suite-note h-fix-garbled h-bg h-map-gone h-map-tail h-fix-bg; do DISP="$DISP\"r/$s\":{\"pane\":\"p1\",\"mode\":\"autopilot\"},"; done
printf '%s"r/h-run":{"pane":"p1","mode":"autopilot"}}' "$DISP" > "$OPSX_STATE_DIR/dispatch.json"
J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect rc: $J"
hold_is() { # <slug> <hold> <說明>
  local C; C="$(card "$J" r "$1")"
  assert_eq "$(q "$C" waiting)" null "$3 不標要人：$C"
  assert_eq "$(q "$C" section)" 等待中 "$3：$C"
  assert_eq "$(q "$C" hold)" "$2" "$3：$C"
  assert_eq "$(q "$C" needs_you)" false "$3"
}
hold_is h-suite "等 agent 跑全套" "只剩全套沒過"
hold_is h-after "等 agent 判審後改動" "只剩審後改動沒判"
hold_is h-map "等 agent 產邏輯表" "只剩邏輯表沒產好"
hold_is h-fix "等 agent 修" "只剩要改的列"
hold_is h-format "等協調者：邏輯表格式不對" "只剩邏輯表格式不對"
hold_is h-fix-suite "等 agent 修" "要改的列加全套沒過，pr 先於 babysit"
hold_is h-suite-format "等 agent 跑全套" "全套沒過加格式不對，agent 先於協調者"
hold_is h-suite-garbled "等 agent 跑全套" "全套行的計數讀不懂"
hold_is h-suite-note "等 agent 跑全套" "全套行行尾多了半形括號的說明"
hold_is h-fix-garbled "等 agent 修" "全套行讀不懂加要改的列，pr 先於 babysit"
hold_is h-map-gone "等協調者：邏輯表沒產" "那一行指到本卡但檔案不見"
hold_is h-map-tail "等協調者：邏輯表沒產" "那一行指到本卡但行尾多字"
hold_is h-fix-bg "等 agent 修" "要改的列加殘留的等背景紀錄"
C="$(card "$J" r h-suite-review)"
assert_eq "$(q "$C" waiting.type)" "report 待你決定" "全套沒過旁邊有要人決定的項目：$C"
assert_eq "$(q "$C" section)" 待處理 "全套沒過旁邊有要人決定的項目：$C"
# 驗收：suite-only-blocker-hidden specs/board-collect/spec.md「全套在背景跑（正例）」「running 行留著但沒有背景紀錄（反例）」
assert_eq "$(q "$(card "$J" r h-bg)" hold)" "等背景工作" "全套在背景跑"
assert_eq "$(q "$(card "$J" r h-run)" hold)" "等 agent 跑全套" "running 行留著但沒有背景紀錄"
echo "collect-report-needs-you ok"
