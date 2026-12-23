"""送給協調者 session 的事件經它的 channel server 推進 session，不經輸入框；也放判讀 Claude Code 輸入框的函式，送話給卡的地方用。

bash 的 coordinator_say 走命令列，coordinate 直接 import；兩邊共用這裡的 channel 送法，結果才判得一樣。
用法：coordq.py say <state dir> <一行> | coordq.py remember <state dir> < herdr agent get 的輸出 | coordq.py receipt <state dir> < UserPromptSubmit hook 的輸入
規則：openspec/specs/opsx-coordinate/spec.md「事件先送協調者 session，不在或卡住才發桌面通知」「Stop hook 對不到協調者時發桌面錯誤」。
"""
import json
import os
import re
import secrets
import socket
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import channelserver  # noqa: E402
import runtime  # noqa: E402
import safefile  # noqa: E402

COORDINATOR = "opsx-coordinator"
# 名字對不到活著的 pane 是錯誤，不是普通的「協調者不在」：退回桌面時標題接上這句，讓人一眼看出來
LOST = "協調者 %s 對不到活著的 pane（在它的 pane 重開 session，或跑 opsx lead）" % COORDINATOR
IDENTITY = "coordinator.json"
# 協調者 channel server 寫的連線檔（channelserver.py）：{"port", "token"}
CHANNEL = "coordinator-channel.json"
# 連上、送一行、等回話的總秒數；server 自己讀一行最多等 2 秒
CHANNEL_TIMEOUT = 3
# 協調者 session 的 UserPromptSubmit hook 寫的回執檔：一行一個回執碼，只追加，讀的時候只看尾端
RECEIPTS = "coordinator-receipts"
RECEIPT_TAIL = 65536
# 頻道事件進 session 時，hook 輸入的 prompt 就是這個標籤包著事件那一行（gate coordinator-check-2 實測）
CHANNEL_BLOCK = re.compile(r'<channel source="%s"[^>]*>\n?(.*?)\n?</channel>' % COORDINATOR, re.S)
# 回執碼每次送出另取、只有 16 進位字：去重鍵會重複出現（同一個 gate 再送一次），也可能含括號、空白
RECEIPT_MARK = re.compile(r"（回執 ([0-9a-f]{12})）$")
# 輸入框的下框線：整行橫線，或橫線中間夾一段字、結尾仍是橫線
RULE = re.compile(r"^\s*─{3,}(\s+\S(.*\S)?\s+─+)?\s*$")
# 上框線只看開頭：Claude Code 把 session 名稱畫進上框線，名稱長時畫到行尾、不留結尾橫線
TOP_RULE = re.compile(r"^\s*─{3,}")
PROMPT = "❯"
SGR = re.compile(r"\x1b\[([0-9;]*)m")


