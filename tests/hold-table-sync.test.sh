#!/usr/bin/env bash
# collect.sh 的 AGENT_HOLDS 與 coordinate.py 的 HAND_BACK 用同一組 hold 字串對接：
# 不是「等協調者」開頭的 hold 都要在 HAND_BACK，HAND_BACK 的每個鍵都要是 AGENT_HOLDS 的 hold。
# 驗收：suite-only-blocker-hidden design.md Risks「Hold strings are matched as text in collect and coordinate」的緩解
set -u
ROOT="${OPSX_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
python3 -I - "$ROOT/bin/lib/collect.sh" "$ROOT/bin/lib/coordinate.py" <<'PY'
import re, sys

def block(text, start, end):
    i = text.index(start)
    return text[i:text.index(end, i)]

collect = open(sys.argv[1], encoding="utf-8").read()
coordinate = open(sys.argv[2], encoding="utf-8").read()
holds = re.findall(r'^\s*\([\w.]+, "([^"]+)"\),$', block(collect, "AGENT_HOLDS = (", "\n)"), re.M)
hand_back = re.findall(r'^\s*"([^"]+)": \(', block(coordinate, "HAND_BACK = {", "\n}"), re.M)
fail = []
if len(holds) < 4: fail.append("AGENT_HOLDS 只讀到 %r，表的寫法變了" % holds)
if len(hand_back) < 4: fail.append("HAND_BACK 只讀到 %r，表的寫法變了" % hand_back)
fail += ["%s 不在 HAND_BACK" % h for h in holds if not h.startswith("等協調者") and h not in hand_back]
fail += ["HAND_BACK 的 %s 不在 AGENT_HOLDS" % k for k in hand_back if k not in holds]
for f in fail: print("FAIL", f)
sys.exit(1 if fail else 0)
PY
rc=$?
[ "$rc" -eq 0 ] || exit 1
echo "hold-table-sync ok"
