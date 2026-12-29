"""判斷型待辦交一次性 claude -p：prompt 由程式放齊判斷材料，背景跑完把用量記進 log，出錯或沒作答就把 gate 轉給使用者。

一次只有一個一次性：coordinate 拿到 oneshot.lock 才起子程序，把鎖的 fd 交給子程序帶著跑到處理完結果；
子程序死了 kernel 放掉鎖，下一輪 judge 待辦還在就再起。長駐協調者在 working 時照起，雙答由 opsx answer 的鎖擋（oneshot-load-limits D6、D7）。
用法：oneshot.py run <state>（coordinate 起的子程序）｜ oneshot.py measure <情境目錄>（scripts/measure-one-shot.sh）
"""
import fcntl
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gateowed  # noqa: E402
import mechrun  # noqa: E402
import rulings  # noqa: E402
import runtime  # noqa: E402
import safefile  # noqa: E402
import specparts  # noqa: E402
import todo  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PLAYBOOK = os.path.join(ROOT, "skills", "lead", "references", "one-shot.md")
PRINCIPLES_DIR = os.environ.get("OPSX_TEST_PRINCIPLES_DIR") or os.path.join(ROOT, "references", "principles")
# references/principles/INDEX.md 固定讀的清單「協調者判 gate」那列（同 grill 那列）；tests/coordinator-one-shot.test.sh 對照 INDEX
PRINCIPLES = ("ponytail", "model-the-domain", "foundational-thinking", "type-system-discipline", "boundary-discipline", "redesign-from-first-principles")
# 值是 log 與量測印的欄名
USAGE_FIELDS = {"input_tokens": "input", "output_tokens": "output", "cache_creation_input_tokens": "cache 寫入", "cache_read_input_tokens": "cache 讀取"}
# 防無限繞圈，不是管用量
MAX_TURNS = 8
# 卡住的一次性一直占著 oneshot.lock，之後的判斷題都起不來
TIMEOUT = int(os.environ.get("OPSX_ONESHOT_TIMEOUT", "600"))
# 沒有 opsx log：一次性寫的決定紀錄會記成使用者的（D32）
ALLOWED = ("Bash(opsx answer:*)", "Bash(opsx todo:*)")
LOCK = "oneshot.lock"
JOB = "oneshot-job.json"
OUT = "oneshot.out"
SPEC_LINE = re.compile(r"^spec:\s*(\S.*?)\s*$", re.M)
FAILED = "一次性出錯"
UNANSWERED = "沒有作答"


def argv(top, stream=False):
    # 提示走 stdin：--allowedTools 吃後面所有參數。
    # --safe-mode 不載 CLAUDE.md、skills、hooks、MCP，認證照常；--bare 只認 ANTHROPIC_API_KEY，讀不到使用者的登入
    # stream 給量測用：每則訊息一行，最後一行才是 json 格式的那個結果
    # 一次性在沙盒外跑，gate 文字是 agent 寫的：Read 只准卡的 repo 與原則檔，叫它讀 ~ 底下的憑證會被拒（D8）。
    # 規則裡的絕對路徑要寫成 // 開頭
    fmt = ["stream-json", "--verbose"] if stream else ["json"]
    reads = ["Read(/" + os.path.realpath(top) + "/**)", "Read(/" + ROOT + "/references/**)"]
    return ["claude", "-p", "--safe-mode", "--no-session-persistence", "--output-format", *fmt, "--max-turns", str(MAX_TURNS),
            "--system-prompt-file", PLAYBOOK, "--tools", "Bash,Read", "--allowedTools", *ALLOWED, *reads]


