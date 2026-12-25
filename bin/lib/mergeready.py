"""一張卡算不算「可以合併」，collect、opsx merge 與 Stop hook 共用。只看傳進來的值，不讀檔、不跑指令。

blockers(...) 回傳沒過的條件，空清單才是可以合併：
  MR 五條件全綠（mr.state 是 ready）
  agent 沒在改：主殼與子殼都沒有 open gate，pane 不是 working 或 blocked（unknown、done、讀不到都不擋）
  card_blockers(...) 的各條，只看卡目錄：
    tasks.md 沒有沒勾的 task：使用者裁了要改、還沒改完的卡不能合
    全套行通過：report.md `## MR` 有全套行時，它的 sha 是 MR head 的開頭，而且是 fail=0、找不到測試指令，
      或紅檔數等於（main 也紅：…）清單裡不重複的檔數；sha 後面可以接一段（…）備註（形狀見 NOTE）。沒有這一行不擋；
      找到但讀不懂的行擋，原因是 `全套行讀不懂：「<那一行>」`，超過 80 字只帶前 40 字、「…」、後 40 字。背景還在跑全套時 Stop hook 自己不推，所以放在這裡沒問題
    邏輯表產好了：卡目錄有 logic-map.md，report.md `## 邏輯表` 那一行是本卡的路徑；使用者放行的 `skip：` 也算，這時不看表
    使用者審過這個版本：report.md `## MR` 段 `審過：` 的 sha（7 碼以上）是 MR head 的開頭，
      或 `審後：<sha> · 沒變|照裁示|已問` 的 sha 是 MR head 的開頭（審過之後的改動 babysit 判斷過）
    邏輯表是新格式：logic-map.md 有 `### Review Findings` 一段，段裡是「沒有待改的項目」一行或一張表頭加分隔列的表；
      不是時報 MAP_FORMAT 要重產
    邏輯表的 Review Findings 都處理了：表的每一列決定欄行尾都是「· 開卡 <slug>」「· 已修 <sha>」或「· 已裁 D<n>」（「· gate <id>」也擋），
      整段只寫「沒有待改的項目」時不擋
    review 留給人決定的項處理完：`### 待修（範圍內）` 沒有項目，`### Consider` 與 `### 確認時看到的其他 bug` 每一項行尾都是「· 開卡 <slug>」或「· 接受」，
      標記後面可以接一段（…）備註
    依賴都合了：呼叫端傳進來的還沒合進 main 的依賴（chain.unmerged_deps），每個一條「依賴 <名> 還沒合」，
      被捨棄的寫「依賴 <名> 已捨棄，改 workplan 或捨棄本卡」
"""
import re

NOT_READY = "MR 五條件沒全綠"
OPEN_GATE = "有 open gate"
WORKING = "agent 還在改（pane working）"
WAITING_INPUT = "agent 在終端機等輸入（pane blocked）"
OPEN_TASKS = "tasks.md 還有沒勾的 task"
MAP_NOT_READY = "邏輯表還沒產好"
NOT_APPROVED = "使用者還沒審過"
CHANGED_AFTER = "審過之後的改動還沒判斷"
UNHANDLED_MAP = "邏輯表有沒經過決定的項目沒處理"
UNHANDLED_FIX = "邏輯表有要改的列沒處理"
MAP_FORMAT = "邏輯表格式不對，要重產"
OPEN_REVIEW = "report.md 有留給人決定的項目"
FULL_SUITE = "全套沒跑完、沒過或不是 MR 最新 head"
FULL_SUITE_UNREADABLE = "全套行讀不懂："

