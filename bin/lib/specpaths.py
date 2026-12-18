"""卡的 spec: 展開成要讀的規格檔，一行一個絕對路徑。specs/spec-field-carry「spec 可以寫 glob 並取最新的版本」。

用法：
    $OPSX_PY -I specpaths.py <repo 根> <spec 欄的值，逗號分隔，相對於 repo 根>
        有一項讀不到就什麼都不印，路徑寫到 stderr，退出 1。

含 * 的值與目錄取每份文件最新的版本；直接寫檔名的照寫的讀，不換版本。規格匯出檔的檔名都是 spec-*.md，其他檔不算。
"""
from __future__ import annotations

import glob
import os
import re
import sys

# spec-<章節>.r<rev>[.<YYYYMMDD-HHMM>].md；時間是固定寬度，照字串比就是先後
VERSIONED = re.compile(r"^(spec-.+?)\.r(\d+)(?:\.(\d{8}-\d{4}))?\.md$")
EXPORT = re.compile(r"^spec-.*\.md$")


def latest(paths: list) -> list:
    """同一個目錄的同一份文件只留 rev 最大的，rev 相同留匯出時間最新的；檔名沒有 rev 的全部留。"""
    newest, keep = {}, []
    for p in paths:
        m = VERSIONED.match(os.path.basename(p))
        if m is None:
            keep.append(p)
            continue
        doc, rank = (os.path.dirname(p), m.group(1)), (int(m.group(2)), m.group(3) or "", p)
        newest[doc] = max(newest.get(doc, rank), rank)
    return sorted(keep + [rank[2] for rank in newest.values()])


def expand(top: str, value: str) -> list:
    path = os.path.normpath(os.path.join(top, value))
    if "*" in value:
        # 只有 * 是萬用字元：路徑裡的 [ 與 ? 照字面
        found = glob.glob(re.sub(r"([\[?])", r"[\1]", path))
    elif os.path.isdir(path):
        found = glob.glob(os.path.join(glob.escape(path), "spec-*.md"))
    else:
        found = [path]
    found = [p for p in found if EXPORT.match(os.path.basename(p)) and os.path.isfile(p) and os.access(p, os.R_OK)]
    return latest(found)


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit("用法：specpaths.py <repo 根> <spec 欄的值>")
    out, missing = [], []
    for value in (v.strip() for v in sys.argv[2].split(",")):
        if not value:
            continue
        got = expand(sys.argv[1], value)
        out += got
        if not got:
            missing.append(value)
    if missing:
        sys.exit("\n".join(missing))
    for p in dict.fromkeys(out):
        print(p)


if __name__ == "__main__":
    main()
