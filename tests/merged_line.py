"""在卡的 inbox.md 追加一段一行形狀的 ## 併入（舊卡上還有這種段），持卡鎖，跟產品的寫入者搶同一把。

用法：python3 -I tests/merged_line.py <bin/lib> <卡目錄> <id> <ISO 時間> <來源> <kind_of_work> <evidence> <type> <一句話>
"""
import os
import sys

sys.path.insert(0, sys.argv[1])
import inboxmerge  # noqa: E402
import safefile  # noqa: E402

card, mid, rest = sys.argv[2], sys.argv[3], sys.argv[4:]
inbox = os.path.join(card, "inbox.md")
with safefile.CardLock(card):
    with open(inbox, encoding="utf-8", newline="") as f:
        cur = f.read()
    safefile.write_atomic(inbox, inboxmerge.with_section(cur, mid, *rest)[0])
