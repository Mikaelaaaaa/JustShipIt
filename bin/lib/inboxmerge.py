"""目標卡 inbox.md 的 `## 併入：<時間> <來源>` 段：opsx merge-card（cardmerge.py）追加、opsx split-out 拆回獨立的卡。

用法：
    $OPSX_PY -I inboxmerge.py card <卡目錄> <id>
        印那一段拆回獨立卡時的 inbox.md（舊卡上的一行形狀跟 opsx new 寫的同形，縮排形狀還原來源整份內文）。找不到退出 2。
    $OPSX_PY -I inboxmerge.py remove <卡目錄> <id>
        刪掉那一段，其餘位元組不動。找不到退出 2。
    $OPSX_PY -I inboxmerge.py ids <卡目錄>
        一行印一個這張卡現有的併入 id（opsx drop 用來拒絕還有併入項目的卡）。有讀不懂的併入段時不印、退出 1。
    $OPSX_PY -I inboxmerge.py split-out <卡目錄> <id> <repo 根>
        同一個卡鎖內讀那一段、算好拆掉後的目標全文（照 `- carried:` 撤回目標 frontmatter、用其餘帶 frontmatter 的段照 carry 規則補回這次撤掉的部分
        並記進它們的 `- carried:`、刪「- 併進」證據行、刪那一段）、用 common.sh 的 new_shell 建殼、一次寫回目標；印新殼 slug。
        人改過沒撤的鍵在 stderr 印一行。找不到那段退出 2；段或 `- carried:` 格式不對、算好的目標不合格退出 1；兩者都不建殼。
    $OPSX_PY -I inboxmerge.py write-back <卡目錄> <kind> <impact> <evidence>
        opsx new 寫回自己的卡時，把這些事實照 merge-card 的規則併進卡的 frontmatter，並從其他併入段的 - carried: 拿掉，之後 split-out 不撤它們。
        卡的事實欄位不合格、併完不合格或寫不進去時退出 1，什麼都不寫。
    $OPSX_PY -I inboxmerge.py drop <卡目錄> <理由> -- <歸檔指令…>
        卡鎖內重查併入段（有就退出 1）、寫 outcome: declined 與 ## 捨棄理由、跑歸檔指令，鎖到指令結束才放。
        指令跑完卡目錄還在時，.openspec.yaml、inbox.md、decisions.tsv 還原成開始前的內容，退出 3；卡目錄不在就算已歸檔，退出 0。
兩個 agent 可能同時併進同一張卡：鎖在卡目錄上（inbox.md 會被原子替換換掉 inode，鎖它本身擋不住），鎖內重讀再改。
一段併入從標題到下一個 `## ` 或檔尾為止。specs/card-auto-merge「同檔案併入」「拆出來」。
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cardtasks  # noqa: E402
import priority  # noqa: E402
import safefile  # noqa: E402
import workplanwrite  # noqa: E402

# ## 後零格或多格空白都算段開頭，### 是別的層級
HEAD = re.compile(r"^##(?!#)")
FRONTMATTER = re.compile(r"\A---\n(.*?\n)---\n", re.S)
# 手打的變體標題（半形冒號、︰、沒冒號、## 後零格或多格空白）也算併入段，標題形狀交給 MERGED_HEAD 判格式錯，drop 才不會把它當成沒有併入段而歸檔
MERGED = re.compile(r"^##\s*併入")
MERGED_HEAD = re.compile(r"^## 併入：(\S+) (\S+)\s*$")
ID_LINE = re.compile(r"^- id: (\S+)\s*$")
# waiting：併之前依賴這張卡、併的時候改掉的名字，split-out 拆出去時列給人看
FIELD = re.compile(r"^- (id|kind_of_work|evidence|type|area|carried|waiting): (.*)$")
DATE = re.compile(r"^\d{4}-\d{2}-\d{2}")
INDENT = "  "
SUMMARY_HEAD = re.compile(r"^## 一句話\s*$")   # 跟 collect.sh 讀一般卡一句話的規則一樣容許尾端空白
ATTACH_HEAD = re.compile(r"^## 附件\s*$")
# 跟 str.splitlines(keepends=True) 一樣保留行尾，但只認 \n：U+2028、U+0085、\x0c 是行內字元，寫入端照收
LINE = re.compile(r"[^\n]*\n|[^\n]+\Z")
PRIORITY_KEYS = ("priority", "priority_reason", "priority_auto")
CARRIED_KEYS = ("kind_of_work",) + PRIORITY_KEYS
# 一行裡的清單欄對到 (拆開用的分隔字, 寫回用的)；併入時取聯集，- carried: 記加了哪幾個
LIST_KEYS = {"impact": (",", ", "), "evidence": (" ; ", " ; "), "spec": (",", ", ")}


SPLIT_INTO = re.compile(r"^split_into:\s*(.*?)\s*(#.*)?$")
SPLIT_EMPTY = re.compile(r"^(\[ *\]|\"\"|''|~|null)?$")


class SectionNotFound(LookupError):
    pass


def split_into(text: str) -> str:
    """frontmatter 的 split_into 值，空值算沒有；判斷跟 stage.sh 的 st_split_into 一致。"""
    lines = text.split("\n")
    if not lines or not lines[0].startswith("---"):
        return ""
    for line in lines[1:]:
        if line.startswith("---"):
            return ""
        m = SPLIT_INTO.match(line.rstrip("\r"))
        if m:
            return "" if SPLIT_EMPTY.match(m.group(1)) else m.group(1)
    return ""


def merged_ids(text: str) -> set:
    ids, inside = set(), False
    for line in text.split("\n"):
        if HEAD.match(line):
            inside = bool(MERGED.match(line))
            continue
        m = ID_LINE.match(line) if inside else None
        if m:
            ids.add(m.group(1))
    return ids


def free_id(base: str, taken: set) -> str:
    if base not in taken:
        return base
    n = 2
    while "%s-%d" % (base, n) in taken:
        n += 1
    return "%s-%d" % (base, n)


def section(mid: str, when: str, source: str, kind: str, evidence: str, kind_type: str, text: str) -> str:
    lines = ["## 併入：%s %s" % (when, source), "", "- id: " + mid, "- kind_of_work: " + kind]
    if evidence:
        lines.append("- evidence: " + evidence)
    lines += ["- type: " + kind_type, "", text, ""]
    return "\n".join(lines)


def padded(text: str) -> str:
    """檔尾補到有一個空行，下一段標題才不會黏著前一段。"""
    if text and not text.endswith("\n"):
        text += "\n"
    return text if not text or text.endswith("\n\n") else text + "\n"


def with_section(cur: str, base: str, when: str, source: str, kind: str, evidence: str, kind_type: str, text: str) -> tuple:
    """cur 尾端加一段併入，回 (新全文, 這段的 id)；id 已被用掉就依序加 -2、-3。"""
    mid = free_id(base, merged_ids(cur))
    return padded(cur) + section(mid, when, source, kind, evidence, kind_type, text), mid


def merged_in(cur: str, source: str, source_slug: str, when: str, target_slug: str, where: str) -> tuple:
    """來源卡整份 inbox（source，frontmatter、一句話、證據）以 ## 併入： 段併進目標全文 cur，回 (新全文, 這段的 id)。
    每行縮排兩格，標題與欄位樣式的行就切不斷這一段、也不會多出假 id；frontmatter 一起存，拆回時 impact、priority、spec 這些欄位不會掉。
    來源的事實欄位照 merged_updates 併進目標 frontmatter，改了什麼以 `- carried:` 記進這段（split-out 照它撤回）：{"impact": [加的值],
    "evidence": [加的片段], "spec": [加的路徑], "set": {單值鍵: 寫入值}, "before": {單值鍵: 改前的值，沒有是 null}}，沒改的鍵不寫，什麼都沒改是 {}。
    來源沒有事實（planned、沒有 impact、evidence、spec、priority 覆寫）就不解析目標，目標 frontmatter 一個位元組都不動。
    shortcut: 有效等級不看 workplan 的 milestone 位置，覆寫可能壓過目標因 milestone 得到的較高等級；併卡的來源與目標都在收件匣時沒差，到進了 workplan 的卡才要升級成用 priority.levels(top)"""
    fm, _ = priority.frontmatter(source)
    s = facts(source_slug, source)
    indented = "\n".join((INDENT + x) if x else x for x in source.strip("\n").split("\n"))
    new, mid = with_section(cur, source_slug, when, fm.get("source") or "me", s["kind"], s["evidence"], fm.get("type") or "待定", indented)
    if s["kind"] == "planned" and not (s["impact"] or s["evidence"] or s["priority"] or s["spec"]):
        return with_carried(new, mid, {}), mid
    t = facts(target_slug, cur)
    updates = merged_updates(t, s, source_slug)
    return with_carried(rewrite_frontmatter(new, updates, where), mid, record_of(t, s, updates, priority.frontmatter(cur)[0])), mid


def moved_in(cur: str, block: str, mid: str) -> tuple:
    """別張卡的一段併入（block，原文）原樣接到 cur 尾端，回 (新全文, 這段的 id)；cur 已有同一個 id 就換成加 -2 的。"""
    new = free_id(mid, merged_ids(cur))
    return padded(cur) + re.sub(r"(?m)^- id: \S+[ \t]*$", "- id: " + new, block, count=1), new


def find(text: str, mid: str) -> tuple:
    """含 `- id: <mid>` 的併入段，回傳 (起始行, 結束行之後)，行號以 LINE 切行計。"""
    lines = LINE.findall(text)
    heads = [i for i, x in enumerate(lines) if HEAD.match(x)] + [len(lines)]
    hits = [(a, b) for a, b in zip(heads, heads[1:]) if MERGED.match(lines[a]) and mid in merged_ids("".join(lines[a:b]))]
    if not hits:
        raise SectionNotFound("找不到含 `- id: %s` 的 `## 併入：` 段" % mid)
    if len(hits) > 1:
        raise ValueError("有 %d 段併入的 id 都是 %s，分不出要拆哪一段" % (len(hits), mid))
    return hits[0]


def unindent(rest: list, mid: str) -> str:
    """merged_in 寫的內文（每個非空行縮排兩格）還原成來源 inbox 內文；段尾空行不算。"""
    while rest and rest[-1] == "":
        rest = rest[:-1]
    for x in rest:
        if x and not x.startswith(INDENT):
            raise ValueError("縮排的併入段有一行沒縮排兩格（id %s）：%s" % (mid, x))
    return "\n".join(x[len(INDENT):] for x in rest)


def summary(body: str, mid: str) -> str:
    """還原內文裡 `## 一句話` 段的第一個非空行，給看板那一列用；跟 collect.sh 的 one_liner 取法一樣。"""
    lines = body.split("\n")
    head = next((i for i, x in enumerate(lines) if SUMMARY_HEAD.match(x)), None)
    if head is None:
        raise ValueError("縮排的併入段沒有 ## 一句話（id %s）" % mid)
    for x in lines[head + 1:]:
        if HEAD.match(x):
            break
        if x.strip():
            return x.strip()
    raise ValueError("縮排的併入段 ## 一句話 是空的（id %s）" % mid)


def summary_check(text: str, source_slug: str) -> None:
    """opsx merge-card 收掉來源之前先驗來源併進去拆得回來：沒有 \\r（parse 不收），內文（去掉 frontmatter）沒有 `## 附件`（split-out 不拆），
    有 `## 一句話`，規則跟讀縮排段的 summary 一樣。"""
    if "\r" in text:
        raise ValueError("來源 %s 的 inbox.md 含 \\r，併進去拆不回來（併入段只認 \\n 換行）" % source_slug)
    body = FRONTMATTER.sub("", text, count=1)
    if any(ATTACH_HEAD.match(x) for x in body.split("\n")):
        raise ValueError("來源 %s 有 ## 附件，附件隨來源歸檔，併進去拆不回來" % source_slug)
    summary(body, source_slug)


def parse(block: list) -> dict:
    """一段併入的行（不含換行）拆成欄位；形狀不對就 raise 指出哪一行。
    欄位後空行接的第一行縮排兩格是 merged_in 寫的縮排形狀（多回一個 body：還原的來源內文），否則是 section 寫的一行形狀。"""
    for x in block:
        if "\r" in x:
            mid = next((m.group(1) for m in map(ID_LINE.match, block) if m), block[0])
            raise ValueError("併入段 %s 有一行含 \\r（寫入端不收 \\r，只認 \\n 換行）：%s" % (mid, x.replace("\r", "\\r")))
    if block[0].startswith("## 併入:"):
        raise ValueError("併入段標題的冒號是半形，請改成全形「## 併入：」：%s" % block[0])
    m = MERGED_HEAD.match(block[0])
    if not m:
        raise ValueError("併入段標題不是「## 併入：<時間> <來源>」：%s" % block[0])
    if not DATE.match(m.group(1)):
        raise ValueError("併入段標題的時間不是 ISO 日期開頭：%s" % m.group(1))
    out = {"when": m.group(1), "source": m.group(2)}
    if len(block) < 2 or block[1] != "":
        raise ValueError("併入段標題後要空一行：%s" % block[0])
    i = 2
    while i < len(block) and block[i] != "":
        f = FIELD.match(block[i])
        if not f:
            raise ValueError("併入段的欄位行看不懂：%s" % block[i])
        out[f.group(1)] = f.group(2)
        i += 1
    for key in ("id", "kind_of_work"):
        if key not in out:
            raise ValueError("併入段少了 - %s:（標題 %s）" % (key, block[0]))
    # 新段寫 - type:，舊段（自動併入看 area 的時期）寫 - area:
    if "type" not in out and "area" not in out:
        raise ValueError("併入段要有 - type: 或 - area:（標題 %s）" % block[0])
    rest = block[i + 1:]
    if rest and rest[0].startswith(INDENT):
        out["body"] = unindent(rest, out["id"])
        out["text"] = summary(out["body"], out["id"])
        return out
    if not rest or rest[0] == "" or any(x != "" for x in rest[1:]):
        raise ValueError("併入段欄位後要是空行加一行一句話（id %s）" % out["id"])
    out["text"] = rest[0]
    return out


def sections(text: str) -> list:
    """每段 `## 併入：` 依檔案順序回 (標題行, parse 的結果或它丟的 ValueError)；看板列項目、報格式錯誤用。"""
    lines = [x.rstrip("\n") for x in LINE.findall(text)]
    heads = [i for i, x in enumerate(lines) if HEAD.match(x)] + [len(lines)]
    out = []
    for a, b in zip(heads, heads[1:]):
        if not MERGED.match(lines[a]):
            continue
        try:
            got = parse(lines[a:b])
            got.pop("body", None)   # 看板只列一句話；一行形狀沒有 body
            got.pop("carried", None)   # 只給 split-out 撤回用；一行形狀與舊段沒有
            got.pop("waiting", None)   # 只給 split-out 提醒用
            out.append((lines[a], got))
        except ValueError as e:
            out.append((lines[a], e))
    return out


def card_body(fields: dict) -> str:
    # merge-card 連 frontmatter 存的段原樣拆回；之前寫的縮排段沒有 frontmatter，由欄位重建
    if "body" in fields and fields["body"].startswith("---"):
        return fields["body"] + "\n"
    kind_type = fields["type"] if "type" in fields else "待定"   # 舊段沒有 type
    lines = ["---", "type: " + kind_type, "source: " + fields["source"], "found: " + fields["when"][:10], "related:", "kind_of_work: " + fields["kind_of_work"]]
    if "evidence" in fields:
        lines.append("evidence: " + fields["evidence"])
    if "body" in fields:
        return "\n".join(lines + ["---", "", fields["body"], ""])
    lines += ["---", "", "## 一句話", "", fields["text"], "", "## 證據", "", ""]
    return "\n".join(lines)


def _card_unlocked(card_dir: str, mid: str) -> str:
    with open(os.path.join(card_dir, "inbox.md"), encoding="utf-8", newline="") as f:
        cur = f.read()
    start, end = find(cur, mid)
    fields = parse([x.rstrip("\n") for x in LINE.findall(cur)[start:end]])
    # 附件跟來源卡一起歸檔了，新殼帶不回來；拆出來連結會斷，所以不拆
    # 跟 summary_check 一樣只看去掉 frontmatter 的內文：frontmatter 裡的 `## 附件` 是 YAML 註解
    if "body" in fields and any(ATTACH_HEAD.match(x) for x in FRONTMATTER.sub("", fields["body"], count=1).split("\n")):
        raise ValueError("縮排的併入段有 ## 附件（id %s），附件隨來源卡歸檔在 %s/archive/*-%s/attachments/，拆出帶不回來，請手動處理"
                         % (mid, os.path.dirname(os.path.abspath(card_dir)), mid))
    return card_body(fields)


def card(card_dir: str, mid: str) -> str:
    with safefile.CardLock(card_dir):
        return _card_unlocked(card_dir, mid)


def _remove_unlocked(card_dir: str, mid: str) -> None:
    inbox = os.path.join(card_dir, "inbox.md")
    with open(inbox, encoding="utf-8", newline="") as f:
        cur = f.read()
    start, end = find(cur, mid)
    lines = LINE.findall(cur)
    safefile.write_atomic(inbox, "".join(lines[:start] + lines[end:]))


def remove(card_dir: str, mid: str) -> None:
    with safefile.CardLock(card_dir):
        _remove_unlocked(card_dir, mid)


def carried(raw: str, mid: str) -> dict:
    """- carried: 的一行 JSON 解析成記錄並驗形狀（形狀見 merged_in）；不對就 raise，訊息指名段 id 與欄位。"""
    try:
        rec = json.loads(raw)
    except json.JSONDecodeError as e:
        raise ValueError("併入段 %s 的 - carried: 不是 JSON：%s" % (mid, raw)) from e
    if not isinstance(rec, dict):
        raise ValueError("併入段 %s 的 - carried: 要是 JSON 物件：%s" % (mid, raw))
    extra = sorted(set(rec) - {*LIST_KEYS, "set", "before"})
    if extra:
        raise ValueError("併入段 %s 的 - carried: 有不認得的欄位 %s" % (mid, "、".join(extra)))
    for k in LIST_KEYS:
        if k in rec and not (isinstance(rec[k], list) and all(isinstance(x, str) for x in rec[k])):
            raise ValueError("併入段 %s 的 - carried: 的 %s 要是字串陣列：%s" % (mid, k, json.dumps(rec[k], ensure_ascii=False)))
    for k in ("set", "before"):
        if k in rec and not isinstance(rec[k], dict):
            raise ValueError("併入段 %s 的 - carried: 的 %s 要是物件：%s" % (mid, k, json.dumps(rec[k], ensure_ascii=False)))
    written, before = rec.get("set", {}), rec.get("before", {})
    if set(written) != set(before):
        raise ValueError("併入段 %s 的 - carried: 的 set 與 before 鍵要相同：set 有 [%s]，before 有 [%s]"
                         % (mid, "、".join(sorted(written)), "、".join(sorted(before))))
    for k in written:
        if k not in CARRIED_KEYS:
            raise ValueError("併入段 %s 的 - carried: 的 set 不能有 %s，只能是 %s" % (mid, k, "、".join(CARRIED_KEYS)))
        for side, v in (("set", written[k]), ("before", before[k])):
            if v is not None and not (isinstance(v, str) and "\n" not in v):
                raise ValueError("併入段 %s 的 - carried: 的 %s.%s 要是不含換行的字串或 null：%s"
                                 % (mid, side, k, json.dumps(v, ensure_ascii=False)))
    return rec


def listed(fm: dict, key: str) -> list:
    """frontmatter 的 LIST_KEYS 欄拆成值的清單。"""
    return [x.strip() for x in (fm.get(key) or "").split(LIST_KEYS[key][0]) if x.strip()]


def joined(key: str, values: list) -> str:
    return LIST_KEYS[key][1].join(values)


def undo(rec: dict, text: str) -> tuple:
    """carried 驗過的記錄換成 (rewrite_frontmatter 的 updates, 撤掉了什麼)：拿掉仍在的 impact 值、evidence 片段與 spec 路徑（拿空就刪鍵），
    kind_of_work 只在現值仍等於當初寫入值時改回改前的值（null 是刪鍵）；priority 那組鍵要每個都仍等於寫入值才整組改回；人改過的不動。
    撤掉了什麼是 {"impact": [值], "evidence": [片段], "spec": [路徑], "reverted": 改回的 kind_of_work／priority, "kept": 人改過沒撤的 kind_of_work／priority}。"""
    fm, _ = priority.frontmatter(text)
    updates, removed = {}, {"reverted": set(), "kept": []}
    for k in LIST_KEYS:
        now = listed(fm, k)
        kept = [x for x in now if x not in rec.get(k, [])]
        removed[k] = [x for x in now if x not in kept]
        if removed[k]:
            updates[k] = joined(k, kept) or None
    written = rec.get("set", {})
    if "kind_of_work" in written:
        if fm.get("kind_of_work") == written["kind_of_work"]:
            updates["kind_of_work"] = rec["before"]["kind_of_work"]
            removed["reverted"].add("kind_of_work")
        else:
            removed["kept"].append("kind_of_work")
    # 三個鍵一起才是合格的覆寫：只撤一部分會留下沒理由的 priority，或把人拿掉的 priority_auto 加回來
    group = [k for k in written if k in PRIORITY_KEYS]
    if group:
        if all(fm.get(k) == written[k] for k in group):
            updates.update({k: rec["before"][k] for k in group})
            removed["reverted"].add("priority")
        else:
            removed["kept"].append("priority")
    return updates, removed


def reverted(cur: str, slug: str, mid: str, repo: str, inbox: str) -> str:
    """卡 slug 的 inbox.md 全文 cur 拆掉 mid 之後的樣子，不讀寫檔（inbox 是路徑，只給訊息用）：刪那一段；縮排段再照 - carried: 改回 frontmatter（人改過沒撤的鍵印一行提醒）、
    用其餘段補回這次撤掉的部分（remerged），刪 ## 證據 裡「- 併進：<repo>/<id> · 」那行。一行形狀的舊段沒有 carry 也沒有證據行，只刪段；
    沒有 - carried: 的舊縮排段只刪證據行，提醒人看 frontmatter。"""
    start, end = find(cur, mid)
    lines = LINE.findall(cur)
    fields = parse([x.rstrip("\n") for x in lines[start:end]])
    text = "".join(lines[:start] + lines[end:])
    if "body" not in fields:
        return text
    if "carried" in fields:
        updates, removed = undo(carried(fields["carried"], mid), text)
        if removed["kept"]:
            print("split-out: %s 的 %s 被人改過，沒撤回" % (inbox, "、".join(removed["kept"])), file=sys.stderr)
        text = rewrite_frontmatter(text, updates, inbox)
        text = remerged(text, slug, inbox, removed)
    else:
        print("split-out: 併入段 %s 是舊段，沒有 - carried: 記錄，%s 的 frontmatter 沒撤回，請檢查 kind_of_work、impact、evidence、priority"
              % (mid, inbox), file=sys.stderr)
    prefix = "- 併進：%s/%s · " % (repo, mid)
    lines = text.split("\n")
    hit = None
    if "## 證據" in lines:
        for i in range(lines.index("## 證據") + 1, len(lines)):
            if HEAD.match(lines[i]):
                break
            if lines[i].startswith(prefix):
                hit = i
                break
    if hit is None:
        print("split-out: %s 的 ## 證據 找不到「%s」開頭的行，請手動確認" % (inbox, prefix), file=sys.stderr)
    else:
        del lines[hit]
    return "\n".join(lines)


def split_out(card_dir: str, mid: str, top: str) -> None:
    """同一個卡鎖內讀併入段、算好撤回 merge-card 改動並刪段後的目標全文、建新殼、一次寫回目標。
    目標 tasks.md 裡這個項目的 task 一起拿掉，不然兩張卡會做同一件事。
    段或 - carried: 格式不對、算好的目標全文不合格（facts 讀不懂）、有 task 做過了時在建殼前就失敗。新殼建好就先印它的 slug：之後寫回失敗時 split-out.sh 要告訴人哪張殼已建。"""
    common = os.path.join(os.path.dirname(os.path.abspath(__file__)), "common.sh")
    with safefile.CardLock(card_dir):
        shell = _card_unlocked(card_dir, mid)
        slug, inbox = os.path.basename(card_dir), os.path.join(card_dir, "inbox.md")
        with open(inbox, encoding="utf-8", newline="") as f:
            before = f.read()
        start, end = find(before, mid)
        waited = parse([x.rstrip("\n") for x in LINE.findall(before)[start:end]]).get("waiting", "")
        after = reverted(before, slug, mid, os.path.basename(top), inbox)
        tasks, left = os.path.join(card_dir, "tasks.md"), None
        if os.path.isfile(tasks):
            with open(tasks, encoding="utf-8", newline="") as f:
                old = f.read()
            left = cardtasks.without(old, mid, merged_ids(before))
            left = left if left != old else None
        try:
            facts(slug, after)
        except ValueError as e:
            raise ValueError("拆掉 %s 後目標 %s 的 frontmatter 不合格，沒拆：%s" % (mid, slug, e)) from e
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", suffix=".md") as body:
            body.write(shell)
            body.flush()
            p = subprocess.run(["bash", "-c", 'source "$1"; new_shell "$2" "$3" "$4" "$5"', "opsx-split-out", common, top, mid, body.name,
                                os.path.basename(card_dir)], env=dict(os.environ, OPSX_PY=sys.executable),
                               stdout=subprocess.PIPE, text=True)
        if p.returncode != 0:
            raise ValueError("建殼失敗：new_shell 退出 %d（上面是原因）" % p.returncode)
        print(p.stdout.strip(), flush=True)
        if left is not None:
            safefile.write_atomic(tasks, left)
        safefile.write_atomic(inbox, after)
    if waited:
        remind_waiting(top, slug, mid, p.stdout.strip(), waited.split("、"))


def remind_waiting(top: str, slug: str, mid: str, new: str, names: list) -> None:
    """併卡時改成依賴 slug 的卡不會自己改回來，在 stderr 列出現在還等著 slug 的。拆已經做完了，讀不了 workplan 也只提醒。"""
    try:
        names = workplanwrite.still_waiting(top, slug, names)
    except (ValueError, OSError) as e:
        print("split-out: workplan 讀不了（%s），沒辦法確認這些卡現在等誰" % e, file=sys.stderr)
    if names:
        print("split-out: 這些原本依賴 %s，併卡時改掉了：%s。還要等 %s 的話，把它加進它們在 workplan 的 depends-on"
              % (mid, "、".join(names), new), file=sys.stderr)


def with_evidence(text: str, line: str, where: str) -> str:
    """line 插在 `## 證據` 段最後一行非空內容之後（段內沒有非空行就接在標題後空一行之後，跟 sync.py 的 append_to_section 同位置）。"""
    lines = text.split("\n")
    if "## 證據" not in lines:
        raise ValueError("%s 沒有 ## 證據 段" % where)
    sec = lines.index("## 證據")
    last = None
    for i in range(sec + 1, len(lines)):
        if HEAD.match(lines[i]):
            break
        if lines[i].strip():
            last = i
    if last is None:
        lines[sec + 1:sec + 1] = ["", line]
    else:
        lines.insert(last + 1, line)
    return "\n".join(lines)


def rewrite_frontmatter(text: str, updates: dict, where: str) -> str:
    """frontmatter 裡 updates 的 key 改成同一行的 key: value（原本巢狀的縮排續行一併拿掉）；原本沒有的接在結尾 --- 前。
    值是 None 的 key 整個拿掉，原本沒有就不加。
    where 是檔案路徑，沒有 frontmatter（第一行不是 ---，或沒有結尾 ---）時訊息指名它。"""
    lines = text.split("\n")
    end = next((i for i, x in enumerate(lines[1:], 1) if x.strip() == "---"), None)
    if lines[0].strip() != "---" or end is None:
        raise ValueError("%s 沒有 frontmatter（第一行要是 ---，並且有結尾的 ---）" % where)
    out, seen, skipping = [lines[0]], set(), False
    for x in lines[1:end]:
        if x[:1] in (" ", "\t") and x.strip():
            if not skipping:
                out.append(x)
            continue
        key = x.partition(":")[0].strip()
        skipping = key in updates
        if skipping:
            if updates[key] is not None:
                out.append("%s: %s" % (key, updates[key]))
            seen.add(key)
        else:
            out.append(x)
    out += ["%s: %s" % (k, v) for k, v in updates.items() if k not in seen and v is not None]
    return "\n".join(out + lines[end:])


def facts(slug: str, text: str) -> dict:
    """{kind, impact 清單, evidence, priority, reason, spec 清單}；欄位不合格丟 ValueError，訊息指名卡與欄位。"""
    try:
        got = priority.facts_of(slug, text)
    except priority.PriorityError as e:
        raise ValueError(str(e)) from e
    fm, nested = priority.frontmatter(text)
    ev = fm.get("evidence") or (priority.nested_impact(slug, nested["impact"])[1] if "impact" in nested else "")
    return {"kind": got["kind"], "impact": got["impact"], "evidence": ev, "priority": got["priority"], "reason": got["priority_reason"],
            "spec": listed(fm, "spec")}


def with_waiting(text: str, mid: str, names: str) -> str:
    """mid 那段記下原本依賴它的名字（以、分隔）；沒有就不寫這一行。"""
    return with_field(text, mid, "waiting", names) if names else text


def with_carried(text: str, mid: str, record: dict) -> str:
    return with_field(text, mid, "carried", json.dumps(record, ensure_ascii=False))


def with_field(text: str, mid: str, key: str, value: str) -> str:
    """`- <key>: <value>` 插在 mid 那段併入欄位列最後一行之後。"""
    lines = LINE.findall(text)
    start, end = find(text, mid)
    blank = next((i for i in range(start + 2, end) if lines[i] == "\n"), None)
    if blank is None:
        raise ValueError("併入段 %s 的欄位列後面沒有空行，記不了 - %s:" % (mid, key))
    lines.insert(blank, "- %s: %s\n" % (key, value))
    return "".join(lines)


def merged_updates(t: dict, s: dict, source_slug: str) -> dict:
    """來源事實 s 併進目標事實 t（facts 的形狀）要寫進目標 frontmatter 的 updates，不讀寫檔：kind_of_work 取較高（incident 高於 planned），
    impact 與 spec 取聯集，evidence 依 " ; " 分段去重後接在後面，來源的 priority 覆寫比目標的有效等級（目標的覆寫，沒有就用併完的 kind 與 impact 算的）高時連同理由帶過去。"""
    updates = {}
    spec = t["spec"] + [x for x in s["spec"] if x not in t["spec"]]
    if spec != t["spec"]:
        updates["spec"] = joined("spec", spec)
    if s["kind"] == "incident" and t["kind"] != "incident":
        updates["kind_of_work"] = "incident"
    impact = t["impact"] + [x for x in s["impact"] if x not in t["impact"]]
    parts = [x for x in dict.fromkeys(p for e in (t["evidence"], s["evidence"]) for p in e.split(" ; ")) if x]
    evidence = " ; ".join(parts)
    if impact != t["impact"]:
        updates["impact"] = ", ".join(impact)
    if evidence != t["evidence"] or "impact" in updates:   # 目標原本用巢狀寫法時，evidence 要跟著 impact 一起改成同一行
        updates["evidence"] = evidence
    effective = t["priority"] or priority.rule_level("incident" if "kind_of_work" in updates else t["kind"], impact, None, None)[0]
    if s["priority"] and priority.LEVELS.index(s["priority"]) < priority.LEVELS.index(effective):
        updates.update({"priority": s["priority"], "priority_reason": "併自 %s：%s" % (source_slug, s["reason"]),
                        "priority_auto": None})
    return updates


def write_back(card_dir: str, kind: str, impact: str, evidence: str) -> None:
    """opsx new 寫回自己的卡時，命令列帶的事實照 merged_updates 併進本卡 frontmatter。
    寫回的事實歸本卡，不能撤回（self-incident-writeback D4）：不記自己的 - carried:，還從其他併入段的 - carried: 拿掉同樣的事實，
    之後 split-out 那幾段才不會把它們撤掉。併完的全文要先過 facts 才寫。"""
    # impact 的拆法跟 new.sh 的 check_fact_flags 一樣，逗號或空白都算分隔
    s = {"kind": kind, "impact": list(dict.fromkeys(impact.replace(",", " ").split())), "evidence": evidence.strip(),
         "priority": None, "reason": "", "spec": []}
    inbox = os.path.join(card_dir, "inbox.md")
    slug = os.path.basename(os.path.abspath(card_dir))
    with safefile.CardLock(card_dir):
        with open(inbox, encoding="utf-8", newline="") as f:
            cur = f.read()
        updates = merged_updates(facts(slug, cur), s, slug)
        new = disowned(rewrite_frontmatter(cur, updates, inbox) if updates else cur, s)
        facts(slug, new)
        if new != cur:
            safefile.write_atomic(inbox, new)


def disowned(text: str, s: dict) -> str:
    """寫回斷言的事實 s 從每段併入的 - carried: 拿掉：impact 值、evidence 片段，kind 是 incident 時連 kind_of_work 的 set／before。"""
    lines = LINE.findall(text)
    heads = [i for i, x in enumerate(lines) if HEAD.match(x)] + [len(lines)]
    mine = {"impact": s["impact"], "evidence": [p for p in s["evidence"].split(" ; ") if p]}
    for a, b in zip(heads, heads[1:]):
        if not MERGED_HEAD.match(lines[a].rstrip("\n")):
            continue
        # 欄位列不縮排，來源內文每行縮排兩格，所以行首的 - carried: 只會是欄位
        i = next((i for i in range(a, b) if lines[i].startswith("- carried: ")), None)
        if i is None:
            continue
        mid = next((m.group(1) for m in (ID_LINE.match(x.rstrip("\n")) for x in lines[a:b]) if m), lines[a].rstrip("\n"))
        rec = carried(lines[i][len("- carried: "):].rstrip("\n"), mid)
        was = json.dumps(rec, ensure_ascii=False)
        for k, vals in mine.items():
            if k in rec:
                rec[k] = [x for x in rec[k] if x not in vals]
                if not rec[k]:
                    del rec[k]
        if s["kind"] == "incident" and "kind_of_work" in rec.get("set", {}):
            for side in ("set", "before"):
                del rec[side]["kind_of_work"]
                if not rec[side]:
                    del rec[side]
        if json.dumps(rec, ensure_ascii=False) != was:
            lines[i] = "- carried: %s\n" % json.dumps(rec, ensure_ascii=False)
    return "".join(lines)


def undone_facts(slug: str, text: str) -> dict:
    """撤回後、重併前的目標事實（merged_updates 用到的 kind、impact、evidence、priority）。
    不經 facts_of 驗：共用的 evidence 片段剛被撤掉時 impact 會暫時沒有 evidence，要等其餘段重併補回。"""
    fm, nested = priority.frontmatter(text)
    if "impact" in nested:
        try:
            impact, ev = priority.nested_impact(slug, nested["impact"])
        except priority.PriorityError as e:
            raise ValueError(str(e)) from e
    else:
        impact, ev = [x.strip() for x in (fm.get("impact") or "").split(",") if x.strip()], ""
    return {"kind": fm.get("kind_of_work") or "planned", "impact": impact, "evidence": fm.get("evidence") or ev,
            "priority": fm.get("priority"), "spec": listed(fm, "spec")}


def remerged(text: str, slug: str, where: str, removed: dict) -> str:
    """undo 剛撤掉的部分（removed，見 undo），由目標裡其餘帶 frontmatter 與 - carried: 的併入段依檔案順序照 merged_updates 的規則補回：
    只補那段仍帶著的、前面的段還沒補回的 impact 值與 evidence 片段；kind_of_work、priority 組只在 undo 改回了它時才補。
    補回的值併進那段的 - carried:，之後拆那段會撤掉。undo 沒動的鍵不碰；一行形狀與沒有 frontmatter 的舊縮排段不參與。"""
    left = {k: list(removed[k]) for k in LIST_KEYS}
    lines = [x.rstrip("\n") for x in LINE.findall(text)]
    heads = [i for i, x in enumerate(lines) if HEAD.match(x)] + [len(lines)]
    for a, b in zip(heads, heads[1:]):
        # 標題不合格的段（手打的半形冒號）沒有 merge-card 寫的 - carried:，不參與補回；它只擋 drop，不擋拆別段
        if not MERGED_HEAD.match(lines[a]):
            continue
        got = parse(lines[a:b])
        if "body" not in got or not got["body"].startswith("---") or "carried" not in got:
            continue
        s = facts(got["id"], got["body"])
        only = {"kind": s["kind"] if "kind_of_work" in removed["reverted"] else "planned",
                "impact": [x for x in s["impact"] if x in left["impact"]],
                "evidence": " ; ".join(p for p in s["evidence"].split(" ; ") if p in left["evidence"]),
                "spec": [x for x in s["spec"] if x in left["spec"]],
                "priority": s["priority"] if "priority" in removed["reverted"] else None, "reason": s["reason"]}
        t = undone_facts(slug, text)
        updates = merged_updates(t, only, got["id"])
        if not updates:
            continue
        fm, _ = priority.frontmatter(text)
        record = record_of(t, only, updates, fm)
        text = recarried(rewrite_frontmatter(text, updates, where), got["id"], record)
        left = {k: [x for x in v if x not in record.get(k, [])] for k, v in left.items()}
    return text


def record_of(t: dict, s: dict, updates: dict, fm: dict) -> dict:
    """merged_updates(t, s) 的 updates 寫進目標時要記的 - carried: 記錄（形狀見 merged_in）；fm 是寫入前目標的 frontmatter。"""
    record = {}
    for k in ("impact", "spec"):
        if k in updates:
            record[k] = [x for x in s[k] if x not in t[k]]
    parts = updates["evidence"].split(" ; ") if "evidence" in updates else []
    added = [p for p in parts if p and p not in t["evidence"].split(" ; ")]
    if added:
        record["evidence"] = added
    single = {k: v for k, v in updates.items() if k not in LIST_KEYS and fm.get(k) != v}
    if single:
        record["set"] = single
        record["before"] = {k: fm.get(k) for k in single}
    return record


def recarried(text: str, mid: str, add: dict) -> str:
    """add（record_of 的形狀）併進 mid 那段既有的 - carried:：清單欄接在後面，set、before 逐鍵蓋過。"""
    lines = LINE.findall(text)
    start, end = find(text, mid)
    i = next(i for i in range(start, end) if lines[i].startswith("- carried: "))   # 呼叫端只對有 - carried: 的段呼叫
    rec = carried(lines[i][len("- carried: "):].rstrip("\n"), mid)
    for k in LIST_KEYS:
        if k in add:
            rec[k] = rec.get(k, []) + add[k]
    for k in ("set", "before"):
        if k in add:
            rec[k] = dict(rec.get(k, {}), **add[k])
    lines[i] = "- carried: %s\n" % json.dumps(rec, ensure_ascii=False)
    return "".join(lines)


def refuse_unreadable(text: str) -> None:
    """讀不懂的併入段一樣是別人的併入項目（merged_ids 可能數不到，例如 id 行含 \\r），而且 split-out 拆不出，所以先叫人修好；
    排在數 id 之前，免得訊息叫人先跑一次注定失敗的 split-out。"""
    bad = [str(got) for _, got in sections(text) if isinstance(got, ValueError)]
    if bad:
        raise ValueError("還有讀不懂的併入段，先修好再跑一次：%s" % "；".join(bad))


DROP_WRITES = (".openspec.yaml", "inbox.md", "decisions.tsv")


def snapshot(card_dir: str) -> dict:
    """drop 會寫的檔的現在內容，不存在的記成 None。"""
    out = {}
    for name in DROP_WRITES:
        try:
            with open(os.path.join(card_dir, name), encoding="utf-8", newline="") as f:
                out[name] = f.read()
        except FileNotFoundError:
            out[name] = None
    return out


def restore(card_dir: str, kept: dict) -> None:
    """把 snapshot 記下的檔寫回原內容，原本不存在的刪掉；沒變的檔不碰。"""
    now = snapshot(card_dir)
    for name, text in kept.items():
        if now[name] == text:
            continue
        path = os.path.join(card_dir, name)
        if text is None:
            os.remove(path)
        else:
            safefile.write_atomic(path, text)


def drop(card_dir: str, reason: str, argv: list) -> int:
    """在卡鎖內重查併入段、寫 outcome 與捨棄理由、歸檔，到 argv 結束才放鎖；歸檔成功才從 workplan 拿掉。回傳同 close_card。"""
    inbox = os.path.join(card_dir, "inbox.md")
    with safefile.CardLock(card_dir):
        if os.path.exists(inbox):
            with open(inbox, encoding="utf-8", newline="") as f:
                text = f.read()
            refuse_unreadable(text)
            ids = sorted(merged_ids(text))
            if ids:
                raise ValueError("還有併入的項目（%s），先用 opsx split-out 拆出來再捨棄" % " ".join(ids))
        top, slug = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(card_dir)))), os.path.basename(os.path.abspath(card_dir))
        # 形狀不對或讀不了的 workplan 在動卡之前擋下（同 merge-card 先跑 fold_card(dry=True)），錯誤交給 main() 回非 0
        workplanwrite.drop_card(top, slug, dry=True)
        rc = close_card(card_dir, "outcome: declined\n", "\n## 捨棄理由\n\n%s\n" % reason, argv)
        if rc == 0:
            # 卡已經歸檔收不回來；workplan 改不了要回非 0，留著的條目會讓依賴它的卡一直等，呼叫端得看得到
            try:
                workplanwrite.drop_card(top, slug)
            except (ValueError, OSError) as e:
                print("drop: %s 已捨棄，但 workplan 沒拿掉它：%s" % (slug, e), file=sys.stderr)
                return 4
        return rc


def close_card(card_dir: str, outcome: str, why: str, argv: list) -> int:
    """outcome 接到 .openspec.yaml、why 接到 inbox.md，再跑 argv（歸檔）。呼叫端持著卡鎖。
    argv 跑完卡目錄還在，就把卡還原成開始前的樣子，回 3；卡目錄不在就是已歸檔，不論退出碼都回 0。"""
    kept = snapshot(card_dir)
    try:
        with safefile.open_append(os.path.join(card_dir, ".openspec.yaml")) as f:
            f.write(outcome)
        with safefile.open_append(os.path.join(card_dir, "inbox.md")) as f:
            f.write(why)
        subprocess.run(argv)
    except OSError:
        restore(card_dir, kept)
        raise
    # 卡目錄還在就是沒歸檔（openspec 驗證失敗時 exit 0）；不在就是已歸檔，搬完才報錯的退出碼不算數
    if not os.path.isdir(card_dir):
        return 0
    restore(card_dir, kept)
    return 3


def main() -> None:
    args = sys.argv[1:]
    cmd = args[0] if args else ""
    want = {"card": 3, "remove": 3, "ids": 2, "bad": 2, "split-out": 4, "write-back": 5}
    ok = len(args) >= 5 and args[3] == "--" if cmd == "drop" else cmd in want and len(args) == want[cmd]
    if not ok:
        sys.exit("用法：inboxmerge.py card <卡目錄> <id> | remove <卡目錄> <id> | ids <卡目錄> | bad <卡目錄> | split-out <卡目錄> <id> <repo 根> | drop <卡目錄> <理由> -- <歸檔指令…> | write-back <卡目錄> <kind> <impact> <evidence>")
    try:
        if cmd == "split-out":
            split_out(*args[1:])
        elif cmd == "write-back":
            write_back(*args[1:])
        elif cmd == "drop":
            sys.exit(drop(args[1], args[2], args[4:]))
        elif cmd == "card":
            sys.stdout.write(card(*args[1:]))
        elif cmd == "bad":
            with open(os.path.join(args[1], "inbox.md"), encoding="utf-8", newline="") as f:
                text = f.read()
            for head, got in sections(text):
                if isinstance(got, ValueError):
                    print("併入段內文寫錯：%s" % got if MERGED_HEAD.match(head) else "併入段標題寫錯：%s" % head)
        elif cmd == "ids":
            with open(os.path.join(args[1], "inbox.md"), encoding="utf-8", newline="") as f:
                text = f.read()
            refuse_unreadable(text)
            for mid in sorted(merged_ids(text)):
                print(mid)
        else:
            remove(*args[1:])
    except FileNotFoundError as e:
        print("inboxmerge: 目標卡不見了：%s" % e, file=sys.stderr)
        sys.exit(1)
    except SectionNotFound as e:
        print("inboxmerge: %s" % e, file=sys.stderr)
        sys.exit(2)
    except (ValueError, OSError) as e:
        print("inboxmerge: %s" % e, file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
