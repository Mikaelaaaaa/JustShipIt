#!/usr/bin/env bash
# coordinate 補收件匣卡：可派存量低於下限、還有名額時，照（等級、since、slug）派沒派過的收件匣卡去做到 propose，P2 排最後。
# 驗收：openspec/changes/inbox-autofill/subs/autofill-coordinate/specs/coordinate-inbox-autofill/spec.md、
#       openspec/changes/board-driven-automation/subs/inbox-owner/specs/coordinate-inbox-autofill/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"
CH="$R/openspec/changes"
FLOOR="$OPSX_STATE_DIR/inbox-floor"
STAMP='"2026-11-22T10:00:00+08:00"'

# 每個情境從乾淨的狀態開始：沒有卡、沒有條目、沒有工作中的 pane、沒有下限檔
reset() {
  rm -rf "$CH"; mkdir -p "$CH"
  rm -f "$MEMO" "$FLOOR"; printf '{}' > "$DISP"
  printf '{"id":"cli:agent:list","result":{"agents":[],"type":"agent_list"}}' > "$FX/agents.json"
  export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
}
# pdir <slug> <P0|P1|P2> [tasks]：卡目錄，inbox.md 用 frontmatter 覆寫等級；第三個參數有值就寫 tasks.md
pdir() {
  mkdir -p "$CH/$1"
  printf -- '---\npriority: %s\npriority_reason: 測試\n---\n' "$2" > "$CH/$1/inbox.md"
  [ -z "${3:-}" ] || printf -- '- [ ] 1.1 x\n' > "$CH/$1/tasks.md"
}
# busy <n>：n 個工作中的 pane（dispatch.json 條目加 herdr agent，cwd 在條目的 worktree 裡）
busy() {
  python3 -I - "$FX" "$1" "$DISP" "$FX/agents.json" <<'PY'
import json, os, sys
fx, n, disp, agents = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
d, a = {}, []
for i in range(n):
    wt = os.path.join(fx, "wt", "busy%d" % i)
    os.makedirs(wt, exist_ok=True)
    d["demo/busy%d" % i] = {"mode": "autopilot", "agent": "claude", "pane": "w1:b%d" % i, "drive_pid": None, "worktree": wt}
    a.append({"pane_id": "w1:b%d" % i, "agent_status": "working", "cwd": wt})
with open(disp, "w") as f:
    json.dump(d, f)
with open(agents, "w") as f:
    json.dump({"id": "cli:agent:list", "result": {"agents": a, "type": "agent_list"}}, f)
PY
}
# ready <slug>…：可派的 P1 待指派卡（有 tasks.md），印 JSON 物件以逗號接起來
ready() { local s out=""; for s in "$@"; do pdir "$s" P1 t; out="$out${out:+,}{\"slug\":\"$s\"}"; done; printf '%s' "$out"; }
# stock <slug>…：這些待指派卡這輪 opsx dispatch 會失敗，派完還留在可派存量裡。卡本身照樣用 ready 寫；要在主 shell 呼叫，export 才留得住
stock() { local s; for s in "$@"; do export "OPSX_TEST_FAIL_dispatch_$s=fake fail"; done; }
unstock() { local v; for v in $(compgen -v OPSX_TEST_FAIL_dispatch_); do unset "$v"; done; }
# inbox <slug> <P0|P1|P2> [since] [dedup_checked JSON]：收件匣卡；預設沒蓋章、since 2026-11-20
inbox() {
  pdir "$1" "$2"
  printf '{"slug":"%s","section":"收件匣","stage":"explore","since":"%s","dedup_checked":%s}' "$1" "${3:-2026-11-20}" "${4:-null}"
}
inboxes() { local s out=""; for s in "$@"; do out="$out${out:+,}$(inbox "$s" P1)"; done; printf '%s' "$out"; }
filled() { count '^opsx dispatch i[a-z0-9]* .*協調者補卡'; }

