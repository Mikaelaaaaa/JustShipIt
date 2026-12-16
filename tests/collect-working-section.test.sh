#!/usr/bin/env bash
# pane 在工作（agent_status working）的卡有要人的 gate 仍是進行中，不算等你；pane 停下後照原規則進待處理。
# 驗收：openspec/changes/board-working-count-live/specs/board-collect/spec.md「pane 在工作的卡不進待處理」「卡的進度分類」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr glab gh
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
mkdir -p "$OPSX_STATE_DIR"

q() { printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
for k in sys.argv[1].split("."):
    d=d[int(k)] if isinstance(d,list) else d[k]
print(json.dumps(d,ensure_ascii=False,sort_keys=True) if isinstance(d,(dict,list,bool)) or d is None else d)' "$2"; }
card() { printf '%s' "$1" | python3 -I -c 'import json,sys;d=json.load(sys.stdin)
c=[c for c in d["cards"] if c["repo"]==sys.argv[1] and c["slug"]==sys.argv[2]]
print(json.dumps(c[0],ensure_ascii=False) if c else "null")' "$2" "$3"; }

ROOT="$FX/code"; mkdir -p "$ROOT/r/.git"
ASK='## g1\ntype: decision\nstatus: open\nopened_at: 2026-11-10T10:00:00+08:00\n問題: 選\n選項: 用 A (Recommended) | 用 B\n建議: 用 A\n'
gcard() { # <slug> <stage: apply|propose>
  local d="$ROOT/r/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-10\nkind: dev\n' > "$d/.openspec.yaml"; printf '## 一句話\n\n%s\n' "$1" > "$d/inbox.md"
  printf '## 已知\n- x\n' > "$d/explore.md"; printf '## 決策\n- 無：所有分支由 已知 解決\n' > "$d/grill.md"
  if [ "$2" = apply ]; then printf '## 1\n\n- [ ] 1.1 a\n' > "$d/tasks.md"; fi
  printf '%b' "$ASK" > "$d/gates.md"
}
gcard s-working apply; gcard s-idle apply; gcard s-blocked apply; gcard s-gone apply
gcard s-propose propose; gcard s-stopped apply; gcard s-relaunch apply
printf '{"r/s-relaunch":{"pane":"p7","mode":"autopilot","relaunch_pending":"2026-12-07T17:00:00+08:00"},"r/s-working":{"pane":"p1","mode":"autopilot"},"r/s-idle":{"pane":"p2","mode":"autopilot"},"r/s-blocked":{"pane":"p3","mode":"autopilot"},"r/s-gone":{"pane":"p4","mode":"autopilot"},"r/s-propose":{"pane":"p5","mode":"autopilot"},"r/s-stopped":{"pane":"p6","mode":"stopped","stopped_by":"human","stopped_mode":"autopilot"}}' > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"p1","agent_status":"working"},{"agent":"claude","pane_id":"p2","agent_status":"idle"},{"agent":"claude","pane_id":"p3","agent_status":"blocked"},{"agent":"claude","pane_id":"p5","agent_status":"working"},{"agent":"claude","pane_id":"p6","agent_status":"working"},{"agent":"claude","pane_id":"p7","agent_status":"working"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"
J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect rc: $J"
row() { local c; c="$(card "$J" r "$1")"; printf '%s %s %s %s' "$(q "$c" agent_status)" "$(q "$c" section)" "$(q "$c" open_gates.0.id)" "$(q "$c" progress_class)"; }

# 卡依 pane 狀態決定有 gate 時進不進待處理（Examples 每列）
assert_eq "$(row s-working)" "working 進行中 g1 developing" "working＋要人 gate：進行中、gate 照列、不算等你"
assert_eq "$(q "$(card "$J" r s-working)" hold)" null "working 的卡沒有 hold"
assert_eq "$(q "$(card "$J" r s-working)" waiting.gate_id)" g1 "working 的卡 waiting 照列"
assert_eq "$(q "$(card "$J" r s-working)" needs_you)" true "working＋要人 gate：分欄在進行中，仍算等你回（通知照發）"
assert_eq "$(q "$(card "$J" r s-idle)" needs_you)" true "待處理的卡等你回"
assert_eq "$(q "$(card "$J" r s-stopped)" needs_you)" false "人停的卡有 gate 也不算等你回"
assert_eq "$(row s-idle)" "idle 待處理 g1 waiting_on_you" "idle＋要人 gate：待處理"
assert_eq "$(row s-blocked)" "blocked 待處理 g1 waiting_on_you" "blocked 停在終端機提示：仍是待處理"
assert_eq "$(row s-gone)" "unknown 待處理 g1 waiting_on_you" "pane 已經不在：待處理"
# apply 之前的 working 卡有 gate 仍是進行中
assert_eq "$(q "$(card "$J" r s-propose)" stage)" propose "fixture 的 stage 要是 propose"
assert_eq "$(q "$(card "$J" r s-propose)" section)" 進行中 "propose 站 working＋gate：進行中"
# 人停的卡 pane 還在工作仍是等待中（反例）
C="$(card "$J" r s-stopped)"
assert_eq "$(q "$C" section) $(q "$C" hold)" "等待中 使用者往後排" "人停的卡不受 working 影響"
# 待 relaunch 的卡 pane 還在工作仍不是進行中（反例）
assert_eq "$(q "$(card "$J" r s-relaunch)" agent_status)" working "fixture 的 pane 要是 working"
assert_eq "$(q "$(card "$J" r s-relaunch)" section)" 待處理 "待 relaunch 拿不到 MCP，不算進行中；有要人 gate 照原規則"

# herdr 讀不到（agent_status null）：照原規則，有要人 gate 就是待處理
export OPSX_TEST_HERDR_LIST_FAIL="socket 連不到"
J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect rc（herdr 讀不到）: $J"
assert_eq "$(row s-working)" "null 待處理 g1 waiting_on_you" "herdr 讀不到：照原規則進待處理"
echo "collect-working-section ok"
