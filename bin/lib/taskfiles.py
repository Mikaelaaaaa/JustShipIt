"""tasks.md 每個 task 的「測試：」「相關：」列出的檔，給 commit 閘門交給 opsx test-record verdict。specs/commit-gate-test-record/spec.md。

用法：$OPSX_PY -I taskfiles.py <tasks.md> checked|all
    checked 只看已勾的 task（一般卡），all 看每個 task（子殼：子殼的 subagent 勾不到）。
    每個檔印一行，去重、照出現順序；「測試：」開頭是「無」的那行不算。
    「測試：」不是「無」開頭卻讀不出任何檔、要查的 task 沒有「測試：」行、「無」沒寫原因、測試檔名夾著說明、列了不像測試檔的路徑、或列了沒有解析器的測試檔（e2e spec、Go 測試）時，每處印一行 <task 編號><TAB><原因>，退出 2。
"""
from __future__ import annotations

import re
import sys

TASK = re.compile(r"^\s*- \[([ x])\] (\S+)")
SUB = re.compile(r"^\s+- (測試|相關)：(.*)$")
# 括號註記可能含分隔符（「（ring0；附註）」），要先拿掉再拆
NOTE = re.compile(r"（[^）]*）|\([^)]*\)")
SEP = re.compile(r"[；、，;,]")
TEST_NAME = re.compile(r"\.test\.|\.spec\.|^test_.*\.py$|_test\.")
# 測試紀錄只解析 vitest、tests/run.sh、pytest 的輸出：e2e 的 spec 與 Go 測試永遠記不到，列進來就永遠 commit 不了
NO_PARSER = re.compile(r"(?:^|/)e2e/(?:[^/]*/)*[^/]*\.spec\.[^/]*$|_test\.go$")
SPACE = re.compile(r"\s")
# 「無」後面除了標點與空白還有字，才算寫了原因
REASON = re.compile(r"\w")
# 「測試：無」只認「無」後面是行尾、空白或標點；「無法…」「無需…」是一般測試行，不能拿來跳過檢查（design D39）
NO_TEST = re.compile(r"^無(?:$|[\s·・。，、；;:：,（(])")
NO_FILE = 2


def tokens(body: str) -> tuple:
    """一行「測試：」或「相關：」的內容拆成 (測試檔, 不像測試檔的路徑, 夾著測試檔名的文字, 沒有解析器的測試檔)；含空白又沒有測試檔名的是指令或說明，不算。"""
    files, others, mixed, unparsed = [], [], [], []
    for tok in SEP.split(NOTE.sub("", body).replace("`", "")):
        tok = tok.strip()
        if not tok:
            continue
        if SPACE.search(tok):
            if any(TEST_NAME.search(w.rsplit("/", 1)[-1]) for w in tok.split()):
                mixed.append(tok)
        elif NO_PARSER.search(tok):
            unparsed.append(tok)
        elif TEST_NAME.search(tok.rsplit("/", 1)[-1]):
            files.append(tok)
        elif "/" in tok:
            others.append(tok)
    return files, others, mixed, unparsed


def collect(lines: list, mode: str) -> tuple:
    files, bad = [], []
    task, checked, has_test = None, False, True
    for line in lines + ["#"]:
        m = TASK.match(line)
        if (m is not None or line.startswith("#")) and not has_test:
            bad.append("%s\t沒有「測試：」行" % task)
        if m is not None:
            task, checked = m.group(2), m.group(1) == "x"
            has_test = not (checked or mode == "all")
            continue
        if line.startswith("#"):
            task, has_test = None, True
            continue
        m = SUB.match(line)
        if m is None or task is None or (mode == "checked" and not checked):
            continue
        kind, body = m.group(1), m.group(2).strip()
        has_test = has_test or kind == "測試"
        if kind == "測試" and NO_TEST.match(body):
            if not REASON.search(body[1:]):
                bad.append("%s\t「測試：無」沒寫原因" % task)
            continue
        found, others, mixed, unparsed = tokens(body)
        for path in unparsed:
            bad.append("%s\t「%s：」的 %s 沒有測試紀錄的解析器（只認 vitest、tests/run.sh、pytest），永遠記不到；"
                       "拿掉 %s，這一行沒有別的測試檔時寫「測試：無（e2e，CI 跑）」，或改列 vitest 測試" % (task, kind, path, path))
        for text in mixed:
            bad.append("%s\t「%s：」的「%s」夾了說明，測試檔要寫成單獨的路徑，說明放進全形括號" % (task, kind, text))
        for path in others:
            # 原始碼或資料夾永遠不會有測試紀錄，當成測試檔就永遠 commit 不了
            bad.append("%s\t「%s：」的 %s 不像測試檔，換成測試檔的路徑或拿掉" % (task, kind, path))
        if kind == "測試" and not found and not others and not mixed and not unparsed:
            bad.append("%s\t讀不出測試檔：%s" % (task, line.strip()))
        files.extend(f for f in found if f not in files)
    return files, bad


def main(argv: list) -> int:
    if len(argv) != 3 or argv[2] not in ("checked", "all"):
        print("usage: taskfiles.py <tasks.md> checked|all", file=sys.stderr)
        return 64
    with open(argv[1], encoding="utf-8") as f:
        files, bad = collect(f.read().splitlines(), argv[2])
    if bad:
        print("\n".join(bad))
        return NO_FILE
    if files:
        print("\n".join(files))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
