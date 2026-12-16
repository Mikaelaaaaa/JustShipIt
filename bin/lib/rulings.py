"""交協調者判斷的 gate 要附的使用者裁示：同卡 decisions.tsv 裡與 gate 內容重疊的列，同主題較晚的覆蓋較早的。
specs/gate-user-rulings。coordinate 呼叫 for_gate；其餘是純函式。
"""
import os
import re

# 每一列 gate 最多附幾筆、至少幾個共同詞才算重疊；兩個數字是在 k-r1-followups 的 19 題 gate 上量出來的
PER_ITEM = 3
MIN_SHARED = 4
USER_WHO = "你"
# 不帶 --by 的 opsx answer 都記成「你」：代跑結果是協調者回貼的指令輸出，其餘是協調者照裁示或規則答的轉述。
# 多列 gate 的答案以「1C 2C」開頭，所以標記出現在哪都算
NOT_RULING = ("代跑結果", "依使用者裁示：", "使用者既定規則")
# 路徑、commit hash 與題號說的不是內容：邏輯表每次重建，同一個 R 編號就換一件事
NOISE = re.compile(r"\S*/\S*|(?<![0-9A-Za-z])[0-9a-f]{7,40}(?![0-9A-Za-z])|(?<![0-9A-Za-z_])[RDF][0-9]+(?:\.[0-9]+)?(?![0-9A-Za-z_])")
WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]{2,}")
CJK = re.compile(r"[一-鿿]+")
ITEM = re.compile(r"^\s*[0-9]+\.\s")
ASKING = re.compile(r"^還需要你答\s*[:：]")
QUESTION = re.compile(r"^問題\s*[:：]")
# gate 段落裡不是題目內容的欄位行
CONTROL = re.compile(r"^(type|status|opened_at|answered_at|answer|寫回|判斷|needs|by|waits-on|action|blocks-from):")
# 逐列題目在下一個欄位行結束（「建議:」「風險:」這類）
FIELD = re.compile(r"^[^\s:：]{1,8}[:：]")


def tokens(text):
    """英數識別字（小寫）加中文相鄰兩字。"""
    text = NOISE.sub(" ", text)
    out = {w.lower() for w in WORD.findall(text)}
    for run in CJK.findall(text):
        out.update(run[i:i + 2] for i in range(len(run) - 1))
    return out


def run_gate_ids(gates_text):
    """gates.md 裡代跑的 gate（needs: run 或 by: coordinator）：它們的答案是指令輸出，不是裁示。"""
    ids = set()
    for part in re.split(r"(?m)^(?=## )", gates_text):
        if part.startswith("## ") and re.search(r"(?m)^(needs: run|by: coordinator)\s*$", part):
            ids.add(part.split("\n", 1)[0][3:].strip())
    return ids


def user_rulings(tsv_text, skip_gates):
    """decisions.tsv 裡使用者自己的列，回 [(行號, 時間, 誰欄, 原文)]。協調者寫的列即使自稱「使用者…」也不算；答 skip_gates 裡 gate 的列不算。"""
    out = []
    for n, line in enumerate(tsv_text.split("\n"), 1):
        r = line.split("\t")
        if len(r) < 4 or r[1] != USER_WHO or r[2] != "已決定" or any(m in r[3] for m in NOT_RULING):
            continue
        if len(r) > 4 and r[4].strip() in skip_gates:
            continue
        out.append((n, r[0], r[1], r[3]))
    return out


def gate_items(section):
    """gate 段落裡要比對的題目：問題一題，加上「還需要你答：」底下每個「1. 」編號列各一題；沒有這種編號列就整段（去掉欄位控制行）一題。"""
    lines = [line for line in section.split("\n")[1:] if not CONTROL.match(line)]
    items, cur, asking = [], None, False
    for line in lines:
        if ASKING.match(line):
            asking, cur = True, None
        elif FIELD.match(line):
            asking, cur = False, None
        elif asking and ITEM.match(line):
            cur = [line]
            items.append(cur)
        elif cur is not None:
            cur.append(line)
    if not items:
        return ["\n".join(lines)]
    return [line for line in lines if QUESTION.match(line)] + ["\n".join(i) for i in items]


def attach(section, rulings):
    """要附的裁示，照行號排：[((行號, 時間, 誰欄, 原文), [被它覆蓋的行號])]。
    逐題取共同詞至少 MIN_SHARED 的前 PER_ITEM 筆；這一題也對到的較晚裁示裡有同主題（共同詞至少 MIN_SHARED）的，換成最晚那筆。"""
    toks = {r[0]: tokens(r[3]) for r in rulings}
    picked = {}
    for item in gate_items(section):
        t = tokens(item)
        matched = [r for r in rulings if len(t & toks[r[0]]) >= MIN_SHARED]
        scored = sorted(((len(t & toks[r[0]]), -r[0], r) for r in matched), reverse=True)
        for _, _, r in scored[:PER_ITEM]:
            later = [x for x in matched if x[0] > r[0] and len(toks[r[0]] & toks[x[0]]) >= MIN_SHARED]
            keep = later[-1] if later else r
            covered = picked.setdefault(keep[0], (keep, set()))[1]
            if keep is not r:
                covered.add(r[0])
    return [(r, sorted(covered)) for _, (r, covered) in sorted(picked.items())]


def render(label, attached):
    """一個來源的附註：「<label>第 N 行 <時間> <誰欄>：<原文>（覆蓋第 M 行）」，多筆以「；」接起。"""
    parts = []
    for (n, at, who, text), covered in attached:
        note = "（覆蓋第 %s 行）" % "、".join(str(c) for c in covered) if covered else ""
        parts.append("%s第 %d 行 %s %s：%s%s" % (label, n, at, who, text, note))
    return "；".join(parts)


def read(path):
    """檔案內容；不存在回空字串。讀不了（OSError、UnicodeDecodeError）照樣丟出，由呼叫端註明讀不到。"""
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        return ""


def for_gate(sources, gate_dir, gate_id):
    """gate_dir/gates.md 裡 gate_id 那題要附的使用者裁示，回附註文字（沒有就空字串）。
    sources 是 [(label, 卡目錄)]：每個目錄讀自己的 decisions.tsv，代跑題的 id 從同一個目錄的 gates.md 取。"""
    section = None
    for part in re.split(r"(?m)^(?=## )", read(os.path.join(gate_dir, "gates.md"))):
        if part.split("\n", 1)[0][3:].strip() == gate_id and part.startswith("## "):
            section = part
    if section is None:
        return ""
    notes = []
    for label, d in sources:
        skip = run_gate_ids(read(os.path.join(d, "gates.md"))) | ({gate_id} if d == gate_dir else set())
        note = render(label, attach(section, user_rulings(read(os.path.join(d, "decisions.tsv")), skip)))
        if note:
            notes.append(note)
    return "；".join(notes)