def stream_steps(stdout):
    """stream-json 輸出 → (result 那行，沒有就整段原樣；每步做了什麼)。同一則訊息的 tool_use 分成多行、同一個 message id。"""
    steps, ids, result = [], [], stdout
    for line in stdout.splitlines():
        try:
            ev = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(ev, dict):
            continue
        if ev.get("type") == "result":
            result = line
        if ev.get("type") != "assistant":
            continue
        msg = ev.get("message") or {}
        if msg.get("id") not in ids:
            ids.append(msg.get("id"))
            steps.append([])
        for block in msg.get("content") or []:
            if block.get("type") == "tool_use":
                inp = block.get("input") or {}
                if block.get("name") == "Bash":
                    steps[-1].append(" ".join(str(inp.get("command", "")).split()[:5]))
                else:
                    span = "%s+%s" % (inp["offset"], inp.get("limit", "")) if "offset" in inp else ""
                    steps[-1].append(" ".join(x for x in (block.get("name", "?"), str(inp.get("file_path", "")), span) if x))
            elif block.get("type") == "text" and "文字" not in steps[-1]:
                steps[-1].append("文字")
    return result, ["%d %s" % (i, "、".join(s) or "沒有內容") for i, s in enumerate(steps, 1)]


def spec_of(card_dir):
    """卡 inbox.md frontmatter 的 spec: 值；沒有 inbox.md、沒有 frontmatter 或沒有這欄就是沒有規格（INDEX.md 固定讀的清單）。"""
    try:
        with open(os.path.join(card_dir, "inbox.md"), encoding="utf-8") as f:
            text = f.read()
    except FileNotFoundError:
        return None
    parts = text.split("---\n", 2)
    if not text.startswith("---\n") or len(parts) < 3:
        return None
    m = SPEC_LINE.search(parts[1])
    return m.group(1) if m else None


def section(gates_text, gate_id):
    """gates.md 裡 ## <gate_id> 那一段（到下一個 ## 為止）。"""
    out = None
    for line in gates_text.split("\n"):
        if line.startswith("## "):
            if out is not None:
                break
            if line[3:].strip() == gate_id:
                out = []
        if out is not None:
            out.append(line)
    if out is None:
        raise ValueError("gates.md 沒有 gate %s" % gate_id)
    return "\n".join(out).rstrip("\n")


def split_label(label):
    """<repo>/<slug>[/<子 change>] → (slug, 子 change 或空字串)。"""
    parts = label.split("/")
    return parts[1], "/".join(parts[2:])


def answer_command(top, label, gate_id):
    slug, sub = split_label(label)
    return "opsx answer %s%s --gate %s --by coordinator --repo %s -- \"協調者判斷：<選擇>。依據：<依據>\"" % (
        slug, " --sub " + sub if sub else "", gate_id, top)


def ruling_note(gate_dir, card_dir, gate_id):
    """這題要附的同卡使用者裁示（specs/gate-user-rulings）；子 change 連主 change 的 decisions.tsv 一起比。沒有就空字串。"""
    return rulings.for_gate([("", gate_dir)] + ([("主 change ", card_dir)] if gate_dir != card_dir else []), gate_dir, gate_id)


def question(top, row):
    """一題的 prompt 段（題號標題之後的行）：todo 行、作答指令、規格（specparts）、裁示、gate 整段。讀檔出錯就丟例外。"""
    item, gate_dir, card_dir, note = row
    label, gate_id = item[0], item[1]
    with open(os.path.join(gate_dir, "gates.md"), encoding="utf-8") as f:
        text = section(f.read(), gate_id)
    spec = spec_of(card_dir)
    out = ["todo：" + "\t".join(item), "作答：" + answer_command(top, label, gate_id),
           "規格：" + (spec or "沒有 spec:，視為沒有規格")]
    out += specparts.for_gate(top, spec, text) if spec else []
    out += ["使用者裁示：" + note] if note else []
    return out + ["gate 整段（%s）：" % os.path.join(gate_dir, "gates.md"), text]