# ========== 依存量與名額決定補幾張（Scenario Outline）==========
for row in "0 0 2" "1 3 1" "2 0 0" "0 7 1" "0 8 0" "3 0 0"; do
  set -- $row
  reset; unstock; busy "$2"
  S=""; [ "$1" -eq 0 ] || { stock $(seq -f 'r%g' 1 "$1"); S="$(ready $(seq -f 'r%g' 1 "$1")),"; }
  cards "[$S$(inboxes ia ib ic)]"
  round || fail "存量 $1 工作中 $2 rc: $(cat "$FX/out")"
  assert_eq "$(filled)" "$3" "存量 $1 工作中 $2 要補 $3 張：$(cat "$OPSX_FAKE_LOG")"
done
unstock

# ========== 這輪派出的待指派卡從存量扣掉 ==========
reset
cards "[$(ready ra rb),$(inboxes ia ib ic)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch r[ab] ')" 2 "待指派兩張派出：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 2 "派出的待指派不算存量，補 2 張：$(cat "$OPSX_FAKE_LOG")"

# ========== P2 待指派卡照派、派出的不算存量；依賴沒合的不派也不算存量 ==========
reset
pdir dep P1
printf 'created: 2026-11-07\n\nfeatures:\n  - name: fa\n    prs:\n      - name: dep\n        status: pending\n        depends-on: []\n        changes:\n          - name: dep\n            status: pending\n  - name: fb\n    prs:\n      - name: rblk\n        status: pending\n        depends-on: [dep]\n        changes:\n          - name: rblk\n            status: pending\n' > "$R/openspec/workplan.yaml"
pdir rp2a P2 t; pdir rp2b P2 t
cards "[{\"slug\":\"rp2a\"},{\"slug\":\"rp2b\"},$(ready rblk),$(inboxes ia ib ic)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch rp2[ab] ')" 2 "P2 待指派照派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch rblk ')" 0 "依賴沒合的待指派不派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 2 "它們不算存量，補 2 張：$(cat "$OPSX_FAKE_LOG")"
rm -f "$R/openspec/workplan.yaml"

# ========== dispatch_new 不會派的待指派卡不算存量：活 session 的 feature 卡、放掉但 pane 還沒收的卡 ==========
reset
printf 'created: 2026-11-07\n\nfeatures:\n  - name: fx\n    prs:\n      - name: sa\n        branch: feat/sa/u\n        status: pending\n        depends-on: []\n        changes:\n          - name: sa\n            status: pending\n      - name: sb\n        branch: feat/sb/u\n        status: pending\n        depends-on: []\n        changes:\n          - name: sb\n            status: pending\n' > "$R/openspec/workplan.yaml"
printf '{"demo/@fx":{"mode":"autopilot","agent":"claude","pane":"w1:s1","drive_pid":null},"demo/rr":{"mode":"autopilot","agent":"claude","pane":"w1:r1","drive_pid":null,"worktree":"%s","released_at":"2026-11-22T10:00:00+08:00"}}' "$FX" > "$DISP"
printf '{"id":"cli:agent:list","result":{"agents":[{"pane_id":"w1:s1","agent_status":"working","cwd":"%s"},{"pane_id":"w1:r1","agent_status":"idle","cwd":"%s"}],"type":"agent_list"}}' "$FX" "$FX" > "$FX/agents.json"
cards "[$(ready sa sb rr),$(inboxes ia ib)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch (sa|sb|rr) ')" 0 "session 的卡與還沒收 pane 的卡不單獨派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 2 "它們不算存量，補 2 張：$(cat "$OPSX_FAKE_LOG")"
rm -f "$R/openspec/workplan.yaml"

