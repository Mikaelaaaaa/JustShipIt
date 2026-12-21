"""一張卡開發了沒：分支有沒有自己的程式 commit。opsx new、opsx candidates、opsx merge-card 共用。specs/card-folding。

不看 tasks.md：propose 完、還沒寫程式的卡也是未開發。openspec/ 不進 git，所以分支上的每個 commit 都算程式。
"""
from __future__ import annotations

import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import chain  # noqa: E402


def git(top: str, *args: str) -> str:
    p = subprocess.run(["git", "-C", top, *args], capture_output=True, text=True)
    if p.returncode != 0:
        raise ValueError("git %s 失敗：%s" % (" ".join(args), p.stderr.strip()))
    return p.stdout


def plan_of(top: str) -> tuple:
    """(features, prs)；沒有 workplan 是兩個空清單。"""
    path = os.path.join(top, "openspec", "workplan.yaml")
    features = (chain.load_workplan(path).get("features") or []) if os.path.exists(path) else []
    return features, [pr for f in features for pr in f.get("prs") or []]


def own_commits(top: str, prs: list, slug: str) -> int:
    """卡的分支上不在 main 的 commit 數，merge commit 不算（只合過 main 的分支還沒開發）。
    分支是 workplan 記的那條，加上 */<卡>/* 與子 change 的 */<卡>--<子>/*，本機與 remote 都看。"""
    pr = chain.find_pr(prs, slug)
    names = ["*/" + slug + "/*", "*/" + slug + "--*/*"] + ([pr["branch"]] if pr is not None and pr.get("branch") else [])
    refs = git(top, "for-each-ref", "--format=%(refname)", *["refs/heads/" + n for n in names], *["refs/remotes/*/" + n for n in names]).split()
    if not refs:
        return 0
    mains = git(top, "for-each-ref", "--format=%(refname)", "refs/heads/main", "refs/remotes/*/main").split()
    if not mains:
        raise ValueError("%s 沒有 main，看不出 %s 的分支有沒有自己的 commit" % (top, slug))
    return int(git(top, "rev-list", "--count", "--no-merges", *refs, "--not", *mains))