def prompt(top, rows, skipped=None):
    """rows：[(todo 項, gate 所在目錄, 卡目錄, 使用者裁示)]。回 (prompt, 放進去的 rows)，每題一段（question），最後是原則檔全文。
    照 rows 順序最多放 MAX_TURNS // 2 題：每題最多兩步（讀檔、作答），放多了輪數用完整批轉人（oneshot-load-limits D1）；之後的 rows 不讀、留給下一個一次性。
    給了 skipped（list）時，組不出的題不放進 prompt、不佔名額，(row, 例外) 加進 skipped；沒給就照丟例外。
    一題也組不出時回 None。原則檔讀不到一律丟例外：那不是哪一題的問題。"""
    blocks = []
    for row in rows:
        if len(blocks) >= MAX_TURNS // 2:
            break
        try:
            blocks.append((row, question(top, row)))
        except (OSError, UnicodeDecodeError, ValueError) as e:
            if skipped is None:
                raise
            skipped.append((row, e))
    if not blocks:
        return None
    out = ["這輪要判斷的 gate 有 %d 題，照 playbook 逐題判斷。repo 主 checkout：%s" % (len(blocks), top)]
    for i, (row, lines) in enumerate(blocks, 1):
        out += ["", "## 第 %d 題 %s %s" % (i, row[0][0], row[0][1])] + lines
    out += ["", "## 原則檔（協調者判 gate 固定讀的清單）"]
    for name in PRINCIPLES:
        with open(os.path.join(PRINCIPLES_DIR, name + ".md"), encoding="utf-8") as f:
            out += ["", "### %s" % name, f.read().rstrip("\n")]
    return "\n".join(out) + "\n", [row for row, _ in blocks]


def busy(state):
    """已有一次性在跑（oneshot.lock 拿不到）。coordinate 先看這個，在跑時就不讀檔組 prompt。"""
    with safefile.open_lock(os.path.join(state, LOCK)) as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
    return False


def start(state, top, text, gates):
    """沒有一次性在跑就背景起一個（不等它）回 True；已有在跑的回 False。gates：[(卡標籤, gate 所在目錄, gate id)]。"""
    with safefile.open_lock(os.path.join(state, LOCK)) as lock, safefile.open_append(os.path.join(state, OUT)) as out:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return False
        safefile.write_atomic(os.path.join(state, JOB), json.dumps({"top": top, "prompt": text, "gates": gates}, ensure_ascii=False))
        subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "run", state], stdin=subprocess.DEVNULL, stdout=out,
                         stderr=out, start_new_session=True, pass_fds=(lock.fileno(),))
    return True


def parse_result(stdout):
    """claude -p 印的結果。不是預期的 JSON 時丟 ValueError，訊息點名缺的欄位。"""
    try:
        result = json.loads(stdout)
    except json.JSONDecodeError as e:
        raise ValueError("輸出不是 JSON（%s）：%s" % (e, stdout[:200])) from e
    if not isinstance(result, dict) or "usage" not in result or "is_error" not in result:
        raise ValueError("輸出沒有 usage 或 is_error：%s" % stdout[:200])
    missing = [k for k in USAGE_FIELDS if k not in result["usage"]]
    if missing:
        raise ValueError("usage 缺 %s：%s" % ("、".join(missing), json.dumps(result["usage"])))
    return result


def usage_cols(result):
    return ["步數 %s" % result.get("num_turns", "沒印")] + ["%s %d" % (label, result["usage"][k]) for k, label in USAGE_FIELDS.items()]


def run_reason(stdout):
    """(整輪轉人的原因或 None, 記進 log 的用量)。"""
    try:
        result = parse_result(stdout)
    except ValueError as e:
        return FAILED, str(e)
    return FAILED if result["is_error"] else None, "、".join(usage_cols(result))


def last_message(stdout):
    """一次性最後一則訊息（JSON 的 result 欄），讀不到時回空字串。原始輸出開頭是用量欄位，轉人的理由在這裡（D41）。"""
    try:
        text = json.loads(stdout).get("result")
    except (json.JSONDecodeError, AttributeError):
        return ""
    return text if isinstance(text, str) else ""