# ========== session 不接的 feature 卡算進可派存量（正例），session 會接的不算（反例） ==========
# 驗收：openspec/changes/session-takes-ring3-sql-tests/subs/session-takes-ready-test/specs/coordinate-inbox-autofill/spec.md
# session 活著時，change 都做完的 m4 session 不接，只是這輪被派滿擋下；它算存量，收件匣就不補，也不記「下輪補」。
# 六張 pr 站的卡排在 review 站的 m4 前面，用掉每輪上限
sess_wp() { # <t4 的 status>
  printf 'features:\n  - name: f\n    depends-on: []\n    prs:\n      - name: m1\n        branch: feat/m1/u\n        status: merged\n        depends-on: []\n        changes:\n          - name: s1\n            status: done\n  - name: g\n    depends-on: [m1]\n    prs:\n      - name: m4\n        branch: feat/m4/u\n        status: pending\n        depends-on: []\n        changes:\n          - name: t4\n            status: %s\n' "$1" > "$R/openspec/workplan.yaml"
}
SIX_PR='{"slug":"q1","stage":"pr"},{"slug":"q2","stage":"pr"},{"slug":"q3","stage":"pr"},{"slug":"q4","stage":"pr"},{"slug":"q5","stage":"pr"},{"slug":"q6","stage":"pr"}'
# 第二欄同時是 m4 記「由 session 做」的次數：反例的 m4 是因 session 會接才不算存量，不是別的原因
for row in "done 0 正例" "pending 1 反例"; do
  set -- $row
  reset; printf '1' > "$FLOOR"
  sess_wp "$1"
  printf '{"demo/@g":{"mode":"autopilot","agent":"claude","pane":"w1:g1","drive_pid":null,"worktree":"%s"}}' "$FX" > "$DISP"
  printf '{"id":"cli:agent:list","result":{"agents":[{"pane_id":"w1:g1","agent_status":"working","cwd":"%s"}],"type":"agent_list"}}' "$FX" > "$FX/agents.json"
  ready q1 q2 q3 q4 q5 q6 m4 > /dev/null
  cards "[$SIX_PR,{\"slug\":\"m4\",\"stage\":\"review\"},$(inbox n1 P1)]"
  round || fail "t4 $1 rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch q[1-6] ')" 6 "$3：六張單卡用掉每輪上限：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count '^opsx dispatch (m4|n1|--feature) ')" 0 "$3：m4、n1 這輪都沒派出：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(grep -c '收件匣 demo/n1 下輪補' "$LOG")" "$2" "$3：t4 $1 時 n1 記「下輪補」$2 次：$(cat "$LOG")"
  assert_eq "$(grep -c 'demo/m4 屬於 feature g，由那個 session 做' "$LOG")" "$2" "$3：t4 $1 時 m4 記由 session 做 $2 次：$(cat "$LOG")"
done
rm -f "$R/openspec/workplan.yaml"

# ========== dispatch_new 不會派的待指派卡不算存量：分支被別的 worktree 佔著的卡 ==========
reset
printf 'created: 2026-11-07\n\nfeatures:\n  - name: fh\n    prs:\n      - name: rh\n        branch: feat/rh/u\n        status: pending\n        depends-on: []\n        changes:\n          - name: rh\n            status: pending\n' > "$R/openspec/workplan.yaml"
# git worktree list 回 feat/rh/u checkout 在別的 worktree
cat > "$FX/worktree-list" <<EOF
#!/usr/bin/env bash
printf 'worktree %s\nHEAD 0000000000000000000000000000000000000000\nbranch refs/heads/feat/rh/u\n\n' "$FX/other-wt"
EOF
chmod +x "$FX/worktree-list"; export OPSX_TEST_REAL_GIT="$FX/worktree-list"
cards "[$(ready rh),$(inboxes ia ib ic)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch rh ')" 0 "分支被佔著的卡不派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 2 "分支被佔著的卡不算存量，補 2 張：$(cat "$OPSX_FAKE_LOG")"
unset OPSX_TEST_REAL_GIT; rm -f "$R/openspec/workplan.yaml"

# ========== dispatch_new 不會派的待指派卡不算存量：slug 不合 agent 名的卡 ==========
reset
cards "[$(ready Rbad),$(inboxes ia ib ic)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch Rbad ')" 0 "slug 不合 agent 名的卡不派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 2 "slug 不合 agent 名的卡不算存量，補 2 張：$(cat "$OPSX_FAKE_LOG")"

