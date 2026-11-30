"""卡跟 main 上已合併改動的檔案交集。specs/merged-overlap-check。

用法：
    $OPSX_PY -I overlap.py <top> <slug> <remote>/main <分支，沒有就給空字串>
        卡會動到的檔案：有 tasks.md 用它寫到的檔案，沒有用 inbox.md 比對段裡的路徑（mergematch.files_in，只認真的檔案）；
        分支在本機時再加上分支相對分支點已改的檔案。起點是分支跟 <remote>/main 的 merge-base，分支不在就用 .openspec.yaml 的 created 日期。
        起點之後 <remote>/main 的每個 first-parent commit（merge commit 照它對第一個 parent 的差異）跟卡的檔案有交集就印一行
        <sha><TAB><標題><TAB><共同檔案，逗號分隔>，新的在前。沒有可比的檔案時 stderr 說明、什麼都不印。
        卡的 workplan 依賴自己合進 main 的 commit 不列：卡本來就接著它們做，列出來每張有依賴的卡都會開 gate。
"""
from __future__ import annotations

import glob
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import chain  # noqa: E402
import mergematch  # noqa: E402
import priority  # noqa: E402

CREATED = re.compile(r"^created:\s*(\d{4}-\d{2}-\d{2})\s*$", re.M)
PR_NUMBER = re.compile(r"/pull/(\d+)")


def git(top: str, *args: str) -> str:
    # quotepath 預設把非 ASCII 檔名印成帶引號的八進位跳脫：跟卡上寫的原檔名比不到，印出來也不是原檔名
    p = subprocess.run(["git", "-C", top, "-c", "core.quotepath=false", *args], capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit("overlap: git %s 失敗：%s" % (" ".join(args), p.stderr.strip()))
    return p.stdout


def has_ref(top: str, ref: str) -> bool:
    return subprocess.run(["git", "-C", top, "rev-parse", "--verify", "--quiet", ref], capture_output=True).returncode == 0


def card_files(top: str, card_dir: str) -> set:
    tasks = os.path.join(card_dir, "tasks.md")
    if os.path.isfile(tasks):
        return mergematch.files_in(top, priority.read_text(tasks))
    return mergematch.files_in(top, mergematch.card_text(priority.read_text(os.path.join(card_dir, "inbox.md"))))


def dep_markers(top: str, slug: str) -> list:
    """依賴合進 main 的 commit 標題會帶的字樣：GitLab merge commit 的 '<依賴分支>'，GitHub squash 的 (#<依賴卡 report.md 的 PR 編號>)。"""
    wp = os.path.join(top, "openspec", "workplan.yaml")
    if not os.path.exists(wp):
        return []
    features = chain.load_workplan(wp).get("features") or []
    prs = [pr for f in features for pr in f.get("prs") or []]
    markers = []
    for dep in chain.card_deps(prs, features, slug):
        pr = chain.find_pr(prs, dep)
        names = [dep]
        if pr is not None:
            if pr.get("branch"):
                markers.append("'%s'" % pr["branch"])
            names += [c.get("name") for c in pr.get("changes") or [] if c.get("name")]
        changes = os.path.join(top, "openspec", "changes")
        for name in dict.fromkeys(names):
            dirs = [os.path.join(changes, name)] + glob.glob(os.path.join(changes, "archive", "????-??-??-" + glob.escape(name)))
            for d in dirs:
                report = os.path.join(d, "report.md")
                if os.path.isfile(report):
                    markers += ["(#%s)" % n for n in PR_NUMBER.findall(priority.read_text(report))]
    return markers


def main_commits(top: str, args: list) -> list:
    """git log 的 (sha, 標題, 檔案集合)，新的在前。"""
    out = git(top, "log", "--first-parent", "-m", "--name-only", "--format=%x1e%h%x09%s", *args)
    commits = []
    for block in out.split("\x1e")[1:]:
        head, _, names = block.partition("\n")
        sha, _, subject = head.partition("\t")
        commits.append((sha, subject, {n for n in names.split("\n") if n}))
    return commits


def overlap(top: str, slug: str, main_ref: str, branch: str) -> list:
    card_dir = os.path.join(top, "openspec", "changes", slug)
    if not has_ref(top, "refs/remotes/" + main_ref):
        sys.exit("overlap: 本機沒有 %s，先 fetch" % main_ref)
    mine = card_files(top, card_dir)
    if branch and has_ref(top, "refs/heads/" + branch):
        base = git(top, "merge-base", "refs/heads/" + branch, main_ref).strip()
        mine |= {n for n in git(top, "diff", "--name-only", base, "refs/heads/" + branch).split("\n") if n}
        log_args = ["%s..%s" % (base, main_ref)]
    else:
        m = CREATED.search(priority.read_text(os.path.join(card_dir, ".openspec.yaml")))
        if not m:
            sys.exit("overlap: %s 沒有本機分支，.openspec.yaml 也沒有 created: <YYYY-MM-DD>，不知道從哪裡起算" % slug)
        log_args = ["--since=%sT00:00:00" % m.group(1), main_ref]
    if not mine:
        print("overlap: %s 沒有可比的檔案（tasks.md／inbox.md 沒寫到 repo 裡的檔案，分支也沒改檔）" % slug, file=sys.stderr)
        return []
    deps = dep_markers(top, slug)
    lines = []
    for sha, subject, files in main_commits(top, log_args):
        shared = sorted(files & mine)
        if shared and not any(m in subject for m in deps):
            lines.append("%s\t%s\t%s" % (sha, subject, ",".join(shared)))
    return lines


def main() -> None:
    args = sys.argv[1:]
    if len(args) != 4:
        sys.exit("用法：overlap.py <top> <slug> <remote>/main <分支>")
    for line in overlap(*args):
        print(line)


if __name__ == "__main__":
    main()