def gate_field(gate_dir, gate_id, field):
    """gate 的一個欄位，沒寫是空字串；卡在一次性跑的期間歸檔（gates.md 不在）或 gate 被刪了回 None。"""
    try:
        with open(os.path.join(gate_dir, "gates.md"), encoding="utf-8") as f:
            gates = gateowed.parse_gates(f.read())
    except FileNotFoundError:
        return None
    return next((g.get(field, "").strip() for g in gates if g["id"] == gate_id), None)


def mark_user(gate_dir, gate_id):
    """在 gate 那段加 by: user（已有 by: 行就換掉），board 與 todo 就把它當成等使用者。
    在 gates.md.lock 內重讀，還是 open 才寫：使用者可能剛在看板答掉。回鎖內讀到的 status（gates.md 或這題不在時 None），
    呼叫端只在回 open 時通知。拿不到鎖丟 safefile.GatesLockBusy。"""
    path = os.path.join(gate_dir, "gates.md")
    if not os.path.isfile(path):
        return None
    with safefile.gates_lock(path):
        status = gate_field(gate_dir, gate_id, "status")
        if status != "open":
            return status
        with open(path, encoding="utf-8") as f:
            lines = f.read().split("\n")
        head = next(i for i, line in enumerate(lines) if line.startswith("## ") and line[3:].strip() == gate_id)
        end = next((i for i in range(head + 1, len(lines)) if lines[i].startswith("## ")), len(lines))
        by = next((i for i in range(head + 1, end) if lines[i].startswith("by:")), None)
        if by is None:
            lines.insert(head + 1, "by: user")
        else:
            lines[by] = "by: user"
        safefile.write_atomic(path, "\n".join(lines))
        return status


def run(state):
    with open(os.path.join(state, JOB), encoding="utf-8") as f:
        job = json.load(f)
    # OPSX_ONESHOT_JOB 讓 opsx answer 只收這份 job 裡的題，不收 --grant 與 approval（gate 文字是 agent 寫的，不能借一次性給授權）
    try:
        rc, out, err = mechrun.run_bounded(argv(job["top"]), TIMEOUT, input=job["prompt"], cwd=job["top"],
                                           env={**os.environ, "OPSX_ONESHOT_JOB": os.path.join(state, JOB)})
        reason, detail = run_reason(out) if rc is not None else (FAILED, "逾時 %d 秒，已停掉" % TIMEOUT)
    except OSError as e:
        # 例如 launchd 的 PATH 沒有 claude：只留 traceback 的話題一直 open，Stop hook 與斷線件數都不算判斷題，沒人會知道
        rc, out, err = None, "", ""
        reason, detail = FAILED, "起不來：%s" % e
    for label, gate_dir, gate_id in job["gates"]:
        status = gate_field(gate_dir, gate_id, "status")
        if status is None:
            mechrun.log(state, "-- %s gate %s 在一次性跑的期間不在了，不轉人" % (label, gate_id))
            continue
        # 已答的題不轉人，出錯前答好的也一樣（D20）
        if status != "open":
            continue
        why = reason or UNANSWERED
        try:
            status = mark_user(gate_dir, gate_id)
        except safefile.GatesLockBusy as e:
            mechrun.log(state, "?? %s gate %s 這輪不轉人，題還 open、下一輪再判：%s" % (label, gate_id, e))
            continue
        if status != "open":
            continue
        title = "[%s] gate %s 轉給你：%s" % (label, gate_id, why)
        body = "一次性的回覆：%s" % (" ".join(last_message(out).split())[:200] or " ".join(out.split())[:200] or " ".join(err.split())[:200] or detail)
        n = subprocess.run(runtime.notify(title, body, sound="request"), stdin=subprocess.DEVNULL, capture_output=True, text=True)
        mechrun.log(state, ("?? " if n.returncode else "ok   ") + "%s gate %s 加 by: user 轉給使用者（%s）%s" % (
            label, gate_id, why, "，通知發不出去：" + " ".join((n.stderr or n.stdout).split())[:200] if n.returncode else ""))
    mechrun.log(state, "ok   一次性結束：%s" % ("exit %d，%s" % (rc, detail) if rc is not None else detail))
    return 0