# ========== 協調者停、等重派的待指派卡照 dispatch_new 的規則算存量；人停的不算（D26） ==========
CS='{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:c1","drive_pid":null}'
reset; stock rc1 rc2
printf '{"demo/rc1":%s,"demo/rc2":%s}' "$CS" "$CS" > "$DISP"
cards "[$(ready rc1 rc2),$(inboxes ia ib ic)]"
round || fail "協調者停 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch rc[12] ')" 2 "協調者停的卡 dispatch_new 會派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 0 "派不出去的協調者停的卡留在存量，不補：$(cat "$OPSX_FAKE_LOG")"
unstock
reset; stock rc1 rc2
printf '{"demo/rc1":%s,"demo/rc2":%s}' "${CS/coordinate/human}" "${CS/coordinate/human}" > "$DISP"
cards "[$(ready rc1 rc2),$(inboxes ia ib ic)]"
round || fail "人停 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch rc[12] ')" 0 "人停的卡不派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 2 "人停的卡不算存量，補 2 張：$(cat "$OPSX_FAKE_LOG")"
unstock

# ========== 補了還在 explore 的卡算存量 ==========
reset
cards "[$(inboxes ia ib ic id ie if ig ih ii ij)]"
round || fail "第一輪 rc: $(cat "$FX/out")"
assert_eq "$(filled)" 2 "第一輪補到下限 2：$(cat "$OPSX_FAKE_LOG")"
# 第二輪：ia、ib 還在 explore（條目活著、派工指示有補卡記號、沒有 tasks.md）
printf '{"demo/ia":{"mode":"autopilot","agent":"claude","pane":"w1:a1","drive_pid":null},"demo/ib":{"mode":"autopilot","agent":"claude","pane":"w1:a2","drive_pid":null}}' > "$DISP"
printf '{"id":"cli:agent:list","result":{"agents":[{"pane_id":"w1:a1","agent_status":"working","cwd":"%s"},{"pane_id":"w1:a2","agent_status":"working","cwd":"%s"}],"type":"agent_list"}}' "$FX" "$FX" > "$FX/agents.json"
AF='"section":"進行中","stage":"explore","agent_status":"working","dedup_checked":'"$STAMP"',"notes":[{"at":"2026-11-22T10:00","text":"做到 propose 完成就停（協調者補卡）"}]'
cards "[{\"slug\":\"ia\",\"dispatch\":{\"pane\":\"w1:a1\"},$AF},{\"slug\":\"ib\",\"dispatch\":{\"pane\":\"w1:a2\"},$AF},$(inboxes ic id ie if ig ih ii ij)]"
round || fail "第二輪 rc: $(cat "$FX/out")"
assert_eq "$(filled)" 0 "還在路上的 2 張算存量，第二輪不補：$(cat "$OPSX_FAKE_LOG")"

# ========== 下限設定檔的值決定下限（Scenario Outline）==========
for row in "none 2" "3 3" "1 1" "3nl 3"; do
  set -- $row
  reset
  case "$1" in none) ;; 3nl) printf '3\n' > "$FLOOR" ;; *) printf '%s' "$1" > "$FLOOR" ;; esac
  cards "[$(inboxes ia ib ic id ie)]"
  round || fail "下限 $1 rc: $(cat "$FX/out")"
  assert_eq "$(filled)" "$2" "下限 $1 要補 $2 張：$(cat "$OPSX_FAKE_LOG")"
done

# ========== 設定檔內容不合法時這輪不跑（Scenario Outline）==========
for bad in abc 0 -1 empty; do
  reset
  if [ "$bad" = empty ]; then : > "$FLOOR"; else printf '%s\n' "$bad" > "$FLOOR"; fi
  cards "[$(inboxes ia ib)]"
  if round; then fail "下限 $bad 要非 0 結束：$(cat "$FX/out")"; fi
  grep -q 'inbox-floor' "$LOG" || fail "下限 $bad 的 log 要有 inbox-floor：$(cat "$LOG")"
  assert_eq "$(count '^opsx dispatch')" 0 "下限 $bad 不派任何卡：$(cat "$OPSX_FAKE_LOG")"
done

# ========== 沒蓋章的卡也補 ==========
reset
cards "[$(inbox ia P1)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia ')" 1 "沒蓋章的 P1 收件匣卡派一次：$(cat "$OPSX_FAKE_LOG")"

