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
# opsx merge-card 記的「你 已決定 併進：<repo>/<卡>」是併卡紀錄，不是裁示
MERGED = "併進："
# 路徑、commit hash 與題號說的不是內容：邏輯表每次重建，同一個 R 編號就換一件事
NOISE = re.compile(r"[0-9A-Za-z_.-]*/[0-9A-Za-z_./-]*|(?<![0-9A-Za-z])[0-9a-f]{7,40}(?![0-9A-Za-z])|(?<![0-9A-Za-z_])[RDF][0-9]+(?:\.[0-9]+)?(?![0-9A-Za-z_])")
WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]{2,}")
CJK = re.compile(r"[一-鿿]+")
ITEM = re.compile(r"^\s*[0-9]+\.\s")
ASKING = re.compile(r"^還需要你答\s*[:：]")
QUESTION = re.compile(r"^問題\s*[:：]")
# gate 段落裡不是題目內容的欄位行
CONTROL = re.compile(r"^(type|status|opened_at|answered_at|answer|寫回|判斷|needs|by|waits-on|action|blocks-from):")
# 逐列題目在下一個 gate 欄位行結束；題目底下沒縮排的「A：照舊」不是欄位
FIELD = re.compile(r"^(問題|已確認|選項|建議|證據|風險|預設)\s*[:：]")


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


def user_rulings(tsv_text, skip_gates, label=""):
    """decisions.tsv 裡使用者自己的列，回 [(行號, 時間, 誰欄, 原文, 來源標籤)]。協調者寫的列即使自稱「使用者…」也不算；答 skip_gates 裡 gate 的列不算。"""
    out = []
    for n, line in enumerate(tsv_text.split("\n"), 1):
        r = line.split("\t")
        if len(r) < 4 or r[1] != USER_WHO or r[2] != "已決定" or any(m in r[3] for m in NOT_RULING) or r[3].startswith(MERGED):
            continue
        if len(r) > 4 and r[4].strip() in skip_gates:
            continue
        out.append((n, r[0], r[1], r[3], label))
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
    """要附的裁示，照 rulings 的順序（早到晚）排：[(裁示, [被它覆蓋的裁示])]。
    逐題取共同詞至少 MIN_SHARED 的前 PER_ITEM 筆；這一題也對到的較晚裁示裡有同主題（共同詞至少 MIN_SHARED，隔著中間那筆相連也算）的，換成最晚那筆。"""
    toks = [tokens(r[3]) for r in rulings]
    picked = {}
    for item in gate_items(section):
        t = tokens(item)
        matched = [i for i in range(len(rulings)) if len(t & toks[i]) >= MIN_SHARED]
        for i in sorted(matched, key=lambda i: (-len(t & toks[i]), i))[:PER_ITEM]:
            topic = [i]
            for x in matched:
                if x > i and any(len(toks[x] & toks[y]) >= MIN_SHARED for y in topic):
                    topic.append(x)
            picked.setdefault(topic[-1], set()).update(topic[:-1])
    return [(rulings[i], [rulings[c] for c in sorted(covered)]) for i, covered in sorted(picked.items())]


def where(ruling):
    return "%s第 %d 行" % (ruling[4], ruling[0])


def render(attached):
    """附註：「<來源標籤>第 N 行 <時間> <誰欄>：<原文>（覆蓋<來源標籤>第 M 行）」，多筆以「；」接起。"""
    parts = []
    for r, covered in attached:
        note = "（覆蓋%s）" % "、".join(where(c) for c in covered) if covered else ""
        parts.append("%s %s %s：%s%s" % (where(r), r[1], r[2], r[3], note))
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
    rulings = []
    for label, d in sources:
        skip = run_gate_ids(read(os.path.join(d, "gates.md"))) | ({gate_id} if d == gate_dir else set())
        rulings += user_rulings(read(os.path.join(d, "decisions.tsv")), skip, label)
    # shortcut: 時間照字串比，各份都由 opsx log 寫成同一個時區；哪天有別的時區寫入再改成解析後比
    return render(attach(section, sorted(rulings, key=lambda r: r[1])))


# ruling: 的原文太短時（一兩個字）到處都對得到，不算證據
MIN_QUOTE = 8
# inbox.md 裡把決定記在使用者名下的句子（grill 認裁示的同一組寫法）；沒有標記的說明與 frontmatter 欄位不是裁示
MARKED = re.compile(r"使用者裁示|使用者規則|使用者\s*[0-9]{1,4}[-/.][0-9]{1,2}(?:[-/.][0-9]{1,2})?\s*定")