# 標記本體或 sha 後面可以接一段全形括號備註，前面可以有空白，括號裡最多再一層括號，例如 `· 接受 （含 main（#386））`
NOTE = r"\s*（(?:[^（）]|（[^（）]*）)*）"
HANDLED = re.compile(r"· (開卡 [^\s（]+|接受)(?:" + NOTE + r")?\s*$")
MAP_HANDLED = re.compile(r"· (開卡 \S+|已修 [0-9a-f]{7,40}|已裁 D\d+)$")
FINDINGS_HEADING = "### Review Findings"
SEPARATOR = re.compile(r"^\|[\s:|-]*-[\s:|-]*\|$")
MAP_LINE = re.compile(r"^openspec/changes/(\S+)/logic-map\.md · ([0-9a-f]{7,40})$")
MAP_WAIVED = "skip："
OPEN_TASK = re.compile(r"^\s*- \[ \]", re.M)
APPROVED_LINE = re.compile(r"^審過：([0-9a-f]{7,40})(?:\s|$)")
AFTER_LINE = re.compile(r"^審後：([0-9a-f]{7,40}) · (?:沒變|照裁示|已問)(?:\s|$)")
SUITE_FOUND = re.compile(r"^(?:[-*]\s*)?全套\s*[:：]")
# main 也紅的清單只能寫在 fail= 後面；寫到 sha 後面是放錯位置，不當備註，整行算讀不懂
SUITE_LINE = re.compile(r"^全套：(.*?)\s*·\s*([0-9a-f]{7,40})(?:(?!\s*（\s*main 也紅)" + NOTE + r")?$")
QUOTE_MAX = 80
SUITE_COUNTS = re.compile(r"^pass=\d+ fail=(\d+)(?: skip=\d+)?(?:\s*（main 也紅：([^）]*)）)?$")


def agent_status_of(agents, pane):
    """herdr agent list 裡 pane_id 對到 pane 的 agent_status；agents 是 None（herdr 讀不到）時回 None，對不到時回 unknown。"""
    if agents is None:
        return None
    hit = [a for a in agents if str(a.get("pane_id")) == str(pane)]
    return (hit[0].get("agent_status") or "unknown") if hit else "unknown"


def section_lines(report, heading):
    """heading 那一行底下、到下一個標題之前的非空行，保留行首縮排；沒有這個標題時回 []。"""
    lines = report.split("\n")
    head = next((i for i, l in enumerate(lines) if l.strip() == heading), None)
    if head is None:
        return []
    out = []
    for l in lines[head + 1:]:
        if l.startswith("#"):
            break
        if l.strip():
            out.append(l.rstrip())
    return out


def logic_map_line(report):
    """report.md `## 邏輯表` 底下第一個非空行；沒有這一段，或段裡沒有字時回 None。"""
    got = section_lines(report, "## 邏輯表")
    return got[0].strip() if got else None


def map_matches(slug, line):
    m = MAP_LINE.match(line or "")
    return bool(m and m[1] == slug)


def approval_blocker(report, head_sha):
    """使用者審過的版本涵蓋 MR head 時回 None，否則回理由。"""
    lines = section_lines(report, "## MR")
    approved = next((m[1] for l in lines if (m := APPROVED_LINE.match(l))), None)
    if approved is None:
        return NOT_APPROVED
    judged = [m[1] for l in lines if (m := AFTER_LINE.match(l))]
    if head_sha and any(head_sha.startswith(sha) for sha in [approved] + judged):
        return None
    return CHANGED_AFTER


def suite_verdict(line, head_sha):
    """全套行過了回 None；讀得懂但沒過（running、有紅、sha 不是 head）回 FULL_SUITE；讀不懂回 FULL_SUITE_UNREADABLE。"""
    m = SUITE_LINE.match(line)
    if not m:
        return FULL_SUITE_UNREADABLE
    c = SUITE_COUNTS.match(m[1])
    if not (m[1] == "running" or m[1].startswith("找不到測試指令") or c):
        return FULL_SUITE_UNREADABLE
    if not (head_sha and head_sha.startswith(m[2])) or m[1] == "running":
        return FULL_SUITE
    if not c:
        return None
    # shortcut: 只比紅檔數與清單檔數，不比對是哪些檔；babysit 照 6b 寫，人手改錯檔名時才會放錯，要防再改成比檔名
    main_red = {f.strip() for f in re.split(r"[,，、;；]", c[2] or "") if f.strip()}
    return None if int(c[1]) == len(main_red) else FULL_SUITE


def suite_blocker(report, head_sha):
    """`## MR` 段裡第一行全套行（容許清單符號與半形冒號）擋合併的原因；沒有這一行或過了是 None，
    讀不懂時原因帶出那一行，跟「沒跑完」分開，看的人才知道要改格式而不是等。"""
    found = next((l.strip() for l in section_lines(report, "## MR") if SUITE_FOUND.match(l.strip())), None)
    if found is None:
        return None
    verdict = suite_verdict("全套：" + SUITE_FOUND.sub("", found, count=1).strip(), head_sha)
    if verdict != FULL_SUITE_UNREADABLE:
        return verdict
    # 原因會推進協調者 pane：引文標成「」並限在 QUOTE_MAX 字；寫錯的多在行尾的 sha 或備註，所以頭尾各留一半，判斷照用完整的行
    half = QUOTE_MAX // 2
    shown = found[:half] + "…" + found[-half:] if len(found) > QUOTE_MAX else found
    return verdict + "「" + shown + "」"