# ========== 不再只補蓋過章的 P0/P1 卡：沒蓋章的 P2 也補，不通知 lead 去蓋章 ==========
reset
cards "[$(inbox ia P2)]"
round || fail "P2 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia .*協調者補卡')" 1 "沒蓋章的 P2 補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '蓋章')" 0 "不通知 lead 去蓋章：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '蓋章\|P2' "$LOG" || true)" 0 "log 沒有因沒蓋章或 P2 跳過的紀錄：$(cat "$LOG")"

# ========== lead 大功能 intake 開的殼與總說明卡不補：後面批次等使用者說開才派（D90） ==========
# intake <slug> <P0|P1|P2> <來源第一行>：收件匣卡，inbox.md 帶 ## 來源 段
intake() { inbox "$1" "$2"; printf -- '\n## 來源\n\n%s\n\n## 原始需求\n\nx\n' "$3" >> "$CH/$1/inbox.md"; }
reset
cards "[$(intake ia P2 'intake：總說明卡 knowledge'),$(intake ib P2 'intake：總說明卡 ib'),$(intake ic P2 '客戶來信 2026-12-01'),$(inbox id P2)]"
round || fail "intake rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch i[ab] ')" 0 "intake 的殼與總說明卡不補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch ic .*協調者補卡')" 1 "來源不是 intake 的 P2 照補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch id .*協調者補卡')" 1 "沒有來源段的 P2 照補：$(cat "$OPSX_FAKE_LOG")"
# 殼是 P1 也不補（intake 的批次由 lead 派，不看等級）
reset
cards "[$(intake ia P1 'intake：總說明卡 knowledge')]"
round || fail "intake P1 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia ')" 0 "intake 的 P1 殼也不補：$(cat "$OPSX_FAKE_LOG")"

# ========== 哪些收件匣卡補（Scenario Outline）==========
# <等級> <記號> <dispatch 條目> <派出張數>
for row in "P1 none none 1" "P2 none none 1" "P2 stamp none 1" "P1 stamp stopped 0" "P2 none stopped 0"; do
  set -- $row
  reset
  m=null; [ "$2" = none ] || m="$STAMP"
  [ "$3" = none ] || printf '{"demo/ia":{"mode":"stopped","agent":"claude","pane":"w1:p1","drive_pid":null}}' > "$DISP"
  cards "[$(inbox ia "$1" 2026-11-20 "$m")]"
  round || fail "$row rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch ia ')" "$4" "$row 要派 $4 次：$(cat "$OPSX_FAKE_LOG")"
done
# 卡名不是合法 agent 名的卡補不了，只記 log（D18）
reset
cards "[$(inbox ia P1 2026-11-20 null),$(inbox Rbad P1 2026-11-20 null)]"
round || fail "不合法卡名 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch Rbad ')" 0 "不合法卡名不補：$(cat "$OPSX_FAKE_LOG")"
grep -q 'demo/Rbad 不是合法的 agent 名' "$LOG" || fail "不合法卡名要記 log：$(cat "$LOG")"

# ========== P2 排在 P1 之後 ==========
reset; printf '1' > "$FLOOR"
cards "[$(inbox ia P2 2026-11-19),$(inbox ib P1 2026-11-21)]"
round || fail "P2 排後 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ib .*協調者補卡')" 1 "P1 先補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch ia ')" 0 "較早的 P2 留到下一輪：$(cat "$OPSX_FAKE_LOG")"
# 補過一次的卡有活的條目，下一輪不再補
reset
printf '{"demo/ia":%s}' "$D" > "$DISP"
cards "[$(inbox ia P1)]"
round || fail "有條目 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia ')" 0 "有 dispatch 條目的卡不補：$(cat "$OPSX_FAKE_LOG")"
# 帶 propose 停點指示的收件匣卡由 dispatch_new 派，不再補一次
reset
cards "[{\"slug\":\"ia\",\"section\":\"收件匣\",\"stage\":\"explore\",\"since\":\"2026-11-20\",\"dedup_checked\":$STAMP,\"notes\":[{\"at\":\"2026-11-20T10:00\",\"text\":\"做到 propose 完成就停（留在待指派），不要 apply\"}]}]"
pdir ia P1
round || fail "討論卡 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia ')" 1 "討論卡只派一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 0 "討論卡不當補卡：$(cat "$OPSX_FAKE_LOG")"

