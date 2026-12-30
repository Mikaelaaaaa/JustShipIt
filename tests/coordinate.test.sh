#!/usr/bin/env bash
# opsx coordinate：中控跑一輪。opsx / git / openspec / gh / herdr 全是 fake，斷言它叫了哪些指令、寫了哪些 log。
# 驗收：specs/opsx-coordinate/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
R="$(mk_repo demo)"          # 真 git 建好 fixture 之後才換成 fake git
mkdir -p "$R/openspec/changes"
REAL_GIT="$(command -v git)"
use_fakes opsx git openspec gh glab herdr
use_fake_oneshot
use_fake_sandbox
export OPSX_FAKE_LOG="$FX/fake.log" OPSX_TEST_COLLECT_JSON="$FX/collect.json"
LOG="$OPSX_STATE_DIR/coordinator.log"; MEMO="$OPSX_STATE_DIR/coordinator-memo.json"; DISP="$OPSX_STATE_DIR/dispatch.json"
# symlink-safe-writes：沙盒內的人把固定檔名換成指向 VICTIM 的 symlink，沙盒外的 coordinate 不能寫到它
VICTIM="$FX/victim"; victim_reset() { printf 'keep me\n' > "$VICTIM"; }
# fake 協調者 channel（tests/fake_channel.py）：事件記進 $OPSX_FAKE_LOG，$FX/chan-mode 決定回什麼
CHAN="$OPSX_STATE_DIR/coordinator-channel.json"
fake_channel "$FX/chan.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
# 沒人在聽的 port：bind 完就關
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import json, socket, sys
s = socket.socket(); s.bind(("127.0.0.1", 0)); json.dump({"port": s.getsockname()[1], "token": "t1"}, open(sys.argv[1], "w"))' "$FX/chan-dead.json"

# cards '<卡的 JSON 陣列，只寫跟預設不同的欄位>' ['<errors JSON 陣列>'] ['<orphans JSON 陣列>']：寫成 opsx collect 的輸出
cards() {
  python3 -I - "$R" "$1" "${2:-[]}" "${3:-[]}" > "$OPSX_TEST_COLLECT_JSON" <<'PY'
import json, sys
top, given, errors, orphans = sys.argv[1], json.loads(sys.argv[2]), json.loads(sys.argv[3]), json.loads(sys.argv[4])
base = {"repo": "demo", "kind": "dev", "stage": "apply", "section": "待指派", "needs_you": False, "archived": False,
        "waiting": None, "open_gates": [], "dispatch": None, "agent_status": None, "mr": None, "stopped": None, "notes": [], "hold": None,
        "since": None, "dedup_checked": None, "last_moved_at": None}
out = [{**base, **c, "path": "%s/openspec/changes/%s" % (top, c["slug"])} for c in given]
# 跟 collect 一樣，卡與 waiting 都帶卡的派工模式
for c in out:
    # 測試只寫 pane 的派工條目沒有 mode，卡的 mode 給 None
    if "mode" not in c:
        c["mode"] = c["dispatch"].get("mode") if c["dispatch"] else None
    if c["waiting"] is not None and "mode" not in c["waiting"]:
        c["waiting"]["mode"] = c["dispatch"]["mode"] if c["dispatch"] else None
print(json.dumps({"repo_paths": {"demo": top}, "cards": out, "errors": errors, "orphans": orphans}, ensure_ascii=False))
PY
}
mkcard() { local s; for s in "$@"; do mkdir -p "$R/openspec/changes/$s"; printf -- '- [ ] 1.1 x\n' > "$R/openspec/changes/$s/tasks.md"; done; }
# 協調者在（OPSX_TEST_COORDINATOR_UP）就有它的 channel：連線檔指到 fake channel；OPSX_TEST_CHAN 換成別的連線檔，none 表示沒有連線檔
round() {
  : > "$OPSX_FAKE_LOG"; : > "$LOG"
  if [ -n "${OPSX_TEST_COORDINATOR_UP:-}" ] && [ "${OPSX_TEST_CHAN:-}" != none ]; then cp "${OPSX_TEST_CHAN:-$FX/chan.json}" "$CHAN"; else rm -f "$CHAN"; fi
  bash "$OPSX_ROOT/bin/opsx" coordinate "$@" > "$FX/out" 2>&1
}
# 待處理變化的桌面通知只在 coordinate-todo-notify 驗，協調者斷線／恢復與整條線停了只在 coordinator-reachability 驗：數事件通知時不算它們
count() { grep -vE '^notification show (等你 [0-9]+ 張卡 |等你的題清空 |協調者斷線[， ]|協調者已恢復 |整條線停了，)' "$OPSX_FAKE_LOG" | grep -cE -- "$1" || true; }
memo_get() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], {}).get(sys.argv[3], ""))' "$MEMO" "$1" "$2"; }
ago() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()-datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
# 預設的卡 drive 已自己收工：連跑幾輪的案例不會混進補 drive 的動作與通知。補 drive 的案例用 DN
D='{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"drive_ended":"已拆卡"}'
DN='{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null}'
READY='{"url":"https://github.com/o/r/pull/7","state":"ready","head_sha":"abc","conditions":{"no_conflicts":true},"merged_at":null}'

# --- count 自檢：pattern 是 ERE，群組與 | 要數得到 ---
printf 'opsx dispatch p1 --agent codex\n' > "$OPSX_FAKE_LOG"
assert_eq "$(count '^opsx (answer|dispatch) p1')" 1 "count 的 ERE pattern 數得到"
printf 'opsx stop p1 --repo /r\n' > "$OPSX_FAKE_LOG"
assert_eq "$(count '^opsx (answer|dispatch) p1')" 0 "count 不數不相干的行"

# --- coordinate 自己停的卡都帶 --by coordinate，漏一處那張卡就會被看板當成使用者往後排（deferred-to-waiting D1） ---
python3 -I - "$OPSX_ROOT/bin/lib/coordinate.py" <<'PY' || fail "coordinate.py 的每個 opsx stop 都要帶 --by coordinate"
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
calls = re.findall(r'\["opsx", "stop",.*', src)
assert len(calls) >= 6, calls
bad = [c for c in calls if '"--by", "coordinate"' not in c]
assert not bad, bad
PY

# --- 讀不到狀態就失敗：herdr ---
mkcard a
cards '[{"slug":"a"}]' '[{"source":"herdr","message":"不在 herdr 內（HERDR_ENV 未設）"}]'
round; rc=$?
[ $rc -ne 0 ] || fail "herdr 讀不到要非 0：$(cat "$FX/out")"
assert_grep herdr "$LOG"
# 只准讀 collect 與通知 lead 這輪跑不起來（找協調者、送給它或發桌面通知）
assert_eq "$(grep -cvE '^opsx collect|^agent get opsx-coordinator$|協調者跑不起來' "$OPSX_FAKE_LOG")" 0 "herdr 讀不到不能做任何動作：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '協調者跑不起來')" 1 "herdr 讀不到要通知 lead 一次：$(cat "$OPSX_FAKE_LOG")"
rm -f "$OPSX_STATE_DIR/coordinate-failing"

# --- 讀不到狀態就失敗：memo 壞掉 ---
cards '[{"slug":"a"}]'
printf '{' > "$MEMO"
round; rc=$?
[ $rc -ne 0 ] || fail "memo 壞掉要非 0"
assert_eq "$(cat "$MEMO")" "{" "memo 壞掉不能被改寫"
assert_eq "$(count '^opsx dispatch')" 0
rm -f "$MEMO"

# --- 協調者跑不起來時通知 lead：連續失敗只送一次，恢復送一次，恢復後再失敗是新的一次（lead-exceptions-only D8）---
FAILING="$OPSX_STATE_DIR/coordinate-failing"
# alerts_after '<失敗 成功 …>'：從沒有失敗標記開始照序跑幾輪，印每輪送給 lead 的跑不起來／已恢復，以空白隔開
alerts_after() {
  local step out=""
  rm -f "$FAILING" "$MEMO"
  for step in $1; do
    cards '[{"slug":"a"}]'
    if [ "$step" = 失敗 ]; then printf '{' > "$MEMO"; round; rm -f "$MEMO"; else round; rm -f "$MEMO"; fi
    grep -q '協調者跑不起來' "$OPSX_FAKE_LOG" && out="$out 跑不起來"
    grep -q '協調者已恢復' "$OPSX_FAKE_LOG" && out="$out 已恢復"
  done
  printf '%s' "${out# }"
}
assert_eq "$(alerts_after '失敗')" "跑不起來" "失敗一輪送跑不起來"
assert_eq "$(alerts_after '失敗 失敗 失敗')" "跑不起來" "連續失敗只送一次"
assert_eq "$(alerts_after '失敗 成功')" "跑不起來 已恢復" "恢復時送已恢復"
assert_eq "$(alerts_after '成功 成功')" "" "正常時不送"
assert_eq "$(alerts_after '失敗 成功 失敗')" "跑不起來 已恢復 跑不起來" "恢復後再失敗是新的一次"
# 通知帶這輪不跑的原因；dry 不送也不寫標記
rm -f "$FAILING"; printf '{' > "$MEMO"; cards '[{"slug":"a"}]'; round
grep '協調者跑不起來' "$OPSX_FAKE_LOG" | grep -q 'coordinator memo' || fail "跑不起來的通知要帶原因：$(cat "$OPSX_FAKE_LOG")"
rm -f "$FAILING"; round --dry
[ ! -e "$FAILING" ] || fail "dry 不寫失敗標記"
# 讀到資料、這輪中途壞掉沒寫結束列：還不算恢復，不送已恢復、留著失敗標記（D48）
rm -f "$MEMO"; date > "$FAILING"; printf '{"cards":[],"errors":[]}' > "$OPSX_TEST_COLLECT_JSON"; round
assert_grep '== coordinator 開始' "$LOG"
assert_eq "$(count '協調者已恢復')" 0 "沒跑完一輪不送已恢復：$(cat "$OPSX_FAKE_LOG")"
[ -e "$FAILING" ] || fail "沒跑完一輪要留著失敗標記"
rm -f "$FAILING" "$MEMO"
# 結束列寫這輪跑完的時間（D48）：collect 睡 2 秒，結束列至少比開始列晚 2 秒，collect 才不會把跑得久的一輪當成停了
printf 'sleep 2\n' > "$FX/slow.sh"; cards '[{"slug":"a"}]'
OPSX_TEST_ON_COLLECT="$FX/slow.sh" round || fail "rc: $(cat "$FX/out")"
python3 -I - "$LOG" <<'PY' || fail "結束列要晚於開始列 2 秒：$(cat "$LOG")"
import datetime, sys
def last_at(lines, key):
    return datetime.datetime.strptime([l for l in lines if l[20:].startswith(key)][-1][:19], "%Y-%m-%d %H:%M:%S")
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
sys.exit(0 if (last_at(lines, "== 結束") - last_at(lines, "== coordinator 開始")).total_seconds() >= 2 else 1)
PY
rm -f "$MEMO"
rm -f "$MEMO" "$FAILING"

# --- 派卡：沒帶停在 propose 指示的收件匣不派、沒 tasks.md 不派、有 MR 不派 ---
mkdir -p "$R/openspec/changes/i" "$R/openspec/changes/nt"; mkcard hasmr
cards '[{"slug":"i","section":"收件匣","stage":"explore"},{"slug":"nt","stage":"propose"},{"slug":"hasmr","stage":"babysit","mr":'"$READY"'}]'
round || fail "rc: $(cat "$FX/out")"
# 收件匣卡 i 照樣由 fill_inbox 當一般收件匣卡補（帶「協調者補卡」），不照討論卡派
assert_eq "$(count '^opsx dispatch')" "$(count '^opsx dispatch i .*協調者補卡')" "沒帶停在 propose 指示的收件匣不照討論卡派、沒 tasks.md、有 MR 都不派：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- 派卡：依賴沒合不派 ---
cat > "$R/openspec/workplan.yaml" <<'EOF'
created: 2026-11-07

features:
  - name: demo
    status: active
    prs:
      - name: p
        branch: feat/p/m
        status: pending
        depends-on: []
        changes:
          - name: p
            status: pending
  - name: demo-d
    prs:
      - name: d-pr                # PR 名跟 change 名不同：依賴要從 change 對到它的 PR
        branch: feat/d/m
        status: pending
        depends-on: [p]
        changes:
          - name: d
            status: pending
  - name: demo-g
    prs:
      - name: g
        branch: feat/g/m
        status: pending
        depends-on: []
        changes:
          - name: g
            status: pending
  - name: demo-core
    prs:
      - name: core              # 一個 PR 兩個 change：兩個都 done 才算 merged
        branch: feat/core/m
        status: in-progress
        depends-on: []
        changes:
          - name: ca
            status: pending
          - name: cb
            status: pending
  - name: demo-af
    prs:
      - name: af
        branch: feat/af/m
        status: pending
        depends-on: [core]
        changes:
          - name: af
            status: pending
  - name: demo-loose
    prs:
      - name: loose             # 不在 workplan 的 planned 卡是 P2、排在最後；派工案例的卡要在這裡（沒設 milestone，照 D8 是 P1）
        branch: feat/loose/m
        status: pending
        depends-on: []
        changes:
          - name: s1
            status: pending
          - name: s2
            status: pending
          - name: s3
            status: pending
          - name: s4
            status: pending
          - name: s5
            status: pending
          - name: s6
            status: pending
          - name: s7
            status: pending
          - name: s8
            status: pending
          - name: x
            status: pending
          - name: p1
            status: pending
EOF
WP0="$FX/workplan.orig"; cp "$R/openspec/workplan.yaml" "$WP0"
mkcard d
cards '[{"slug":"d"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "依賴沒合不派"
grep '⏳' "$LOG" | grep -q 'p' || fail "log 要有 ⏳ 與依賴名：$(cat "$LOG")"

# --- 依賴成環：記 ?? 與環的路徑，不記等 merged、不派（me-20261120-1138-2，specs/workplan-deps「coordinate 記依賴成環」）---
cat >> "$R/openspec/workplan.yaml" <<'EOF'
  - name: demo-cy1
    prs:
      - name: cy1
        branch: feat/cy1/m
        status: pending
        depends-on: [cy2]
        changes:
          - name: cy1
            status: pending
  - name: demo-cy2
    prs:
      - name: cy2
        branch: feat/cy2/m
        status: pending
        depends-on: [cy1]
        changes:
          - name: cy2
            status: pending
EOF
mkcard cy1
cards '[{"slug":"cy1"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "依賴成環不派"
grep -qF '?? demo/cy1 依賴成環：cy1 → cy2 → cy1，改 workplan' "$LOG" || fail "要記依賴成環與路徑：$(cat "$LOG")"
! grep '⏳' "$LOG" | grep -q cy1 || fail "成環不記等 merged：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- session 代管的卡也查依賴成環（specs/coordinate-runtime-edges「session 代管的卡也查依賴成環」）---
# sf_wp <sb 的 depends-on>：feature sf 有兩個 P1 的 PR，由 session 代管；sa depends-on sb
sf_wp() {
  cp "$WP0" "$R/openspec/workplan.yaml"
  cat >> "$R/openspec/workplan.yaml" <<EOF
  - name: sf
    prs:
      - name: sa
        branch: feat/sa/m
        status: pending
        depends-on: [sb]
        changes:
          - name: sa
            status: pending
      - name: sb
        branch: feat/sb/m
        status: pending
        depends-on: [$1]
        changes:
          - name: sb
            status: pending
EOF
}
mkcard sa sb
sf_wp sa; cards '[{"slug":"sa"},{"slug":"sb"}]'
round || fail "rc: $(cat "$FX/out")"
grep -qF '?? demo/sa 依賴成環：sa → sb → sa，改 workplan' "$LOG" || fail "session 卡成環要記下環上的 sa 與 sb：$(cat "$LOG")"
assert_eq "$(count '^opsx dispatch')" 0 "成環不派：$(cat "$OPSX_FAKE_LOG")"
sf_wp ""; cards '[{"slug":"sa"},{"slug":"sb"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep '依賴成環' "$LOG"
rm -rf "$R/openspec/changes/sa" "$R/openspec/changes/sb"; rm -f "$MEMO"

# --- 開 feature session 前報出依賴成環（specs/coordinate-runtime-edges「開 feature session 前報出依賴成環」）---
# xy_wp <feature y 的 depends-on>：feature x depends-on PR y1；兩個 feature 各一個 PR
xy_wp() {
  cp "$WP0" "$R/openspec/workplan.yaml"
  cat >> "$R/openspec/workplan.yaml" <<EOF
  - name: x
    depends-on: [y1]
    prs:
      - name: x1
        branch: feat/x1/m
        status: pending
        depends-on: []
        changes:
          - name: x1
            status: pending
  - name: y
    depends-on: [$1]
    prs:
      - name: y1
        branch: feat/y1/m
        status: pending
        depends-on: []
        changes:
          - name: y1
            status: pending
EOF
}
mkcard x1 y1
xy_wp x1; cards '[]'
round || fail "rc: $(cat "$FX/out")"
grep '依賴成環' "$LOG" | grep 'feature x' | grep -q 'y' || fail "兩個 feature 互相依賴要記依賴成環與 x、y：$(cat "$LOG")"
assert_not_grep '等 y1 merged 才開 session' "$LOG"
assert_eq "$(count '^opsx dispatch')" 0 "成環不開 session：$(cat "$OPSX_FAKE_LOG")"
# 成環要通知使用者一次（design D26），同一個環下一輪不再通知
assert_eq "$(count '^notification show .*依賴成環')" 1 "feature 依賴成環通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show .*依賴成環')" 0 "同一個環不再通知：$(cat "$OPSX_FAKE_LOG")"
# 單向依賴照舊等合併（反例）
xy_wp ""; cards '[]'
round || fail "rc: $(cat "$FX/out")"
assert_grep '等 y1 merged' "$LOG"
assert_not_grep '依賴成環' "$LOG"
rm -rf "$R/openspec/changes/x1" "$R/openspec/changes/y1"; rm -f "$MEMO"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 派卡：一輪最多六張，參數照卡 ---
mkcard s1 s2 s3 s4 s5 s6 s7 s8
cards '[{"slug":"s1"},{"slug":"s2"},{"slug":"s3"},{"slug":"s4"},{"slug":"s5"},{"slug":"s6"},{"slug":"s7"},{"slug":"s8","kind":"bug-fix"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 6 "一輪最多六張：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^opsx dispatch s1 --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
rm -f "$MEMO"

# --- 派卡：人停掉的不派 ---
mkcard h
printf '{"demo/h":{"mode":"stopped","agent":"claude","pane":"w1:p9","drive_pid":null}}' > "$DISP"
cards '[{"slug":"h"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "人停掉的不派"
printf '{"demo/h":{"mode":"stopped","stopped_by":"human","agent":"claude","pane":"w1:p9","drive_pid":null}}' > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "stopped_by human 的不派：$(cat "$OPSX_FAKE_LOG")"
# 協調者重派先 opsx stop --by coordinate，名額滿排進待指派：下一輪照派，不然卡永遠停著（R1.4）
printf '{"demo/h":{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null}}' > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch h --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
# 協調者停的互動卡重派沿用停之前的模式（stopped_mode 經 keep_mode），不變成 autopilot（R3.4）
printf '{"demo/h":{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"interactive","agent":"claude","pane":"w1:p9","drive_pid":null}}' > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch h --agent claude --mode interactive --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
# parked 的卡被人停（stopped_by human）後，gate 答掉也不派：人停就是往後排（R3.3）
printf '{"demo/h":{"mode":"stopped","stopped_by":"human","stopped_mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null}}' > "$DISP"
printf '{"_parked":{"demo/h":{"at":"2026-11-10T10:00:00+08:00","gate":"g9","merged":[]}}}' > "$MEMO"
cards '[{"slug":"h","section":"等待中","hold":"使用者往後排"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch h ')" 0 "parked、人停、gate 已答不派：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"
# 協調者停的卡不管站別都重派（R3.9）：收件匣的 explore 站卡、沒有 tasks.md 的 grill 站卡都照派，agent 從所在站接著跑
mkdir -p "$R/openspec/changes/he" "$R/openspec/changes/hg" "$R/openspec/changes/hn"
CS='{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:p8","drive_pid":null}'
printf '{"demo/he":%s,"demo/hg":%s}' "$CS" "$CS" > "$DISP"
cards '[{"slug":"he","section":"收件匣","stage":"explore"},{"slug":"hg","section":"待指派","stage":"grill"},{"slug":"hn","section":"收件匣","stage":"explore"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch he --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
assert_grep "^opsx dispatch hg --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
# hn 只會由 fill_inbox 補（帶「協調者補卡」）
assert_eq "$(count '^opsx dispatch hn ')" "$(count '^opsx dispatch hn .*協調者補卡')" "從沒派過的收件匣卡不由 dispatch_new 派：$(cat "$OPSX_FAKE_LOG")"
# 人停的收件匣卡不派
printf '{"demo/he":%s}' "${CS/coordinate/human}" > "$DISP"
cards '[{"slug":"he","section":"等待中","stage":"explore","hold":"使用者往後排"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch he ')" 0 "人停的 explore 站卡不派：$(cat "$OPSX_FAKE_LOG")"
rm -rf "$R/openspec/changes/he" "$R/openspec/changes/hg" "$R/openspec/changes/hn"
# redispatch 的 opsx dispatch 失敗後，那張協調者停的卡隔 10 分鐘才由 dispatch_new 再試，不每輪重試（R3.5）
printf '{"demo/h":{"mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null}}' > "$DISP"
cards '[{"slug":"h","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null},"agent_status":"unknown"}]'
OPSX_TEST_FAIL_dispatch='herdr tab create 失敗' round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch h ')" 1 "redispatch 試一次：$(cat "$OPSX_FAKE_LOG")"
printf '{"demo/h":{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null}}' > "$DISP"
cards '[{"slug":"h"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch h ')" 0 "重派失敗後下一輪不重試：$(cat "$OPSX_FAKE_LOG")"
grep 'demo/h' "$LOG" | grep -qF '重派失敗' || fail "不重試要記 log：$(cat "$LOG")"
jq --arg at "$(ago 11)" '._redispatch_failed["demo/h"] = $at' "$MEMO" > "$FX/memo.aged" && mv "$FX/memo.aged" "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch h --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
assert_eq "$(memo_get _redispatch_failed demo/h)" "" "派出去後清掉失敗時刻：$(cat "$MEMO")"
rm -f "$DISP" "$MEMO"

# --- --dry 只印 ---
mkcard x
cards '[{"slug":"x"}]'
round --dry || fail "dry rc: $(cat "$FX/out")"
assert_grep "DRY opsx dispatch x" "$FX/out"
assert_eq "$(count '^opsx dispatch')" 0 "dry 不能真的派"
assert_no_file "$MEMO"
# dry 不寫「== 結束」，存活檢查只認真跑的一輪（D34）
grep -qF '== 結束' "$LOG" && fail "dry 不寫結束列：$(cat "$LOG")"

# --- 合併永遠由人按：全綠的卡在 已派出/不在線、已派出/在線、沒派/不在線 三種情況都不走任何合併路徑、不寫 authz.json ---
# gh/glab 的假程式記 log 不帶指令名，forge API 呼叫在 log 裡是 `api …`
mkcard m
for c in dispatched-offline dispatched-online undispatched-offline; do
  case $c in
    dispatched-offline) disp="$D"; up=; want='notification show'; other='channel t1' ;;
    dispatched-online) disp="$D"; up=1; want='channel t1'; other='notification show' ;;
    undispatched-offline) disp=null; up=; want='notification show'; other='channel t1' ;;
  esac
  rm -f "$MEMO" "$OPSX_STATE_DIR-protected/authz.json"
  cards '[{"slug":"m","section":"待處理","stage":"babysit","dispatch":'"$disp"',"agent_status":"idle","mr":'"$READY"',"waiting":{"type":"可以合併","gate_id":null,"question":"可以合併","recommended":null,"options":[]}},{"slug":"x"}]'
  OPSX_TEST_COORDINATOR_UP="$up" round || fail "$c rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx merge')" 0 "$c 不呼叫 opsx merge：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count 'pr merge|mr merge|babysit merge')" 0 "$c 不直接合、不送 babysit merge：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^api .*merge')" 0 "$c 不打 forge 合併 API：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count "^$want \[demo/m\] 可以合併")" 1 "$c 要走到可以合併的分支、經 $want 通知：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count "^$other \[demo/m\] 可以合併")" 0 "$c 不能經 $other 通知：$(cat "$OPSX_FAKE_LOG")"
  [ ! -e "$OPSX_STATE_DIR-protected/authz.json" ] || fail "$c 不能寫 authz.json：$(cat "$OPSX_STATE_DIR-protected/authz.json")"
  grep -q '^opsx dispatch x ' "$OPSX_FAKE_LOG" || fail "$c 全綠的卡不擋 x 派出：$(cat "$OPSX_FAKE_LOG")"
done
rm -f "$MEMO"

# merged <slug> <merged_at> <dispatch JSON 或 null> <agent_status JSON 或 null>：forge 上已合的卡
merged() { printf '{"slug":"%s","section":"進行中","stage":"babysit","dispatch":%s,"agent_status":%s,"mr":{"url":"https://github.com/o/r/pull/8","state":"state:MERGED","head_sha":"def","conditions":{},"merged_at":"%s"}}' "$1" "$3" "$4" "$2"; }
wp_status() { python3 -I -c 'import sys; sys.path.insert(0, sys.argv[3]); import chain
for f in chain.load_workplan(sys.argv[1])["features"]:
    for pr in f["prs"]:
        if pr["name"] == sys.argv[2]: print(pr["status"])' "$R/openspec/workplan.yaml" "$1" "$OPSX_ROOT/bin/lib"; }
wp_change() { python3 -I -c 'import sys; sys.path.insert(0, sys.argv[3]); import chain
for f in chain.load_workplan(sys.argv[1])["features"]:
    for pr in f["prs"]:
        for c in pr.get("changes") or []:
            if c["name"] == sys.argv[2]: print(c["status"])' "$R/openspec/workplan.yaml" "$1" "$OPSX_ROOT/bin/lib"; }

# --- 收尾：forge 上已合、agent 不在、主 checkout 在 main 且乾淨 ---
mkcard g; mkdir -p "$R/.claude/worktrees/g-wt"
printf '{"demo/g":{"mode":"stopped","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m","worktree":"%s"}}' "$R/.claude/worktrees/g-wt" > "$DISP"
G="$(merged g 2026-11-07T12:00:00Z null null)"
cards "[$G]"
victim_reset; ln -s "$VICTIM" "$R/openspec/workplan.yaml.coordinate.tmp"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(cat "$VICTIM")" "keep me" "workplan 的舊暫存檔名上的 symlink 不能被寫"
rm -f "$R/openspec/workplan.yaml.coordinate.tmp"
got="$(grep -E '^(git|opsx stop|openspec)' "$OPSX_FAKE_LOG")"
want="git -C $R rev-parse --abbrev-ref HEAD
git -C $R remote
git -C $R rev-parse -q --verify refs/remotes/origin/main
git -C $R rev-list --count HEAD..origin/main
openspec archive g -y
git -C $R rev-list --count refs/heads/feat/g/m --not def --remotes
git -C $R worktree remove $R/.claude/worktrees/g-wt
git -C $R branch -D feat/g/m
git -C $R worktree prune"
assert_eq "$got" "$want" "收尾順序（不 checkout、worktree 用 dispatch.json 記的、不 --force）"
assert_eq "$(wp_status g)" merged "workplan 的 PR 要標 merged"
assert_eq "$(wp_change g)" done "workplan 的 change 要標 done"
grep '++' "$LOG" | grep -q g || fail "收尾要記 ++：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 等使用者審的卡被直接合併（MR 已合併，stage 還是 wait）：照樣收尾（specs/user-review-stage「MR 已合併照樣收卡」）---
cards "[$(printf '%s' "$G" | sed 's/"stage":"babysit"/"stage":"wait"/')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^openspec archive g -y')" 1 "等你審時被合併也要歸檔：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(wp_status g)" merged "等你審時被合併，workplan 也標 merged"
cp "$WP0" "$R/openspec/workplan.yaml"; cards "[$G]"

# --- 收尾：主 checkout 不在 main 卡照樣收尾，不 pull 也不 checkout；有改動照樣 pull，收尾不另外 pull ---
OPSX_TEST_GIT_BRANCH=feat/x OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* pull ')" 0 "不在 main 不 pull"; assert_eq "$(count '^git .* checkout')" 0 "永遠不 checkout"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
grep -q 'feat/x' "$LOG" || fail "要記不 pull 的原因：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"
OPSX_TEST_GIT_DIRTY=" M x.txt" OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* pull -q --ff-only')" 1 "有改動照樣 pull，一輪只一次：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 主 checkout 每輪跟上 main（main-checkout-freshness「落後、有改動或沒改動都試 pull」）：卡片清單裡沒有已合併的卡 ---
cards '[]'
# fresh <分支> <落後數> <改動> <pull 次數>
fresh() {
  OPSX_TEST_GIT_BRANCH="$1" OPSX_TEST_GIT_BEHIND="$2" OPSX_TEST_GIT_DIRTY="$3" round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^git .* pull -q --ff-only')" "$4" "$1 落後 $2 改動「$3」pull 次數：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^git .* (checkout|stash|reset|fetch)( |$)')" 0 "$1 落後 $2 不 checkout、stash、reset、fetch：$(cat "$OPSX_FAKE_LOG")"
}
fresh main 3 "" 1
fresh main 3 " M x.txt" 1
fresh main 0 "" 0
fresh feat/x 3 "" 0
fresh main 1 " M x.txt" 1

# --- 讀不到主 checkout 的狀態不 pull（反例）：log 有 ?? 帶 git 的錯誤，這輪其他工作照跑 ---
OPSX_TEST_GIT_FAIL=--abbrev-ref OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* pull ')" 0 "讀不到狀態不 pull：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'fake 失敗' || fail "要記 ?? 帶 git 的錯誤：$(cat "$LOG")"
assert_grep '== 結束' "$LOG"
assert_grep '^opsx reap' "$OPSX_FAKE_LOG"
OPSX_TEST_GIT_FAIL=HEAD..origin/main OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* pull ')" 0 "數不出落後數不 pull：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'fake 失敗' || fail "數不出落後數要記 ??：$(cat "$LOG")"
# 主遠端沒有 main 這個 ref（design D10）：記 -- 跳過，不記 ??、不比落後、不 pull
OPSX_TEST_GIT_NO_MAIN_REF=1 OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* (pull|rev-list --count HEAD\.\.)')" 0 "沒有 origin/main 不比落後、不 pull：$(cat "$OPSX_FAKE_LOG")"
grep -- '-- ' "$LOG" | grep -q '沒有 origin/main' || fail "沒有 origin/main 要記一行 --：$(cat "$LOG")"
assert_not_grep '??.*主 checkout' "$LOG"

# --- 遠端照 primary_remote 挑（main-checkout-freshness「有 gitlab 遠端時比 gitlab/main、pull gitlab」「沒有 gitlab 遠端時比 origin/main」，design D8）---
OPSX_TEST_GIT_REMOTES="gitlab origin" OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* rev-list --count HEAD\.\.gitlab/main$') $(count '^git .* pull -q --ff-only --no-autostash gitlab main$')" "2 1" "有 gitlab 遠端 pull 前後都比 gitlab/main、pull gitlab main：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count 'HEAD\.\.origin/main')" 0 "有 gitlab 遠端不比 origin/main：$(cat "$OPSX_FAKE_LOG")"
OPSX_TEST_GIT_REMOTES="origin upstream" OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* rev-list --count HEAD\.\.origin/main$') $(count '^git .* pull -q --ff-only --no-autostash origin main$')" "2 1" "沒有 gitlab 遠端 pull 前後都比 origin/main、pull origin main：$(cat "$OPSX_FAKE_LOG")"

# --- 跟不上 main 時記下落後狀態並通知（main-checkout-freshness「跟不上 main 時記下落後狀態」「開始落後與恢復各通知一次」）---
STALE="$OPSX_STATE_DIR/main-stale/demo.json"
stale_get() { python3 -I -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))[sys.argv[2]], ensure_ascii=False))' "$STALE" "$1"; }
stale_notes() { count '^(channel t1|notification show) \[demo\] 主 checkout 落後 main'; }
fresh_notes() { count '^(channel t1|notification show) \[demo\] 主 checkout 跟上 main'; }
BLOCKED="bin/lib/coordinate.py bin/lib/launch.sh skills/logic-map/SKILL.md a.txt"
rm -f "$STALE"
# 協調者跑在中文 locale：pull 要自己帶 LC_ALL=C，才讀得到英文的拒絕訊息（design D14）
LC_ALL=zh_TW.UTF-8 OPSX_TEST_GIT_BEHIND=19 OPSX_TEST_GIT_PULL_BLOCKED="$BLOCKED" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* pull -q --ff-only')" 1 "被擋也試了 pull：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(stale_get behind)" 19 "落後數"
assert_eq "$(stale_get reason)" '"沒 commit 的改動擋住 pull"' "原因"
assert_eq "$(stale_get files)" '["bin/lib/coordinate.py", "bin/lib/launch.sh", "skills/logic-map/SKILL.md"]' "檔名只留前 3 個（fake git 只在 LC_ALL=C 時印英文拒絕訊息，design D14）"
grep '??' "$LOG" | grep -q '沒 commit 的改動擋住 pull' || fail "log 要有 ?? 寫原因：$(cat "$LOG")"
assert_eq "$(stale_notes)" 1 "開始落後通知一次：$(cat "$OPSX_FAKE_LOG")"
grep -F "git -C $R status" "$OPSX_FAKE_LOG" | grep -q '主 checkout 落後 main' || fail "通知內文要有 git -C <主 checkout> status：$(cat "$OPSX_FAKE_LOG")"
since1="$(stale_get since)"
OPSX_TEST_GIT_BEHIND=19 OPSX_TEST_GIT_PULL_BLOCKED="$BLOCKED" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(stale_notes)" 0 "連續落後第二輪不再通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(stale_get since)" "$since1" "同一段落後 since 不變"
OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^git .* pull -q --ff-only')" 1 "第三輪 pull：$(cat "$OPSX_FAKE_LOG")"
[ ! -e "$STALE" ] || fail "pull 成功後不留落後狀態：$(cat "$STALE")"
assert_eq "$(fresh_notes) $(stale_notes)" "1 0" "恢復通知一次：$(cat "$OPSX_FAKE_LOG")"
# pull 成功但還落後（R1.2）：狀態檔留著、原因寫明、落後通知只送一次
OPSX_TEST_GIT_BEHIND=5 OPSX_TEST_GIT_BEHIND_AFTER_PULL=2 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(stale_get behind) $(stale_get reason)" '2 "pull --ff-only 之後還落後"' "pull 之後還落後：$(cat "$STALE" 2>&1)"
assert_eq "$(stale_notes)" 1 "pull 之後還落後通知一次：$(cat "$OPSX_FAKE_LOG")"
# 不在 main 只記 log（design D9，「不在 main 只記 log，不留落後狀態、不通知」）：上一輪留下的落後狀態刪掉，不送任何主 checkout 通知，落後幾個都一樣
offmain() {
  mkdir -p "$(dirname "$STALE")"; printf '{"behind":2,"reason":"x","files":[],"since":"2026-12-24T00:00:00"}\n' > "$STALE"
  OPSX_TEST_GIT_BRANCH=feat/x OPSX_TEST_GIT_BEHIND="$1" round || fail "rc: $(cat "$FX/out")"
  [ ! -e "$STALE" ] || fail "不在 main 落後 $1 不留落後狀態：$(cat "$STALE")"
  assert_eq "$(stale_notes) $(fresh_notes)" "0 0" "不在 main 落後 $1 不通知：$(cat "$OPSX_FAKE_LOG")"
  grep -- '^.*-- ' "$LOG" | grep -q 'feat/x' || fail "不在 main 落後 $1 要記一行 -- 帶分支名：$(cat "$LOG")"
  assert_not_grep '跟上' "$LOG"
}
offmain 3
offmain 0
# 狀態檔是不是 object 的 JSON（R1.3）：跟上 main 那輪不丟錯，刪掉檔、送恢復通知
mkdir -p "$(dirname "$STALE")"; printf '[1]\n' > "$STALE"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep 'Traceback' "$FX/out"
assert_grep '== 結束' "$LOG"
[ ! -e "$STALE" ] || fail "壞掉的狀態檔跟上時要刪：$(cat "$STALE")"
assert_eq "$(fresh_notes)" 1 "壞掉的狀態檔跟上時送恢復通知：$(cat "$OPSX_FAKE_LOG")"
# pull 失敗但不是被改動擋：原因帶 git 的錯誤
OPSX_TEST_GIT_FAIL=pull OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
grep -q 'pull --ff-only 失敗：fatal: fake 失敗' "$STALE" || fail "pull 失敗原因要帶 fatal 那行，不是前面的 hint：$(cat "$STALE")"
assert_not_grep 'hint:' "$STALE"
# 非改動擋住的落後通知不叫人看 git status（design D11）；改動擋住的照舊附（上面 :534）
grep '主 checkout 落後 main' "$OPSX_FAKE_LOG" | grep -q 'fatal: fake 失敗' || fail "落後通知要帶 fatal 那行：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep '主 checkout 落後 main' "$OPSX_FAKE_LOG" | grep -c 'status' || true)" 0 "非改動擋住不提示 git status：$(cat "$OPSX_FAKE_LOG")"
# --dry：不寫狀態檔、不通知
rm -f "$STALE"
OPSX_TEST_GIT_BEHIND=19 OPSX_TEST_GIT_PULL_BLOCKED="$BLOCKED" round --dry || fail "rc: $(cat "$FX/out")"
[ ! -e "$STALE" ] || fail "dry 不寫落後狀態：$(cat "$STALE")"
assert_eq "$(stale_notes)" 0 "dry 不通知：$(cat "$OPSX_FAKE_LOG")"
assert_grep 'DRY git .* pull -q --ff-only' "$LOG"
assert_not_grep '之後還落後' "$LOG"
# 一直沒落後：兩輪都不通知
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(stale_notes) $(fresh_notes)" "0 0" "沒落後第一輪不通知：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(stale_notes) $(fresh_notes)" "0 0" "沒落後第二輪不通知：$(cat "$OPSX_FAKE_LOG")"
# 恢復通知沒送出（R9.1）：狀態檔留著，下一輪再送，送出了才刪
mkdir -p "$(dirname "$STALE")"; printf '{"behind":2,"reason":"x","files":[],"since":"2026-12-24T01:00:00"}\n' > "$STALE"
printf 'silent\n' > "$FX/chan-mode"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
[ -e "$STALE" ] || fail "恢復通知沒送出要留著落後狀態：$(cat "$LOG")"
assert_not_grep '跟上 origin/main 了' "$LOG"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
[ ! -e "$STALE" ] || fail "恢復通知送出後刪落後狀態：$(cat "$STALE")"
assert_eq "$(fresh_notes)" 1 "下一輪補送恢復通知：$(cat "$OPSX_FAKE_LOG")"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(fresh_notes)" 0 "送出後不再送：$(cat "$OPSX_FAKE_LOG")"
rm -f "$FX/chan-mode"
# pull 卡住（R9.2）：要帳密的遠端不等人打密碼，連不上的遠端逾時中止；這輪照跑完，原因寫進落後狀態
rm -f "$STALE"
t0="$(date +%s)"
OPSX_TEST_GIT_PULL_ASKPASS=1 OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
[ "$(( $(date +%s) - t0 ))" -lt 25 ] || fail "要帳密的遠端不能等密碼：$(cat "$LOG")"
grep -q 'terminal prompts disabled' "$STALE" || fail "原因要帶 git 的錯誤：$(cat "$STALE" 2>&1)"
assert_grep '== 結束' "$LOG"
t0="$(date +%s)"
OPSX_MAIN_PULL_TIMEOUT=2 OPSX_TEST_GIT_PULL_HANG=60 OPSX_TEST_GIT_BEHIND=3 round || fail "rc: $(cat "$FX/out")"
[ "$(( $(date +%s) - t0 ))" -lt 40 ] || fail "pull 卡住這輪要在逾時後結束：$(cat "$LOG")"
grep -q '2 秒沒結束' "$STALE" || fail "原因要寫逾時：$(cat "$STALE" 2>&1)"
assert_grep '== 結束' "$LOG"
assert_grep '^opsx reap' "$OPSX_FAKE_LOG"
rm -f "$STALE"
cards "[$G]"

# --- 收尾：worktree 刪不掉就不刪分支 ---
OPSX_TEST_GIT_FAIL=remove round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'branch -D')" 0 "worktree 刪不掉不刪分支"
grep '??' "$LOG" | grep -q g || fail "要記 ??：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：分支上有只在本機的 commit，不刪分支與 worktree，卡照常歸檔 ---
OPSX_TEST_GIT_UNPUSHED=1 round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
assert_eq "$(grep -cE '^git .*(worktree remove|branch -D)' "$OPSX_FAKE_LOG")" 0 "有未推的 commit 不刪：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep g | grep -q 'feat/g/m' || fail "要記 ?? 含分支名：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：查不出有沒有未推的 commit，當成有，不刪，log 帶 stderr ---
OPSX_TEST_GIT_FAIL=--count round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^git .*(worktree remove|branch -D)' "$OPSX_FAKE_LOG")" 0 "查不出來不刪：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'fake 失敗' || fail "log 要帶 git 的 stderr：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：rev-list 的輸出不是整數，也當成查不出來，不刪 ---
OPSX_TEST_GIT_UNPUSHED=garbage round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^git .*(worktree remove|branch -D)' "$OPSX_FAKE_LOG")" 0 "輸出不是整數不刪：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'garbage' || fail "log 要帶那段輸出：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：合併後分支又多了 commit，不收尾、通知一次；gate 答過（acked）才收尾 ---
LATE='late 1 abc1234 feat/g/m
abc1234 fix: pushed after merge'
rm -f "$MEMO"
# 鎖被占、late gate 沒開成（opsx late 退出 3）：不收尾、記 ??、不通知，通知留到題真的開了那輪
OPSX_TEST_LATE_RC=3 OPSX_TEST_LATE_OUT="$LATE" OPSX_TEST_LATE_ERR="opsx late: gate late-abc1234 這次沒開：gates.md 的鎖被占著" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive|git .*worktree remove|git .*branch -D)' "$OPSX_FAKE_LOG")" 0 "late gate 沒開成不收尾：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show')" 0 "late gate 沒開成不通知：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep g | grep -q '這輪沒開' || fail "要記 ?? 說 late gate 這輪沒開：$(cat "$LOG")"
rm -f "$MEMO"
OPSX_TEST_LATE_RC=1 OPSX_TEST_LATE_OUT="$LATE" round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx late g --repo $R --open-gate\$" "$OPSX_FAKE_LOG"
assert_eq "$(grep -cE '^(opsx stop|openspec archive|git .*worktree remove|git .*branch -D)' "$OPSX_FAKE_LOG")" 0 "多出 commit 不收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep g | grep -q '1 個 commit' || fail "要記 ?? 含 commit 數：$(cat "$LOG")"
assert_grep '^notification show \[demo/g\] 合併後分支又多了 1 個 commit ' "$OPSX_FAKE_LOG"
assert_eq "$(count '^notification show')" 1 "第一輪通知一次"
[ -n "$(memo_get _notified demo/g/late/abc1234)" ] || fail "_notified 要有 demo/g/late/abc1234：$(cat "$MEMO")"
OPSX_TEST_LATE_RC=1 OPSX_TEST_LATE_OUT="$LATE" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "第二輪不重送"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0
OPSX_TEST_LATE_OUT="acked abc1234" round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
assert_grep '^git .*branch -D feat/g/m$' "$OPSX_FAKE_LOG"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：opsx late 查不出來（退出 2），不收尾、不通知，log 帶 stderr ---
rm -f "$MEMO"
OPSX_TEST_LATE_RC=2 OPSX_TEST_LATE_OUT="" OPSX_TEST_LATE_ERR="opsx late: 查不出來：mr.url 的 host github.com 對到 0 個 remote" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive|git .*worktree remove|git .*branch -D)' "$OPSX_FAKE_LOG")" 0 "查不出來不收尾：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show')" 0 "查不出來不通知"
grep '??' "$LOG" | grep -q 'github.com 對到 0 個 remote' || fail "log 要帶 stderr：$(cat "$LOG")"

# --- 收尾：--dry 只印 DRY opsx late，不通知 ---
rm -f "$MEMO"
OPSX_TEST_LATE_RC=1 OPSX_TEST_LATE_OUT="$LATE" round --dry || fail "rc: $(cat "$FX/out")"
assert_grep 'DRY opsx late g' "$FX/out"
assert_eq "$(count '^notification show')" 0 "dry 不通知"
assert_no_file "$MEMO"

# --- 收尾前比對 scenario（specs/archive-scenario-drop-check「協調者代收尾前先比對 scenario」）---
# scn_fx <delta 的 MODIFIED "R" 有哪些 scenario，空白分隔>：主規格 cap 的 "R" 有 A、B；卡 g 的 delta 只改 "R"
scn_fx() {
  mkdir -p "$R/openspec/specs/cap" "$R/openspec/changes/g/specs/cap"
  printf '## Requirements\n\n### Requirement: R\n\n#### Scenario: A\n- **WHEN** a\n\n#### Scenario: B\n- **WHEN** b\n' > "$R/openspec/specs/cap/spec.md"
  { printf '## MODIFIED Requirements\n\n### Requirement: R\n'; local s; for s in $1; do printf '\n#### Scenario: %s\n- **WHEN** x\n' "$s"; done; } > "$R/openspec/changes/g/specs/cap/spec.md"
}
GATES_G="$R/openspec/changes/g/gates.md"
scn_clean() { rm -rf "$R/openspec/specs/cap" "$R/openspec/changes/g/specs" "$R/openspec/changes/g/subs"; rm -f "$GATES_G" "$MEMO"; cp "$WP0" "$R/openspec/workplan.yaml"; }
# 少 scenario 時不歸檔並開 gate（正例）
scn_clean; scn_fx A; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive|git .*worktree remove|git .*branch -D)' "$OPSX_FAKE_LOG")" 0 "少 scenario 不收尾：$(cat "$OPSX_FAKE_LOG")"
assert_file "$GATES_G"
assert_eq "$(grep -c '^## scenario-drop-' "$GATES_G")" 1 "開一個 scenario-drop gate：$(cat "$GATES_G")"
assert_grep '^type: decision$' "$GATES_G"
assert_grep '^status: open$' "$GATES_G"
assert_grep '"R" 少了 scenario "B"' "$GATES_G"
assert_not_grep '^建議:' "$GATES_G"
assert_eq "$(count '^notification show \[demo/g\] ')" 1 "開 gate 那輪通知一次：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep g | grep -q '少了 scenario' || fail "要記 ?? 含少的 scenario：$(cat "$LOG")"
# 下一輪：gate 還開著，不再開、不再通知、照樣不歸檔
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-drop-' "$GATES_G")" 1 "gate 開著不再開：$(cat "$GATES_G")"
assert_eq "$(count '^openspec archive')" 0 "gate 開著不歸檔"
assert_eq "$(count '^notification show \[demo/g\] ')" 0 "第二輪不重送"
# 答「刻意拿掉」：照樣歸檔；答別的（說補回了但 delta 還是少）：不歸檔
# 驗收：specs/archive-scenario-drop-check/spec.md「答別的而 delta 仍少時不歸檔（反例）」「答刻意拿掉時照樣歸檔（正例）」
sed -i '' 's/^status: open$/status: answered/' "$GATES_G"; printf 'answer: 已把少的 scenario 補回 delta，照常歸檔\n' >> "$GATES_G"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^openspec archive')" 0 "答了補回但還少，不歸檔：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'scenario' || fail "答了補回但還少要記 ??：$(cat "$LOG")"
# 答了補回但還少（design D17）：用新 id 再開一題並通知一次，不只寫 log
assert_eq "$(grep -cE '^## scenario-drop-[0-9a-f]+-r2$' "$GATES_G")" 1 "答了仍少要開 -r2：$(cat "$GATES_G")"
assert_eq "$(count '^notification show \[demo/g\] ')" 1 "再開那輪通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^## scenario-drop-' "$GATES_G")" 2 "-r2 開著不再開：$(cat "$GATES_G")"
assert_eq "$(count '^notification show \[demo/g\] ')" 0 "-r2 開著不再通知"
sed -i '' '1,/^answer: /s/^answer: .*/answer: 刻意拿掉：照樣歸檔/' "$GATES_G"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
assert_eq "$(grep -cE '^## scenario-drop-' "$GATES_G")" 2 "答刻意拿掉：照樣歸檔，不開下一輪：$(cat "$GATES_G")"
# 沒少就照常歸檔（反例）
scn_clean; scn_fx "A B"; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
assert_no_file "$GATES_G"
# 讀不了規格時不歸檔（反例）：主規格不見，gate 寫比對沒跑成
scn_clean; scn_fx A; rm -f "$R/openspec/specs/cap/spec.md"; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "讀不了規格不收尾：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^## scenario-check-failed$' "$GATES_G")" 1 "開一個比對沒跑成的 gate：$(cat "$GATES_G")"
assert_grep '比對沒跑成' "$GATES_G"
assert_grep 'openspec/specs/cap/spec.md' "$GATES_G"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-check-failed$' "$GATES_G")" 1 "沒跑成的 gate 不重開"
assert_eq "$(count '^openspec archive')" 0 "還是讀不了就不歸檔"
# 答過了還是讀不了（design D17）：開 -r2
sed -i '' 's/^status: open$/status: answered/' "$GATES_G"; printf 'answer: 修好了\n' >> "$GATES_G"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-check-failed-r2$' "$GATES_G")" 1 "答過仍讀不了要開 -r2：$(cat "$GATES_G")"
# 答「自己跑 /opsx-workflow:archive」後仍讀不了（使用者 2026-12-23 題 6A）：不再開 -r2、不通知，只寫 log
scn_clean; scn_fx A; rm -f "$R/openspec/specs/cap/spec.md"; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
sed -i '' 's/^status: open$/status: answered/' "$GATES_G"; printf 'answer: 自己跑 /opsx-workflow:archive g 收尾\n' >> "$GATES_G"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-check-failed-r2$' "$GATES_G")" 0 "答自己跑 archive 後不開 -r2：$(cat "$GATES_G")"
assert_eq "$(count '^notification show \[demo/g\] ')" 0 "答自己跑 archive 後不通知"
assert_eq "$(count '^openspec archive')" 0 "答自己跑 archive 後協調者也不歸檔"
grep -- '--' "$LOG" | grep g | grep -q '自己跑' || fail "要記一行 log 說等人自己跑 archive：$(cat "$LOG")"
# 少掉的情境清單變了（使用者 2026-12-23 題 3A）：舊題標成被取代、關掉，再開新題（正例）；清單沒變不動舊題（反例在上面「gate 開著不再開」）
scn_clean; scn_fx A; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
scn_fx ""
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-drop-' "$GATES_G")" 2 "清單變了要開新題：$(cat "$GATES_G")"
assert_eq "$(grep -c '^status: open$' "$GATES_G")" 1 "只剩新題開著：$(cat "$GATES_G")"
assert_grep '^answer: 被取代：少掉的情境清單變了，改看 scenario-drop-' "$GATES_G"
assert_eq "$(grep -A3 '^status: open$' "$GATES_G" | grep -c 'scenario "A"')" 1 "開著的是新清單那題：$(cat "$GATES_G")"
assert_eq "$(count '^openspec archive')" 0 "清單變了照樣不歸檔"
# 主規格找不到同名需求（含改名沒寫 RENAMED）另開「需求名稱對不上」那題，不放進少掉的情境那題（使用者 2026-12-23 題 4A）
scn_clean; scn_fx "A B"; printf '\n### Requirement: Q\n\n#### Scenario: X\n- **WHEN** x\n' >> "$R/openspec/changes/g/specs/cap/spec.md"; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^openspec archive')" 0 "名稱對不上不歸檔：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^## scenario-drop-' "$GATES_G")" 0 "名稱對不上不開少掉情境的題：$(cat "$GATES_G")"
assert_eq "$(grep -c '^## scenario-name-' "$GATES_G")" 1 "開一題名稱對不上：$(cat "$GATES_G")"
assert_grep '需求名稱對不上' "$GATES_G"
assert_grep '"Q" 在主規格 cap 找不到' "$GATES_G"
assert_eq "$(count '^notification show \[demo/g\] ')" 1 "開題那輪通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-name-' "$GATES_G")" 1 "開著不再開：$(cat "$GATES_G")"
# 同時少情境又對不上：兩題各開一題（正例）
scn_clean; scn_fx A; printf '\n### Requirement: Q\n\n#### Scenario: X\n- **WHEN** x\n' >> "$R/openspec/changes/g/specs/cap/spec.md"; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-drop-' "$GATES_G")" 1 "少情境照開一題：$(cat "$GATES_G")"
assert_eq "$(grep -c '^## scenario-name-' "$GATES_G")" 1 "名稱對不上另開一題：$(cat "$GATES_G")"
assert_eq "$(grep -A3 '^## scenario-drop-' "$GATES_G" | grep -c '"Q"')" 0 "少情境那題不提 Q：$(cat "$GATES_G")"
# 子殼需求沒抄進主殼 specs/（specs/archive-scenario-drop-check「協調者代收尾前確認子殼都抄進主殼」）：scn_sub 給卡 g 一個子殼 s，ADDED "S"
scn_sub() { mkdir -p "$R/openspec/changes/g/subs/s/specs/cap"; printf '## ADDED Requirements\n\n### Requirement: S\n\n#### Scenario: X\n- **WHEN** x\n' > "$R/openspec/changes/g/subs/s/specs/cap/spec.md"; }
# 沒抄齊時不歸檔並開 gate（正例）
scn_clean; scn_fx "A B"; scn_sub; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "子殼沒抄齊不收尾：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^## scenario-subs-' "$GATES_G")" 1 "開一題 scenario-subs：$(cat "$GATES_G")"
assert_grep '^type: decision$' "$GATES_G"
assert_grep 'subs/s/specs/cap: "S" 沒抄進主殼 specs/cap' "$GATES_G"
assert_grep '刻意不收進主規格：照樣歸檔' "$GATES_G"
# 「還留著」行要從主殼刪掉，選項說補齊或刪掉（design D11）
assert_grep '已把主殼 specs/ 補齊或刪掉，協調者下一輪重新比對' "$GATES_G"
# 漏抄題用自己的風險說法，不寫少情境題的（design D7）
assert_grep '^風險: 沒抄齊就歸檔，子 change 的需求與 scenario 進不了主規格$' "$GATES_G"
assert_not_grep '主規格會少掉 delta 沒寫的 scenario' "$GATES_G"
# 清單變了：舊題用漏抄的說法被取代，只剩新題開著（design D7）
cp "$GATES_G" "$FX/gates-subs.bak"
printf '\n### Requirement: T\n\n#### Scenario: Y\n- **WHEN** y\n' >> "$R/openspec/changes/g/subs/s/specs/cap/spec.md"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-subs-' "$GATES_G")" 2 "清單變了開新題：$(cat "$GATES_G")"
assert_eq "$(grep -c '^status: open$' "$GATES_G")" 1 "只剩新題開著：$(cat "$GATES_G")"
assert_grep '^answer: 被取代：沒抄進主殼的清單變了，改看 scenario-subs-' "$GATES_G"
cp "$FX/gates-subs.bak" "$GATES_G"; scn_sub
# gate 開著、清單沒變時不重開（反例）
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## scenario-subs-' "$GATES_G")" 1 "gate 開著不再開：$(cat "$GATES_G")"
assert_eq "$(count '^openspec archive')" 0 "gate 開著不歸檔"
# 答「補齊或刪掉」、其實還沒抄：不歸檔，開 -r2（反例）
cp "$GATES_G" "$FX/gates-subs.bak"
sed -i '' 's/^status: open$/status: answered/' "$GATES_G"; printf 'answer: 已把主殼 specs/ 補齊或刪掉，協調者下一輪重新比對\n' >> "$GATES_G"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^openspec archive')" 0 "答補齊但沒抄不歸檔：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -cE '^## scenario-subs-[0-9a-f]+-r2$' "$GATES_G")" 1 "答補齊但沒抄要開 -r2：$(cat "$GATES_G")"
cp "$FX/gates-subs.bak" "$GATES_G"
# 答刻意不收後照常歸檔（正例）
sed -i '' 's/^status: open$/status: answered/' "$GATES_G"; printf 'answer: 刻意不收進主規格：照樣歸檔\n' >> "$GATES_G"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
# 都抄齊就照常歸檔（反例）
scn_clean; scn_fx "A B"; scn_sub; printf '\n## ADDED Requirements\n\n### Requirement: S\n\n#### Scenario: X\n- **WHEN** x\n' >> "$R/openspec/changes/g/specs/cap/spec.md"; cards "[$G]"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
assert_no_file "$GATES_G"
# --dry：照樣不歸檔，不寫 gates.md
scn_clean; scn_fx A; cards "[$G]"
round --dry || fail "rc: $(cat "$FX/out")"
assert_not_grep 'DRY openspec archive' "$FX/out"
assert_no_file "$GATES_G"
scn_clean; cards "[$G]"

# --- 收尾：agent 還在就交給它自己 /archive ---
cards "[$(merged g "$(ago 10)" "$D" '"idle"')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive|git .*worktree remove|git .*branch -D)' "$OPSX_FAKE_LOG")" 0 "agent 還在不收尾：$(cat "$OPSX_FAKE_LOG")"
grep '⏳' "$LOG" | grep -q g || fail "要記 ⏳：$(cat "$LOG")"
assert_grep "^opsx late g --repo $R --open-gate\$" "$OPSX_FAKE_LOG"
assert_eq "$(wp_status g)" merged "合併還在寬限內就標 workplan：PR merged"
assert_eq "$(wp_change g)" done "合併還在寬限內就標 workplan：change done"

# --- 已合併的卡每輪標 workplan：已標過不再寫（不跑 opsx late、不重寫檔、不記 log）---
cp "$R/openspec/workplan.yaml" "$FX/wp-marked"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx late g ')" 0 "已標過不跑 opsx late：$(cat "$OPSX_FAKE_LOG")"
cmp -s "$FX/wp-marked" "$R/openspec/workplan.yaml" || fail "已標過 workplan 內容不變"
grep -q 'ok   workplan' "$LOG" && fail "已標過不記 workplan 的 ok 行：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 已合併的卡每輪標 workplan：opsx late 退出 1 或 2 不標，也不送 archive（這輪剛開的 late gate 不在 collect 的 open_gates 裡）---
printf '{"demo/g":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' > "$DISP"
rm -f "$MEMO"
OPSX_TEST_LATE_RC=1 OPSX_TEST_LATE_OUT="$LATE" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(wp_status g)" pending "late 退出 1 不標 workplan"
assert_eq "$(count '/opsx-workflow:archive')" 0 "late 退出 1 不送 archive：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(memo_get _archive_sent demo/g)" "" "late 退出 1 不記送過 archive"
grep '??' "$LOG" | grep -q g || fail "late 退出 1 要記 ??：$(cat "$LOG")"
rm -f "$MEMO"
OPSX_TEST_LATE_RC=2 OPSX_TEST_LATE_OUT="" OPSX_TEST_LATE_ERR="opsx late: 查不出來" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(wp_status g)" pending "late 退出 2 不標 workplan"
assert_eq "$(count '/opsx-workflow:archive')" 0 "late 退出 2 不送 archive：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q g || fail "late 退出 2 要記 ??：$(cat "$LOG")"
rm -f "$MEMO"

# --- 已合併的卡每輪標 workplan：--dry 不改檔 ---
round --dry || fail "rc: $(cat "$FX/out")"
assert_eq "$(wp_status g)" pending "dry 不改 workplan"
cat "$LOG" "$FX/out" | grep -q 'DRY workplan' || fail "dry 要記 DRY workplan：$(cat "$LOG" "$FX/out")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 寬限內送 archive：agent idle 或 done、沒有 open gate、autopilot，送一次 /opsx-workflow:archive，記 memo，不收尾 ---
archives() { count '^agent prompt g /opsx-workflow:archive g$'; }
DISP_AUTO='{"demo/g":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}'
for st in idle done; do
  printf '%s' "$DISP_AUTO" > "$DISP"; rm -f "$MEMO"; M10="$(ago 10)"
  cards "[$(merged g "$M10" "$D" "\"$st\"")]"
  round || fail "$st rc: $(cat "$FX/out")"
  assert_eq "$(archives)" 1 "$st 要送一次 archive：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(memo_get _archive_sent demo/g)" "$M10" "$st 送過要記 memo 的 merged_at"
  assert_eq "$(grep -cE '^(opsx stop|openspec archive|git .*worktree remove|git .*branch -D)' "$OPSX_FAKE_LOG")" 0 "$st 送 archive 不是收尾：$(cat "$OPSX_FAKE_LOG")"
  grep '⏳' "$LOG" | grep -q demo/g || fail "$st 送完照舊記 ⏳：$(cat "$LOG")"
  # 同一張卡只送一次
  round || fail "$st 第二輪 rc: $(cat "$FX/out")"
  assert_eq "$(archives)" 0 "$st 第二輪不再送：$(cat "$OPSX_FAKE_LOG")"
done
# 卡不在已合併清單了（歸檔了），memo 的 key 清掉
cards '[]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _archive_sent demo/g)" "" "歸檔後 _archive_sent 不留 demo/g：$(cat "$MEMO")"
# 同一條分支重新合併（merged_at 不同）算新的一次，再送一次
printf '%s' "$DISP_AUTO" > "$DISP"; rm -f "$MEMO"
cards "[$(merged g "$(ago 20)" "$D" '"idle"')]"
round || fail "rc: $(cat "$FX/out")"
M5="$(ago 5)"
cards "[$(merged g "$M5" "$D" '"idle"')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(archives)" 1 "重新合併要再送一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(memo_get _archive_sent demo/g)" "$M5" "重新合併記新的 merged_at"

# --- 寬限內不送 archive：共用 pane 的 session 成員、fan-out 子卡，合併後停在等背景 subagent 的卡；合併前的舊停住紀錄不擋 ---
for c in session fanout bg-after bg-before; do
  rm -f "$MEMO"; card="$(merged g "$(ago 10)" "$D" '"idle"')"
  case $c in
    session) printf '{"demo/g":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m","feature":"F","via":"@F"}}' > "$DISP" ;;
    fanout) printf '{"demo/g":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m","via":"p","herdr_name":"p"}}' > "$DISP" ;;
    bg-after) printf '%s' "$DISP_AUTO" > "$DISP"; card="$(printf '%s' "$card" | sed 's/^{/{"stopped":{"reason":"等背景 subagent（reflect）","at":"'"$(ago 5)"'"},/')" ;;
    bg-before) printf '%s' "$DISP_AUTO" > "$DISP"; card="$(printf '%s' "$card" | sed 's/^{/{"stopped":{"reason":"等背景 subagent（apply）","at":"'"$(ago 15)"'"},/')" ;;
  esac
  cards "[$card]"
  round || fail "$c rc: $(cat "$FX/out")"
  want=0; [ "$c" = bg-before ] && want=1
  assert_eq "$(count '/opsx-workflow:archive')" "$want" "$c 送 archive 的次數：$(cat "$OPSX_FAKE_LOG")"
  grep '⏳' "$LOG" | grep -q demo/g || fail "$c 要記 ⏳：$(cat "$LOG")"
done

# --- 寬限內不送 archive：working、blocked、interactive、有 open gate、dispatch 已 stopped ---
for c in working blocked interactive gate stopped; do
  printf '%s' "$DISP_AUTO" > "$DISP"; rm -f "$MEMO"; st=idle
  case $c in
    working|blocked) st=$c ;;
    interactive|stopped) printf '{"demo/g":{"mode":"%s","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' "$c" > "$DISP" ;;
  esac
  card="$(merged g "$(ago 10)" "$D" "\"$st\"")"
  [ "$c" = gate ] && card="$(printf '%s' "$card" | sed 's/^{/{"open_gates":[{"id":"g9","opened_at":null}],/')"
  cards "[$card]"
  round || fail "$c rc: $(cat "$FX/out")"
  assert_eq "$(count '/opsx-workflow:archive')" 0 "$c 不送 archive：$(cat "$OPSX_FAKE_LOG")"
  grep '⏳' "$LOG" | grep -q demo/g || fail "$c 要記 ⏳：$(cat "$LOG")"
done

# --- 寬限內送 archive 失敗：記 ?? 帶錯誤、不記 memo，下一輪再送 ---
printf '%s' "$DISP_AUTO" > "$DISP"; rm -f "$MEMO"
cards "[$(merged g "$(ago 10)" "$D" '"idle"')]"
printf 'agent_not_found\n' > "$FX/perr"
OPSX_TEST_PROMPT_ERR="$FX/perr" round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep demo/g | grep -q agent_not_found || fail "送失敗要記 ?? 帶錯誤：$(cat "$LOG")"
assert_eq "$(memo_get _archive_sent demo/g)" "" "送失敗不記 memo"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(archives)" 1 "送失敗下一輪再送：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- 收尾：drive 死了但 agent 還在（可能正在 /archive）不收尾 ---
sleep 0 & dead=$!; wait "$dead"
cards "[$(merged g "$(ago 10)" '{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$dead"'}' '"working"')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "drive 死了不等於 agent 不在：$(cat "$OPSX_FAKE_LOG")"

# --- 收尾：合併超過 30 分鐘、agent 在忙，只記 ?? ---
cards "[$(merged g "$(ago 40)" "$D" '"working"')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'openspec archive')" 0
grep '??' "$LOG" | grep -q g || fail "超過 30 分鐘記 ??：$(cat "$LOG")"

# --- 收尾：網頁上合併、agent idle 超過 30 分鐘，沒人會 /archive，coordinator 收 ---
printf '{"demo/g":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' > "$DISP"
cards "[$(merged g "$(ago 40)" "$D" '"idle"')]"
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "opsx stop g --repo $R --by coordinate
openspec archive g -y" "idle 超過 30 分鐘要 stop 再收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/g' && fail "idle 收尾不該記 ??：$(cat "$LOG")"
assert_eq "$(count '/opsx-workflow:archive')" 0 "過了寬限 idle 不送 archive：$(cat "$OPSX_FAKE_LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：idle 超過 30 分鐘，但卡上有 open gate（在等人回）或是互動模式（人暫時離開），不收尾、記 ?? ---
cards "[$(merged g "$(ago 40)" "$D" '"idle"' | sed 's/^{/{"open_gates":[{"id":"g9","opened_at":null}],/')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "有 open gate 不收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q g || fail "有 open gate 要記 ??：$(cat "$LOG")"
assert_eq "$(wp_status g)" merged "有 open gate 的已合併卡照樣標 workplan"
cp "$WP0" "$R/openspec/workplan.yaml"
printf '{"demo/g":{"mode":"interactive","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' > "$DISP"
cards "[$(merged g "$(ago 40)" "$D" '"idle"')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "互動模式不收尾：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(wp_status g)" merged "interactive 的已合併卡照樣標 workplan"
grep '??' "$LOG" | grep -q demo/g || fail "interactive 的已合併卡要記 ??：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：done 是跑完一輪、pane 沒人看過，超過 30 分鐘和 idle 一樣收；blocked 在等人回權限提示，不收 ---
printf '{"demo/g":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' > "$DISP"
cards "[$(merged g "$(ago 40)" "$D" '"done"')]"
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "opsx stop g --repo $R --by coordinate
openspec archive g -y" "done 超過 30 分鐘要 stop 再收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/g' && fail "done 收尾不該記 ??：$(cat "$LOG")"
assert_eq "$(count '/opsx-workflow:archive')" 0 "過了寬限 done 不送 archive：$(cat "$OPSX_FAKE_LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"
cards "[$(merged g "$(ago 40)" "$D" '"blocked"')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "blocked 不收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'agent 是 blocked' || fail "blocked 要記 ??：$(cat "$LOG")"
cards "[$(merged g "$(ago 40)" "$D" '"done"' | sed 's/^{/{"open_gates":[{"id":"g9","opened_at":null}],/')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "done 但有 open gate 不收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'agent 是 done' || fail "done 有 open gate 要記 ??：$(cat "$LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 已合併、還沒歸檔的卡上的代跑題照送一次（Stop 檢查為它擋停）；判斷題交一次性 claude、留給人的題不送 ---
printf '{"demo/g":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' > "$DISP"
asked() { merged g "$(ago 10)" "$D" '"idle"' | sed 's/^{/{"open_gates":[{"id":"g7","opened_at":null}],"waiting":{"type":"'"$1"'","needs":'"$2"',"by":'"$3"',"waits_on":null,"gate_id":"g7","question":"範圍要不要收窄？","recommended":"A。收窄","options":["A。收窄","B"]},/'; }
for c in judge run human; do
  rm -f "$MEMO"
  case $c in
    judge) cards "[$(asked 等待決定 null null)]"; want='^(channel t1|notification show) \[demo/g\] gate g7 '; n=0 ;;
    run) cards "[$(asked 等待決定 '"run"' '"coordinator"')]"; want='^channel t1 \[demo/g\] gate g7 '; n=1 ;;
    human) cards "[$(asked 等待授權 null null)]"; want='^channel t1 \[demo/g\] gate g7 '; n=0 ;;
  esac
  OPSX_TEST_COORDINATOR_UP=1 round || fail "$c rc: $(cat "$FX/out")"
  assert_eq "$(count "$want")" "$n" "已合併卡的 $c 題：$(cat "$OPSX_FAKE_LOG")"
  OPSX_TEST_COORDINATOR_UP=1 round || fail "$c 第二輪 rc: $(cat "$FX/out")"
  assert_eq "$(count "$want")" 0 "已合併卡的 $c 題不重送：$(cat "$OPSX_FAKE_LOG")"
done
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 合併後等人的卡通知一次：過了寬限、agent idle 或 done、因為 open gate 或 interactive 不收尾 ---
waitn() { count '^(channel t1|notification show) \[demo/g\] 合併後等人收尾'; }
gated() { merged g "$1" "$D" "\"$2\"" | sed 's/^{/{"open_gates":[{"id":"g9","opened_at":null}],/'; }
rm -f "$MEMO"; M40="$(ago 40)"
cards "[$(gated "$M40" done)]"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "等人的卡不收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/g' || fail "等人的卡照舊記 ??：$(cat "$LOG")"
assert_eq "$(count '^channel t1 \[demo/g\] 合併後等人收尾')" 1 "協調者收到一則：$(cat "$OPSX_FAKE_LOG")"
grep '^channel t1 \[demo/g\] 合併後等人收尾' "$OPSX_FAKE_LOG" | grep -q '合併後等人收尾.*demo/g.*open gate' || fail "內文要寫卡名與 open gate：$(cat "$OPSX_FAKE_LOG")"
grep '^channel t1 \[demo/g\] 合併後等人收尾' "$OPSX_FAKE_LOG" | grep -q '40 分鐘' || fail "內文要寫合併幾分鐘：$(cat "$OPSX_FAKE_LOG")"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep -q 'demo/g' || fail "下一輪照舊記 ??：$(cat "$LOG")"
assert_eq "$(waitn)" 0 "同一張卡不重複通知：$(cat "$OPSX_FAKE_LOG")"
# 合併後誰收到通知（Scenario Outline）：協調者不在，退成桌面通知
rm -f "$MEMO"; cards "[$(merged g "$(ago 40)" "$D" '"idle"')]"
printf '{"demo/g":{"mode":"interactive","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show \[demo/g\] 合併後等人收尾.*interactive')" 1 "idle、interactive 送一則，內文含 interactive：$(cat "$OPSX_FAKE_LOG")"
printf '{"demo/g":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' > "$DISP"
rm -f "$MEMO"; cards "[$(gated "$(ago 40)" done)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show \[demo/g\] 合併後等人收尾.*open gate')" 1 "done、open gate 送一則，內文含 open gate：$(cat "$OPSX_FAKE_LOG")"
for row in "10 done" "40 blocked"; do
  rm -f "$MEMO"; cards "[$(gated "$(ago "${row% *}")" "${row#* }")]"
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(waitn)" 0 "合併 ${row% *} 分鐘、agent ${row#* }、有 open gate 不送：$(cat "$OPSX_FAKE_LOG")"
done
# 合併後一直 working：有沒有 open gate 都送一則，內文寫 working；同一次合併不重送；寬限內不送
rm -f "$MEMO"; cards "[$(gated "$(ago 40)" working)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show \[demo/g\] 合併後等人收尾.*working')" 1 "working、有 open gate 送一則，內文含 working：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; M40="$(ago 40)"; cards "[$(merged g "$M40" "$D" '"working"')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive)' "$OPSX_FAKE_LOG")" 0 "working 的卡不收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/g' || fail "working 的卡照舊記 ??：$(cat "$LOG")"
assert_eq "$(count '^notification show \[demo/g\] 合併後等人收尾.*demo/g.*working')" 1 "working、沒 open gate、autopilot 送一則，內文含卡名與 working：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(waitn)" 0 "working 的同一次合併不重複通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; cards "[$(merged g "$(ago 10)" "$D" '"working"')]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(waitn)" 0 "working 也要過寬限才送：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; cards "[$(merged g "$(ago 40)" "$D" '"done"')]"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive g -y$' "$OPSX_FAKE_LOG"
assert_eq "$(waitn)" 0 "沒有 open gate、autopilot 照舊收尾、不送：$(cat "$OPSX_FAKE_LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"; rm -f "$MEMO"

# --- 收尾：沒派過的卡（dispatch.json 沒有）不收尾，留給人 ---
rm -f "$DISP"
cards "[$(merged g 2026-11-07T12:00:00Z null null)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop|openspec archive|git .*worktree remove|git .*branch -D)' "$OPSX_FAKE_LOG")" 0 "沒派過不收尾：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/g' || fail "要記 ??：$(cat "$LOG")"
assert_eq "$(wp_status g)" merged "沒派過的已合併卡標 workplan"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：沒派過的卡，log 帶上 depends-on 它、還沒合的 PR（那一輪標 workplan 之前算） ---
cards "[$(merged p 2026-11-07T12:00:00Z null null)]"
round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep 'demo/p' | grep -q 'd-pr' || fail "要記 ?? 並帶上在等它的 d-pr：$(cat "$LOG")"
assert_eq "$(wp_status p)" merged "沒派過的已合併卡標 workplan"
cp "$WP0" "$R/openspec/workplan.yaml"

# --- 收尾：一個 PR 兩個 change，只收了一個，PR 不標 merged、依賴它的不派 ---
mkcard ca cb af
printf '{"demo/ca":{"mode":"stopped","agent":"claude","pane":"w1:p5","drive_pid":null,"branch":"feat/core/m"}}' > "$DISP"
cards "[$(merged ca 2026-11-07T12:00:00Z null null),{\"slug\":\"af\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(wp_change ca)" done "收尾的 change 標 done"
assert_eq "$(wp_status core)" in-progress "cb 還沒 done，PR 不標 merged"
assert_eq "$(count '^opsx dispatch af')" 0 "core 沒 merged，依賴它的不派：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^openspec archive ca -y$' "$OPSX_FAKE_LOG"
cp "$WP0" "$R/openspec/workplan.yaml"; rm -f "$MEMO"

# --- 收尾：兄弟 change 還沒 propose（目錄不在、archive 也沒有），PR 不標 merged ---
rm -rf "$R/openspec/changes/cb"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(wp_change cb)" pending "沒 propose 的兄弟不算 done"
assert_eq "$(wp_status core)" in-progress "沒 propose 的兄弟還在，PR 不標 merged"
assert_eq "$(count '^opsx dispatch af')" 0 "core 沒 merged，依賴它的不派：$(cat "$OPSX_FAKE_LOG")"
cp "$WP0" "$R/openspec/workplan.yaml"; rm -f "$MEMO"

# --- 收尾：archive 裡只有名字以 -cb 結尾的別的 change，沒 propose 的 cb 不算已歸檔 ---
mkdir -p "$R/openspec/changes/archive/2026-11-07-ca-cb"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(wp_change cb)" pending "別的 change 的歸檔不算 cb 已歸檔"
assert_eq "$(wp_status core)" in-progress "別的 change 的歸檔不讓 PR 標 merged"
assert_eq "$(count '^opsx dispatch af')" 0 "core 沒 merged，依賴它的不派：$(cat "$OPSX_FAKE_LOG")"
rm -rf "$R/openspec/changes/archive/2026-11-07-ca-cb"
cp "$WP0" "$R/openspec/workplan.yaml"; rm -f "$MEMO"

# --- 收尾：兄弟 change 已歸檔（drop 或手動 archive）、workplan 沒更新，PR 照樣標 merged、依賴它的同輪派出 ---
mkdir -p "$R/openspec/changes/archive/2026-11-07-cb"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(wp_change ca)" done "收尾的 change 標 done"
assert_eq "$(wp_change cb)" done "已歸檔的兄弟一起標 done"
assert_eq "$(wp_status core)" merged "兄弟都 done，PR 標 merged"
assert_grep "^opsx dispatch af --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
grep -q 'cb' "$LOG" || fail "log 要點名因已歸檔補標的 cb：$(cat "$LOG")"
rm -rf "$R/openspec/changes/archive/2026-11-07-cb"
cp "$WP0" "$R/openspec/workplan.yaml"; rm -f "$DISP" "$MEMO"

# --- 收尾：依賴它的卡同一輪派出（PR 名跟 change 名不同） ---
mkcard p
printf '{"demo/p":{"mode":"stopped","agent":"claude","pane":"w1:p4","drive_pid":null,"branch":"feat/p/m"}}' > "$DISP"
cards "[$(merged p 2026-11-07T12:00:00Z null null),{\"slug\":\"d\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch d --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
cp "$WP0" "$R/openspec/workplan.yaml"
rm -f "$MEMO" "$DISP"

# --- 已合併的卡每輪標 workplan：agent 還在（寬限內），依賴它的卡同一輪派出 ---
printf '{"demo/p":{"mode":"autopilot","agent":"claude","pane":"w1:p4","drive_pid":null,"branch":"feat/p/m"}}' > "$DISP"
cards "[$(merged p "$(ago 10)" "$D" '"idle"'),{\"slug\":\"d\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^(opsx stop p|openspec archive)' "$OPSX_FAKE_LOG")" 0 "agent 還在不收尾：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^opsx dispatch d --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
cp "$WP0" "$R/openspec/workplan.yaml"
rm -f "$MEMO" "$DISP"

# --- 已合併的卡每輪標 workplan：PR 還有沒 done 的兄弟 change 時只標這張，第二輪不再寫 ---
printf '{"demo/ca":{"mode":"autopilot","agent":"claude","pane":"w1:p5","drive_pid":null,"branch":"feat/core/m"}}' > "$DISP"
cards "[$(merged ca "$(ago 10)" "$D" '"idle"'),{\"slug\":\"af\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(wp_change ca)" done "寬限內也標 change done"
assert_eq "$(wp_status core)" in-progress "cb 還沒 done，PR 不標 merged"
assert_eq "$(count '^opsx dispatch af')" 0 "core 沒 merged，依賴它的不派：$(cat "$OPSX_FAKE_LOG")"
cp "$R/openspec/workplan.yaml" "$FX/wp-marked"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx late ca ')" 0 "這張已標過不跑 opsx late：$(cat "$OPSX_FAKE_LOG")"
cmp -s "$FX/wp-marked" "$R/openspec/workplan.yaml" || fail "這張已標過 workplan 內容不變"
cp "$WP0" "$R/openspec/workplan.yaml"
rm -f "$MEMO" "$DISP"

# --- 授權題、沒有建議的題不代答，只記 ?? 並通知（gate-rule：不該代答的 gate 不代答） ---
mkcard a1
sweep() { # <gate id> <waiting 的其餘欄位 JSON 片段>
  : > "$OPSX_FAKE_LOG"; : > "$LOG"; rm -f "$MEMO"
  cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"gate_id":"'"$1"'",'"$2"'}}]'
  round || fail "$1 rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx answer')" 0 "$1 不代答：$(cat "$OPSX_FAKE_LOG")"
  grep '??' "$LOG" | grep a1 | grep -q "$1" || fail "$1 要記 ?? 與 gate id：$(cat "$LOG")"
  assert_eq "$(count '^notification show')" 1 "$1 要通知一次：$(cat "$OPSX_FAKE_LOG")"
}
sweep g1 '"type":"等待授權","action":"push","question":"要 push","recommended":null,"options":["這次"]'
sweep g2 '"type":"等待授權","action":"run-tests","question":"要跑測試","recommended":null,"options":["拒絕"]'
sweep g7 '"type":"等待決定","question":"選哪個","recommended":null,"options":["甲","乙"]'
sweep g9 '"type":"等待決定","question":"下一步？","recommended":"部署到 host-a","options":["部署到 host-a"]'
grep '??' "$LOG" | grep -q '是部署／CI／secrets、花錢或對外的決定' || fail "level3 的 ?? 行要寫明理由：$(cat "$LOG")"
assert_grep '^notification show \[demo/a1\] gate g9 是部署／CI／secrets、花錢或對外的決定' "$OPSX_FAKE_LOG"
# 有建議的決定題交協調者 session 判斷：coordinate 不答，記一行並通知協調者一次
answered() { # <gate id> <waiting 的其餘欄位 JSON 片段> <建議>
  : > "$OPSX_FAKE_LOG"; : > "$LOG"; rm -f "$MEMO"
  cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"gate_id":"'"$1"'",'"$2"'}}]'
  round || fail "$1 rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx answer')" 0 "$1 交協調者判斷，coordinate 不答：$(cat "$OPSX_FAKE_LOG")"
  grep 'demo/a1' "$LOG" | grep "gate $1 " | grep -q '交協調者判斷' || fail "$1 要記一行交協調者判斷：$(cat "$LOG")"
  # 判斷題交一次性 claude（one-shot-judge-wake），不經頻道也不發桌面通知
  assert_eq "$(count "^notification show \\[demo/a1\\] gate $1 ")" 0 "$1 不通知：$(cat "$OPSX_FAKE_LOG")"
}
answered g3 '"type":"等待決定","question":"選哪個","recommended":"用 A","options":["用 A","B"]' '用 A'
answered g4 '"type":"等待決定","question":"這要真機跑一次嗎","recommended":"跑","options":["跑","不跑"]' '跑'
answered g6 '"type":"等待決定","question":"可以 push 嗎","recommended":"用 A","options":["用 A"]' '用 A'
answered orca-allow-scope '"type":"等待決定","question":"範圍要不要收窄？","recommended":"A。收窄","options":["A","B","C"]' 'A。收窄'
answered split '"type":"等待決定","question":"照這個拆法建殼、寫 workplan？","recommended":"照這個拆法","options":["照這個拆法"]' '照這個拆法'
# 拆卡的派卡題有建議也不代答；一般決定題照舊代答（gaterule-merge-heading）
sweep dispatch-x '"type":"等待決定","question":"要派 x 嗎","recommended":"從看板派 x","options":["從看板派 x (Recommended)","先不派"]'
grep '??' "$LOG" | grep -q '派卡' || fail "dispatch 的 ?? 行要寫明是派卡題：$(cat "$LOG")"
answered pick-1 '"type":"等待決定","question":"說明要不要改","recommended":"照 B","options":["A 改說明","B 不改"]' '照 B'
rm -f "$MEMO"

# --- 答 gate：合併的授權題不代答（合併永遠由人按，D3） ---
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待授權","gate_id":"g8","action":"merge","question":"要合併","recommended":null,"options":["這次"]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "合併的授權題不代答：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep a1 | grep -q g8 || fail "合併授權題要記 ??：$(cat "$LOG")"

# --- 答 gate：要人動手的不代答 ---
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"g5","question":"這段怎麼驗","recommended":"你在 sandbox 外跑","options":["你在 sandbox 外跑","略過"]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "要人動手的不代答"
grep '??' "$LOG" | grep a1 | grep -q g5 || fail "要記 ?? 與 gate id：$(cat "$LOG")"

# --- 沒有建議的通知標題（gate-rule：沒有建議的通知標題）：opsx 的題只有選項、選項含「錄」 ---
rm -f "$MEMO"
cards '[{"repo":"opsx-workflow","slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"g7","question":"要不要寫 log","recommended":null,"options":["加記錄","不加"]}}]'
jq --arg r "$R" '.repo_paths["opsx-workflow"] = $r' "$OPSX_TEST_COLLECT_JSON" > "$FX/ow-collect.json"; mv "$FX/ow-collect.json" "$OPSX_TEST_COLLECT_JSON"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "沒有建議不代答：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep g7 | grep -q '沒有建議' || fail "?? 行要寫沒有建議：$(cat "$LOG")"
grep g7 "$LOG" | grep -qE '要人動手|沒有選項也沒有建議' && fail "沒有建議的題不能寫成要人動手或沒有選項：$(cat "$LOG")"
assert_eq "$(count '^notification show')" 1 "沒有建議要通知一次：$(cat "$OPSX_FAKE_LOG")"
grep '^notification show' "$OPSX_FAKE_LOG" | grep -q '沒有建議' || fail "通知標題要寫沒有建議：$(cat "$OPSX_FAKE_LOG")"
grep '^notification show' "$OPSX_FAKE_LOG" | grep -qE '要你動手|沒有選項也沒有建議' && fail "通知標題不能寫要你動手或沒有選項：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- 答 gate：授權題的 action 或題目跟合併有關就不代答（action 不一定剛好寫成 merge） ---
for a in 'mr-merge|forge 回 405，要授權重試嗎' 'external|用 GitLab API 合併 MR !7'; do
  cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待授權","gate_id":"gx","action":"'"${a%%|*}"'","question":"'"${a#*|}"'","recommended":null,"options":["這次"]}}]'
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx answer')" 0 "跟合併有關的授權題不代答（${a}）：$(cat "$OPSX_FAKE_LOG")"
  grep '??' "$LOG" | grep a1 | grep -q gx || fail "要記 ?? 與 gate id（${a}）：$(cat "$LOG")"
done

# --- 答 gate：合併類決定題不代答（merge 永遠人：授權綁 sha，代答「重試合併」等於替人決定） ---
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"gm","question":"要不要合併這個 PR？","recommended":"合併","options":["合併","停"]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "合併類決定題不代答：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep a1 | grep -q gm || fail "合併類決定題要記 ?? 與 gate id：$(cat "$LOG")"
# 沒有 MR 錨點的合併字不算 MR 合併（gate-rule「講的是 MR 合併」），交協調者判斷；真的合併仍由授權閘門擋、由人在板上按
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"gm","question":"forge 拒絕合併（pipeline 紅），要怎麼做？","recommended":"重跑 pipeline 後重試合併","options":["重跑 pipeline 後重試合併","停"]}}]'
rm -f "$MEMO"; : > "$LOG"; round || fail "rc: $(cat "$FX/out")"
grep 'gate gm ' "$LOG" | grep -q '交協調者判斷' || fail "沒有 MR 錨點的合併字交協調者判斷：$(cat "$LOG")"
# 合併字加授權字（授權、允許、ready）是在問要不要合併，交人（派工指示「合併仍交人」）
for q in '要授權合併嗎？|允許' 'Ready to merge?|yes'; do
  cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"gm","question":"'"${q%%|*}"'","recommended":"'"${q#*|}"'","options":["'"${q#*|}"'","停"]}}]'
  rm -f "$MEMO"; round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx answer')" 0 "合併字加授權字不代答（${q%%|*}）：$(cat "$OPSX_FAKE_LOG")"
  grep '??' "$LOG" | grep a1 | grep -q gm || fail "合併字加授權字要記 ?? 與 gate id（${q%%|*}）：$(cat "$LOG")"
done
rm -f "$MEMO"

# --- 答 gate：沒派出去的不答 ---
cards '[{"slug":"a1","section":"待處理","dispatch":null,"waiting":{"type":"等待授權","gate_id":"g1","action":"push","question":"要 push","recommended":null,"options":["這次"]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "沒派出去的不答"

# --- type 不明、needs: run 的 gate 不代答（gate-type-normalize）：答案會變成指令原文或寫進不明的 gate ---
: > "$OPSX_FAKE_LOG"; : > "$LOG"
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"type 不明","needs":null,"gate_id":"gu","question":"沒寫 type","recommended":"照做","options":[]}}]'
round || fail "type 不明 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "type 不明不代答：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'gu' || fail "type 不明要記 ?? 給人看：$(cat "$LOG")"
assert_grep '^notification show \[demo/a1\] gate gu ' "$OPSX_FAKE_LOG"
assert_eq "$(count '^notification show')" 1 "type 不明的 gate 第一輪通知一次：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _notified demo/a1/gate/gu)" ] || fail "_notified 要有 demo/a1/gate/gu：$(cat "$MEMO")"
round || fail "type 不明第二輪 rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "type 不明的 gate 第二輪不重送：$(cat "$OPSX_FAKE_LOG")"
: > "$OPSX_FAKE_LOG"; : > "$LOG"
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","needs":"run","gate_id":"gr","question":"跑一下","recommended":"ls -la /tmp","options":[]}}]'
round || fail "needs run rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "needs: run 不代答：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'gr' || fail "needs: run 要記 ?? 給人看：$(cat "$LOG")"
assert_grep '^notification show \[demo/a1\] gate gr ' "$OPSX_FAKE_LOG"
assert_eq "$(count '^notification show')" 1 "needs: run 的 gate 第一輪通知一次：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _notified demo/a1/gate/gr)" ] || fail "_notified 要有 demo/a1/gate/gr：$(cat "$MEMO")"
round || fail "needs run 第二輪 rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "needs: run 的 gate 第二輪不重送：$(cat "$OPSX_FAKE_LOG")"
: > "$OPSX_FAKE_LOG"; : > "$LOG"
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待授權","needs":"run","action":"external","gate_id":"ga","question":"要跑 chmod","recommended":"sudo chmod 755 x","options":["這次"]}}]'
round || fail "approval + needs run rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "approval + needs: run 也不代答（指令沒人跑，不能回允許）：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'ga' || fail "approval + needs: run 要記 ?? 給人看：$(cat "$LOG")"
# needs: run 且 by: coordinator：交協調者 session 代跑，coordinate 只通知，不答、不跑建議（coordinator-run-owned）
for wj in '"type":"等待決定","action":null,"gate_id":"gc1","question":"跑一下","recommended":"chmod +x hooks/reload.sh"' \
          '"type":"等待授權","action":"push","gate_id":"gc2","question":"push？","recommended":"chmod +x hooks/reload.sh"'; do
  : > "$OPSX_FAKE_LOG"; : > "$LOG"
  cards '[{"slug":"a1","section":"進行中","dispatch":'"$D"',"agent_status":"idle","waiting":{'"$wj"',"needs":"run","by":"coordinator","options":[]}}]'
  round || fail "代跑 rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx answer')" 0 "代跑題不代答：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count 'chmod')" 0 "coordinate 不自己跑建議：$(cat "$OPSX_FAKE_LOG")"
  assert_grep ' -- demo/a1 gate gc[12] 交協調者代跑' "$LOG"
  assert_eq "$(grep -c '?? demo/a1 gate gc[12]' "$LOG")" 0 "代跑題不記 ??：$(cat "$LOG")"
  # 協調者不在，代跑題不各發桌面通知：斷線通知一次帶待辦件數（coordinator-reachability）
  assert_eq "$(count '^notification show')" 0 "代跑題送不到不發桌面：$(cat "$OPSX_FAKE_LOG")"
  assert_not_grep 'demo/a1/gate/gc' "$MEMO"
done
# 白名單形狀的代跑題由 coordinate 在卡的 worktree 跑、跑完作答；不在白名單的照舊不答（coordinate-runs-mechanical-gates）
mkdir -p "$FX/wt-a1" "$FX/pnpmbin"
printf '#!/usr/bin/env bash\necho "Tests  1 passed (1)"\n' > "$FX/pnpmbin/pnpm"; chmod +x "$FX/pnpmbin/pnpm"
printf '{"demo/a1":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"worktree":"%s"}}' "$FX/wt-a1" > "$DISP"
# run_gate_a1 <gate id> <建議>
run_gate_a1() {
  printf '## %s\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑一下\n建議: %s\n' "$1" "$2" > "$R/openspec/changes/a1/gates.md"
  cards '[{"slug":"a1","section":"進行中","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","action":null,"gate_id":"'"$1"'","question":"跑一下","recommended":"'"$2"'","needs":"run","by":"coordinator","options":[]}}]'
  PATH="$FX/pnpmbin:$PATH" OPSX_TEST_REAL="answer vitest-queue" round || fail "$1 rc: $(cat "$FX/out")"
}
run_gate_a1 gw "pnpm vitest run a.test.ts"
n=0; until grep -q '^opsx answer a1 --gate gw ' "$OPSX_FAKE_LOG" || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done
assert_eq "$(count '^opsx answer a1 --gate gw ')" 1 "白名單代跑題跑完作答一次：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^opsx answer a1 --gate gw --repo .* -- 協調者代跑：pnpm vitest run a.test.ts → exit 0' "$OPSX_FAKE_LOG"
assert_eq "$(count '^notification show')" 0 "白名單代跑題不通知：$(cat "$OPSX_FAKE_LOG")"
run_gate_a1 g9 "git push gitlab HEAD"
sleep 0.5
assert_eq "$(count '^opsx answer')" 0 "不在白名單的代跑題不作答：$(cat "$OPSX_FAKE_LOG")"
assert_grep ' -- demo/a1 gate g9 交協調者代跑' "$LOG"
rm -f "$DISP" "$R/openspec/changes/a1/gates.md"

# --- 答 gate：drive 與 Stop hook 寫的卡住 gate 只通知，不把「建議」或選項送進 pane ---
for gid in "drive-review-1" "卡在接 /apply #1" "卡在接 /review"; do
  : > "$OPSX_FAKE_LOG"; : > "$LOG"
  cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","needs":null,"gate_id":"'"$gid"'","question":"卡住了","recommended":"先看 pane 再回","options":["重做一次 (Recommended)","停在這裡"]}}]'
  round || fail "${gid} rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx answer')" 0 "${gid} 不代答：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^agent prompt a1 ')" 0 "${gid} 沒有任何字送進 pane：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^notification show')" 1 "${gid} 通知一次：$(cat "$OPSX_FAKE_LOG")"
  round || fail "${gid} 第二輪 rc: $(cat "$FX/out")"
  assert_eq "$(count '^notification show')" 0 "${gid} 第二輪不重送：$(cat "$OPSX_FAKE_LOG")"
done

# --- 答 gate：終端機等待輸入只記 ?? ---
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"blocked","waiting":{"type":"終端機等待輸入","gate_id":null,"question":"agent 在終端機等輸入","recommended":"開啟 pane","options":["開啟 pane"]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0; grep '??' "$LOG" | grep -q a1 || fail "終端機等輸入記 ??"
rm -f "$MEMO"

# --- 沒有 waits-on：建議寫了「合併後」也不當等別張卡，不停 pane、交協調者判斷（coordinate-split-park） ---
mkcard p1
: > "$OPSX_FAKE_LOG"; : > "$LOG"
cards '[{"slug":"p1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","needs":null,"waits_on":null,"gate_id":"split","question":"照這個拆法建殼、寫 workplan？","recommended":"照這個拆法，forge session 等 grant-gate-levels 合併後再開","options":["照這個拆法","不拆"]}}]'
round || fail "split rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "沒有 waits-on 不停 pane：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx answer')" 0 "有建議的 split gate coordinate 不答：$(cat "$OPSX_FAKE_LOG")"
grep 'gate split ' "$LOG" | grep -q '交協調者判斷' || fail "有建議的 split gate 交協調者判斷：$(cat "$LOG")"
assert_eq "$(memo_get _parked demo/p1)" "" "split gate 不記 parked：$(cat "$MEMO")"
rm -f "$MEMO"; : > "$OPSX_FAKE_LOG"; : > "$LOG"

# --- waits-on 排在合併類規則之前：建議含「合併後」也照停 pane ---
cards '[{"slug":"p1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","needs":null,"waits_on":"a","gate_id":"g8","question":"等 a 做完","recommended":"a 合併後再開","options":["等"]}}]'
round || fail "waits-on 先於合併類 rc: $(cat "$FX/out")"
assert_grep "^opsx stop p1 --repo $R --by coordinate\$" "$OPSX_FAKE_LOG"
assert_eq "$(count '^notification show')" 0 "waits-on 的 gate 不通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; : > "$OPSX_FAKE_LOG"; : > "$LOG"

# --- waits-on 的卡已合進 main（workplan merged 或已歸檔）：通知人回 gate、不答、不停 pane、不記 parked（waits-on-auto-release）---
cp "$R/openspec/workplan.yaml" "$FX/workplan.waits"
W1='[{"slug":"p1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","needs":null,"waits_on":"a","gate_id":"g9","question":"等 a 合進 main 之後再做","recommended":null,"options":["等"]}}]'
printf 'created: 2026-11-07\n\nfeatures:\n  - name: fa\n    prs:\n      - name: a\n        branch: feat/a/m\n        status: merged\n        depends-on: []\n        changes:\n          - name: a\n            status: done\n' > "$R/openspec/workplan.yaml"
cards "$W1"
round || fail "waits-on 已合 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "依賴卡已合不停 pane：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx answer')" 0 "依賴卡已合也不答 g9：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show \[demo/p1\] gate g9 ')" 1 "依賴卡已合要通知人回 g9：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep p1 | grep g9 | grep -qF 'a 已合進 main' || fail "log 要點名那張卡：$(cat "$LOG")"
assert_eq "$(memo_get _parked demo/p1)" "" "已合不記 parked"
rm -f "$MEMO"
# 已歸檔（workplan 裡沒有）也算
printf 'created: 2026-11-07\n\nfeatures:\n  - name: fb\n    prs:\n      - name: other\n        branch: feat/o/m\n        status: pending\n        depends-on: []\n' > "$R/openspec/workplan.yaml"
[ ! -d "$R/openspec/changes/a" ] || mv "$R/openspec/changes/a" "$FX/changes-a.save"   # 已歸檔 = change 目錄不在了
mkdir -p "$R/openspec/changes/archive/2026-11-11-a"
cards "$W1"
round || fail "waits-on 已歸檔 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "依賴卡已歸檔不停 pane：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx answer')" 0 "已歸檔也不答 g9：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show \[demo/p1\] gate g9 ')" 1 "已歸檔要通知：$(cat "$OPSX_FAKE_LOG")"
rm -rf "$R/openspec/changes/archive/2026-11-11-a"; rm -f "$MEMO"
# 被捨棄（outcome: declined，opsx drop / merge-card 的歸檔）不算合進 main：照舊停 pane
mkdir -p "$R/openspec/changes/archive/2026-11-11-a"; printf 'schema: opsx\noutcome: declined\n' > "$R/openspec/changes/archive/2026-11-11-a/.openspec.yaml"
cards "$W1"
round || fail "waits-on 被捨棄 rc: $(cat "$FX/out")"
assert_grep "^opsx stop p1 --repo $R --by coordinate\$" "$OPSX_FAKE_LOG"; assert_eq "$(count '^opsx answer')" 0 "被捨棄的歸檔不答：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"
# changes/a 還在（同名的舊歸檔不算）：照舊停 pane
printf 'schema: opsx\n' > "$R/openspec/changes/archive/2026-11-11-a/.openspec.yaml"; mkdir -p "$R/openspec/changes/a"
cards "$W1"
round || fail "waits-on 同名卡還在 rc: $(cat "$FX/out")"
assert_grep "^opsx stop p1 --repo $R --by coordinate\$" "$OPSX_FAKE_LOG"; assert_eq "$(count '^opsx answer')" 0 "同名卡還在不答：$(cat "$OPSX_FAKE_LOG")"
rm -rf "$R/openspec/changes/archive/2026-11-11-a" "$R/openspec/changes/a"; rm -f "$MEMO"
[ ! -d "$FX/changes-a.save" ] || mv "$FX/changes-a.save" "$R/openspec/changes/a"
# 被捨棄過又重做、最新一份歸檔是正常合併的：算已合，通知、不停 pane
[ ! -d "$R/openspec/changes/a" ] || mv "$R/openspec/changes/a" "$FX/changes-a.save"
mkdir -p "$R/openspec/changes/archive/2026-11-01-a" "$R/openspec/changes/archive/2026-11-10-a"
printf 'schema: opsx\noutcome: declined\n' > "$R/openspec/changes/archive/2026-11-01-a/.openspec.yaml"; printf 'schema: opsx\n' > "$R/openspec/changes/archive/2026-11-10-a/.openspec.yaml"
cards "$W1"
round || fail "waits-on 先被捨棄後重做 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "最新歸檔正常就不停 pane：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx answer')" 0 "最新歸檔正常也不答：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show \[demo/p1\] gate g9 ')" 1 "最新歸檔正常要通知：$(cat "$OPSX_FAKE_LOG")"
rm -rf "$R/openspec/changes/archive/2026-11-01-a" "$R/openspec/changes/archive/2026-11-10-a"; rm -f "$MEMO"
[ ! -d "$FX/changes-a.save" ] || mv "$FX/changes-a.save" "$R/openspec/changes/a"
# gate 還開著、等人回：連跑兩輪都不停 pane、不答，只通知一次
printf 'created: 2026-11-07\n\nfeatures:\n  - name: fa\n    prs:\n      - name: a\n        branch: feat/a/m\n        status: merged\n        depends-on: []\n' > "$R/openspec/workplan.yaml"
cards "$W1"
round || fail "剛重派第一輪 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "第一輪不能停 pane：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show')" 1 "第一輪通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "剛重派第二輪 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "gate 還開著的第二輪也不能停 pane：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx answer')" 0 "兩輪都不答：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show')" 0 "第二輪不重送通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"
# 還沒合（PR 是 in-progress）：照舊停 pane、記 parked、不答
printf 'created: 2026-11-07\n\nfeatures:\n  - name: fa\n    prs:\n      - name: a\n        branch: feat/a/m\n        status: in-progress\n        depends-on: []\n' > "$R/openspec/workplan.yaml"
cards "$W1"
round || fail "waits-on 未合 rc: $(cat "$FX/out")"
assert_grep "^opsx stop p1 --repo $R --by coordinate\$" "$OPSX_FAKE_LOG"; assert_eq "$(count '^opsx answer')" 0 "未合不答"
[ -n "$(memo_get _parked demo/p1)" ] || fail "未合要記 parked：$(cat "$MEMO")"
# a 的 MR 開了也不算合進 main（deps-met-by-open-mr）：waits-on 照舊等
rm -f "$MEMO"; NEW_A=; [ -d "$R/openspec/changes/a" ] || NEW_A=1
mkdir -p "$R/openspec/changes/a"; printf '## MR\n- https://gitlab.example.com/a/b/-/merge_requests/3\n' > "$R/openspec/changes/a/report.md"
cards "$W1"
round || fail "waits-on MR 已開 rc: $(cat "$FX/out")"
assert_grep "^opsx stop p1 --repo $R --by coordinate\$" "$OPSX_FAKE_LOG"; assert_eq "$(count '^opsx answer')" 0 "MR 已開也不答"
rm -f "$R/openspec/changes/a/report.md"; [ -z "$NEW_A" ] || rmdir "$R/openspec/changes/a"
cp "$FX/workplan.waits" "$R/openspec/workplan.yaml"; rm -f "$MEMO"; : > "$OPSX_FAKE_LOG"; : > "$LOG"

# --- 等別張卡：停下並記 parked ---
cards '[{"slug":"p1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","needs":null,"waits_on":"a","gate_id":"g7","question":"等 a 合進 main 之後再做","recommended":null,"options":["等"]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx stop p1 --repo $R --by coordinate\$" "$OPSX_FAKE_LOG"; assert_eq "$(count '^opsx answer')" 0
[ -n "$(memo_get _parked demo/p1)" ] || fail "memo 要記 parked：$(cat "$MEMO")"
grep '⏳' "$LOG" | grep -q p1 || fail "要記 ⏳"

# parked 之後 collect 真的會給的形狀：gate 還開著所以在「待處理」，stop 過所以 dispatch 是 null
P1='{"slug":"p1","section":"待處理","dispatch":null,"open_gates":[{"id":"g7","opened_at":null}],"waiting":{"type":"等待決定","waits_on":"a","gate_id":"g7","question":"等 a 合進 main 之後再做","recommended":null,"options":["等"]}}'
cp "$MEMO" "$FX/memo.parked"

# --- parked：沒有東西合就不重派、也不答 ---
printf '{"demo/p1":{"mode":"stopped","agent":"codex","pane":"w1:p3","drive_pid":null},"demo/g":{"mode":"stopped","agent":"claude","pane":"w1:p2","drive_pid":null,"branch":"feat/g/m"}}' > "$DISP"
cards "[$P1]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "沒東西合不重派 parked"; assert_eq "$(count '^opsx answer')" 0
assert_eq "$(count '^notification show')" 0 "沒東西合不通知人回 gate：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(jq -r '._parked."demo/p1".answered // "none"' "$MEMO")" none "沒東西合不記成已答：$(cat "$MEMO")"

# --- parked：有東西合了（被等的卡由它自己的 agent /archive，workplan 的 PR 變 merged），只通知人回 gate，不答不派 ---
sed -i '' '/- name: g$/,/status:/s/status: pending/status: merged/' "$R/openspec/workplan.yaml"
cards "[$P1]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx (answer|dispatch) p1')" 0 "gate 還開著不答也不派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show \[demo/p1\] gate g7 ')" 1 "要通知人回 g7：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep p1 | grep -qF '合進 main 的 PR：g' || fail "log 要說停下之後合了哪幾個 PR：$(cat "$LOG")"
[ -n "$(memo_get _parked demo/p1)" ] || fail "gate 沒人答 parked 要留著：$(cat "$MEMO")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "第二輪不重送：$(cat "$OPSX_FAKE_LOG")"

# --- parked：人答了 gate 但派不出去，parked 留著，下一輪重試 dispatch ---
cp "$FX/memo.parked" "$MEMO"
cards '[{"slug":"p1","section":"待指派","dispatch":null}]'
OPSX_TEST_FAIL_dispatch="dispatch: agent_pane_busy" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer p1')" 0 "人答的 gate 不再答：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _parked demo/p1)" ] || fail "派不出去 parked 要留著：$(cat "$MEMO")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch p1')" 0 "失敗後 10 分鐘內不重派：$(cat "$OPSX_FAKE_LOG")"
jq --arg at "$(ago 11)" '._redispatch_failed["demo/p1"] = $at' "$MEMO" > "$FX/memo.aged" && mv "$FX/memo.aged" "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch p1 --agent codex " "$OPSX_FAKE_LOG"
assert_eq "$(memo_get _parked demo/p1)" "" "派出去後清 parked"

# --- parked：人在板上答掉 gate（不是 coordinator 答的），不再答、照派卡規則重派，沿用原 agent ---
cp "$FX/memo.parked" "$MEMO"
cards '[{"slug":"p1","section":"待指派","dispatch":null}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer p1')" 0 "人答過的 gate 不再答：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^opsx dispatch p1 --agent codex " "$OPSX_FAKE_LOG"
assert_eq "$(memo_get _parked demo/p1)" "" "重派後清 parked"

# --- parked：人答掉 gate 但卡的依賴還沒合，不派，parked 留著並記已答 ---
cp "$FX/memo.parked" "$MEMO"
cat >> "$R/openspec/workplan.yaml" <<'EOF'
  - name: demo-p1
    prs:
      - name: p1
        branch: feat/p1/m
        status: pending
        depends-on: [p]
        changes:
          - name: p1
            status: pending
EOF
cards '[{"slug":"p1","section":"待指派","dispatch":null}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx (answer|dispatch) p1')" 0 "依賴沒合不派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(memo_get _parked demo/p1 | grep -c "'answered': True")" 1 "parked 要留著並記已答：$(cat "$MEMO")"
cp "$WP0" "$R/openspec/workplan.yaml"
sed -i '' '/- name: g$/,/status:/s/status: pending/status: merged/' "$R/openspec/workplan.yaml"

# --- parked：人手動重派過，清 parked，agent 不見了照常重派 ---
cp "$FX/memo.parked" "$MEMO"
cards '[{"slug":"p1","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _parked demo/p1)" "" "已派出要清 parked"
assert_grep "^opsx dispatch p1 --agent claude " "$OPSX_FAKE_LOG"
cp "$WP0" "$R/openspec/workplan.yaml"
rm -f "$MEMO" "$DISP"

# --- 不推節點：idle 的卡什麼都不送（沒有 drive 的卡補起 drive，推節點仍是 drive 的事）---
mkcard u
cards '[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep 'agent prompt' "$OPSX_FAKE_LOG"; assert_eq "$(grep -cEv '^(opsx (collect|reap)|opsx drive u --repo .* --bg|agent read |agent list$|agent get opsx-coordinator$|git -C .* (rev-parse --abbrev-ref HEAD|remote|rev-parse -q --verify refs/remotes/origin/main|rev-list --count HEAD\.\.origin/main)$)' "$OPSX_FAKE_LOG" || true)" 0 "只有 collect、reap、補 drive 與唯讀的 agent read、agent list、agent get、主 checkout 的分支、遠端與落後數：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- agent 不見了就重派 ---
cards '[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^opsx (stop|dispatch)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "opsx stop u --repo $R --by coordinate
opsx dispatch u --agent claude --mode autopilot --kind dev --repo $R" "重派順序"
grep '!!' "$LOG" | grep -q u || fail "重派要記 !!"

# --- dispatch-paused 在時不派新卡、不補收件匣，重派死掉的卡照做（specs/pane-env「dispatch-paused 在時不派新卡」）---
mkdir -p "$R/openspec/changes/i5"; rm -f "$MEMO"
PAUSED_CARDS='[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"},{"slug":"s1"},{"slug":"i5","section":"收件匣","stage":"explore"}]'
: > "$OPSX_STATE_DIR/dispatch-paused"
cards "$PAUSED_CARDS"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch s1 ')" 0 "dispatch-paused 在：待指派的卡不派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch i5 ')" 0 "dispatch-paused 在：不補收件匣：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^opsx dispatch u --agent claude --mode autopilot --kind dev --repo $R\$" "$OPSX_FAKE_LOG"
# 每輪記一行（使用者 2026-12-23 題 9A）：暫停期間每輪都看得到為什麼沒派
assert_eq "$(grep -c 'dispatch-paused 在，暫停派新卡' "$LOG")" 1 "暫停那輪記一行：$(cat "$LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c 'dispatch-paused 在，暫停派新卡' "$LOG")" 1 "下一輪再記一行：$(cat "$LOG")"
rm -f "$OPSX_STATE_DIR/dispatch-paused" "$MEMO"
# 不在（反例）：待指派的卡照派，不記暫停
cards "$PAUSED_CARDS"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch s1 --agent claude " "$OPSX_FAKE_LOG"
assert_eq "$(grep -c 'dispatch-paused 在，暫停派新卡' "$LOG")" 0 "不在時不記暫停：$(cat "$LOG")"
rm -f "$MEMO"
cards '[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"}]'

# --- 十分鐘內不重派兩次 ---
printf '{"_redispatched":{"demo/u":"%s"}}' "$(ago 5)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "十分鐘內不重派"
printf '{"_redispatched":{"demo/u":"%s"}}' "$(ago 11)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 1 "過了十分鐘可以重派"
rm -f "$MEMO"

# --- 已交接的母卡不重派（coordinate-skip-handed-off-parent）：pane 不在也不 stop、不 dispatch、不報 pane 消失 ---
mkcard hp hc1 hc2
HP='{"mode":"autopilot","agent":"claude","pane":"w1:p7","drive_pid":null,"handed_to":["hc1","hc2"]}'
cards '[{"slug":"hp","section":"進行中","dispatch":'"$HP"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx (stop|dispatch) hp')" 0 "已交接的母卡不重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx drive')" 0 "已交接的母卡不補 drive：$(cat "$OPSX_FAKE_LOG")"
grep -q 'demo/hp.*agent 不在 herdr 裡' "$LOG" && fail "已交接的母卡不報 pane 消失：$(cat "$LOG")"
grep -q -- '-- demo/hp 已交接給 hc1、hc2，不重派' "$LOG" || fail "已交接的母卡記一行：$(cat "$LOG")"
assert_eq "$(count '^notification show')" 0 "子卡都還在做，不通知"
# 子卡全歸檔時提示歸檔母卡（Scenario Outline）：只歸檔 hc1 不通知；hc1、hc2 都歸檔通知一次；已通知過不再通知
mkdir -p "$R/openspec/changes/archive/2026-11-28-hc1"; rm -rf "$R/openspec/changes/hc1"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "只歸檔 hc1 不通知：$(cat "$OPSX_FAKE_LOG")"
mkdir -p "$R/openspec/changes/archive/2026-11-28-hc2"; rm -rf "$R/openspec/changes/hc2"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 1 "子卡全歸檔通知一次：$(cat "$OPSX_FAKE_LOG")"
grep -q '母卡可以歸檔' "$OPSX_FAKE_LOG" || fail "通知寫母卡可以歸檔：$(cat "$OPSX_FAKE_LOG")"
# 只通知會漏看：母卡開 handed-done gate 進待處理，題沒有建議、協調者不代答（D51）
assert_eq "$(grep -c '^## handed-done$' "$R/openspec/changes/hp/gates.md")" 1 "子卡全歸檔要在母卡開 handed-done：$(cat "$R/openspec/changes/hp/gates.md")"
grep -q '^建議' "$R/openspec/changes/hp/gates.md" && fail "handed-done 不寫建議，免得被代答：$(cat "$R/openspec/changes/hp/gates.md")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "已通知過不再通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^## handed-done$' "$R/openspec/changes/hp/gates.md")" 1 "handed-done 只開一次：$(cat "$R/openspec/changes/hp/gates.md")"
rm -f "$R/openspec/changes/hp/gates.md"
# 子卡在 changes/ 與 archive/ 都找不到（寫錯或被刪）：開 handed-missing gate 讓母卡進待處理、通知一次；下一輪不再開、不再通知（D36）
rm -f "$MEMO"
cards '[{"slug":"hp","section":"進行中","dispatch":'"${HP/\"hc2\"/\"gone\"}"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
grep -q '^## handed-missing$' "$R/openspec/changes/hp/gates.md" || fail "要開 handed-missing gate：$(cat "$R/openspec/changes/hp/gates.md")"
grep -q '^問題: .*gone' "$R/openspec/changes/hp/gates.md" || fail "gate 要點名找不到的子卡：$(cat "$R/openspec/changes/hp/gates.md")"
assert_eq "$(count '^notification show \[demo/hp\] .*找不到')" 1 "子卡找不到通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "子卡找不到不重複通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^## handed-missing$' "$R/openspec/changes/hp/gates.md")" 1 "handed-missing gate 只開一次"
assert_eq "$(count '^opsx (stop|dispatch) hp')" 0 "子卡找不到也不重派母卡：$(cat "$OPSX_FAKE_LOG")"
# 人答了 gate、子卡還是找不到：另開一題、再通知一次（D45，卡住類 gate 寧可多問）；新題開著時不再開
perl -pi -e 's/^status: open$/status: answered/' "$R/openspec/changes/hp/gates.md"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^## handed-missing-[0-9]{14}$' "$R/openspec/changes/hp/gates.md")" 1 "答過仍找不到要另開一題：$(cat "$R/openspec/changes/hp/gates.md")"
assert_eq "$(count '^notification show \[demo/hp\] .*找不到')" 1 "另開的題通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -cE '^## handed-missing' "$R/openspec/changes/hp/gates.md") $(count '^notification show')" "2 0" "新題開著不再開、不再通知：$(cat "$R/openspec/changes/hp/gates.md")"
rm -rf "$MEMO" "$R/openspec/changes/archive/2026-11-28-hc1" "$R/openspec/changes/archive/2026-11-28-hc2" "$R/openspec/changes/hp"

# --- drive pid 死了就重派 ---
sleep 0 & dead=$!; wait "$dead"
cards '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$dead"'},"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch u --agent claude" "$OPSX_FAKE_LOG"
assert_grep "drive pid $dead 已經不在" "$LOG"
rm -f "$MEMO" "$DISP"

# --- drive pid 被別的程序用了：命令列不是這張卡的 drive 就重派 ---
use_fakes ps
sleep 3600 >/dev/null 2>&1 & live=$!   # 要活過這段所有輪，機器忙時 30 秒不夠；EXIT trap 收掉它
prev_exit_trap="$(trap -p EXIT)"
trap 'kill "$live" 2>/dev/null; rm -rf "$FX"' EXIT
assert_eq "$(trap -p EXIT)" "trap -- 'kill \"\$live\" 2>/dev/null; rm -rf \"\$FX\"' EXIT" "起假 drive pid 後 EXIT trap 要也收掉它"
reused() { # <命令列> <重派：0 或 1> <原因片段，空字串是不檢查>
  export OPSX_TEST_PS_CMD="$1"
  cards '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$live"'},"agent_status":"idle"}]'
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch u ')" "$2" "命令列 $1"
  [ -z "$3" ] || assert_grep "$3" "$LOG"
  rm -f "$MEMO" "$DISP"
}
reused "bash /x/bin/opsx drive u --repo $R" 0 ""
reused "bash /x/bin/opsx drive u" 0 ""
reused "/usr/bin/vim notes.md" 1 "drive pid $live 被別的程序用了（/usr/bin/vim notes.md）"
reused "bash /x/bin/opsx drive u-2 --repo $R" 1 "被別的程序用了"
reused "bash /x/bin/opsx drive uu --repo $R" 1 "被別的程序用了"
# drive 還活著（在睡等下一次輪詢）、agent 閒著、等協調者滿 10 分鐘：進度歸 drive，不停 pane、不重派（D48）
export OPSX_TEST_PS_CMD="bash /x/bin/opsx drive u --repo $R"
printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"進行中","hold":"等協調者","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$live"'},"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx (dispatch|stop) u ')" 0 "drive 活著不重開：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO" "$DISP"
# 重開機後 pid 常被 root 程序拿走：signal 0 沒有權限（pid 1），一樣讀命令列、一樣重派
export OPSX_TEST_PS_CMD="/sbin/launchd"
cards '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":1},"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 1 "pid 被 root 程序用了要重派"
assert_grep "drive pid 1 被別的程序用了（/sbin/launchd）" "$LOG"
rm -f "$MEMO" "$DISP"
# 別的程序的命令列可能很長、帶換行：原因只留第一行的前 100 字，跟其他外部文字一樣
long="/x/Helper$(printf 'a%.0s' $(seq 1 300))"
export OPSX_TEST_PS_CMD="$long
--second-line"
cards '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":1},"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "被別的程序用了（${long:0:100}）" "$LOG"
assert_not_grep "${long:0:101}" "$LOG"
assert_not_grep "second-line" "$LOG"
rm -f "$MEMO" "$DISP"
# 讀不到命令列（沙盒裡 ps 跑不起來）：分不出來，不重派
unset OPSX_TEST_PS_CMD
cards '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$live"'},"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 0 "讀不到命令列不重派"
rm -f "$MEMO" "$DISP"

# --- 沒有 drive 的卡補 drive（coordinate-revive-stuck-in-progress D2）：不算重開；drive 還活著的不補 ---
export OPSX_TEST_PS_CMD="bash /x/bin/opsx drive u --repo $R"
cards '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$live"'},"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive')" 0 "drive 還活著的卡不補：$(cat "$OPSX_FAKE_LOG")"
unset OPSX_TEST_PS_CMD
cards '[{"slug":"u","section":"進行中","dispatch":'"$DN"',"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx drive u --repo $R --bg$" "$OPSX_FAKE_LOG"
assert_eq "$(count '^opsx (stop|dispatch)')" 0 "補 drive 不重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(memo_get _revived demo/u)" "" "補 drive 不算重開：$(cat "$MEMO")"
# 剛補過的 10 分鐘內不再補（drive 起來就結束的卡不會每輪起一次）
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive')" 0 "10 分鐘內不再補：$(cat "$OPSX_FAKE_LOG")"
# 補過的下一輪仍沒有 drive_pid：記 ??、通知一次（D10）；再下一輪不重複通知
grep '??' "$LOG" | grep -q '補的 drive 沒起來' || fail "補了仍沒 drive 要記 ??：$(cat "$LOG")"
assert_eq "$(count '補的 drive 沒起來')" 1 "補了仍沒 drive 通知一次：$(cat "$OPSX_FAKE_LOG")"
# 通知同時在卡的 gates.md 開 drive-down gate，卡進待處理、寫明 drive 起不來（D35）；通知用 gate 的鍵，下一輪 handle_gate 不再送
grep -q '^## drive-down-[0-9]\{14\}$' "$R/openspec/changes/u/gates.md" || fail "要開 drive-down gate：$(cat "$R/openspec/changes/u/gates.md")"
grep -q '^問題: .*drive 起不來' "$R/openspec/changes/u/gates.md" || fail "gate 要寫明 drive 起不來：$(cat "$R/openspec/changes/u/gates.md")"
grep -q '"demo/u/gate/drive-down-' "$MEMO" || fail "通知要記成那個 gate 的鍵：$(cat "$MEMO")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## drive-down-' "$R/openspec/changes/u/gates.md")" 1 "drive-down gate 只開一次"
assert_eq "$(count '補的 drive 沒起來')" 0 "補了仍沒 drive 不重複通知：$(cat "$OPSX_FAKE_LOG")"
# 補的時間過了 10 分鐘也不再補、不再換鍵通知（R3.4）：通知過就等人
jq --arg t "$(ago 11)" '._drove["demo/u"] = $t' "$MEMO" > "$FX/memo.tmp"; mv "$FX/memo.tmp" "$MEMO"
round || fail "rc: $(cat "$FX/out")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive') $(count '補的 drive 沒起來')" "0 0" "通知過 drive 沒起來就不再補、不再通知：$(cat "$OPSX_FAKE_LOG")"
# drive_pid 出現一輪後又消失：重新算，照常補
kill -0 "$live" 2>/dev/null || fail "假 drive pid 在最後一次當活的 drive 用之前就結束了"
cards '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$live"'},"agent_status":"working"}]'
export OPSX_TEST_PS_CMD="bash /x/bin/opsx drive u --repo $R"
round || fail "rc: $(cat "$FX/out")"
unset OPSX_TEST_PS_CMD
cards '[{"slug":"u","section":"進行中","dispatch":'"$DN"',"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive')" 1 "drive 起來過又不見，照常補：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"
# 補過的 drive 一直沒出現 drive_pid，下一輪隔了 30 分鐘才跑（機器睡著）也算沒起來：不再直接補，開 gate、通知一次（D10）
printf '{"_drove":{"demo/u":"%s"}}' "$(ago 30)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive') $(count '補的 drive 沒起來')" "0 1" "補過的 drive 隔多久都算沒起來：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"
# 補 drive 起不來（--bg 回非 0）：記 ??、開 drive-down gate 讓卡進待處理、通知一次；下一輪不再補、不再通知（R1.9、D51）
rm -f "$R/openspec/changes/u/gates.md"
cards '[{"slug":"u","section":"進行中","dispatch":'"$DN"',"agent_status":"working"}]'
OPSX_TEST_FAIL_drive="boom" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '補 drive 起不來')" 1 "補 drive 起不來通知一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^## drive-down-[0-9]*$' "$R/openspec/changes/u/gates.md")" 1 "--bg 失敗要開 drive-down gate：$(cat "$R/openspec/changes/u/gates.md")"
grep -q 'opsx drive --bg 失敗：boom' "$R/openspec/changes/u/gates.md" || fail "gate 寫明 --bg 的錯：$(cat "$R/openspec/changes/u/gates.md")"
OPSX_TEST_FAIL_drive="boom" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive') $(count '補 drive 起不來')" "0 0" "開過 gate 不再補、不再通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO" "$R/openspec/changes/u/gates.md"
# drive-down 要開時 gates.md.lock 被占著（revive-relaunch-in-flight，反例）：不在鎖外寫、這輪不通知、記 ??；下一輪拿到鎖才開 gate、通知
UG="$R/openspec/changes/u/gates.md"; printf '## g1\ntype: decision\nstatus: answered\n問題: x\n' > "$UG"; before="$(cat "$UG")"
hold_gates_lock "$UG" 30
export OPSX_GATES_LOCK_SECONDS=1
OPSX_TEST_FAIL_drive="boom" round || fail "rc: $(cat "$FX/out")"
unset OPSX_GATES_LOCK_SECONDS
assert_eq "$(cat "$UG")" "$before" "鎖被占著時 gates.md 不變"
assert_eq "$(count '補 drive 起不來')" 0 "gate 沒開成就不通知：$(cat "$OPSX_FAKE_LOG")"
grep -F '?? demo/u' "$LOG" | grep -F 'drive-down' | grep -qF '鎖被占著' || fail "log 要有 ?? 說 drive-down 的鎖被占著：$(cat "$LOG")"
release_gates_lock
OPSX_TEST_FAIL_drive="boom" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## drive-down-[0-9]*$' "$UG") $(count '補 drive 起不來')" "1 1" "鎖放掉的下一輪開 gate、通知一次：$(cat "$UG") $(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO" "$UG"
# 同上但卡已等協調者 15 分鐘：drive-down 沒開成的那輪也不重派（D50），下一輪再開 gate
printf '## g1\ntype: decision\nstatus: answered\n問題: x\n' > "$UG"; before="$(cat "$UG")"
printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"進行中","hold":"等協調者","dispatch":'"$DN"',"agent_status":"idle"}]'
: > "$LOG"
hold_gates_lock "$UG" 30
export OPSX_GATES_LOCK_SECONDS=1
OPSX_TEST_FAIL_drive="boom" round || fail "rc: $(cat "$FX/out")"
unset OPSX_GATES_LOCK_SECONDS
release_gates_lock
assert_eq "$(cat "$UG")" "$before" "等協調者的卡：鎖被占著時 gates.md 不變"
grep -F '?? demo/u' "$LOG" | grep -F 'drive-down' | grep -qF '鎖被占著' || fail "這輪要真的撞到 drive-down 的鎖：$(cat "$LOG")"
assert_eq "$(count '^opsx (dispatch|stop|relaunch) u ')" 0 "drive-down 沒開成的那輪不重派：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO" "$UG"
# dispatch 鎖被占沒開成的 install-deps 題（install-deps.pending）：協調者下一輪補開，開成了才刪檔（design D9）
UP="$R/openspec/changes/u/install-deps.pending"
printf '## install-deps\ntype: decision\nstatus: open\nneeds: run\n問題: 你自己裝嗎？\n' > "$UP"
printf '## g1\ntype: decision\nstatus: answered\n問題: x\n' > "$UG"
cards '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$live"'},"agent_status":"working"}]'
export OPSX_TEST_PS_CMD="bash /x/bin/opsx drive u --repo $R"
export OPSX_GATES_LOCK_SECONDS=1
hold_gates_lock "$UG" 30
round || fail "rc: $(cat "$FX/out")"
release_gates_lock; unset OPSX_GATES_LOCK_SECONDS
assert_not_grep '^## install-deps' "$UG"
assert_file "$UP"
round || fail "rc: $(cat "$FX/out")"
unset OPSX_TEST_PS_CMD
assert_eq "$(grep -c '^## install-deps$' "$UG")" 1 "鎖放掉後補開 install-deps：$(cat "$UG")"
assert_grep '^## g1$' "$UG"
assert_no_file "$UP"
rm -f "$MEMO" "$UG"
# 不在規則內的卡不補（Scenario Outline，反例）：停在 propose 的討論卡、互動模式、session 成員、fan-out 子卡、MR 可以合併、
# drive 自己收工（gate 答不是重做交回人）、MR 可以合併但 waiting 是 report 待你決定
nodrive() { cards "$1"; round || fail "rc: $(cat "$FX/out")"; assert_eq "$(count '^opsx drive')" 0 "$2 不補 drive：$(cat "$OPSX_FAKE_LOG")"; rm -f "$MEMO"; }
# 討論卡只在還沒有 tasks.md 時不補；有 tasks.md 的照 autopilot 卡補（coordinate-discussion-cards.test.sh 的 dc）
mv "$R/openspec/changes/u/tasks.md" "$FX/u-tasks.md"
nodrive '[{"slug":"u","section":"進行中","dispatch":'"$DN"',"agent_status":"working","notes":[{"text":"'"$(cat "$OPSX_ROOT/bin/lib/propose-stop-note.txt")"'"}]}]' "還沒有 tasks.md、停在 propose 的討論卡"
mv "$FX/u-tasks.md" "$R/openspec/changes/u/tasks.md"
nodrive '[{"slug":"u","section":"進行中","dispatch":'"${DN/autopilot/interactive}"',"agent_status":"working"}]' "互動模式"
nodrive '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"feature":"f","via":"@f"},"agent_status":"working"}]' "session 成員"
nodrive '[{"slug":"u","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"via":"par"},"agent_status":"working"}]' "fan-out 子卡"
nodrive '[{"slug":"u","section":"待處理","dispatch":'"$DN"',"agent_status":"idle","waiting":{"type":"可以合併","gate_id":null},"mr":{"url":"https://github.com/o/r/pull/9","state":"ready","head_sha":"abc","merged_at":null}}]' "MR 可以合併"
nodrive '[{"slug":"u","section":"等待中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"drive_ended":"交回人"},"agent_status":"idle"}]' "drive 自己收工"
nodrive '[{"slug":"u","section":"待處理","dispatch":'"$DN"',"agent_status":"idle","waiting":{"type":"report 待你決定","gate_id":null,"question":"q"},"mr":{"url":"https://github.com/o/r/pull/9","state":"ready","head_sha":"abc","merged_at":null}}]' "MR 可以合併、waiting 是 report 待你決定"
# 已放掉 pane 的卡（collect 給 dispatch null）：不補 drive 也不重派（R1.10）
printf '{"demo/u":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"released_at":"%s"}}' "$(ago 30)" > "$DISP"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":null,"agent_status":"unknown"}]'
printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx (drive|dispatch|stop)')" 0 "已放掉 pane 的卡不動：$(cat "$OPSX_FAKE_LOG")"
# 還沒有 tasks.md、停在 propose 的討論卡等協調者滿 15 分鐘也不重開（R1.10）
printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
mv "$R/openspec/changes/u/tasks.md" "$FX/u-tasks.md"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$DN"',"agent_status":"idle","notes":[{"text":"'"$(cat "$OPSX_ROOT/bin/lib/propose-stop-note.txt")"'"}]}]'
round || fail "rc: $(cat "$FX/out")"
mv "$FX/u-tasks.md" "$R/openspec/changes/u/tasks.md"
assert_eq "$(count '^opsx (drive|dispatch|stop)')" 0 "討論卡等協調者不重開：$(cat "$OPSX_FAKE_LOG")"
rm -f "$DISP" "$MEMO"
kill "$live"
eval "$prev_exit_trap"
assert_eq "$(trap -p EXIT)" "$prev_exit_trap" "收掉假 drive pid 後 EXIT trap 要換回原本的"

# --- 派工照等級（priority-dispatch）---
# incident <slug> <impact> <evidence>：收件卡的事實；evidence 給空字串就是沒證據
incident() { printf -- '---\nkind_of_work: incident\nimpact: %s\nevidence: %s\n---\n' "$2" "$3" > "$R/openspec/changes/$1/inbox.md"; }
dispatched() { grep '^opsx dispatch' "$OPSX_FAKE_LOG" | cut -d' ' -f3; }
cat > "$R/openspec/workplan.yaml" <<'EOF'
milestones:
  - name: "1.0"
    goal: 能開單
  - name: "1.1"
    goal: 能退貨
features:
  - name: later               # 1.1 的 feature 寫在前面：順序要照 milestones，不是照 workplan
    milestone: "1.1"
    prs:
      - name: card-b
        branch: feat/card-b/m
        status: pending
        depends-on: []
        changes:
          - name: card-b
            status: pending
  - name: first
    milestone: "1.0"
    prs:
      - name: card-a
        branch: feat/card-a/m
        status: pending
        depends-on: []
        changes:
          - name: card-a
            status: pending
  - name: first-p1
    milestone: "1.0"
    prs:
      - name: card-p1
        branch: feat/card-p1/m
        status: pending
        depends-on: []
        changes:
          - name: card-p1
            status: pending
EOF
WP1="$FX/workplan.milestones"; cp "$R/openspec/workplan.yaml" "$WP1"
mkcard card-p0 card-p1 card-p2 card-a card-b card-bad card-old card-zz q1 q2 q3 q4 q5 q6 q7 r1 r2 r3 r4 r5 r6
incident card-p0 security "tests/auth.test.sh 第 3 案：未登入可讀 /admin"
incident card-bad security ""
for s in q1 q2 q3 q4 q5 q6 q7 r1 r2 r3 r4 r5 r6; do incident "$s" workaround_exists "手動重跑可過"; done

# P0 先派：collect 的順序是 P1 在前
cards '[{"slug":"card-p1"},{"slug":"card-p0"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "card-p0
card-p1" "P0 先派：$(cat "$OPSX_FAKE_LOG")"

# P2 照排序自動派（不在 workplan 的 planned 卡是 P2）：collect 的順序是 P2 在前，P1 先派
cards '[{"slug":"card-p2"},{"slug":"card-p1"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "card-p1
card-p2" "P2 排在 P1 後面照派：$(cat "$OPSX_FAKE_LOG")"

# 九張 P2 一輪派滿每輪上限：派 6 張，其餘記這輪派滿
mkcard pn1 pn2 pn3 pn4 pn5 pn6 pn7 pn8 pn9
cards '[{"slug":"pn1"},{"slug":"pn2"},{"slug":"pn3"},{"slug":"pn4"},{"slug":"pn5"},{"slug":"pn6"},{"slug":"pn7"},{"slug":"pn8"},{"slug":"pn9"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 6 "九張 P2 派 6 張：$(cat "$OPSX_FAKE_LOG")"
grep -q '這輪派滿' "$LOG" || fail "要記這輪派滿：$(cat "$LOG")"
rm -f "$MEMO"

# --- 依賴卡已歸檔視同已合（propose-done-to-queue D4）：dep-b 的 PR depends-on 是 dep-a，workplan 裡 dep-a 是 pending ---
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: fda
    prs:
      - name: dep-a
        branch: feat/dep-a/m
        status: pending
        depends-on: []
        changes:
          - name: dep-a
            status: pending
  - name: fdb
    prs:
      - name: dep-b
        branch: feat/dep-b/m
        status: pending
        depends-on: [dep-a]
        changes:
          - name: dep-b
            status: pending
EOF
mkcard dep-b
ARCH="$R/openspec/changes/archive"
# 依賴沒合也沒歸檔不派（反例）：log 一行含 dep-b 與 dep-a
cards '[{"slug":"dep-b"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "依賴沒合也沒歸檔不派：$(cat "$OPSX_FAKE_LOG")"
grep 'dep-b' "$LOG" | grep -q 'dep-a' || fail "log 要有一行含 dep-b 與 dep-a：$(cat "$LOG")"
# 名字只有前綴相同的歸檔不算（反例）
mkdir -p "$ARCH/2026-11-29-dep-a-v2"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "只有 dep-a-v2 歸檔不算 dep-a 合了：$(cat "$OPSX_FAKE_LOG")"
# 依賴卡已歸檔視同已合（正例）
mkdir -p "$ARCH/2026-11-29-dep-a"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch dep-b ')" 1 "dep-a 已歸檔，dep-b 照派：$(cat "$OPSX_FAKE_LOG")"
rm -rf "$ARCH/2026-11-29-dep-a" "$ARCH/2026-11-29-dep-a-v2"; rm -f "$MEMO"
# 依賴的 MR 開了也算滿足（deps-met-by-open-mr）：只看 dep-a 的 report.md `## MR` 段有沒有網址，workplan 照舊 pending
mr_row() { # <report.md 內容，空字串是沒有 report.md> <派出 dep-b 幾張> <說明>
  mkdir -p "$R/openspec/changes/dep-a"; rm -f "$R/openspec/changes/dep-a/report.md" "$MEMO"
  [ -z "$1" ] || printf '%b' "$1" > "$R/openspec/changes/dep-a/report.md"
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch dep-b ')" "$2" "$3：$(cat "$OPSX_FAKE_LOG")"
  [ "$2" = 1 ] || grep -q 'dep-b 等 dep-a merged' "$LOG" || fail "$3 要記等 dep-a merged：$(cat "$LOG")"
}
mr_row '# r\n\n## MR\n\n- https://gitlab.example.com/a/b/-/merge_requests/7\n' 1 "dep-a 的 MR 開了，dep-b 照派"
mr_row '' 0 "dep-a 沒有 report.md 不派"
mr_row '# r\n\n## MR\n\n（還沒開）\n' 0 "只有 ## MR 標題、底下沒有網址不派"
mr_row '# r\n\n## Consider\n- 見 https://gitlab.example.com/a/b/-/merge_requests/9\n' 0 "網址在別段、沒有 ## MR 段不派"
# 被捨棄的歸檔不算滿足
rm -rf "$R/openspec/changes/dep-a"; mkdir -p "$ARCH/2026-11-29-dep-a"; printf 'schema: opsx\noutcome: declined\n' > "$ARCH/2026-11-29-dep-a/.openspec.yaml"
rm -f "$MEMO"; round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch dep-b ')" 0 "dep-a 被捨棄不派：$(cat "$OPSX_FAKE_LOG")"
grep -q 'dep-b 等 dep-a merged' "$LOG" || fail "被捨棄要記等 dep-a merged：$(cat "$LOG")"
rm -rf "$ARCH/2026-11-29-dep-a" "$R/openspec/changes/dep-a" "$R/openspec/changes/dep-b"; rm -f "$MEMO"
cat "$WP1" > "$R/openspec/workplan.yaml"

# P1 依 milestone 順序：card-b 在 1.1、card-a 在 1.0，沒設 current_milestone 兩張都是 P1
cards '[{"slug":"card-b"},{"slug":"card-a"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "card-a
card-b" "P1 依 milestone 順序：$(cat "$OPSX_FAKE_LOG")"

# 同優先度時近完成優先（Scenario Outline，cap-by-in-progress-card D6）：只剩 1 個名額，q2 在 collect 排前面，站越後面越先派
printf '1\n' > "$OPSX_STATE_DIR/max-working"
near() { cards '[{"slug":"q2","stage":"'"$1"'"},{"slug":"q1","stage":"'"$2"'"}]'; round || fail "rc: $(cat "$FX/out")"; assert_eq "$(dispatched)" "$3" "q2 $1、q1 $2 派 $3：$(cat "$OPSX_FAKE_LOG")"; rm -f "$MEMO"; }
near explore apply q1
near grill propose q1
near grill grill q2
near apply explore q2
rm -f "$OPSX_STATE_DIR/max-working"
# 優先度先於站別（反例）：P1 的 q1 在 apply、P0 的 card-p0 在 explore，先派 card-p0
cards '[{"slug":"q1","stage":"apply"},{"slug":"card-p0","stage":"explore"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "card-p0
q1" "P0 的 explore 先於 P1 的 apply：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# P0 不受每輪上限擋：七張 P1 加一張 P0，派 P0 與六張 P1，第七張記派滿
cards '[{"slug":"q1"},{"slug":"q2"},{"slug":"q3"},{"slug":"q4"},{"slug":"q5"},{"slug":"q6"},{"slug":"q7"},{"slug":"card-p0"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 7 "P0 加六張 P1：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^opsx dispatch card-p0 ' "$OPSX_FAKE_LOG"
assert_eq "$(count '^opsx dispatch q7 ')" 0 "第七張 P1 不派"
grep '派滿' "$LOG" | grep -q q7 || fail "第七張 P1 要記派滿：$(cat "$LOG")"

# 在跑的卡一律不停：六張進行中（含兩張 P2）又來一張 P0，照派 P0、不 stop 任何卡
# busy <slug>：派出去、agent working 的卡，各自一個 pane（w1:<slug>）
busy() { printf '{"slug":"%s","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:%s","drive_pid":null},"agent_status":"working"}' "$1" "$1"; }
cards "[$(busy r1),$(busy r2),$(busy r3),$(busy r4),$(busy card-zz),$(busy card-old),{\"slug\":\"card-p0\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "在跑的卡不停：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^opsx dispatch card-p0 ' "$OPSX_FAKE_LOG"

# 等級算不出來不派：impact 沒有 evidence；同一輪別的卡照派
cards '[{"slug":"card-bad"},{"slug":"card-a"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "card-a" "算不出來的不派、別張照派：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep 'demo/card-bad' | grep -q 'evidence' || fail "要記 ?? 含卡名與 evidence：$(cat "$LOG")"

# 整個 repo 的 milestone 欄位不合格：那個 repo 的卡都記 ??、不派
printf 'current_milestone: "9.9"\n' | cat - "$WP1" > "$R/openspec/workplan.yaml"
cards '[{"slug":"card-a"},{"slug":"card-p0"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "workplan 不合格整個 repo 不派：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep 'demo/card-a' | grep -q 'current_milestone' || fail "要記 ?? 含卡名與欄位：$(cat "$LOG")"

# parked 的 P2 卡照樣重派：人派出去、coordinate 自己停下等別張合併的，人答了 gate 之後重派，不是新派工
cat "$WP1" > "$R/openspec/workplan.yaml"
printf '  - name: other\n    prs:\n      - name: done-pr\n        branch: feat/done-pr/m\n        status: merged\n        depends-on: []\n        changes:\n          - name: done-pr\n            status: done\n' >> "$R/openspec/workplan.yaml"
printf '{"_parked":{"demo/card-p2":{"at":"2026-11-10T10:00:00+08:00","gate":"g9","merged":[]}},"_redispatched":{}}' > "$MEMO"
printf '{"demo/card-p2":{"mode":"stopped","agent":"claude","pane":"w1:p9","drive_pid":null}}' > "$DISP"
cards '[{"slug":"card-p2","section":"待指派","dispatch":null}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "parked 的 P2 卡不代答：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^opsx dispatch card-p2 ' "$OPSX_FAKE_LOG"
cp "$WP0" "$R/openspec/workplan.yaml"
rm -f "$MEMO"; printf '{}' > "$DISP"

# --- 自動開 session：有 depends-on 的 feature g 等 m1；根 feature r 沒有 depends-on ---
auto_wp() { # <m1 的 status>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: f
    depends-on: []
    prs:
      - name: m1
        branch: feat/m1/u
        status: $1
        depends-on: []
        changes:
          - name: s1
            status: done
  - name: g
    depends-on: [m1]
    prs:
      - name: m3
        branch: feat/m3/u
        status: pending
        depends-on: []
        changes:
          - name: t3
            status: pending
EOF
}
mkcard m3

# 依賴沒合：m3 不單卡派、g 不開 session，log 記 feature g 等 m1
auto_wp pending
cards '[{"slug":"m3"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep '⏳' "$LOG" | grep 'feature g' | grep -q 'm1' || fail "feature g 要記等 m1：$(cat "$LOG")"

# m1 合了、沒有 demo/@g：恰好開一次 session，m3 不單卡派
auto_wp merged
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "依賴合了開一次 session：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^opsx dispatch --feature g --only m3 --agent claude --mode autopilot --repo $R\$" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
grep -- '--' "$LOG" | grep 'demo/m3' | grep -q 'feature g' || fail "m3 要記由 feature g 的 session 做：$(cat "$LOG")"
rm -f "$MEMO"

# 開不了 session：記 ?? 含 feature 名
OPSX_TEST_FAIL_dispatch="dispatch: boom" round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep 'feature g' | grep -q boom || fail "開不了 session 要記 ??：$(cat "$LOG")"
# session 開不了也記失敗：時刻與次數 1、通知派不出去一次；下一輪 REDISPATCH_MINUTES 內不再開（coordinate-redispatch）
assert_eq "$(jq -r '._dispatch_fails["demo/@g"] // ""' "$MEMO")" 1 "session 失敗記次數 1：$(cat "$MEMO")"
[ -n "$(jq -r '._redispatch_failed["demo/@g"] // ""' "$MEMO")" ] || fail "session 失敗記時刻：$(cat "$MEMO")"
assert_eq "$(count '^(agent prompt|notification show) .*派不出去')" 1 "session 失敗通知一次：$(cat "$OPSX_FAKE_LOG")"
OPSX_TEST_FAIL_dispatch="dispatch: boom" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 0 "失敗後 10 分鐘內不再開：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --dry：不開 session
round --dry || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "--dry 不派：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# demo/@g 活著：不再開
AUTO_G='"workspace":"demo","workspace_id":"w1","tab":"w1:t9","pane":"w1:p9","agent":"claude","model":"claude-opus-5-5","worktree":"'"$R"'/.claude/worktrees/g","started_at":"2026-11-07T10:00:00+08:00","drive_pid":null'
printf '{"demo/@g":{%s,"mode":"autopilot"}}' "$AUTO_G" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
assert_not_grep "等人關 pane" "$LOG"
rm -f "$MEMO"

# demo/@g 是 interactive、pane 是 session-done 孤兒（reap 留給人關）：不開新 session，但要記一行說 g 還有 m3 能開工
printf '{"demo/@g":{%s,"mode":"interactive"}}' "$AUTO_G" > "$DISP"
cards '[{"slug":"m3"}]' '[]' '[{"pane":"w1:p9","cwd":"'"$R"'/.claude/worktrees/g","agent_status":"idle","repo":"demo","slug":"@g","reason":"session-done"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep '??' "$LOG" | grep 'demo/@g 等人關 pane' | grep 'feature g' | grep -q 'm3' || fail "interactive session-done 要記等人關 pane、g 還有 m3：$(cat "$LOG")"
# 只寫 log 人看不到（design D17）：同一個 session 發一次通知請人關 pane，下一輪不再發
assert_eq "$(count '^(agent prompt|notification show) .*關 pane')" 1 "interactive session-done 要通知一次：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^(agent prompt|notification show) .*關 pane')" 0 "同一個 session 不再通知：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/@g 等人關 pane' || fail "第二輪 log 那行照舊：$(cat "$LOG")"
cards '[{"slug":"m3"}]'
rm -f "$MEMO"

# demo/@g 是人停的：不重開，m3 也不單卡派
printf '{"demo/@g":{%s,"mode":"stopped","stopped_at":"2026-11-07T11:00:00+08:00"}}' "$AUTO_G" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
rm -f "$MEMO"

# demo/@g 記了 stopped_by human 也不重開；協調者停的（redispatch_feature 停了又派失敗）下一輪重開（coordinate-redispatch）
printf '{"demo/@g":{%s,"mode":"stopped","stopped_by":"human","stopped_at":"2026-11-07T11:00:00+08:00"}}' "$AUTO_G" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep -q 'demo/@g 是人停的，不重開 session' "$LOG" || fail "人停的 session 要記不重開：$(cat "$LOG")"
rm -f "$MEMO"
printf '{"demo/@g":{%s,"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","stopped_at":"2026-11-07T11:00:00+08:00"}}' "$AUTO_G" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "協調者停的 session 下一輪重開：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# demo/@g 被 reap 收掉（不活、不是 stopped）：重開一次
printf '{"demo/@g":{%s,"mode":"autopilot","reaped_at":"2026-11-07T11:00:00+08:00"}}' "$AUTO_G" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "不活的 session 要重開：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; printf '{}' > "$DISP"

# m3 已經單卡派著（條目活著、沒有 via @g）、沒有 demo/@g：不開 session，log 記原因
printf '{"demo/m3":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/m3/u"}}' > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep '已經單卡派' "$LOG" | grep 'feature g' | grep -q 'm3' || fail "要記 m3 已經單卡派：$(cat "$LOG")"
rm -f "$MEMO"; printf '{}' > "$DISP"

# m3 單卡派過又停了，worktree 還在（分支還被它 checkout）：m3 不交給 session；g 沒有別張能開工，不開
mkdir -p "$R/.claude/worktrees/m3"
printf '{"demo/m3":{"mode":"stopped","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/m3/u","worktree":"%s"}}' "$R/.claude/worktrees/m3" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep 'feature g 不交 m3' "$LOG" | grep -q '停了但 worktree 還在' || fail "停了但 worktree 還在也要記：$(cat "$LOG")"
! grep 'feature g 不交 m3' "$LOG" | grep -q '放掉' || fail "停掉的 m3 不能記成放掉：$(cat "$LOG")"
grep 'feature g 不開 session' "$LOG" | grep '停了，不會自動派' | grep -q 'm3' || fail "只剩停掉的單卡要記停了、不會自動派（design D6）：$(cat "$LOG")"
assert_not_grep "照單卡派" "$LOG"
assert_not_grep "等級算不出來或人停" "$LOG"
# worktree 收掉了：不再佔分支，照開
rmdir "$R/.claude/worktrees/m3"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "worktree 不在的停掉單卡不擋：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; printf '{}' > "$DISP"

# m3 是協調者停的（stopped_by coordinate）、worktree 還在，是 g 唯一一張：dispatch_new 同一輪就單卡派它，
# log 不能說它不會自動派
mkdir -p "$R/.claude/worktrees/m3"
printf '{"demo/m3":{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/m3/u","worktree":"%s"}}' "$R/.claude/worktrees/m3" > "$DISP"
cards '[{"slug":"m3"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch m3 ')" 1 "協調者停、worktree 還在的 m3 照單卡派：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
assert_not_grep "不會自動派" "$LOG"
grep 'feature g 不交 m3' "$LOG" | grep -q '照單卡派' || fail "協調者停的 m3 要記照單卡派：$(cat "$LOG")"
grep 'feature g 不開 session' "$LOG" | grep '照單卡派' | grep -q 'm3' || fail "只剩協調者停的 m3 要記能開工的卡都照單卡派：$(cat "$LOG")"
rmdir "$R/.claude/worktrees/m3"
rm -f "$MEMO"; printf '{}' > "$DISP"

# m3 單卡派過、opsx release 放掉、pane 已收、worktree 還在（session-dispatch「放掉的卡在依賴合併後單卡派」）：
# 單卡派回原 worktree，不開 session，log 不說它已經單卡派著
mkdir -p "$R/.claude/worktrees/m3"
printf '{"demo/m3":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/m3/u","worktree":"%s","released_at":"2026-12-10T18:41:00+08:00","reaped_at":"2026-12-10T18:44:39+08:00"}}' "$R/.claude/worktrees/m3" > "$DISP"
cards '[{"slug":"m3"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch m3 ')" 1 "放掉、pane 已收的 m3 依賴合了要單卡派：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
assert_not_grep "已經單卡派" "$LOG"
assert_not_grep "等級算不出來或人停" "$LOG"
grep 'feature g 不交 m3' "$LOG" | grep -q '放掉' || fail "放掉的 m3 要記放掉了：$(cat "$LOG")"
! grep 'feature g 不交 m3' "$LOG" | grep -q '停了' || fail "放掉的 m3 不能記成停了：$(cat "$LOG")"
grep 'feature g 不開 session' "$LOG" | grep '照單卡派' | grep -q 'm3' || fail "放掉的 m3 要記照單卡派：$(cat "$LOG")"
rm -f "$MEMO"
# 依賴沒合（session-dispatch「放掉的卡依賴沒合併不派」）：不單卡派也不開 session
auto_wp pending
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep '⏳' "$LOG" | grep 'feature g' | grep -q 'm1' || fail "依賴沒合要記 feature g 等 m1：$(cat "$LOG")"
auto_wp merged
rm -f "$MEMO"

# m3 的 pane 被 reap 收了、條目沒停也沒放掉、worktree 還在，而且是 g 唯一一張：
# 不開 session，m3 照單卡派恰好一次，log 不說要人看，也不落到「等級算不出來或人停」
# collect 對 reaped 條目給卡的 dispatch 是 null（gateowed.live_entry）
printf '{"demo/m3":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/m3/u","worktree":"%s","reaped_at":"2026-12-10T18:44:39+08:00"}}' "$R/.claude/worktrees/m3" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
assert_eq "$(count '^opsx dispatch m3 ')" 1 "pane 已收、worktree 還在的 m3 照單卡派一次：$(cat "$OPSX_FAKE_LOG")"
grep 'feature g 不交 m3' "$LOG" | grep -q 'pane 已收、條目沒停，worktree 還在，照單卡派' || fail "pane 已收的 m3 要記照單卡派：$(cat "$LOG")"
grep 'feature g 不開 session' "$LOG" | grep '照單卡派' | grep -q 'm3' || fail "只剩 pane 已收的 m3 要記不開 session、照單卡派：$(cat "$LOG")"
assert_not_grep "要人看" "$LOG"
assert_not_grep "停了但 worktree 還在" "$LOG"
assert_not_grep "等級算不出來或人停" "$LOG"
rm -f "$MEMO"
# 同樣的 m3，但 worktree 已不在（design D5）：交給 session
printf '{"demo/m3":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/m3/u","worktree":"%s","reaped_at":"2026-12-10T18:44:39+08:00"}}' "$R/.claude/worktrees/m3-gone" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature g --only m3 " "$OPSX_FAKE_LOG"
assert_not_grep "要人看" "$LOG"
cards '[{"slug":"m3"}]'
rmdir "$R/.claude/worktrees/m3"; rm -f "$MEMO"; printf '{}' > "$DISP"

# feature g 能開工的有兩張：照等級排，P0 排第一、P2 排最後，人停的成員不算
cat >> "$R/openspec/workplan.yaml" <<'EOF'
      - name: m4
        branch: feat/m4/u
        status: pending
        depends-on: []
        changes:
          - name: t4
            status: pending
EOF
mkcard m4
printf -- '---\npriority: P2\npriority_reason: 先不做\n---\n' > "$R/openspec/changes/m4/inbox.md"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature g --only m3,m4 " "$OPSX_FAKE_LOG"
rm -f "$MEMO"
incident m4 security "tests/auth.test.sh 第 3 案：未登入可讀 /admin"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature g --only m4,m3 " "$OPSX_FAKE_LOG"
rm -f "$MEMO"
printf -- '---\npriority: P2\npriority_reason: 先不做\n---\n' > "$R/openspec/changes/m4/inbox.md"
printf '{"demo/m3":{"mode":"stopped","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m3/u"}}' > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature g --only m4 " "$OPSX_FAKE_LOG"
auto_wp merged
rm -rf "$R/openspec/changes/m4"; rm -f "$MEMO"; printf '{}' > "$DISP"

# feature g 能開工的卡全是 P2：照樣開 session
printf -- '---\npriority: P2\npriority_reason: 先不做\n---\n' > "$R/openspec/changes/m3/inbox.md"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature g --only m3 " "$OPSX_FAKE_LOG"
rm -f "$MEMO"

# 開 session 佔每輪額度、排在單卡派之後：六張單卡派滿，feature g（P1）下輪
mkcard n1 n2 n3 n4 n5 n6 m6
for s in n1 n2 n3 n4 n5 n6; do incident "$s" workaround_exists "手動重跑可過"; done
SIX='{"slug":"n1"},{"slug":"n2"},{"slug":"n3"},{"slug":"n4"},{"slug":"n5"},{"slug":"n6"}'
rm -f "$R/openspec/changes/m3/inbox.md"
cards "[$SIX,{\"slug\":\"m3\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch n')" 6 "六張單卡先派：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep '派滿' "$LOG" | grep -q 'feature g' || fail "feature g 要記派滿：$(cat "$LOG")"
rm -f "$MEMO"

# feature g 的卡是 P0：單卡派滿也照開 session
incident m3 security "tests/auth.test.sh 第 3 案：未登入可讀 /admin"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "P0 不佔每輪上限：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO" "$R/openspec/changes/m3/inbox.md"

# 開失敗不佔額度：五張單卡、兩個 feature 都 ready、每個派工都失敗，第二個 feature 照樣去開
auto_wp merged
cat >> "$R/openspec/workplan.yaml" <<'EOF'
  - name: g2
    depends-on: [m1]
    prs:
      - name: m6
        branch: feat/m6/u
        status: pending
        depends-on: []
        changes:
          - name: t6
            status: pending
EOF
cards '[{"slug":"n1"},{"slug":"n2"},{"slug":"n3"},{"slug":"n4"},{"slug":"n5"},{"slug":"m3"},{"slug":"m6"}]'
OPSX_TEST_FAIL_dispatch="dispatch: boom" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature')" 2 "第一個 session 開失敗不佔額度：$(cat "$OPSX_FAKE_LOG")"
auto_wp merged
rm -rf "$R/openspec/changes/n1" "$R/openspec/changes/n2" "$R/openspec/changes/n3" "$R/openspec/changes/n4" "$R/openspec/changes/n5" "$R/openspec/changes/n6" "$R/openspec/changes/m6"
rm -f "$MEMO"; printf '{}' > "$DISP"

# session-dispatch「session 不接的卡照單卡派」：g 代管，但 session 只接有 tasks.md、change 沒做完、依賴滿足的主 change；
# 不接的卡不能記「由那個 session 做」然後永遠不派
m4_wp() { # <t4 的 status> <m4 的 depends-on>
  auto_wp merged
  cat >> "$R/openspec/workplan.yaml" <<EOF
      - name: m4
        branch: feat/m4/u
        status: pending
        depends-on: [$2]
        changes:
          - name: t4
            status: $1
  - name: h
    depends-on: []
    prs:
      - name: m5
        branch: feat/m5/u
        status: pending
        depends-on: []
        changes:
          - name: t5
            status: pending
EOF
}
CSTOP='{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:p4","drive_pid":null}'
LIVE3='"demo/m3":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/m3/u"}'
STOP_NOTE="$(cat "$OPSX_ROOT/bin/lib/propose-stop-note.txt")"
solo() { # <期望 opsx dispatch m4 張數> <說明>
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch m4 ')" "$1" "$2：$(cat "$OPSX_FAKE_LOG")"
  assert_not_grep "demo/m4 屬於 feature g" "$LOG"
  rm -f "$MEMO"
}
mkdir -p "$R/openspec/changes/m4"
m4_wp pending ""
# 協調者停下等重派、還沒有 tasks.md（停在 explore）
printf '{"demo/m4":%s}' "$CSTOP" > "$DISP"
cards '[{"slug":"m4","stage":"explore"}]'
solo 1 "協調者停下、沒有 tasks.md 的 m4 照單卡派"
# 討論卡、還沒有 tasks.md
printf '{}' > "$DISP"
cards '[{"slug":"m4","stage":"explore","section":"收件匣","notes":[{"text":"'"$STOP_NOTE"'"}]}]'
solo 1 "沒有 tasks.md 的討論卡 m4 照單卡派"
# 邊界：session 活著也只接有 tasks.md 的卡
printf '{"demo/@g":{%s,"mode":"autopilot"},"demo/m4":%s}' "$AUTO_G" "$CSTOP" > "$DISP"
cards '[{"slug":"m4","stage":"explore"}]'
solo 1 "session 活著、沒有 tasks.md 的 m4 照單卡派"
# 邊界：有 tasks.md、change 都做完
mkcard m4
m4_wp done ""
printf '{"demo/m4":%s}' "$CSTOP" > "$DISP"
cards '[{"slug":"m4","stage":"review"}]'
solo 1 "change 都做完的 m4 照單卡派"
# feature 被活著的單卡 m3 擋住：m4 有 tasks.md、能開工，也照單卡派
m4_wp pending ""
printf '{%s}' "$LIVE3" > "$DISP"
cards '[{"slug":"m4"}]'
solo 1 "g 被單卡 m3 擋住，m4 照單卡派"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
# 反例：依賴 m5 沒合，記等 m5，不記由 session 做
m4_wp pending m5
printf '{}' > "$DISP"
solo 0 "依賴 m5 沒合的 m4 不派"
grep '⏳' "$LOG" | grep 'demo/m4' | grep -q 'm5' || fail "m4 要記等 m5 merged：$(cat "$LOG")"
# 反例：session 會接的卡不單卡派
m4_wp pending ""
printf '{"demo/@g":{%s,"mode":"autopilot"}}' "$AUTO_G" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch m4" "$OPSX_FAKE_LOG"
grep -q 'demo/m4 屬於 feature g，由那個 session 做' "$LOG" || fail "session 會接的 m4 要記由 session 做：$(cat "$LOG")"
rm -f "$MEMO"
# 反例：PR m4 底下第二張卡 w4 跟 m4 同一條分支，session 接 m4 就會做到 w4，不單卡派
auto_wp merged
cat >> "$R/openspec/workplan.yaml" <<'EOF'
      - name: m4
        branch: feat/m4/u
        status: pending
        depends-on: []
        changes:
          - name: m4
            status: pending
          - name: w4
            status: pending
EOF
mkcard w4
cards '[{"slug":"m4"},{"slug":"w4"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch w4" "$OPSX_FAKE_LOG"
grep -q 'demo/w4 屬於 feature g，由那個 session 做' "$LOG" || fail "同 PR 的 w4 要記由 session 做：$(cat "$LOG")"
rm -rf "$R/openspec/changes/w4"; rm -f "$MEMO"
m4_wp pending ""
# 反例：人停的 session 底下，沒有 tasks.md 的卡照舊等
rm "$R/openspec/changes/m4/tasks.md"
printf '{"demo/@g":{%s,"mode":"stopped","stopped_by":"human","stopped_at":"2026-11-07T11:00:00+08:00"},"demo/m4":%s}' "$AUTO_G" "$CSTOP" > "$DISP"
cards '[{"slug":"m4","stage":"explore"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch m4" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
auto_wp merged
rm -rf "$R/openspec/changes/m4"; rm -f "$MEMO"; printf '{}' > "$DISP"; cards '[{"slug":"m3"}]'

# session-dispatch「停了或 pane 已收、worktree 還在的單卡照單卡派」：--only 不交的單卡，session 也不能算它會接，否則兩邊都不派
mkcard m4
m4_wp pending ""
mkdir -p "$R/.claude/worktrees/m4"
M4WT='"agent":"claude","pane":"w1:p4","drive_pid":null,"branch":"feat/m4/u","worktree":"'"$R"'/.claude/worktrees/m4"'
# 停了或 pane 已收的條目，collect 給卡的 dispatch 是 null（gateowed.live_entry）
edge() { # <m4 條目的 mode 等欄位> <說明>
  printf '{"demo/m4":{%s,%s}}' "$M4WT" "$1" > "$DISP"
  cards '[{"slug":"m3"},{"slug":"m4"}]'
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch m4 ')" 1 "$2：$(cat "$OPSX_FAKE_LOG")"
  assert_grep "^opsx dispatch --feature g --only m3 " "$OPSX_FAKE_LOG"
  assert_not_grep "demo/m4 屬於 feature g" "$LOG"
  rm -f "$MEMO"
}
edge '"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot"' "協調者停下、worktree 還在的 m4 照單卡派"
# 邊界：pane 已收、條目沒停，--only 已經不交它
edge '"mode":"autopilot","reaped_at":"2026-12-10T18:44:39+08:00"' "pane 已收、條目沒停、worktree 還在的 m4 照單卡派"
# 反例：人停、worktree 還在的 m4 不派，session 照開只接 m3
printf '{"demo/m4":{%s,"mode":"stopped","stopped_by":"human"}}' "$M4WT" > "$DISP"
cards '[{"slug":"m3"},{"slug":"m4"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch m4" "$OPSX_FAKE_LOG"
assert_grep "^opsx dispatch --feature g --only m3 " "$OPSX_FAKE_LOG"
rmdir "$R/.claude/worktrees/m4"; rm -rf "$R/openspec/changes/m4"; rm -f "$MEMO"; printf '{}' > "$DISP"
auto_wp merged; cards '[{"slug":"m3"}]'

# session-dispatch「session 派失敗到上限，卡改成單卡派」：協調者不再開這個 session，卡等 session 就是永遠等
printf '{"_dispatch_fails":{"demo/@g":2},"_redispatch_failed":{"demo/@g":"%s"},"_fail_start":{"demo/@g":null}}' "$(ago 30)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch m3 ')" 1 "feature g 派失敗到上限，m3 照單卡派：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep 'feature g' "$LOG" | grep '派了 2 次都失敗' | grep -q '卡改成單卡派' || fail "要記 feature g 派失敗到上限、卡改成單卡派：$(cat "$LOG")"
assert_not_grep "demo/m3 屬於 feature g" "$LOG"
# 反例：只失敗過 1 次、還在十分鐘節流內，m3 照舊等 session
printf '{"_dispatch_fails":{"demo/@g":1},"_redispatch_failed":{"demo/@g":"%s"},"_fail_start":{"demo/@g":null}}' "$(ago 3)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep -q 'demo/m3 屬於 feature g，由那個 session 做' "$LOG" || fail "沒到上限 m3 要記由 session 做：$(cat "$LOG")"
assert_not_grep "卡改成單卡派" "$LOG"
# 人在看板重派過 feature（@g 的 started_at 跟失敗時記的不同）：失敗紀錄不算數，m3 回到 session
printf '{"_dispatch_fails":{"demo/@g":2},"_redispatch_failed":{"demo/@g":"%s"},"_fail_start":{"demo/@g":null}}' "$(ago 30)" > "$MEMO"
printf '{"demo/@g":{%s,"mode":"autopilot","reaped_at":"2026-11-07T11:00:00+08:00"}}' "$AUTO_G" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature g --only m3 " "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
assert_not_grep "卡改成單卡派" "$LOG"
rm -f "$MEMO"; printf '{}' > "$DISP"

# session 的 pane 死了、重派也失敗到上限，m3 還是 via @g 的成員條目（分支在 session 的 worktree 裡，dispatch_new 不派）：
# log 的「卡改成單卡派」只列真的會單卡派的 m4，m3 記要人看
mkcard m4
m4_wp pending ""
FAILED2='{"_dispatch_fails":{"demo/@g":2},"_redispatch_failed":{"demo/@g":"%s"},"_fail_start":{"demo/@g":null}}'
# 失敗時 dispatch_failed 記下 @g 條目當時的 started_at，跟條目一樣就不算人在看板重派過
printf '{"_dispatch_fails":{"demo/@g":2},"_redispatch_failed":{"demo/@g":"%s"},"_fail_start":{"demo/@g":"2026-11-07T10:00:00+08:00"}}' "$(ago 30)" > "$MEMO"
printf '{"demo/@g":{%s,"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot"},"demo/m3":{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m3/u"}}' "$AUTO_G" > "$DISP"
cards '[{"slug":"m3","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p9","feature":"g","drive_pid":null},"agent_status":"unknown"},{"slug":"m4"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
assert_eq "$(count '^opsx dispatch m4 ')" 1 "沒有條目的 m4 照單卡派：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep '卡改成單卡派' "$LOG" | grep 'm4' | grep -qv 'm3' || fail "卡改成單卡派只列 m4：$(cat "$LOG")"
grep 'feature g' "$LOG" | grep 'm3' | grep -q '還掛在 session 條目上，要人看' || fail "m3 要記還掛在 session 條目上、要人看：$(cat "$LOG")"
rm -f "$MEMO"

# design Risks：失敗到上限、m3 已經單卡派著，人在看板重派 feature（@g 的 started_at 跟失敗時不同）：
# session 仍被活著的 m3 擋住，log 記 m3 已經單卡派著，能開工的 m4 照單卡派
printf "$FAILED2" "$(ago 30)" > "$MEMO"
printf '{"demo/@g":{%s,"mode":"autopilot","reaped_at":"2026-11-07T11:00:00+08:00"},%s}' "$AUTO_G" "$LIVE3" > "$DISP"
cards '[{"slug":"m3","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null}},{"slug":"m4"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep '已經單卡派' "$LOG" | grep 'feature g' | grep -q 'm3' || fail "人重派後要記 m3 已經單卡派著：$(cat "$LOG")"
assert_eq "$(count '^opsx dispatch m4 ')" 1 "被單卡擋住時 m4 照單卡派：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
assert_not_grep "卡改成單卡派" "$LOG"
rm -rf "$R/openspec/changes/m4"; auto_wp merged; cards '[{"slug":"m3"}]'
rm -f "$MEMO"; printf '{}' > "$DISP"

# 根 feature r（沒有 depends-on 欄位）有兩個 PR：由 session 代管，r1、r2 不單卡派
root_wp() { # <r1 的 status>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: r
    prs:
      - name: r1
        branch: feat/r1/u
        status: $1
        depends-on: []
        changes:
          - name: r1
            status: pending
      - name: r2
        branch: feat/r2/u
        status: pending
        depends-on: []
        changes:
          - name: r2
            status: pending
  - name: s
    depends-on: []
    prs:
      - name: s1
        branch: feat/s1/u
        status: pending
        depends-on: []
        changes:
          - name: s1
            status: pending
EOF
}
root_wp pending
mkcard r1 r2 s1
cards '[{"slug":"r1"},{"slug":"r2"},{"slug":"s1"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature r ')" 1 "多 PR 根 feature 開一次 session：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^opsx dispatch --feature r --only r1,r2 --agent claude --mode autopilot --repo $R\$" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch r1 " "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch r2 " "$OPSX_FAKE_LOG"
assert_not_grep "KeyError" "$LOG"
# 只有一個 PR 的根 feature s（depends-on: []）：照單卡派，不開 session
assert_grep "^opsx dispatch s1 --agent claude" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch --feature s " "$OPSX_FAKE_LOG"
rm -f "$MEMO"

# 已合的 r1 也算進 PR 數：r 照樣由 session 代管，只交出 r2
root_wp merged
cards '[{"slug":"r2"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature r --only r2 " "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch r2 " "$OPSX_FAKE_LOG"
rm -f "$MEMO"

# r1 單卡派過、停了但 worktree 還在：只把 r1 從 --only 拿掉，r 照開 session，不讓整個 feature 卡住
root_wp pending
mkdir -p "$R/.claude/worktrees/r1"
printf '{"demo/r1":{"mode":"stopped","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/r1/u","worktree":"%s"}}' "$R/.claude/worktrees/r1" > "$DISP"
cards '[{"slug":"r2"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature r --only r2 " "$OPSX_FAKE_LOG"
grep 'feature r 不交 r1' "$LOG" | grep -q '停了但 worktree 還在' || fail "要記 r1 停了但 worktree 還在：$(cat "$LOG")"
! grep 'feature r 不交 r1' "$LOG" | grep -q '放掉' || fail "停掉的 r1 不能記成放掉：$(cat "$LOG")"
rm -f "$MEMO"

# r1 被 opsx release 放掉、worktree 還在，pane 收了或還沒收（session-dispatch「放掉的單卡不擋整個 feature」兩張 Examples 表）：
# 只把 r1 從 --only 拿掉，r 照開 session，log 不說 r1 已經單卡派著
printf '{"demo/r1":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/r1/u","worktree":"%s","released_at":"2026-12-10T18:41:00+08:00","reaped_at":"2026-12-10T18:44:39+08:00"}}' "$R/.claude/worktrees/r1" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature r --only r2 " "$OPSX_FAKE_LOG"
assert_not_grep "已經單卡派" "$LOG"
grep 'feature r 不交 r1' "$LOG" | grep -q '放掉' || fail "pane 已收：要記 r1 放掉了：$(cat "$LOG")"
! grep 'feature r 不交 r1' "$LOG" | grep -q '停了' || fail "pane 已收：放掉的 r1 不能記成停了：$(cat "$LOG")"
rm -f "$MEMO"
printf '{"demo/r1":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/r1/u","worktree":"%s","released_at":"2026-12-10T18:41:00+08:00"}}' "$R/.claude/worktrees/r1" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature r --only r2 " "$OPSX_FAKE_LOG"
assert_not_grep "已經單卡派" "$LOG"
grep 'feature r 不交 r1' "$LOG" | grep -q '放掉' || fail "pane 還沒收：要記 r1 放掉了：$(cat "$LOG")"
! grep 'feature r 不交 r1' "$LOG" | grep -q '停了' || fail "pane 還沒收：放掉的 r1 不能記成停了：$(cat "$LOG")"
rm -f "$MEMO"

# r1 的 pane 被 reap 收了、條目沒停也沒放掉、worktree 還在：只把 r1 從 --only 拿掉，log 記它照單卡派
printf '{"demo/r1":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/r1/u","worktree":"%s","reaped_at":"2026-12-10T18:44:39+08:00"}}' "$R/.claude/worktrees/r1" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature r --only r2 " "$OPSX_FAKE_LOG"
grep 'feature r 不交 r1' "$LOG" | grep -q 'pane 已收、條目沒停，worktree 還在，照單卡派' || fail "pane 已收的 r1 要記照單卡派：$(cat "$LOG")"
assert_not_grep "停了但 worktree 還在" "$LOG"
assert_not_grep "要人看" "$LOG"
rm -f "$MEMO"
# 同樣的 r1，但 worktree 已不在（design D5）：沒有分支被佔，r1 留在 --only 交給 session，不記要人看
printf '{"demo/r1":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/r1/u","worktree":"%s","reaped_at":"2026-12-10T18:44:39+08:00"}}' "$R/.claude/worktrees/r1-gone" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch --feature r --only r1,r2 " "$OPSX_FAKE_LOG"
assert_not_grep "要人看" "$LOG"
rm -f "$MEMO"; printf '{"demo/r1":{"mode":"stopped","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/r1/u","worktree":"%s"}}' "$R/.claude/worktrees/r1" > "$DISP"

# r1 是 coordinator 自己 parked 的（gate 已答、條目 stopped、worktree 在）：照舊單卡重派，不因 r 由 session 代管就永遠沒人派
printf '{"_parked":{"demo/r1":{"at":"2026-11-10T10:00:00+08:00","gate":"g9","merged":[],"answered":true}},"_redispatched":{}}' > "$MEMO"
cards '[{"slug":"r1","section":"待處理"},{"slug":"r2"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch r1 --agent claude" "$OPSX_FAKE_LOG"
rmdir "$R/.claude/worktrees/r1"; rm -f "$MEMO"; printf '{}' > "$DISP"

# 根 feature s 多一個 P2 的 PR s2：P2 不算數，s 不改成 session 代管，s1、s2 照單卡派（session-dispatch「多一個 P2 的 PR 不改成 session 代管」）
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: s
    depends-on: []
    prs:
      - name: s1
        branch: feat/s1/u
        status: pending
        depends-on: []
        changes:
          - name: s1
            status: pending
      - name: s2
        branch: feat/s2/u
        status: pending
        depends-on: []
        changes:
          - name: s2
            status: pending
EOF
mkcard s1 s2
printf -- '---\ntype: 功能\nsource: me\npriority: P2\npriority_reason: 自動掛進 workplan，維持 P2\n---\n' > "$R/openspec/changes/s2/inbox.md"
cards '[{"slug":"s1"},{"slug":"s2"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch s1 --agent claude" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch --feature s " "$OPSX_FAKE_LOG"
assert_grep "^opsx dispatch s2 --agent claude" "$OPSX_FAKE_LOG"
rm -f "$MEMO"
# s2 升成 P1：兩個算數的 PR，改由 session 代管（「P2 的 PR 升成 P1 後改由 session 代管」）
printf -- '---\ntype: 功能\nsource: me\npriority: P1\npriority_reason: 人升的\n---\n' > "$R/openspec/changes/s2/inbox.md"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature s ')" 1 "s2 升 P1 後開一次 session：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep "^opsx dispatch s1 " "$OPSX_FAKE_LOG"
rm -f "$MEMO"
# session @s 還活著時 s2 降回 P2：維持 session 代管，不改成單卡派 s1（workplan-attach D13）
printf '{"demo/@s":{"mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null,"worktree":"%s"}}' "$R/.claude/worktrees/s" > "$DISP"
printf -- '---\ntype: 功能\nsource: me\npriority: P2\npriority_reason: 人降的\n---\n' > "$R/openspec/changes/s2/inbox.md"
round || fail "rc: $(cat "$FX/out")"
assert_not_grep "^opsx dispatch s1 " "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch --feature s " "$OPSX_FAKE_LOG"
printf '{}' > "$DISP"
rm -rf "$R/openspec/changes/s1" "$R/openspec/changes/s2"; rm -f "$MEMO"

# feature 名稱不是合法的 agent 名、底下 2 個 PR：不算 session 代管，照單卡派，log 記 ?? 與名稱
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: Bad_X
    prs:
      - name: r1
        branch: feat/r1/u
        status: pending
        depends-on: []
        changes:
          - name: r1
            status: pending
      - name: r2
        branch: feat/r2/u
        status: pending
        depends-on: []
        changes:
          - name: r2
            status: pending
EOF
cards '[{"slug":"r1"},{"slug":"r2"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch r1 --agent claude" "$OPSX_FAKE_LOG"
assert_grep "^opsx dispatch r2 --agent claude" "$OPSX_FAKE_LOG"
grep '??' "$LOG" | grep -q 'Bad_X' || fail "不合法的 feature 名要記 ??：$(cat "$LOG")"
rm -rf "$R/openspec/changes/r1" "$R/openspec/changes/r2" "$R/openspec/changes/s1"; rm -f "$MEMO"

cp "$WP0" "$R/openspec/workplan.yaml"
rm -rf "$R/openspec/changes/m3"; rm -f "$MEMO"; printf '{}' > "$DISP"

# --- 用量上限暫停（usage-limit-pause）---
AR="$FX/agent-read.txt"; export OPSX_TEST_AGENT_READ="$AR"
ahead() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()+datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
LIMIT_MSG='Usage limit reached · continuing automatically at 7pm · esc to cancel'
idle() { printf '{"slug":"%s","section":"進行中","dispatch":%s,"agent_status":"idle"}' "$1" "$D"; }
rm -f "$MEMO"; printf '{"demo/r1":%s,"demo/r2":%s}' "$D" "$D" > "$DISP"

# 到上限：不派、不答、不重派，通知一次，第二輪不再通知
printf '%s\n' "$LIMIT_MSG" > "$AR"
GATE='{"type":"等待授權","gate_id":"g1","action":"push","question":"要 push","recommended":null,"options":["這次"]}'
LC="[$(idle r1),{\"slug\":\"r2\",\"section\":\"待處理\",\"dispatch\":$D,\"agent_status\":\"idle\",\"waiting\":$GATE},{\"slug\":\"r3\",\"section\":\"進行中\",\"dispatch\":$D,\"agent_status\":\"unknown\"},{\"slug\":\"q1\"}]"
cards "$LC"
round || fail "rc: $(cat "$FX/out")"
for w in '^opsx dispatch' '^opsx answer' '^opsx stop'; do assert_eq "$(count "$w")" 0 "暫停不動 ${w}：$(cat "$OPSX_FAKE_LOG")"; done
assert_eq "$(count '^notification show')" 1 "進入暫停通知一次：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _usage_limit resets_at)" ] || fail "memo 要記 resets_at：$(cat "$MEMO")"
assert_grep "預計 $(memo_get _usage_limit resets_at | cut -c6-10) 19:00 恢復" "$OPSX_FAKE_LOG"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "第二輪仍暫停"
assert_eq "$(count '^notification show')" 0 "第二輪不再通知：$(cat "$OPSX_FAKE_LOG")"

# 重置時刻已過、畫面乾淨：恢復派卡、通知一次、不代送繼續
printf 'ok\n' > "$AR"
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s"}}' "$(ago 70)" "$(ago 10)" > "$MEMO"
cards "[$(idle r1),{\"slug\":\"q1\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "恢復後派卡：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show')" 1 "恢復通知一次"
assert_eq "$(grep '^agent prompt' "$OPSX_FAKE_LOG" | grep -vc '^agent prompt opsx-coordinator ' || true)" 0 "不代送繼續（送協調者 session 的通知不算）"
assert_eq "$(memo_get _usage_limit resets_at)" "" "恢復後清掉 _usage_limit"

# 畫面乾淨就恢復，不看記下的重置時刻（10 分鐘前、null、一小時後、三天後）
for resets in "\"$(ago 10)\"" null "\"$(ahead 60)\"" "\"$(ahead 4320)\""; do
  printf '{"_usage_limit":{"seen_at":"%s","resets_at":%s,"panes":["w1:p1"]}}' "$(ago 10)" "$resets" > "$MEMO"
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch q1 ')" 1 "resets_at=$resets 畫面乾淨要派：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^notification show \[usage-limit\] 用量已重置')" 1 "resets_at=$resets 恢復通知一次：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(memo_get _usage_limit seen_at)" "" "resets_at=$resets 恢復後清掉 _usage_limit：$(cat "$MEMO")"
  assert_eq "$(grep '^agent prompt' "$OPSX_FAKE_LOG" | grep -vc '^agent prompt opsx-coordinator ' || true)" 0 "resets_at=$resets 不代送繼續"
done

# 重置時刻已過但畫面仍顯示訊息：繼續暫停（反例）
printf '%s\n' "$LIMIT_MSG" > "$AR"
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s"}}' "$(ago 70)" "$(ago 10)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "畫面仍顯示訊息不派：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _usage_limit seen_at)" ] || fail "畫面仍顯示訊息要留著暫停紀錄：$(cat "$MEMO")"
assert_eq "$(count '^notification show \[usage-limit\] 用量已重置')" 0 "畫面仍顯示訊息不送恢復通知"
printf 'ok\n' > "$AR"

# 記過訊息的 pane 這輪畫面讀不到：算沒顯示訊息，暫停解除
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s","panes":["w1:p1"]}}' "$(ago 10)" "$(ahead 60)" > "$MEMO"
OPSX_TEST_AGENT_READ_FAIL=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "讀不到畫面照樣恢復派卡：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show \[usage-limit\] 用量已重置')" 1 "讀不到畫面送一次恢復通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(memo_get _usage_limit seen_at)" "" "讀不到畫面恢復後清掉 _usage_limit：$(cat "$MEMO")"

# 警告（grace allowance）不算暫停
rm -f "$MEMO"
printf 'Usage limit reached; a short grace allowance remains, then this turn is cut off without warning.\n' > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "警告照派"
assert_eq "$(memo_get _usage_limit seen_at)" "" "警告不記暫停"

# 讀不出時刻：不猜，記 ??、通知一次、不派；訊息不見了才恢復
rm -f "$MEMO"
printf 'Usage limit reached · something new\n' > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "讀不出時刻不派"
grep '??' "$LOG" | grep -q '用量' || fail "要記 ?? 含用量：$(cat "$LOG")"
assert_eq "$(count '^notification show')" 1 "讀不出時刻通知一次"
printf 'ok\n' > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "訊息不見了就恢復"

# 週上限的重置日已過（重置後才第一次看到）：已重置，不暫停，照派
rm -f "$MEMO"
python3 -I -c 'import datetime; d = datetime.datetime.now() - datetime.timedelta(days=1); print("You’ve hit your weekly limit · resets %s %d at 9am" % (["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"][d.month - 1], d.day))' > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "重置日已過照派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(memo_get _usage_limit seen_at)" "" "重置日已過不記暫停"
printf 'ok\n' > "$AR"

# working 的 agent 不讀畫面
rm -f "$MEMO"
printf '%s\n' "$LIMIT_MSG" > "$AR"
cards '[{"slug":"r1","section":"進行中","dispatch":'"$D"',"agent_status":"working"},{"slug":"q1"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^agent read')" 0 "working 不讀"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "只有 working 的 agent：不暫停"
printf 'ok\n' > "$AR"

# parse_usage_limit：固定 now 下直接比對輸出（時刻照時鐘算、外來文字不算、分鐘不合法不當掉）
python3 -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "parse_usage_limit 的案例有錯"
import datetime, sys
sys.path.insert(0, sys.argv[1])
import coordinate
tz = datetime.timezone(datetime.timedelta(hours=8))
def at(day, h, m=0):
    return datetime.datetime(2026, 11, day, h, m, tzinfo=tz)
CONT = "Usage limit reached · continuing automatically at %s · esc to cancel"
cases = [
    (CONT % "7pm", at(10, 20), (True, at(11, 19))),
    (CONT % "7pm", at(10, 18), (True, at(10, 19))),
    (CONT % "12am", at(10, 20), (True, at(11, 0))),
    (CONT % "12pm", at(10, 8), (True, at(10, 12))),
    ("Usage limit reached · limit resets 7:30pm", at(10, 18), (True, at(10, 19, 30))),
    ("  ⎿  Usage limit reached · limit resets 7pm", at(10, 18), (True, at(10, 19))),
    (CONT % "7:99pm", at(10, 18), (True, None)),
    ("Usage limit reached · something new", at(10, 18), (True, None)),
    ("LIMIT_MSG='Usage limit reached · continuing automatically at 7pm'", at(10, 18), (False, None)),
    ("+USAGE_LIMIT = \"Usage limit reached\"", at(10, 18), (False, None)),
    ("Usage limit reached; a short grace allowance remains, then this turn is cut off", at(10, 18), (False, None)),
    ("Usage limit reached again · continuing automatically at 7pm · esc to cancel", at(10, 18), (True, at(10, 19))),
    ("- Usage limit reached · limit resets 7pm", at(10, 18), (False, None)),
    ("> Usage limit reached · limit resets 7pm", at(10, 18), (False, None)),
    ("+Usage limit reached · limit resets 7pm", at(10, 18), (False, None)),
    ("`Usage limit reached · limit resets 7pm`", at(10, 18), (False, None)),
    ("⏺ Usage limit reached 的偵測", at(10, 18), (False, None)),
    ("Usage limit reached 的偵測", at(10, 18), (False, None)),
    # 週上限：重置時刻帶月日，照畫面上的日期算；日期在 now 之前是明年
    ("You've hit your weekly limit · resets Nov 21 at 11pm", at(18, 15), (True, at(21, 23))),
    ("You’ve hit your weekly limit · resets Nov 21 at 9:30am", at(18, 15), (True, at(21, 9, 30))),
    ("You've hit your weekly limit · resets Jan 2 at 11pm", datetime.datetime(2026, 12, 30, 15, tzinfo=tz),
     (True, datetime.datetime(2027, 1, 2, 23, tzinfo=tz))),
    # 重置時刻已過、在半年內：已重置，照畫面上的日期回傳，不算成明年
    ("You've hit your weekly limit · resets Nov 21 at 11pm", at(22, 9), (True, at(21, 23))),
    ("You've hit your weekly limit · resets Nov 18 at 9am", at(18, 15), (True, at(18, 9))),
    ("You've hit your weekly limit · resets soon", at(18, 15), (True, None)),
    ("Usage limit reached · limit resets 7pm", at(18, 15), (True, at(18, 19))),
    ("`You've hit your weekly limit · resets Nov 21 at 11pm`", at(18, 15), (False, None)),
]
for text, now, want in cases:
    got = coordinate.parse_usage_limit(text, now)
    assert got == want, "%r at %s: want %s got %s" % (text, now, want, got)
PY

# 暫停過了重置時刻 30 分鐘、pane 還顯示訊息：通知一次，不派
rm -f "$MEMO"
printf '%s\n' "$LIMIT_MSG" > "$AR"
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s"}}' "$(ago 100)" "$(ago 40)" > "$MEMO"
cards "[$(idle r1),{\"slug\":\"q1\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "過了重置時刻仍顯示訊息：照暫停"
assert_grep '^notification show \[usage-limit\] 重置時刻過了' "$OPSX_FAKE_LOG"
assert_grep 'w1:p1' "$OPSX_FAKE_LOG"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "仍暫停的通知只送一次"
# 過期那輪的 log 要有 ??
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s"}}' "$(ago 100)" "$(ago 40)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep -q '重置時刻已過' || fail "過期要記 ??：$(cat "$LOG")"
# 還沒過 30 分鐘（10 分鐘前重置）pane 還顯示：不通知
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s"}}' "$(ago 70)" "$(ago 10)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "未過 30 分鐘不通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch')" 0 "未過 30 分鐘仍暫停"
# 重置時刻讀不出（null）：從進入暫停起算，40 分鐘仍顯示就通知一次，之後不再通知
printf 'Usage limit reached · something new\n' > "$AR"
printf '{"_usage_limit":{"seen_at":"%s","resets_at":null}}' "$(ago 40)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "null 時刻仍暫停"
assert_grep '^notification show \[usage-limit\] 重置時刻過了' "$OPSX_FAKE_LOG"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "null 的過期通知只送一次"
printf '{"_usage_limit":{"seen_at":"%s","resets_at":null}}' "$(ago 10)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "null 且未滿 30 分鐘不通知"
rm -f "$MEMO"; printf 'ok\n' > "$AR"

# 起算點取較早的那個（specs/coordinate-runtime-edges「用量上限過期通知的起算點有上限」，Scenario Outline 每列一個）
# stale_row <記下的重置時刻：進入暫停後幾分鐘，none 是讀不出> <現在是進入暫停後幾分鐘> <送|不送>
stale_row() {
  local resets=null
  [ "$1" = none ] || resets="\"$(ahead $(( $1 - $2 )))\""
  rm -f "$MEMO"; printf '%s\n' "$LIMIT_MSG" > "$AR"
  printf '{"_usage_limit":{"seen_at":"%s","resets_at":%s}}' "$(ago "$2")" "$resets" > "$MEMO"
  cards "[$(idle r1),{\"slug\":\"q1\"}]"
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch')" 0 "重置 $1、經過 $2 分鐘仍顯示上限：照暫停"
  if [ "$3" = 送 ]; then want=1; else want=0; fi
  assert_eq "$(count '^notification show \[usage-limit\] 重置時刻過了仍暫停')" "$want" "重置 $1、經過 $2 分鐘：$3：$(cat "$OPSX_FAKE_LOG")"
}
# 一般場景
stale_row 120 151 送
stale_row 120 130 不送
stale_row 4320 331 送
stale_row none 31 送
# 邊界場景
stale_row 4320 329 不送
stale_row 300 331 送
# 畫面不再顯示上限就恢復，不送過期通知（反例）
rm -f "$MEMO"; printf 'ok\n' > "$AR"
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s","panes":["w1:p1"]}}' "$(ago 360)" "$(ahead $((4320 - 360)))" > "$MEMO"
cards "[$(idle r1),{\"slug\":\"q1\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "畫面不再顯示上限就恢復派卡：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '重置時刻過了仍暫停')" 0 "恢復時不送過期通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; printf 'ok\n' > "$AR"

# --- 同時上限：工作中的 pane 數（<state>/max-working，沒有這個檔是 8）。驗收：specs/dispatch-concurrency/spec.md ---
MW="$OPSX_STATE_DIR/max-working"; rm -f "$MW"; rm -f "$MEMO"; printf '{}' > "$DISP"
export OPSX_TEST_HERDR_AGENTS="$FX/cap-agents.json"
# panes ['<JSON 陣列>']：照 collect.json 裡派出去的卡寫 dispatch.json 條目與 herdr agent list。條目的 worktree 是 $FX/wt/<pane>，
# 同一個 pane 的條目共用它；卡的 agent_status 是 null 或 unknown 時 herdr 沒有這個 pane 的 agent，其他的 agent cwd 在 worktree 底下。
# 陣列每一項 {"key","pane","status"} 照 key 蓋過或補上一筆：entry 的欄位併進條目（值 null 是拿掉那個欄位），cwd、fg 換掉 agent 的 cwd、foreground_cwd，
# listed 為 true 時 status 是 unknown 也把 agent 寫進 herdr agent list
panes() {
  python3 -I - "$OPSX_TEST_COLLECT_JSON" "$FX/wt" "${1:-[]}" "$DISP" "$OPSX_TEST_HERDR_AGENTS" <<'PY'
import json, os, sys
collect, wtroot, given, disp, agents_path = sys.argv[1], sys.argv[2], json.loads(sys.argv[3]), sys.argv[4], sys.argv[5]
with open(collect) as f:
    items = {"%s/%s" % (c["repo"], c["slug"]): {"pane": c["dispatch"]["pane"], "status": c["agent_status"]} for c in json.load(f)["cards"] if c["dispatch"]}
for g in given:
    items.setdefault(g["key"], {}).update(g)
entries, agents = {}, {}
for key, i in items.items():
    wt = os.path.join(wtroot, i["pane"].replace(":", "_"))
    os.makedirs(wt, exist_ok=True)
    e = {"mode": "autopilot", "agent": "claude", "pane": i["pane"], "drive_pid": None, "worktree": wt}
    for k, v in i.get("entry", {}).items():
        if v is None:
            del e[k]
        else:
            e[k] = v
    entries[key] = e
    if (i["status"] not in (None, "unknown") or i.get("listed")) and i["pane"] not in agents:
        cwd = i.get("cwd", os.path.join(wt, "src"))
        agents[i["pane"]] = {"agent": "claude", "pane_id": i["pane"], "agent_status": i["status"], "cwd": cwd, "foreground_cwd": i.get("fg", cwd)}
with open(disp, "w") as f:
    json.dump(entries, f)
with open(agents_path, "w") as f:
    json.dump({"id": "cli:agent:list", "result": {"agents": list(agents.values()), "type": "agent_list"}}, f)
PY
}
# held <slug> <agent_status> [pane]：派出去的卡，pane 預設 w1:<slug>。drive 已收工（drive_ended），
# 這輪不補 drive：補 drive 也算每輪派數，名額案例只數 pane
held() { printf '{"slug":"%s","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"%s","drive_pid":null,"drive_ended":"已合併"},"agent_status":"%s"}' "$1" "${3:-w1:$1}" "$2"; }
# held_n <n> <agent_status>：n 張 held 卡 h1…hn，各自一個 pane，結尾帶逗號
held_n() { local i; for i in $(seq 1 "$1"); do printf '%s,' "$(held "h$i" "$2")"; done; }
# waitc <slug> <agent_status> <section> <hold JSON> [pane] [stopped JSON]：跟 held 一樣派出去的卡，另給 collect 的分區與 hold
waitc() { printf '{"slug":"%s","section":"%s","hold":%s,"stopped":%s,"dispatch":{"mode":"autopilot","agent":"claude","pane":"%s","drive_pid":null,"drive_ended":"已合併"},"agent_status":"%s"}' "$1" "$3" "$4" "${6:-null}" "${5:-w1:$1}" "$2"; }
# waitc_n <n> <agent_status> <section> <hold JSON> <slug 前綴>：n 張 waitc 卡 <前綴>1…<前綴>n，各自一個 pane，結尾帶逗號
waitc_n() { local i; for i in $(seq 1 "$1"); do printf '%s,' "$(waitc "$5$i" "$2" "$3" "$4")"; done; }
# full <名額> <上限>：log 記了這一輪數到的名額與上限
full() { grep -qF "同時在跑 $1 個 pane，達上限 $2" "$LOG" || fail "要記同時在跑 $1 個 pane，達上限 $2：$(cat "$LOG")"; }
# 名額怎麼數：一般場景
cards "[$(held_n 8 working){\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "8 個 working pane 佔滿：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 8 idle){\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "8 個 idle pane 照佔滿：$(cat "$OPSX_FAKE_LOG")"
full 8 8
# 名額欄用上限驗數字：上限 1 時名額 0 只派得出 q1、q2 記達上限 1；等合併與等 CI 那列上限 5 時名額 4 只派得出 q1
printf '1\n' > "$MW"
cards "[$(held_n 8 done){\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "q1" "8 個 done pane 名額是 0：$(cat "$OPSX_FAKE_LOG")"
full 1 1
cards "[$(waitc_n 8 idle 待處理 null w){\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "q1" "卡都在待處理的 idle pane 名額是 0：$(cat "$OPSX_FAKE_LOG")"
full 1 1
# 等你審的卡不占名額（specs/user-review-stage）：pane 還沒收掉時，上限 1 也派得出下一張
cards "[$(waitc rv idle 待處理 null | sed 's/^{/{"stage":"wait",/'),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "q1" "等你審的卡不占名額：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MW"
cards "[$(held_n 3 working)$(waitc_n 5 idle 等待中 '"等背景工作"' b){\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "等背景工作的 idle pane 照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 3 working)$(waitc_n 5 idle 等待中 '"等協調者"' c){\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "等協調者的 idle pane 照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
printf '5\n' > "$MW"
cards "[$(held_n 4 working)$(waitc_n 2 idle 等待中 '"等 b 合併"' m)$(waitc_n 2 idle 等待中 '"等 CI"' ci){\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "q1" "等合併與等 CI 讓出名額，名額是 4：$(cat "$OPSX_FAKE_LOG")"
full 5 5
rm -f "$MW"
cards "[$(held_n 7 working){\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "7 個 pane 還有名額：$(cat "$OPSX_FAKE_LOG")"
# P2 受同時上限擋（Scenario Outline，max-working 8）：工作中 0、7 個派出，8 個不派、log 記達上限
cards '[{"slug":"card-p2"}]'; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch card-p2 ')" 1 "0 個 working pane 時 P2 派出：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 7 working){\"slug\":\"card-p2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch card-p2 ')" 1 "7 個 working pane 時 P2 派出：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 8 working){\"slug\":\"card-p2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "8 個 working pane 時 P2 不派：$(cat "$OPSX_FAKE_LOG")"
grep 'card-p2' "$LOG" | grep -q '達上限' || fail "要記一行含 card-p2 與達上限：$(cat "$LOG")"
cards "[$(held_n 6 working)$(held s1 idle w1:sess),$(held s2 working w1:sess),$(held s3 idle w1:sess),{\"slug\":\"q1\"}]"; panes '[{"key":"demo/@sess","pane":"w1:sess","status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "session 代管三張只算一個 pane：$(cat "$OPSX_FAKE_LOG")"
# apply 之前在進行中的卡照常保底（column-pre-apply-running）：grill 站 pane 在工作，collect 分到進行中。
# 它照佔名額；重開紀錄不因它不在待指派而歸零，閒下來回到待指派、閒滿 15 分鐘照常 relaunch，重開次數接著算
PRE='{"slug":"pre1","section":"SECTION","stage":"grill","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:pre1","drive_pid":null,"drive_ended":"已合併"},"agent_status":"STATUS"}'
PRE_W="${PRE/SECTION/進行中}"; PRE_I="${PRE/SECTION/待指派}"
printf '1\n' > "$MW"; printf '{"_revived":{"demo/pre1":{"n":1,"stage":"grill"}}}' > "$MEMO"
cards "[${PRE_W/STATUS/working},{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "進行中的 grill 卡佔名額：$(cat "$OPSX_FAKE_LOG")"
full 1 1
assert_eq "$(jq -r '._revived["demo/pre1"].n' "$MEMO")" 1 "進行中的 grill 卡重開紀錄不歸零：$(cat "$MEMO")"
rm -f "$MW"
jq --arg t "$(ago 15)" '._stuck["demo/pre1"] = $t' "$MEMO" > "$FX/memo.tmp"; mv "$FX/memo.tmp" "$MEMO"
cards "[${PRE_I/STATUS/idle}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx relaunch pre1 ') $(count '^opsx (dispatch|stop) pre1 ')" "1 0" "閒下來的 grill 卡照常 relaunch：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(jq -r '._revived["demo/pre1"].n' "$MEMO")" 2 "重開次數接著算：$(cat "$MEMO")"
rm -f "$MEMO"
# 名額怎麼數：邊界場景
MR1='{"slug":"mr1","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:mr1","drive_pid":null},"agent_status":"STATUS","mr":{"url":"https://github.com/o/r/pull/9","state":"pending","head_sha":"abc","conditions":{},"merged_at":null}}'
cards "[$(held_n 7 working)${MR1/STATUS/working},{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "等合併、agent working 的卡佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 7 working)$(waitc wm working 等待中 '"等 b 合併"'),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "hold 是等 b 合併、agent working 的卡讓出名額：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 7 working)$(waitc wb blocked 待處理 null),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "blocked 在待處理的卡讓出名額：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 7 working)$(waitc wt idle 等待中 '"等 agent 接手"'),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "等 agent 接手的卡照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 7 working)$(waitc wr idle 等待中 '"等協調者"' w1:wr "{\"reason\":\"等 reviewer 回覆\",\"at\":\"$(ago 5)\"}"),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "停住原因對不到讓出條件的卡照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
# 停住超過上限協調者會在卡上開 stale-wait gate，卡目錄要在
mkcard wg
cards "[$(held_n 7 working)$(waitc wg done 等待中 '"等背景工作"' w1:wg "{\"reason\":\"等背景工作（bash tests/run.sh）\",\"at\":\"$(ago 180)\"}"),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "等背景工作停住 3 小時、agent done 不佔名額：$(cat "$OPSX_FAKE_LOG")"
# 條目停了、agent 還在工作：只靠 mode 判
cards "[$(held_n 7 working){\"slug\":\"st1\",\"section\":\"待處理\",\"dispatch\":null,\"agent_status\":null},{\"slug\":\"q1\"}]"; panes '[{"key":"demo/st1","pane":"w1:st1","status":"working","entry":{"mode":"stopped"}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "stopped 的卡讓出名額：$(cat "$OPSX_FAKE_LOG")"
# 卡已結束：collect 把它的 pane 判成孤兒，不看 agent 狀態都不佔名額。orph <slug> <agent_status> <reason>：collect 的一筆孤兒
orph() { printf '{"pane":"w1:%s","cwd":"%s/wt/w1_%s/src","agent_status":"%s","repo":"demo","slug":"%s","reason":"%s"}' "$1" "$FX" "$1" "$2" "$1" "$3"; }
arc() { printf '{"slug":"%s","section":"進行中","archived":true,"dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:%s","drive_pid":null},"agent_status":"%s"}' "$1" "$1" "$2"; }
cards "[$(held_n 7 working)$(arc ar2 blocked),{\"slug\":\"q1\"}]" '[]' "[$(orph ar2 blocked archived)]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "已歸檔、agent blocked 的孤兒不佔名額：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 7 working)$(arc ar3 idle),{\"slug\":\"q1\"}]" '[]' "[$(orph ar3 idle archived)]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "已歸檔、agent idle 的孤兒在 reap 關之前也不佔名額：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 7 working){\"slug\":\"q1\"}]" '[]' "[$(orph cm1 working card-missing)]"; panes '[{"key":"demo/cm1","pane":"w1:cm1","status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "卡目錄已不在、agent working 的孤兒不佔名額：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 7 working)$(held sp1 idle | sed 's/^{/{"stage":"split",/'),{\"slug\":\"q1\"}]" '[]' "[$(orph sp1 idle split)]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "stage 是 split、agent idle 的孤兒不佔名額：$(cat "$OPSX_FAKE_LOG")"
# 共用 pane 上還有活卡 B：collect 不判孤兒，照佔名額
cards "[$(held_n 7 working)$(arc sha working | sed 's/w1:sha/w1:shab/'),$(held shb working w1:shab),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "共用 pane 上 A 已歸檔、B 還在做，照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 7 working){\"slug\":\"sm1\",\"section\":\"待處理\"},{\"slug\":\"sm2\",\"section\":\"待處理\"},{\"slug\":\"q1\"}]" '[]' "[$(orph sm working session-done | sed 's/"slug":"sm"/"slug":"@sm"/')]"
panes '[{"key":"demo/@sm","pane":"w1:sm","status":"working"},{"key":"demo/sm1","pane":"w1:sm","status":"working","entry":{"mode":"stopped","via":"@sm"}},{"key":"demo/sm2","pane":"w1:sm","status":"working","entry":{"mode":"stopped","via":"@sm"}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "成員全停、session 條目沒停，session pane 照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
# session-done 的 pane agent idle 時 reap 這輪就關，名額先讓出，不看 mode；blocked 照佔
sdone() { # <agent 狀態> <session 條目的 mode> <成員條目：stopped 或 none>
  cards "[$(held_n 7 working){\"slug\":\"q1\"}]" '[]' "[$(orph sm "$1" session-done | sed 's/"slug":"sm"/"slug":"@sm"/')]"
  if [ "$3" = stopped ]; then
    panes "[{\"key\":\"demo/@sm\",\"pane\":\"w1:sm\",\"status\":\"$1\",\"entry\":{\"mode\":\"$2\"}},{\"key\":\"demo/sm1\",\"pane\":\"w1:sm\",\"status\":\"$1\",\"entry\":{\"mode\":\"stopped\",\"via\":\"@sm\"}}]"
  else
    panes "[{\"key\":\"demo/@sm\",\"pane\":\"w1:sm\",\"status\":\"$1\",\"entry\":{\"mode\":\"$2\"}}]"
  fi
  round || fail "rc: $(cat "$FX/out")"
}
sdone idle autopilot none
assert_eq "$(count '^opsx dispatch q1 ')" 1 "成員都已歸檔、agent idle 的 session pane 不佔名額：$(cat "$OPSX_FAKE_LOG")"
sdone idle autopilot stopped
assert_eq "$(count '^opsx dispatch q1 ')" 1 "成員全停、agent idle 的 session pane 不佔名額：$(cat "$OPSX_FAKE_LOG")"
sdone idle interactive none
assert_eq "$(count '^opsx dispatch q1 ')" 1 "interactive、agent idle 的 session pane 也不佔名額：$(cat "$OPSX_FAKE_LOG")"
sdone blocked autopilot none
assert_eq "$(count '^opsx dispatch')" 0 "agent blocked 的 session-done pane 照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 7 working){\"slug\":\"q1\"}]"; panes '[{"key":"other/x1","pane":"w1:x1","status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "collect 沒掃到的 repo 的條目照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 7 working)$(held fo1 idle w1:h1),$(held fo2 working w1:fan),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "9 張卡 8 個 pane，共用的只算一次：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 7 working)$(waitc sa idle 待處理 null w1:shared),$(waitc sb idle 等待中 '"等背景工作"' w1:shared),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "共用 pane 有一張不在等外部就照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 7 working)$(waitc sa idle 待處理 null w1:shared),$(waitc sb idle 等待中 '"等 CI"' w1:shared),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "共用 pane 每張都在等外部才讓出：$(cat "$OPSX_FAKE_LOG")"
# cwd 仍在 worktree 裡，只靠 reaped_at 判
cards "[$(held_n 8 working){\"slug\":\"q1\"}]"; panes '[{"key":"demo/h8","pane":"w1:h8","status":"working","entry":{"reaped_at":"2026-11-17T09:00:00+08:00"}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "有 reaped_at 的條目不佔名額：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 8 working){\"slug\":\"q1\"}]"; panes '[{"key":"demo/h8","pane":"w1:h8","status":"working","cwd":"/elsewhere/repo"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "agent cwd 與 foreground cwd 都不在條目的 worktree 裡不佔名額：$(cat "$OPSX_FAKE_LOG")"
# 只跟 worktree 同前綴的隔壁目錄不算在 worktree 裡
cards "[$(held_n 8 working){\"slug\":\"q1\"}]"; panes "[{\"key\":\"demo/h8\",\"pane\":\"w1:h8\",\"status\":\"working\",\"cwd\":\"$FX/wt/w1_h8-other\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "cwd 在同前綴的隔壁目錄不佔名額：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 8 working){\"slug\":\"q1\"}]"; panes "[{\"key\":\"demo/h8\",\"pane\":\"w1:h8\",\"status\":\"working\",\"cwd\":\"/elsewhere/repo\",\"fg\":\"$FX/wt/w1_h8\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "foreground cwd 在 worktree 裡照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 8 working){\"slug\":\"q1\"}]"; panes '[{"key":"demo/h8","pane":"w1:h8","status":"working","entry":{"worktree":null}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "沒記 worktree 的條目不佔名額：$(cat "$OPSX_FAKE_LOG")"
cards "[$(held_n 8 working){\"slug\":\"q1\"}]"; panes '[{"key":"demo/h8","pane":"w1:h8","status":"unknown","listed":true}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "herdr 列出的 agent 狀態不是 working、idle、blocked、done 時不佔名額：$(cat "$OPSX_FAKE_LOG")"
# 死掉的 pane 不佔名額：10 分鐘內重派過，這輪不再重派
printf '{"_redispatched":{"demo/dead1":"%s"}}' "$(ago 3)" > "$MEMO"
cards "[$(held_n 7 working)$(held dead1 unknown),{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch dead1 ')" 0 "10 分鐘內重派過不再重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "死掉的 pane 讓出名額：$(cat "$OPSX_FAKE_LOG")"
# 本輪重派的 pane 佔名額；重派失敗不佔
rm -f "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch dead1 ')" 1 "死掉的 pane 重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "重派的 pane 佔掉名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
rm -f "$MEMO"
OPSX_TEST_FAIL_dispatch=boom round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "重派失敗不佔名額，q1 照試：$(cat "$OPSX_FAKE_LOG")"
# drive 死、pane 還在工作的卡重派：舊 pane 已在名額裡，不多算，q1 照派
rm -f "$MEMO"; sleep 0 & dead=$!; wait "$dead"
cards "[$(held_n 6 working){\"slug\":\"u\",\"section\":\"進行中\",\"dispatch\":{\"mode\":\"autopilot\",\"agent\":\"claude\",\"pane\":\"w1:u\",\"drive_pid\":$dead},\"agent_status\":\"working\"},{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 1 "drive 死了重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "pane 在工作的重派不多佔名額：$(cat "$OPSX_FAKE_LOG")"
# drive 死、pane 閒著的卡重派：閒著的舊 pane 本來就佔名額，7 個加 u 滿了，q1 不派
rm -f "$MEMO"
cards "[$(held_n 7 working){\"slug\":\"u\",\"section\":\"進行中\",\"dispatch\":{\"mode\":\"autopilot\",\"agent\":\"claude\",\"pane\":\"w1:u\",\"drive_pid\":$dead},\"agent_status\":\"idle\"},{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 1 "drive 死了重派閒著的 pane：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "重派閒著的 pane 多佔一個名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
# 舊條目沒記 worktree：舊 pane 不在名額裡，agent working 也照算新開的 pane，7 個 pane 加重派的 u 滿了，q1 不派
rm -f "$MEMO"
cards "[$(held_n 7 working){\"slug\":\"u\",\"section\":\"進行中\",\"dispatch\":{\"mode\":\"autopilot\",\"agent\":\"claude\",\"pane\":\"w1:u\",\"drive_pid\":$dead},\"agent_status\":\"working\"},{\"slug\":\"q1\"}]"
panes '[{"key":"demo/u","pane":"w1:u","status":"working","entry":{"worktree":null}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 1 "沒記 worktree 的舊條目 drive 死了重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "舊 pane 不在名額裡，重派的 pane 佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
# 名額是同時在跑的數量：這輪滿了 q1 不派，下一輪一張停下讓出名額，q1 自動派出
rm -f "$MEMO"
cards "[$(held_n 8 working){\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "滿了先不派：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 7 working){\"slug\":\"h8\",\"section\":\"待處理\",\"dispatch\":null,\"agent_status\":null},{\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "q1" "讓出一個名額下一輪派下一張：$(cat "$OPSX_FAKE_LOG")"
full 8 8
cards "[$(held_n 6 working)$(held q1 working),{\"slug\":\"q2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "q2" "再讓出一個再派一張，派到佇列空：$(cat "$OPSX_FAKE_LOG")"
# P0 不受上限擋；名額滿了也不停在跑的卡
rm -f "$MEMO"; mkcard q-p0; incident q-p0 security "tests/auth.test.sh 第 3 案：未登入可讀 /admin"
cards "[$(held_n 8 working){\"slug\":\"q-p0\"},{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q-p0 ')" 1 "P0 不受上限擋：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "P1 照擋：$(cat "$OPSX_FAKE_LOG")"
# P0 開的 pane 也佔名額：7 個 pane 加 P0 與 P1，派 P0、不派 P1
cards "[$(held_n 7 working){\"slug\":\"q-p0\"},{\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q-p0 ')" 1 "P0 照派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "P0 開的 pane 佔名額，P1 不補進去：$(cat "$OPSX_FAKE_LOG")"
full 8 8
rm -rf "$R/openspec/changes/q-p0"
cards "[$(held_n 9 working){\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "超過上限也不停在跑的卡：$(cat "$OPSX_FAKE_LOG")"
# 上限從哪來
printf '3\n' > "$MW"
cards "[$(held_n 3 working){\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "上限 3、3 個 pane 不派"
full 3 3
cards "[$(held_n 2 working){\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 1 "本輪派出的也佔名額：$(cat "$OPSX_FAKE_LOG")"
printf '1\n' > "$MW"
cards "[$(held_n 1 working){\"slug\":\"q1\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "上限 1、1 個 pane 不派"
cards '[{"slug":"q1"}]'; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "上限 1、沒有 pane 派"
# 等協調者判斷的 pane 照佔名額：collect 在寬限內把這種卡分在等待中，上限 2，兩個 pane 停在交協調者判斷的 decision gate，不派 q1
printf '2\n' > "$MW"
OWW='{"gate_id":"g1","type":"等待決定","needs":null,"waits_on":null,"mode":null,"question":"範圍要不要收窄？","recommended":"A。收窄","options":["A。收窄","B"]}'
# wk <slug> <agent_status>：opsx-workflow 的卡，pane w1:<slug>，停在交協調者判斷的 gate
wk() { printf '{"repo":"opsx-workflow","slug":"%s","section":"等待中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:%s","drive_pid":null},"agent_status":"%s","waiting":%s}' "$1" "$1" "$2" "$OWW"; }
cards "[$(wk wa1 blocked),$(wk wa2 idle),{\"slug\":\"q1\"}]"
jq --arg r "$R" '.repo_paths["opsx-workflow"] = $r' "$OPSX_TEST_COLLECT_JSON" > "$FX/ow-collect.json"; mv "$FX/ow-collect.json" "$OPSX_TEST_COLLECT_JSON"
panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "交協調者判斷的 gate coordinate 不答：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "等協調者判斷的 pane 佔名額：$(cat "$OPSX_FAKE_LOG")"
full 2 2
# 閒著的 pane 照佔名額，跟 Stop hook 記的停住原因與時間無關（D1）：等背景 subagent 5 分鐘前、等背景工作 30 分鐘前
SAID="$OPSX_STATE_DIR/stop-said"; mkdir -p "$SAID" "$R/openspec/changes/bg1" "$R/openspec/changes/bg2"; rm -f "$MEMO"
cards "[$(held bg1 idle),$(held bg2 idle),{\"slug\":\"q1\"}]"; panes
printf '等背景 subagent（reviewer 3 個）\n%s\n' "$(ago 5)" > "$SAID/demo-bg1"
printf '等背景工作（bash tests/run.sh）\n%s\n' "$(ago 30)" > "$SAID/demo-bg2"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "在跑背景工作的 idle pane 佔名額：$(cat "$OPSX_FAKE_LOG")"
full 2 2
# 停住超過 2 小時也照佔：bg1 移到 130 分鐘前，名額 2，q1、q2 都不派
printf '等背景 subagent（reviewer 3 個）\n%s\n' "$(ago 130)" > "$SAID/demo-bg1"
cards "[$(held bg1 idle),$(held bg2 idle),{\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes; rm -f "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "停住超過 2 小時的 idle pane 照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 2 2
# 卡在待處理的不佔名額：名額 0，q1、q2 都派
cards "[$(waitc bg1 idle 待處理 null),$(waitc bg2 idle 待處理 null),{\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes; rm -f "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched | tr '\n' ' ')" "q1 q2 " "卡在待處理的 pane 不佔名額：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep '達上限' "$LOG"
# 停住時間在未來（時鐘錯）、沒時區：停住紀錄不影響名額，整輪照跑
cards "[$(held bg1 idle),$(held bg2 idle),{\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes
printf '等背景工作（bash tests/run.sh）\n%s\n' "$(ago -10)" > "$SAID/demo-bg1"
printf '等背景工作（bash tests/run.sh）\n2026-11-22T10:00:00\n' > "$SAID/demo-bg2"; rm -f "$MEMO"
round || fail "怪的停住紀錄不能讓整輪失敗：$(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "停住紀錄怪的 idle pane 照佔名額：$(cat "$OPSX_FAKE_LOG")"
full 2 2
assert_not_grep 'Traceback' "$FX/out"
rm -rf "$SAID" "$R/openspec/changes/bg1" "$R/openspec/changes/bg2"; rm -f "$MEMO"
# 共用一個 pane 的兩張卡都在待處理才讓出：名額 0
cards "[$(waitc sa idle 待處理 null w1:sh),$(waitc sb idle 待處理 null w1:sh),{\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched | tr '\n' ' ')" "q1 q2 " "共用 pane 兩張都在待處理，不佔名額：$(cat "$OPSX_FAKE_LOG")"
# 一張在待處理、一張等背景工作：名額 1
cards "[$(waitc sa idle 待處理 null w1:sh),$(waitc sb idle 等待中 '"等背景工作"' w1:sh),{\"slug\":\"q1\"},{\"slug\":\"q2\"}]"; panes; rm -f "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(dispatched)" "q1" "共用 pane 有一張等背景工作，名額 1：$(cat "$OPSX_FAKE_LOG")"
full 2 2
rm -f "$MEMO"
# 子 change 的 gate 等協調者判斷，session pane 照佔名額：上限 2，1 個 working pane 加 1 個 session pane 停在子 change gate
cards "[$(held sw working),{\"slug\":\"q1\"}]"
jq --arg r "$R" --argjson w "$OWW" '.repo_paths["opsx-workflow"] = $r | .sessions = [{"repo":"opsx-workflow","feature":"f","mains":[{"slug":"om","subs":[{"slug":"os","waiting":$w}]}]}]' "$OPSX_TEST_COLLECT_JSON" > "$FX/ow-collect.json"; mv "$FX/ow-collect.json" "$OPSX_TEST_COLLECT_JSON"
panes '[{"key":"opsx-workflow/@f","pane":"w1:sess","status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "子 change 的 gate coordinate 不答：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "等子 change gate 判斷的 session pane 佔名額：$(cat "$OPSX_FAKE_LOG")"
full 2 2
rm -f "$MEMO"
# 讀不到 herdr agent list，這輪什麼都不做
rm -f "$MW" "$MEMO"; mkcard q-p0; incident q-p0 security "tests/auth.test.sh 第 3 案：未登入可讀 /admin"
cards '[{"slug":"q-p0"}]'; panes
OPSX_TEST_HERDR_LIST_FAIL='socket refused' round && fail "agent list 讀不到要非 0：$(cat "$FX/out")"
assert_eq "$(grep '^opsx ' "$OPSX_FAKE_LOG" | grep -cv '^opsx collect')" 0 "agent list 讀不到，fake opsx 除了 collect 不收到任何指令：$(cat "$OPSX_FAKE_LOG")"
grep 'coordinator 這輪不跑' "$LOG" | grep -q 'socket refused' || fail "log 要記這輪不跑與 socket refused：$(cat "$LOG")"
printf 'not json\n' > "$OPSX_TEST_HERDR_AGENTS"
round && fail "agent list 讀不懂要非 0：$(cat "$FX/out")"
assert_eq "$(grep '^opsx ' "$OPSX_FAKE_LOG" | grep -cv '^opsx collect')" 0 "agent list 讀不懂，fake opsx 除了 collect 不收到任何指令：$(cat "$OPSX_FAKE_LOG")"
assert_grep 'coordinator 這輪不跑' "$LOG"
# result.agents 不是物件的 list：一樣是讀不懂，log 指名拿到的值，不丟 traceback
printf '{"result":{"agents":null}}\n' > "$OPSX_TEST_HERDR_AGENTS"
round && fail "agents 是 null 要非 0：$(cat "$FX/out")"
assert_eq "$(grep '^opsx ' "$OPSX_FAKE_LOG" | grep -cv '^opsx collect')" 0 "agents 是 null，fake opsx 除了 collect 不收到任何指令：$(cat "$OPSX_FAKE_LOG")"
grep 'coordinator 這輪不跑' "$LOG" | grep -q 'None' || fail "log 要記這輪不跑與 None：$(cat "$LOG")"
assert_not_grep 'Traceback' "$FX/out"
printf '{"result":{"agents":["w1:x"]}}\n' > "$OPSX_TEST_HERDR_AGENTS"
round && fail "agents 元素不是物件要非 0：$(cat "$FX/out")"
grep 'coordinator 這輪不跑' "$LOG" | grep -q "'w1:x'" || fail "log 要記這輪不跑與 'w1:x'：$(cat "$LOG")"
assert_not_grep 'Traceback' "$FX/out"
rm -rf "$R/openspec/changes/q-p0"
# 讀得到 agent list 照常派：0 個 agent
cards '[{"slug":"q1"}]'; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "agent list 讀得到、0 個 agent 照派：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep '這輪不跑' "$LOG"
# 開 session 也照同時上限：7 個 pane 加這輪派的 q1 滿了，feature g 排第一的是 P1 就下輪；是 P0 照開
auto_wp merged; mkcard m3; rm -f "$MEMO" "$MW"; printf '{}' > "$DISP"
cards "[$(held_n 7 working){\"slug\":\"q1\"},{\"slug\":\"m3\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "q1 先派：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep "^opsx dispatch --feature g" "$OPSX_FAKE_LOG"
grep '同時' "$LOG" | grep 'feature g' | grep -q '達上限 8' || fail "feature g 要記達同時上限 8：$(cat "$LOG")"
incident m3 security "tests/auth.test.sh 第 3 案：未登入可讀 /admin"
rm -f "$MEMO"
cards "[$(held_n 8 working){\"slug\":\"m3\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "P0 不受同時上限擋：$(cat "$OPSX_FAKE_LOG")"
# P0 開的 session 也佔名額：7 個 pane，feature g 是 P0、g2 是 P1，開 g、g2 記達上限 8
cat >> "$R/openspec/workplan.yaml" <<'EOF'
  - name: g2
    depends-on: [m1]
    prs:
      - name: m6
        branch: feat/m6/u
        status: pending
        depends-on: []
        changes:
          - name: t6
            status: pending
EOF
mkcard m6; rm -f "$MEMO"
cards "[$(held_n 7 working){\"slug\":\"m3\"},{\"slug\":\"m6\"}]"; panes
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "P0 的 session 照開：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch --feature g2 ')" 0 "P0 的 session 佔名額，g2 不補進去：$(cat "$OPSX_FAKE_LOG")"
grep '同時' "$LOG" | grep 'feature g2' | grep -q '達上限 8' || fail "feature g2 要記達上限 8：$(cat "$LOG")"
# 開成的 session 佔名額：兩個 P1 feature，只開一個
rm -f "$MEMO" "$R/openspec/changes/m3/inbox.md"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature')" 1 "開成的 session 佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
# 死掉的 session 重開算一個名額：7 個 pane 加死掉的 session pane，重開 session、不派 q1
auto_wp merged; rm -f "$MEMO"
cards "[$(held_n 7 working){\"slug\":\"m3\",\"section\":\"進行中\",\"dispatch\":{\"mode\":\"autopilot\",\"agent\":\"claude\",\"pane\":\"w1:p9\",\"feature\":\"g\",\"drive_pid\":null},\"agent_status\":\"unknown\"},{\"slug\":\"q1\"}]"
panes '[{"key":"demo/@g","pane":"w1:p9","status":null,"entry":{"worktree":null}},{"key":"demo/m3","pane":"w1:p9","status":null,"entry":{"worktree":null,"herdr_name":"g","via":"@g","feature":"g","branch":"feat/m3/u"}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "死掉的 session 重開：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "重開的 session 佔名額：$(cat "$OPSX_FAKE_LOG")"
full 8 8
rm -rf "$R/openspec/changes/m3" "$R/openspec/changes/m6"; cp "$WP0" "$R/openspec/workplan.yaml"; rm -f "$MEMO"; printf '{}' > "$DISP"
printf 'abc\n' > "$MW"
round && fail "上限設錯要拒跑"
grep 'max-working' "$LOG" | grep -q abc || fail "log 要含檔名 max-working 與 abc：$(cat "$LOG")"
assert_eq "$(count '^opsx dispatch')" 0 "設錯不動任何卡"
printf '0\n' > "$MW"
round && fail "上限 0 要拒跑"
grep 'max-working' "$LOG" | grep -q "'0'" || fail "log 要含檔名 max-working 與 0：$(cat "$LOG")"
assert_eq "$(count '^opsx dispatch')" 0 "上限 0 不動任何卡"
rm -f "$MW"
unset OPSX_TEST_AGENT_READ OPSX_TEST_HERDR_AGENTS

LOCK="$OPSX_STATE_DIR/coordinator.lock"; RERUN="$OPSX_STATE_DIR/coordinator.rerun"
# wait_for <說明> <shell 條件>：最多等 10 秒（背景那輪、lock 放掉）
wait_for() { local i=0; until eval "$2"; do i=$((i+1)); [ $i -lt "${3:-100}" ] || fail "等不到$1：$(cat "$LOG")"; sleep 0.1; done; }   # <說明> <條件> [<次數，每次 0.1 秒>]
starts() { grep -c '== coordinator 開始' "$LOG" || true; }
ends() { grep -c '== 結束' "$LOG" || true; }
# lock_free：沒有人拿著 coordinator.lock 的 flock
lock_free() { python3 -I -c 'import fcntl,sys; f=open(sys.argv[1],"a"); fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB)' "$LOCK" 2>/dev/null; }
# hold_lock：背景 process 拿住 flock 直到被 kill，pid 寫在 HOLDER
hold_lock() {
  rm -f "$FX/held"
  python3 -I -c 'import fcntl,sys,time; f=open(sys.argv[1],"a"); fcntl.flock(f,fcntl.LOCK_EX); open(sys.argv[2],"w").close(); time.sleep(60)' "$LOCK" "$FX/held" &
  HOLDER=$!
  wait_for " lock 被拿住" '[ -f "$FX/held" ]'
}

# --- 同時只跑一輪：另一輪在跑就不動 ---
mkcard a1
A1_GRANT='[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待授權","gate_id":"g1","action":"push","question":"要 push","recommended":null,"options":["這次"]}},{"slug":"x"}]'
cards "$A1_GRANT"
hold_lock
round; rc=$?
assert_eq "$rc" 0 "lock 被拿著要以 0 結束：$(cat "$FX/out")"
assert_eq "$(grep -cE '^opsx (collect|answer|dispatch|stop)' "$OPSX_FAKE_LOG")" 0 "lock 被拿著不讀狀態、不動手：$(cat "$OPSX_FAKE_LOG")"
assert_file "$RERUN"
grep -q -- '--' "$LOG" || fail "要記一行 --：$(cat "$LOG")"
rm -f "$RERUN"
round --dry
assert_no_file "$RERUN"
# rerun 標記是 symlink：拒絕、非 0、目標不變
victim_reset; ln -s "$VICTIM" "$RERUN"
round; rc=$?
[ $rc -ne 0 ] || fail "rerun 是 symlink 要非 0：$(cat "$FX/out")"
assert_grep coordinator.rerun "$FX/out"
assert_eq "$(cat "$VICTIM")" "keep me" "rerun 不能截斷 symlink 的目標"
rm -f "$RERUN"
kill "$HOLDER"; wait "$HOLDER" 2>/dev/null
rm -f "$RERUN" "$MEMO"

# --- 死掉的 lock 不擋：持有者被 kill -9，lock 檔留著 ---
hold_lock
kill -9 "$HOLDER"; wait "$HOLDER" 2>/dev/null
assert_file "$LOCK"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ends)" 1 "持有者死掉的 lock 要接手跑完：$(cat "$LOG")"
assert_grep '^notification show \[demo/a1\] gate g1 ' "$OPSX_FAKE_LOG"
lock_free || fail "跑完要放掉 lock"
rm -f "$MEMO"

# --- 結束前看到記號就再跑一輪：一輪讀 collect 時，另一個 opsx coordinate 撞到 lock 留下記號 ---
: > "$FX/once"
printf '[ -f "%s" ] || exit 0\nrm -f "%s"\nbash "%s/bin/opsx" coordinate > "%s" 2>&1\n' "$FX/once" "$FX/once" "$OPSX_ROOT" "$FX/nested.out" > "$FX/on_collect.sh"
OPSX_TEST_ON_COLLECT="$FX/on_collect.sh" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(starts)" 2 "要補跑一輪：$(cat "$LOG") 中途那次：$(cat "$FX/nested.out")"
assert_eq "$(ends)" 2 "要補跑一輪：$(cat "$LOG")"
assert_eq "$(count '^opsx collect')" 2 "補跑那輪重讀 collect：$(cat "$OPSX_FAKE_LOG")"
assert_no_file "$RERUN"; lock_free || fail "跑完要放掉 lock"
rm -f "$MEMO"

# --- kick 立刻回傳：背景那輪讀 collect 時等放行檔（最多 30 秒），kick 回來時那輪還沒結束才算沒等它，不看牆鐘 ---
GOK="$FX/kick.go"; rm -f "$GOK"
printf 'n=0; until [ -f "%s" ] || [ "$n" -ge 600 ]; do sleep 0.05; n=$((n+1)); done\n' "$GOK" > "$FX/slow.sh"
: > "$OPSX_FAKE_LOG"; : > "$LOG"
OPSX_TEST_ON_COLLECT="$FX/slow.sh" bash "$OPSX_ROOT/bin/opsx" coordinate --kick > "$FX/out" 2>&1; rc=$?
assert_eq "$rc" 0 "kick 要以 0 結束：$(cat "$FX/out")"
assert_eq "$(ends)" 0 "kick 要立刻回傳：kick 回來時那輪已經結束：$(cat "$LOG")"
: > "$GOK"
wait_for " kick 那輪結束" '[ "$(ends)" = 1 ]' 300
wait_for " lock 放掉" 'lock_free' 300
grep -E '== (coordinator 開始|結束)' "$LOG" | sed -E 's/^.*== (coordinator 開始|結束).*$/\1/' > "$FX/order"
assert_eq "$(tr '\n' '|' < "$FX/order")" "coordinator 開始|結束|" "log 依序有開始與結束：$(cat "$LOG")"

# --- kick 那輪照規則通知 gate、不代答 ---
rm -f "$MEMO"; : > "$OPSX_FAKE_LOG"; : > "$LOG"
bash "$OPSX_ROOT/bin/opsx" coordinate --kick > "$FX/out" 2>&1 || fail "kick rc: $(cat "$FX/out")"
wait_for " kick 那輪結束" '[ "$(ends)" = 1 ]'
wait_for " lock 放掉" 'lock_free'
assert_eq "$(count '^opsx answer')" 0 "kick 那輪不代答：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^notification show \[demo/a1\] gate g1 ' "$OPSX_FAKE_LOG"

# --- kick 起不來：記一行原因，仍以 0 結束 ---
: > "$LOG"; rm -f "$OPSX_STATE_DIR/coordinate.out"; mkdir "$OPSX_STATE_DIR/coordinate.out"
bash "$OPSX_ROOT/bin/opsx" coordinate --kick > "$FX/out" 2>&1; rc=$?
assert_eq "$rc" 0 "kick 起不來也要以 0 結束：$(cat "$FX/out")"
grep -q 'kick' "$LOG" || fail "kick 起不來要在 coordinator.log 記原因：$(cat "$LOG")"
rmdir "$OPSX_STATE_DIR/coordinate.out"; rm -f "$MEMO"

# --- coordinate.out 是 symlink：不起背景那輪、記一行原因、以 0 結束、目標不變 ---
: > "$LOG"; victim_reset; ln -s "$VICTIM" "$OPSX_STATE_DIR/coordinate.out"
bash "$OPSX_ROOT/bin/opsx" coordinate --kick > "$FX/out" 2>&1; rc=$?
assert_eq "$rc" 0 "coordinate.out 是 symlink 也要以 0 結束：$(cat "$FX/out")"
grep -q 'coordinate.out' "$LOG" || fail "要在 coordinator.log 記原因並含路徑：$(cat "$LOG")"
sleep 2
assert_eq "$(cat "$VICTIM")" "keep me" "coordinate.out 不能附加到 symlink 的目標"
rm -f "$OPSX_STATE_DIR/coordinate.out" "$MEMO"

notes() { count '^notification show'; }

# --- 要人的 gate 通知一次 ---
HUMAN='[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"g1","question":"這段怎麼驗\n第二行","recommended":"你在 sandbox 外跑","options":["你在 sandbox 外跑","略過"]}}]'
cards "$HUMAN"
round || fail "rc: $(cat "$FX/out")"
n1="$(notes)"; grep '^notification show' "$OPSX_FAKE_LOG" > "$FX/note1"
grep -E '^(agent get opsx-coordinator|agent prompt|agent read|notification show \[|channel)' "$OPSX_FAKE_LOG" | cut -d' ' -f1-3 > "$FX/sends1"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$((n1 + $(notes)))" 1 "兩輪只通知一次：$(cat "$FX/note1")"
assert_grep '^notification show \[demo/a1\] ' "$FX/note1"
assert_grep ' --body 看板.*這段怎麼驗 --sound request$' "$FX/note1"
assert_eq "$(cat "$FX/sends1")" "agent get opsx-coordinator
notification show [demo/a1]" "協調者不在（get 是每輪開頭記身分那次）：沒有 channel 連線檔，不打 prompt、不讀畫面，直接發桌面通知：$(cat "$FX/sends1")"
assert_no_file "$OPSX_STATE_DIR/coordinator-queue"
assert_not_grep '第二行' "$FX/note1"
[ -n "$(memo_get _notified demo/a1/gate/g1)" ] || fail "_notified 要有 demo/a1/gate/g1：$(cat "$MEMO")"
assert_eq "$(count '^opsx answer')" 0 "要人的 gate 不代答"

# --- memo 的舊暫存檔名被 symlink 占住：不寫到目標，memo 照常更新 ---
rm -f "$MEMO"; victim_reset; ln -s "$VICTIM" "$MEMO.tmp"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(cat "$VICTIM")" "keep me" "memo 的舊暫存檔名上的 symlink 不能被寫"
[ -n "$(memo_get _notified demo/a1/gate/g1)" ] || fail "memo 要照常更新：$(cat "$MEMO")"
rm -f "$MEMO.tmp"

# --- coordinator.log 是 symlink：拒絕、非 0、目標不變 ---
rm -f "$LOG"; victim_reset; ln -s "$VICTIM" "$LOG"
bash "$OPSX_ROOT/bin/opsx" coordinate > "$FX/out" 2>&1; rc=$?
[ $rc -ne 0 ] || fail "log 是 symlink 要非 0：$(cat "$FX/out")"
assert_grep coordinator.log "$FX/out"
assert_eq "$(cat "$VICTIM")" "keep me" "log 不能附加到 symlink 的目標"
rm -f "$LOG" "$MEMO"

# --- --dry 只印，不送不記，不連 channel（opsx-coordinate「--dry 不連 channel」） ---
rm -f "$MEMO"
OPSX_TEST_COORDINATOR_UP=1 round --dry || fail "dry rc: $(cat "$FX/out")"
assert_grep 'DRY channel opsx-coordinator \[demo/a1\] gate g1' "$FX/out"
assert_eq "$(count '^channel')" 0 "dry 不連 channel：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^agent prompt opsx-coordinator')" 0 "dry 不打 prompt：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(notes)" 0 "dry 不送"; assert_no_file "$MEMO"

# --- 授權 gate 也通知、不代答 ---
cards "$A1_GRANT"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "授權 gate 不代答：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(notes)" 1 "授權 gate 要通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- 通知失敗下一輪再試 ---
printf 'boom\nok\n' > "$FX/nerr"
cards "$HUMAN"
OPSX_TEST_NOTIFY_ERR="$FX/nerr" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1
grep '??' "$LOG" | grep 'demo/a1/gate/g1' | grep -q boom || fail "失敗要記 ?? 含去重鍵與 herdr 的錯：$(cat "$LOG")"
assert_eq "$(memo_get _notified demo/a1/gate/g1)" "" "失敗不記進 _notified"
OPSX_TEST_NOTIFY_ERR="$FX/nerr" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1 "下一輪再送一次"
[ -n "$(memo_get _notified demo/a1/gate/g1)" ] || fail "成功後要記：$(cat "$MEMO")"
rm -f "$MEMO"

# --- 每輪記下協調者 session（specs/opsx-lead「coordinate 與 opsx lead 記下協調者 session」） ---
CJ="$OPSX_STATE_DIR/coordinator.json"; rm -f "$CJ"
cards "[]"
OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_COORD_SESSION=s1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(cat "$CJ")" '{"session_id": "s1"}' "協調者在要記下 session id，只存 session_id"
assert_not_grep '??' "$LOG"
# /clear 換了 session id：下一輪改記新的，記一行 ?? 寫出舊、新 id 與 pane（D13）
OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_COORD_SESSION=s2 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '.session_id' "$CJ")" "s2" "session id 換了要改記"
grep '??' "$LOG" | grep 's1' | grep 's2' | grep -q 'w3:p7' || fail "換 session id 要記 ?? 含舊 id、新 id、pane：$(cat "$LOG")"
# 內容沒變不重寫、不記 ??
touch -t 202001010000 "$CJ"
OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_COORD_SESSION=s2 round || fail "rc: $(cat "$FX/out")"
[ -z "$(find "$CJ" -newermt 2020-01-02)" ] || fail "內容沒變不重寫"
assert_not_grep '??' "$LOG"
# 協調者不在、--dry、herdr 回了協調者但沒有 agent_session：都不動身分檔
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '.session_id' "$CJ")" "s2" "協調者不在不動身分檔"
OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_COORD_SESSION=s3 round --dry || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '.session_id' "$CJ")" "s2" "--dry 不動身分檔"
OPSX_TEST_AGENT_GET_RAW='{"result":{"agent":{"pane_id":"w3:p7","agent_status":"idle"}}}' round || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '.session_id' "$CJ")" "s2" "沒有 agent_session 不動身分檔"
# 身分檔寫不進去（被換成目錄）：記 ??，這輪照常跑完，gate 照送
rm -f "$CJ"; mkdir "$CJ"; rm -f "$MEMO"
cards "$HUMAN"
OPSX_TEST_COORDINATOR_UP=1 round || fail "身分檔寫不進去 coordinate 仍要 rc 0：$(cat "$FX/out")"
grep '??' "$LOG" | grep -q 'coordinator.json' || fail "寫不進去要記 ?? 含 coordinator.json：$(cat "$LOG")"
assert_grep '^channel t1 \[demo/a1\] gate g1 ' "$OPSX_FAKE_LOG"
rmdir "$CJ"; rm -f "$MEMO"

# --- 協調者在，事件走 channel（正例）：不打 prompt、不發桌面通知（agent-runtime「通知協調者不經 herdr」） ---
cards "$HUMAN"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
c1="$(count '^channel t1 \[demo/a1\] gate g1 ')"; assert_eq "$(notes)" 0 "協調者在不發桌面通知"
assert_eq "$(count '^agent prompt')" 0 "協調者在不打 prompt：$(cat "$OPSX_FAKE_LOG")"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
# 探測行的內文是空的，只算有內文的
assert_eq "$((c1 + $(count '^channel t1 .')))" 1 "協調者在：兩輪只送一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(notes) $(count '^agent prompt')" "0 0" "協調者在第二輪也不發桌面通知、不打 prompt"
[ -n "$(memo_get _notified demo/a1/gate/g1)" ] || fail "協調者收到要記 _notified：$(cat "$MEMO")"
rm -f "$MEMO"

# --- channel 收不到，發明確的錯誤通知（Scenario Outline，反例）：沒有連線檔、port 沒人聽、token 被拒 ---
chan_lost() { # <說明>：先設好環境再呼叫；跑一輪，斷言退回桌面錯誤
  rm -f "$MEMO"; cards "$HUMAN"
  round || fail "$1 rc: $(cat "$FX/out")"
  assert_eq "$(notes)" 1 "$1 要退回桌面通知：$(cat "$OPSX_FAKE_LOG")"
  assert_grep '^notification show \[demo/a1\] gate g1 .* · 協調者 opsx-coordinator 對不到活著的 pane（在它的 pane 重開 session，或跑 opsx lead） --body .* --sound request$' "$OPSX_FAKE_LOG"
  assert_eq "$(count '^agent prompt')" 0 "$1 不打 prompt：$(cat "$OPSX_FAKE_LOG")"
  grep '??' "$LOG" | grep -q 'demo/a1/gate/g1' || fail "$1 要記 ?? 含去重鍵：$(cat "$LOG")"
  [ -n "$(memo_get _notified demo/a1/gate/g1)" ] || fail "$1 要記 _notified：$(cat "$MEMO")"
}
OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_CHAN=none chan_lost "state 目錄沒有連線檔"
OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_CHAN="$FX/chan-dead.json" chan_lost "連線檔的 port 沒有人在聽"
printf 'token\n' > "$FX/chan-mode"
OPSX_TEST_COORDINATOR_UP=1 chan_lost "fake channel 回 token 錯誤"
assert_eq "$(count '^channel t1 \[demo/a1\] gate g1 ')" 1 "token 錯誤那次有連上：$(cat "$OPSX_FAKE_LOG")"
rm -f "$FX/chan-mode"
# 交協調者判斷的題交一次性 claude（one-shot-judge-wake）：協調者不在、在都不送 channel、不發桌面通知
rm -f "$MEMO"
cards '[{"slug":"a1","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","needs":null,"waits_on":null,"gate_id":"g1","mode":null,"question":"範圍要不要收窄？","recommended":"A。收窄","options":["A。收窄","B"]}}]'
round || fail "judge 協調者不在 rc: $(cat "$FX/out")"
assert_eq "$(count '^channel') $(notes)" "0 0" "judge 協調者不在不送也不通知：$(cat "$OPSX_FAKE_LOG")"
OPSX_TEST_COORDINATOR_UP=1 round || fail "judge 協調者在 rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 .') $(notes)" "0 0" "judge 協調者在不送也不通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"
# 協調者不在：退回桌面通知，之後開起來經 channel 補送，桌面不重發
chan_lost "協調者不在"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel')" 0 "協調者還不在不連 channel：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(notes)" 0 "協調者還不在不重發桌面通知：$(cat "$OPSX_FAKE_LOG")"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate g1 ')" 1 "協調者開起來要補送：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(notes)" 0 "補送協調者時不發桌面通知：$(cat "$OPSX_FAKE_LOG")"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 .')" 0 "協調者收過不再送：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"
# --- channel 出別的錯，下一輪補送（反例）：連上但不回話，逾時不退回桌面、不記 ---
printf 'silent\nok\n' > "$FX/chan-mode"
cards "$HUMAN"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 0 "逾時不退回桌面通知：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/a1/gate/g1' || fail "逾時要記 ?? 含去重鍵：$(cat "$LOG")"
assert_eq "$(memo_get _notified demo/a1/gate/g1)" "" "逾時不記進 _notified"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate g1 ')" 1 "下一輪補送：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _notified demo/a1/gate/g1)" ] || fail "成功後要記：$(cat "$MEMO")"
rm -f "$MEMO" "$FX/chan-mode"

# --- 不讀協調者的輸入框（反例）：輸入框有字照樣經 channel 送，不讀畫面、不排隊 ---
CQ="$OPSX_STATE_DIR/coordinator-queue"; rm -f "$CQ"
sed 's/^❯$/❯ 幫我看一下/' "$OPSX_ROOT/tests/fakes/herdr-samples/agent-read.txt" > "$FX/typed-screen"
cards "$HUMAN"
OPSX_TEST_COORDINATOR_UP=1 OPSX_TEST_AGENT_READ="$FX/typed-screen" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate g1 ')" 1 "輸入框有字照樣送 channel：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^agent read w3:p7 ') $(count '^agent prompt opsx-coordinator')" "0 0" "不讀協調者畫面、不打 prompt：$(cat "$OPSX_FAKE_LOG")"
assert_no_file "$CQ"
rm -f "$MEMO"

# --- 升級前留下的佇列檔不讀（主 change design「升級時留下的佇列檔」）：不補送、不退回桌面、檔不動 ---
cards '[]'
printf '[demo/a1] 停住：等 reviewer\n' > "$CQ"
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '停住：等 reviewer')" 0 "協調者在：舊佇列不補送：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '停住：等 reviewer')" 0 "協調者不在：舊佇列不退回桌面：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(cat "$CQ")" "[demo/a1] 停住：等 reviewer" "舊佇列檔不動"
rm -f "$CQ" "$MEMO"

# --- 終端機等待輸入：綁 pane 通知一次，內文指到 pane ---
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"blocked","waiting":{"type":"終端機等待輸入","gate_id":null,"question":"agent 在終端機等輸入","recommended":"開啟 pane","options":["開啟 pane"]}}]'
round || fail "rc: $(cat "$FX/out")"
grep '^notification show \[demo/a1\]' "$OPSX_FAKE_LOG" | grep -q 'pane w1:p1' || fail "內文要指到 pane：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _notified demo/a1/blocked/w1:p1)" ] || fail "_notified 要有 blocked 鍵：$(cat "$MEMO")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 0 "同一個 pane 不再通知"
# 人處理完、卡不再等人，之後同一個 pane 又卡住要再通知
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _notified demo/a1/blocked/w1:p1)" "" "不等人了要清掉 blocked 鍵：$(cat "$MEMO")"
cards '[{"slug":"a1","section":"待處理","dispatch":'"$D"',"agent_status":"blocked","waiting":{"type":"終端機等待輸入","gate_id":null,"question":"agent 在終端機等輸入","recommended":"開啟 pane","options":["開啟 pane"]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1 "同一個 pane 再卡住要再通知一次"
rm -f "$MEMO"

# --- 可以合併照 head sha 通知 ---
# ready_key <head sha>：_notified 裡 demo/m 這個 head 的可以合併鍵（鍵尾是代決清單的 digest），沒有印空
ready_key() { [ -f "$MEMO" ] && jq -r --arg p "demo/m/ready/$1/" '._notified // {} | keys[] | select(startswith($p))' "$MEMO"; true; }
cards '[{"slug":"m","section":"待處理","stage":"babysit","dispatch":'"$D"',"agent_status":"idle","mr":'"$READY"',"waiting":{"type":"可以合併","gate_id":null,"question":"可以合併","recommended":null,"options":[]}}]'
round || fail "rc: $(cat "$FX/out")"; n1="$(notes)"; grep 'merge' "$OPSX_FAKE_LOG" > "$FX/merges"
grep '^notification show \[demo/m\]' "$OPSX_FAKE_LOG" | grep -q '看板' || fail "可以合併要指到看板：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"; n2="$(notes)"; grep 'merge' "$OPSX_FAKE_LOG" >> "$FX/merges"
cards '[{"slug":"m","section":"待處理","stage":"babysit","dispatch":'"$D"',"agent_status":"idle","mr":'"${READY/abc/s2}"',"waiting":{"type":"可以合併","gate_id":null,"question":"可以合併","recommended":null,"options":[]}}]'
round || fail "rc: $(cat "$FX/out")"; n3="$(notes)"; grep 'merge' "$OPSX_FAKE_LOG" >> "$FX/merges"
assert_eq "$((n1 + n2 + n3))" 2 "同一個 sha 一次、新 sha 再一次"
assert_eq "$(cat "$FX/merges")" "" "沒有任何 merge 指令"
[ -n "$(ready_key abc)" ] && [ -n "$(ready_key s2)" ] || fail "_notified 要綁 head sha：$(cat "$MEMO")"
rm -f "$MEMO"

# --- MR ready 但 agent 還在改：不推可以合併，改完那輪補推（specs/opsx-coordinate「可以合併事件照 collect 的 waiting」） ---
ready_said() { grep -c '\[demo/m\] 可以合併' "$OPSX_FAKE_LOG" || true; }
cards '[{"slug":"m","section":"進行中","stage":"babysit","dispatch":'"$D"',"agent_status":"working","mr":'"$READY"'}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ready_said) $(ready_key abc)" "0 " "agent working 不推、不記鍵：$(cat "$OPSX_FAKE_LOG")"
cards '[{"slug":"m","section":"進行中","stage":"babysit","dispatch":'"$D"',"agent_status":"idle","mr":'"$READY"'}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ready_said) $(ready_key abc)" "0 " "邏輯表不是最新 head（collect 給 waiting null）不推"
cards '[{"slug":"m","section":"待處理","stage":"babysit","dispatch":'"$D"',"agent_status":"idle","mr":'"$READY"',"waiting":{"type":"等待決定","gate_id":"logic-map-undecided-r4","question":"邏輯表有兩項沒經過決定","recommended":"照現在","options":["照現在","改"]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ready_said) $(ready_key abc)" "0 " "有 open gate 不推可以合併"
cards '[{"slug":"m","section":"待處理","stage":"babysit","dispatch":'"$D"',"agent_status":"idle","mr":'"$READY"',"waiting":{"type":"可以合併","gate_id":null,"question":"可以合併","recommended":null,"options":[]}}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ready_said)" 1 "改完那輪補推一次：$(cat "$OPSX_FAKE_LOG")"
grep '\[demo/m\] 可以合併' "$OPSX_FAKE_LOG" | grep -q 'https://github.com/o/r/pull/7' || fail "補推的內文要有 MR URL：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- MR 卡住：agent 不在 working 時推，同一件事只推一次，回到不卡住清鍵，查不到不清（agent-20261117-1122）---
mrj() { # <state> <stuck 的 JSON 值，absent 表示沒有這個欄位> [error 的 JSON 值] [head sha]：mr_json 的輸出
  local s=',"stuck":'"$2"; [ "$2" = absent ] && s=""
  printf '{"url":"https://gitlab.example.com/a/b/-/merge_requests/9","state":"%s","head_sha":"%s","conditions":{"no_conflicts":true},"merged_at":null,"error":%s%s}' "$1" "${4:-abc}" "${3:-null}" "$s"
}
stk() { # <agent_status 的 JSON 值> <mr JSON> [dispatch JSON，預設沒派出：派出去的卡先交回 agent，見下面「MR 卡住先交回」]：協調者在、輸入框空，跑一輪
  cards '[{"slug":"m","section":"待處理","stage":"babysit","dispatch":'"${3:-null}"',"agent_status":'"$1"',"mr":'"$2"'}]'
  OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
}
SESS_D='{"mode":"autopilot","agent":"claude","pane":"w1:p9","feature":"g","drive_pid":null}'
stuck_n() { count "^channel t1 \[demo/m\] MR 卡在$1："; }
any_stuck() { count '^channel t1 \[demo/m\] MR 卡在'; }
stuck_push() { # <agent_status JSON> <state> <stuck> <預期接在「卡在」後的字> <說明>
  rm -f "$MEMO"; stk "$1" "$(mrj "$2" "\"$3\"")"
  assert_eq "$(stuck_n "$4")" 1 "MR 卡住要推：$5：$(cat "$OPSX_FAKE_LOG")"
  grep "^channel t1 \[demo/m\] MR 卡在" "$OPSX_FAKE_LOG" | grep -q '看板／MR：https://gitlab.example.com/a/b/-/merge_requests/9（回執 [0-9a-f]*）$' || fail "MR 卡住內文要帶 MR 連結：$5"
  local k="abc/$3"; case "$3" in 已關閉|衝突|draft|要求修改) k="$3" ;; esac
  [ -n "$(memo_get _notified "demo/m/mr-stuck/$k")" ] || fail "_notified 要有 demo/m/mr-stuck/${k}：$(cat "$MEMO")"
}
stuck_quiet() { # <agent_status JSON> <mr JSON> <說明>
  rm -f "$MEMO"; stk "$1" "$2"
  assert_eq "$(any_stuck)" 0 "MR 卡住不推：$3：$(cat "$OPSX_FAKE_LOG")"
}
# Examples：要人處理，推
stuck_push '"idle"' "pipeline:failed" "CI 紅" " CI 紅" "pipeline failed、idle"
stuck_push '"idle"' "pipeline:failed" "CI 紅" " CI 紅" "GitHub check 跑完是 FAILURE（mr_json 給 CI 紅）、idle"
stuck_push '"done"' "pipeline:canceled" canceled " canceled" "pipeline canceled、done"
stuck_push '"idle"' conflicts "衝突" "衝突" "有衝突、idle"
stuck_push '"idle"' draft draft " draft" "draft、idle"
stuck_push '"idle"' "threads:2" "要求修改" "要求修改" "有沒解的討論、idle"
stuck_push '"idle"' "state:closed" "已關閉" "已關閉" "關掉沒合併、idle"
stuck_push null "pipeline:failed" "CI 紅" " CI 紅" "pipeline failed、herdr 查不到"
# 用量上限暫停中：通知人不是派工，照推
# 卡派在 w1:p1、畫面顯示上限訊息：這輪暫停，不交回 agent，照舊通知人
rm -f "$MEMO"; printf '%s\n' "$LIMIT_MSG" > "$AR"; printf '{"demo/m":%s}' "$D" > "$DISP"
OPSX_TEST_AGENT_READ="$AR" stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')" "$D"
[ -n "$(memo_get _usage_limit resets_at)" ] || fail "這輪要是用量上限暫停中：$(cat "$MEMO")"
assert_eq "$(stuck_n ' CI 紅')" 1 "用量上限暫停中照推：$(cat "$OPSX_FAKE_LOG")"
printf '{}' > "$DISP"
# 卡沒派過（dispatch 是 null）
rm -f "$MEMO"; stk null "$(mrj pipeline:failed '"CI 紅"')" null
assert_eq "$(stuck_n ' CI 紅')" 1 "dispatch 是 null 照推：$(cat "$OPSX_FAKE_LOG")"
# feature session 的卡：pane 的 working 不代表在修這張卡
rm -f "$MEMO"; stk '"working"' "$(mrj pipeline:failed '"CI 紅"')" "$SESS_D"
assert_eq "$(stuck_n ' CI 紅')" 1 "feature session 的卡 working 照推：$(cat "$OPSX_FAKE_LOG")"
# Examples：不推
stuck_quiet '"working"' "$(mrj pipeline:failed '"CI 紅"')" "agent 還在修"
stuck_quiet '"idle"' "$(mrj pipeline:running null)" "CI 還在跑"
stuck_quiet '"idle"' "$(mrj pipeline:canceling null)" "GitLab 取消中（mr_json 給 null）"
stuck_quiet '"idle"' "$(mrj state:locked null)" "GitLab 合併中（mr_json 給 null）"
stuck_quiet '"idle"' "$(mrj pipeline:failed null)" "GitHub check 還是 IN_PROGRESS（mr_json 給 null）"
stuck_quiet '"idle"' "$(mrj ready null)" "ready"
# 可以合併照 collect 的 waiting 送（me-20261117-1421）：卡標了可以合併才送，MR 卡住的邏輯不擋它
rm -f "$MEMO"
cards '[{"slug":"m","section":"待處理","stage":"babysit","dispatch":'"$D"',"agent_status":"idle","mr":'"$(mrj ready null)"',"waiting":{"type":"可以合併","gate_id":null,"question":"可以合併","recommended":null,"options":[]}}]'
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/m\] 可以合併') $(any_stuck)" "1 0" "ready 照舊送可以合併、不推卡住：$(cat "$OPSX_FAKE_LOG")"
stuck_quiet '"idle"' "$(mrj none null '"glab mr view 9 沒回東西"')" "查不到"
stuck_quiet '"idle"' "$(mrj pipeline:failed null)" "pipeline_status 是 null 且 pipeline 不過（mr_json 給 null）"
stuck_quiet '"idle"' "$(mrj pipeline:failed absent)" "快取沒有 stuck 欄位"
# 同一件事只推一次
rm -f "$MEMO"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"; n1="$(stuck_n ' CI 紅')"
stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"
assert_eq "$((n1 + $(stuck_n ' CI 紅')))" 1 "連跑兩輪只推一次"
# 原因換了要再推
stk '"idle"' "$(mrj conflicts '"衝突"')"
assert_eq "$(stuck_n '衝突')" 1 "CI 紅換成衝突要再推"
# 回到不卡住後再卡住要再推（head sha 相同）
rm -f "$MEMO"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"; n1="$(stuck_n ' CI 紅')"
stk '"idle"' "$(mrj pipeline:running null)"
assert_not_grep 'mr-stuck' "$MEMO"
stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"
assert_eq "$((n1 + $(stuck_n ' CI 紅')))" 2 "CI 跑過又紅要再推"
# 查不到 MR 狀態、快取沒有 stuck 欄位：不清鍵
for mid in "$(mrj none null '"glab mr view 9 逾時"')" "$(mrj pipeline:running absent)"; do
  rm -f "$MEMO"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"; n1="$(stuck_n ' CI 紅')"
  stk '"idle"' "$mid"
  stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"
  assert_eq "$((n1 + $(stuck_n ' CI 紅')))" 1 "分不出來那輪不清鍵：$mid"
done
# agent 修到一半 MR 恢復、停下時又卡住要再推：working 那輪只是不推，清鍵照做
rm -f "$MEMO"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"; n1="$(stuck_n ' CI 紅')"
stk '"working"' "$(mrj pipeline:running null)"
assert_not_grep 'mr-stuck' "$MEMO"
stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"
assert_eq "$((n1 + $(stuck_n ' CI 紅')))" 2 "working 時恢復、停下又紅要再推"
# 換了 commit 又卡住要再推，舊 commit 的鍵清掉
rm -f "$MEMO"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"' null s1)"; n1="$(stuck_n ' CI 紅')"
stk '"idle"' "$(mrj pipeline:failed '"CI 紅"' null s2)"
assert_eq "$((n1 + $(stuck_n ' CI 紅')))" 2 "新 commit 又紅要再推"
[ -n "$(memo_get _notified "demo/m/mr-stuck/s2/CI 紅")" ] || fail "_notified 要有 s2 的鍵：$(cat "$MEMO")"
assert_eq "$(python3 -I -c 'import json,sys; print("\n".join(k for k in json.load(open(sys.argv[1]))["_notified"] if k.startswith("demo/m/mr-stuck/")))' "$MEMO")" "demo/m/mr-stuck/s2/CI 紅" "_notified 只留 s2 的鍵"
# 非 CI 原因換 commit 不再推
rm -f "$MEMO"; stk '"idle"' "$(mrj threads:2 '"要求修改"' null s1)"; n1="$(stuck_n '要求修改')"
stk '"idle"' "$(mrj threads:2 '"要求修改"' null s2)"
assert_eq "$((n1 + $(stuck_n '要求修改')))" 1 "要求修改換 commit 不再推"
[ -n "$(memo_get _notified "demo/m/mr-stuck/要求修改")" ] || fail "_notified 要有 demo/m/mr-stuck/要求修改：$(cat "$MEMO")"
# 同一個 commit 原因換過再回來要再推：CI 紅 → draft → CI 紅
rm -f "$MEMO"; : > "$FX/stuck-seq"
stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"; grep -o 'MR 卡在[^：]*' "$OPSX_FAKE_LOG" >> "$FX/stuck-seq"
stk '"idle"' "$(mrj draft '"draft"')"; grep -o 'MR 卡在[^：]*' "$OPSX_FAKE_LOG" >> "$FX/stuck-seq"
stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')"; grep -o 'MR 卡在[^：]*' "$OPSX_FAKE_LOG" >> "$FX/stuck-seq"
assert_eq "$(cat "$FX/stuck-seq")" "$(printf 'MR 卡在 CI 紅\nMR 卡在 draft\nMR 卡在 CI 紅')" "原因換過再回來要再推"
# session 的卡 pane 在做別張卡時照推
rm -f "$MEMO"
cards '[{"slug":"m","section":"待處理","stage":"babysit","dispatch":'"$SESS_D"',"agent_status":"working","mr":'"$(mrj pipeline:failed '"CI 紅"')"'},{"slug":"m2","section":"進行中","stage":"apply","dispatch":'"$SESS_D"',"agent_status":"working"}]'
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(stuck_n ' CI 紅')" 1 "session 的卡 pane 在做別張卡時照推：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- MR 卡住先交回卡的 agent（Scenario Outline，drive-hand-back-ci-conflict D2）：派出去、沒有 drive、agent 閒著，
# CI 紅、衝突、要求修改先送 /babysit 給這張卡的 pane，同一個 MR head 的同一個原因叫滿 2 次就在卡上開 gate；draft、已關閉照舊通知 ---
mkcard m; MG="$R/openspec/changes/m/gates.md"; ATT="$OPSX_STATE_DIR/babysit-attempts.json"
printf '{"demo/m":%s}' "$DN" > "$DISP"
babysat() { count '^agent prompt m /opsx-workflow:babysit m$'; }
stuck_gates() { cat "$MG" 2>/dev/null | grep -c '^## babysit-stuck-'; }
hb() { printf '{"demo/m":{"head":"%s","reasons":{"%s":{"n":%s,"at":"%s"}}}}' "${4:-abc}" "$1" "$2" "$(ago "$3")"; }   # <原因> <叫過幾次> <幾分鐘前> [紀錄的 head]
hand() { # <agent_status JSON> <state> <stuck> <次數紀錄 JSON> <送 babysit 次數> <通知次數> <gate 數> <說明>
  rm -f "$MEMO" "$MG"; printf '%s' "$4" > "$ATT"; stk "$1" "$(mrj "$2" "\"$3\"")" "$DN"
  assert_eq "$(babysat) $(any_stuck) $(stuck_gates)" "$5 $6 $7" "$8：$(cat "$OPSX_FAKE_LOG")"
}
hand '"idle"' pipeline:failed "CI 紅" '{}' 1 0 0 "CI 紅、idle、沒叫過：送 /babysit"
assert_eq "$(jq -r '."demo/m" | .head + " " + (.reasons["CI 紅"].n | tostring)' "$ATT")" "abc 1" "叫一次記 1：$(cat "$ATT")"
assert_eq "$(count '^opsx drive')" 0 "剛交回的卡同一輪不補 drive，pane 不收兩次：$(cat "$OPSX_FAKE_LOG")"
hand '"done"' conflicts "衝突" "$(hb 衝突 1 11)" 1 0 0 "衝突、done、叫過 1 次：送 /babysit"
hand '"idle"' threads:2 "要求修改" '{}' 1 0 0 "要求修改、idle、沒叫過：送 /babysit"
hand '"idle"' pipeline:failed "CI 紅" "$(hb 'CI 紅' 2 11)" 0 0 1 "CI 紅、叫滿 2 次：開 gate"
grep -q '^問題: MR 卡在「CI 紅」' "$MG" || fail "gate 要寫卡在哪：$(cat "$MG")"
stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')" "$DN"
assert_eq "$(babysat) $(any_stuck) $(stuck_gates)" "0 0 1" "gate 開著：不再開第二題，不送不通知"
printf 'status: answered\nanswer: 我來處理\n' >> "$MG"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')" "$DN"
assert_eq "$(babysat) $(stuck_gates)" "0 1" "使用者說自己處理：不再叫 agent"
perl -pi -e 's/^answer: .*/answer: 再試 2 次/' "$MG"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')" "$DN"
assert_eq "$(babysat) $(stuck_gates)" "1 1" "使用者說再試：從 0 算，再叫 agent"
hand '"working"' pipeline:failed "CI 紅" '{}' 0 0 0 "CI 紅、agent 在修：不動"
hand '"idle"' draft draft '{}' 0 1 0 "draft：通知"
hand '"idle"' state:closed "已關閉" '{}' 0 1 0 "已關閉：通知"
# 剛叫過的 10 分鐘內不再送也不開 gate，第 2 次之後也一樣先等
hand '"idle"' pipeline:failed "CI 紅" "$(hb 'CI 紅' 1 3)" 0 0 0 "叫過 10 分鐘內：等 agent"
hand '"idle"' pipeline:failed "CI 紅" "$(hb 'CI 紅' 2 5)" 0 0 0 "第 2 次之後 10 分鐘內：等 agent，不開 gate"
hand '"idle"' conflicts "衝突" "$(hb 'CI 紅' 2 11)" 1 0 0 "原因換成衝突：從 0 算"
hand '"idle"' conflicts "衝突" "$(hb 'CI 紅' 1 3)" 0 0 0 "換成衝突但 CI 紅 10 分鐘內剛叫過：先等 agent"
hand '"idle"' pipeline:failed "CI 紅" "$(hb 'CI 紅' 2 11 old)" 1 0 0 "換了 head：從 0 算"
# relaunch 中 hand_back 不送指令也不記次數（反例）：條目 2 分鐘前開始 relaunch，當成已交回，不通知
printf '{"demo/m":%s}' "${DN/\}/,\"relaunching_at\":\"$(ago 2)\"\}}" > "$DISP"
hand '"idle"' pipeline:failed "CI 紅" '{}' 0 0 0 "relaunch 中：不送 /babysit、不通知、不開 gate"
assert_eq "$(jq -r '."demo/m" // "none"' "$ATT")" none "relaunch 中不記交回次數：$(cat "$ATT")"
# relaunch 送了 /exit，agent 一時是 unknown：一樣當成已交回，不通知 MR 卡住
hand '"unknown"' pipeline:failed "CI 紅" '{}' 0 0 0 "relaunch 中 agent unknown：不送 /babysit、不通知"
# relaunching_at 是壞值：分不出在不在 relaunch，不送指令，照舊通知人 MR 卡住，log 記 ??
printf '{"demo/m":%s}' "${DN/\}/,\"relaunching_at\":\"x\"\}}" > "$DISP"
hand '"idle"' pipeline:failed "CI 紅" '{}' 0 1 0 "relaunching_at 壞值：不送 /babysit，通知人"
grep -F '?? demo/m' "$LOG" | grep -qF relaunching_at || fail "log 要有 ?? demo/m 含 relaunching_at：$(cat "$LOG")"
printf '{"demo/m":%s}' "$DN" > "$DISP"
rm -f "$MG" "$ATT"

# --- 等 agent 修（design D18、D24、D25）：邏輯表只剩要改的列、pane 閒著，協調者送 /opsx-workflow:pr（把要改的列轉成 task 的是 pr）；
# agent 在做、剛叫過都不送；交不回 pane（互動模式、有 drive）就通知使用者一次 ---
prd() { count '^agent prompt m /opsx-workflow:pr m$'; }
applied() { count '^agent prompt m /opsx-workflow:apply m$'; }
cantfix() { count '\[demo/m\] 等 agent 修但交不回 pane'; }
fixround() { # <agent_status JSON> <dispatch JSON>
  cards '[{"slug":"m","section":"等待中","hold":"等 agent 修","stage":"babysit","dispatch":'"$2"',"agent_status":'"$1"',"mr":'"$(mrj ready absent)"'}]'
  OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
}
fixw() { # <agent_status JSON> <次數紀錄 JSON> <送 pr 次數> <通知次數> <說明> [dispatch JSON]
  rm -f "$MEMO" "$MG"; printf '%s' "$2" > "$ATT"
  fixround "$1" "${6:-$DN}"
  assert_eq "$(prd) $(applied) $(babysat) $(cantfix)" "$3 0 0 $4" "$5：$(cat "$OPSX_FAKE_LOG")"
}
fixw '"idle"' '{}' 1 0 "等 agent 修、idle、沒叫過：送 /opsx-workflow:pr"
fixw '"done"' '{}' 1 0 "等 agent 修、done：送 /opsx-workflow:pr"
fixw '"working"' '{}' 0 0 "等 agent 修、agent 在做：不送不通知"
fixw '"idle"' "$(hb '邏輯表要改' 1 3)" 0 0 "剛叫過 10 分鐘內：不送不通知"
fixw '"idle"' '{}' 0 1 "互動模式交不回：通知一次" '{"mode":"interactive","agent":"claude","pane":"w1:p1","drive_pid":null}'
fixround '"idle"' '{"mode":"interactive","agent":"claude","pane":"w1:p1","drive_pid":null}'
assert_eq "$(cantfix)" 0 "同一個 head 交不回只通知一次：$(cat "$OPSX_FAKE_LOG")"
fixw '"idle"' '{}' 0 1 "有 drive 交不回：通知一次" '{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":4242}'
# 等 agent 修叫滿上限開 gate（logic-fix-hand-back Scenario Outline）
fixg() { # <agent_status JSON> <叫過幾次> <幾分鐘前> <送 pr 次數> <gate 數> <說明>
  rm -f "$MEMO" "$MG"; printf '{}' > "$ATT"
  [ "$2" -eq 0 ] || hb '邏輯表要改' "$2" "$3" > "$ATT"   # 叫過 0 次就是沒有紀錄，不帶上次時間
  fixround "$1" "$DN"
  assert_eq "$(prd) $(stuck_gates)" "$4 $5" "$6：$(cat "$OPSX_FAKE_LOG")"
}
fixg '"idle"' 0 0 1 0 "等 agent 修、叫過 0 次：送 pr"
fixg '"idle"' 1 11 1 0 "等 agent 修、叫過 1 次、11 分鐘前：送 pr"
fixg '"idle"' 2 11 0 1 "等 agent 修、叫滿 2 次：開 gate"
grep -q '^問題: .*邏輯表要改' "$MG" || fail "gate 要寫卡在邏輯表要改：$(cat "$MG")"
fixg '"done"' 2 11 0 1 "等 agent 修、done 叫滿 2 次：開 gate"
fixg '"idle"' 2 5 0 0 "等 agent 修、第 2 次之後 10 分鐘內：先等 agent"
fixg '"working"' 2 11 0 0 "等 agent 修、agent 在做：不動"
# gate 開著時不再送也不再開
fixg '"idle"' 2 11 0 1 "叫滿開 gate"
fixround '"idle"' "$DN"
assert_eq "$(prd) $(stuck_gates) $(cantfix)" "0 1 0" "等 agent 修 gate 開著：不送、不開第二題、不通知交不回：$(cat "$OPSX_FAKE_LOG")"
# 答我來處理就不再叫、答再試從 0 算
printf 'status: answered\nanswer: 我來處理\n' >> "$MG"; fixround '"idle"' "$DN"
assert_eq "$(prd) $(stuck_gates)" "0 1" "等 agent 修答我來處理：不再送 pr：$(cat "$OPSX_FAKE_LOG")"
perl -pi -e 's/^answer: .*/answer: 再試 2 次/' "$MG"; fixround '"idle"' "$DN"
assert_eq "$(prd) $(stuck_gates)" "1 1" "等 agent 修答再試：從 0 算，送 pr 一次：$(cat "$OPSX_FAKE_LOG")"
# 從 0 算：舊的 2 次與 gate 都清掉，只剩這一輪的 1 次；沒清的話每輪都會照舊答案再送、永遠不再開 gate
assert_eq "$(jq -r '."demo/m".reasons["邏輯表要改"] | "\(.n) \(.gate // "無")"' "$ATT")" "1 無" "答再試後次數從 0 算、不帶舊 gate：$(cat "$ATT")"
# 重新叫滿：開第 2 題，不送
hb '邏輯表要改' 2 11 > "$ATT"; fixround '"idle"' "$DN"
assert_eq "$(prd) $(stuck_gates)" "0 2" "答再試後重新叫滿：開第 2 題 gate、不送 pr：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MG" "$ATT"

# --- 每個 agent hold 交回它的 skill（suite-only-blocker-hidden D2、D4、D8）：產邏輯表送 pr，跑全套與判審後改動送 babysit；
# 交不回照 D25 通知一次，pane 在做就不送 ---
# 驗收：suite-only-blocker-hidden specs/opsx-coordinate/spec.md「每個 agent hold 送對應的指令」每一列、「交不回的卡通知人一次（反例）」「pane 在工作時不送（反例）」
holdround() { # <hold> <agent_status JSON> <dispatch JSON>
  cards '[{"slug":"m","section":"等待中","hold":"'"$1"'","stage":"babysit","dispatch":'"$3"',"agent_status":'"$2"',"mr":'"$(mrj ready absent)"'}]'
  OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
}
cantback() { count "\\[demo/m\\] $1但交不回 pane"; }
holdw() { # <hold> <送 pr 次數> <送 babysit 次數>
  rm -f "$MEMO" "$MG" "$ATT"
  holdround "$1" '"idle"' "$DN"
  assert_eq "$(prd) $(babysat) $(cantback "$1")" "$2 $3 0" "$1、idle、沒有 drive：$(cat "$OPSX_FAKE_LOG")"
}
holdw "等 agent 修" 1 0
holdw "等 agent 產邏輯表" 1 0
holdw "等 agent 跑全套" 0 1
holdw "等 agent 判審後改動" 0 1
rm -f "$MEMO" "$MG" "$ATT"
holdround "等 agent 跑全套" '"idle"' '{"mode":"interactive","agent":"claude","pane":"w1:p1","drive_pid":null}'
assert_eq "$(babysat) $(cantback '等 agent 跑全套')" "0 1" "互動模式交不回：不送，通知一次：$(cat "$OPSX_FAKE_LOG")"
grep -F '[demo/m] 等 agent 跑全套但交不回 pane' "$OPSX_FAKE_LOG" | grep -qF '/opsx-workflow:babysit m' || fail "通知要說在 pane 跑哪個指令：$(cat "$OPSX_FAKE_LOG")"
holdround "等 agent 跑全套" '"idle"' '{"mode":"interactive","agent":"claude","pane":"w1:p1","drive_pid":null}'
assert_eq "$(babysat) $(cantback '等 agent 跑全套')" "0 0" "第二輪同一個 head 不再通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO" "$MG" "$ATT"
holdround "等 agent 跑全套" '"working"' "$DN"
assert_eq "$(babysat) $(cantback '等 agent 跑全套')" "0 0" "pane 在做：不送不通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MG" "$ATT"

# --- 等使用者審（stage 是 wait）：CI 紅、衝突、全綠都不送不通知不重派，gate 以外的 waiting 不當題處理；MR 合併照樣收尾 ---
WREV='"waiting":{"type":"等你審","action":"approve","gate_id":null,"needs":null,"question":"看完按「審過了」","recommended":null,"options":["審過了"]}'
wrev() { # <agent_status JSON> <mr JSON>
  rm -f "$MEMO"
  cards '[{"slug":"m","section":"待處理","stage":"wait","dispatch":'"$DN"',"agent_status":'"$1"',"mr":'"$2"','"$WREV"'}]'
  OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^agent prompt m ') $(any_stuck) $(count '^opsx (dispatch|stop|drive|relaunch)') $(count '^channel t1 \[demo/m\]')" "0 0 0 0" "等你審 $1 $2：$(cat "$OPSX_FAKE_LOG")"
}
for st in '"idle"' '"unknown"' null; do
  wrev "$st" "$(mrj pipeline:failed '"CI 紅"')"; wrev "$st" "$(mrj conflicts '"衝突"')"; wrev "$st" "$(mrj ready null)"
done
[ ! -f "$ATT" ] || fail "還沒審過不記叫過的次數：$(cat "$ATT")"
# 等你審時 MR 被關掉：通知一次，不叫 agent；重開之後再關算新的一次
closed() { # <state> <stuck JSON> <這輪要通知幾次> <說明>
  cards '[{"slug":"m","section":"等待中","stage":"wait","dispatch":'"$DN"',"agent_status":"idle","mr":'"$(mrj "$1" "$2")"'}]'
  OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(any_stuck) $(count '^agent prompt m ') $(count '^opsx (dispatch|drive)')" "$3 0 0" "$4：$(cat "$OPSX_FAKE_LOG")"
}
rm -f "$MEMO"
closed state:closed '"已關閉"' 1 "等你審的 MR 被關閉要通知"; closed state:closed '"已關閉"' 0 "同一件事只通知一次"
closed conflicts '"衝突"' 0 "重開後有衝突：還沒審過，不通知"; closed state:closed '"已關閉"' 1 "又關掉：再通知"
# 用量上限暫停中不交回（R3.2）：pane 沒額度，送了也白送，也不記次數
rm -f "$MEMO"; printf '%s\n' "$LIMIT_MSG" > "$AR"
OPSX_TEST_AGENT_READ="$AR" stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')" "$DN"
[ -n "$(memo_get _usage_limit resets_at)" ] || fail "這輪要是用量上限暫停中：$(cat "$MEMO")"
assert_eq "$(babysat)" 0 "暫停中不交回：$(cat "$OPSX_FAKE_LOG")"
[ ! -f "$ATT" ] || fail "暫停中不記次數：$(cat "$ATT")"
# MR 卡在交回原因的卡歸 MR 卡住那條路（R3.3）：revive 不重開、不補 drive
mrc() { # <agent_status JSON> <hold JSON> <memo JSON> <次數紀錄 JSON>
  rm -f "$MG"; printf '%s' "$3" > "$MEMO"; printf '%s' "$4" > "$ATT"
  cards '[{"slug":"m","section":"等待中","stage":"babysit","hold":'"$2"',"dispatch":'"$DN"',"agent_status":'"$1"',"mr":'"$(mrj pipeline:failed '"CI 紅"')"'}]'
  OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
}
mrc '"idle"' '"等協調者"' "$(jq -nc --arg t "$(ago 15)" '{_stuck: {"demo/m": $t}}')" "$(hb 'CI 紅' 1 5)"
assert_eq "$(count '^opsx (dispatch|stop|drive)')" 0 "交回等待中不重開也不補 drive：$(cat "$OPSX_FAKE_LOG")"
mrc '"working"' null '{}' '{}'
assert_eq "$(count '^opsx drive')" 0 "agent 在修 MR 不補 drive：$(cat "$OPSX_FAKE_LOG")"
mrc '"idle"' '"等協調者"' '{}' "$(hb 'CI 紅' 2 11)"
assert_eq "$(stuck_gates) $(count '^opsx (dispatch|drive)')" "1 0" "叫滿 2 次開 gate、不補 drive 不重開：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MG" "$ATT"
# MR 卡在要人決定的原因（draft）也不重開、不補 drive，只通知人（D29）
printf '%s' "$(jq -nc --arg t "$(ago 15)" '{_stuck: {"demo/m": $t}}')" > "$MEMO"
cards '[{"slug":"m","section":"等待中","stage":"babysit","hold":"等協調者","dispatch":'"$DN"',"agent_status":"idle","mr":'"$(mrj draft '"draft"')"'}]'
OPSX_TEST_COORDINATOR_UP=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(any_stuck) $(count '^opsx (dispatch|stop|drive)')" "1 0" "MR 卡在 draft 只通知人、不重開不補 drive：$(cat "$OPSX_FAKE_LOG")"
# 有 drive 在跑：babysit 是 drive 的事，照舊通知
printf '{}' > "$MEMO"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')" '{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":1}'
assert_eq "$(babysat)" 0 "有 drive 不交回：$(cat "$OPSX_FAKE_LOG")"
# 互動卡不交回（D12）：照舊通知人
printf '{}' > "$MEMO"; stk '"idle"' "$(mrj pipeline:failed '"CI 紅"')" "${DN/autopilot/interactive}"
assert_eq "$(babysat) $(any_stuck)" "0 1" "互動卡不交回、通知人：$(cat "$OPSX_FAKE_LOG")"
# 衝突與 CI 紅在同一個 head 交替：各數各的，衝突第三次才開 gate
age_hb() { jq --arg t "$(ago 11)" '."demo/m".reasons |= map_values(.at = $t)' "$ATT" > "$FX/att.tmp"; mv "$FX/att.tmp" "$ATT"; }
rm -f "$MEMO" "$ATT" "$MG"; : > "$FX/hb-seq"
for why in conflicts:衝突 "pipeline:failed:CI 紅" conflicts:衝突 conflicts:衝突; do
  stk '"idle"' "$(mrj "${why%:*}" "\"${why##*:}\"")" "$DN"; babysat >> "$FX/hb-seq"; age_hb
done
stuck_gates >> "$FX/hb-seq"
assert_eq "$(tr '\n' ' ' < "$FX/hb-seq")" "1 1 1 0 1 " "衝突與 CI 紅交替：$(cat "$ATT")"
rm -f "$MEMO" "$DISP" "$ATT" "$MG"

# --- 十分鐘內第二次掛掉才通知 ---
cards '[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"}]'
printf '{"_redispatched":{"demo/u":"%s"}}' "$(ago 5)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "十分鐘內不重派"
assert_eq "$(notes)" 1 "十分鐘內第二次掛掉要通知：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 0 "同一次重派只通知一次"

# --- 重派成功不通知 ---
rm -f "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx stop u --repo $R --by coordinate\$" "$OPSX_FAKE_LOG"; assert_grep '^opsx dispatch u ' "$OPSX_FAKE_LOG"
assert_eq "$(notes)" 0 "重派成功不通知"
rm -f "$MEMO"

# --- 重派過的卡下一輪、十分鐘內又掛，通知一次 ---
cards '[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 1 "第一次掛掉重派：$(cat "$OPSX_FAKE_LOG")"
cards '[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "下一輪十分鐘內不重派"
assert_eq "$(notes)" 1 "下一輪十分鐘內又掛要通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- 每輪最後回收孤兒 pane：呼叫 opsx reap；dry 只記 DRY；reap 失敗不影響這一輪的結束 ---
cards '[]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx reap$')" 1 "每輪呼叫一次 opsx reap：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(tail -n 1 "$OPSX_FAKE_LOG")" "opsx reap" "reap 是這一輪最後一個動作"
round --dry || fail "dry rc: $(cat "$FX/out")"
assert_grep "DRY opsx reap" "$LOG"
assert_eq "$(count '^opsx reap')" 0 "dry 不呼叫 opsx reap"
export OPSX_TEST_FAIL_reap="herdr 讀不到"
round || fail "reap 失敗不該讓這一輪失敗：$(cat "$FX/out")"
unset OPSX_TEST_FAIL_reap
assert_grep "rc1 .*opsx reap" "$LOG"
assert_grep "== 結束" "$LOG"

# --- 主 change（卡名 = PR 名，changes[] 是子 change）與 feature session ---
sess_wp() { # <m1 的 status>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: f
    depends-on: []
    prs:
      - name: m1
        branch: feat/m1/u
        status: $1
        depends-on: []
        changes:
          - name: s1
            status: done
  - name: f2
    prs:
      - name: m2
        branch: feat/m2/u
        status: pending
        depends-on: [m1]
        changes:
          - name: t1
            status: pending
  - name: g
    depends-on: [m1]
    prs:
      - name: m3
        branch: feat/m3/u
        status: pending
        depends-on: []
        changes:
          - name: t3
            status: pending
EOF
}
mkcard m2 m3; printf '{}' > "$DISP"; rm -f "$MEMO"

# 主 change m2 的依賴 m1 沒合：不派；m3 屬於有依賴的 feature g，由 session 派、不單獨派；g 的依賴沒合也不開
sess_wp pending
cards '[{"slug":"m2"},{"slug":"m3"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "依賴沒合：主 change 不派、feature 不開：$(cat "$OPSX_FAKE_LOG")"
grep '⏳' "$LOG" | grep 'm2' | grep -q 'm1' || fail "主 change m2 要記等 m1：$(cat "$LOG")"
grep '⏳' "$LOG" | grep 'feature g' | grep -q 'm1' || fail "feature g 要記等 m1：$(cat "$LOG")"

# m1 合了：m2 照舊單獨派（f2 沒有依賴、只有一個 PR，不是 session feature），g 開一個 session，m3 不單獨派
sess_wp merged
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch m2 --agent claude" "$OPSX_FAKE_LOG"
assert_eq "$(count '^opsx dispatch --feature g ')" 1 "g 開一次 session：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^opsx dispatch --feature g --only m3 --agent claude --mode autopilot --repo $R" "$OPSX_FAKE_LOG"
assert_not_grep "^opsx dispatch m3" "$OPSX_FAKE_LOG"
rm -f "$MEMO"

# 主 change 合併、agent 不在：PR 標 merged，還沒 done 的子 change 一起標 done
sess_wp merged
printf '{"demo/m2":{"mode":"stopped","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/m2/u"}}' > "$DISP"
cards "[$(merged m2 2026-11-07T12:00:00Z null null)]"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive m2 -y$' "$OPSX_FAKE_LOG"
assert_eq "$(wp_status m2)" merged "主 change 的 PR 要標 merged"
assert_eq "$(wp_change t1)" done "主 change 底下的子 change 要標 done"

# session 還在做別的主 change（m4）：收尾已合併的 m3 不 stop、不移除共用的 worktree，歸檔照做
mkdir -p "$R/.claude/worktrees/g"; rm -f "$MEMO"; mkcard m4
G_SESS='"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"g","feature":"g","drive_pid":null'
printf '{"demo/m3":{%s,"branch":"feat/m3/u","worktree":"%s"},"demo/m4":{%s,"branch":"feat/m4/u","worktree":"%s"}}' "$G_SESS" "$R/.claude/worktrees/g" "$G_SESS" "$R/.claude/worktrees/g" > "$DISP"
mkdir -p "$OPSX_STATE_DIR-protected"; printf '{"demo/m3":{"mode":"autopilot"},"demo/m4":{"mode":"autopilot"}}' > "$OPSX_STATE_DIR-protected/authz.json"
cards "[$(merged m3 2026-11-07T12:00:00Z '{"mode":"autopilot","agent":"claude","pane":"w1:p9","feature":"g","drive_pid":null}' '"unknown"')]"
round || fail "rc: $(cat "$FX/out")"
# review R3.7：協調者標條目 stopped 時受保護位置的模式一起改（沙盒外跑時寫得進，design D14）
assert_eq "$(jq -r '."demo/m3".mode' "$OPSX_STATE_DIR-protected/authz.json")" stopped "協調者停 m3 要改受保護位置的模式"
assert_eq "$(jq -r '."demo/m4".mode' "$OPSX_STATE_DIR-protected/authz.json")" autopilot "還在做的 m4 受保護位置不動"
rm -f "$OPSX_STATE_DIR-protected/authz.json"
assert_grep '^openspec archive m3 -y$' "$OPSX_FAKE_LOG"
assert_not_grep '^opsx stop m3' "$OPSX_FAKE_LOG"
assert_not_grep 'worktree remove' "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."demo/m3".mode' "$DISP")" stopped "歸檔的 m3 條目標 stopped（不送 stop 給 pane）"
assert_eq "$(jq -r '."demo/m3".stopped_by' "$DISP")" coordinate "coordinate 自己標的 stopped 記 stopped_by coordinate"
assert_eq "$(jq -r '."demo/m4".mode' "$DISP")" autopilot "還在做的 m4 不動"
# 接著 m4 也合併：已歸檔的 m3（資料夾搬走了）不算還活著的兄弟，m4 要 stop、移除 worktree
mv "$R/openspec/changes/m3" "$FX/m3-archived"
cards "[$(merged m4 2026-11-07T12:30:00Z '{"mode":"autopilot","agent":"claude","pane":"w1:p9","feature":"g","drive_pid":null}' '"unknown"')]"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^opsx stop m4' "$OPSX_FAKE_LOG"
assert_grep "worktree remove $R/.claude/worktrees/g" "$OPSX_FAKE_LOG"
mv "$FX/m3-archived" "$R/openspec/changes/m3"

# --- session 條目就位後的收尾（session-archive-wake）：叫醒同 feature 的下一個主 change、最後一個收完關 session ---
wake_wp() { # <m3 的 status>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: g
    depends-on: []
    prs:
      - name: m3
        branch: feat/m3/u
        status: $1
        depends-on: []
        changes:
          - name: t3
            status: pending
      - name: m4
        branch: feat/m4/u
        status: pending
        depends-on: [m3]
        changes:
          - name: t4
            status: pending
  - name: h
    depends-on: []
    prs:
      - name: x9
        branch: feat/x9/u
        status: pending
        depends-on: [m3]
        changes:
          - name: t9
            status: pending
EOF
}
# wake_disp <@g 的 mode>：session 條目、m3 是成員；m4 還沒有條目
wake_disp() {
  printf '{"demo/@g":{"workspace":"demo","workspace_id":"w1","tab":"w1:t9","pane":"w1:p9","agent":"claude","model":"claude-opus-5-5","mode":"%s","worktree":"%s","started_at":"2026-11-07T10:00:00+08:00","drive_pid":null},"demo/m3":{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m3/u","worktree":"%s"}}' "$1" "$R/.claude/worktrees/g" "$R/.claude/worktrees/g" > "$DISP"
}
GM='{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null}'
mkcard m3 m4 x9; mkdir -p "$R/.claude/worktrees/g"; rm -f "$MEMO"

# 收尾後叫醒同 feature 的下一個主 change：直接送 herdr、不寫佇列；別的 feature 不叫醒；同一輪不再單卡派 m4
wake_wp pending; wake_disp autopilot
cards "[$(merged m3 2026-11-07T12:00:00Z "$GM" '"idle"'),{\"slug\":\"m4\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive m3 -y$' "$OPSX_FAKE_LOG"
assert_grep '^agent prompt g \[m4\] /opsx-workflow:apply m4$' "$OPSX_FAKE_LOG"
assert_not_grep 'x9' "$OPSX_FAKE_LOG"
assert_not_grep '^opsx stop' "$OPSX_FAKE_LOG"
assert_not_grep '^opsx dispatch m4' "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."demo/m4" | [.via, .feature, .herdr_name, .branch] | join(" ")' "$DISP")" "@g g g feat/m4/u" "m4 的成員條目"
assert_eq "$(jq -r '."demo/m4".pane' "$DISP")" "$(jq -r '."demo/@g".pane' "$DISP")" "m4 的 pane 取自 session 條目"
assert_eq "$(jq -r '."demo/x9"' "$DISP")" null "別的 feature 不寫條目"
assert_eq "$(jq -r '."demo/m3".mode' "$DISP")" stopped "歸檔的 m3 條目標 stopped"
assert_eq "$(jq -r '."demo/@g".mode' "$DISP")" autopilot "還有 m4，session 不關"
assert_no_file "$OPSX_STATE_DIR/herdr-queue/demo-m4.tsv"

# session 成員收尾前也比對 scenario：少了就不歸檔、不叫醒下一個、條目不標 stopped，開 gate
wake_wp pending; wake_disp autopilot; rm -f "$MEMO"
mkdir -p "$R/openspec/specs/cap" "$R/openspec/changes/m3/specs/cap"
printf '## Requirements\n\n### Requirement: R\n\n#### Scenario: A\n\n#### Scenario: B\n' > "$R/openspec/specs/cap/spec.md"
printf '## MODIFIED Requirements\n\n### Requirement: R\n\n#### Scenario: A\n' > "$R/openspec/changes/m3/specs/cap/spec.md"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^openspec archive m3')" 0 "成員少 scenario 不歸檔：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep '^agent prompt g' "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."demo/m3".mode' "$DISP")" autopilot "不歸檔的成員條目不標 stopped"
assert_grep '"R" 少了 scenario "B"' "$R/openspec/changes/m3/gates.md"
rm -rf "$R/openspec/specs/cap" "$R/openspec/changes/m3/specs" "$R/openspec/changes/m3/gates.md"

# --dry：不寫 dispatch.json、不送 herdr
wake_wp pending; wake_disp autopilot; cp "$DISP" "$FX/disp-before.json"
round --dry || fail "rc: $(cat "$FX/out")"
assert_eq "$(cat "$DISP")" "$(cat "$FX/disp-before.json")" "--dry 不改 dispatch.json"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"
# --dry 不標 workplan，所以預先標好 m3 merged 才走得到叫醒；m4 的條目沒寫，名字照樣是 session 的 g
wake_wp merged; wake_disp autopilot
round --dry || fail "rc: $(cat "$FX/out")"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"
assert_grep 'DRY herdr agent prompt g \[m4\] /opsx-workflow:apply m4$' "$FX/out"

# session 不活時不叫醒
wake_wp pending; wake_disp stopped
cards "[$(merged m3 2026-11-07T12:00:00Z "$GM" '"idle"')]"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive m3 -y$' "$OPSX_FAKE_LOG"
assert_not_grep '^agent prompt g' "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."demo/m4"' "$DISP")" null "session 停了不寫 m4 的條目"
assert_eq "$(jq -r '."demo/@g".mode' "$DISP")" stopped "人停的 session 條目留著"

# 最後一個成員收完關 session：m3 早就歸檔（條目 stopped），m4 是唯一的成員
close_disp() {
  printf '{"demo/@g":{"workspace":"demo","workspace_id":"w1","tab":"w1:t9","pane":"w1:p9","agent":"claude","model":"claude-opus-5-5","mode":"autopilot","worktree":"%s","started_at":"2026-11-07T10:00:00+08:00","drive_pid":null},"demo/m3":{"mode":"stopped","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m3/u"},"demo/m4":{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m4/u"}}' "$R/.claude/worktrees/g" > "$DISP"
}
wake_wp merged; close_disp; mv "$R/openspec/changes/m3" "$FX/m3-archived"
cards "[$(merged m4 2026-11-07T12:30:00Z "$GM" '"idle"')]"
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^(openspec archive|opsx stop|git -C [^ ]+ (worktree remove|branch -D))' "$OPSX_FAKE_LOG")"
assert_eq "$got" "openspec archive m4 -y
opsx stop @g --repo $R --by coordinate
git -C $R worktree remove $R/.claude/worktrees/g
git -C $R branch -D feat/m3/u
git -C $R branch -D feat/m4/u" "關 session 的順序：stop、不 --force 移 worktree、刪已合併成員的分支"
assert_eq "$(jq -r '."demo/@g"' "$DISP")" null "session 條目拿掉"
# 之後同名 session 開得起來：真的 opsx dispatch --feature g 不因 session 條目或 agent 名被擋
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: g
    depends-on: []
    prs:
      - name: m5
        branch: feat/m5/u
        status: pending
        depends-on: []
        changes:
          - name: t5
            status: pending
EOF
mkcard m5
bash "$OPSX_ROOT/bin/opsx" dispatch --feature g --agent claude --mode autopilot --repo "$R" > "$FX/dispatch-out" 2>&1
assert_not_grep '已經派出去' "$FX/dispatch-out"
assert_not_grep 'agent_name_taken' "$FX/dispatch-out"
assert_grep '^agent start g ' "$OPSX_FAKE_LOG"
# 真的 dispatch 寫了 g 的 settings 檔；留著的話，後面 session g 的 idle 卡每輪都會讀假 herdr 的 process-info 判成遺失
rm -f "$OPSX_STATE_DIR/settings/demo-g-autopilot.json"

# 同名 feature 第二次關 session：上一輪的成員 m3 條目還在、分支已刪（假 git 對 refs/heads/feat/m3/u 回錯），不對它 branch -D，照樣關完
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: g
    depends-on: []
    prs:
      - name: m3
        branch: feat/m3/u
        status: merged
        depends-on: []
        changes:
          - name: t3
            status: done
      - name: m5
        branch: feat/m5/u
        status: pending
        depends-on: [m3]
        changes:
          - name: t5
            status: pending
EOF
printf '{"demo/@g":{"workspace":"demo","workspace_id":"w1","tab":"w1:t9","pane":"w1:p9","agent":"claude","model":"claude-opus-5-5","mode":"autopilot","worktree":"%s","started_at":"2026-11-08T10:00:00+08:00","drive_pid":null},"demo/m3":{"mode":"stopped","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m3/u"},"demo/m5":{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m5/u"}}' "$R/.claude/worktrees/g" > "$DISP"
mkdir -p "$R/.claude/worktrees/g"
cards "[$(merged m5 2026-11-08T12:30:00Z "$GM" '"idle"')]"
OPSX_TEST_GIT_FAIL=refs/heads/feat/m3/u round || fail "rc: $(cat "$FX/out")"
assert_not_grep 'branch -D feat/m3/u' "$OPSX_FAKE_LOG"
assert_grep "^git -C $R branch -D feat/m5/u\$" "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."demo/@g"' "$DISP")" null "第二次關 session 也拿掉條目：$(cat "$LOG")"
# rev-parse 不是「分支不在」而是 git 自己出錯（退出 128）：不刪分支、session 條目留著、記 ??
printf '{"demo/@g":{"workspace":"demo","workspace_id":"w1","tab":"w1:t9","pane":"w1:p9","agent":"claude","model":"claude-opus-5-5","mode":"autopilot","worktree":"%s","started_at":"2026-11-08T10:00:00+08:00","drive_pid":null},"demo/m3":{"mode":"stopped","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m3/u"},"demo/m5":{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m5/u"}}' "$R/.claude/worktrees/g" > "$DISP"
OPSX_TEST_GIT_FAIL=refs/heads/feat/m3/u OPSX_TEST_GIT_FAIL_RC=128 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'branch -D')" 0 "git 出錯不刪分支：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(jq -r '."demo/@g" | type' "$DISP")" object "git 出錯 session 條目留著"
grep '??' "$LOG" | grep -q 'feat/m3/u' || fail "要記 ?? 含分支名：$(cat "$LOG")"
cards "[$(merged m4 2026-11-07T12:30:00Z "$GM" '"idle"')]"

# 成員分支上有只在本機的 commit：只跳過那個分支，記 ??，其他成員照處理，session 條目照拿掉（留著會被 dispatch_features 當成人停的，剩下的 PR 不再開 session）
wake_wp merged; close_disp
OPSX_TEST_GIT_UNPUSHED=1 round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'branch -D')" 0 "有未推的 commit 不刪：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^git -C $R rev-list --count refs/heads/feat/m3/u --not --remotes\$" "$OPSX_FAKE_LOG"
assert_grep "^git -C $R rev-list --count refs/heads/feat/m4/u --not --remotes\$" "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."demo/@g"' "$DISP")" null "有未推的 commit 也拿掉 session 條目：$(cat "$LOG")"
grep '??' "$LOG" | grep -q 'feat/m3/u' || fail "要記 ?? 含分支名：$(cat "$LOG")"
grep '??' "$LOG" | grep -q 'feat/m4/u' || fail "每個未推的分支都要記 ??：$(cat "$LOG")"

# worktree 移不掉時留給人
wake_wp merged; close_disp
OPSX_TEST_GIT_FAIL=remove round || fail "rc: $(cat "$FX/out")"
assert_grep "worktree remove $R/.claude/worktrees/g" "$OPSX_FAKE_LOG"
assert_eq "$(count 'branch -D')" 0 "worktree 刪不掉不刪分支"
assert_eq "$(jq -r '."demo/@g".mode' "$DISP")" autopilot "worktree 刪不掉 session 條目留著"
grep '??' "$LOG" | grep -q '刪不掉' || fail "要記 worktree 刪不掉：$(cat "$LOG")"
mv "$FX/m3-archived" "$R/openspec/changes/m3"; rm -rf "$R/openspec/changes/m5" "$R/openspec/changes/x9"

# session 的 pane 不在了：只停 session 條目一次，整個 feature 重派一次，不逐卡 stop、不逐卡派，成員條目不動
sess_wp merged; rm -f "$MEMO"
G_ENTRY='"mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null'
G_MEMBER='"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null'
printf '{"demo/@g":{%s},"demo/m3":{%s,"branch":"feat/m3/u"},"demo/m4":{%s,"branch":"feat/m4/u"}}' "$G_ENTRY" "$G_MEMBER" "$G_MEMBER" > "$DISP"
cp "$DISP" "$FX/disp-before.json"
GD='{"mode":"autopilot","agent":"claude","pane":"w1:p9","feature":"g","drive_pid":null}'
cards '[{"slug":"m3","section":"進行中","dispatch":'"$GD"',"agent_status":"unknown"},{"slug":"m4","section":"進行中","dispatch":'"$GD"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^opsx (stop|dispatch)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "opsx stop @g --repo $R --by coordinate
opsx dispatch --feature g --only m3 --agent claude --mode autopilot --repo $R" "session 死掉：停 session 條目、feature 重派一次"
assert_eq "$(jq -S '{m3: ."demo/m3", m4: ."demo/m4"}' "$DISP")" "$(jq -S '{m3: ."demo/m3", m4: ."demo/m4"}' "$FX/disp-before.json")" "成員條目不動"
assert_eq "$(notes)" 0 "session 重派成功（含同一輪第二張卡）不通知：$(cat "$OPSX_FAKE_LOG")"
# 十分鐘內第二次掛掉：新 memo、5 分鐘前重派過；兩張卡一件事，通知一次，鍵綁 feature 與那個時間
rm -f "$MEMO"
seeded="$(ago 5)"
printf '{"_redispatched":{"demo/@g":"%s"}}' "$seeded" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "十分鐘內不再重派這個 feature"
assert_eq "$(notes)" 1 "feature session 十分鐘內第二次掛掉要通知一次：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _notified "demo/@g/dead/$seeded")" ] || fail "_notified 要有 demo/@g/dead/${seeded}：$(cat "$MEMO")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 0 "同一次重派只通知一次"
# session 共用 pane 卡在終端機：兩張卡一件事一則，兩張都不等了才清鍵
rm -f "$MEMO"
BW='"waiting":{"type":"終端機等待輸入","gate_id":null,"question":"agent 在終端機等輸入","recommended":"開啟 pane","options":["開啟 pane"]}'
cards '[{"slug":"m3","section":"待處理","dispatch":'"$GD"',"agent_status":"blocked",'"$BW"'},{"slug":"m4","section":"待處理","dispatch":'"$GD"',"agent_status":"blocked",'"$BW"'}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1 "共用 pane 卡住兩張卡只通知一次：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _notified demo/@g/blocked/w1:p9)" ] || fail "_notified 要有 demo/@g/blocked/w1:p9：$(cat "$MEMO")"
cards '[{"slug":"m3","section":"進行中","dispatch":'"$GD"',"agent_status":"working"},{"slug":"m4","section":"待處理","dispatch":'"$GD"',"agent_status":"blocked",'"$BW"'}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 0 "m4 還卡著：m3 不等了不能讓鍵被清而重送：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _notified demo/@g/blocked/w1:p9)" ] || fail "m4 還卡著，鍵要留著：$(cat "$MEMO")"
cards '[{"slug":"m3","section":"進行中","dispatch":'"$GD"',"agent_status":"working"},{"slug":"m4","section":"進行中","dispatch":'"$GD"',"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _notified demo/@g/blocked/w1:p9)" "" "兩張都不等了要清鍵：$(cat "$MEMO")"
rm -f "$MEMO"

# 人停的成員卡不被撿回（C-human-stop）：人先停 m4，之後 session 的 pane 不在了
GS='{"mode":"stopped","agent":"claude","pane":"w1:p9","feature":"g","drive_pid":null}'
printf '{"demo/@g":{%s},"demo/m3":{%s,"branch":"feat/m3/u"},"demo/m4":{"mode":"stopped","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null,"branch":"feat/m4/u"}}' "$G_ENTRY" "$G_MEMBER" > "$DISP"
cards '[{"slug":"m3","section":"進行中","dispatch":'"$GD"',"agent_status":"unknown"},{"slug":"m4","section":"進行中","dispatch":'"$GS"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^opsx (stop|dispatch)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "opsx stop @g --repo $R --by coordinate
opsx dispatch --feature g --only m3 --agent claude --mode autopilot --repo $R" "人停 m4 後 session 死掉：只停 session 條目、feature 重派一次"
assert_eq "$(jq -r '."demo/m4".mode' "$DISP")" stopped "人停的 m4 仍是 stopped"
rm -f "$MEMO"
cp "$WP0" "$R/openspec/workplan.yaml"; printf '{}' > "$DISP"

# 重派不收單卡派過的卡：sd1 單卡派過、停了、worktree 還在（條目沒有 via），sd2 是 session 成員
sd_wp() { # <sd2 的 status>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: sd
    depends-on: []
    prs:
      - name: sd1
        branch: feat/sd1/u
        status: pending
        depends-on: []
        changes:
          - name: u1
            status: pending
      - name: sd2
        branch: feat/sd2/u
        status: $1
        depends-on: []
        changes:
          - name: u2
            status: pending
EOF
}
mkcard sd1 sd2; mkdir -p "$R/.claude/worktrees/sd1"; rm -f "$MEMO"
SDM='{"mode":"autopilot","agent":"claude","pane":"w1:p9","feature":"sd","drive_pid":null}'
printf '{"demo/@sd":{%s},"demo/sd2":{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"sd","via":"@sd","feature":"sd","drive_pid":null,"branch":"feat/sd2/u"},"demo/sd1":{"mode":"stopped","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/sd1/u","worktree":"%s"}}' "$G_ENTRY" "$R/.claude/worktrees/sd1" > "$DISP"
cp "$DISP" "$FX/disp-before.json"
sd_wp pending
cards '[{"slug":"sd2","section":"進行中","dispatch":'"$SDM"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^opsx (stop|dispatch)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "opsx stop @sd --repo $R --by coordinate
opsx dispatch --feature sd --only sd2 --agent claude --mode autopilot --repo $R" "重派的 --only 不含單卡派過的 sd1"
assert_eq "$(jq -S '."demo/sd1"' "$DISP")" "$(jq -S '."demo/sd1"' "$FX/disp-before.json")" "sd1 的條目不動"
rm -f "$MEMO"

# 去掉單卡派過的卡之後沒有卡可交：不停 session、不派，記一行 --
sd_wp merged
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "沒有卡可交不重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx stop')" 0 "沒有卡可交不停 session：$(cat "$OPSX_FAKE_LOG")"
grep -- '-- ' "$LOG" | grep 'demo/@sd' | grep -q '不重派' || fail "要記沒有卡可交、不重派：$(cat "$LOG")"
rm -f "$MEMO"

# session-dispatch「重派交回 pane 與 worktree 都不在的單卡」：sd1 單卡派過、pane 已收、條目沒停，worktree 已不在，跟開 session 時一樣交回
sd_wp pending
printf '{"demo/@sd":{%s},"demo/sd2":{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"sd","via":"@sd","feature":"sd","drive_pid":null,"branch":"feat/sd2/u"},"demo/sd1":{"mode":"autopilot","agent":"claude","pane":"w1:p3","drive_pid":null,"branch":"feat/sd1/u","worktree":"%s","reaped_at":"2026-12-10T18:44:39+08:00"}}' "$G_ENTRY" "$R/.claude/worktrees/sd1-gone" > "$DISP"
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^opsx (stop|dispatch)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "opsx stop @sd --repo $R --by coordinate
opsx dispatch --feature sd --only sd1,sd2 --agent claude --mode autopilot --repo $R" "重派交回 pane 與 worktree 都不在的 sd1"
rmdir "$R/.claude/worktrees/sd1"; rm -f "$MEMO"; printf '{}' > "$DISP"

# 單卡收尾後叫醒同 feature 的下一個主 change：wk1 是單卡派的（條目沒有 feature），session @wk 活著，wk2 依賴 wk1
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: wk
    depends-on: []
    prs:
      - name: wk1
        branch: feat/wk1/u
        status: pending
        depends-on: []
        changes:
          - name: v1
            status: pending
      - name: wk2
        branch: feat/wk2/u
        status: pending
        depends-on: [wk1]
        changes:
          - name: v2
            status: pending
EOF
mkcard wk1 wk2; mkdir -p "$R/.claude/worktrees/wk"
WK1='{"mode":"autopilot","agent":"claude","pane":"w1:p5","drive_pid":null}'
printf '{"demo/@wk":{"workspace":"demo","workspace_id":"w1","tab":"w1:t9","pane":"w1:p9","agent":"claude","model":"claude-opus-5-5","mode":"autopilot","worktree":"%s","started_at":"2026-11-07T10:00:00+08:00","drive_pid":null},"demo/wk1":{"mode":"autopilot","agent":"claude","pane":"w1:p5","drive_pid":null,"branch":"feat/wk1/u"}}' "$R/.claude/worktrees/wk" > "$DISP"
cards "[$(merged wk1 2026-11-07T12:00:00Z "$WK1" '"unknown"'),{\"slug\":\"wk2\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive wk1 -y$' "$OPSX_FAKE_LOG"
got="$(grep -E '^(agent prompt|opsx stop)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "agent prompt wk [wk2] /opsx-workflow:apply wk2
opsx stop wk1 --repo $R --by coordinate" "叫醒在 opsx stop 之前：stop 先標 stopped，chain 就不接"
assert_eq "$(jq -r '."demo/wk2" | [.via, .feature, .pane] | join(" ")' "$DISP")" "@wk wk w1:p9" "wk2 的成員條目取自 session"

# session 不在：照舊收尾，不叫醒
printf '{"demo/wk1":{"mode":"autopilot","agent":"claude","pane":"w1:p5","drive_pid":null,"branch":"feat/wk1/u"}}' > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_grep '^openspec archive wk1 -y$' "$OPSX_FAKE_LOG"
assert_grep '^opsx stop wk1 ' "$OPSX_FAKE_LOG"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."demo/wk2"' "$DISP")" null "session 不在不寫 wk2 的條目"
rm -rf "$R/openspec/changes/wk1" "$R/openspec/changes/wk2" "$R/.claude/worktrees/wk"; rm -f "$MEMO"; printf '{}' > "$DISP"

# 名稱不合法而有 depends-on 的 feature：不由 session 代管，卡照單卡派，等 feature 的 depends-on 合了才派
bd_wp() { # <dd1 的 status>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: dd
    depends-on: []
    prs:
      - name: dd1
        branch: feat/dd1/u
        status: $1
        depends-on: []
        changes:
          - name: dd1
            status: pending
  - name: Bad_D
    depends-on: [dd1]
    prs:
      - name: bd1
        branch: feat/bd1/u
        status: pending
        depends-on: []
        changes:
          - name: bd1
            status: pending
EOF
}
mkcard bd1
bd_wp pending
cards '[{"slug":"bd1"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "feature 的依賴沒合不派：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'Bad_D' || fail "壞名稱又有 depends-on 要記 ??：$(cat "$LOG")"
grep '⏳' "$LOG" | grep 'bd1' | grep -q 'dd1' || fail "bd1 要記等 dd1：$(cat "$LOG")"
rm -f "$MEMO"
bd_wp merged
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch bd1 --agent claude" "$OPSX_FAKE_LOG"
rm -rf "$R/openspec/changes/bd1" "$R/openspec/changes/sd1" "$R/openspec/changes/sd2"; rm -f "$MEMO"; cp "$WP0" "$R/openspec/workplan.yaml"; printf '{}' > "$DISP"

# --- 分支被別的 worktree 佔著（held-branch-guard/worktree-held-check）---
export OPSX_TEST_REAL_GIT="$REAL_GIT"
cat >> "$R/openspec/workplan.yaml" <<'EOF'
  - name: demo-m
    prs:
      - name: m
        branch: feat/m/u
        status: pending
        depends-on: []
        changes:
          - name: m
            status: pending
  - name: demo-n
    prs:
      - name: n
        branch: feat/n/u
        status: pending
        depends-on: []
        changes:
          - name: n
            status: pending
EOF
mkcard m n
"$REAL_GIT" -C "$R" worktree add -q "$R/.claude/worktrees/c" -b feat/m/u
"$REAL_GIT" -C "$R" branch -q feat/n/u
# 被活的 pane 佔著：不派、不記 ??；沒被佔的 n 照派；這輪 git worktree list 只跑一次
printf '{"demo/c":{"mode":"autopilot","agent":"claude","pane":"w1:pc","drive_pid":null,"worktree":"%s"}}' "$R/.claude/worktrees/c" > "$DISP"
rm -f "$MEMO"
cards '[{"slug":"m"},{"slug":"n"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch m ')" 0 "分支被活的 pane 佔著不派：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^opsx dispatch n " "$OPSX_FAKE_LOG"
grep -- ' -- ' "$LOG" | grep 'demo/m' | grep -q '\.claude/worktrees/c' || fail "log 要有含 m 與佔著的 worktree 的 -- 行：$(cat "$LOG")"
grep 'demo/m' "$LOG" | grep -q '??' && fail "被活的 pane 佔著不記 ??：$(cat "$LOG")"
assert_eq "$(count 'worktree list')" 1 "每個 repo 每輪只跑一次 git worktree list：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(notes)" 0 "被活的 pane 佔著不通知"
# 佔著的 pane 停了：兩輪都不派，通知只送一次，第二輪只記 --
printf '{"demo/c":{"mode":"stopped","agent":"claude","pane":"w1:pc","drive_pid":null,"worktree":"%s"}}' "$R/.claude/worktrees/c" > "$DISP"
cards '[{"slug":"m"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "沒有活的 pane 也不派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(notes)" 1 "沒有活的 pane 通知一次：$(cat "$OPSX_FAKE_LOG")"
grep '^notification show \[demo/m\]' "$OPSX_FAKE_LOG" | grep -q '\.claude/worktrees/c' || fail "通知要寫出佔著的 worktree：$(cat "$OPSX_FAKE_LOG")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 0 "第二輪也不派"
assert_eq "$(notes)" 0 "第二輪不重送"
assert_eq "$(grep 'demo/m' "$LOG" | grep -vc ' -- ')" 0 "第二輪只記 --：$(cat "$LOG")"
grep 'demo/m' "$LOG" | grep -q ' -- ' || fail "第二輪要記 --：$(cat "$LOG")"
# 卡自己的 worktree 不算被佔：parked、已答過的 m，分支在 .claude/worktrees/m 照樣重派
"$REAL_GIT" -C "$R" worktree remove "$R/.claude/worktrees/c"
"$REAL_GIT" -C "$R" worktree add -q "$R/.claude/worktrees/m" feat/m/u
printf '{"demo/m":{"mode":"stopped","agent":"claude","pane":"w1:pm","drive_pid":null,"worktree":"%s"}}' "$R/.claude/worktrees/m" > "$DISP"
printf '{"_parked":{"demo/m":{"at":"2026-11-10T10:00:00+08:00","gate":"g9","merged":[],"answered":true}}}' > "$MEMO"
cards '[{"slug":"m","section":"待指派"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch m " "$OPSX_FAKE_LOG"
"$REAL_GIT" -C "$R" worktree remove "$R/.claude/worktrees/m"
unset OPSX_TEST_REAL_GIT
rm -f "$MEMO"; cp "$WP0" "$R/openspec/workplan.yaml"; printf '{}' > "$DISP"

# --- 子 change 的 gate：卡的 waiting 只帶主 change 的，session 裡子 change 的 open gate 也要記 ?? 並通知一次，不代答 ---
SUBW='{"type":"等待決定","mode":null,"needs":"run","gate_id":"eval-run-r1","question":"要在 sandbox 外跑 eval","recommended":"跑","options":["跑"]}'
printf '%s' '{"repo_paths":{"demo":"'"$R"'"},"cards":[],"errors":[],"orphans":[],"sessions":[{"repo":"demo","feature":"f","mains":[{"slug":"m1","subs":[{"slug":"s1","waiting":'"$SUBW"'},{"slug":"s2","waiting":null}]}]}]}' > "$OPSX_TEST_COLLECT_JSON"
round || fail "子 change gate rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep -q 'demo/m1/s1 gate eval-run-r1 要人在終端機跑指令' || fail "子 change 的 gate 要記 ??：$(cat "$LOG")"
assert_eq "$(count '^notification show')" 1 "子 change 的 gate 通知一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx answer')" 0 "子 change 的 gate 不代答"
grep -q 'demo/m1/s2' "$LOG" && fail "沒有 gate 的子 change 不記：$(cat "$LOG")"
round || fail "子 change gate 第二輪 rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "同一個子 change gate 第二輪不再通知"
rm -f "$MEMO"

# --- 啟動參數遺失就 relaunch（relaunch-auto）---
# pi <名> <jq 濾鏡>：從 claude 的真樣本改出一份 process-info，$SET 是這張卡的 settings 檔
PIS="$OPSX_ROOT/tests/fakes/herdr-samples"
CL='.result.process_info.foreground_processes[] | select(.argv0 == "claude")'
pi() { jq --arg s "$SET" "$2" "$PIS/process-info-claude.json" > "$FX/pi-$1.json"; }
mkdir -p "$OPSX_STATE_DIR/settings"; mkcard ra
SET="$OPSX_STATE_DIR/settings/demo-ra-autopilot.json"; printf '{}' > "$SET"
pi full "($CL | .argv[6]) = \$s"
pi lost "($CL | .argv) = [\"claude\",\"--resume\",\"abc\"]"
pi two '.result.process_info.foreground_processes += [.result.process_info.foreground_processes[1]]'
pi empty "($CL | .argv) = []"
printf '{"result":{"type":"pane_process_info"}}' > "$FX/pi-bad.json"
RA='{"slug":"ra","section":"進行中","dispatch":'"$D"',"agent_status":"idle"}'
ra() { cards "[${RA/\"idle\"/\"$1\"}]"; }   # ra <agent_status>
relaunches() { count '^opsx relaunch'; }
ecount() { grep -cE -- "$1" "$OPSX_FAKE_LOG" || true; }   # count 是 BRE，(a|b) 要用這個
# 用量上限讀畫面的 pane 從 dispatch.json 來，ra 要有條目
printf '{"demo/ra":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null}}' > "$DISP"; rm -f "$MEMO"

# 參數遺失的 idle 卡：讀 process-info，執行 opsx relaunch，log 寫原因
ra idle
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_grep '^pane process-info --pane w1:p1$' "$OPSX_FAKE_LOG"
assert_grep "^opsx relaunch ra --repo $R\$" "$OPSX_FAKE_LOG"
grep 'demo/ra' "$LOG" | grep -q -- "$SET" || fail "log 要寫原因（含 settings 檔）：$(cat "$LOG")"
assert_eq "$(ecount '^opsx (stop|dispatch)')" 0 "relaunch 不是重派"
# blocked 也看（清 memo：上一輪的 relaunch 成功紀錄 10 分鐘內會擋下第二次）
rm -f "$MEMO"; ra blocked
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 1 "blocked 的卡也 relaunch：$(cat "$OPSX_FAKE_LOG")"
# relaunch 成功的 pane 這輪照佔名額：上限 1，q1 不派；relaunch 失敗時 q1 照派
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: fq
    status: active
    depends-on: []
    prs:
      - name: q1
        branch: feat/q1/u
        status: pending
        depends-on: []
        changes:
          - name: q1
            status: pending
EOF
printf '1\n' > "$OPSX_STATE_DIR/max-working"; rm -f "$MEMO"
cards "[$RA,{\"slug\":\"q1\"}]"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 1 "relaunch 一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "relaunch 成功的 pane 佔名額：$(cat "$OPSX_FAKE_LOG")"
grep -qF '同時在跑 1 個 pane，達上限 1' "$LOG" || fail "要記達上限 1：$(cat "$LOG")"
rm -f "$MEMO"
OPSX_TEST_FAIL_relaunch=boom OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "relaunch 失敗不佔名額，q1 照派：$(cat "$OPSX_FAKE_LOG")"
rm -f "$OPSX_STATE_DIR/max-working" "$MEMO"; cp "$WP0" "$R/openspec/workplan.yaml"; printf '{"demo/ra":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null}}' > "$DISP"

# 帶齊參數（caffeinate 排在 claude 前面）：不動、不寫 ??
ra idle
OPSX_TEST_PROCESS_INFO="$FX/pi-full.json" round || fail "rc: $(cat "$FX/out")"
assert_grep '^pane process-info --pane w1:p1$' "$OPSX_FAKE_LOG"
assert_eq "$(relaunches)" 0 "帶齊參數不 relaunch：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep '??' "$LOG"

# working 的卡、互動模式、settings 檔不存在、被 park、用量上限暫停：都不讀 process-info
ra working
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'process-info')" 0 "working 不讀：$(cat "$OPSX_FAKE_LOG")"
cards "[${RA/autopilot/interactive}]"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'process-info')" 0 "互動模式不讀：$(cat "$OPSX_FAKE_LOG")"
ra idle; mv "$SET" "$SET.off"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'process-info')" 0 "settings 檔不存在不讀：$(cat "$OPSX_FAKE_LOG")"
mv "$SET.off" "$SET"
# parked 的卡被 opsx stop 過，collect 給的 dispatch 是 null（還有 dispatch 的會被 settle_parked 清掉 parked）
printf '{"_parked":{"demo/ra":{"at":"%s","gate":"g1","merged":[]}}}' "$(ago 1)" > "$MEMO"
cards '[{"slug":"ra","section":"待處理","dispatch":null,"agent_status":"idle"}]'
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'process-info')" 0 "被 park 不讀：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; printf '  ⎿ Usage limit reached · resets 7pm\n' > "$FX/limit.txt"
ra idle
OPSX_TEST_AGENT_READ="$FX/limit.txt" OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_grep '用量上限' "$LOG"
assert_eq "$(count 'process-info')" 0 "用量上限暫停不讀：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# session 成員用 feature 名找 settings 檔；兩張成員卡共用 pane w1:p9，一輪只 relaunch 一次
mkcard m3 m4
SET="$OPSX_STATE_DIR/settings/demo-g-autopilot.json"; printf '{}' > "$SET"
GRD='{"mode":"autopilot","agent":"claude","pane":"w1:p9","feature":"g","drive_pid":null}'
cards '[{"slug":"m3","section":"進行中","dispatch":'"$GRD"',"agent_status":"idle"},{"slug":"m4","section":"進行中","dispatch":'"$GRD"',"agent_status":"idle"}]'
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 1 "同 pane 一輪只 relaunch 一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count 'process-info')" 1 "同 pane 一輪只讀一次：$(cat "$OPSX_FAKE_LOG")"
pi gfull "($CL | .argv[6]) = \$s"
OPSX_TEST_PROCESS_INFO="$FX/pi-gfull.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 0 "session 的 settings 檔用 feature 名：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; SET="$OPSX_STATE_DIR/settings/demo-ra-autopilot.json"

# 讀不到、形狀不對、前景沒有或不只一個 claude、args_lost raise：?? 加一次通知，不 stop、不 relaunch
ra idle
OPSX_TEST_PROCESS_INFO_ERR=pane_not_found round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep 'demo/ra' | grep -q 'pane_not_found' || fail "?? 要含卡 key 與 herdr 的錯誤：$(cat "$LOG")"
assert_eq "$(notes)" 1 "讀不到通知一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(ecount '^opsx (relaunch|stop|dispatch)')" 0 "讀不到不換路"
OPSX_TEST_PROCESS_INFO_ERR=pane_not_found round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 0 "同一件事不重送通知"
rm -f "$MEMO"
OPSX_TEST_PROCESS_INFO="$PIS/process-info-shell.json" round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep 'demo/ra' | grep -q '前景沒有 claude' || fail "空 shell 要寫前景沒有 claude：$(cat "$LOG")"
assert_eq "$(notes)" 1 "前景沒有 claude 通知一次"
rm -f "$MEMO"
OPSX_TEST_PROCESS_INFO="$FX/pi-two.json" round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep 'demo/ra' | grep -q '2 個 claude' || fail "兩個 claude 要大聲報：$(cat "$LOG")"
assert_eq "$(notes)" 1 "兩個 claude 通知一次"
assert_eq "$(relaunches)" 0 "兩個 claude 不 relaunch"
rm -f "$MEMO"
OPSX_TEST_PROCESS_INFO="$FX/pi-bad.json" round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep 'demo/ra' | grep -q 'foreground_processes' || fail "形狀不對要點名欄位：$(cat "$LOG")"
rm -f "$MEMO"
OPSX_TEST_PROCESS_INFO="$FX/pi-empty.json" round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep 'demo/ra' | grep -q 'argv 是空的' || fail "args_lost 的 ValueError 要大聲報：$(cat "$LOG")"
assert_eq "$(ecount '^opsx (relaunch|stop|dispatch)')" 0 "判不了不換路：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# relaunch 失敗：?? 加一次通知，記進 _relaunched；10 分鐘內不再試，過了才再試
OPSX_TEST_FAIL_relaunch="relaunch: boom" OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep 'demo/ra' | grep -q 'boom' || fail "relaunch 失敗要大聲報：$(cat "$LOG")"
assert_eq "$(notes)" 1 "relaunch 失敗通知一次"
[ -n "$(memo_get _relaunched demo/ra)" ] || fail "_relaunched 要記 demo/ra：$(cat "$MEMO")"
assert_eq "$(ecount '^opsx (stop|dispatch)')" 0 "relaunch 失敗不退回重派"
assert_eq "$(jq -r '._relaunched."demo/ra".ok' "$MEMO")" false "失敗記成 ok:false"
printf '{"_relaunched":{"demo/ra":{"at":"%s","ok":false}}}' "$(ago 5)" > "$MEMO"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 0 "失敗後 10 分鐘內不再 relaunch：$(cat "$OPSX_FAKE_LOG")"
printf '{"_relaunched":{"demo/ra":{"at":"%s","ok":false}}}' "$(ago 11)" > "$MEMO"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 1 "失敗 10 分鐘後再試：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# relaunch 成功也記；之後又判出遺失：不再 relaunch，?? 加一次通知，等參數判讀正常一次才會再試（review R1.2、R2.2）
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 1 "第一次照常 relaunch"
assert_eq "$(jq -r '._relaunched."demo/ra".ok' "$MEMO")" true "成功記成 ok:true：$(cat "$MEMO")"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 0 "relaunch 成功後仍遺失，10 分鐘內不再 relaunch：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep 'demo/ra' | grep -q 'relaunch 後仍沒帶' || fail "要大聲報 relaunch 沒修好：$(cat "$LOG")"
assert_eq "$(notes)" 1 "relaunch 沒修好通知一次"
printf '{"_relaunched":{"demo/ra":{"at":"%s","ok":true}}}' "$(ago 11)" > "$MEMO"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 0 "relaunch 沒修好，過了 10 分鐘也不再自動 relaunch：$(cat "$OPSX_FAKE_LOG")"
# 中間有一輪帶齊：清掉成功紀錄，之後新的遺失照常 relaunch
OPSX_TEST_PROCESS_INFO="$FX/pi-full.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '._relaunched."demo/ra" // "gone"' "$MEMO")" gone "帶齊後清掉成功紀錄：$(cat "$MEMO")"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 1 "判讀正常過之後的新遺失照常 relaunch"
rm -f "$MEMO"
# 判不了與 relaunch 沒修好是兩件事，各通知一次
OPSX_TEST_PROCESS_INFO_ERR=pane_not_found round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1 "判不了通知一次"
python3 -I -c 'import json,sys; m=json.load(open(sys.argv[1])); m["_relaunched"]={"demo/ra":{"at":sys.argv[2],"ok":True}}; json.dump(m,open(sys.argv[1],"w"))' "$MEMO" "$(ago 1)"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1 "relaunch 沒修好是另一件事，要再通知：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# 判不了的通知，等參數判讀正常時清掉；同一個 pane 之後再判不了要再通知（review R1.4）
OPSX_TEST_PROCESS_INFO_ERR=pane_not_found round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1 "判不了通知一次"
OPSX_TEST_PROCESS_INFO="$FX/pi-full.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '[._notified | keys[] | select(startswith("demo/ra/args/"))] | length' "$MEMO")" 0 "帶齊後清掉 args 通知鍵：$(cat "$MEMO")"
OPSX_TEST_PROCESS_INFO_ERR=pane_not_found round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1 "清掉後再判不了要再通知"
rm -f "$MEMO"

rm -f "$SET"

# fan-out 子卡（via 父卡、herdr 名是父卡、沒有 feature）：settings 檔用根條目 par 的名字，兩張子卡共用 pane 一輪只看一次（review R1.1）
FAN='"mode":"autopilot","agent":"claude","pane":"w1:pP","drive_pid":null'
printf '{"demo/par":{%s,"handed_to":["kid","kid2"]},"demo/kid":{%s,"via":"par","herdr_name":"par"},"demo/kid2":{%s,"via":"par","herdr_name":"par"}}' "$FAN" "$FAN" "$FAN" > "$DISP"
cards '[{"slug":"kid","section":"進行中","dispatch":{'"$FAN"',"via":"par","herdr_name":"par"},"agent_status":"idle"},{"slug":"kid2","section":"進行中","dispatch":{'"$FAN"',"via":"par","herdr_name":"par"},"agent_status":"idle"}]'
SET="$OPSX_STATE_DIR/settings/demo-par-autopilot.json"; printf '{}' > "$SET"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'process-info')" 1 "fan-out 共用 pane 一輪只讀一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(relaunches)" 1 "fan-out 共用 pane 一輪只 relaunch 一次：$(cat "$OPSX_FAKE_LOG")"
pi parfull "($CL | .argv[6]) = \$s"
rm -f "$MEMO"
OPSX_TEST_PROCESS_INFO="$FX/pi-parfull.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 0 "pane 帶的是父卡的 settings 就是帶齊：$(cat "$OPSX_FAKE_LOG")"
# 只有子卡自己名字的殘留 settings 檔：不是這個 pane 的，不判定
rm -f "$SET" "$MEMO"; printf '{}' > "$OPSX_STATE_DIR/settings/demo-kid-autopilot.json"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'process-info')" 0 "子卡名的殘留 settings 不算：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO" "$OPSX_STATE_DIR/settings/demo-kid-autopilot.json"

# 根條目 par 是 drive、子卡是 autopilot（fan-out 會轉）：settings 檔名的 mode 取根條目，跟 relaunch.sh 一樣（review R2.3）
printf '{"demo/par":{%s,"handed_to":["kid"]},"demo/kid":{%s,"via":"par","herdr_name":"par"}}' "${FAN/autopilot/drive}" "$FAN" > "$DISP"
cards '[{"slug":"kid","section":"進行中","dispatch":{'"$FAN"',"via":"par","herdr_name":"par"},"agent_status":"idle"}]'
SET="$OPSX_STATE_DIR/settings/demo-par-drive.json"; printf '{}' > "$SET"; pi drivefull "($CL | .argv[6]) = \$s"
OPSX_TEST_PROCESS_INFO="$FX/pi-drivefull.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'process-info')" 1 "根條目是 drive 時找 drive 的 settings 檔：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(relaunches)" 0 "帶的是根條目 drive 的 settings 就是帶齊"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(relaunches)" 1 "遺失時 relaunch 一次"
rm -f "$MEMO" "$SET"

# 收尾 m3 時叫醒 session g 做 m4：同 pane 還在 idle 的成員 m9 這輪也不讀（review R2.1）
SET="$OPSX_STATE_DIR/settings/demo-g-autopilot.json"; printf '{}' > "$SET"; printf '{}' > "$DISP"
mkcard m3 m4 m9; mkdir -p "$R/.claude/worktrees/g"
wake_wp pending; wake_disp autopilot
cards "[$(merged m3 2026-11-07T12:00:00Z "$GM" '"idle"'),{\"slug\":\"m4\"},{\"slug\":\"m9\",\"section\":\"進行中\",\"dispatch\":$GM,\"agent_status\":\"idle\"}]"
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_grep '^agent prompt g \[m4\] ' "$OPSX_FAKE_LOG"
assert_eq "$(count 'process-info')" 0 "剛叫醒的 session pane 這輪不讀：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(relaunches)" 0 "剛叫醒的 session pane 不 relaunch"
rm -f "$MEMO" "$SET"; cp "$WP0" "$R/openspec/workplan.yaml"
SET="$OPSX_STATE_DIR/settings/demo-ra-autopilot.json"; printf '{}' > "$DISP"
# --- 重派略過 relaunch 中的 pane（relaunch-auto）---
# rl_disp <demo/ra 的 relaunching_at 分鐘前，空字串是沒有>：ra 的 dispatch.json 條目
rl_disp() {
  if [ -n "$1" ]; then printf '{"demo/ra":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"relaunching_at":"%s"}}' "$(ago "$1")" > "$DISP"
  else printf '{"demo/ra":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null}}' > "$DISP"; fi
}
rm -f "$MEMO"

# agent 不在 herdr，條目 2 分鐘前開始 relaunch：不 stop、不 dispatch，log 一行 -- 含 relaunching_at，不寫 _redispatched
rl_disp 2; RL_AT="$(jq -r '."demo/ra".relaunching_at' "$DISP")"
ra unknown
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ecount '^opsx (stop|dispatch)')" 0 "relaunch 中不重派：$(cat "$OPSX_FAKE_LOG")"
grep '^.\{19\} -- ' "$LOG" | grep 'demo/ra' | grep -q -- "$RL_AT" || fail "log 要有 -- 行含 relaunching_at：$(cat "$LOG")"
assert_eq "$(memo_get _redispatched demo/ra)" "" "略過不寫進 _redispatched"

# drive 死掉但 1 分鐘前開始 relaunch：不 stop
sleep 0 & dead=$!; wait "$dead"
rl_disp 1
cards '[{"slug":"ra","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$dead"'},"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx stop')" 0 "drive 死掉但在 relaunch 中不重派：$(cat "$OPSX_FAKE_LOG")"

# 標記 11 分鐘前：過期，照常 stop 加 dispatch
rl_disp 11; ra unknown
round || fail "rc: $(cat "$FX/out")"
got="$(grep -E '^opsx (stop|dispatch)' "$OPSX_FAKE_LOG")"
assert_eq "$got" "opsx stop ra --repo $R --by coordinate
opsx dispatch ra --agent claude --mode autopilot --kind dev --repo $R" "relaunch 標記過期照常重派"
rm -f "$MEMO"

# relaunch 中的卡也不讀 process-info（沒過期的 relaunching_at 不判定）
SET="$OPSX_STATE_DIR/settings/demo-ra-autopilot.json"; printf '{}' > "$SET"
rl_disp 1; ra idle
OPSX_TEST_PROCESS_INFO="$FX/pi-lost.json" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count 'process-info')" 0 "relaunch 中不讀 process-info：$(cat "$OPSX_FAKE_LOG")"
rm -f "$SET" "$MEMO"

# 成員卡 m3 自己沒有標記，session 條目 @g 1 分鐘前開始 relaunch：不 stop @g、不 dispatch --feature g
printf '{"demo/@g":{"mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null,"relaunching_at":"%s"},"demo/m3":{"mode":"autopilot","agent":"claude","pane":"w1:p9","herdr_name":"g","via":"@g","feature":"g","drive_pid":null}}' "$(ago 1)" > "$DISP"
cards '[{"slug":"m3","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p9","feature":"g","drive_pid":null},"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
assert_not_grep '^opsx stop @g' "$OPSX_FAKE_LOG"
assert_not_grep '^opsx dispatch --feature g ' "$OPSX_FAKE_LOG"
grep -- ' -- ' "$LOG" | grep -q 'demo/@g' || fail "log 要寫是 session 條目在 relaunch：$(cat "$LOG")"
rm -f "$MEMO"

# dispatch.json 的 via 繞成一圈（ra → rb → ra）：沿 via 往上看要停得下來，照常重派（review R1.5）
printf '{"demo/ra":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"via":"rb"},"demo/rb":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"via":"ra"}}' > "$DISP"
ra unknown
round || fail "via 繞圈也要跑完這一輪：$(cat "$FX/out")"
assert_grep '^opsx stop ra ' "$OPSX_FAKE_LOG"
rm -f "$MEMO"; printf '{}' > "$DISP"

# 等協調者滿時限但在 relaunch 中不重開（反例）：autopilot 單卡、apply、進行中、hold 等協調者、agent idle、沒有 open gate，
# _stuck 15 分鐘前起算。對照：同一份設定沒有標記時 revive 照常重開
RS='{"slug":"ra","stage":"apply","section":"進行中","hold":"等協調者","dispatch":'"$D"',"agent_status":"idle"}'
rl_disp ""; printf '{"_stuck":{"demo/ra":"%s"}}' "$(ago 15)" > "$MEMO"; cards "[$RS]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ecount '^opsx (stop|dispatch) ra ')" 2 "沒有標記時等協調者滿 15 分鐘照常重開：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _revived demo/ra)" ] || fail "照常重開要記 _revived：$(cat "$MEMO")"
rm -f "$MEMO"
# 條目 2 分鐘前開始 relaunch：不 stop、不 dispatch，log 一行 -- 含 relaunching_at，重開次數沒有增加
rl_disp 2; RL_AT="$(jq -r '."demo/ra".relaunching_at' "$DISP")"
printf '{"_stuck":{"demo/ra":"%s"}}' "$(ago 15)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ecount '^opsx (stop|dispatch) ra ')" 0 "等協調者滿時限但在 relaunch 中不重開：$(cat "$OPSX_FAKE_LOG")"
grep -F ' -- ' "$LOG" | grep 'demo/ra' | grep -F '這輪不動 pane' | grep -qF -- "$RL_AT" || fail "log 要有 -- 行含這輪不動 pane 與 relaunching_at：$(cat "$LOG")"
assert_eq "$(memo_get _revived demo/ra)" "" "略過不算重開：$(cat "$MEMO")"
rm -f "$MEMO"; printf '{}' > "$DISP"

# fan-out 父卡在 relaunch 中，子卡不重派（反例）：子卡 c via p、自己沒有標記，父卡 p 的條目 1 分鐘前開始 relaunch，c 的 agent 不在 herdr
printf '{"demo/c":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"via":"p"},"demo/p":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"relaunching_at":"%s"}}' "$(ago 1)" > "$DISP"
P_AT="$(jq -r '."demo/p".relaunching_at' "$DISP")"
cards '[{"slug":"c","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"via":"p"},"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(ecount '^opsx (stop|dispatch) c ')" 0 "父卡在 relaunch 中不重派子卡：$(cat "$OPSX_FAKE_LOG")"
grep -F ' -- ' "$LOG" | grep 'demo/c ' | grep 'demo/p' | grep -qF -- "$P_AT" || fail "log 要有 -- 行含 demo/p 的 relaunching_at：$(cat "$LOG")"
rm -f "$MEMO"; printf '{}' > "$DISP"; ra unknown

# dispatch.json 的條目不是物件（dispatch-entry-shape）：這輪不跑、退出非零，log 點名 key 與型別，不帶 traceback
for pair in '["x"]|list' '"x"|str' '3|int' 'null|NoneType'; do
  v="${pair%|*}"; t="${pair#*|}"
  rm -f "$MEMO"; printf '{"demo/ra":%s}' "$v" > "$DISP"
  round; rc=$?
  [ "$rc" -ne 0 ] || fail "條目是 ${t} 要以非零退出：$(cat "$FX/out")"
  grep -q "demo/ra" "$LOG" && grep -q "$t" "$LOG" || fail "log 要點名 demo/ra 與 ${t}：$(cat "$LOG")"
  if grep -q Traceback "$FX/out" "$LOG"; then fail "不能帶 traceback：$(cat "$FX/out")"; fi
done
rm -f "$MEMO"; printf '{}' > "$DISP"

# --- dispatch.json 的 drive_pid 與 relaunching_at 先驗格式（dispatch-field-validate）---
# 兩張卡：a 帶壞值，b 的 drive_pid 指向已不存在的行程。壞值只停 a，b 照常重派。
sleep 0 & dead=$!; wait "$dead"
rm -f "$MEMO"
# 通知送到協調者（agent prompt）或退回桌面通知（協調者不在時 agent get 就知道，不會先試 prompt）都算一次
bad_prompts() { grep -cE -- "^(agent prompt .*|notification show )\[demo/a\] " "$OPSX_FAKE_LOG" || true; }
two_cards() {   # two_cards <a 的 drive_pid JSON>
  cards '[{"slug":"a","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$1"'},"agent_status":"idle"},{"slug":"b","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":'"$dead"'},"agent_status":"idle"}]'
}
for v in '"x"' '"123"' 'true' '1.5' '[1]' '-1' '0' '1180591620717411303424'; do
  rm -f "$MEMO"; two_cards "$v"
  round || fail "drive_pid=$v 整輪要跑完（rc $?）：$(cat "$FX/out")"
  grep -F '?? demo/a' "$LOG" | grep -F drive_pid | grep -qF -- "$v" || fail "drive_pid=${v}：log 要有 ?? demo/a 含欄位名與原值：$(cat "$LOG")"
  assert_eq "$(count '^opsx dispatch a ')" 0 "drive_pid=$v 的卡不重派：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^opsx dispatch b ')" 1 "drive_pid=$v 不能拖累別張卡：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(bad_prompts)" 1 "drive_pid=$v 通知一次"
done

# 同一個壞值上一輪通知過：再跑一輪 log 仍有 ??，不再通知
two_cards '"x"'; rm -f "$MEMO"
round || fail "rc: $(cat "$FX/out")"
round || fail "rc: $(cat "$FX/out")"
grep -F '?? demo/a' "$LOG" | grep -qF drive_pid || fail "第二輪 log 仍要有 ??：$(cat "$LOG")"
assert_eq "$(bad_prompts)" 0 "同一個壞值不通知第二次"

# agent 不在 herdr 的卡也先驗 drive_pid：壞值不重派、記 ??、通知一次（review R1.1）
rm -f "$MEMO"
cards '[{"slug":"a","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":"x"},"agent_status":"unknown"}]'
round || fail "agent 不在且 drive_pid 壞，整輪要跑完：$(cat "$FX/out")"
grep -F '?? demo/a' "$LOG" | grep -qF drive_pid || fail "agent 不在也要有 ?? 含 drive_pid：$(cat "$LOG")"
assert_eq "$(ecount '^opsx (stop|dispatch)')" 0 "agent 不在但 drive_pid 壞不重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(bad_prompts)" 1 "agent 不在但 drive_pid 壞通知一次"

# 合格的 drive_pid：死掉的 pid 照常重派，null 不動，也沒有 ?? 提到 drive_pid
rm -f "$MEMO"
cards '[{"slug":"a","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":'"$dead"'},"agent_status":"idle"},{"slug":"b","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null},"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch a ')" 1 "合格的死 pid 照常重派"
assert_eq "$(count '^opsx dispatch b ')" 0 "drive_pid null 不重派"
assert_not_grep '?? .*drive_pid' "$LOG"

# relaunching_at：卡 a 的 agent 不在 herdr，走重派判斷
shift_at() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()+datetime.timedelta(seconds=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
a_unknown() { cards '[{"slug":"a","section":"進行中","dispatch":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null},"agent_status":"unknown"}]'; }
a_disp() { printf '{"demo/a":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"relaunching_at":%s}}' "$1" > "$DISP"; }
FUTURE="$(shift_at 120)"
for v in "\"$FUTURE\"" '"not-a-time"' '"2026-11-11T10:00:00"' '1762826400' '""'; do
  rm -f "$MEMO"; a_disp "$v"; a_unknown
  round || fail "relaunching_at=$v 整輪要跑完（rc $?）：$(cat "$FX/out")"
  grep -F '?? demo/a' "$LOG" | grep -F relaunching_at | grep -qF -- "$v" || fail "relaunching_at=${v}：log 要有 ?? demo/a 含欄位名與原值：$(cat "$LOG")"
  assert_eq "$(ecount '^opsx (stop|dispatch)')" 0 "relaunching_at=$v 不當成沒在 relaunch：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(bad_prompts)" 1 "relaunching_at=$v 通知一次"
done

# 稍微超前 30 秒仍算 relaunch 中：沒有 ??，不重派
rm -f "$MEMO"; a_disp "\"$(shift_at 30)\""; a_unknown
round || fail "rc: $(cat "$FX/out")"
assert_not_grep '?? demo/a' "$LOG"
assert_eq "$(ecount '^opsx (stop|dispatch)')" 0 "超前 30 秒仍是 relaunch 中，不重派：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; printf '{}' > "$DISP"

# --- 每個 repo 的決定題由協調者照建議答（gate-rule：協調者照純函式的處置做副作用） ---
OW="$FX/opsx-workflow"; mkdir -p "$OW/openspec/changes/oa" "$OW/openspec/changes/ob" "$OW/openspec/changes/om/subs/os"
OW="$(cd "$OW" && pwd -P)"
AG="$FX/other-repo"; mkdir -p "$AG/openspec/changes/oa" "$AG/openspec/changes/oc" "$AG/openspec/changes/a/subs/s"
AG="$(cd "$AG" && pwd -P)"
PONY='（套用 ponytail 原則：最小改動、不加沒人要的東西）'
BY='協調者代決，照建議：'
OWQ='"type":"等待決定","needs":null,"waits_on":null,"question":"範圍要不要收窄？","recommended":"A。收窄","options":["A。收窄","B"]'
# owcards '<opsx-workflow 的卡 JSON 陣列>' ['<sessions JSON 陣列>']
owcards() {
  python3 -I - "$R" "$OW" "$AG" "$1" "${2:-[]}" > "$OPSX_TEST_COLLECT_JSON" <<'PY'
import json, sys
demo, ow, ag, given, sessions = sys.argv[1], sys.argv[2], sys.argv[3], json.loads(sys.argv[4]), json.loads(sys.argv[5])
base = {"repo": "opsx-workflow", "kind": "dev", "stage": "apply", "section": "待處理", "needs_you": True, "archived": False,
        "waiting": None, "open_gates": [], "dispatch": None, "agent_status": None, "mr": None, "stopped": None, "notes": [], "hold": None,
        "since": None, "dedup_checked": None, "last_moved_at": None}
out = [{**base, **c, "path": "%s/openspec/changes/%s" % ({"opsx-workflow": ow, "demo": demo, "other-repo": ag}[c.get("repo", "opsx-workflow")], c["slug"])} for c in given]
# 跟 collect 一樣，卡與 waiting 都帶卡的派工模式
for c in out:
    # 測試只寫 pane 的派工條目沒有 mode，卡的 mode 給 None
    if "mode" not in c:
        c["mode"] = c["dispatch"].get("mode") if c["dispatch"] else None
    if c["waiting"] is not None and "mode" not in c["waiting"]:
        c["waiting"]["mode"] = c["dispatch"]["mode"] if c["dispatch"] else None
for s in sessions:
    for m in s.get("mains") or []:
        for sub in m.get("subs") or []:
            if sub.get("waiting") and "mode" not in sub["waiting"]:
                sub["waiting"]["mode"] = None
print(json.dumps({"repo_paths": {"demo": demo, "opsx-workflow": ow, "other-repo": ag}, "cards": out, "errors": [], "orphans": [], "sessions": sessions}, ensure_ascii=False))
PY
}
# 交協調者判斷的題 coordinate 不答（Scenario Outline）：opsx-workflow 派出去的卡、沒派出的卡、子 change，other-repo 派出去的卡都只記一行、不通知（交一次性 claude）
owcards '[{"slug":"oa","dispatch":'"$D"',"agent_status":"idle","waiting":{"gate_id":"g1",'"$OWQ"'}},{"slug":"ob","waiting":{"gate_id":"g1",'"$OWQ"'}},{"repo":"other-repo","slug":"oc","dispatch":'"${D/w1:p1/w1:p9}"',"agent_status":"idle","waiting":{"gate_id":"g1",'"$OWQ"'}}]' \
  '[{"repo":"opsx-workflow","feature":"f","mains":[{"slug":"om","subs":[{"slug":"os","waiting":{"gate_id":"g1",'"$OWQ"'}}]}]}]'
round || fail "交判斷 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "coordinate 不答：$(cat "$OPSX_FAKE_LOG")"
for k in opsx-workflow/oa opsx-workflow/ob opsx-workflow/om/os other-repo/oc; do
  grep "$k " "$LOG" | grep 'gate g1 ' | grep -q '交協調者判斷' || fail "$k 要記一行交協調者判斷：$(cat "$LOG")"
  assert_eq "$(count "^notification show \\[$k\\] gate g1 ")" 0 "$k 不通知：$(cat "$OPSX_FAKE_LOG")"
done
grep '??' "$LOG" | grep -q 'gate g1' && fail "交協調者判斷的題不記 ??：$(cat "$LOG")"
# 同一題下一輪不重送（反例）：memo 留著，再跑一輪
: > "$OPSX_FAKE_LOG"
round || fail "第二輪 rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "同一題下一輪不重送：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx answer')" 0 "第二輪也不答：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# 子 change gate 的處置（Scenario Outline）：照 handle_gate 同一套，session pane 不停
# owsub <gate id> <waiting 的其餘欄位 JSON 片段> <log 開頭> <通知次數> <代答次數> [主卡 mode]
owsub() {
  : > "$OPSX_FAKE_LOG"; : > "$LOG"; rm -f "$MEMO"
  owcards '[]' '[{"repo":"opsx-workflow","feature":"f","mains":[{"slug":"om","subs":[{"slug":"os","waiting":{"gate_id":"'"$1"'","mode":'"${6:-null}"','"$2"'}}]}]}]'
  round || fail "子 change $1 rc: $(cat "$FX/out")"
  grep 'opsx-workflow/om/os' "$LOG" | grep "$1" | grep -q "^[0-9-]* [0-9:]* $3" || fail "子 change $1 的 log 要以 $3 開頭：$(cat "$LOG")"
  assert_eq "$(count '^notification show')" "$4" "子 change $1 通知次數：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^opsx answer')" "$5" "子 change $1 代答次數：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^opsx (stop|dispatch)')" 0 "子 change $1 不停 session pane：$(cat "$OPSX_FAKE_LOG")"
}
owsub g1 "$OWQ" '--' 0 0
owsub gw '"type":"等待決定","needs":null,"waits_on":"dep","question":"等 dep 合進 main","recommended":"B","options":["B"]' '⏳' 0 0
grep -q '?? opsx-workflow/om/os gate gw' "$LOG" && fail "等別張卡的子 change 題不記 ??：$(cat "$LOG")"
# 協調者不在：代跑題不各發桌面通知，由斷線通知帶件數（coordinator-reachability）
owsub gr '"type":"等待決定","needs":"run","by":"coordinator","waits_on":null,"question":"要跑嗎","recommended":"跑 opsx check","options":["跑 opsx check"]' '--' 0 0
grep -q '?? opsx-workflow/om/os gate gr' "$LOG" && fail "交協調者代跑的子 change 題不記 ??：$(cat "$LOG")"
# 同一題第二輪不再通知
: > "$OPSX_FAKE_LOG"; round || fail "子 change 第二輪 rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show')" 0 "子 change 同一題第二輪不再通知：$(cat "$OPSX_FAKE_LOG")"
owsub g2 '"type":"等待決定","needs":null,"waits_on":null,"question":"選哪個","recommended":null,"options":["B","C"]' '??' 1 0
grep '??' "$LOG" | grep 'g2' | grep -q '有選項沒有建議' || fail "子 change 交人照 GATE_HUMAN 理由：$(cat "$LOG")"
mkdir -p "$OW/openspec/changes/archive/2026-11-11-dep"
owsub gw '"type":"等待決定","needs":null,"waits_on":"dep","question":"等 dep 合進 main","recommended":"B","options":["B"]' '??' 1 0
rm -rf "$OW/openspec/changes/archive/2026-11-11-dep"
owsub gm '"type":"等待授權","needs":null,"waits_on":null,"action":"merge","question":"要合併","recommended":null,"options":["准"]' '??' 1 0
# 互動主卡的子 change 決定題交人
owsub g6 "$OWQ" '??' 1 0 '"interactive"'
grep '??' "$LOG" | grep 'g6' | grep -q '互動模式' || fail "互動主卡的子 change 題記 ?? 含互動模式：$(cat "$LOG")"
rm -f "$MEMO"

# 留給人的 gate 通知（正例）：other-repo 有選項沒有建議
: > "$OPSX_FAKE_LOG"; : > "$LOG"
owcards '[{"repo":"other-repo","slug":"oa","dispatch":'"$D"',"agent_status":"idle","waiting":{"gate_id":"g5","type":"等待決定","needs":null,"waits_on":null,"question":"選哪個","recommended":null,"options":["B","C"]}}]'
round || fail "other-repo 留給人 rc: $(cat "$FX/out")"
grep '??' "$LOG" | grep -q 'gate g5' || fail "other-repo 留給人的題記 ??：$(cat "$LOG")"
assert_eq "$(count '^notification show')" 1 "other-repo 留給人的題通知一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx answer')" 0 "other-repo 沒有建議不代答：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# 互動模式的 decision 交人（board-column-owners D7）：派出去的 interactive 卡，帶建議的決定題不代答，記 ?? 並通知，標題寫交人理由
: > "$OPSX_FAKE_LOG"; : > "$LOG"
owcards '[{"slug":"oi","dispatch":'"${D/autopilot/interactive}"',"agent_status":"idle","waiting":{"gate_id":"g6",'"$OWQ"'}}]'
round || fail "互動模式 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "互動模式的決定題不代答：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'opsx-workflow/oi gate g6 是互動模式的卡的決定' || fail "互動模式的題記 ??：$(cat "$LOG")"
assert_eq "$(count '^notification show')" 1 "互動模式的題通知一次：$(cat "$OPSX_FAKE_LOG")"
grep -q '互動模式的決定' "$OPSX_FAKE_LOG" || fail "通知寫交人理由：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

rm -f "$MEMO"; printf '{}' > "$DISP"

# 不該代答的 gate 不代答（Scenario Outline，反例）
owsweep() { # <repo> <gate id> <waiting 的其餘欄位 JSON 片段>
  : > "$OPSX_FAKE_LOG"; : > "$LOG"; rm -f "$MEMO"
  owcards '[{"repo":"'"$1"'","slug":"oa","dispatch":'"$D"',"agent_status":"idle","waiting":{"gate_id":"'"$2"'",'"$3"'}}]'
  round || fail "$1 $2 rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx answer')" 0 "$1 $2 不代答：$(cat "$OPSX_FAKE_LOG")"
}
owsweep other-repo ga '"type":"等待授權","needs":null,"waits_on":null,"action":"push","question":"要 push","recommended":"准","options":["這次"]'
grep '??' "$LOG" | grep -q 'gate ga 要授權' || fail "other-repo 的授權題要記 ??：$(cat "$LOG")"
owsweep other-repo g3 '"type":"等待決定","needs":null,"waits_on":null,"question":"下一步？","recommended":"部署到 host-a","options":["部署到 host-a"]'
grep '??' "$LOG" | grep 'gate g3' | grep -q '是部署／CI／secrets、花錢或對外的決定' || fail "other-repo 的部署題要記 ?? 與理由：$(cat "$LOG")"
assert_eq "$(count '^notification show \[other-repo/oa\] gate g3 是部署／CI／secrets、花錢或對外的決定')" 1 "部署題通知一次：$(cat "$OPSX_FAKE_LOG")"
owsweep opsx-workflow ga '"type":"等待授權","needs":null,"waits_on":null,"action":"push","question":"要 push","recommended":null,"options":["這次"]'
owsweep opsx-workflow gr '"type":"等待決定","needs":"run","waits_on":null,"question":"要跑嗎","recommended":"用 A","options":["用 A"]'
owsweep opsx-workflow gh '"type":"等待決定","needs":null,"waits_on":null,"question":"這段怎麼驗","recommended":"你在 sandbox 外跑","options":["你在 sandbox 外跑"]'
owsweep opsx-workflow stale-wait-20261120101500 "$OWQ"
owsweep opsx-workflow g2 '"type":"等待決定","needs":null,"waits_on":null,"question":"選哪個","recommended":null,"options":["B","C"]'
# 留給人的通知寫明缺的是什麼：有選項沒建議（正例）
grep '??' "$LOG" | grep 'gate g2' | grep '有選項沒有建議，要你選' | grep -q 'B、C' || fail "有選項沒建議的 ?? 行要寫有選項並帶出選項：$(cat "$LOG")"
assert_eq "$(count '^notification show \[opsx-workflow/oa\] gate g2 有選項沒有建議，要你選')" 1 "有選項沒建議的通知標題：$(cat "$OPSX_FAKE_LOG")"
grep -q '沒有選項也沒有建議' "$LOG" && fail "有選項的題不能說沒有選項：$(cat "$LOG")"
# 沒選項沒建議（反例）
owsweep opsx-workflow g4 '"type":"等待決定","needs":null,"waits_on":null,"question":"選哪個","recommended":null,"options":[]'
grep '??' "$LOG" | grep 'gate g4' | grep -q '沒有選項也沒有建議' || fail "沒選項沒建議的 ?? 行照舊：$(cat "$LOG")"
grep -q '有選項沒有建議' "$LOG" && fail "沒選項的題不能說有選項：$(cat "$LOG")"
# waits-on 的卡已歸檔：不答、不停 pane、通知一次
mkdir -p "$OW/openspec/changes/archive/2026-11-11-wa"
owsweep opsx-workflow gw '"type":"等待決定","needs":null,"waits_on":"wa","question":"等 wa 合進 main 之後再做","recommended":"B","options":["B"]'
assert_eq "$(count '^opsx stop')" 0 "opsx waits-on 已合不停 pane：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show \[opsx-workflow/oa\] gate gw ')" 1 "opsx waits-on 已合通知一次：$(cat "$OPSX_FAKE_LOG")"
# 沒派出的卡留給人的題照舊不處理
: > "$OPSX_FAKE_LOG"; rm -f "$MEMO"
owcards '[{"slug":"ob","waiting":{"gate_id":"ga","type":"等待授權","needs":null,"waits_on":null,"action":"push","question":"要 push","recommended":null,"options":["這次"]}}]'
round || fail "沒派出的授權題 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx (answer|stop)')" 0 "沒派出的授權題不答不停：$(cat "$OPSX_FAKE_LOG")"
# 其他 repo 沒派出的卡、子 change 的決定題也交協調者判斷
: > "$OPSX_FAKE_LOG"; : > "$LOG"; rm -f "$MEMO"; mkdir -p "$R/openspec/changes/ob" "$R/openspec/changes/om/subs/os"
owcards '[{"repo":"demo","slug":"ob","waiting":{"gate_id":"g1",'"$OWQ"'}}]' \
  '[{"repo":"demo","feature":"f","mains":[{"slug":"om","subs":[{"slug":"os","waiting":{"gate_id":"g1",'"$OWQ"'}}]}]}]'
round || fail "其他 repo 沒派出與子 change rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "其他 repo 也不答：$(cat "$OPSX_FAKE_LOG")"
for k in demo/ob demo/om/os; do
  grep "$k " "$LOG" | grep 'gate g1 ' | grep -q '交協調者判斷' || fail "$k 要記一行交協調者判斷：$(cat "$LOG")"
done
assert_eq "$(count '^notification show \[demo/(ob|om/os)\] gate g1 ')" 0 "其他 repo 的判斷題交一次性，不通知：$(cat "$OPSX_FAKE_LOG")"
# 用量上限暫停中不答（邊界）
# oa 派在 w1:p1、畫面顯示上限訊息：這輪暫停
rm -f "$MEMO"; printf '%s\n' "$LIMIT_MSG" > "$AR"; printf '{"opsx-workflow/oa":%s}' "$D" > "$DISP"
owcards '[{"slug":"oa","dispatch":'"$D"',"agent_status":"idle","waiting":{"gate_id":"g1",'"$OWQ"'}},{"slug":"ob","waiting":{"gate_id":"g1",'"$OWQ"'}},{"repo":"other-repo","slug":"oc","dispatch":'"${D/w1:p1/w1:p9}"',"agent_status":"idle","waiting":{"gate_id":"g1","type":"等待決定","needs":null,"waits_on":null,"question":"選哪個","recommended":"用 A","options":["用 A"]}}]' \
  '[{"repo":"opsx-workflow","feature":"f","mains":[{"slug":"om","subs":[{"slug":"os","waiting":{"gate_id":"g1",'"$OWQ"'}}]}]}]'
OPSX_TEST_AGENT_READ="$AR" round || fail "暫停中 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx answer')" 0 "用量上限暫停中不答：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; printf '{}' > "$DISP"

# --- 可以合併通知帶邏輯表連結與代決清單（opsx-coordinate：可以合併通知帶邏輯表連結與代決清單） ---
AGD="$AG/openspec/changes/a"
AGREADY='{"url":"https://forge.example/mr/1","state":"ready","head_sha":"abc","conditions":{"no_conflicts":true},"merged_at":null}'
# ready_round <代決行>：可以合併通知一次，內文有 MR 網址、邏輯表連結與那行代決
ready_round() {
  : > "$OPSX_FAKE_LOG"; : > "$LOG"; rm -f "$MEMO"
  owcards '[{"repo":"other-repo","slug":"a","stage":"babysit","dispatch":'"$D"',"agent_status":"idle","mr":'"$AGREADY"',"waiting":{"type":"可以合併","gate_id":null,"question":"可以合併","recommended":null,"options":[]}}]'
  round || fail "可以合併 rc（$1）: $(cat "$FX/out")"
  assert_eq "$(count '^notification show \[other-repo/a\] 可以合併')" 1 "可以合併通知一次（$1）：$(cat "$OPSX_FAKE_LOG")"
  grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF 'https://forge.example/mr/1' || fail "內文要有 MR 網址：$(cat "$OPSX_FAKE_LOG")"
  grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF "邏輯表：[logic-map.md](file://$AGD/logic-map.md)" || fail "內文要有邏輯表連結：$(cat "$OPSX_FAKE_LOG")"
  grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF "$1" || fail "內文要有「$1」：$(cat "$OPSX_FAKE_LOG")"
}
TS=2026-11-23T10:00:00+08:00
# proxy_answer <gate 所在目錄> <gate id> <題目> <建議> [--sub <子>]：寫一題 open gate，再用真的 opsx answer --by coordinator 照建議答掉，
# decisions.tsv 的列由 log.sh 的 log_row 寫，跟協調者實際寫出來的一樣
proxy_answer() {
  printf '## %s\ntype: decision\nstatus: open\n問題: %s\n建議: %s\n' "$2" "$3" "$4" >> "$1/gates.md"
  bash "$OPSX_ROOT/bin/opsx" answer a "${@:5}" --gate "$2" --by coordinator --repo "$AG" -- "$BY$4$PONY" > "$FX/answer-out" 2>&1 \
    || fail "opsx answer $2 rc: $(cat "$FX/answer-out")"
}
# 一般場景：主殼一列代決，清單寫 gate id、題目與建議，不帶代答文字的開頭與 ponytail 結尾
proxy_answer "$AGD" g1 '範圍要不要收窄？' 'A'
ready_round '代決：g1 範圍要不要收窄？ → A'
grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF "$PONY" && fail "代決清單不帶 ponytail 結尾：$(cat "$OPSX_FAKE_LOG")"
grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF "$BY" && fail "代決清單不帶「協調者代決，照建議：」開頭：$(cat "$OPSX_FAKE_LOG")"
rm -f "$AGD/decisions.tsv" "$AGD/gates.md"
# 一般場景：主殼一列加子 change 一列，子 change 的列標 <子>/<gate id>、題目取子 change 的 gates.md；題目只取前 60 字
Q60='這一題的題目很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長很長'   # 剛好 60 字
proxy_answer "$AGD" g2 "${Q60}，後面這段不會出現" '用 B'
proxy_answer "$AGD/subs/s" g3 '子 change 的題？' '用 C' --sub s
ready_round "代決：g2 $Q60 → 用 B；s/g3 子 change 的題？ → 用 C"
grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF '後面這段不會出現' && fail "題目只取前 60 字：$(cat "$OPSX_FAKE_LOG")"
rm -f "$AGD/subs/s/decisions.tsv" "$AGD/subs/s/gates.md" "$AGD/gates.md"
# 邊界場景：改版前代答的列開頭是「照建議：」，清單一樣只留建議本身
rm -f "$AGD/decisions.tsv"
printf '## g4\ntype: decision\nstatus: open\n問題: 要等嗎？\n建議: 繼續等\n' >> "$AGD/gates.md"
bash "$OPSX_ROOT/bin/opsx" answer a --gate g4 --by coordinator --repo "$AG" -- "照建議：繼續等$PONY" > "$FX/answer-out" 2>&1 \
  || fail "opsx answer g4 rc: $(cat "$FX/answer-out")"
ready_round '代決：g4 要等嗎？ → 繼續等'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md"
# 協調者 session 判斷後答的列（coordinator-gate-judgment「新列照原樣列」）：開頭與依據整段保留
printf '## g6\ntype: decision\nstatus: open\n問題: 身分用哪個欄位判斷？\n建議: A\n' >> "$AGD/gates.md"
bash "$OPSX_ROOT/bin/opsx" answer a --gate g6 --by coordinator --repo "$AG" -- "協調者判斷：B。依據：model-the-domain——A 拿文字欄當身分" > "$FX/answer-out" 2>&1 \
  || fail "opsx answer g6 rc: $(cat "$FX/answer-out")"
ready_round '代決：g6 身分用哪個欄位判斷？ → 協調者判斷：B。依據：model-the-domain——A 拿文字欄當身分'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md"
# lead 依 rules.md 用真的 opsx answer 答掉的題也列，答案保留「依使用者既定規則：」讓人分得出來（D21）
printf '## g5\ntype: decision\nstatus: open\n問題: 衝突先修還是先等？\n建議: 先修\n' >> "$AGD/gates.md"
bash "$OPSX_ROOT/bin/opsx" answer a --gate g5 --repo "$AG" -- "依使用者既定規則：衝突先修" > "$FX/answer-out" 2>&1 \
  || fail "opsx answer g5 rc: $(cat "$FX/answer-out")"
ready_round '代決：g5 衝突先修還是先等？ → 依使用者既定規則：衝突先修'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md"
# grill 或 agent 用 opsx log 記的「依使用者既定規則：」列不是 gate，證據欄不是 gate id，不收（D25）
bash "$OPSX_ROOT/bin/opsx" log a a 已決定 "依使用者既定規則：衝突先修" "grill.md D3" --repo "$AG" > "$FX/log-out" 2>&1 \
  || fail "opsx log rc: $(cat "$FX/log-out")"
ready_round '代決：無'
rm -f "$AGD/decisions.tsv"
# 代決清單列出照裁示答的題（正例）：協調者照使用者先前的裁示用 opsx answer 答，答案保留「依使用者裁示：」與引的時間（gate-attach-user-rulings D10）
printf '## g7\ntype: decision\nstatus: open\n問題: 館員管理者算不算 site_admin？\n建議: 不算\n' >> "$AGD/gates.md"
bash "$OPSX_ROOT/bin/opsx" answer a --gate g7 --repo "$AG" -- "依使用者裁示：館員管理者只認 library_admin（decisions.tsv 2026-12-10T10:51:25+08:00）" > "$FX/answer-out" 2>&1 \
  || fail "opsx answer g7 rc: $(cat "$FX/answer-out")"
ready_round '代決：g7 館員管理者算不算 site_admin？ → 依使用者裁示：館員管理者只認 library_admin（decisions.tsv 2026-12-10T10:51:25+08:00）'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md"
# 多列 gate 照裁示答時標記不在開頭也列（gate-attach-user-rulings D14）
printf '## g8\ntype: decision\nstatus: open\n問題: 邏輯表兩列待決定\n建議: 1A 2A\n' >> "$AGD/gates.md"
bash "$OPSX_ROOT/bin/opsx" answer a --gate g8 --repo "$AG" -- "1C（依使用者裁示：館員管理者只認 library_admin（decisions.tsv 2026-12-10T10:51:25+08:00））" > "$FX/answer-out" 2>&1 \
  || fail "opsx answer g8 rc: $(cat "$FX/answer-out")"
ready_round '代決：g8 邏輯表兩列待決定 → 1C（依使用者裁示：館員管理者只認 library_admin（decisions.tsv 2026-12-10T10:51:25+08:00））'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md"
# 不是 gate 答案的同開頭列不列（反例）：opsx log 記的「依使用者裁示：」證據欄不是 gate id
bash "$OPSX_ROOT/bin/opsx" log a a 已決定 "依使用者裁示：館員管理者只認 library_admin" "grill.md D3" --repo "$AG" > "$FX/log-out" 2>&1 \
  || fail "opsx log rc: $(cat "$FX/log-out")"
ready_round '代決：無'
rm -f "$AGD/decisions.tsv"
# worker 引用 gate 答案的列不列（反例）：證據欄是真的 gate id，但誰欄不是「你」（gate-attach-user-rulings D14）
printf '## g9\ntype: decision\nstatus: answered\n問題: 衝突先修還是先等？\n' > "$AGD/gates.md"
bash "$OPSX_ROOT/bin/opsx" log a claude 已決定 "照 g9 的答案做：依使用者既定規則：衝突先修" "g9" --repo "$AG" > "$FX/log-out" 2>&1 \
  || fail "opsx log rc: $(cat "$FX/log-out")"
ready_round '代決：無'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md"
# 協調者在 pane 回 AskUserQuestion（沒有 gate）後用 opsx log 記的列也收，標 pane（design D12）；同殼的 gate 代決照列
printf '## g1\ntype: decision\nstatus: answered\n問題: 範圍要不要收窄？\n' > "$AGD/gates.md"
bash "$OPSX_ROOT/bin/opsx" log a coordinator 已決定 "要改哪個檔？ → 協調者判斷：A。依據：ponytail——只動一處" --repo "$AG" > "$FX/log-out" 2>&1 \
  || fail "opsx log rc: $(cat "$FX/log-out")"
printf '%s\t協調者\t已決定\t自動採用：B\tg1\n' "$TS" >> "$AGD/decisions.tsv"
ready_round '代決：pane 要改哪個檔？ → 協調者判斷：A。依據：ponytail——只動一處；g1 範圍要不要收窄？ → B'
# pane 回答的題目碰巧以 gate id 開頭、沒有「補依據」標記：照原樣列成 pane，不蓋掉 g1 的答案（design D34）
bash "$OPSX_ROOT/bin/opsx" log a coordinator 已決定 "g1 之後先做哪張？ → 協調者判斷：甲。依據：ponytail——先小的" --repo "$AG" > "$FX/log-out" 2>&1 \
  || fail "opsx log rc: $(cat "$FX/log-out")"
ready_round '代決：pane 要改哪個檔？ → 協調者判斷：A。依據：ponytail——只動一處；g1 範圍要不要收窄？ → B；pane g1 之後先做哪張？ → 協調者判斷：甲。依據：ponytail——先小的'
# 協調者補依據後記的列以「補依據 <gate id> 」開頭：取代同一題原本的答案，不另列一筆 pane（design D29、D34）
bash "$OPSX_ROOT/bin/opsx" log a coordinator 已決定 "補依據 g1 範圍要不要收窄？ → 協調者判斷：B。依據：ponytail——只收一處" --repo "$AG" > "$FX/log-out" 2>&1 \
  || fail "opsx log rc: $(cat "$FX/log-out")"
ready_round '代決：pane 要改哪個檔？ → 協調者判斷：A。依據：ponytail——只動一處；g1 範圍要不要收窄？ → 協調者判斷：B。依據：ponytail——只收一處；pane g1 之後先做哪張？ → 協調者判斷：甲。依據：ponytail——先小的'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md"
# 誰欄 coordinator 但不是回答的紀錄、誰欄是別人寫的同樣文字都不收
bash "$OPSX_ROOT/bin/opsx" log a coordinator 已決定 "併入 card-x" --repo "$AG" > "$FX/log-out" 2>&1 || fail "opsx log rc: $(cat "$FX/log-out")"
bash "$OPSX_ROOT/bin/opsx" log a a 已決定 "要改哪個檔？ → 協調者判斷：A。依據：ponytail——x" --repo "$AG" > "$FX/log-out" 2>&1 || fail "opsx log rc: $(cat "$FX/log-out")"
ready_round '代決：無'
rm -f "$AGD/decisions.tsv"
# 同一個殼同一個 gate id 只列一筆，答案取最後一列、位置照第一次出現；對不到題目的列不列；去重以殼為單位
# proxy_row <殼目錄> <gate id> <建議>：照 answer.sh 的格式補一列協調者代答
proxy_row() {
  printf '%s\t協調者\t已決定\t自動採用：%s%s%s\t%s\n' "$TS" "$BY" "$3" "$PONY" "$2" >> "$1/decisions.tsv"
}
G1='## g1\ntype: decision\nstatus: answered\n問題: 範圍要不要收窄？\n'
printf "$G1" > "$AGD/gates.md"
proxy_row "$AGD" g1 A; proxy_row "$AGD" g1 A
ready_round '代決：g1 範圍要不要收窄？ → A'
grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF '→ A；g1' && fail "同一題只列一筆：$(cat "$OPSX_FAKE_LOG")"
rm -f "$AGD/decisions.tsv"
printf "$G1"'\n## g2\ntype: decision\nstatus: answered\n問題: 另一題？\n' > "$AGD/gates.md"
proxy_row "$AGD" g1 A; proxy_row "$AGD" g2 C; proxy_row "$AGD" g1 B
ready_round '代決：g1 範圍要不要收窄？ → B；g2 另一題？ → C'
rm -f "$AGD/decisions.tsv"
printf "$G1" > "$AGD/gates.md"
proxy_row "$AGD" g9 X; proxy_row "$AGD" g1 A
ready_round '代決：g1 範圍要不要收窄？ → A'
grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF 'g9' && fail "對不到題目的不列：$(cat "$OPSX_FAKE_LOG")"
rm -f "$AGD/decisions.tsv"
proxy_row "$AGD" g9 X
ready_round '代決：無'
printf '## g8\ntype: decision\nstatus: answered\n建議: 沒有題目行\n' >> "$AGD/gates.md"
rm -f "$AGD/decisions.tsv"
proxy_row "$AGD" g8 X
ready_round '代決：無'
rm -f "$AGD/decisions.tsv"
printf "$G1" > "$AGD/gates.md"
printf '## g1\ntype: decision\nstatus: answered\n問題: 子 change 的題？\n' > "$AGD/subs/s/gates.md"
proxy_row "$AGD" g1 A; proxy_row "$AGD/subs/s" g1 B
ready_round '代決：g1 範圍要不要收窄？ → A；s/g1 子 change 的題？ → B'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md" "$AGD/subs/s/decisions.tsv" "$AGD/subs/s/gates.md"
# 邊界場景：使用者自己答的、協調者的其他紀錄、沒有 decisions.tsv 都是無
printf '%s\t你\t已決定\t用 A\tg1\n' "$TS" > "$AGD/decisions.tsv"
ready_round '代決：無'
printf '%s\t協調者\t已決定\t併入 card-x\t\n' "$TS" > "$AGD/decisions.tsv"
ready_round '代決：無'
rm -f "$AGD/decisions.tsv"
ready_round '代決：無'
# 代決清單讀不了仍送可以合併（反例）：decisions.tsv 是目錄（OSError）、不是 UTF-8（UnicodeDecodeError）
mkdir "$AGD/decisions.tsv"
ready_round '代決：讀不到（'
grep -q '?? other-repo/a 代決清單讀不到' "$LOG" || fail "代決清單讀不到要記 ??：$(cat "$LOG")"
rmdir "$AGD/decisions.tsv"
printf '\xff\xfe\tbad\n' > "$AGD/decisions.tsv"
ready_round '代決：讀不到（'
grep -q '?? other-repo/a 代決清單讀不到' "$LOG" || fail "不是 UTF-8 也記 ??：$(cat "$LOG")"
# 讀不到的錯誤訊息換了（這次是目錄）：同一個 head 不重送可以合併
rm -f "$AGD/decisions.tsv"; mkdir "$AGD/decisions.tsv"
: > "$OPSX_FAKE_LOG"; round || fail "讀不到換錯誤 rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show \[other-repo/a\] 可以合併')" 0 "讀不到的錯誤換了不重送：$(cat "$OPSX_FAKE_LOG")"
rmdir "$AGD/decisions.tsv"
rm -f "$AGD/decisions.tsv"
ready_round '代決：無'
grep -q '代決清單讀不到' "$LOG" && fail "讀得到時不記 ??：$(cat "$LOG")"
# 代決清單變了重送可以合併；同一個 head、清單沒變不重送
printf "$G1" > "$AGD/gates.md"; proxy_row "$AGD" g1 A
: > "$OPSX_FAKE_LOG"; round || fail "清單變了 rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show \[other-repo/a\] 可以合併')" 1 "代決清單變了重送：$(cat "$OPSX_FAKE_LOG")"
grep '\[other-repo/a\] 可以合併' "$OPSX_FAKE_LOG" | grep -qF 'g1 範圍要不要收窄？ → A' || fail "重送的內文含 g1：$(cat "$OPSX_FAKE_LOG")"
: > "$OPSX_FAKE_LOG"; round || fail "清單沒變 rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show \[other-repo/a\] 可以合併')" 0 "同一個 head、清單沒變不重送：$(cat "$OPSX_FAKE_LOG")"
rm -f "$AGD/decisions.tsv"
# 代決清單的題目（Scenario Outline）：問題: 加接續行，兩行以一個空白接起來；沒有題目的 gate 不列
printf '## g1\ntype: decision\nstatus: answered\n問題:\n  範圍要不要收窄？\n選項: A | B\n' > "$AGD/gates.md"; proxy_row "$AGD" g1 A
ready_round '代決：g1 範圍要不要收窄？ → A'
rm -f "$AGD/decisions.tsv"
printf '## g1\ntype: decision\nstatus: answered\n問題: 範圍\n  要不要收窄？\n選項: A | B\n' > "$AGD/gates.md"; proxy_row "$AGD" g1 A
ready_round '代決：g1 範圍 要不要收窄？ → A'
rm -f "$AGD/decisions.tsv"
printf '## g1\ntype: decision\nstatus: answered\n問題:\n選項: A | B\n' > "$AGD/gates.md"; proxy_row "$AGD" g1 A
ready_round '代決：無'
rm -f "$AGD/decisions.tsv" "$AGD/gates.md" "$MEMO"; printf '{}' > "$DISP"

# --- pane 監看：每輪不在就背景補起，在就不起，--dry 只印（opsx-pane-watch「opsx lead 起 watcher，coordinate 補起」） ---
# 測試的 watcher 連不上 herdr（lib.sh 的 HERDR_SOCKET_PATH），一起來就記斷線行結束：看到那行就是背景真的起了一個
watcher_ran() { # <情境>
  local n=0; until grep -qF 'pane-watch：herdr 連線斷了' "$LOG" || [ "$n" -ge 200 ]; do sleep 0.05; n=$((n + 1)); done
  grep -qF 'pane-watch：herdr 連線斷了' "$LOG" || fail "$1：背景沒起 watcher：$(cat "$LOG")"
}
cards '[]'
# 一個 watcher 在跑（lib.sh 的持鎖程序）：不起新的
round || fail "watcher 在跑 rc: $(cat "$FX/out")"
assert_not_grep 'pane-watch 補起' "$LOG"
release_pane_watch
round || fail "沒有 watcher rc: $(cat "$FX/out")"
assert_grep 'ok pane-watch 補起' "$LOG"
watcher_ran "沒有 watcher"
# 上一個 watcher 已結束、鎖檔還在：檔案在不代表有人在跑
assert_file "$OPSX_STATE_DIR/pane-watch.lock"
round || fail "留下鎖檔 rc: $(cat "$FX/out")"
assert_grep 'ok pane-watch 補起' "$LOG"
watcher_ran "留下鎖檔"
round --dry || fail "dry rc: $(cat "$FX/out")"
assert_grep 'DRY pane-watch 補起' "$FX/out"
sleep 0.5
assert_not_grep 'pane-watch：herdr 連線斷了' "$LOG"
echo "coordinate: ok"
