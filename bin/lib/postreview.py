"""opsx post-review 的規則：審過的版本到 HEAD 之間，哪些檔可能改了行為。

postreview.py <審過的 sha> <remote>/main <report.md> <openspec/config.yaml> [--from-map]，在卡的 worktree 裡跑。
--from-map 時第一個參數是邏輯表的 sha，起點就是它，不讀 report.md 的 `審後：`。
確定沒變的由這裡排除：main 帶進來的 commit、合併裡 git 自己合得出來的部分、測試檔、產生檔、只改編號的 migration。
其餘都列出來給 agent 讀 diff；排除錯了會放過改變，所以分不出來的一律列。
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mergeready

TEST = re.compile(r"(^|/)(tests|__tests__)/|\.(test|spec)\.(sh|py|go|rb|[cm]?[jt]sx?)$|(^|/)(test_[^/]+|[^/]+_test|conftest)\.(py|go)$")
GENERATED = ("gitlab-generated", "linguist-generated")


def git(*args, stdin=None):
    p = subprocess.run(["git", *args], input=stdin, capture_output=True)
    if p.returncode:
        sys.exit("opsx: post-review: git %s 失敗：%s" % (args[0], p.stderr.decode(errors="replace").strip()))
    return p.stdout.decode(errors="surrogateescape")


def is_ancestor(old, new):
    return subprocess.run(["git", "merge-base", "--is-ancestor", old, new], capture_output=True).returncode == 0


def judged(approved, report):
    """`審後：` 記的 commit 之前都判斷過了，從它算起；不在審過的版本到 HEAD 之間就不算數。"""
    with open(report, encoding="utf-8") as f:
        lines = f.read().splitlines()
    shas = [m.group(1) for m in map(mergeready.AFTER_LINE.match, lines) if m]
    if shas and is_ancestor(approved, shas[-1]) and is_ancestor(shas[-1], "HEAD"):
        return shas[-1]
    return approved


def changes(commit, parents):
    """(狀態, 舊路徑, 新路徑)。合併只看跟 git 自動合併結果不同的部分；三個以上 parent 沒有自動合併可比，看整份。"""
    if len(parents) == 2:
        out = git("show", "--remerge-diff", "--format=", "--name-status", "-M", "-z", commit)
    else:
        out = git("diff-tree", "-r", "-M", "--name-status", "-z", parents[0], commit)
    fields = [f for f in out.strip("\n").split("\0") if f]
    while fields:
        status = fields.pop(0).strip()
        old = fields.pop(0)
        yield status, old, fields.pop(0) if status[0] in "RC" else old


def renumbered(status, old, new):
    digits = re.compile(r"\d+")
    return status == "R100" and old.endswith(".sql") and digits.sub("", old) == digits.sub("", new)


def listed_generated(config):
    """config.yaml 頂層 `generated:` 底下的路徑，一行一個 `- <path>`。"""
    try:
        with open(config, encoding="utf-8") as f:
            text = f.read()
    except FileNotFoundError:
        return set()
    m = re.search(r"^generated:[ \t]*\n((?:[ \t]*-[ \t]+.*\n?)+)", text, re.M)
    return {re.sub(r"\s+#.*", "", l).strip(" \t-").strip("'\"") for l in m.group(1).splitlines()} if m else set()


def marked_generated(paths):
    out = git("check-attr", "-z", "--stdin", *GENERATED, stdin="\0".join(paths).encode(errors="surrogateescape"))
    f = out.split("\0")
    return {f[i] for i in range(0, len(f) - 2, 3) if f[i + 2] in ("set", "true")}


def main():
    start, remote_main, report, config = sys.argv[1:5]
    # 從邏輯表算起時，審後： 記的是審過之後的判斷，跟表之後的改動無關
    if "--from-map" not in sys.argv[5:]:
        start = judged(start, report)
    paths = set()
    for line in git("rev-list", "--parents", "%s..HEAD" % start, "^" + remote_main).splitlines():
        commit, *parents = line.split()
        for status, old, new in changes(commit, parents):
            if not renumbered(status, old, new):
                # 改名也看舊路徑：程式檔搬進測試或產生檔的路徑，正式的程式就少了一個檔。複製的來源還在，不算
                paths |= {new} if status[0] == "C" else {old, new}
    paths = {p for p in paths if not TEST.search(p)} - listed_generated(config)
    if paths:
        paths -= marked_generated(paths)
    sys.stdout.buffer.write("".join(p + "\n" for p in sorted(paths)).encode(errors="surrogateescape"))


if __name__ == "__main__":
    main()
