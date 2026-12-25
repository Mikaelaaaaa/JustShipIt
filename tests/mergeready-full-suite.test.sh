#!/usr/bin/env bash
# report.md `## MR` 的全套行擋不擋合併（specs/babysit-full-suite「看板與 opsx merge 照全套行擋合併」，design D4）。
# 看板（collect）與 opsx merge 都走 mergeready.blockers，這裡逐列驗 Examples 表。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

python3 -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "全套行的判斷與 Examples 表不符"
import sys
sys.path.insert(0, sys.argv[1])
import mergeready

MR = {"state": "ready", "head_sha": "abc1234def"}
BASE = "# report\n\n## MR\nhttps://github.com/o/r/pull/9 · opened 2026-12-01 · auto-merge: no\n{line}\n\n## 邏輯表\nopenspec/changes/x/logic-map.md · abc1234\n"
ROWS = [
    (None, False),
    ("全套：pass=140 fail=0 · abc1234", False),
    ("全套：running · abc1234", True),
    ("全套：pass=139 fail=1 · abc1234", True),
    # tests/run.sh 的總結行帶 skip；跳過的檔不算紅
    ("全套：pass=139 fail=0 skip=1 · abc1234", False),
    ("全套：pass=138 fail=1 skip=1（main 也紅：tests/x.test.sh）· abc1234", False),
    ("全套：pass=138 fail=1 skip=1 · abc1234", True),
    ("全套：pass=140 fail=0 · 9f8e7d6", True),
    ("全套：pass=139 fail=1（main 也紅：tests/x.test.sh）· abc1234", False),
    ("全套：pass=138 fail=2（main 也紅：tests/x.test.sh）· abc1234", True),
    ("全套：找不到測試指令，沒跑 · abc1234", False),
    ("全套：pass=138 fail=2（main 也紅：tests/x.test.sh, tests/y.test.sh） · abc1234", False),
    ("全套：pass=138 fail=2（main 也紅：tests/x.test.sh，tests/y.test.sh）· abc1234", False),
    ("全套：pass=138 fail=2 （main 也紅：tests/x.test.sh, tests/y.test.sh）· abc1234", False),
    ("全套：pass=138 fail=2（main 也紅：tests/x.test.sh, tests/x.test.sh）· abc1234", True),
    ("- 全套：running · abc1234", True),
    ("全套: running · abc1234", True),
    ("全套：跑到一半 · abc1234", True),
    ("全套：pass=140 fail=0", True),
]
FULL = mergeready.FULL_SUITE
UNREAD = mergeready.FULL_SUITE_UNREADABLE


def suite_reason(blockers):
    """原因清單裡跟全套有關的那一條；沒有時是 None。"""
    return next((b for b in blockers if b == FULL or b.startswith(UNREAD)), None)


def unread(line):
    """不超過 80 字的讀不懂行：原因把整行包在「」裡（design D4）。"""
    return UNREAD + "「" + line + "」"


bad = []
for line, want in ROWS:
    report = BASE.format(line=line or "")
    got = suite_reason(mergeready.blockers("x", MR, False, "idle", report, "# 邏輯表\n")) is not None
    if got != want:
        bad.append(f"{line!r}: 擋={got}，應該 {want}")
# specs/babysit-full-suite「全套行 sha 後面帶括號備註照常判斷」與「讀不懂的全套行報出那一行」：連原因一起比
REASON_ROWS = [
    ("全套：pass=226 fail=0 · abc1234（skip=1，run-candidate）", None),
    ("全套：pass=226 fail=0 skip=1 · abc1234（含 main #386）", None),
    ("全套：running · abc1234（dc4ad62 跑到 drive-dialog 為止全綠）", FULL),
    ("全套：pass=225 fail=1 · abc1234（coordinate 紅）", FULL),
    ("全套：pass=226 fail=0 · 9f8e7d6（skip=1）", FULL),
    ("全套：pass=226 fail=0 · abc1234（skip=1）之後重跑", unread("全套：pass=226 fail=0 · abc1234（skip=1）之後重跑")),
    ("全套：pass=226 fail=0 · abc1234 skip=1", unread("全套：pass=226 fail=0 · abc1234 skip=1")),
    ("全套：跑到一半 · abc1234", unread("全套：跑到一半 · abc1234")),
    ("- 全套：跑到一半 · abc1234", unread("- 全套：跑到一半 · abc1234")),
    ("全套：pass=140 fail=0 · 9f8e7d6", FULL),
    ("全套：running · abc1234", FULL),
    ("全套：找不到測試指令，沒跑 · 9f8e7d6", FULL),
    # 只容許一段備註：兩段、或括號後面還有括號，都是讀不懂
    ("全套：pass=1 fail=0 · abc1234（a）（b）", unread("全套：pass=1 fail=0 · abc1234（a）（b）")),
    ("全套：pass=1 fail=0 · abc1234（a）之後（b）", unread("全套：pass=1 fail=0 · abc1234（a）之後（b）")),
    # 讀不懂先於 sha：sha 舊又讀不懂時要說讀不懂，不說沒跑完
    ("全套：跑到一半 · 9f8e7d6", unread("全套：跑到一半 · 9f8e7d6")),
    ("全套：pass=140 fail=0", unread("全套：pass=140 fail=0")),
    # design D7：main 也紅清單放到 sha 後面是放錯位置，算讀不懂，不當備註吞掉
    ("全套：pass=5 fail=1 · abc1234（main 也紅：a.test.sh）", unread("全套：pass=5 fail=1 · abc1234（main 也紅：a.test.sh）")),
    ("全套：pass=5 fail=0 · abc1234（main 也紅：a.test.sh）", unread("全套：pass=5 fail=0 · abc1234（main 也紅：a.test.sh）")),
    ("全套：pass=5 fail=1 · 9f8e7d6（main 也紅：a.test.sh）", unread("全套：pass=5 fail=1 · 9f8e7d6（main 也紅：a.test.sh）")),
    # 備註只是提到 main 也紅、不是以它開頭：照一般備註
    ("全套：pass=5 fail=0 · abc1234（上一輪 main 也紅已修）", None),
    # sha 與（之間可以有空白，括號裡可以再一層括號（design D1、D2）
    ("全套：pass=226 fail=0 · abc1234 （skip=1）", None),
    ("全套：pass=226 fail=0 · abc1234（含 main（#386））", None),
    ("全套：pass=225 fail=1 · abc1234 （coordinate 紅）", FULL),
    ("全套：pass=226 fail=0 · abc1234（a（b（c）））", unread("全套：pass=226 fail=0 · abc1234（a（b（c）））")),
    ("全套：pass=226 fail=0 · abc1234 （a） （b）", unread("全套：pass=226 fail=0 · abc1234 （a） （b）")),
    ("全套：pass=225 fail=1 · abc1234 （main 也紅：tests/x.test.sh）", unread("全套：pass=225 fail=1 · abc1234 （main 也紅：tests/x.test.sh）")),
    # 括號裡先有空白再寫 main 也紅也算讀不懂（design D12）
    ("全套：pass=225 fail=1 · abc1234（ main 也紅：a.test.sh）", unread("全套：pass=225 fail=1 · abc1234（ main 也紅：a.test.sh）")),
    # 判斷照用完整的行，截斷只用在原因（design D4）：超過 80 字的行照常判斷通過或沒跑完
    ("全套：pass=226 fail=2（main 也紅：tests/collect.test.sh, tests/stop-gate-merge.test.sh）· abc1234（含 main（#386））", None),
    ("全套：pass=226 fail=2（main 也紅：tests/collect.test.sh, tests/stop-gate-merge.test.sh）· 9f8e7d6（含 main（#386））", FULL),
]
# specs/babysit-full-suite「讀不懂的長行只帶頭尾各 40 字」：79、80 字整行帶出，81、300 字帶前 40 字、「…」、後 40 字
for length, cut in ((79, False), (80, False), (81, True), (300, True)):
    line = "全套：" + "".join(str(i % 10) for i in range(length - 3))
    shown = line[:40] + "…" + line[-40:] if cut else line
    REASON_ROWS.append((line, UNREAD + "「" + shown + "」"))
