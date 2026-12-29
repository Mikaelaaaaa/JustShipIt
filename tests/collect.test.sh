#!/usr/bin/env bash
# opsx collect：三個來源投影成一份 JSON。驗收：specs/board-collect/spec.md 全部 Scenario（herdr-board 2.2）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr glab gh
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
export OPSX_MR_CACHE_TTL=0

q() { printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
for k in sys.argv[1].split("."):
    d=d[int(k)] if isinstance(d,list) else d[k]
print(json.dumps(d,ensure_ascii=False,sort_keys=True) if isinstance(d,(dict,list,bool)) or d is None else d)' "$2"; }
card() { printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
c=[c for c in d["cards"] if c["repo"]==sys.argv[1] and c["slug"]==sys.argv[2]]
print(json.dumps(c[0],ensure_ascii=False) if c else "null")' "$2" "$3"; }

ROOT="$FX/code"; mkdir -p "$ROOT/a/openspec/changes/archive" "$ROOT/b/openspec/changes" "$ROOT/c" "$ROOT/a-wt/openspec/changes/x9" "$OPSX_STATE_DIR"
mkdir -p "$ROOT/a/.git" "$ROOT/b/.git"; printf 'gitdir: %s/a/.git/worktrees/x9\n' "$ROOT" > "$ROOT/a-wt/.git"   # a-wt 是 linked worktree，不是 repo
printf 'schema: opsx\n' > "$ROOT/a-wt/openspec/changes/x9/.openspec.yaml"; printf '## 一句話\n\nworktree 的\n' > "$ROOT/a-wt/openspec/changes/x9/inbox.md"
# 舊 schema 的 change（spec-driven，沒 inbox.md）：只計數不當卡
mkdir -p "$ROOT/a/openspec/changes/old-1" "$ROOT/a/openspec/changes/old-2"
for o in old-1 old-2; do printf 'schema: spec-driven\n' > "$ROOT/a/openspec/changes/$o/.openspec.yaml"; printf '## 1\n\n- [ ] 1.1 a\n' > "$ROOT/a/openspec/changes/$o/tasks.md"; done
mkcard() { # <repo> <slug> [title]
  local d="$ROOT/$1/openspec/changes/$2"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$d/.openspec.yaml"
  printf -- '---\ntype: 功能\nsource: me\nfound: 2026-11-04\nrelated:\n---\n\n## 一句話\n\n%s\n\n## 證據\n\n- x\n' "${3:-$2 的一句話}" > "$d/inbox.md"
  printf '%s' "$d"
}
# x1：只有 inbox
mkcard a x1 "第一張" >/dev/null
# x2：apply 中、授權 gate 開著
D=$(mkcard a x2); printf '## 1\n\n- [ ] 1.1 a\n  - 驗收：R\n  - 測試：t\n' > "$D/tasks.md"
cat > "$D/gates.md" <<'EOF'
## g1
type: approval
action: push
status: open
問題: 要 push 分支到 gitlab 才能開 MR
建議: 允許
證據: tests 全綠，diff 只有 bin/
風險: 低，分支是自己的
預設: 不 push，先做 1.2
EOF
# x3：決定 gate，三個選項
D=$(mkcard a x3); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
cat > "$D/gates.md" <<'EOF'
## g2
type: decision
status: open
問題: 快取放哪
選項: 記憶體 | 檔案 (Recommended) | redis
建議: 檔案
證據: 單機
判斷:
  記憶體 | 規格沒寫 | ponytail：違反 | 不選
  檔案 | 規格沒寫 | ponytail：符合 | 選
風險: 無
預設: 檔案
EOF
# x4：MR 全綠、已派出
D=$(mkcard a x4); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"
printf '{"phase":"pr","step":"5","total":"5","label":"可以合併","tests":"green","at":"2026-11-05T10:00:00+08:00"}' > "$D/status.json"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/a/-/merge_requests/7\n\n## 邏輯表\nopenspec/changes/x4/logic-map.md · aaa1111\n' > "$D/report.md"; printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' >"$D/logic-map.md"
fx_approve "$ROOT/a" x4 aaa1111def
# x5：archive；另外塞 3 張更舊的，cap 設 2 時只留最新 2 張
D="$ROOT/a/openspec/changes/archive/2026-11-01-x5"; mkdir -p "$D"; printf 'schema: opsx\nkind: chore\n' > "$D/.openspec.yaml"; printf '## 一句話\n\n舊的\n' > "$D/inbox.md"
for i in 1 2 3; do D2="$ROOT/a/openspec/changes/archive/2026-10-0$i-old$i"; mkdir -p "$D2"; printf 'schema: opsx\n' > "$D2/.openspec.yaml"; touch -t "2026100${i}0000" "$D2"; done; touch "$D"
# x6：已經 answered 的 gate 不算待處理；x7：action=merge 的 approval gate 沒有「這個 repo 永遠」
D=$(mkcard a x6); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"; printf '## g1\ntype: approval\naction: push\nstatus: answered\nanswer: 允許\n' > "$D/gates.md"
D=$(mkcard a x7); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"; printf '## g1\ntype: approval\naction: merge\nstatus: open\n問題: 合併？\n' > "$D/gates.md"
# x10：兩個 open gate（一個有 opened_at）、一個 answered
D=$(mkcard a x10); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: approval\naction: push\nstatus: open\nopened_at: 2026-11-06T10:00:00+08:00\n問題: push？\n\n## g2\ntype: decision\nstatus: open\n問題: 哪個？\n\n## g3\ntype: decision\nstatus: answered\nopened_at: 2026-11-06T09:00:00+08:00\nanswer: A\n' > "$D/gates.md"
# y1：派出、herdr blocked、沒 gate
D=$(mkcard b y1); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
# x8：explore 過（有 explore.md）沒派出 → 待指派；x9：上游已關閉、註解已刪，仍在收件匣
D=$(mkcard a x8); printf '## 已知\n\n## 待決\n\n## 不做\n' > "$D/explore.md"
D=$(mkcard a x9 "關掉的"); printf -- '---\ntype: 功能\nsource: gitlab:a#412\nfound: 2026-11-04\nupstream: closed\nstale: true\n---\n\n## 一句話\n\n關掉的\n' > "$D/inbox.md"
# y3：只有 inbox，但已派出 → 待指派（還沒到 apply）
mkcard b y3 >/dev/null
# y2：MR pipeline 紅、已派出
D=$(mkcard b y2); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/b/-/merge_requests/8\n\n## 邏輯表\nopenspec/changes/y2/logic-map.md · aaa1111\n' > "$D/report.md"; fx_approve "$ROOT/b" y2 aaa1111def

printf '[repos]\n"a" = "develop"\n' > "$OPSX_STATE_DIR/workspaces.toml"
printf '[repos."a"]\npush = true\nmr = false\n' > "$PGRANTS"
# state 目錄的 grants.toml 不再是授權來源：看板只讀受保護位置（state-file-protection specs/protected-repo-grants）
printf '[repos."a"]\nmr = true\nmigrate = true\n' > "$OPSX_STATE_DIR/grants.toml"
cat > "$OPSX_STATE_DIR/dispatch.json" <<'EOF'
{"a/x4":{"workspace":"develop","tab":"t1","pane":"p4","agent":"x4","model":"claude-opus-5-5","mode":"autopilot","kind":"dev","branch":"feat/x4/mikaela","grants":["push"],"started_at":"2026-11-05T09:00:00+08:00"},
 "b/y1":{"workspace":"b","tab":"t2","pane":"p9","agent":"y1","model":"claude-sonnet-5-5","mode":"drive","kind":"dev","branch":"feat/y1/mikaela","grants":[],"started_at":"2026-11-05T09:30:00+08:00"},
 "b/y3":{"workspace":"b","tab":"t4","pane":"p6","agent":"y3","model":"claude-opus-5-5","mode":"interactive","kind":"dev","branch":"feat/y3/mikaela","grants":[],"started_at":"2026-11-05T08:00:00+08:00"},
 "b/y2":{"workspace":"b","tab":"t3","pane":"p5","agent":"y2","model":"claude-opus-5-5","mode":"interactive","kind":"dev","branch":"feat/y2/mikaela","grants":[],"started_at":"2026-11-05T08:00:00+08:00"}}
EOF
# glab：iid 7 全綠、8 pipeline 紅（fake glab 依 iid 讀不同檔）
export OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_TEST_GLAB_JSON_BY_IID="$FX/mr-"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"aaa1111def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0,"created_at":"2026-11-05T01:10:00.000Z","merged_at":null}' > "$FX/mr-7.json"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"bbb222","head_pipeline":{"status":"failed"},"unresolved_discussions_count":0}' > "$FX/mr-8.json"
# herdr：x4 working、y1 blocked、foo 沒對到卡
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
# 真格式（tests/fakes/herdr-samples/agent-list.json）：result.agents[].pane_id，沒有 agent 名字
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"p4","tab_id":"t1","workspace_id":"develop","agent_status":"working","cwd":"/x","terminal_title_stripped":"x4"},{"agent":"claude","pane_id":"p9","agent_status":"blocked","cwd":"/y","terminal_title_stripped":"y1"},{"agent":"claude","pane_id":"p7","workspace_id":"w9","agent_status":"idle","cwd":"/Users/me","terminal_title_stripped":"foo"},{"agent":"claude","name":"opsx-coordinator","pane_id":"p8","workspace_id":"w9","agent_status":"idle","cwd":"/Users/me","terminal_title_stripped":"Opsx coordinator session duties"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"

# ---------- 在 herdr 內 ----------
export HERDR_ENV=1
J="$(opsx collect --root "$ROOT")"; rc=$?; assert_eq "$rc" 0 "collect rc: $J"

# gate 與 MR 的時間（specs/board-collect「gate 與 MR 的時間」）
assert_eq "$(q "$(card "$J" a x10)" open_gates)" '[{"id": "g1", "opened_at": "2026-11-06T10:00:00+08:00"}, {"id": "g2", "opened_at": null}]'
assert_eq "$(q "$(card "$J" a x1)" open_gates)" '[]'
assert_eq "$(q "$(card "$J" a x4)" mr.created_at)" "2026-11-05T01:10:00.000Z"
assert_eq "$(q "$(card "$J" a x4)" mr.merged_at)" null

# 範圍：只有 a、b；a 掛 develop，b 沒掛；a-wt 是 worktree 不算 repo；舊 schema 只計數
assert_eq "$(q "$J" scopes)" '[{"repos": ["a"], "workspace": "develop"}, {"repos": ["b"], "workspace": null}]'
assert_eq "$(q "$J" repo_paths)" "{\"a\": \"$(cd "$ROOT/a" && pwd -P)\", \"b\": \"$(cd "$ROOT/b" && pwd -P)\"}"
assert_eq "$(q "$J" worktrees_skipped)" '["a-wt"]'; assert_eq "$(card "$J" a-wt x9)" null
assert_eq "$(q "$J" legacy)" '{"a": 2}'; assert_eq "$(card "$J" a old-1)" null
# archive cap：預設 30 全在；設 2 只留最新的 x5 與 old3
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(sum(1 for c in json.load(sys.stdin)["cards"] if c["section"]=="已完成"))')" 4
J3="$(OPSX_COLLECT_ARCHIVE_CAP=2 opsx collect --root "$ROOT")"
assert_eq "$(printf '%s' "$J3" | python3 -I -c 'import json,sys;print(sorted(c["slug"] for c in json.load(sys.stdin)["cards"] if c["section"]=="已完成"))')" "['old3', 'x5']"
# answered 的 gate 不是待處理；merge gate 沒有授權選項（只留拒絕）
C="$(card "$J" a x6)"; assert_eq "$(q "$C" waiting)" null; assert_eq "$(q "$C" section)" 待指派
C="$(card "$J" a x7)"; assert_eq "$(q "$C" waiting.options)" '["拒絕"]' "merge 不在授權動作內，沒有授權選項"

# 節點與分段
C="$(card "$J" a x1)"; assert_eq "$(q "$C" stage)" explore; assert_eq "$(q "$C" section)" 收件匣; assert_eq "$(q "$C" title)" 第一張
assert_eq "$(q "$C" source)" me; assert_eq "$(q "$C" upstream)" null; assert_eq "$(q "$C" stale)" false
assert_eq "$(q "$C" waiting)" null; assert_eq "$(q "$C" dispatch)" null; assert_eq "$(q "$C" agent_status)" null; assert_eq "$(q "$C" kind)" dev
C="$(card "$J" a x8)"; assert_eq "$(q "$C" stage)" grill; assert_eq "$(q "$C" section)" 待指派
C="$(card "$J" a x9)"; assert_eq "$(q "$C" section)" 收件匣; assert_eq "$(q "$C" upstream)" closed; assert_eq "$(q "$C" stale)" true; assert_eq "$(q "$C" source)" "gitlab:a#412"
C="$(card "$J" b y3)"; assert_eq "$(q "$C" stage)" explore; assert_eq "$(q "$C" section)" 待指派
# 排序：待處理 · 進行中 · 等待中 · 待指派 · 收件匣 · 已完成
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys
s=[]
for c in json.load(sys.stdin)["cards"]:
    s.append(c["section"]) if not s or s[-1]!=c["section"] else None
print(" ".join(s))')" "待處理 進行中 等待中 待指派 收件匣 已完成"
C="$(card "$J" a x5)"; assert_eq "$(q "$C" stage)" archive; assert_eq "$(q "$C" section)" 已完成

# 等待授權
C="$(card "$J" a x2)"; assert_eq "$(q "$C" section)" 待處理
assert_eq "$(q "$C" waiting.type)" 等待授權; assert_eq "$(q "$C" waiting.gate_id)" g1
assert_eq "$(q "$C" waiting.options)" '["這次", "這張卡", "這個 repo 永遠", "拒絕"]'
assert_eq "$(q "$C" waiting.question)" "要 push 分支到 gitlab 才能開 MR"; assert_eq "$(q "$C" waiting.recommended)" 允許
assert_eq "$(q "$C" waiting.evidence)" "tests 全綠，diff 只有 bin/"; assert_eq "$(q "$C" waiting.risk)" "低，分支是自己的"
assert_eq "$(q "$C" waiting.default_if_unanswered)" "不 push，先做 1.2"; assert_eq "$(q "$C" waiting.action)" push

# 等待決定
C="$(card "$J" a x3)"; assert_eq "$(q "$C" waiting.type)" 等待決定
assert_eq "$(q "$C" waiting.options)" '["記憶體", "檔案", "redis"]'; assert_eq "$(q "$C" waiting.recommended)" 檔案
assert_eq "$(q "$C" waiting.evidence)" 單機 "協調者的 判斷: 區塊不併進證據欄"

# MR 全綠、邏輯表對應 head，但 agent 還在 working：不是可以合併（#196）
C="$(card "$J" a x4)"; assert_eq "$(q "$C" grants_repo)" '{"mr": false, "push": true}' "看板的 repo 層授權只讀受保護位置"
assert_eq "$(q "$C" waiting)" null "agent working 不標可以合併"; assert_eq "$(q "$C" section)" 進行中
assert_eq "$(q "$C" mr.conditions)" '{"no_conflicts": true, "not_draft": true, "opened": true, "pipeline": true, "threads": true}'
assert_eq "$(q "$C" mr.head_sha)" aaa1111def; assert_eq "$(q "$C" dispatch.pane)" p4; assert_eq "$(q "$C" dispatch.mode)" autopilot
assert_eq "$(q "$C" agent_status)" working; assert_eq "$(q "$C" status.phase)" pr; assert_eq "$(q "$C" dispatch.grants)" '["push"]'
# 最後輸出不在卡上：抽屜向 /api/output 取，collect 的卡沒有 last_output 鍵
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(sorted(c["slug"] for c in json.load(sys.stdin)["cards"] if "last_output" in c))')" "[]"

# 少一個條件 → 不進待處理；pipeline 已經失敗、pane 沒在工作，等協調者
C="$(card "$J" b y2)"; assert_eq "$(q "$C" waiting)" null; assert_eq "$(q "$C" section)" 等待中; assert_eq "$(q "$C" hold)" 等協調者
assert_eq "$(q "$C" mr.conditions.pipeline)" false; assert_eq "$(q "$C" mr.blocked_on)" pipeline; assert_eq "$(q "$C" agent_status)" unknown

# 終端機等待輸入
C="$(card "$J" b y1)"; assert_eq "$(q "$C" waiting.type)" 終端機等待輸入
assert_eq "$(q "$C" waiting.options)" '["開啟 pane", "停止", "重新指派"]'; assert_eq "$(q "$C" section)" 待處理

# 沒對到卡的 agent
# herdr 名是 opsx-coordinator 的是協調者 session：coordinator 為 true，看板放固定位置，不跟其他沒對到卡的 agent 混在一起
assert_eq "$(q "$J" unmatched_agents)" '[{"agent_status": "idle", "coordinator": false, "cwd": "/Users/me", "name": "foo", "orphan": false, "pane": "p7", "workspace": "w9"}, {"agent_status": "idle", "coordinator": true, "cwd": "/Users/me", "name": "Opsx coordinator session duties", "orphan": false, "pane": "p8", "workspace": "w9"}]'
# 真樣本也讀得懂（兩個 agent 都沒對到卡）
J2="$(OPSX_TEST_HERDR_AGENTS= opsx collect --root "$ROOT")"; assert_eq "$(q "$J2" unmatched_agents.0.pane)" "w1:p2"; assert_eq "$(q "$J2" unmatched_agents.1.name)" "Worktree cleanup"
assert_eq "$(q "$J" unfiled)" '[]' "沒有 unfiled/ 時是空陣列"
assert_eq "$(q "$J" last_sync)" null "沒有 sync.log 時是 null"
assert_eq "$(q "$J" errors)" '[]'
# 不寫檔（cache/ 與 fixture 的 python 除外）
[ "$(find "$OPSX_STATE_DIR" -type f ! -path '*/cache/*' ! -name '*.lock' ! -name python | wc -l | tr -d ' ')" = 3 ] || fail "collect 不該在 state 寫檔：$(find "$OPSX_STATE_DIR" -type f)"
[ -z "$(find "$ROOT" -newer "$OPSX_STATE_DIR/dispatch.json" -type f)" ] || fail "collect 不該動卡的檔"

# ---------- 待分類：unfiled/*.md 列出，dropped/ 不算 ----------
mkdir -p "$OPSX_STATE_DIR/unfiled/dropped"
printf -- '---\ntype: 功能\nsource: me\nfound: 2026-11-06\nrelated:\n---\n\n## 一句話\n\n試試看\n' > "$OPSX_STATE_DIR/unfiled/me-20261106-1430.md"
printf -- '---\nsource: me\n---\n\n## 一句話\n\n丟掉的\n' > "$OPSX_STATE_DIR/unfiled/dropped/me-20261105-0900.md"
J6="$(opsx collect --root "$ROOT")"
assert_eq "$(q "$J6" unfiled)" '[{"found": "2026-11-06", "slug": "me-20261106-1430", "source": "me", "title": "試試看"}]'
mv "$OPSX_STATE_DIR/unfiled" "$FX/unfiled-done"
# ---------- 上次同步：sync.log 最後一列 source = sync（debt.sh 自己的 debt 列不算） ----------
printf '2026-11-05T09:00:00+08:00\tsync\t5\t新建 5 · 更新 0 · 沒變 0 · 錯誤 1：glab: 沒登入\n2026-11-06T09:00:00+08:00\tsync\t2\t新建 2 · 更新 1 · 沒變 3 · 錯誤 0\n2026-11-06T09:00:01+08:00\tdebt\t0\t掃到 4 處 shortcut\n' > "$OPSX_STATE_DIR/sync.log"
J7="$(opsx collect --root "$ROOT")"
assert_eq "$(q "$J7" last_sync)" '{"at": "2026-11-06T09:00:00+08:00", "created": 2, "errors": 0, "first_error": "", "unchanged": 3, "updated": 1}'
mv "$OPSX_STATE_DIR/sync.log" "$FX/sync-done.log"
# ---------- 協調者存活（D26）：coordinator.log 最後一次「== 結束」超過 3 個週期是 coordinator_stale ----------
assert_eq "$(q "$J7" coordinator_stale)" true "沒有 coordinator.log 時算協調者停了"
assert_eq "$(q "$J7" coordinator_stale_minutes)" 30 "門檻分鐘數 = 3×REDISPATCH_MINUTES，給 banner 顯示"
ago_log() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now()-datetime.timedelta(minutes=int(sys.argv[1]))).strftime("%Y-%m-%d %H:%M:%S"))' "$1"; }
printf '%s == 結束：3 張卡，收尾 0 張\n%s -- 某張卡照建議答\n' "$(ago_log 40)" "$(ago_log 35)" > "$OPSX_STATE_DIR/coordinator.log"
assert_eq "$(q "$(opsx collect --root "$ROOT")" coordinator_stale)" true "最後結束在 40 分鐘前"
printf '%s == 結束：3 張卡，收尾 0 張\n' "$(ago_log 5)" >> "$OPSX_STATE_DIR/coordinator.log"
assert_eq "$(q "$(opsx collect --root "$ROOT")" coordinator_stale)" false "最後結束在 5 分鐘前"
printf '%s -- 開始一輪\n' "$(ago_log 1)" > "$OPSX_STATE_DIR/coordinator.log"
assert_eq "$(q "$(opsx collect --root "$ROOT")" coordinator_stale)" true "有 log 但沒有結束列"
mv "$OPSX_STATE_DIR/coordinator.log" "$FX/coordinator-done.log"
# ---------- dispatch-paused（使用者 2026-12-23 題 9A）：<state>/dispatch-paused 在時 dispatch_paused 是 true，給看板顯示「暫停派新卡」 ----------
assert_eq "$(q "$J7" dispatch_paused)" false "沒有 dispatch-paused 檔是 false"
: > "$OPSX_STATE_DIR/dispatch-paused"
assert_eq "$(q "$(opsx collect --root "$ROOT")" dispatch_paused)" true "有 dispatch-paused 檔是 true"
mv "$OPSX_STATE_DIR/dispatch-paused" "$FX/dispatch-paused-done"
# ---------- 主 checkout 落後（main-checkout-freshness「看板顯示主 checkout 落後」）：<state>/main-stale/<repo>.json 帶進 main_checkout_stale；壞掉記 errors ----------
assert_eq "$(q "$J7" main_checkout_stale)" '{}' "沒有落後狀態檔時是空物件"
mkdir -p "$OPSX_STATE_DIR/main-stale"
printf '{"behind":19,"reason":"沒 commit 的改動擋住 pull","files":["bin/lib/coordinate.py"],"since":"2026-12-23T10:00:00+08:00"}' > "$OPSX_STATE_DIR/main-stale/a.json"
# 已不登記的 repo 留下的檔不列（design D12）
printf '{"behind":3,"reason":"r","files":[],"since":"2026-12-01T10:00:00+08:00"}' > "$OPSX_STATE_DIR/main-stale/ghost.json"
JS="$(opsx collect --root "$ROOT")"
assert_eq "$(q "$JS" main_checkout_stale.a.behind)" 19
assert_eq "$(q "$JS" main_checkout_stale.a.files)" '["bin/lib/coordinate.py"]'
assert_eq "$(q "$JS" main_checkout_stale.a.reason)" '沒 commit 的改動擋住 pull'
assert_eq "$(python3 -I -c 'import json,sys; print(sorted(json.loads(sys.argv[1])["main_checkout_stale"]))' "$JS")" "['a']" "只列登記的 repo"
assert_eq "$(q "$JS" errors)" '[]'
printf '{' > "$OPSX_STATE_DIR/main-stale/b.json"
JS="$(opsx collect --root "$ROOT")"
assert_eq "$(q "$JS" main_checkout_stale.a.behind)" 19 "壞一個檔不影響別的 repo"
case "$(q "$JS" errors)" in *main-stale/b.json*) ;; *) fail "壞掉的落後狀態檔要進 errors：$(q "$JS" errors)" ;; esac
mv "$OPSX_STATE_DIR/main-stale" "$FX/main-stale-done"
# ---------- shortcut 快照 debt.json（debt-board-count）：沒有檔是 {}；有就帶出每筆的 file、line、limit、trigger；壞掉記 errors ----------
assert_eq "$(q "$J7" debt)" '{}' "沒有 debt.json 時 debt 是空物件"
printf '{"a":[{"file":"x.py","line":3,"comment":"單 worker, 量大再拆","limit":"單 worker","trigger":"量大再拆"},{"file":"y.py","line":9,"limit":"上限","trigger":""}],"b":[{"file":"z.py","line":1,"limit":"l","trigger":"t"}]}' > "$OPSX_STATE_DIR/debt.json"
J8="$(opsx collect --root "$ROOT")"
assert_eq "$(q "$J8" debt.a)" '[{"file": "x.py", "limit": "單 worker", "line": 3, "trigger": "量大再拆"}, {"file": "y.py", "limit": "上限", "line": 9, "trigger": ""}]'
assert_eq "$(q "$J8" debt.b.0.file)" z.py
assert_eq "$(q "$J8" errors)" '[]'
printf '{' > "$OPSX_STATE_DIR/debt.json"
J9="$(opsx collect --root "$ROOT")"
assert_eq "$(q "$J9" debt)" '{}' "debt.json 壞掉時 debt 是空物件"
case "$(q "$J9" errors.0.source)" in *debt.json) ;; *) fail "errors 要點名 debt.json：$(q "$J9" errors)" ;; esac
mv "$OPSX_STATE_DIR/debt.json" "$FX/debt-done.json"