# ========== 只補得下一張時挑排最前的（Scenario Outline）==========
pick() { # <卡甲 slug> <等級> <since> <卡乙 slug> <等級> <since> <被派的>
  reset; unstock; stock rs
  cards "[$(ready rs),$(inbox "$1" "$2" "$3"),$(inbox "$4" "$5" "$6")]"
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch .*協調者補卡')" 1 "只補一張：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count "^opsx dispatch $7 .*協調者補卡")" 1 "要補 $7：$(cat "$OPSX_FAKE_LOG")"
  unstock
}
pick a P1 2026-11-20 b P0 2026-11-21 b
pick a P1 2026-11-21 b P1 2026-11-20 b
pick me-2 P1 2026-11-20 me-1 P1 2026-11-20 me-1
# since 是 null 的卡排在同等級最後面
reset; stock rs
pdir a P1
cards "[$(ready rs),{\"slug\":\"a\",\"section\":\"收件匣\",\"stage\":\"explore\",\"since\":null,\"dedup_checked\":$STAMP},$(inbox b P1 2026-11-20)]"
round || fail "since null rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch b .*協調者補卡')" 1 "有日期的先補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch a ')" 0 "since null 的排後面：$(cat "$OPSX_FAKE_LOG")"
unstock

# ========== 排後面的卡下一輪才補 ==========
reset; stock rs
cards "[$(ready rs),$(inbox ia P1 2026-11-20),$(inbox ib P1 2026-11-21)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ib ')" 0 "排第二的不補：$(cat "$OPSX_FAKE_LOG")"
unstock

# ========== 名額滿時 P0 照補 ==========
reset; busy 8; stock ra rb
cards "[$(ready ra rb),$(inbox ia P0)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia .*協調者補卡')" 1 "名額滿時 P0 照補：$(cat "$OPSX_FAKE_LOG")"
unstock

# ========== P0 佔掉最後一個名額後 P1 不補 ==========
reset; busy 7
cards "[$(inbox ia P0),$(inbox ib P1)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia ')" 1 "P0 補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch ib ')" 0 "P0 佔掉最後一個名額，P1 不補：$(cat "$OPSX_FAKE_LOG")"

# ========== 補卡的派工指示 ==========
reset
cards "[$(inbox ia P1)]"
round || fail "rc: $(cat "$FX/out")"
assert_grep "^opsx dispatch ia --agent claude --mode autopilot --kind dev --repo $R --note 做到 propose 完成就停（協調者補卡）\$" "$OPSX_FAKE_LOG"

# ========== 派失敗不中斷 ==========
reset; export OPSX_TEST_FAIL_dispatch_ia="fake fail"
cards "[$(inbox ia P1 2026-11-20),$(inbox ib P1 2026-11-21)]"
round || fail "rc: $(cat "$FX/out")"
grep -q '^.*?? .*ia' "$LOG" || fail "派失敗要記 ?? 含 ia：$(cat "$LOG")"
assert_eq "$(count '^opsx dispatch ib .*協調者補卡')" 1 "第二張照樣補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(memo_get _dispatch_fails demo/ia)" 1 "補卡派失敗要計次"
# 冷卻內下一輪不再派、不再記 ??
printf '{}' > "$DISP"; : > "$LOG"
cards "[$(inbox ia P1 2026-11-20)]"
round || fail "冷卻 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia ')" 0 "冷卻內不再補：$(cat "$OPSX_FAKE_LOG")"
! grep -q '?? .*ia' "$LOG" || fail "冷卻內不再記 ??：$(cat "$LOG")"
# 累計到上限：過了冷卻也停派
python3 -I -c 'import json,sys; m=json.load(open(sys.argv[1])); m["_dispatch_fails"]["demo/ia"]=2; m["_redispatch_failed"]["demo/ia"]="2026-01-01T00:00:00+08:00"; json.dump(m,open(sys.argv[1],"w"))' "$MEMO"
round || fail "上限 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia ')" 0 "累計到上限停派：$(cat "$OPSX_FAKE_LOG")"
unstock