def measure(scenarios):
    """每個情境目錄是一個假 repo：複製到暫存目錄，照 coordinate 的方式組 prompt 起一次一次性，印一行步數（模型回合數）、num_turns 與四個 token 欄位；
    每題的答案印到 stderr，給人對規格。一種情境失敗時印出原因，後面的照跑。讀不出 usage、is_error 或用了 0 token 就非 0 結束：
    沒登入的 claude -p 回 is_error 且 usage 全 0，真的呼叫過不會是 0。"""
    worst = 0
    for name in sorted(os.listdir(scenarios)):
        with tempfile.TemporaryDirectory() as tmp:
            top = os.path.join(os.path.realpath(tmp), name)
            shutil.copytree(os.path.join(scenarios, name), top)
            changes = os.path.join(top, "openspec", "changes")
            cards = [{"repo": name, "slug": s, "path": os.path.join(changes, s), "archived": False, "hold": None, "mode": None, "dispatch": None}
                     for s in sorted(os.listdir(changes))]
            dirs = {label: d for c in cards for label, d in todo.shells(c)}
            items = [i for i in todo.items({"cards": cards}) if i[2] == "judge"]
            if not items:
                raise ValueError("情境 %s 沒有 judge 待辦" % name)
            rows = []
            for i in items:
                card_dir = os.path.join(changes, split_label(i[0])[0])
                rows.append((i, dirs[i[0]], card_dir, ruling_note(dirs[i[0]], card_dir, i[1])))
            text, taken = prompt(top, rows)
            p = subprocess.run(argv(top, stream=True), input=text, cwd=top, capture_output=True, text=True, errors="replace")
            # 超過題數上限的題沒交給一次性，印成「沒答」會看起來像漏答（D10）
            sent = {row[0][:2] for row in taken}
            for i in items:
                got = (gate_field(dirs[i[0]], i[1], "answer") or "沒答") if i[:2] in sent else "沒放進這次"
                print("%s %s：%s" % (i[0], i[1], got), file=sys.stderr, flush=True)
        line, steps = stream_steps(p.stdout)
        if steps:
            print("%s 步驟：%s" % (name, "｜".join(steps)), file=sys.stderr, flush=True)
        try:
            result = parse_result(line)
        except ValueError as e:
            print("%s\t讀不出 usage（exit %d）：%s" % (name, p.returncode, " ".join(("%s %s" % (e, p.stderr)).split())[:400]), flush=True)
            worst = 1
            continue
        # 步數是模型回合數；num_turns 把同一回合的每個工具呼叫各算一次（gate step-count）
        cols = [name, "步數 %d" % len(steps), "num_turns %s" % result.get("num_turns", "沒印")] + usage_cols(result)[1:]
        if result["is_error"] or not any(result["usage"][k] for k in USAGE_FIELDS):
            # 步數用完這類中途失敗沒有 result，原因在 subtype 與 errors
            text = result.get("result") or "；".join(result.get("errors", []))
            cols.append("失敗（exit %d，%s）：%s" % (p.returncode, result.get("subtype", "沒有 subtype"), " ".join(text.split())[:200]))
            worst = 1
        print("\t".join(cols), flush=True)
    return worst


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("run", "measure"):
        sys.exit("usage: oneshot.py run <state> | oneshot.py measure <情境目錄>")
    sys.exit(run(sys.argv[2]) if sys.argv[1] == "run" else measure(sys.argv[2]))
