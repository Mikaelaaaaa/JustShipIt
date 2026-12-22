"""gate 點名的規格段落：一次性協調者的 prompt 直接帶原文，不用它自己 Read。
點名有三種寫法：「段名」、段落編號（標題開頭的 F2-4 這種）、檔名加行號（spec-F12.r175:470）。
沒點名或點名的段太大時只給目錄（標題與行號範圍），讓它只讀需要的那段。
規則：openspec/changes/coordinator-channel-down-visible/specs/coordinator-one-shot/spec.md「規格段落放進 prompt」
"""
import os
import re
from dataclasses import dataclass

# 一題最多帶幾個字的規格原文
MAX_CHARS = 8000
HEADING = re.compile(r"^(#{1,6})\s+(.+?)\s*$")
FENCE = re.compile(r"^\s*(```|~~~)")
NUMBER = re.compile(r"^([A-Za-z]+\d[\w.-]*)\s+(.+)$")
# 只從檔名字元串的開頭試：從每個字元起試一次，遇到很長又沒有冒號的字串會是平方時間
LINE_REF = re.compile(r"(?<![\w./-])([\w./-]+)\s?:(\d+)(?:-(\d+))?")


@dataclass(frozen=True)
class Section:
    """start、end 是 1 起算的行號，含頭含尾；end 到下一個同級或更高級標題的前一行。"""
    level: int
    title: str
    start: int
    end: int

    def inside(self, other):
        return self != other and other.start <= self.start and self.end <= other.end


def sections(lines):
    heads, fenced = [], False
    for n, line in enumerate(lines, 1):
        if FENCE.match(line):
            fenced = not fenced
        m = None if fenced else HEADING.match(line)
        if m:
            heads.append((len(m.group(1)), m.group(2), n))
    return [Section(level, title, start, next((s - 1 for lv, _, s in heads[i + 1:] if lv <= level), len(lines)))
            for i, (level, title, start) in enumerate(heads)]


def cites(token, path):
    """gate 寫的檔名指的是不是 path：可以少寫目錄、.md 與檔名後段的版本字樣。"""
    token = token.removesuffix(".md")
    tail = "/".join(path.split("/")[-(token.count("/") + 1):]).removesuffix(".md")
    return tail == token or tail.startswith(token + ".")


def number_cited(number, gate_text, path):
    """編號前面緊接「規格」或指到 path 的檔名才算點名；單獨的編號（例如「照 design D1」裡的 D1）會誤帶段落（D37）。"""
    for m in re.finditer(r"(?<![\w-])%s(?![\w-])" % re.escape(number), gate_text):
        before = gate_text[:m.start()].rstrip()
        token = re.split(r"[\s「」（）()，、：:]", before)[-1] if before else ""
        if before.endswith("規格") or (token and cites(token, path)):
            return True
    return False


def named(gate_text, path, secs):
    """gate 點名的段落，照檔案順序；已經包在另一個點名段落裡的不重複列。"""
    cited = set()
    for token, a, b in LINE_REF.findall(gate_text):
        if cites(token, path):
            first, last = int(a), int(b or a)
            # 行號歸最內層的標題：它自己的標題到下一個標題之前
            cited |= {s for s, nxt in zip(secs, secs[1:] + [None]) if s.start <= last and (nxt is None or first < nxt.start)}
    hit = []
    for s in secs:
        m = NUMBER.match(s.title)
        names = {s.title, m.group(2)} if m else {s.title}
        if (s in cited or any("「%s」" % name in gate_text for name in names)
                or (m and number_cited(m.group(1), gate_text, path))):
            hit.append(s)
    return [s for s in hit if not any(s.inside(o) for o in hit)]


def in_repo(top, rel):
    """coordinate 在沙盒外讀檔，spec: 只收 repo 底下的相對路徑：絕對路徑、..、指到 repo 外的 symlink 都不收。"""
    if not rel or rel.startswith(("/", "~")) or ".." in rel.split("/"):
        return False
    root = os.path.realpath(top)
    return os.path.commonpath([root, os.path.realpath(os.path.join(top, rel))]) == root


def spec_files(top, spec):
    """spec: 的值是逗號分隔的檔案或目錄。回 [(相對路徑, 是不是從目錄展開的)]；repo 外的值不展開，for_gate 當讀不到。"""
    out = []
    for rel in (p.strip() for p in spec.split(",")):
        if in_repo(top, rel) and os.path.isdir(os.path.join(top, rel)):
            out += [(os.path.join(rel, n), True) for n in sorted(os.listdir(os.path.join(top, rel))) if n.endswith(".md")]
        elif rel:
            out.append((rel, False))
    return out


def toc(secs):
    return ["- 第 %d–%d 行 %s %s" % (s.start, s.end, "#" * s.level, s.title) for s in secs]


def for_gate(top, spec, gate_text):
    """這題 prompt 裡的規格部分，一行一個元素。"""
    texts, index, left = [], [], MAX_CHARS
    fallback = []
    for rel, from_dir in spec_files(top, spec):
        path = os.path.join(top, rel)
        if not in_repo(top, rel):
            texts.append("規格 %s 讀不到：不在 repo 底下" % rel)
            continue
        try:
            with open(path, encoding="utf-8") as f:
                lines = f.read().splitlines()
        except (OSError, UnicodeDecodeError) as e:
            texts.append("規格 %s 讀不到：%s" % (rel, e))
            continue
        secs = sections(lines)
        hit = named(gate_text, path, secs)
        for s in hit:
            body = "\n".join(lines[s.start - 1:s.end])
            if len(body) <= left:
                left -= len(body)
                texts += ["<規格段落 %s 第 %d–%d 行>" % (rel, s.start, s.end), body, "</規格段落>"]
            else:
                index += ["規格目錄 %s（點名的段太大，用 Read 的 offset、limit 只讀需要的部分）：" % path] + toc([s] + [x for x in secs if x.inside(s)])
        if not hit:
            # 目錄底下可能有幾十份，只列路徑；逐份列標題會比規格本身還長
            fallback += ["規格目錄 %s%s" % (path, "" if from_dir else "（gate 沒點名段落，用 Read 的 offset、limit 只讀需要的部分）：")] + ([] if from_dir else toc(secs))
    return texts + index + ([] if any(t.startswith("<規格段落") for t in texts) or index else fallback)