# ---------- glab 讀不到：卡還在、errors 記 glab、exit 0 ----------
printf '' > "$FX/mr-7.json"
J4="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0
assert_eq "$(q "$(card "$J4" a x4)" mr.state)" none; assert_eq "$(q "$(card "$J4" a x4)" section)" 進行中
assert_eq "$(q "$J4" errors.0.source)" glab; q "$J4" errors.0.message | grep -q 'a/x4' || fail "glab error 要指名卡: $(q "$J4" errors)"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"aaa1111def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$FX/mr-7.json"
# herdr 有設但沒有 agent：都是 unknown，不報錯
printf '{"id":"cli:agent:list","result":{"agents":[],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"
J5="$(opsx collect --root "$ROOT")"; assert_eq "$(q "$(card "$J5" a x4)" agent_status)" unknown; assert_eq "$(q "$J5" errors)" '[]'
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"p4","agent_status":"working"},{"agent":"claude","pane_id":"p9","agent_status":"blocked"},{"agent":"claude","pane_id":"p7","agent_status":"idle","cwd":"/Users/me","workspace_id":"w9","terminal_title_stripped":"foo"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"

# ---------- 不在 pane 裡（HERDR_ENV 未設）也問 herdr ----------
export HERDR_ENV=""
: > "$OPSX_FAKE_LOG"
J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0
assert_eq "$(q "$(card "$J" a x4)" agent_status)" working
assert_eq "$(q "$J" errors)" '[]'
assert_grep '^agent list' "$OPSX_FAKE_LOG"

# ---------- herdr 叫不通：HERDR_ENV 設或未設都一樣，原文進 errors ----------
: > "$OPSX_FAKE_LOG"
J="$(OPSX_TEST_HERDR_LIST_FAIL='socket gone: /x/herdr.sock' opsx collect --root "$ROOT")"; assert_eq "$?" 0
assert_eq "$(q "$(card "$J" a x4)" agent_status)" null
assert_eq "$(q "$J" errors.0.source)" herdr
q "$J" errors.0.message | grep -q 'socket gone: /x/herdr.sock' || fail "herdr 錯誤要帶原文: $(q "$J" errors)"
assert_eq "$(q "$J" unmatched_agents)" '[]'
C="$(card "$J" b y1)"; assert_eq "$(q "$C" waiting)" null "沒 herdr 就判不出 blocked"; assert_eq "$(q "$C" section)" 進行中
J="$(HERDR_ENV=1 OPSX_TEST_HERDR_LIST_FAIL='socket gone' opsx collect --root "$ROOT")"; assert_eq "$(q "$(card "$J" a x4)" agent_status)" null "HERDR_ENV 設了也一樣"

# ---------- sources.toml 登記的 repo 不在 root 底下也要算（D1）；重複的去重；不存在的跳過 ----------
Z="$FX/elsewhere/z"; mkdir -p "$Z/openspec/changes" "$Z/.git"
D="$Z/openspec/changes/z1"; mkdir -p "$D"; printf 'schema: opsx\nkind: dev\n' > "$D/.openspec.yaml"; printf '## 一句話\n\n別處的\n' > "$D/inbox.md"
printf '# 來源\n\n[[source]]\nkind = "github"\nrepo = "z"\nproject = "me/z"\npath = "%s"\n\n[[source]]\nkind = "gitlab"\nrepo = "a"\nproject = "g/a"\npath = "%s/a"\n\n[[source]]\nkind = "gitlab"\nrepo = "gone"\nproject = "g/gone"\npath = "%s/gone"\n' "$Z" "$ROOT" "$FX" > "$OPSX_STATE_DIR/sources.toml"
J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect with sources.toml: $J"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(sorted(r for s in json.load(sys.stdin)["scopes"] for r in s["repos"]))')" "['a', 'b', 'z']"
assert_eq "$(q "$(card "$J" z z1)" section)" 收件匣
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(sum(1 for c in json.load(sys.stdin)["cards"] if c["repo"]=="a" and c["slug"]=="x1"))')" 1 "a 兩邊都有，卡不能重複"
assert_eq "$(q "$J" errors)" '[]' "不存在的 path 不該進 errors（herdr 通，所以 errors 是空的）"
# ---------- 舊卡在算 stage 之前就濾掉，只計數（collect-perf） ----------
R2="$FX/code2"; mkdir -p "$R2/r/.git" "$R2/r/openspec/changes"
for o in old-1 old-2 old-ws old-ideo old-nbsp sd-inbox; do mkdir -p "$R2/r/openspec/changes/$o"; printf 'schema: spec-driven\n' > "$R2/r/openspec/changes/$o/.openspec.yaml"; done
printf '\n  \n\t\n' > "$R2/r/openspec/changes/old-ws/inbox.md"
printf '\xe3\x80\x80\n' > "$R2/r/openspec/changes/old-ideo/inbox.md"   # 只有全形空白 U+3000
printf '\xc2\xa0\n' > "$R2/r/openspec/changes/old-nbsp/inbox.md"       # 只有 NBSP
printf '## 一句話\n\n有 inbox 的舊 schema\n' > "$R2/r/openspec/changes/sd-inbox/inbox.md"
mkdir -p "$R2/r/openspec/changes/new-1"; printf 'schema: opsx\n' > "$R2/r/openspec/changes/new-1/.openspec.yaml"
mkdir -p "$R2/r/openspec/changes/opsx-noeol"; printf 'schema: opsx' > "$R2/r/openspec/changes/opsx-noeol/.openspec.yaml"
mkdir -p "$R2/r/openspec/changes/opsx-crlf"; printf 'schema: opsx\r\n' > "$R2/r/openspec/changes/opsx-crlf/.openspec.yaml"
rm -f "$OPSX_STATE_DIR/sources.toml"; : > "$FX/stage.log"
J="$(
  # shellcheck source=/dev/null
  source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/stage.sh"; source "$OPSX_ROOT/bin/lib/collect.sh"; source "$OPSX_ROOT/bin/lib/python.sh"; opsx_python_load
  stage_name() { printf '%s\n' "$2" >> "$FX/stage.log"; printf 'explore'; }
  LC_ALL=C opsx_collect --root "$R2" --state "$OPSX_STATE_DIR"   # 沒有 LANG 的啟動方式（launchd、nohup）
)"
assert_eq "$(sort "$FX/stage.log" | tr '\n' ' ')" "new-1 opsx-crlf opsx-noeol sd-inbox " "只有 opsx 卡和有 inbox 的卡算 stage，沒有結尾換行或 CRLF 的 opsx 卡也算"
assert_eq "$(q "$J" legacy)" '{"r": 5}'
assert_eq "$(card "$J" r old-ws)" null "只有空白的 inbox 仍是舊卡"
assert_eq "$(card "$J" r old-ideo)" null "只有 U+3000 的 inbox 在 LC_ALL=C 下仍是舊卡"
assert_eq "$(card "$J" r old-nbsp)" null "只有 NBSP 的 inbox 在 LC_ALL=C 下仍是舊卡"
assert_eq "$(q "$(card "$J" r sd-inbox)" stage)" explore
assert_eq "$(q "$(card "$J" r opsx-noeol)" stage)" explore "沒有結尾換行的 opsx 卡要在 cards"
assert_eq "$(q "$(card "$J" r opsx-crlf)" stage)" explore "CRLF 的 opsx 卡要在 cards"
# ---------- 舊卡不查 MR：glab / gh 不被叫，errors 不記它（collect-legacy-mr-errors） ----------
R3="$FX/code3"; D="$R3/r3/openspec/changes/legacy-mr"; mkdir -p "$R3/r3/.git" "$D"
printf 'schema: spec-driven\n' > "$D/.openspec.yaml"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/r3/-/merge_requests/4242\n' > "$D/report.md"
: > "$FX/glab-empty.json"; : > "$OPSX_FAKE_LOG"
J="$(OPSX_TEST_GLAB_JSON="$FX/glab-empty.json" OPSX_TEST_GLAB_JSON_BY_IID= opsx collect --root "$R3")"; assert_eq "$?" 0
[ -z "$(grep -v '^agent list' "$OPSX_FAKE_LOG")" ] || fail "只有舊卡的 repo 不該叫 glab / gh（herdr agent list 除外）：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(q "$J" legacy)" '{"r3": 1}'
E="$(q "$J" errors)" || fail "errors 讀不到：$J"
case "$E" in *legacy-mr*|*glab*) fail "errors 不該指名舊卡：$E" ;; esac
# ---------- 壞的 opened_at：改 null 並記 errors；寬限內照收（specs/board-collect「gate 與 MR 的時間」） ----------
R5="$FX/code5"; D="$R5/r5/openspec/changes/bad-ts"; mkdir -p "$R5/r5/.git" "$D"
printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$D/.openspec.yaml"; printf '## 一句話\n\n壞時間\n' > "$D/inbox.md"
FUT="$(date -u -v+8H +%Y-%m-%dT%H:%M:%SZ)"; SOON="$(date -v+30S +%Y-%m-%dT%H:%M:%S%z | sed -E 's/([0-9]{2})([0-9]{2})$/\1:\2/')"
printf '## g1\nstatus: open\nopened_at: %s\n\n## g2\nstatus: open\nopened_at: 2026-11-06 14:05\n\n## g3\nstatus: open\nopened_at: 昨天\n\n## g4\nstatus: open\nopened_at: %s\n\n## g5\nstatus: answered\nopened_at: 昨天\n' "$FUT" "$SOON" > "$D/gates.md"
J="$(opsx collect --root "$R5")"; assert_eq "$?" 0 "壞時間 collect rc"
assert_eq "$(q "$(card "$J" r5 bad-ts)" open_gates)" "[{\"id\": \"g1\", \"opened_at\": null}, {\"id\": \"g2\", \"opened_at\": null}, {\"id\": \"g3\", \"opened_at\": null}, {\"id\": \"g4\", \"opened_at\": \"$SOON\"}]"
E="$(q "$J" errors)"
GE="$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([e for e in json.load(sys.stdin)["errors"] if e["source"].endswith("/r5/openspec/changes/bad-ts/gates.md")],ensure_ascii=False))')"
assert_eq "$(printf '%s' "$GE" | python3 -I -c 'import json,sys;print(len(json.load(sys.stdin)))')" 3 "三個壞值各一筆 error：$E"
for want in "g1.*$FUT" "g2.*2026-11-06 14:05" "g3.*昨天"; do printf '%s' "$GE" | grep -Eq "$want" || fail "errors 要有 gate id 與原值（${want}）：$E"; done
case "$E" in *g4*|*g5*) fail "寬限內與 answered 的 gate 不該進 errors：$E" ;; esac
# ---------- 派工指示（specs/board-collect「卡帶派工指示」） ----------
RN="$FX/code-notes"; mkdir -p "$RN/rn/.git"
mknote() { # <slug> <inbox 內容>
  local d="$RN/rn/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$d/.openspec.yaml"; printf '%s' "$2" > "$d/inbox.md"
}
mknote n1 $'## 一句話\n\n兩條\n\n## 派工指示\n\n- 2026-11-10T14:00:00+08:00 先跑 lint\n- 2026-11-10T15:00:00+08:00 不要動 README\n\n## 備註\n\n- 2026-11-10T16:00:00+08:00 這不是指示\n'
mknote n2 $'## 一句話\n\n沒有指示\n'
mknote n3 $'## 一句話\n\n壞行\n\n## 派工指示\n\n- 2026-11-10T14:00:00+08:00 先跑 lint\n隨手寫的一行\n'
mknote n4 $'## 一句話\n\n空段\n\n## 派工指示\n\n'
J="$(opsx collect --root "$RN")"; assert_eq "$?" 0 "notes collect rc: $J"
assert_eq "$(q "$(card "$J" rn n1)" notes)" '[{"at": "2026-11-10T14:00:00+08:00", "text": "先跑 lint"}, {"at": "2026-11-10T15:00:00+08:00", "text": "不要動 README"}]'
assert_eq "$(q "$(card "$J" rn n2)" notes)" '[]'
assert_eq "$(q "$(card "$J" rn n4)" notes)" '[]'
assert_eq "$(q "$(card "$J" rn n3)" notes)" '[{"at": "2026-11-10T14:00:00+08:00", "text": "先跑 lint"}]'
NE="$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([e for e in json.load(sys.stdin)["errors"] if e["source"].endswith("/n3/inbox.md")],ensure_ascii=False))')"
assert_eq "$(printf '%s' "$NE" | python3 -I -c 'import json,sys;print(len(json.load(sys.stdin)))')" 1 "壞行一筆 error：$(q "$J" errors)"
printf '%s' "$NE" | grep -q 'n3.*隨手寫的一行' || fail "error 要有 slug 與那一行：$NE"
case "$(q "$J" errors)" in *n1*|*n2*|*n4*) fail "好卡不該進 errors：$(q "$J" errors)" ;; esac
# ---------- 併入項目（specs/board-collect「併入項目」） ----------
RM="$FX/code-merged"; mkdir -p "$RM/rm/.git" "$RM/rm/openspec/changes/archive"
mkmerged() { # <changes 底下的路徑> <inbox 內容>
  local d="$RM/rm/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$d/.openspec.yaml"; printf '%s' "$2" > "$d/inbox.md"
}
mkmerged x $'## 一句話\n\n收了兩項\n\n## 證據\n\n- e\n\n## 併入：2026-11-11T10:40:00+08:00 agent:foo\n\n- id: agent-20261111-1040\n- kind_of_work: planned\n- area: hooks\n\nhook 漏擋\n\n## 併入：2026-11-11T11:00:00+08:00 me\n\n- id: me-20261111-1100\n- kind_of_work: unplanned\n- evidence: tests/x.sh\n- area: hooks\n\n第二項\n\n## 併入：2026-11-11T11:10:00+08:00 agent:bar\n\n- id: agent-20261111-1110\n- kind_of_work: planned\n- type: bug\n\n新格式\n'
mkmerged y $'## 一句話\n\n沒有併入\n'
mkmerged w $'## 一句話\n\n欄位不齊\n\n## 併入：2026-11-11T10:40:00+08:00 agent:foo\n\n- id: agent-20261111-1040\n- kind_of_work: planned\n\n沒有 type 也沒有 area\n'
mkmerged z $'## 一句話\n\n手動搬入\n\n## 併入：me-20261110-1614（全文）\n\n隨手貼的一段\n'
mkmerged archive/2026-11-01-old $'## 一句話\n\n歸檔的\n\n## 併入：me-20261101-0900（全文）\n\n隨手貼的一段\n'
# opsx merge-card 寫的縮排形狀（照抄磁碟上實際的段）；u 的段裡有一行沒縮排
mkmerged v $'## 一句話\n\n收了縮排段\n\n## 證據\n\n## 併入：2026-11-20T17:35:20+08:00 agent:personal-skill\n\n- id: agent-20261118-1910\n- kind_of_work: planned\n- type: bug\n\n  ## 一句話\n\n  沒有 hnsw 索引\n\n  ## 證據\n'
mkmerged t $'## 一句話\n\n多行一句話\n\n## 證據\n\n## 併入：2026-11-20T17:35:22+08:00 me\n\n- id: me-20261120-1425\n- kind_of_work: planned\n- type: bug\n\n  ## 一句話\n\n  第一行\n   第二行\n\n  ## 證據\n\n  ## 派工指示\n\n  - 2026-11-20T10:00:00+08:00 做到可合併\n'
mkmerged u $'## 一句話\n\n縮排段壞了\n\n## 證據\n\n## 併入：2026-11-20T17:35:21+08:00 agent:personal-skill\n\n- id: agent-20261118-1913\n- kind_of_work: planned\n- type: bug\n\n  ## 一句話\n\n  一句\n沒縮排的行\n'
J="$(opsx collect --root "$RM")"; assert_eq "$?" 0 "merged collect rc: $J"
assert_eq "$(q "$(card "$J" rm v)" merged)" '[{"id": "agent-20261118-1910", "kind_of_work": "planned", "source": "agent:personal-skill", "text": "沒有 hnsw 索引", "type": "bug", "when": "2026-11-20T17:35:20+08:00"}]' "縮排段列得出，欄位跟一行形狀一樣"
assert_eq "$(q "$(card "$J" rm t)" merged)" '[{"id": "me-20261120-1425", "kind_of_work": "planned", "source": "me", "text": "第一行", "type": "bug", "when": "2026-11-20T17:35:22+08:00"}]' "多行一句話只取第一個非空行（跟一般卡一樣），派工指示不進 text"
assert_eq "$(q "$(card "$J" rm u)" merged)" '[]' "格式錯的縮排段不列"
case "$(q "$J" errors)" in *"u 的併入段格式不對：## 併入：2026-11-20T17:35:21+08:00 agent:personal-skill"*) ;; *) fail "格式錯的縮排段要進 errors：$(q "$J" errors)" ;; esac
case "$(q "$J" errors)" in */v/inbox.md*) fail "好的縮排段不該進 errors：$(q "$J" errors)" ;; esac
assert_eq "$(q "$(card "$J" rm x)" merged)" '[{"area": "hooks", "id": "agent-20261111-1040", "kind_of_work": "planned", "source": "agent:foo", "text": "hook 漏擋", "when": "2026-11-11T10:40:00+08:00"}, {"area": "hooks", "evidence": "tests/x.sh", "id": "me-20261111-1100", "kind_of_work": "unplanned", "source": "me", "text": "第二項", "when": "2026-11-11T11:00:00+08:00"}, {"id": "agent-20261111-1110", "kind_of_work": "planned", "source": "agent:bar", "text": "新格式", "type": "bug", "when": "2026-11-11T11:10:00+08:00"}]'
assert_eq "$(q "$(card "$J" rm y)" merged)" '[]'
assert_eq "$(q "$(card "$J" rm w)" merged)" '[]' "type 與 area 都沒有的段不列"
case "$(q "$J" errors)" in *"w 的併入段格式不對"*"- type: 或 - area:"*) ;; *) fail "type 與 area 都沒有的段要進 errors：$(q "$J" errors)" ;; esac
assert_eq "$(q "$(card "$J" rm z)" merged)" '[]'
assert_eq "$(q "$(card "$J" rm old)" merged)" '[]' "歸檔的卡 merged 是空的"
ME="$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([e for e in json.load(sys.stdin)["errors"] if e["source"].endswith("/z/inbox.md")],ensure_ascii=False))')"
assert_eq "$(printf '%s' "$ME" | python3 -I -c 'import json,sys;print(len(json.load(sys.stdin)))')" 1 "壞併入段一筆 error：$(q "$J" errors)"
printf '%s' "$ME" | grep -q 'z.*## 併入：me-20261110-1614（全文）' || fail "error 要有 slug 與標題行：$ME"
case "$(q "$J" errors)" in *old*|*/x/inbox.md*|*/y/inbox.md*) fail "歸檔卡與好卡不該進 errors：$(q "$J" errors)" ;; esac
# ---------- 邏輯表（specs/board-collect「卡帶邏輯表」） ----------
RL="$FX/code-logic"; mkdir -p "$RL/rl/.git" "$RL/rl/openspec/changes/archive"
mklm() { # <changes 底下的路徑> [logic-map.md 內容]
  local d="$RL/rl/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$d/.openspec.yaml"; printf '## 一句話\n\n%s\n' "$1" > "$d/inbox.md"
  [ $# -lt 2 ] || printf '%s' "$2" > "$d/logic-map.md"
}
mklm x $'# 邏輯表：x\n┌─┐\n'
mklm none
mklm archive/2026-11-01-y $'# 邏輯表：y\n└─┘\n'
mklm bad $'# \xe9\x82'   # 寫到一半、斷在中文字中間
J="$(opsx collect --root "$RL")"; assert_eq "$?" 0 "logic collect rc（壞檔不能拖垮整份）: $J"
lm() { printf '%s' "$(card "$J" rl "$1")" | python3 -I -c 'import json,sys;c=json.load(sys.stdin);print(json.dumps(c["logic_map"],ensure_ascii=False) if "logic_map" in c else "MISSING")'; }
assert_eq "$(lm x)" '"# 邏輯表：x\n┌─┐\n"' "有邏輯表：全文含換行與框線"
assert_eq "$(lm none)" 'null' "沒有邏輯表：key 在、值 null"
assert_eq "$(lm y)" '"# 邏輯表：y\n└─┘\n"' "已歸檔的卡讀歸檔目錄的檔"
case "$(q "$J" errors)" in *changes/none*|*changes/x/*|*2026-11-01-y*) fail "沒有或讀得到的邏輯表不該進 errors：$(q "$J" errors)" ;; esac
assert_eq "$(lm bad)" 'null' "讀不了的邏輯表：值 null"
LE="$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([e for e in json.load(sys.stdin)["errors"] if e["source"].endswith("/bad/logic-map.md")],ensure_ascii=False))')"
assert_eq "$(printf '%s' "$LE" | python3 -I -c 'import json,sys;print(len(json.load(sys.stdin)))')" 1 "讀不了的邏輯表一筆 error：$(q "$J" errors)"
printf '%s' "$LE" | grep -q 'rl/bad' || fail "error 要指名 repo/slug：$LE"

# ---------- generated_at 在讀任何來源之前取：卡片迴圈裡的 glab 慢 4 秒也不會往後（banner-same-second） ----------
# 慢的是迴圈裡的 mr_json：它比 herdr 早讀，取時點放在迴圈之後的實作會被抓到
R4="$FX/code4"; D="$R4/r4/openspec/changes/slow-mr"; mkdir -p "$R4/r4/.git" "$D"
printf 'schema: opsx\ncreated: 2026-11-06\nkind: dev\n' > "$D/.openspec.yaml"; printf '## 一句話\n\n慢\n' > "$D/inbox.md"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/r4/-/merge_requests/9\n' > "$D/report.md"
SLOW="$FX/slow-bin"; mkdir -p "$SLOW"
printf '#!/usr/bin/env bash\n[ "$1 $2" = "mr view" ] && sleep 4\nexec bash "%s/tests/fakes/glab" "$@"\n' "$OPSX_ROOT" > "$SLOW/glab"; chmod +x "$SLOW/glab"
: > "$OPSX_FAKE_LOG"; S="$(date +%s)"
J="$(PATH="$SLOW:$PATH" opsx collect --root "$R4")"; assert_eq "$?" 0
grep -q '^mr view 9 ' "$OPSX_FAKE_LOG" || fail "glab 要真的被叫到，慢才有意義：$(cat "$OPSX_FAKE_LOG")"
G="$(printf '%s' "$J" | python3 -I -c 'import datetime,json,sys;print(int(datetime.datetime.fromisoformat(json.load(sys.stdin)["generated_at"]).timestamp()))')"
[ "$G" -le $((S + 2)) ] || fail "generated_at 要在讀來源前取：呼叫前 ${S}，generated_at ${G}"

# ---------- MR 狀態只讀快取：過期回舊的、背景重抓；沒快取同步抓（collect-background / mr-fetch-off-path） ----------
R9="$FX/code9"; D9="$R9/r9/openspec/changes/cached-mr"; mkdir -p "$R9/r9/.git" "$D9"
printf 'schema: opsx\ncreated: 2026-11-10\nkind: dev\n' > "$D9/.openspec.yaml"; printf '## 一句話\n\n快取\n' > "$D9/inbox.md"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/r9/-/merge_requests/11\n' > "$D9/report.md"
CACHE9="$OPSX_STATE_DIR/cache/mr-$(printf '%s' "https://gitlab.example.com/acmecorp/r9/-/merge_requests/11" | shasum | cut -c1-12).json"
# 假 glab 的 mr view 等放行檔 GO9 才回（最多 30 秒），回完寫 DONE9：collect 回來時 DONE9 在不在，就是它有沒有等 glab，不看牆鐘
SLOW2="$FX/slow2-bin"; mkdir -p "$SLOW2"; GO9="$FX/glab9.go"; DONE9="$FX/glab9.done"
printf '#!/usr/bin/env bash\nif [ "$1 $2" = "mr view" ]; then n=0; until [ -f "%s" ] || [ "$n" -ge 600 ]; do sleep 0.05; n=$((n+1)); done\n  bash "%s/tests/fakes/glab" "$@"; rc=$?; : > "%s"; exit "$rc"; fi\nexec bash "%s/tests/fakes/glab" "$@"\n' "$GO9" "$OPSX_ROOT" "$DONE9" "$OPSX_ROOT" > "$SLOW2/glab"; chmod +x "$SLOW2/glab"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"new222","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$FX/glab-new.json"
OLD9='{"url": "https://gitlab.example.com/acmecorp/r9/-/merge_requests/11", "state": "ready", "head_sha": "old111", "conditions": null, "blocked_on": null, "error": null, "created_at": null, "merged_at": null}'
collect9() { PATH="$SLOW2:$PATH" OPSX_MR_CACHE_TTL=60 OPSX_TEST_GLAB_JSON="$FX/glab-new.json" OPSX_TEST_GLAB_JSON_BY_IID= opsx collect --root "$R9"; }
mkdir -p "$(dirname "$CACHE9")"; printf '%s\n' "$OLD9" > "$CACHE9"; touch -t 202601010000 "$CACHE9"; : > "$OPSX_FAKE_LOG"
rm -f "$GO9" "$DONE9"
J="$(collect9)"; assert_eq "$?" 0
[ ! -e "$DONE9" ] || fail "過期快取時 collect 不該等 glab：collect 回來時假 glab 已經結束"
assert_eq "$(q "$(card "$J" r9 cached-mr)" mr.head_sha)" old111 "過期時回快取內容"
J="$(collect9)"; assert_eq "$(q "$(card "$J" r9 cached-mr)" mr.head_sha)" old111 "重抓還沒完成，第二次 collect 也回舊的"
: > "$GO9"
# 背景重抓結束時 kernel 放掉 <cache>.flock
flock9_free() { perl -MFcntl=:flock -e 'open(my $f, ">>", $ARGV[0]) or exit 0; exit(flock($f, LOCK_EX | LOCK_NB) ? 0 : 1)' "$CACHE9.flock"; }
for i in $(seq 300); do flock9_free && break; sleep 0.1; done
flock9_free || fail "背景重抓 30 秒內沒結束"
assert_eq "$(grep -c '^mr view' "$OPSX_FAKE_LOG" || true)" 1 "連跑兩次 collect 只重抓一次"
assert_eq "$(q "$(cat "$CACHE9")" head_sha)" new222 "背景重抓寫回快取"
# 沒有快取：等 glab 回來、卡上是這次抓到的、快取被寫入
rm -f "$CACHE9" "$DONE9"; : > "$OPSX_FAKE_LOG"
J="$(collect9)"
[ -e "$DONE9" ] || fail "沒快取時要同步等 glab：collect 回來時假 glab 還沒結束"
assert_eq "$(q "$(card "$J" r9 cached-mr)" mr.head_sha)" new222 "沒快取時是這次抓到的"
assert_eq "$(q "$(cat "$CACHE9")" head_sha)" new222 "沒快取時同步寫入快取"
# 快取檔在讀年齡的當下被刪掉：假 stat 對快取檔照 macOS 碰到不在的檔那樣失敗（-f 讀不到、-c 是不認得的選項），collect 照跑完、結束碼 0
STATBIN="$FX/vanish-stat"; mkdir -p "$STATBIN"
printf '#!/usr/bin/env bash\ncase "$*" in *"/cache/mr-"*) case "$1" in -c) echo "stat: illegal option -- c" >&2 ;; *) echo "stat: $3: stat: No such file or directory" >&2 ;; esac; exit 1 ;; esac\nexec /usr/bin/stat "$@"\n' > "$STATBIN/stat"; chmod +x "$STATBIN/stat"
: > "$GO9"
J="$(PATH="$STATBIN:$SLOW2:$PATH" OPSX_MR_CACHE_TTL=60 OPSX_TEST_GLAB_JSON="$FX/glab-new.json" OPSX_TEST_GLAB_JSON_BY_IID= opsx collect --root "$R9" 2>"$FX/collect-vanish.err")"
assert_eq "$?" 0 "快取檔讀不到年齡時 collect 照跑：$(cat "$FX/collect-vanish.err")"
assert_not_grep 'illegal option' "$FX/collect-vanish.err"
assert_eq "$(q "$(card "$J" r9 cached-mr)" mr.head_sha)" new222 "讀不到快取年齡時當成沒有快取，重新查"

# ---------- 卡的等級與目前 milestone（workplan-priority/priority-board，specs/board-collect「卡的等級」「目前 milestone」） ----------
R8="$FX/code8"; mkdir -p "$R8/p/.git" "$R8/q/.git" "$R8/w/.git"
pcard() { # <repo> <slug> [frontmatter 行…]
  local d="$R8/$1/openspec/changes/$2"; shift 2; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-10\nkind: dev\n' > "$d/.openspec.yaml"
  { printf -- '---\ntype: 功能\nsource: me\nfound: 2026-11-10\nrelated:\n'; printf '%s\n' "$@"; printf -- '---\n\n## 一句話\n\n%s\n' "$(basename "$d")"; } > "$d/inbox.md"
}
pcard p hot 'kind_of_work: incident' 'impact: security' 'evidence: tests/auth.test.sh 第 3 案'
pcard p held 'priority: P1' 'priority_reason: 等客戶'
pcard p bad 'kind_of_work: incident' 'impact: data'
pcard p plain
D="$R8/p/openspec/changes/archive/2026-11-01-gone"; mkdir -p "$D"; printf 'schema: opsx\n' > "$D/.openspec.yaml"; printf '## 一句話\n\n舊的\n' > "$D/inbox.md"
cat > "$R8/p/openspec/workplan.yaml" <<'EOF'
milestones:
  - name: "1.0"
    goal: "能開單出貨"
  - name: "2.0"
    goal: "能退貨"
current_milestone: "1.0"
features:
  - name: order
    milestone: "1.0"
    prs:
      - name: p-order
        branch: feat/p-order/m
        status: pending
        depends-on: []
        changes:
          - name: c1
            status: done
          - name: c2
            status: pending
          - name: c3
            status: in-progress
  - name: refund
    milestone: "2.0"
    prs:
      - name: p-refund
        branch: feat/p-refund/m
        status: pending
        depends-on: []
        changes:
          - name: c4
            status: pending
EOF
pcard q q1
printf 'milestones:\n  - name: "1.0"\n    goal: "先上線"\nfeatures:\n  - name: f\n    milestone: "1.0"\n' > "$R8/q/openspec/workplan.yaml"
pcard w w1 'kind_of_work: incident' 'impact: security' 'evidence: x'
printf 'milestones:\n  - name: "1.0"\n    goal: "先上線"\ncurrent_milestone: "9.9"\n' > "$R8/w/openspec/workplan.yaml"
# 自動掛進目前 milestone 的 P2 卡不算進進度；人改過等級（priority_auto 拿掉）的才算（workplan-attach D17）
mkdir -p "$R8/a/.git"
pcard a auto 'priority: P2' 'priority_reason: 自動掛進 workplan，維持 P2' 'priority_auto: true'
pcard a lifted 'priority: P1' 'priority_reason: 人排的'
printf 'milestones:\n  - name: "1.0"\n    goal: "g"\ncurrent_milestone: "1.0"\nfeatures:\n' > "$R8/a/openspec/workplan.yaml"
printf '  - name: %s\n    milestone: "1.0"\n    prs:\n      - name: %s\n        branch: feat/%s/m\n        status: pending\n        changes:\n          - name: %s\n            status: pending\n' auto auto auto auto lifted lifted lifted lifted >> "$R8/a/openspec/workplan.yaml"
J="$(opsx collect --root "$R8")"; assert_eq "$?" 0 "priority collect rc: $J"
# 卡帶等級與理由
C="$(card "$J" p hot)"; assert_eq "$(q "$C" priority.level)" P0; assert_eq "$(q "$C" priority.overridden)" false
case "$(q "$C" priority.reason)" in *security*) ;; *) fail "hot 的理由要含 security：$(q "$C" priority)" ;; esac
# 覆寫的卡
C="$(card "$J" p held)"; assert_eq "$(q "$C" priority.level)" P1; assert_eq "$(q "$C" priority.overridden)" true
# 算不出來：那張 null、errors 指名卡與 evidence；同 repo 其他卡照常
assert_eq "$(q "$(card "$J" p bad)" priority)" null
PE="$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([e for e in json.load(sys.stdin)["errors"] if "bad" in e["message"] and "evidence" in e["message"]],ensure_ascii=False))')"
assert_eq "$(printf '%s' "$PE" | python3 -I -c 'import json,sys;print(len(json.load(sys.stdin)))')" 1 "bad 的 error 要有一筆，含卡名與 evidence：$(q "$J" errors)"
assert_eq "$(q "$(card "$J" p plain)" priority.level)" P2
# 已歸檔的卡沒有等級
assert_eq "$(q "$(card "$J" p gone)" priority)" null
# workplan 壞了：那個 repo 的卡都 null，errors 記 workplan 路徑
assert_eq "$(q "$(card "$J" w w1)" priority)" null
WE="$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([e for e in json.load(sys.stdin)["errors"] if e["source"].endswith("/w/openspec/workplan.yaml")],ensure_ascii=False))')"
case "$WE" in *9.9*) ;; *) fail "壞 workplan 要記進 errors 並指名值：$(q "$J" errors)" ;; esac
assert_eq "$(q "$(card "$J" q q1)" priority.level)" P2
# 進度取代 milestones：p 的 1.0 只有 workplan 排了沒殼的 p-order；q 沒設 current、w 的 workplan 不合法，都退成數全部活卡
assert_eq "$(q "$J" milestones 2>/dev/null)" "" "不再輸出 milestones"
assert_eq "$(q "$J" progress.p.milestone) $(q "$J" progress.p.goal) $(q "$J" progress.p.remaining) $(q "$J" progress.p.not_dispatched_planned)" '1.0 能開單出貨 1 ["p-order"]'
assert_eq "$(q "$(card "$J" p plain)" progress_class)" null "不在 workplan 的卡在有 milestone 時沒有分類"
assert_eq "$(q "$J" progress.q.milestone) $(q "$J" progress.q.remaining) $(q "$(card "$J" q q1)" progress_class)" "null 1 not_dispatched"
assert_eq "$(q "$J" progress.w.milestone) $(q "$J" progress.w.remaining) $(q "$J" progress.w.not_dispatched_planned)" "null 1 []"
assert_eq "$(q "$(card "$J" a auto)" progress_class)" null "自動 P2 的卡不算進進度"
assert_eq "$(q "$J" progress.a.remaining)" 1 "a 的剩下只有人改過等級的 lifted"
[ "$(q "$(card "$J" a lifted)" progress_class)" != null ] || fail "lifted 要有進度分類"

# ---------- 孤兒 pane：cwd 在 opsx worktree 底下，且卡已歸檔 / split / stopped / 目錄不在（specs/opsx-reap「孤兒 pane 的判定」、board-collect「orphans 清單」） ----------
RP6="$FX/code-reap6"; mkdir -p "$RP6/o/.git" "$RP6/o/openspec/changes/archive"
O="$(cd "$RP6/o" && pwd -P)"
mkcard6() { # <slug> [額外 inbox 前言行]
  local d="$RP6/o/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$d/.openspec.yaml"
  printf -- '---\nsource: me\nfound: 2026-11-04\n%s---\n\n## 一句話\n\n%s\n' "${2:-}" "$1" > "$d/inbox.md"
  printf '## 1\n\n- [ ] 1.1 a\n' > "$d/tasks.md"
}
for s in ar ar2; do D="$RP6/o/openspec/changes/archive/2026-11-01-$s"; mkdir -p "$D"; printf 'schema: opsx\nkind: dev\n' > "$D/.openspec.yaml"; printf '## 一句話\n\n%s\n' "$s" > "$D/inbox.md"; done
mkcard6 sp 'split_into: [sp-a, sp-b]
'
mkcard6 st
mkcard6 lv
# 等使用者審的卡：pane 可以收；互動模式的、卡上還有 open gate 的留著
for s in wa wi wg; do
  mkcard6 "$s"; D="$RP6/o/openspec/changes/$s"; printf '## 1\n\n- [x] 1.1 a\n' > "$D/tasks.md"
  printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/o/-/merge_requests/61\n\n## 邏輯表\nopenspec/changes/%s/logic-map.md · abc1234\n\n## 給使用者審\n看這支\n' "$s" > "$D/report.md"; printf '# map\n' > "$D/logic-map.md"
done
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n' > "$RP6/o/openspec/changes/wg/gates.md"
printf '{"o/wa":{"pane":"w1:pa","mode":"autopilot"},"o/wi":{"pane":"w1:pb","mode":"interactive"},"o/wg":{"pane":"w1:pc","mode":"autopilot"},"o/ar":{"pane":"w1:p1","mode":"autopilot","worktree":"%s/.claude/worktrees/ar"},"o/ar2":{"pane":"w1:p8","mode":"autopilot"},"o/sp":{"pane":"w1:p2","mode":"autopilot"},"o/st":{"pane":"w1:p3","mode":"stopped"},"o/cm":{"pane":"w1:p4","mode":"autopilot"},"o/re":{"pane":"w1:p5","mode":"stopped"},"o/lv":{"pane":"w1:p6","mode":"autopilot"}}' "$O" > "$OPSX_STATE_DIR/dispatch.json"
agent6() { # <pane> <status> <cwd> [foreground_cwd]
  printf '{"agent":"claude","pane_id":"%s","agent_status":"%s","cwd":"%s","foreground_cwd":"%s","terminal_title_stripped":"t-%s"}' "$1" "$2" "$3" "${4:-$3}" "$1"
}
{ printf '{"id":"cli:agent:list","result":{"agents":['
  agent6 w1:p1 idle "$O/.claude/worktrees/ar"; printf ','
  agent6 w1:p2 idle /Users/me "$O/.claude/worktrees/sp"; printf ','
  agent6 w1:p3 idle "$O/.claude/worktrees/st"; printf ','
  agent6 w1:p4 idle "$O/.claude/worktrees/cm"; printf ','
  agent6 w1:p5 idle /Users/me/notes; printf ','
  agent6 w1:p6 idle "$O/.claude/worktrees/lv"; printf ','
  agent6 w1:p7 idle /Users/me/code/rag-demo; printf ','
  agent6 w1:p8 working "$O/.claude/worktrees/ar2"; printf ','
  agent6 w1:pa idle "$O/.claude/worktrees/wa"; printf ','
  agent6 w1:pb idle "$O/.claude/worktrees/wi"; printf ','
  agent6 w1:pc idle "$O/.claude/worktrees/wg"; printf ','
  agent6 w1:p9 idle "$O/.claude/worktrees/my-own-session"
  printf '],"type":"agent_list"}}'; } > "$FX/agents6.json"
export HERDR_ENV=1
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents6.json" opsx collect --root "$RP6")"; assert_eq "$?" 0 "orphans collect: $J"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps({o["pane"]:o["reason"] for o in json.load(sys.stdin)["orphans"]},sort_keys=True))')" \
  '{"w1:p1": "archived", "w1:p2": "split", "w1:p3": "stopped", "w1:p4": "card-missing", "w1:p8": "archived", "w1:pa": "waiting-approval"}' "孤兒：已歸檔、split（只靠 foreground_cwd）、stopped、卡不在、等使用者審、還在做事的也列；互動模式與還有 open gate 的等你審卡不列"
assert_eq "$(q "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([o for o in json.load(sys.stdin)["orphans"] if o["pane"]=="w1:p1"][0]))')" repo)" o
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;o=[o for o in json.load(sys.stdin)["orphans"] if o["pane"]=="w1:p1"][0];print(o["slug"],o["agent_status"],o["cwd"]==sys.argv[1]+"/.claude/worktrees/ar")' "$O")" "ar idle True"
# unmatched_agents：已歸檔 / split 配到卡的不進來；stopped 與卡不在的進來且 orphan 為 true；使用者自己的 orphan 為 false，pane id 被重用的也是
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps({a["pane"]:a["orphan"] for a in json.load(sys.stdin)["unmatched_agents"]},sort_keys=True))')" \
  '{"w1:p3": true, "w1:p4": true, "w1:p5": false, "w1:p7": false, "w1:p9": false}' "unmatched_agents 的 orphan 欄；p9 在 .claude/worktrees/ 底下但 dispatch.json 沒記，是使用者自己的 session"
# herdr 不可用：orphans 是 []
export HERDR_ENV=""
J="$(OPSX_TEST_HERDR_LIST_FAIL='socket gone' opsx collect --root "$RP6")"; assert_eq "$(q "$J" orphans)" '[]'

# ---------- review 第 1 輪的回歸測試：人或活卡的 pane 不能被當成孤兒（三個重現情境，同一個 orphan_reason） ----------
# (a) slug 先歸檔、後來又建了活卡：活卡的 pane 與同 cwd 的人工 pane 都不是孤兒
# (b) 活卡的 repo 不在這次掃描範圍：不能判成 card-missing
# (c) dispatch.json 留著舊的 stopped 條目（pane w1:p9），人自己在同名 worktree 開的 pane（w1:p3）不是它的
RP7="$FX/code-reap7"; mkdir -p "$RP7/o/.git" "$RP7/o/openspec/changes/foo" "$RP7/o/openspec/changes/archive/2026-11-01-foo"
O7="$(cd "$RP7/o" && pwd -P)"; X7="$FX/elsewhere7/x"
for d in "$RP7/o/openspec/changes/foo" "$RP7/o/openspec/changes/archive/2026-11-01-foo"; do printf 'schema: opsx\nkind: dev\n' > "$d/.openspec.yaml"; printf '## 一句話\n\nfoo\n' > "$d/inbox.md"; done
printf '{"o/foo":{"pane":"w1:p1","mode":"autopilot"},"x/lv":{"pane":"w1:p4","mode":"autopilot","worktree":"%s/.claude/worktrees/lv"},"o/bar":{"pane":"w1:p9","mode":"stopped"}}' "$X7" > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['
  agent6 w1:p1 working "$O7/.claude/worktrees/foo"; printf ','
  agent6 w1:p2 idle "$O7/.claude/worktrees/foo"; printf ','
  agent6 w1:p4 idle "$X7/.claude/worktrees/lv"; printf ','
  agent6 w1:p3 idle "$O7/.claude/worktrees/bar"
  printf '],"type":"agent_list"}}'; } > "$FX/agents7.json"
export HERDR_ENV=1
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents7.json" opsx collect --root "$RP7")"; assert_eq "$?" 0 "回歸 collect: $J"
assert_eq "$(q "$J" orphans)" '[]' "活卡的 pane、未掃描 repo 的活卡、人自己開的 pane 都不能是孤兒"
export HERDR_ENV=""

# ---------- review 第 2 輪的兩個 BUG：回歸測試 ----------
# (1) opsx 已經關掉的 pane（stop 記 pane_closed_at、reap 記 reaped_at），條目還記著 pane id；herdr 之後把同一個 id 發給別人，
#     人在那棵 worktree 開的 pane 三個條件都符合，不能因此被當成孤兒
RP8="$FX/code-reap8"; mkdir -p "$RP8/o/.git" "$RP8/o/openspec/changes/st" "$RP8/o/openspec/changes/archive/2026-11-01-ar"
O8="$(cd "$RP8/o" && pwd -P)"
for d in "$RP8/o/openspec/changes/st" "$RP8/o/openspec/changes/archive/2026-11-01-ar"; do printf 'schema: opsx\nkind: dev\n' > "$d/.openspec.yaml"; printf '## 一句話\n\nx\n' > "$d/inbox.md"; done
printf '{"o/st":{"pane":"w1:p3","mode":"stopped","pane_closed_at":"2026-11-10T10:00:00+08:00"},"o/ar":{"pane":"w1:p5","mode":"autopilot","reaped_at":"2026-11-10T10:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['
  agent6 w1:p3 idle "$O8/.claude/worktrees/st"; printf ','
  agent6 w1:p5 idle "$O8/.claude/worktrees/ar"
  printf '],"type":"agent_list"}}'; } > "$FX/agents8.json"
export HERDR_ENV=1
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents8.json" opsx collect --root "$RP8")"; assert_eq "$?" 0 "回歸 1 collect: $J"
assert_eq "$(q "$J" orphans)" '[]' "已經關掉的 pane（pane_closed_at / reaped_at）的 id 被重用時，新的 pane 不是孤兒"
# (2) 兩個條目共用一棵 worktree 與一個 pane（chain 續接）：條目順序讓最後一筆是已歸檔的，活著的續接 pane 也不能列成孤兒
RP9="$FX/code-reap9"; mkdir -p "$RP9/o/.git" "$RP9/o/openspec/changes/kid" "$RP9/o/openspec/changes/archive/2026-11-01-par"
O9="$(cd "$RP9/o" && pwd -P)"
for d in "$RP9/o/openspec/changes/kid" "$RP9/o/openspec/changes/archive/2026-11-01-par"; do printf 'schema: opsx\nkind: dev\n' > "$d/.openspec.yaml"; printf '## 一句話\n\nx\n' > "$d/inbox.md"; done
printf '{"o/kid":{"pane":"w1:p1","mode":"autopilot","worktree":"%s/.claude/worktrees/par"},"o/par":{"pane":"w1:p1","mode":"autopilot","worktree":"%s/.claude/worktrees/par"}}' "$O9" "$O9" > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['
  agent6 w1:p1 idle "$O9/.claude/worktrees/par"
  printf '],"type":"agent_list"}}'; } > "$FX/agents9.json"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents9.json" opsx collect --root "$RP9")"; assert_eq "$?" 0 "回歸 2 collect: $J"
assert_eq "$(q "$J" orphans)" '[]' "共用 worktree 與 pane 的活卡（kid）還在，不能列成孤兒"
export HERDR_ENV=""

# ---------- session 條目 <repo>/@<feature> 不是卡（specs/session-dispatch「session 條目不是卡」） ----------
RPS="$FX/code-sess"; mkdir -p "$RPS/o/.git" "$RPS/o/openspec/changes/m3" "$RPS/o/openspec/changes/archive"
OS="$(cd "$RPS/o" && pwd -P)"
printf 'schema: opsx\nkind: dev\n' > "$RPS/o/openspec/changes/m3/.openspec.yaml"; printf '## 一句話\n\nm3\n' > "$RPS/o/openspec/changes/m3/inbox.md"
printf '{"o/@g":{"pane":"w1:p7","mode":"autopilot","worktree":"%s/.claude/worktrees/g"},"o/m3":{"pane":"w1:p7","mode":"autopilot","worktree":"%s/.claude/worktrees/g","feature":"g","via":"@g","herdr_name":"g"}}' "$OS" "$OS" > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['
  agent6 w1:p7 idle "$OS/.claude/worktrees/g"
  printf '],"type":"agent_list"}}'; } > "$FX/agents-sess.json"
export HERDR_ENV=1
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-sess.json" opsx collect --root "$RPS")"; assert_eq "$?" 0 "session collect: $J"
assert_eq "$(q "$J" orphans)" '[]' "session pane 上還有活成員 m3，不是孤兒"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(" ".join(c["slug"] for c in json.load(sys.stdin)["cards"]))')" "m3" "cards 只有成員 m3，沒有 @g"
# 成員 m3 歸檔了（條目還在、排在 session 條目之後）：pane 是孤兒，算給 session 條目，原因 session-done
mv "$RPS/o/openspec/changes/m3" "$RPS/o/openspec/changes/archive/2026-11-10-m3"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-sess.json" opsx collect --root "$RPS")"; assert_eq "$?" 0 "session collect 2: $J"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([[o["pane"],o["slug"],o["reason"]] for o in json.load(sys.stdin)["orphans"]]))')" \
  '[["w1:p7", "@g", "session-done"]]' "成員都收完時 session pane 是孤兒，原因 session-done"
# 成員條目已經不在 dispatch.json：同樣是 session-done，不是 card-missing
printf '{"o/@g":{"pane":"w1:p7","mode":"autopilot","worktree":"%s/.claude/worktrees/g"}}' "$OS" > "$OPSX_STATE_DIR/dispatch.json"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-sess.json" opsx collect --root "$RPS")"; assert_eq "$?" 0 "session collect 3: $J"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([[o["pane"],o["slug"],o["reason"]] for o in json.load(sys.stdin)["orphans"]]))')" \
  '[["w1:p7", "@g", "session-done"]]' "只剩 session 條目時原因是 session-done"
# 主 change 只有 session 條目 o/@g：派工模式讀 @g 的 mode，互動 session 的決定題交使用者（D15）
mkdir -p "$RPS/o/openspec/changes/m5/subs/s1"
printf 'schema: opsx\nkind: dev\n' > "$RPS/o/openspec/changes/m5/.openspec.yaml"; printf '## 一句話\n\nm5\n' > "$RPS/o/openspec/changes/m5/inbox.md"
printf '## g1\ntype: decision\nstatus: open\n問題: 選哪個\n建議: A\n選項: A (Recommended) | B\n' > "$RPS/o/openspec/changes/m5/gates.md"
cp "$RPS/o/openspec/changes/m5/gates.md" "$RPS/o/openspec/changes/m5/subs/s1/gates.md"
printf 'features:\n  - name: g\n    prs:\n      - name: m5\n        status: pending\n        changes:\n          - name: s1\n            status: pending\n' > "$RPS/o/openspec/workplan.yaml"
printf '{"o/@g":{"pane":"w1:p7","mode":"interactive","worktree":"%s/.claude/worktrees/g"}}' "$OS" > "$OPSX_STATE_DIR/dispatch.json"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-sess.json" opsx collect --root "$RPS")"; assert_eq "$?" 0 "session mode collect: $J"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print([c["waiting"]["mode"] for c in json.load(sys.stdin)["cards"] if c["slug"]=="m5"][0])')" interactive "主 change 沒有自己的條目，mode 讀 @g：$J"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print([s["waiting"]["mode"] for f in json.load(sys.stdin)["sessions"] for m in f["mains"] for s in m["subs"] if s["slug"]=="s1"][0])')" interactive "子 change 的 mode 也讀 @g：$J"
rm -rf "$RPS/o/openspec/changes/m5" "$RPS/o/openspec/workplan.yaml"
export HERDR_ENV=""

# ---------- gate type 同義詞、type 不明、needs: run（gate-type-normalize） ----------
R7="$FX/code7"; mkdir -p "$R7/r6/.git"
gcard() { # <slug> <gates.md 內容>
  local d="$R7/r6/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-10\nkind: dev\n' > "$d/.openspec.yaml"; printf '## 一句話\n\n%s\n' "$1" > "$d/inbox.md"
  printf '## 1\n\n- [ ] 1.1 a\n' > "$d/tasks.md"; printf '%b' "$2" > "$d/gates.md"
}
gcard t-auth    '## g1\ntype: authorization\naction: push\nstatus: open\n問題: push？\n建議: 允許\n'
gcard t-unk     '## g1\ntype: approval\naction: run-tests\nstatus: open\n問題: 跑測試\n'
gcard t-noact   '## g1\ntype: approval\nstatus: open\n問題: 沒寫 action\n'
gcard t-mcp     '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read, mcp__claude_ai_Claude_Docs__query\nstatus: open\n問題: 讀規格\n'
gcard t-mcpbad  '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs\nstatus: open\n問題: 整台 server\n'
gcard t-mcpmix  '## g1\ntype: approval\naction: push, mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: 混了 Bash 動作\n'
gcard t-mcpcx   '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: codex 卡讀規格\n'
gcard t-mcpia   '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: interactive 卡讀規格\n'
gcard t-mcprel  '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: released 的 codex 卡讀規格\n'
gcard t-mcpnone '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: 沒派出的卡讀規格\n'
gcard t-mcpstop '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: stopped 的卡讀規格\n'
gcard t-mcpold  '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: 條目沒記 agent 的卡讀規格\n'
gcard t-pushnone '## g1\ntype: approval\naction: push\nstatus: open\n問題: 沒派出的卡 push\n'
gcard t-mcpiarel '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: released 的 interactive 卡讀規格\n'
gcard t-zh-dec  '## g1\ntype: 等待決定\nstatus: open\n問題: 哪個？\n選項: A | B (Recommended)\n'
gcard t-zh-auth '## g1\ntype:  等待授權 \naction: push\nstatus: open\n問題: push？\n'
gcard t-notype  '## g1\nstatus: open\n問題: 沒寫 type\n建議: 照做\n'
gcard t-ish     '## g1\ntype: approval-ish\nstatus: open\n問題: 表外\n'
gcard t-run     '## g1\ntype: decision\nneeds: run\nstatus: open\n問題: 跑一下\n建議: ls -la /tmp\n'
gcard t-runby   '## g1\ntype: approval\naction: push\nneeds: run\nby: coordinator\nstatus: open\n問題: push？\n建議: git push gitlab feat/a/mikaela-lin\n'
gcard t-runby2  '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑一下\n建議: chmod +x x.sh\n\n## g2\ntype: decision\nstatus: open\n問題: 選\n選項: B | C\n'
gcard t-plain   '## g1\ntype: decision\nstatus: open\n問題: 選\n選項: A | B\n建議: A\n'
gcard t-badneed '## g1\ntype: decision\nneeds: ssh\nstatus: open\n問題: 選\n'
gcard t-waits   '## g1\ntype: decision\nwaits-on:  grant-gate-levels \nstatus: open\n問題: 等別張卡\n建議: 合併後再開\n'
gcard t-waitsempty '## g1\ntype: decision\nwaits-on:\nstatus: open\n問題: 空值\n建議: 合併後再開\n'
# split gate：拆法有兩行 main change 時，explore 忘了刪的 (Recommended) 與建議都不算建議；只有一行照舊
SPLIT_HEAD='## split\ntype: decision\nstatus: open\n問題: 照這個拆法建殼、寫 workplan？\n拆法:\n  - session s1 (milestone: none, depends-on: [])\n    - main change pa · feat/pa/x (depends-on: [])\n      - sub-change sa (depends-on: [])\n'
gcard t-split2 "$SPLIT_HEAD"'    - main change pb · feat/pb/x (depends-on: [pa])（不當子 change：要單獨上線）\n選項: 照這個拆法 (Recommended) | 改拆法 | 不拆\n建議: 照這個拆法\n'
gcard t-split1 "$SPLIT_HEAD"'選項: 照這個拆法 (Recommended) | 改拆法 | 不拆\n'
# 拆法題的主 change 數：寫法不同也要算到（split-main-count-format）
SPLIT_Q='## split\ntype: decision\nstatus: open\n問題: 照這個拆法建殼？\n建議: 照這樣拆\n'
gcard sp-half "$SPLIT_Q"'拆法:\n- main change a\n- main change b\n選項: 照這樣拆 | 改拆法\n'
gcard sp-full "$SPLIT_Q"'拆法：\n- main change a\n- main change b\n選項: 照這樣拆 | 改拆法\n'
gcard sp-zh   "$SPLIT_Q"'拆法:\n- 主 change a\n- 主 change b\n選項: 照這樣拆 | 改拆法\n'
gcard sp-bare "$SPLIT_Q"'選項: 照這樣拆 | 改拆法\n- main change a\n- main change b\n'
gcard sp-one  "$SPLIT_Q"'拆法:\n- main change a\n選項: 照這樣拆 | 改拆法\n'
# 證據、問題引用到「- main change」的行不算主 change
gcard sp-quote "$SPLIT_Q"'證據: 上一輪寫了\n- main change x\n- main change y\n拆法:\n- main change a\n選項: 照這樣拆 | 改拆法\n'
# 逐項選項的編號寫法：數字開頭加空白、.、)、、都收；字母編號與清單符號不收
gcard t-optnum '## g1\ntype: decision\nstatus: open\n問題: 各選一個\n選項: 逐項\n1 刪除分支\n1. 刪除分支\n1) 刪除分支\n1、刪除分支\nA. 刪除分支\n- 刪除分支\n'
# 邏輯表 ⚠ gate：`選項:` 底下以題號開頭的逐項選項行進 waiting.items，讓 gaterule 比對被選那一項
gcard t-lmap '## logic-map-undecided-r1\ntype: decision\nstatus: open\n問題: 各選一個\n選項: 1A 2A (Recommended) | 逐項另選\n1 D3 欄位：A 直接 DROP COLUMN legacy (Recommended) | B 保留\n2 D5 文案：A 照舊 (Recommended) | B 改短\n建議: 1A 2A\n'
printf '{"r6/t-mcp":{"pane":"w1:p8","mode":"autopilot","agent":"claude"},"r6/t-mcpcx":{"pane":"w1:p9","mode":"autopilot","agent":"codex"},"r6/t-mcpia":{"pane":"w1:p10","mode":"interactive","agent":"claude"},"r6/t-mcprel":{"pane":"w1:p11","mode":"autopilot","agent":"codex","released_at":"2026-12-01T10:00:00+08:00"},"r6/t-mcpstop":{"pane":"w1:p12","mode":"stopped","stopped_mode":"autopilot","agent":"claude"},"r6/t-mcpold":{"pane":"w1:p13","mode":"autopilot"},"r6/t-mcpiarel":{"pane":"w1:p14","mode":"interactive","agent":"claude","released_at":"2026-12-01T10:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
J="$(opsx collect --root "$R7")"; assert_eq "$?" 0 "gate-type collect rc"
assert_eq "$(q "$(card "$J" r6 t-lmap)" waiting.items)" '["1 D3 欄位：A 直接 DROP COLUMN legacy (Recommended) | B 保留", "2 D5 文案：A 照舊 (Recommended) | B 改短"]' "邏輯表 gate 的逐項選項進 waiting.items"
assert_eq "$(q "$(card "$J" r6 t-plain)" waiting.items)" '[]' "一般 gate 沒有逐項選項"
assert_eq "$(q "$(card "$J" r6 t-split2)" waiting.recommended)" null "兩張主 change 的 split gate 沒有建議"
assert_eq "$(q "$(card "$J" r6 t-split2)" waiting.options)" '["照這個拆法", "改拆法", "不拆"]' "兩張主 change 的 split gate 選項照列"
assert_eq "$(q "$(card "$J" r6 t-split1)" waiting.recommended)" 照這個拆法 "一張主 change 的 split gate 照 (Recommended) 取建議"
assert_eq "$(q "$(card "$J" r6 sp-half)" waiting.recommended)" null "「拆法:」底下兩行 main change 沒有建議"
assert_eq "$(q "$(card "$J" r6 sp-full)" waiting.recommended)" null "「拆法：」全形冒號也算"
assert_eq "$(q "$(card "$J" r6 sp-zh)" waiting.recommended)" null "「- 主 change」也算"
assert_eq "$(q "$(card "$J" r6 sp-bare)" waiting.recommended)" 照這樣拆 "不在拆法底下的 main change 不算"
assert_eq "$(q "$(card "$J" r6 sp-one)" waiting.recommended)" 照這樣拆 "只有一個主 change，建議留著"
assert_eq "$(q "$(card "$J" r6 sp-quote)" waiting.recommended)" 照這樣拆 "證據欄引用的 main change 不算，拆法底下只有一條"
assert_eq "$(q "$(card "$J" r6 t-optnum)" waiting.items)" '["1 刪除分支", "1. 刪除分支", "1) 刪除分支", "1、刪除分支"]' "數字加空白、.、)、、收；A. 與 - 不收"
w() { q "$(card "$J" r6 "$1")" "waiting.$2"; }
assert_eq "$(w t-auth type)" 等待授權 "authorization 是授權"
assert_eq "$(w t-auth options)" '["這次", "這張卡", "這個 repo 永遠", "拒絕"]'
# action 不是閘門會查的動作、或沒寫：--grant 一定失敗，所以不給授權選項，只留拒絕（grant-action）
assert_eq "$(w t-unk options)" '["拒絕"]' "表外 action 沒有授權選項"
assert_eq "$(w t-noact options)" '["拒絕"]' "沒寫 action 沒有授權選項"
assert_eq "$(w t-unk type)" 等待授權 "表外 action 仍是授權題"
# MCP 工具名只給卡層與 repo 層（mcp-grant）；只寫到 server 的不合格，只留拒絕
assert_eq "$(w t-mcp options)" '["這張卡", "這個 repo 永遠", "拒絕"]' "合格的 MCP action 給兩級授權"
assert_eq "$(w t-mcpbad options)" '["拒絕"]' "只寫到 server 的 MCP action 只給拒絕"
# 只給拒絕時看板說出哪個值不合格（D31）；合格的與 Bash 動作沒有這欄
case "$(w t-mcpbad action_error)" in *'「mcp__claude_ai_Claude_Docs」'*) ;; *) fail "只寫到 server 要說出不合格的值: $(w t-mcpbad action_error)" ;; esac
assert_eq "$(w t-mcpmix options)" '["拒絕"]' "混了 Bash 動作的 MCP action 只給拒絕"
case "$(w t-mcpmix action_error)" in *'「push」'*) ;; *) fail "混了 Bash 動作要說出 push: $(w t-mcpmix action_error)" ;; esac
assert_eq "$(w t-mcp action_error)" null "合格的 MCP action 沒有 action_error"
assert_eq "$(w t-auth action_error)" null "Bash 動作沒有 action_error"
# codex 讀不到卡層 MCP 授權，answer 一定拒絕「這張卡」，看板就不給那顆按鈕
assert_eq "$(w t-mcpcx options)" '["這個 repo 永遠", "拒絕"]' "codex 卡的 MCP gate 不給這張卡"
# interactive 的 settings 不寫 MCP allow（D13）；released 的 codex 卡 answer 仍認得是 codex（D14）
assert_eq "$(w t-mcpia options)" '["這個 repo 永遠", "拒絕"]' "interactive 卡的 MCP gate 不給這張卡"
assert_eq "$(w t-mcprel options)" '["這個 repo 永遠", "拒絕"]' "released 的 codex 卡的 MCP gate 不給這張卡"
# 沒派出或已 stopped 的卡，answer 的「這張卡」一定回沒派出（D15）；Bash 動作照舊；條目沒記 agent 的舊條目當 claude
assert_eq "$(w t-mcpnone options)" '["這個 repo 永遠", "拒絕"]' "沒派出的卡的 MCP gate 不給這張卡"
assert_eq "$(w t-mcpstop options)" '["這個 repo 永遠", "拒絕"]' "stopped 的卡的 MCP gate 不給這張卡"
assert_eq "$(w t-mcpold options)" '["這張卡", "這個 repo 永遠", "拒絕"]' "條目沒記 agent 的卡照 claude 給三個"
assert_eq "$(w t-pushnone options)" '["這次", "這張卡", "這個 repo 永遠", "拒絕"]' "沒派出的卡的 Bash 動作 gate 照舊"
# released 的 interactive 卡：answer 不看 released_at，仍認得是 interactive 而拒絕（D27）
assert_eq "$(w t-mcpiarel options)" '["這個 repo 永遠", "拒絕"]' "released 的 interactive 卡的 MCP gate 不給這張卡"
assert_eq "$(w t-zh-dec type)" 等待決定; assert_eq "$(w t-zh-dec options)" '["A", "B"]'
assert_eq "$(w t-zh-auth type)" 等待授權 "值前後有空白"
assert_eq "$(w t-notype type)" "type 不明" "沒寫 type 不再當決定"
assert_eq "$(w t-notype options)" '[]'; assert_eq "$(w t-notype gate_id)" g1; assert_eq "$(w t-notype question)" "沒寫 type"
assert_eq "$(w t-ish type)" "type 不明" "表外的值"
assert_eq "$(w t-run needs)" run; assert_eq "$(w t-run type)" 等待決定; assert_eq "$(w t-run recommended)" "ls -la /tmp"
assert_eq "$(w t-plain needs)" null "沒標 needs"
assert_eq "$(w t-badneed needs)" null "needs 只認 run"
assert_eq "$(w t-auth needs)" null; assert_eq "$(w t-notype needs)" null
# waits-on：gate 明寫等哪張卡才有值，建議裡的「合併後」不算（coordinate-split-park）
assert_eq "$(w t-waits waits_on)" grant-gate-levels "waits-on 帶進 waiting，去掉前後空白"
assert_eq "$(w t-waits type)" 等待決定 "waits-on 不改 type"
assert_eq "$(w t-plain waits_on)" null "沒寫 waits-on"
assert_eq "$(w t-waitsempty waits_on)" null "空值當沒寫"
assert_eq "$(w t-run waits_on)" null "建議含文字也不影響"
# by: coordinator：讀進 waiting.by；全是代跑題的卡不進待處理，還有要人答的或沒標 by 的照樣進（coordinator-run-owned）
assert_eq "$(w t-runby by)" coordinator "寫了 by coordinator"
assert_eq "$(w t-run by)" null "沒寫 by"
# 沒派出的卡 coordinate 不處理，代跑題沒人跑，照人的題進待處理
assert_eq "$(q "$(card "$J" r6 t-runby)" section)" 待處理 "沒派出的卡，代跑題照樣進待處理"
assert_eq "$(w t-runby gate_id)" g1 "waiting 照舊是第一個 open gate"
assert_eq "$(q "$(card "$J" r6 t-runby2)" section)" 待處理 "代跑題後面還有要人答的題"
assert_eq "$(q "$(card "$J" r6 t-run)" section)" 待處理 "沒標 by 的 needs run"
# 「等你」計數跟分區同一判斷：代跑題後面還有要人答的題算等你，只剩代跑題不算（design D10）
assert_eq "$(q "$(card "$J" r6 t-runby2)" progress_class)" waiting_on_you "代跑題後面還有要人答的題算等你"
assert_eq "$(q "$(card "$J" r6 t-runby)" progress_class)" waiting_on_you "沒派出的卡只剩代跑題也算等你"
# 派出去的卡只剩代跑題：agent 在工作是進行中，agent 停著是等待中「等協調者」
O7="$(cd "$R7/r6" && pwd -P)"
printf '{"r6/t-runby":{"pane":"w1:p1","mode":"autopilot","worktree":"%s/.claude/worktrees/a"},"r6/t-runby2":{"pane":"w1:p2","mode":"autopilot","worktree":"%s/.claude/worktrees/b"}}' "$O7" "$O7" > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['
  agent6 w1:p1 working "$O7/.claude/worktrees/a"; printf ','
  agent6 w1:p2 idle "$O7/.claude/worktrees/b"
  printf '],"type":"agent_list"}}'; } > "$FX/agents-runby.json"
export HERDR_ENV=1
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-runby.json" opsx collect --root "$R7")"; assert_eq "$?" 0 "派出去的代跑卡 collect: $J"
assert_eq "$(q "$(card "$J" r6 t-runby)" section)" 進行中 "派出去、agent 在工作、只剩代跑題"
assert_eq "$(q "$(card "$J" r6 t-runby)" progress_class)" developing "派出去、只剩代跑題不算等你"
assert_eq "$(q "$(card "$J" r6 t-runby2)" section)" 待處理 "派出去、還有要人答的題"
printf '{"r6/t-runby":{"pane":"w1:p2","mode":"autopilot","worktree":"%s/.claude/worktrees/b"}}' "$O7" > "$OPSX_STATE_DIR/dispatch.json"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-runby.json" opsx collect --root "$R7")"; assert_eq "$?" 0 "派出去的代跑卡 collect 2: $J"
assert_eq "$(q "$(card "$J" r6 t-runby)" section)" 等待中 "派出去、agent 停著、只剩代跑題"
assert_eq "$(q "$(card "$J" r6 t-runby)" hold)" 等協調者 "停著等協調者代跑"
# coordinate 停的卡照一般規則：代跑題沒人跑，進待處理；人停的是往後排，進等待中（deferred-to-waiting D1）
printf '{"r6/t-runby":{"pane":"w1:p2","mode":"stopped","stopped_by":"coordinate","worktree":"%s/.claude/worktrees/b"}}' "$O7" > "$OPSX_STATE_DIR/dispatch.json"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-runby.json" opsx collect --root "$R7")"; assert_eq "$?" 0 "已停的代跑卡 collect: $J"
assert_eq "$(q "$(card "$J" r6 t-runby)" section)" 待處理 "coordinate 停的卡，代跑題照樣進待處理"
printf '{"r6/t-runby":{"pane":"w1:p2","mode":"stopped","stopped_by":"human","worktree":"%s/.claude/worktrees/b"}}' "$O7" > "$OPSX_STATE_DIR/dispatch.json"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-runby.json" opsx collect --root "$R7")"; assert_eq "$?" 0 "人停的代跑卡 collect: $J"
assert_eq "$(q "$(card "$J" r6 t-runby)" section) $(q "$(card "$J" r6 t-runby)" hold)" "等待中 使用者往後排" "人停的卡，代跑題也不進待處理"
# ring3 的看板標示（db-tests-auto-run「看板標示」Scenario Outline）：coordinate 寫的 <state>/ring3/status.json 決定標示，
# 程式在跑與排隊不進待處理；紅 3 次或設定不符時 coordinate 拿掉 by: coordinator，交使用者的題進待處理
R3Q='## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑 ring3\n建議: pnpm vitest run --project ring3 a.integration.test.ts\n'
gcard t-r3 "$R3Q"
printf '{"r6/t-r3":{"pane":"w1:p2","mode":"autopilot","worktree":"%s/.claude/worktrees/b"}}' "$O7" > "$OPSX_STATE_DIR/dispatch.json"
mkdir -p "$OPSX_STATE_DIR/ring3"
# 標示只在協調者活著時算數（design D8），這段的協調者剛跑完一輪
printf '%s == 結束：1 張卡，收尾 0 張\n' "$(ago_log 1)" > "$OPSX_STATE_DIR/coordinator.log"
# 狀態|標示|區
while IFS='|' read -r mark want_hold want_section; do
  printf '{"r6/t-r3\\tg1": "%s"}\n' "$mark" > "$OPSX_STATE_DIR/ring3/status.json"
  J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-runby.json" opsx collect --root "$R7")"; assert_eq "$?" 0 "ring3 [$mark] collect: $J"
  assert_eq "$(q "$(card "$J" r6 t-r3)" section) $(q "$(card "$J" r6 t-r3)" hold)" "$want_section $want_hold" "ring3 [$mark]"
done <<'ROWS'
程式在跑|程式在跑|等待中
排隊：記憶體不足|排隊：記憶體不足|等待中
ROWS
# 標示只認還開著、還交 coordinate 跑的那個 gate：status.json 留著舊標示也不蓋掉交給使用者的題
while IFS='|' read -r why; do
  gcard t-r3 "## g1\ntype: decision\nneeds: run\nstatus: open\n問題: （coordinate 不自動跑：${why}）跑 ring3\n建議: pnpm vitest run --project ring3 a.integration.test.ts\n"
  J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-runby.json" opsx collect --root "$R7")"; assert_eq "$?" 0 "ring3 交使用者 collect: $J"
  assert_eq "$(q "$(card "$J" r6 t-r3)" section) $(q "$(card "$J" r6 t-r3)" waiting.type)" "待處理 等待決定" "ring3 交使用者：$why"
done <<'ROWS'
a.integration.test.ts 紅了 3 次
沒有 ring3.conf
ROWS
rm -rf "$R7/r6/openspec/changes/t-r3" "$OPSX_STATE_DIR/ring3"
export HERDR_ENV=""
printf '{}' > "$OPSX_STATE_DIR/dispatch.json"

# ---------- session：workplan 的 feature 收成 sessions[]（specs/board-collect「收成 session 的 feature」等四條） ----------
R6="$FX/code6"; S6="$FX/state6"; mkdir -p "$R6/s/.git" "$R6/t/.git" "$R6/u/.git" "$R6/t/openspec/changes" "$R6/u/openspec/changes" "$S6"
sess() { printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
s=[s for s in d["sessions"] if s["repo"]==sys.argv[1] and s["feature"]==sys.argv[2]]
print(json.dumps(s[0],ensure_ascii=False) if s else "null")' "$2" "$3"; }
ROOT_SAVED="$ROOT"; ROOT="$R6"
# bt：主 change 在 review（tasks 全勾、tests green），底下三個子殼
D=$(mkcard s bt); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"; printf '{"phase":"review","tests":"green"}' > "$D/status.json"
mkdir -p "$D/subs/ct" "$D/subs/as" "$D/subs/ui"
printf '# p\n' > "$D/subs/ct/proposal.md"; printf '## 1\n\n- [ ] 1.1 a\n' > "$D/subs/ct/tasks.md"; printf '[]' > "$D/subs/ct/status.json"   # 合法 JSON 但不是 object
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n選項: A | B (Recommended)\n' > "$D/subs/as/gates.md"
printf '# p\n' > "$D/subs/ui/proposal.md"; printf '{"phase": "apply", "tests": "unknown", "worker": "subagent-2"}' > "$D/subs/ui/status.json"
mkcard s fx1 >/dev/null; mkcard s solo >/dev/null
mkdir -p "$R6/s/openspec/changes/z1/subs/z1b"   # z1 已合併、殼只剩 subs/：不是卡，但讓 fdone 有子殼
cat > "$R6/s/openspec/workplan.yaml" <<'EOF'
features:
  - name: fb
    prs:
      - name: m1
        status: merged
        changes:
          - name: a1
            status: done
          - name: a2
            status: done
          - name: a3
            status: done
          - name: a4
            status: done
      - name: bt
        status: in-progress
        changes:
          - name: ct
            status: in-progress
          - name: as
            status: pending
          - name: ui
            status: done
  - name: fx
    prs:
      - name: fx1
        status: in-progress
        changes:
          - name: fx1
            status: in-progress
          - name: fx1-fix
            status: pending
  - name: solo
    prs:
      - name: solo
        status: in-progress
        changes:
          - name: solo
            status: in-progress
  - name: fdone
    prs:
      - name: z1
        status: merged
        changes:
          - name: z1
            status: done
          - name: z1b
            status: done
      - name: z2
        status: merged
        changes:
          - name: z2
            status: done
  - name: fdup
    prs:
      - name: bt
        status: in-progress
        changes:
          - name: ct
            status: in-progress
EOF
printf 'features:\n  - name: \xff\xfe\n' > "$R6/t/openspec/workplan.yaml"   # 不是 UTF-8
printf 'features: oops\n' > "$R6/u/openspec/workplan.yaml"                 # features 不是 list
printf '{"s/bt":{"workspace":"s","tab":"t1","pane":"p-bt","agent":"bt","model":"claude-opus-5-5","mode":"autopilot","kind":"dev","branch":"feat/bt/mikaela","grants":[],"started_at":"2026-11-05T09:00:00+08:00"}}' > "$S6/dispatch.json"
J="$(opsx collect --root "$R6" --state "$S6")"; assert_eq "$?" 0 "session collect rc: $J"
WS="$(cd "$R6/s" && pwd -P)/openspec/workplan.yaml"; WT="$(cd "$R6/t" && pwd -P)/openspec/workplan.yaml"; WU="$(cd "$R6/u" && pwd -P)/openspec/workplan.yaml"
# 1.1 哪些 feature 收：只有 PR 掛子殼的；一個 PR 掛兩個平放 change（fx）與 1 PR 1 change（solo）都不收；workplan 壞的 repo 沒有 session、各記一筆 errors
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(" ".join("%s/%s" % (s["repo"], s["feature"]) for s in json.load(sys.stdin)["sessions"]))')" "s/fb s/fdone s/fdup"
for k in solo fx1; do
  C="$(card "$J" s $k)"; assert_eq "$(printf '%s' "$C" | python3 -I -c 'import json,sys;print("session" in json.load(sys.stdin))')" False "$k 的卡沒有 session 欄"
done
for w in "$WT" "$WU"; do
  assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(sum(1 for e in json.load(sys.stdin)["errors"] if e["source"]==sys.argv[1]))' "$w")" 1 "壞 workplan 一筆 errors：$w $(q "$J" errors)"
done
# 1.2 樹：mains 依 PR 順序；有卡的主 change 跟卡同值；沒資料夾的 merged PR 是 archive；subs 依 changes 順序
F="$(sess "$J" s fb)"
assert_eq "$(q "$F" mains.0.slug) $(q "$F" mains.0.pr_status) $(q "$F" mains.0.stage) $(q "$F" mains.0.section)" "m1 merged archive 已完成"
assert_eq "$(q "$F" mains.0.subs.0)" '{"hold": null, "needs_you": false, "open_gates": [], "slug": "a1", "stage": null, "status": "done", "waiting": null, "worker": null}'
assert_eq "$(printf '%s' "$F" | python3 -I -c 'import json,sys;print([s["slug"] for s in json.load(sys.stdin)["mains"][1]["subs"]])')" "['ct', 'as', 'ui']"
assert_eq "$(printf '%s\n%s' "$F" "$(card "$J" s bt)" | python3 -I -c 'import json,sys
m,c=[json.loads(l) for l in sys.stdin.read().split("\n")]; m=m["mains"][1]
ks=["stage","section","dispatch","agent_status","open_gates","waiting"]
print([k for k in ks if m[k]!=c[k]], m["slug"], m["pr_status"], m["stage"], m["section"], m["dispatch"]["pane"])')" "[] bt in-progress review 等待中 p-bt"
assert_eq "$(q "$F" mains.1.subs.1.open_gates)" '[{"id": "g1", "opened_at": null}]'
assert_eq "$(q "$F" mains.1.subs.1.waiting.type) $(q "$F" mains.1.subs.1.waiting.recommended) $(q "$F" mains.1.subs.1.stage)" "等待決定 B inbox"
assert_eq "$(q "$F" mains.1.subs.0.stage) $(q "$F" mains.1.subs.0.worker) $(q "$F" mains.1.subs.0.status)" "apply null in-progress"
assert_eq "$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(sum(1 for e in json.load(sys.stdin)["errors"] if e["source"].endswith("/subs/ct/status.json")))')" 2 "status.json 不是 object 記 errors（bt/ct 在 fb 與 fdup 各讀一次），站點改由檔推"
assert_eq "$(q "$F" mains.1.subs.2.stage) $(q "$F" mains.1.subs.2.worker)" "apply subagent-2"
# 子 change 的 ring3 代跑題帶 coordinate 寫的標示（sub-coordinator-gates-todo specs/board-collect 四條 Scenario）
AS_GATES="$(cat "$D/subs/as/gates.md")"
printf '## r3\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑 ring3\n建議: pnpm vitest run --project ring3 a.integration.test.ts\n' > "$D/subs/as/gates.md"
mkdir -p "$S6/ring3"
printf '{"s/bt/as\\tr3": "程式在跑"}\n' > "$S6/ring3/status.json"
printf '%s == 結束：1 張卡，收尾 0 張\n' "$(ago_log 1)" > "$S6/coordinator.log"
J2="$(opsx collect --root "$R6" --state "$S6")"; assert_eq "$?" 0 "子 change ring3 標示 collect rc: $J2"
assert_eq "$(q "$(sess "$J2" s fb)" mains.1.subs.1.hold)" "程式在跑" "子 change 的 ring3 代跑題帶標示"
# 協調者停了：status.json 的舊標示不算，題回到可答（design D8）
printf '%s == 結束：1 張卡，收尾 0 張\n' "$(ago_log 40)" > "$S6/coordinator.log"
J2="$(opsx collect --root "$R6" --state "$S6")"; assert_eq "$?" 0 "協調者停了 collect rc: $J2"
assert_eq "$(q "$J2" coordinator_stale) $(q "$(sess "$J2" s fb)" mains.1.subs.1.hold)" "true null" "協調者停了，子 change 不帶 ring3 標示"
printf '%s == 結束：1 張卡，收尾 0 張\n' "$(ago_log 1)" > "$S6/coordinator.log"
# 同一個子 change 另有要人回的題：標示不能蓋掉它，跟主卡只在不要人時才算 hold 同一條（review R1.1）
printf '## r3\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑 ring3\n建議: pnpm vitest run --project ring3 a.integration.test.ts\n\n## g2\ntype: approval\nstatus: open\n問題: 要不要推\naction: push\n' > "$D/subs/as/gates.md"
J2="$(opsx collect --root "$R6" --state "$S6")"; assert_eq "$?" 0 "子 change 代跑加要人題 collect rc: $J2"
assert_eq "$(q "$(sess "$J2" s fb)" mains.1.subs.1.hold) $(q "$(sess "$J2" s fb)" mains.1.subs.1.needs_you)" "null true" "子 change 有要人回的題時不帶 hold"
# waiting 取要人回的那題，代跑中的 ring3 題不當 waiting，樹上才印得出、答得到 g2（design D7）
assert_eq "$(q "$(sess "$J2" s fb)" mains.1.subs.1.waiting.gate_id)" "g2" "子 change 的 waiting 是要人回的題，不是代跑題"
printf '## r3\ntype: decision\nneeds: run\nstatus: open\n問題: 跑 ring3\n建議: pnpm vitest run --project ring3 a.integration.test.ts\n' > "$D/subs/as/gates.md"
J2="$(opsx collect --root "$R6" --state "$S6")"; assert_eq "$?" 0 "子 change ring3 交使用者 collect rc: $J2"
assert_eq "$(q "$(sess "$J2" s fb)" mains.1.subs.1.hold)" "null" "交給使用者的 ring3 題不帶標示"
printf '## r3\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑 ring3\n建議: pnpm vitest run --project ring3 a.integration.test.ts\n' > "$D/subs/as/gates.md"
printf '{"s/bt\\tr3": "程式在跑"}\n' > "$S6/ring3/status.json"
J2="$(opsx collect --root "$R6" --state "$S6")"; assert_eq "$?" 0 "主卡標示 collect rc: $J2"
assert_eq "$(q "$(sess "$J2" s fb)" mains.1.subs.1.hold)" "null" "標示記在主卡不套到子 change"
rm -rf "$S6/ring3"
J2="$(opsx collect --root "$R6" --state "$S6")"; assert_eq "$?" 0 "沒有標示檔 collect rc: $J2"
assert_eq "$(q "$(sess "$J2" s fb)" mains.1.subs.1.hold) $(q "$(sess "$J2" s fb)" mains.1.subs.1.waiting.gate_id)" "null r3" "沒有標示檔時子 change 不帶 hold"
printf '%s\n' "$AS_GATES" > "$D/subs/as/gates.md"
# 1.3 一行：計數、目前站、section（子 change 的 gate 讓 session 進待處理，主 change 卡本身是等待中）
assert_eq "$(q "$F" main_done)/$(q "$F" main_total) $(q "$F" sub_done)/$(q "$F" sub_total)" "1/2 5/7"
assert_eq "$(q "$F" current)" '{"slug": "bt", "stage": "review"}'
assert_eq "$(q "$F" section)" 待處理
F="$(sess "$J" s fdone)"; assert_eq "$(q "$F" section) $(q "$F" current) $(q "$F" main_done)/$(q "$F" main_total)" "已完成 null 2/2"
# 1.4 卡標上 session，卡仍在 cards[]；bt 同時在 fb 與 fdup：取第一個，記一筆 errors
assert_eq "$(q "$(card "$J" s bt)" session)" s/fb
E="$(printf '%s' "$J" | python3 -I -c 'import json,sys;print(json.dumps([e for e in json.load(sys.stdin)["errors"] if e["source"]==sys.argv[1]],ensure_ascii=False))' "$WS")"
assert_eq "$(printf '%s' "$E" | python3 -I -c 'import json,sys;print(len(json.load(sys.stdin)))')" 1 "重複 slug 一筆 errors：$E"
printf '%s' "$E" | grep -q 'bt' || fail "重複 slug 的 error 要指名 bt：$E"
# 子 change 的 ring3 題也顯示 coordinate 寫的標示，鍵帶子 change 名（db-tests-auto-run D30）；記在主卡鍵的標示不算子 change 的
cp "$D/subs/as/gates.md" "$FX/as-gates.md"
printf '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑 ring3\n建議: pnpm vitest run --project ring3 a.integration.test.ts\n' > "$D/subs/as/gates.md"
mkdir -p "$S6/ring3"
while IFS='|' read -r key want; do
  printf '{"%s\\tg1": "程式在跑"}\n' "$key" > "$S6/ring3/status.json"
  F="$(sess "$(opsx collect --root "$R6" --state "$S6")" s fb)"
  assert_eq "$(q "$F" mains.1.subs.1.hold)" "$want" "子 change ring3 標示 [$key]"
done <<'ROWS'
s/bt/as|程式在跑
s/bt|null
ROWS
cp "$FX/as-gates.md" "$D/subs/as/gates.md"; rm -rf "$S6/ring3"
ROOT="$ROOT_SAVED"

# ---------- 可以合併要 agent 停手、使用者審過這個版本（specs/board-collect 同名 Requirement） ----------
RM="$FX/codem"; SM="$FX/statem"; mkdir -p "$RM/m/.git" "$SM"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$FX/mr-21.json"
mr21() { # <slug> <邏輯表那一行，空字串表示沒有這一段> [review 四桶那段的內文]：MR 全綠的卡，卡目錄有 logic-map.md
  local d="$RM/m/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-17\nkind: bug-fix\n' > "$d/.openspec.yaml"
  printf -- '---\ntype: bug\nsource: me\nfound: 2026-11-17\n---\n\n## 一句話\n\n%s\n' "$1" > "$d/inbox.md"
  printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$d/tasks.md"
  printf '# Review · %s · 第 1 輪\n\n## 四桶\n%s\n## MR\nhttps://gitlab.example.com/acmecorp/m/-/merge_requests/21\n' "$1" "${3:-$'### 待修（範圍內）\n### Consider\n### Noted\n'}" > "$d/report.md"
  [ -z "$2" ] || printf '\n## 邏輯表\n%s\n' "$2" >> "$d/report.md"; printf "\n## 給使用者審\n看這支\n" >> "$d/report.md"
  printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' >"$d/logic-map.md"
  [ -n "${NOT_APPROVED:-}" ] || fx_approve "$RM/m" "$1" "${AFTER:-abc1234def}"
  printf '%s' "$d"
}
NOT_APPROVED=1 mr21 wait "openspec/changes/wait/logic-map.md · abc1234" >/dev/null
NOT_APPROVED=1 mr21 waitbusy "openspec/changes/waitbusy/logic-map.md · abc1234" >/dev/null
mr21 oldmap "openspec/changes/oldmap/logic-map.md · 9f8e7d6" >/dev/null
mr21 ok "openspec/changes/ok/logic-map.md · abc1234" >/dev/null
mr21 working "openspec/changes/working/logic-map.md · abc1234" >/dev/null
AFTER=9f8e7d6 mr21 stale "openspec/changes/stale/logic-map.md · abc1234" >/dev/null
mr21 failed "產表失敗：無 Agent 工具" >/dev/null
mr21 nosec "" >/dev/null
mr21 short "openspec/changes/short/logic-map.md · abc123" >/dev/null
mr21 unknown "openspec/changes/unknown/logic-map.md · abc1234" >/dev/null
mr21 nodisp "openspec/changes/nodisp/logic-map.md · abc1234" >/dev/null
mr21 done "openspec/changes/done/logic-map.md · abc1234" >/dev/null
D=$(mr21 nomap "openspec/changes/nomap/logic-map.md · abc1234"); rm "$D/logic-map.md"
# review 留給人決定的項（D2）：待修有項、Consider 有沒處理的項不算；Consider 標了開卡或接受算處理過
mr21 consider "openspec/changes/consider/logic-map.md · abc1234" $'### 待修（範圍內）\n### Consider\n- a.ts:3 測試沒蓋到空字串 · D-id none · 來源 C\n### Noted\n' >/dev/null
mr21 pending "openspec/changes/pending/logic-map.md · abc1234" $'### 待修（範圍內）\n- a.ts:9 漏判 null · task R1.1\n### Consider\n' >/dev/null
mr21 carded "openspec/changes/carded/logic-map.md · abc1234" $'### 待修（範圍內）\n### Consider\n- a.ts:3 測試沒蓋到空字串 · 開卡 me-20261117-1500\n### Noted\n- b.ts:1 命名\n' >/dev/null
mr21 accepted "openspec/changes/accepted/logic-map.md · abc1234" $'### 待修（範圍內）\n### Consider\n以下留給人看。\n- a.ts:3 測試沒蓋到空字串 · 接受\n' >/dev/null
# 標記後面帶一段全形括號備註也算處理過（specs/board-collect「標記帶括號備註算處理過」）
mr21 acceptnote "openspec/changes/acceptnote/logic-map.md · abc1234" $'### 待修（範圍內）\n### Consider\n- a.ts:3 測試沒蓋到空字串 · 接受（照規格字面）\n' >/dev/null
# 讀不懂的全套行仍算只差 report：旁邊有沒處理的 Consider 時照樣是 report 待你決定（specs/babysit-full-suite「讀不懂的全套行仍歸只差 report 那一類」）
D=$(mr21 suitebad "openspec/changes/suitebad/logic-map.md · abc1234" $'### 待修（範圍內）\n### Consider\n- a.ts:3 測試沒蓋到空字串\n')
perl -0pi -e 's/(merge_requests\/21\n)/$1全套：跑到一半 · abc1234\n/' "$D/report.md"
D=$(mr21 suiterun "openspec/changes/suiterun/logic-map.md · abc1234" $'### 待修（範圍內）\n### Consider\n- a.ts:3 測試沒蓋到空字串\n')
perl -0pi -e 's/(merge_requests\/21\n)/$1全套：running · abc1234\n/' "$D/report.md"
# review 退回 R1：blocked、子殼 gate、描述含「接受」、縮排子項目、9 碼 sha、report.md 編碼壞掉
mr21 blocked "openspec/changes/blocked/logic-map.md · abc1234" >/dev/null
D=$(mr21 subgate "openspec/changes/subgate/logic-map.md · abc1234"); mkdir -p "$D/subs/a"
printf '## needs-user-a\ntype: decision\nstatus: open\n問題: 子殼要你決定\n' > "$D/subs/a/gates.md"
D=$(mr21 subdeps "openspec/changes/subdeps/logic-map.md · abc1234"); mkdir -p "$D/subs/a"
printf '## install-deps\ntype: approval\naction: install\nstatus: open\nblocks-from: apply\n問題: 裝依賴\n' > "$D/subs/a/gates.md"
mr21 notaccept "openspec/changes/notaccept/logic-map.md · abc1234" $'### 待修（範圍內）\n### Consider\n- x.py:3 使用者可能不接受 2 秒延遲 · D-id none · 來源 C\n' >/dev/null
mr21 indented "openspec/changes/indented/logic-map.md · abc1234" $'### 待修（範圍內）\n### Consider\n- a.ts:3 測試沒蓋到空字串 · 開卡 me-20261117-1500\n  - 細節：空字串與 None 都要測\n' >/dev/null
mr21 longsha "openspec/changes/longsha/logic-map.md · abc1234de" >/dev/null
D=$(mr21 badreport "openspec/changes/badreport/logic-map.md · abc1234"); printf '\xe4\xb8\n' >> "$D/report.md"
D=$(mr21 gate "openspec/changes/gate/logic-map.md · abc1234")
printf '## logic-map-undecided-r4\ntype: decision\nstatus: open\n問題: 邏輯表有兩項沒經過決定\n選項: 照現在 (Recommended) | 改\n' > "$D/gates.md"
printf '{"m/ok":{"pane":"m1","mode":"autopilot"},"m/working":{"pane":"m2","mode":"autopilot"},"m/stale":{"pane":"m1","mode":"autopilot"},"m/failed":{"pane":"m1","mode":"autopilot"},"m/nosec":{"pane":"m1","mode":"autopilot"},"m/short":{"pane":"m1","mode":"autopilot"},"m/unknown":{"pane":"m9","mode":"autopilot"},"m/done":{"pane":"m3","mode":"autopilot"},"m/gate":{"pane":"m1","mode":"autopilot"},"m/nomap":{"pane":"m1","mode":"autopilot"},"m/consider":{"pane":"m1","mode":"autopilot"},"m/pending":{"pane":"m1","mode":"autopilot"},"m/carded":{"pane":"m1","mode":"autopilot"},"m/accepted":{"pane":"m1","mode":"autopilot"},"m/acceptnote":{"pane":"m1","mode":"autopilot"},"m/suitebad":{"pane":"m1","mode":"autopilot"},"m/suiterun":{"pane":"m1","mode":"autopilot"},"m/blocked":{"pane":"m4","mode":"autopilot"},"m/subgate":{"pane":"m1","mode":"autopilot"},"m/subdeps":{"pane":"m1","mode":"autopilot"},"m/notaccept":{"pane":"m1","mode":"autopilot"},"m/indented":{"pane":"m1","mode":"autopilot"},"m/longsha":{"pane":"m1","mode":"autopilot"},"m/badreport":{"pane":"m1","mode":"autopilot"},"m/wait":{"pane":"m1","mode":"autopilot"},"m/waitbusy":{"pane":"m2","mode":"autopilot"}}' > "$SM/dispatch.json"
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"m1","agent_status":"idle"},{"agent":"claude","pane_id":"m2","agent_status":"working"},{"agent":"claude","pane_id":"m3","agent_status":"done"},{"agent":"claude","pane_id":"m4","agent_status":"blocked"}],"type":"agent_list"}}' > "$FX/agents-m.json"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-m.json" opsx collect --root "$RM" --state "$SM")"; assert_eq "$?" 0 "可以合併 collect: $J"
mwait() { q "$(card "$J" m "$1")" "$2"; }
# 三個條件都成立
assert_eq "$(mwait ok waiting.type) $(mwait ok section)" "可以合併 待處理"
assert_eq "$(mwait oldmap waiting.type)" "可以合併" "邏輯表只產一次，不用對到 MR 最新 head"
# 使用者還沒審過：列在待處理等你審；pr 那一輪還沒停的不列
assert_eq "$(mwait wait stage) $(mwait wait waiting.type) $(mwait wait waiting.action) $(mwait wait section)" "wait 等你審 approve 待處理" "還沒審過的卡"
assert_eq "$(mwait waitbusy stage) $(mwait waitbusy waiting) $(mwait waitbusy section)" "wait null 進行中" "pane 還在工作先不列等你審"
# MR 已被合併或關閉：沒有東西可以審，不列按鈕
for st in closed merged; do
  perl -pe "s/\"state\":\"opened\"/\"state\":\"$st\"/" "$FX/mr-21.json" > "$FX/mr-21.$st"; cp "$FX/mr-21.json" "$FX/mr-21.keep"; cp "$FX/mr-21.$st" "$FX/mr-21.json"
  J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-m.json" OPSX_MR_CACHE_TTL=0 opsx collect --root "$RM" --state "$SM")"
  assert_eq "$(mwait wait mr.state) $(mwait wait waiting)" "state:$st null" "MR $st 不列等你審"
  cp "$FX/mr-21.keep" "$FX/mr-21.json"
done
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-m.json" OPSX_MR_CACHE_TTL=0 opsx collect --root "$RM" --state "$SM")"
# 少一個條件：waiting null、不進待處理（working 是進行中，閒著的是等待中）
assert_eq "$(mwait working waiting) $(mwait stale waiting) $(mwait failed waiting) $(mwait nosec waiting) $(mwait short waiting)" "null null null null null"
assert_eq "$(mwait working section) $(mwait stale section) $(mwait failed section) $(mwait nosec section) $(mwait short section)" "進行中 等待中 等待中 等待中 等待中"
# herdr 讀不到、agent 不在、done：不擋
assert_eq "$(mwait unknown agent_status) $(mwait nodisp agent_status) $(mwait done agent_status)" "unknown null done" "fixture 真的是三種狀態"
assert_eq "$(mwait unknown waiting.type) $(mwait nodisp waiting.type) $(mwait done waiting.type)" "可以合併 可以合併 可以合併"
J="$(OPSX_TEST_HERDR_LIST_FAIL='socket gone' opsx collect --root "$RM" --state "$SM")"
assert_eq "$(mwait ok agent_status) $(mwait ok waiting.type)" "null 可以合併" "herdr 叫不通也不擋"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-m.json" opsx collect --root "$RM" --state "$SM")"
# 有 open gate：waiting 是那個 gate
assert_eq "$(mwait gate waiting.type) $(mwait gate waiting.gate_id)" "等待決定 logic-map-undecided-r4"
# 邏輯表檔不在、review 留給人決定的項沒處理：不是可以合併，後者是 report 待你決定；開卡或接受過的算處理了
assert_eq "$(mwait nomap waiting)" "null"
assert_eq "$(mwait consider waiting.type) $(mwait pending waiting.type)" "report 待你決定 report 待你決定"
assert_eq "$(mwait carded waiting.type) $(mwait accepted waiting.type)" "可以合併 可以合併"
assert_eq "$(mwait acceptnote waiting.type)" "可以合併" "接受後面帶括號備註算處理過"
assert_eq "$(mwait suitebad waiting.type) $(mwait suiterun waiting.type)" "report 待你決定 report 待你決定" "讀不懂的全套行跟還在跑一樣只差 report"
# 證明全套行真的寫進 ## MR 並走到 reason_kind：看板的原因帶出讀不懂的那一行
case "$(mwait suitebad waiting.question)" in *"全套行讀不懂：「全套：跑到一半 · abc1234」"*) ;; *) fail "suitebad 的原因要帶出讀不懂的全套行：$(mwait suitebad waiting.question)" ;; esac
case "$(mwait suiterun waiting.question)" in *"全套沒跑完、沒過或不是 MR 最新 head"*) ;; *) fail "suiterun 的原因要是全套沒跑完：$(mwait suiterun waiting.question)" ;; esac
# R1：pane blocked 是終端機等待輸入；子殼 open gate 擋；描述含「接受」不算處理過；縮排子項目跟著上一項；9 碼 sha 照認
assert_eq "$(mwait blocked waiting.type)" "終端機等待輸入" "blocked 不標可以合併"
# 對到 pane、herdr 回 unknown：照舊算對到卡，不進 unmatched_agents（D13）
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"m1","agent_status":"unknown"}],"type":"agent_list"}}' > "$FX/agents-m-unknown.json"
JU="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-m-unknown.json" opsx collect --root "$RM" --state "$SM")"
assert_eq "$(q "$JU" unmatched_agents)" '[]' "對到 pane、狀態 unknown 不算沒對到卡"
assert_eq "$(mwait subgate waiting) $(mwait notaccept waiting.type)" "null report 待你決定"
# 子殼的 blocks-from: apply gate 在子殼沒有 tasks.md 時不算等人，跟 opsx merge 的 st_open_gates 一致（D16）
assert_eq "$(mwait subdeps waiting.type)" "可以合併" "子殼 blocks-from: apply 的 gate 不擋"
assert_eq "$(mwait indented waiting.type) $(mwait longsha waiting.type)" "可以合併 可以合併"
# report.md 讀不了只壞這一張卡：不標可以合併、記一筆 errors，別張卡照常
assert_eq "$(mwait badreport waiting)" null "report.md 讀不了不標可以合併"
printf '%s' "$J" | python3 -I -c 'import json,sys;sys.exit(0 if any("badreport" in e["message"] for e in json.load(sys.stdin)["errors"]) else 1)' || fail "report.md 讀不了要記 errors：$(q "$J" errors)"

# 邏輯表行的路徑要是本卡（specs/board-mergeable-map「路徑是別張卡的邏輯表行不算對到 head」「卡名裡的符號照字面比對」）
mapm() { python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import mergeready; print(mergeready.map_matches(sys.argv[2], sys.argv[3]))' "$OPSX_ROOT/bin/lib" "$1" "$2"; }
assert_eq "$(mapm m 'openspec/changes/m/logic-map.md · abc1234')" True "本卡路徑"
assert_eq "$(mapm m 'openspec/changes/other/logic-map.md · abc1234')" False "別張卡"
assert_eq "$(mapm m 'openspec/changes/m2/logic-map.md · abc1234')" False "別張卡以本卡名開頭"
assert_eq "$(mapm m 'openspec/changes/xm/logic-map.md · abc1234')" False "別張卡以本卡名結尾"
assert_eq "$(mapm m 'openspec/changes/other/m/logic-map.md · abc1234')" False "多一層目錄，最後一層是本卡名"
assert_eq "$(mapm m 'openspec/changes/m/x/logic-map.md · abc1234')" False "多一層目錄，第一層是本卡名"
assert_eq "$(mapm a.b 'openspec/changes/axb/logic-map.md · abc1234')" False "卡名的點照字面比對"
# 看板一端：report.md 寫別張卡路徑的卡不是可以合併，進度是 testing
mr21 otherpath "openspec/changes/other/logic-map.md · abc1234" >/dev/null
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-m.json" opsx collect --root "$RM" --state "$SM")"
assert_eq "$(mwait otherpath waiting) $(mwait ok waiting.type)" "null 可以合併" "別張卡路徑不標可以合併"
assert_eq "$(mwait otherpath progress_class)" testing "別張卡路徑的進度是 testing"

# ---------- 進度與卡的分類（progress-collect，specs/board-collect「卡的進度分類」「每個 repo 的進度」） ----------
R10="$FX/code10"; S10="$FX/state10"; mkdir -p "$R10/r/.git" "$R10/n/.git" "$S10" "$R10/r/openspec/changes/archive/2026-11-01-arch-x"
pc10() { # <repo> <slug> [frontmatter 行…]：建殼，印目錄
  local d="$R10/$1/openspec/changes/$2"; shift 2; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-11\nkind: dev\n' > "$d/.openspec.yaml"
  { printf -- '---\ntype: 功能\nsource: me\nfound: 2026-11-11\nrelated:\n'; printf '%s\n' "$@"; printf -- '---\n\n## 一句話\n\n%s\n' "$(basename "$d")"; } > "$d/inbox.md"
  printf '%s' "$d"
}
printf 'schema: opsx\n' > "$R10/r/openspec/changes/archive/2026-11-01-arch-x/.openspec.yaml"
# m-merge：MR 五條件綠、邏輯表對應 head、agent 不在 working
D=$(pc10 r m-merge); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/r/-/merge_requests/7\n\n## 邏輯表\nopenspec/changes/m-merge/logic-map.md · aaa1111\n' > "$D/report.md"; fx_approve "$R10/r" m-merge aaa1111def;printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' >"$D/logic-map.md"
# m-gate：派出，needs: run 的 gate（純函式說留給人）
D=$(pc10 r m-gate); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nneeds: run\n問題: 跑 x？\n建議: bash x.sh\n' > "$D/gates.md"
# m-free：沒派出、有一般決定題的 gate，算等你
D=$(pc10 r m-free); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n選項: 用 A (Recommended) | 用 B\n' > "$D/gates.md"
# m-review：tasks 全勾、tests 綠
D=$(pc10 r m-review); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"
printf '{"phase":"apply","tests":"green","at":"2026-11-11T10:00:00+08:00"}' > "$D/status.json"
# m-apply：派出、apply 中；m-auto：派出（autopilot）、apply 中、有帶建議的決定題：交協調者判斷，不算等你（board-column-owners D7）
D=$(pc10 r m-apply); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
ago_iso() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()-datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
D=$(pc10 r m-auto); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 1)" > "$D/gates.md"
# m-park：coordinate 停下（stopped_by coordinate），waits-on 的 gate（建議含合併字，仍是 park）
D=$(pc10 r m-park); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nwaits-on: m-apply\n問題: 等 m-apply\n建議: 等 m-apply 合併後繼續\n' > "$D/gates.md"
# m-wake：派出、waits-on 的卡 done-x 已 merged：協調者通知人回 gate，算等你
D=$(pc10 r m-wake); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nwaits-on: done-x\n問題: 等 done-x\n建議: 等 done-x 合併後繼續\n' > "$D/gates.md"
# m-park-merged：協調者停下（dispatch stopped）、等的 done-x 之後合了：常見的那條路，同樣算等你
D=$(pc10 r m-park-merged); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nwaits-on: done-x\n問題: 等 done-x\n建議: 等 done-x 合併後繼續\n' > "$D/gates.md"
# m-ready-gate：派出、MR 全綠、邏輯表對應 head，另有 open 的 gate：不是可合併，算等你
D=$(pc10 r m-ready-gate); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/r/-/merge_requests/7\n\n## 邏輯表\nopenspec/changes/m-ready-gate/logic-map.md · aaa1111\n' > "$D/report.md"; fx_approve "$R10/r" m-ready-gate aaa1111def;printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' >"$D/logic-map.md"
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n建議: 用 A\n' > "$D/gates.md"
# m-ready-working：MR 全綠、邏輯表對應 head，pane p4 還在 working；m-ready-stale：審過之後的改動還沒判斷
D=$(pc10 r m-ready-working); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/r/-/merge_requests/7\n\n## 邏輯表\nopenspec/changes/m-ready-working/logic-map.md · aaa1111\n' > "$D/report.md"; fx_approve "$R10/r" m-ready-working aaa1111def;printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' >"$D/logic-map.md"
D=$(pc10 r m-ready-stale); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/r/-/merge_requests/7\n\n## 邏輯表\nopenspec/changes/m-ready-stale/logic-map.md · aaa1111\n' > "$D/report.md"; fx_approve "$R10/r" m-ready-stale 9f8e7d6;printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' >"$D/logic-map.md"
# m-pr-run：派出、stage pr、needs: run 的 gate：等你排在測試中之前
D=$(pc10 r m-pr-run); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$D/tasks.md"; printf '# report\n' > "$D/report.md"
printf '## g1\ntype: decision\nstatus: open\nneeds: run\n問題: 跑 x？\n建議: bash x.sh\n' > "$D/gates.md"
# m-block：派出、沒 gate、herdr 說 pane p9 blocked：終端機等待輸入算等你
D=$(pc10 r m-block); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
# m-idle：只有 inbox、沒派；m-later：在 1.1；loose：不在 workplan；m-split：已拆，底下的子殼不是卡
pc10 r m-idle >/dev/null; pc10 r m-later >/dev/null; pc10 r loose >/dev/null
D=$(pc10 r m-split 'split_into: m-idle'); mkdir -p "$D/subs/a"; printf 'schema: opsx\nkind: dev\nparent: m-split\n' > "$D/subs/a/.openspec.yaml"
cat > "$R10/r/openspec/workplan.yaml" <<'EOF'
milestones:
  - name: "1.0"
    goal: "能開單出貨"
  - name: "1.1"
    goal: "能退貨"
current_milestone: "1.0"
features:
  - name: cur
    milestone: "1.0"
    prs:
      - name: m-merge
        status: in-progress
      - name: m-gate
        status: in-progress
      - name: m-free
        status: pending
      - name: m-review
        status: in-progress
      - name: m-apply
        status: in-progress
      - name: m-auto
        status: in-progress
      - name: m-park
        status: in-progress
      - name: m-wake
        status: in-progress
      - name: m-park-merged
        status: in-progress
      - name: m-idle
        status: pending
      - name: m-split
        status: pending
      - name: web-x
        status: pending
      - name: done-x
        status: merged
      - name: arch-x
        status: pending
      - name: m-ready-gate
        status: in-progress
      - name: m-pr-run
        status: in-progress
      - name: m-block
        status: in-progress
      - name: m-ready-working
        status: in-progress
      - name: m-ready-stale
        status: in-progress
  - name: later
    milestone: "1.1"
    prs:
      - name: m-later
        status: pending
EOF
# n：沒有 workplan 的 repo
pc10 n solo >/dev/null
# nc：有 milestones 沒有 current_milestone，兩張活卡，一張不在 workplan
mkdir -p "$R10/nc/.git"; pc10 nc nc-a >/dev/null; pc10 nc nc-loose >/dev/null
# opsx-workflow：交協調者判斷的決定題在答掉之前仍開著，派沒派出都算等你、分區仍是待處理（gate-rule 的 coordinator judge 處置）
mkdir -p "$R10/opsx-workflow/.git"
D=$(pc10 opsx-workflow ow-auto); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 1)" > "$D/gates.md"
# ow-noat：autopilot 派出、交判斷的題沒有 opened_at：讀不出開了多久，當成已超過協調者的週期，回待處理（D16）
D=$(pc10 opsx-workflow ow-noat); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n建議: 用 A\n' > "$D/gates.md"
D=$(pc10 opsx-workflow ow-free); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n建議: 用 A\n' > "$D/gates.md"
# ow-free-fresh：沒派出、交判斷的題開了 5 分鐘：協調者會判斷，不進待處理（D9，R13.1）
D=$(pc10 opsx-workflow ow-free-fresh); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 5)" > "$D/gates.md"
# ow-inter：互動模式派出、帶建議的決定題：協調者不代答，進待處理
D=$(pc10 opsx-workflow ow-inter); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n建議: 用 A\n' > "$D/gates.md"
# ow-stale／ow-fresh：autopilot 派出、交判斷的題開了 600／5 分鐘：寬限（一個週期乘上全看板開著的判斷題數）過了沒答掉就回待處理（D9、design D24）
D=$(pc10 opsx-workflow ow-stale); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 600)" > "$D/gates.md"
# ow-solo：自己只開 1 題、開了 15 分鐘；只算這張卡是一個週期就過寬限，但全看板開著十幾題判斷題，協調者還在排隊（design D24）
D=$(pc10 opsx-workflow ow-solo); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 15)" > "$D/gates.md"
# ow-queue：同時開 3 題、協調者已答 1 題，剩 2 題開了 15 分鐘：每輪只答一題，排隊中不算超時（R6.3）
D=$(pc10 opsx-workflow ow-queue); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: answered\nopened_at: %s\n問題: 一？\n建議: A\nanswer: A\n\n## g2\ntype: decision\nstatus: open\nopened_at: %s\n問題: 二？\n建議: A\n\n## g3\ntype: decision\nstatus: open\nopened_at: %s\n問題: 三？\n建議: A\n' "$(ago_iso 15)" "$(ago_iso 15)" "$(ago_iso 15)" > "$D/gates.md"
D=$(pc10 opsx-workflow ow-fresh); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 5)" > "$D/gates.md"
# ow-lost：同樣開了 5 分鐘，但協調者不在、coordinate 已經只發桌面通知叫人回（memo 的 _notified 帶 desktop 前綴）：看板同時列進待處理（design D13）
D=$(pc10 opsx-workflow ow-lost); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 5)" > "$D/gates.md"
# ow-taken：開了 600 分鐘，協調者 5 分鐘前才收下（memo 記的不帶 desktop 前綴）：寬限從收下起算，不進待處理（design D28）
D=$(pc10 opsx-workflow ow-taken); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 600)" > "$D/gates.md"
printf '{"_notified":{"opsx-workflow/ow-lost/gate/g1":"desktop 2026-12-08T10:00:00+08:00","opsx-workflow/ow-fresh/gate/g1":"%s","opsx-workflow/ow-taken/gate/g1":"%s"}}' "$(ago_iso 5)" "$(ago_iso 5)" > "$S10/coordinator-memo.json"
# ow-stop-a／ow-stop-old：opsx stop 停掉的卡，模式取 stopped_mode；舊條目沒記 stopped_mode 當互動，不當沒派出（D43）
D=$(pc10 opsx-workflow ow-stop-a); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n建議: 用 A\n' > "$D/gates.md"
D=$(pc10 opsx-workflow ow-stop-old); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n建議: 用 A\n' > "$D/gates.md"
# mr：派出、MR 五條件全綠的卡，待處理照 open gate 判（agent-20261121-1042）
mkdir -p "$R10/mr/.git"
mrcard() { # <slug> [gates.md 內容]
  local d; d=$(pc10 mr "$1"); printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$d/tasks.md"
  printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/r/-/merge_requests/7\n\n## 邏輯表\nopenspec/changes/%s/logic-map.md · aaa1111\n' "$1" > "$d/report.md"; printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' >"$d/logic-map.md"
  fx_approve "$R10/mr" "$1" aaa1111def
  [ -z "${2:-}" ] || printf '%b' "$2" > "$d/gates.md"
}
mrcard mr-none
mrcard mr-run '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑一下\n建議: chmod +x x.sh\n'
mrcard mr-norec '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n選項: A | B\n'
mrcard mr-fresh "## g1\ntype: decision\nstatus: open\nopened_at: $(ago_iso 2)\n問題: 哪個？\n建議: 用 A\n"
mrcard mr-stale "## g1\ntype: decision\nstatus: open\nopened_at: $(ago_iso 600)\n問題: 哪個？\n建議: 用 A\n"
cat > "$R10/nc/openspec/workplan.yaml" <<'EOF'
milestones:
  - name: "1.0"
    goal: "能開單出貨"
features:
  - name: f
    milestone: "1.0"
    prs:
      - name: nc-a
        status: pending
EOF
printf '{"r/m-merge":{"pane":"q1","mode":"autopilot"},"r/m-gate":{"pane":"q2","mode":"autopilot"},"r/m-review":{"pane":"q3","mode":"autopilot"},"r/m-apply":{"pane":"q4","mode":"autopilot"},"r/m-auto":{"pane":"q5","mode":"autopilot"},"r/m-park":{"pane":"q6","mode":"stopped","stopped_by":"coordinate"},"r/m-wake":{"pane":"q10","mode":"autopilot"},"r/m-park-merged":{"pane":"q11","mode":"stopped","stopped_by":"coordinate"},"r/m-ready-gate":{"pane":"q7","mode":"autopilot"},"r/m-pr-run":{"pane":"q8","mode":"autopilot"},"r/m-block":{"pane":"p9","mode":"autopilot"},"r/m-ready-working":{"pane":"p4","mode":"autopilot"},"r/m-ready-stale":{"pane":"q12","mode":"autopilot"},"opsx-workflow/ow-auto":{"pane":"q13","mode":"autopilot"},"opsx-workflow/ow-inter":{"pane":"q14","mode":"interactive"},"opsx-workflow/ow-stale":{"pane":"q15","mode":"autopilot"},"opsx-workflow/ow-solo":{"pane":"q27","mode":"autopilot"},"opsx-workflow/ow-taken":{"pane":"q28","mode":"autopilot"},"opsx-workflow/ow-fresh":{"pane":"q16","mode":"autopilot"},"opsx-workflow/ow-lost":{"pane":"q26","mode":"autopilot"},"opsx-workflow/ow-noat":{"pane":"q17","mode":"autopilot"},"opsx-workflow/ow-queue":{"pane":"q18","mode":"autopilot"},"opsx-workflow/ow-stop-a":{"pane":"q19","mode":"stopped","stopped_mode":"autopilot"},"opsx-workflow/ow-stop-old":{"pane":"q20","mode":"stopped"},"mr/mr-none":{"pane":"q21","mode":"autopilot"},"mr/mr-run":{"pane":"q22","mode":"autopilot"},"mr/mr-norec":{"pane":"q23","mode":"autopilot"},"mr/mr-fresh":{"pane":"q24","mode":"autopilot"},"mr/mr-stale":{"pane":"q25","mode":"autopilot"}}' > "$S10/dispatch.json"
J="$(opsx collect --root "$R10" --state "$S10")"; assert_eq "$?" 0 "progress collect rc: $J"
pclass() { q "$(card "$J" r "$1")" progress_class; }
# 五類各一張
assert_eq "$(pclass m-merge) $(pclass m-gate) $(pclass m-review) $(pclass m-apply) $(pclass m-idle)" "mergeable waiting_on_you testing developing not_dispatched"
# 有 gate 的卡不論派沒派出都算等你；waits-on 的卡沒合就照原分類（停著算還沒派），已合就算等你
assert_eq "$(pclass m-free) $(pclass m-auto) $(pclass m-park) $(pclass m-wake) $(pclass m-park-merged)" "waiting_on_you developing not_dispatched waiting_on_you waiting_on_you"
# MR ready 但有 open gate、agent working、邏輯表舊：都不是可合併；stage pr 的留給人 gate 排在測試中之前；終端機等待輸入算等你
assert_eq "$(pclass m-ready-gate) $(pclass m-ready-working) $(pclass m-ready-stale)" "waiting_on_you testing testing"
assert_eq "$(q "$(card "$J" r m-ready-working)" agent_status) $(q "$(card "$J" r m-ready-working)" mr.state)" "working ready" "fixture 真的是 MR ready、pane working"
assert_eq "$(pclass m-pr-run) $(pclass m-block)" "waiting_on_you waiting_on_you"
assert_eq "$(q "$(card "$J" r m-pr-run)" stage) $(q "$(card "$J" r m-block)" waiting.type)" "pr 終端機等待輸入" "fixture 真的走到 pr 與 blocked"
# 不在 current milestone 的卡沒有分類；子 change 與拆過的母卡不算
assert_eq "$(pclass m-later) $(pclass loose) $(pclass m-split)" "null null null"
assert_eq "$(card "$J" r a)" null "子殼不是卡"
# 相加等於剩幾張；workplan 排了沒殼的項目（merged 與已歸檔的不算）
P="$(q "$J" progress.r)"
assert_eq "$(q "$P" mergeable) $(q "$P" waiting_on_you) $(q "$P" testing) $(q "$P" developing) $(q "$P" not_dispatched)" "1 7 3 2 3"
assert_eq "$(q "$P" not_dispatched_planned)" '["web-x"]'
assert_eq "$(q "$P" remaining) $(q "$P" milestone) $(q "$P" goal)" "16 1.0 能開單出貨"
# 沒設 current milestone：milestone、goal 為 null，兩張活卡都算（含不在 workplan 的）
assert_eq "$(q "$J" progress.nc.milestone) $(q "$J" progress.nc.goal) $(q "$J" progress.nc.remaining)" "null null 2"
assert_eq "$(q "$P" at)" "$(q "$J" generated_at)"
# 沒有 workplan 的 repo：milestone null、數全部活卡
assert_eq "$(q "$J" progress.n.milestone) $(q "$J" progress.n.remaining) $(q "$J" progress.n.not_dispatched_planned) $(q "$(card "$J" n solo)" progress_class)" "null 1 [] not_dispatched"
# 互動模式的 decision 進待處理（正例）／autopilot 的帶建議 decision 不進待處理（反例）：派出去的 autopilot 卡交協調者判斷；
# 沒派出的卡照舊算等你（board-column-owners D7）
assert_eq "$(q "$(card "$J" opsx-workflow ow-inter)" section) $(q "$(card "$J" opsx-workflow ow-inter)" progress_class)" "待處理 waiting_on_you" "互動模式的 decision 進待處理"
assert_eq "$(q "$(card "$J" opsx-workflow ow-inter)" waiting.mode) $(q "$(card "$J" opsx-workflow ow-auto)" waiting.mode) $(q "$(card "$J" opsx-workflow ow-free)" waiting.mode)" "interactive autopilot null" "waiting 帶卡的派工模式"
assert_eq "$(q "$(card "$J" opsx-workflow ow-stop-a)" waiting.mode) $(q "$(card "$J" opsx-workflow ow-stop-old)" waiting.mode)" "autopilot interactive" "停掉的卡模式取 stopped_mode，沒記當互動"
assert_eq "$(q "$(card "$J" opsx-workflow ow-stop-old)" section) $(q "$(card "$J" opsx-workflow ow-stop-old)" hold)" "等待中 使用者往後排" "沒記誰停的舊條目當人停，有建議的 decision 也不進待處理（deferred-to-waiting D1）"
assert_eq "$(q "$(card "$J" r m-park)" section) $(q "$(card "$J" r m-park)" hold)" "等待中 等 m-apply 合併" "coordinate 停的卡不算往後排"
assert_eq "$(q "$(card "$J" opsx-workflow ow-auto)" progress_class) $(q "$(card "$J" opsx-workflow ow-free)" progress_class)" "developing waiting_on_you"
[ "$(q "$(card "$J" opsx-workflow ow-auto)" section)" != "待處理" ] || fail "autopilot 的帶建議 decision 不進待處理"
assert_eq "$(q "$(card "$J" opsx-workflow ow-free)" section)" "待處理" "沒派出的卡讀不出開了多久，當成已過寬限，進待處理"
[ "$(q "$(card "$J" opsx-workflow ow-free-fresh)" section)" != "待處理" ] || fail "沒派出的卡、協調者這輪會答的題不進待處理（D9）"
assert_eq "$(q "$(card "$J" opsx-workflow ow-stale)" section)" "待處理" "交判斷的題開了 600 分鐘還沒答掉，回待處理"
[ "$(q "$(card "$J" opsx-workflow ow-solo)" section)" != "待處理" ] || fail "自己只開 1 題、開了 15 分鐘，但全看板十幾題在排隊，寬限按總數算，不進待處理（design D24）"
[ "$(q "$(card "$J" opsx-workflow ow-fresh)" section)" != "待處理" ] || fail "交判斷的題開了 5 分鐘，協調者還在週期內，不進待處理"
[ "$(q "$(card "$J" opsx-workflow ow-taken)" section)" != "待處理" ] || fail "開了 600 分鐘但協調者 5 分鐘前才收下，寬限從收下起算，不進待處理（design D28）"
assert_eq "$(q "$(card "$J" opsx-workflow ow-lost)" section)" "待處理" "協調者不在、已發桌面通知叫人回的判斷題，寬限內也進待處理（design D13）"
assert_eq "$(q "$(card "$J" opsx-workflow ow-noat)" section)" "待處理" "交判斷的題讀不出開了多久，回待處理"
msect() { q "$(card "$J" mr "$1")" section; }
assert_eq "$(q "$(card "$J" mr mr-run)" mr.state)" ready "fixture 真的是 MR 全綠"
assert_eq "$(msect mr-none)" 待處理 "MR 全綠、沒有 open gate：可以合併，在待處理"
[ "$(msect mr-run)" != 待處理 ] || fail "MR 全綠、只有派出卡的代跑題：不在待處理"
assert_eq "$(msect mr-norec)" 待處理 "MR 全綠、沒有建議的決定題：在待處理"
[ "$(msect mr-fresh)" != 待處理 ] || fail "MR 全綠、交判斷的題開了 2 分鐘：還在寬限內，不在待處理"
assert_eq "$(msect mr-stale)" 待處理 "MR 全綠、交判斷的題開了 600 分鐘：過了寬限，在待處理"
[ "$(q "$(card "$J" opsx-workflow ow-queue)" section)" != "待處理" ] || fail "同時 2 題排隊、開了 15 分鐘，協調者每輪答一題還在進度內，不進待處理"
grep -q 'ANSWER_GRACE = datetime.timedelta(minutes=10)' "$OPSX_ROOT/bin/lib/collect.sh" && fail "ANSWER_GRACE 不手抄 10 分鐘，讀 gaterule.REDISPATCH_MINUTES"

# ---------- 子 change 的 MCP gate：主卡是 codex 派出的，不給「這張卡」（mcp-grant D9） ----------
R8="$FX/code8"; S8="$FX/state8"; mkdir -p "$R8/v/.git" "$S8"; ROOT="$R8"
D=$(mkcard v mm); mkdir -p "$D/subs/sx"
printf '## g1\ntype: approval\naction: mcp__claude_ai_Claude_Docs__read\nstatus: open\n問題: 子 change 讀規格\n' > "$D/subs/sx/gates.md"
printf 'features:\n  - name: fm\n    prs:\n      - name: mm\n        status: in-progress\n        changes:\n          - name: sx\n            status: in-progress\n' > "$R8/v/openspec/workplan.yaml"
printf '{"v/mm":{"pane":"p-mm","mode":"autopilot","agent":"codex"}}' > "$S8/dispatch.json"
J="$(opsx collect --root "$R8" --state "$S8")"; assert_eq "$?" 0 "子 change MCP collect rc: $J"
assert_eq "$(q "$(sess "$J" v fm)" mains.0.subs.0.waiting.options)" '["這個 repo 永遠", "拒絕"]' "codex 主卡的子 change MCP gate 不給這張卡"

# ---------- 判斷題寬限的總數也數子 change 的判斷題（design D33） ----------
# z-solo 只開 1 題、開了 15 分鐘；z-sess 的子 change 還有 2 題排在協調者隊伍裡，總數 3，寬限 30 分鐘
RZ="$FX/code-judge-subs"; SZ="$FX/state-judge-subs"; mkdir -p "$RZ/z/.git" "$SZ"; ROOT="$RZ"
D=$(mkcard z z-solo); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 15)" > "$D/gates.md"
D=$(mkcard z z-sess); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"; mkdir -p "$D/subs/zs"
printf '## s1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 一？\n建議: A\n\n## s2\ntype: decision\nstatus: open\nopened_at: %s\n問題: 二？\n建議: A\n' "$(ago_iso 2)" "$(ago_iso 2)" > "$D/subs/zs/gates.md"
printf '{"z/z-solo":{"pane":"z1","mode":"autopilot"},"z/z-sess":{"pane":"z2","mode":"autopilot"}}' > "$SZ/dispatch.json"
J="$(opsx collect --root "$RZ" --state "$SZ")"; assert_eq "$?" 0 "子 change 判斷題 collect rc: $J"
[ "$(q "$(card "$J" z z-solo)" section)" != "待處理" ] || fail "子 change 的 2 題判斷題也排在協調者隊伍裡，總數 3、寬限 30 分鐘，開了 15 分鐘的題不進待處理（design D33）"
# z-fwd：協調者 1 分鐘前把文案題轉給使用者（by: user）：不等寬限，立刻待處理；它也不算進判斷題總數（design D35）
D=$(mkcard z z-fwd); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"
printf '## f1\ntype: decision\nstatus: open\nopened_at: %s\nby: user\n問題: 按鈕文案？\n建議: 用「送出」\n' "$(ago_iso 1)" > "$D/gates.md"
printf '{"z/z-solo":{"pane":"z1","mode":"autopilot"},"z/z-sess":{"pane":"z2","mode":"autopilot"},"z/z-fwd":{"pane":"z3","mode":"autopilot"}}' > "$SZ/dispatch.json"
J="$(opsx collect --root "$RZ" --state "$SZ")"; assert_eq "$?" 0 "轉出題 collect rc: $J"
assert_eq "$(q "$(card "$J" z z-fwd)" section)" "待處理" "協調者轉給使用者的題不等寬限，立刻列進待處理（design D35）"
# z-sess 的子 change 剩 1 題、z-solo 1 題：判斷題總數 2、寬限 20 分鐘，z-solo 開了 25 分鐘就該回待處理；z-fwd 被算進去會讓總數變 3、寬限 30 分鐘
printf '## s1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 一？\n建議: A\n' "$(ago_iso 2)" > "$RZ/z/openspec/changes/z-sess/subs/zs/gates.md"
printf '## g1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 哪個？\n建議: 用 A\n' "$(ago_iso 25)" > "$RZ/z/openspec/changes/z-solo/gates.md"
J="$(opsx collect --root "$RZ" --state "$SZ")"; assert_eq "$?" 0 "轉出題總數 collect rc: $J"
assert_eq "$(q "$(card "$J" z z-solo)" section)" "待處理" "轉給使用者的題不算進判斷題總數：總數 2、寬限 20 分鐘，開了 25 分鐘的題回待處理（design D35）"

# ---------- 子 change 的判斷題跟主 change 一樣有寬限，寬限內 session 不進待處理 ----------
# 驗收：opsx-runtime-fixes specs/collect-chain-workplan/spec.md「剛開的子 change 判斷題（正例）」「過了寬限（反例）」
RG="$FX/code-sub-grace"; SG="$FX/state-sub-grace"; mkdir -p "$RG/g/.git" "$SG"; ROOT="$RG"
D=$(mkcard g g-main); printf '## 1\n\n- [ ] 1.1 a\n' > "$D/tasks.md"; mkdir -p "$D/subs/gs"
printf 'features:\n  - name: fg\n    prs:\n      - name: g-main\n        status: in-progress\n        changes:\n          - name: gs\n            status: in-progress\n' > "$RG/g/openspec/workplan.yaml"
printf '{"g/g-main":{"pane":"g1","mode":"autopilot"}}' > "$SG/dispatch.json"
printf '## s1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 一？\n建議: A\n' "$(ago_iso 2)" > "$D/subs/gs/gates.md"
J="$(opsx collect --root "$RG" --state "$SG")"; assert_eq "$?" 0 "子 change 寬限 collect rc: $J"
assert_eq "$(q "$(sess "$J" g fg)" mains.0.subs.0.waiting.gate_id)" s1 "fixture 真的有子 change 的 open gate：$J"
[ "$(q "$(sess "$J" g fg)" section)" != "待處理" ] || fail "子 change 的判斷題開了 2 分鐘，在寬限內，session 不進待處理：$(sess "$J" g fg)"
assert_eq "$(q "$(sess "$J" g fg)" mains.0.subs.0.needs_you)" false
printf '## s1\ntype: decision\nstatus: open\nopened_at: %s\n問題: 一？\n建議: A\n' "$(ago_iso 600)" > "$D/subs/gs/gates.md"
J="$(opsx collect --root "$RG" --state "$SG")"; assert_eq "$?" 0 "子 change 過寬限 collect rc: $J"
assert_eq "$(q "$(sess "$J" g fg)" section)" "待處理" "子 change 的判斷題開了 600 分鐘，過了寬限，session 進待處理"
assert_eq "$(q "$(sess "$J" g fg)" mains.0.subs.0.needs_you)" true
# 協調者剛收下（memo 記的鍵是 <repo>/<主卡>/<子 change>/gate/<id>）：寬限從收下起算
printf '{"_notified":{"g/g-main/gs/gate/s1":"%s"}}' "$(ago_iso 1)" > "$SG/coordinator-memo.json"
J="$(opsx collect --root "$RG" --state "$SG")"; assert_eq "$?" 0 "子 change 收下 collect rc: $J"
[ "$(q "$(sess "$J" g fg)" section)" != "待處理" ] || fail "子 change 的判斷題協調者 1 分鐘前才收下，寬限從收下起算，session 不進待處理"

# ---------- 等 agent 接手與最後動靜（subs/waiting-hold-owner specs/board-wait-reason「等待中的卡都有原因」） ----------
# 其他列（等 b 合併、等 CI、等背景工作、pane 不在、pipeline failed）由上面的 y2、collect-waits-on-section、collect-section-split 釘住
RH="$FX/code-hold"; SH="$FX/state-hold"; mkdir -p "$RH/w/.git" "$SH/stop-said"; ROOT="$RH"
hc() { # <slug> [gates.md 內容]：apply 中的卡
  local d; d=$(mkcard w "$1"); printf '## 1\n\n- [ ] 1.1 a\n' > "$d/tasks.md"
  [ -z "${2:-}" ] || printf '%s' "$2" > "$d/gates.md"
  printf '%s' "$d"
}
stopsaid() { printf '等人答 gate（apply 站）\n%s\n' "$2" > "$SH/stop-said/w-$1"; }
answered() { printf '## %s\ntype: decision\nstatus: answered\nanswer: A\nanswered_at: %s\n' "$1" "$2"; }
# h-take：兩個答過的 gate，最晚的 3 分鐘前、比停住時間新 → 等 agent 接手；最後動靜取三者最新（3 分鐘前的回答）
D=$(hc h-take "$(answered g1 "$(ago_iso 40)")
$(answered g2 "$(ago_iso 3)")"); printf '{"phase":"apply","at":"%s"}' "$(ago_iso 30)" > "$D/status.json"; stopsaid h-take "$(ago_iso 20)"
G2_AT="$(sed -n 's/^answered_at: //p' "$D/gates.md" | tail -1)"
# h-late：答過 11 分鐘、比停住時間新 → 超過 10 分鐘沒接手，等協調者
hc h-late "$(answered g1 "$(ago_iso 11)")" >/dev/null; stopsaid h-late "$(ago_iso 20)"
# h-again：答過、但停住時間比它新 → agent 接手後又停了；最後動靜是停住時間
hc h-again "$(answered g1 "$(ago_iso 15)")" >/dev/null; STOP_AT="$(ago_iso 5)"; stopsaid h-again "$STOP_AT"
# h-none：沒有 gate、agent idle → 等協調者；最後動靜是 status.json 的 at
D=$(hc h-none); ST_AT="$(ago_iso 7)"; printf '{"phase":"apply","at":"%s"}' "$ST_AT" > "$D/status.json"
# h-work：agent working、沒有 gate → 進行中
hc h-work >/dev/null
# h-bare：三個時間都沒有 → last_moved_at null
hc h-bare >/dev/null
# h-bad：answered_at 壞掉 → 不算回答，記 errors
hc h-bad "$(answered g1 not-a-time)" >/dev/null
# 人停的卡（deferred-to-waiting D1）：h-defer 有建議的 decision、h-defer-norec 沒建議的 decision、h-defer-old 舊條目沒 stopped_by 沒 gate，
# 都在等待中、原因是使用者往後排；h-coord 是 coordinate 停的、waits-on b 沒合，照一般規則等 b 合併
open_gate() { printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n%s' "$1"; }
hc h-defer "$(open_gate '建議: 用 A
')" >/dev/null
hc h-defer-norec "$(open_gate '')" >/dev/null
hc h-defer-old >/dev/null
hc h-coord "$(open_gate 'waits-on: b
建議: 等 b 合併後繼續
')" >/dev/null
# h-park-old：舊條目沒 stopped_by、協調者 memo 的 _parked 有它，算協調者停（D22），照一般規則等 b 合併
hc h-park-old "$(open_gate 'waits-on: b
建議: 等 b 合併後繼續
')" >/dev/null
printf '{"_parked":{"w/h-park-old":{"at":"2026-11-30T10:00:00+08:00","gate":"g1"}}}' > "$SH/coordinator-memo.json"
# h-pend：准了 MCP 但 relaunch 被拒，dispatch 條目記著待 relaunch（mcp-grant D11），pane 在工作也算等待中
hc h-pend >/dev/null
# h-pend-pre：沒有 tasks.md 的前段階段卡也一樣（D21）
mkcard w h-pend-pre >/dev/null
printf '{"w/h-pend":{"pane":"h5","mode":"autopilot","relaunch_pending":"2026-12-07T17:00:00+08:00"},"w/h-pend-pre":{"pane":"h5","mode":"autopilot","relaunch_pending":"2026-12-07T17:00:00+08:00"},"w/h-defer":{"pane":"h8","mode":"stopped","stopped_mode":"autopilot","stopped_by":"human"},"w/h-defer-norec":{"pane":"h9","mode":"stopped","stopped_mode":"autopilot","stopped_by":"human"},"w/h-defer-old":{"pane":"h10","mode":"stopped"},"w/h-park-old":{"pane":"h12","mode":"stopped"},"w/h-coord":{"pane":"h11","mode":"stopped","stopped_mode":"autopilot","stopped_by":"coordinate"},"w/h-take":{"pane":"h1","mode":"autopilot"},"w/h-late":{"pane":"h2","mode":"autopilot"},"w/h-again":{"pane":"h3","mode":"autopilot"},"w/h-none":{"pane":"h4","mode":"autopilot"},"w/h-work":{"pane":"h5","mode":"autopilot"},"w/h-bare":{"pane":"h6","mode":"autopilot"},"w/h-bad":{"pane":"h7","mode":"autopilot"}}' > "$SH/dispatch.json"
printf '{"id":"cli:agent:list","result":{"agents":[%s,%s,%s,%s,%s,%s,%s],"type":"agent_list"}}' \
  "$(agent6 h1 idle /x)" "$(agent6 h2 idle /x)" "$(agent6 h3 done /x)" "$(agent6 h4 idle /x)" "$(agent6 h5 working /x)" "$(agent6 h6 idle /x)" "$(agent6 h7 idle /x)" > "$FX/agents-hold.json"
J="$(OPSX_TEST_HERDR_AGENTS="$FX/agents-hold.json" opsx collect --root "$RH" --state "$SH")"; assert_eq "$?" 0 "hold collect rc: $J"
hold() { printf '%s %s' "$(q "$(card "$J" w "$1")" section)" "$(q "$(card "$J" w "$1")" hold)"; }
assert_eq "$(hold h-take)" "等待中 等 agent 接手" "答過 3 分鐘、比停住新"
assert_eq "$(hold h-late)" "等待中 等協調者" "答過 11 分鐘還沒接手"
assert_eq "$(hold h-again)" "等待中 等協調者" "停住時間比回答新"
assert_eq "$(hold h-none)" "等待中 等協調者" "沒有 gate"
assert_eq "$(hold h-work)" "進行中 null" "working 的卡不在等待中"
assert_eq "$(hold h-pend)" "等待中 等 relaunch" "待 relaunch 的卡在等待中"
assert_eq "$(q "$(card "$J" w h-pend-pre)" stage)" explore "h-pend-pre 是前段階段的卡"
assert_eq "$(hold h-pend-pre)" "等待中 等 relaunch" "前段階段待 relaunch 的卡也在等待中"
assert_eq "$(hold h-bad)" "等待中 等協調者" "answered_at 壞掉不算回答"
assert_eq "$(hold h-defer)" "等待中 使用者往後排" "人停、有建議的 decision"
assert_eq "$(hold h-defer-norec)" "等待中 使用者往後排" "人停、沒建議的 decision 也不在待處理"
assert_eq "$(hold h-defer-old)" "等待中 使用者往後排" "舊條目沒 stopped_by、沒 gate，當人停"
assert_eq "$(hold h-coord)" "等待中 等 b 合併" "coordinate 停的卡不算往後排"
assert_eq "$(hold h-park-old)" "等待中 等 b 合併" "舊條目沒 stopped_by、在協調者 memo 的 _parked 裡，算協調者停"
assert_eq "$(q "$(card "$J" w h-defer)" open_gates.0.id)" g1 "往後排的卡照樣列 open gate"
assert_eq "$(q "$(card "$J" w h-take)" last_moved_at)" "$G2_AT" "最後動靜取最晚的回答"
assert_eq "$(q "$(card "$J" w h-again)" last_moved_at)" "$STOP_AT" "最後動靜取停住時間"
assert_eq "$(q "$(card "$J" w h-none)" last_moved_at)" "$ST_AT" "最後動靜取 status.json"
assert_eq "$(q "$(card "$J" w h-bare)" last_moved_at)" null "三個時間都沒有"
assert_eq "$(q "$(card "$J" w h-work)" last_moved_at)" null "進行中的卡也帶這個欄位"
printf '%s' "$J" | grep -q 'answered_at 不合格' || fail "壞掉的 answered_at 要記 errors：$(q "$J" errors)"

# 驗收：design D14、review R2.1：dispatch.json 的卡已停、herdr 裡找不到它的 pane（pane id 與 worktree 底下的 cwd 都沒有），
# collect 把受保護位置的 autopilot 補成 stopped。pane 還在、herdr 讀不到、dispatch.json 沒停，都不補（worker 自己改 stopped 不能放寬，D8）
SHP="${SH%/}-protected"; mkdir -p "$SHP"
pmode() { jq -r --arg k "w/$1" '.[$k].mode' "$SHP/authz.json"; }
printf '{"w/h-defer":{"mode":"autopilot"},"w/h-coord":{"mode":"autopilot"},"w/h-defer-norec":{"mode":"drive"},"w/h-take":{"mode":"autopilot"}}' > "$SHP/authz.json"
OPSX_TEST_HERDR_LIST_FAIL='socket gone' opsx collect --root "$RH" --state "$SH" >/dev/null
assert_eq "$(pmode h-defer)" autopilot "herdr 讀不到時不補 stopped"
WDEF="$(cd "$RH/w" && pwd -P)/.claude/worktrees/h-defer"
printf '{"id":"cli:agent:list","result":{"agents":[%s,%s],"type":"agent_list"}}' "$(agent6 h1 idle /x)" "$(agent6 h8 working /x)" > "$FX/agents-loosen.json"
OPSX_TEST_HERDR_AGENTS="$FX/agents-loosen.json" opsx collect --root "$RH" --state "$SH" >/dev/null
assert_eq "$(pmode h-defer)" autopilot "dispatch.json 停了但 pane id 還在時不補"
assert_eq "$(pmode h-coord)" stopped "dispatch.json 停了、pane 不在時補成 stopped"
assert_eq "$(pmode h-take)" autopilot "dispatch.json 沒停時不動"
assert_eq "$(pmode h-defer-norec)" stopped "drive 也補成 stopped"
printf '{"w/h-defer":{"mode":"autopilot"}}' > "$SHP/authz.json"
printf '{"id":"cli:agent:list","result":{"agents":[%s],"type":"agent_list"}}' "$(agent6 zz working "$WDEF/sub")" > "$FX/agents-loosen.json"
OPSX_TEST_HERDR_AGENTS="$FX/agents-loosen.json" opsx collect --root "$RH" --state "$SH" >/dev/null
assert_eq "$(pmode h-defer)" autopilot "pane id 對不上、但有 agent 的 cwd 在這張卡的 worktree 底下時不補"
# review R3.5：feature session 的成員卡住在 .claude/worktrees/<feature>，dispatch.json 的 pane、worktree 又是 worker 寫得到的：
# repo 底下任何地方有 agent 就不補
WFEAT="$(cd "$RH/w" && pwd -P)/.claude/worktrees/some-feature"
printf '{"id":"cli:agent:list","result":{"agents":[%s],"type":"agent_list"}}' "$(agent6 zz working "$WFEAT")" > "$FX/agents-loosen.json"
OPSX_TEST_HERDR_AGENTS="$FX/agents-loosen.json" opsx collect --root "$RH" --state "$SH" >/dev/null
assert_eq "$(pmode h-defer)" autopilot "repo 的其他 worktree 有 agent 時不補（feature session 成員卡）"
printf '{"id":"cli:agent:list","result":{"agents":[],"type":"agent_list"}}' > "$FX/agents-loosen.json"
OPSX_TEST_HERDR_AGENTS="$FX/agents-loosen.json" opsx collect --root "$RH" --state "$SH" >/dev/null
assert_eq "$(pmode h-defer)" stopped "沒有任何 agent 時補成 stopped"
# review R1.3：協調者與 drop 停卡時呼叫的 authz.stop_mode，寫得進就改 stopped，寫不進（沙盒）不丟例外
printf '{"w/h-take":{"mode":"autopilot","grants":["push"]}}' > "$SHP/authz.json"
python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import authz; authz.stop_mode(sys.argv[2], "w/h-take")' "$OPSX_ROOT/bin/lib" "$SH"
assert_eq "$(jq -c '."w/h-take"' "$SHP/authz.json")" '{"mode":"stopped","grants":["push"]}' "stop_mode 只改模式，授權留著"
chmod 500 "$SHP"
python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import authz; authz.stop_mode(sys.argv[2], "w/h-coord")' "$OPSX_ROOT/bin/lib" "$SH" || fail "stop_mode 寫不進時不能失敗"
chmod 700 "$SHP"
# review R1.10：看板教的收回位置要是受保護位置，不能指回 state 目錄那個不算數的 grants.toml
grep -qF '~/.local/state/opsx/grants.toml' "$OPSX_ROOT/herdr-board/web/index.html" && fail "看板不能再教編輯 state 目錄的 grants.toml"
grep -qF 'opsx-protected/grants.toml' "$OPSX_ROOT/herdr-board/web/index.html" || fail "看板要指到受保護位置的 grants.toml"
echo ok