def run(argv):
    p = subprocess.run(argv, capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


def dim_flag(params, dim):
    """一個 SGR 序列套用後的 dim 狀態。38、48 的參數（38;2;r;g;b、38;5;n）要整段跳過，裡面的 2 不是 dim。"""
    codes = params.split(";") if params else ["0"]
    i = 0
    while i < len(codes):
        code = codes[i]
        if code in ("38", "48"):
            i += 5 if i + 1 < len(codes) and codes[i + 1] == "2" else 3
            continue
        if code in ("0", ""):
            dim = False
        elif code == "2":
            dim = True
        elif code == "22":
            dim = False
        i += 1
    return dim


def bright_text(line):
    """去掉 ANSI 色碼，也去掉 dim 的字。Claude Code 空輸入框裡的提示字（Press up to edit queued messages）是 dim。"""
    out, dim, pos = [], False, 0
    for m in SGR.finditer(line):
        if not dim:
            out.append(line[pos:m.start()])
        dim = dim_flag(m.group(1), dim)
        pos = m.end()
    if not dim:
        out.append(line[pos:])
    return "".join(out)


def box_span(lines):
    """lines 是去掉色碼與 dim 字的畫面行。Claude Code 的輸入框從畫面最後一行以 ❯ 開頭的行算起：
    它正上方是上框線，往下第一條框線是下框線。框線下方的狀態列、agent 樹裡的橫線不影響。
    回 (上框線, 下框線) 的行號，找不到這樣的框（在對話框裡、或不是 Claude Code）回 None。"""
    prompts = [i for i, line in enumerate(lines) if line.lstrip().startswith(PROMPT)]
    if not prompts or prompts[-1] == 0 or not TOP_RULE.match(lines[prompts[-1] - 1]):
        return None
    below = [i for i in range(prompts[-1] + 1, len(lines)) if RULE.match(lines[i])]
    if not below:
        return None
    return prompts[-1] - 1, below[0]


def box_text(screen):
    """畫面是 --format ansi：dim 的提示字不算使用者打的字。回框裡的字（折行接起來），找不到輸入框回 None。"""
    lines = [bright_text(line) for line in screen.splitlines()]
    span = box_span(lines)
    if span is None:
        return None
    body = lines[span[0] + 1:span[1]]
    return body[0].lstrip()[len(PROMPT):] + "".join(body[1:])


def box_state(screen):
    """回 empty、typed，或 unknown（找不到輸入框）。"""
    text = box_text(screen)
    if text is None:
        return "unknown"
    return "typed" if text.strip() else "empty"


def session_of(agent):
    """herdr agent get 的 result.agent 裡的 Claude session id；herdr 還沒給時是 None。"""
    return (agent.get("agent_session") or {}).get("value")


def remember(state, sid):
    """把協調者的 Claude session id 寫進 coordinator.json，SessionStart hook 憑它把名字掛回換過的 pane。
    回檔裡原本的 session id（沒有檔或讀不懂是 None）；一樣就不重寫。讀寫的 OSError 交給呼叫者。"""
    path = os.path.join(state, IDENTITY)
    try:
        with open(path) as f:
            old = json.load(f).get("session_id")
    except (FileNotFoundError, json.JSONDecodeError):
        old = None
    if old != sid:
        safefile.write_atomic(path, json.dumps({"session_id": sid}) + "\n")
    return old


def lost_title(title):
    return "%s · %s" % (title, LOST)


def one_line(text):
    return " ".join(text.splitlines())


def new_token():
    return secrets.token_hex(6)


def with_receipt(line, token):
    """事件行尾帶上這次送出的回執碼，協調者 session 的 hook 才寫得出回執。"""
    return "%s（回執 %s）" % (one_line(line), token)


def receipt_tokens(prompt):
    """UserPromptSubmit 的 prompt 裡每則協調者頻道事件行尾的回執碼；使用者打的字與沒帶回執碼的事件不算。"""
    tokens = []
    for body in CHANNEL_BLOCK.findall(prompt):
        m = RECEIPT_MARK.search(body.strip())
        if m:
            tokens.append(m.group(1))
    return tokens


def record_receipts(state, prompt):
    keys = receipt_tokens(prompt)
    if keys:
        with open(os.path.join(state, RECEIPTS), "a", encoding="utf-8") as f:
            f.write("".join(k + "\n" for k in keys))
    return keys


def receipts(state):
    """回執檔尾端 RECEIPT_TAIL bytes 裡的鍵；沒有檔是空集合。從中間切進去的第一行不算。"""
    try:
        with open(os.path.join(state, RECEIPTS), "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            f.seek(max(0, size - RECEIPT_TAIL))
            raw = f.read()
    except FileNotFoundError:
        return set()
    lines = raw.decode("utf-8", "replace").splitlines()
    if size > RECEIPT_TAIL:
        lines = lines[1:]
    return {k.strip() for k in lines if k.strip()}


def channel(state, line):
    """把一行事件交給協調者的 channel server。回 (sent | unavailable | error, 原因)：
    unavailable 是沒有連線檔、連線檔讀不懂（D30：要等協調者重開才會重寫）、port 沒人聽、token 被拒，等同協調者對不到；
    error 是連上了但逾時或回了別的，下一次再送。"""
    path = os.path.join(state, CHANNEL)
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except FileNotFoundError:
        return "unavailable", "沒有 %s" % path
    try:
        conn = json.loads(raw.decode("utf-8"))
        port, token = conn["port"], conn["token"]
    except (UnicodeDecodeError, json.JSONDecodeError, KeyError, TypeError):
        return "unavailable", "%s 讀不懂：%r" % (path, raw[:200])
    # bool 是 int 的子類，要先排掉；不合的值交給 create_connection 會丟 gaierror、OverflowError 或 OSError
    if type(port) is not int or not 0 < port < 65536 or not isinstance(token, str):
        return "unavailable", "%s 的 port 要是 1 到 65535 的整數、token 要是字串：%r" % (path, raw[:200])
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=CHANNEL_TIMEOUT) as s:
            s.sendall(("%s %s\n" % (token, one_line(line))).encode("utf-8"))
            answer = s.makefile("rb").readline().decode("utf-8").rstrip("\n")
    except ConnectionRefusedError:
        return "unavailable", "127.0.0.1:%s 沒有人在聽" % port
    except TimeoutError:
        return "error", "channel 127.0.0.1:%s 逾時 %d 秒沒回" % (port, CHANNEL_TIMEOUT)
    except ConnectionResetError:
        return "error", "channel 127.0.0.1:%s 斷線" % port
    except BrokenPipeError:
        return "error", "channel 127.0.0.1:%s 沒讀完就關了" % port
    if answer == "ok":
        return "sent", ""
    if answer.startswith("error: token"):
        return "unavailable", "channel 回：%s" % answer
    return "error", "channel 回：%s" % (answer or "（沒回話就關了）")


def probe(state):
    """只送 token、不帶事件，看 channel server 活不活著；server 回「事件是空的」算活著（回 sent），不推任何事件進 session。
    其餘結果與原因同 channel。"""
    result, why = channel(state, "")
    if why == "channel 回：" + channelserver.EMPTY:
        return "sent", ""
    return result, why


def main(argv):
    if len(argv) == 4 and argv[1] == "say":
        result, why = channel(argv[2], argv[3])
    elif len(argv) == 3 and argv[1] == "receipt":
        # stdin 是 UserPromptSubmit hook 的輸入
        record_receipts(argv[2], json.load(sys.stdin).get("prompt") or "")
        return 0
    elif len(argv) == 3 and argv[1] == "remember":
        # stdin 是 herdr agent get 的輸出；沒有 session id 退出 3
        sid = session_of(json.load(sys.stdin)["result"]["agent"])
        if not sid:
            return 3
        remember(argv[2], sid)
        return 0
    else:
        print("usage: coordq.py say <state dir> <一行> | coordq.py remember <state dir> < agent get 的輸出"
              " | coordq.py receipt <state dir> < UserPromptSubmit hook 的輸入", file=sys.stderr)
        return 64
    print(result)
    if why:
        print(why, file=sys.stderr)
    if result == "sent":
        return 0
    # channel 收不到等同協調者對不到：發桌面錯誤，發出退出 3，呼叫者當送過
    if result == "unavailable":
        rc, out, err = run(runtime.notify("[opsx] " + LOST, one_line(argv[3]), sound="request"))
        if rc == 0:
            return 3
        print((err or out).strip(), file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