# specs/babysit-full-suite「長行行尾的錯處留在原因裡」
LIST = "全套：pass=226 fail=2（main 也紅：tests/collect.test.sh, tests/stop-gate-merge.test.sh）· "
for tail in ("abc1234（含 main（#386））（skip=1）", "abc1234 之後重跑"):
    got = suite_reason(mergeready.blockers("x", MR, False, "idle", BASE.format(line=LIST + tail), "# 邏輯表\n")) or ""
    if not (got.startswith(UNREAD + "「全套：pass=226 fail=2（main 也紅：tests/") and got.endswith(tail + "」")):
        bad.append(f"行尾 {tail!r} 要留在原因裡：{got!r}")
for line, want in REASON_ROWS:
    got = suite_reason(mergeready.blockers("x", MR, False, "idle", BASE.format(line=line), "# 邏輯表\n"))
    if got != want:
        bad.append(f"{line!r}: 原因={got!r}，應該 {want!r}")
# Stop hook 印 card_blockers 的第一條：讀不懂的行要包在「」裡帶出
first = mergeready.card_blockers("x", BASE.format(line="全套：跑到一半 · abc1234"), "# 邏輯表\n", "abc1234def")
if unread("全套：跑到一半 · abc1234") not in first:
    bad.append(f"card_blockers 要帶出讀不懂的那一行：{first}")
# 全套行只看 ## MR 段：別段出現同樣的字不算
other = "# report\n\n## 測試\n全套：running · abc1234\n\n## 邏輯表\nopenspec/changes/x/logic-map.md · abc1234\n"
if mergeready.FULL_SUITE in mergeready.blockers("x", MR, False, "idle", other, "# 邏輯表\n"):
    bad.append("## MR 段以外的全套字樣不該擋")
# Stop hook 讀 card_blockers：全套擋要在那裡才推得出停住（背景還在跑時由 hook 的 bg_wait 不推）
if mergeready.FULL_SUITE not in mergeready.card_blockers("x", BASE.format(line="全套：running · abc1234"), "# 邏輯表\n", "abc1234def"):
    bad.append("card_blockers 要含全套")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY

# opsx merge 走同一條：全套還在跑就拒絕、什麼都不寫
use_fakes herdr glab
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
export OPSX_TEST_GLAB_JSON="$FX/mr.json"
R="$(mk_repo Acmecorp-AI)"; C="$R/openspec/changes/x"; mk_change "$R" x; mkdir -p "$OPSX_STATE_DIR"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/Acmecorp-AI/-/merge_requests/431\n全套：running · abc1234\n\n## 邏輯表\nopenspec/changes/x/logic-map.md · abc1234\n' > "$C/report.md"
printf '# 邏輯表\n' > "$C/logic-map.md"
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","pane_id":"p4","agent_status":"idle"}],"type":"agent_list"}}' > "$OPSX_TEST_HERDR_AGENTS"
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":null,"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
cd "$R"
out="$(opsx merge x 2>&1)" && fail "全套還在跑要拒絕: $out"
echo "$out" | grep -q '全套' || fail "拒絕訊息要說全套: $out"
assert_no_file "${OPSX_STATE_DIR}-protected/authz.json"
assert_eq "$(grep -c 'babysit merge' "$OPSX_FAKE_LOG" || true)" 0 "全套還在跑不送 /babysit merge"
echo ok