# ========== 同一輪不補疑似重複的兩張：opsx dedup --candidates 互列的只補較舊的 ==========
mkdir -p "$R/bin/lib"; : > "$R/bin/lib/x.py"; : > "$R/bin/lib/y.py"
# dup <slug> <P0|P1|P2> <since> <一句話>：收件匣卡，inbox.md 帶一句話段
dup() { inbox "$1" "$2" "$3"; printf -- '\n## 一句話\n\n%s\n' "$4" >> "$CH/$1/inbox.md"; }
reset; printf '5' > "$FLOOR"
cards "[$(dup ib P1 2026-11-21 'bin/lib/x.py:3 也壞'),$(dup ia P1 2026-11-20 '改 bin/lib/x.py:10 的判斷'),$(dup ic P1 2026-11-22 'bin/lib/y.py 要拆')]"
round || fail "疑似重複 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia .*協調者補卡')" 1 "較舊的 a 補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch ib ')" 0 "跟 a 互列的 b 不補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch ic .*協調者補卡')" 1 "提到別的檔案的 c 照補：$(cat "$OPSX_FAKE_LOG")"
# 較舊的那張派失敗，較新的那張這輪也不補：下一輪 a 還沒有條目會再補，兩張不會都開 pane
reset; printf '5' > "$FLOOR"; export OPSX_TEST_FAIL_dispatch_ia="fake fail"
cards "[$(dup ib P1 2026-11-21 'bin/lib/x.py:3 也壞'),$(dup ia P1 2026-11-20 '改 bin/lib/x.py:10 的判斷')]"
round || fail "較舊的派失敗 rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ib ')" 0 "較舊的派失敗，b 這輪也不補：$(cat "$OPSX_FAKE_LOG")"
unstock
# 沒有 inbox.md 的收件匣卡不提到任何檔案：照補，比對疑似重複時不讓整輪失敗
reset; printf '5' > "$FLOOR"
cards "[$(inbox ia P1 2026-11-20),$(inbox ib P1 2026-11-21)]"
rm "$CH/ia/inbox.md"
round || fail "沒有 inbox.md rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch ia .*協調者補卡')" 1 "沒有 inbox.md 的卡照補：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch ib .*協調者補卡')" 1 "下一張照補：$(cat "$OPSX_FAKE_LOG")"

# ========== 同一輪 dispatch --feature 失敗到上限：session 的卡改成單卡派，算進存量，不多補收件匣 ==========
# dispatch_new 算 session 接卡時 feature fx 只失敗過 1 次；dispatch_features 這輪再失敗一次就到上限，fill_inbox 要看到這個結果
reset
printf 'created: 2026-11-07\n\nfeatures:\n  - name: fx\n    prs:\n      - name: sa\n        branch: feat/sa/u\n        status: pending\n        depends-on: []\n        changes:\n          - name: sa\n            status: pending\n      - name: sb\n        branch: feat/sb/u\n        status: pending\n        depends-on: []\n        changes:\n          - name: sb\n            status: pending\n' > "$R/openspec/workplan.yaml"
printf '{"_dispatch_fails":{"demo/@fx":1},"_redispatch_failed":{"demo/@fx":"2026-01-01T00:00:00+08:00"},"_fail_start":{"demo/@fx":null}}' > "$MEMO"
export OPSX_TEST_FAIL_dispatch___feature="fake fail"
cards "[$(ready sa sb),$(inboxes ia ib)]"
round || fail "同輪失敗到上限 rc: $(cat "$FX/out")"
unset OPSX_TEST_FAIL_dispatch___feature
assert_eq "$(count '^opsx dispatch --feature fx ')" 1 "feature fx 這輪派一次 session：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(filled)" 0 "到上限後 sa、sb 改單卡派、算進存量，不補收件匣：$(cat "$OPSX_FAKE_LOG")"
rm -f "$R/openspec/workplan.yaml"
echo "coordinate-inbox-autofill ok"