def shells(card_dir):
    """主殼加每個子殼目錄：子殼的 opsx answer --sub 寫在子殼自己的 decisions.tsv。"""
    subs = os.path.join(card_dir, "subs")
    names = sorted(os.listdir(subs)) if os.path.isdir(subs) else []
    return [("", card_dir)] + [(n, os.path.join(subs, n)) for n in names if os.path.isdir(os.path.join(subs, n))]


def inbox_rulings(text):
    """inbox.md 在 frontmatter 以外、帶裁示標記的行。"""
    lines = text.split("\n")
    if lines and lines[0].strip() == "---":
        end = next((i for i in range(1, len(lines)) if lines[i].strip() == "---"), len(lines) - 1)
        lines = lines[end + 1:]
    return [line for line in lines if MARKED.search(line)]


def whole_rulings(line):
    """inbox.md 一行帶標記的裁示算得上「整句」的寫法：整行去掉清單符號、標記起到行尾、標記後第一個冒號之後到行尾（D29）。"""
    m = MARKED.search(line)
    out = {line.strip().lstrip("-*>+ \t").strip(), line[m.start():].strip()}
    colon = re.search(r"[:：]", line[m.end():])
    if colon:
        out.add(line[m.end() + colon.end():].strip())
    return out


def gate_field(section, name):
    """gate 段落裡第一行 `<name>:` 的值，沒有回空字串。"""
    m = re.search(r"(?m)^%s\s*[:：][ \t]*(.*?)[ \t\r]*$" % re.escape(name), section)
    return m.group(1) if m else ""


def backed(gates_path, gate_id):
    """gates_path 裡 gate_id 那段引述裁示 gate 的 ruling: 原文，是否一字不差出現在它的問題行，
    而且等於卡 inbox.md 某行帶標記裁示的整句（whole_rulings），或主殼與子殼 decisions.tsv 裡 user_rulings 收的列的整欄文字；
    只引裁示的一段不算。specs/ruling-gate-drive（D22、D25、D29）。"""
    same = [part for part in re.split(r"(?m)^(?=## )", read(gates_path))
            if part.startswith("## ") and part.split("\n", 1)[0][3:].strip() == gate_id]
    if len(same) != 1:   # 同標題兩段以上分不出是哪一段，全部照算（D32）
        return False
    section = same[0]
    quote = gate_field(section, "ruling").strip()
    if len(quote) < MIN_QUOTE or quote not in gate_field(section, "問題"):
        return False
    card = os.path.dirname(os.path.abspath(gates_path))
    if os.path.basename(os.path.dirname(card)) == "subs":
        card = os.path.dirname(os.path.dirname(card))
    if any(quote in whole_rulings(line) for line in inbox_rulings(read(os.path.join(card, "inbox.md")))):
        return True
    for _, d in shells(card):
        skip = run_gate_ids(read(os.path.join(d, "gates.md")))
        if any(quote == r[3].strip() for r in user_rulings(read(os.path.join(d, "decisions.tsv")), skip)):
            return True
    return False


def carry(card_dir, slug):
    """opsx merge-card 要搬到目標卡的列：來源主殼與子殼 decisions.tsv 裡 user_rulings 收的原列，照原順序（主殼先）。
    第 5 欄的 gate id 改成「<來源卡>:<id>」（子殼的是「<來源卡>--<子>:<id>」），不跟目標卡自己的 gate 撞名；
    已經帶來源卡名的（一路併過來的）不再加。specs/user-ruling-integrity（D24）。"""
    out = []
    for sub, d in shells(card_dir):
        text = read(os.path.join(d, "decisions.tsv"))
        keep = {r[0] for r in user_rulings(text, run_gate_ids(read(os.path.join(d, "gates.md"))))}
        src = "%s--%s" % (slug, sub) if sub else slug
        for n, line in enumerate(text.split("\n"), 1):
            if n not in keep:
                continue
            r = line.split("\t")
            if len(r) > 4 and r[4].strip() and ":" not in r[4]:
                r[4] = "%s:%s" % (src, r[4].strip())
            out.append("\t".join(r))
    return out


if __name__ == "__main__":
    import sys
    # rulings.py backed <gates.md> <gate id>…：印對得到證據的個數；stage.sh 的 drive 與 Stop hook 計數用
    # rulings.py carry <卡目錄> <卡名>：印 merge-card 要搬的列
    if len(sys.argv) >= 3 and sys.argv[1] == "backed":
        print(sum(backed(sys.argv[2], g) for g in sys.argv[3:]))
    elif len(sys.argv) == 4 and sys.argv[1] == "carry":
        for row in carry(sys.argv[2], sys.argv[3]):
            print(row)
    else:
        sys.exit("用法：rulings.py backed <gates.md> <gate id>… | rulings.py carry <卡目錄> <卡名>")