def reason_kind(reason):
    """原因的種類，給拿原因做集合比對的呼叫端用：讀不懂的全套行帶著那一行，收成開頭的常數。"""
    return FULL_SUITE_UNREADABLE if reason.startswith(FULL_SUITE_UNREADABLE) else reason


def open_review_items(report):
    """行首沒有縮排的 `- ` 才是一項；縮排的子項目屬於上一項。"""
    pending = [l for l in section_lines(report, "### 待修（範圍內）") if l.startswith("- ")]
    undecided = [l for h in ("### Consider", "### 確認時看到的其他 bug") for l in section_lines(report, h)
                 if l.startswith("- ") and not HANDLED.search(l)]
    return pending + undecided


def findings_rows(map_text):
    """`### Review Findings` 表的資料列。段落只有「沒有待改的項目」一行時是 []；
    沒有這一段、段落空白、或不是「表頭、分隔列、資料列」且每行以 `|` 開頭的表時是 None（格式不對，不能當零列放行）。"""
    if not any(l.strip() == FINDINGS_HEADING for l in map_text.split("\n")):
        return None
    lines = [l.strip() for l in section_lines(map_text, FINDINGS_HEADING)]
    if lines == ["沒有待改的項目"]:
        return []
    if len(lines) < 2 or not SEPARATOR.match(lines[1]) or not all(l.startswith("|") for l in lines):
        return None
    return lines[2:]


def unhandled_map_items(map_text):
    """決定欄（最後一格）行尾沒有處理標記（MAP_HANDLED）的每一列；「· gate <id>」也擋。表格式不對時回 None。"""
    rows = findings_rows(map_text)
    if rows is None:
        return None
    return [r for r in rows if not MAP_HANDLED.search(decision_cell(r))]


def decision_cell(row):
    return row.strip("|").split("|")[-1].strip()


def unmerged_dep(name, declined=False):
    if declined:
        return "依賴 %s 已捨棄，改 workplan 或捨棄本卡" % name
    return "依賴 %s 還沒合" % name


def is_dep_blocker(reason):
    """依賴那一類原因只擋合併，不影響看板要不要標 report 待你決定。"""
    return reason.startswith("依賴 ")


def card_blockers(slug, report, map_text, head_sha, tasks_text="", unmerged_deps=()):
    """map_text 是卡目錄 logic-map.md 的全文，沒有這個檔時是 None；tasks_text 是 tasks.md 的全文，沒有這個檔時是空字串；
    unmerged_deps 是還沒合進 main 的依賴，每個是 (依賴名, 是不是被捨棄)：疊在它們的 MR 上的卡，它們合之前不能合。"""
    out = [unmerged_dep(name, declined) for name, declined in unmerged_deps]
    if OPEN_TASK.search(tasks_text):
        out.append(OPEN_TASKS)
    suite = suite_blocker(report, head_sha)
    if suite:
        out.append(suite)
    map_line = logic_map_line(report) or ""
    if map_line.startswith(MAP_WAIVED):
        map_text = None
    elif map_text is None or not map_matches(slug, map_line):
        out.append(MAP_NOT_READY)
    approval = approval_blocker(report, head_sha)
    if approval:
        out.append(approval)
    unhandled = unhandled_map_items(map_text) if map_text is not None else []
    if unhandled is None:
        out.append(MAP_FORMAT)
    else:
        # 要改的列是程式還要修，跟要問使用者的列分開記，看板與協調者才知道該做哪一件
        fix = [r for r in unhandled if decision_cell(r).startswith("要改")]
        if fix:
            out.append(UNHANDLED_FIX)
        if len(fix) < len(unhandled):
            out.append(UNHANDLED_MAP)
    if open_review_items(report):
        out.append(OPEN_REVIEW)
    return out


def blockers(slug, mr, has_open_gate, agent_status, report, map_text, tasks_text="", unmerged_deps=()):
    out = []
    if not mr or mr.get("state") != "ready":
        out.append(NOT_READY)
    if has_open_gate:
        out.append(OPEN_GATE)
    if agent_status == "working":
        out.append(WORKING)
    if agent_status == "blocked":
        out.append(WAITING_INPUT)
    return out + card_blockers(slug, report, map_text, mr.get("head_sha") if mr else None, tasks_text, unmerged_deps)
