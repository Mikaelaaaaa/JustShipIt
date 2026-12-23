"""協調者的 channel MCP server：同一個使用者的程序經 127.0.0.1 TCP 交來的一行事件，推成一則 notifications/claude/channel。

stdio 上一行一則 JSON-RPC。單向 channel：不提供 tool，也不提供 permission relay。
送件端協議：一個連線一行 `<token> <事件>`，回 `ok` 或 `error: <原因>`。
用法：channelserver.py <連線檔路徑>；channelserver.py watch <claude 的 pid> 是 server 自己起的看守程序
規則：openspec/changes/board-driven-automation/subs/channel-server/specs/coordinator-channel/spec.md
"""
import hmac
import json
import os
import secrets
import socket
import subprocess
import sys
import threading
import time

NAME = "opsx-coordinator"
MAX_EVENT = 65536
# 一行最多讀這麼多：token 32 字、空白、上限多一個 byte 才看得出超過，再加換行
MAX_LINE = 32 + 1 + MAX_EVENT + 1 + 1
READ_TIMEOUT = 2
PROBE_TIMEOUT = 2
# server 結束後等幾秒再看 claude 還在不在：session 正常關掉時 claude 比 server 晚一點走
GRACE = float(os.environ.get("OPSX_CHANNEL_GRACE", "5"))
EMPTY = "error: 事件是空的"
INSTRUCTIONS = (
    'Events from opsx arrive as <channel source="%s">. Each one is a single event line about a card '
    "(stopped, gate opened, MR state). Handle it the way the lead skill says." % NAME
)
OUT_LOCK = threading.Lock()


def write_out(msg):
    data = json.dumps(msg, ensure_ascii=False).encode("utf-8") + b"\n"
    with OUT_LOCK:
        sys.stdout.buffer.write(data)
        sys.stdout.buffer.flush()


def other_server_alive(path):
    """連線檔指向的 server 對只有 token 的一行回「事件是空的」，才算還活著。"""
    try:
        with open(path, encoding="utf-8") as f:
            conn = json.load(f)
    except FileNotFoundError:
        return False
    except json.JSONDecodeError:
        return False
    except UnicodeDecodeError:
        return False
    if not isinstance(conn, dict) or type(conn.get("port")) is not int or not isinstance(conn.get("token"), str):
        return False
    try:
        with socket.create_connection(("127.0.0.1", conn["port"]), timeout=PROBE_TIMEOUT) as s:
            s.sendall(conn["token"].encode("utf-8") + b"\n")
            answer = s.makefile("rb").readline()
    except ConnectionError:
        return False
    except TimeoutError:
        return False
    return answer.rstrip(b"\n") == EMPTY.encode("utf-8")


def write_conn_file(path, port, token):
    tmp = "%s.tmp.%d" % (path, os.getpid())
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        os.fchmod(f.fileno(), 0o600)
        json.dump({"port": port, "token": token}, f)
    os.replace(tmp, path)


def judge(raw, token):
    """回 (要推的事件或 None, 回給送件端的那一行)。"""
    head, sep, rest = raw.partition(b" ")
    if not hmac.compare_digest(head, token.encode("utf-8")):
        return None, "error: token 不對或缺"
    if not rest:
        return None, EMPTY
    if len(rest) > MAX_EVENT:
        return None, "error: 事件超過 %d bytes" % MAX_EVENT
    try:
        return rest.decode("utf-8"), "ok"
    except UnicodeDecodeError:
        return None, "error: 事件不是 UTF-8"


def serve_one(conn, token):
    conn.settimeout(READ_TIMEOUT)
    try:
        raw = conn.makefile("rb").readline(MAX_LINE)
    except TimeoutError:
        return
    except ConnectionResetError:
        return
    if not raw.endswith(b"\n") and len(raw) < MAX_LINE:
        return  # 送件端沒送完一行就斷了
    event, answer = judge(raw.rstrip(b"\n"), token)
    if event is not None:
        write_out({"jsonrpc": "2.0", "method": "notifications/claude/channel",
                   "params": {"content": event, "meta": {}}})
    try:
        conn.sendall(answer.encode("utf-8") + b"\n")
    except BrokenPipeError:
        return
    except ConnectionResetError:
        return


def accept_loop(srv, token):
    while True:
        conn, _ = srv.accept()
        with conn:
            serve_one(conn, token)


def answer_request(msg):
    if "id" not in msg:
        return  # 通知（notifications/initialized 等）不回
    method = msg["method"]
    if method == "initialize":
        result = {
            "protocolVersion": msg["params"]["protocolVersion"],
            "capabilities": {"experimental": {"claude/channel": {}}},
            "serverInfo": {"name": NAME, "version": "1"},
            "instructions": INSTRUCTIONS,
        }
        write_out({"jsonrpc": "2.0", "id": msg["id"], "result": result})
    elif method == "ping":
        write_out({"jsonrpc": "2.0", "id": msg["id"], "result": {}})
    elif method == "tools/list":
        write_out({"jsonrpc": "2.0", "id": msg["id"], "result": {"tools": []}})
    else:
        write_out({"jsonrpc": "2.0", "id": msg["id"],
                   "error": {"code": -32601, "message": "method not found: %s" % method}})


def start_watcher():
    """起看守程序，它的 stdin 是 pipe 的讀端。寫端只有這個 server 開著：server 不管怎麼結束（含 SIGKILL），kernel 都會關掉它，看守就讀到結尾。"""
    r, _ = os.pipe()
    subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "watch", str(os.getppid())],
                     stdin=r, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    os.close(r)


def watch(claude_pid):
    """server 結束而 claude 還在，就是頻道斷了（/login 換帳號會這樣）：叫 coordinate 馬上跑一輪，由它探測、發斷線通知。"""
    sys.stdin.buffer.read()
    time.sleep(GRACE)
    try:
        os.kill(claude_pid, 0)
    except ProcessLookupError:
        return 0
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    return subprocess.run(["bash", os.path.join(root, "bin", "opsx"), "coordinate", "--kick"]).returncode


def main(argv):
    if len(argv) == 3 and argv[1] == "watch":
        sys.exit(watch(int(argv[2])))
    if len(argv) != 2:
        sys.exit("用法：channelserver.py <連線檔路徑>")
    path = argv[1]
    if other_server_alive(path):
        sys.exit("channel server：%s 指向的 server 還活著，不起第二個" % path)
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.bind(("127.0.0.1", 0))
    srv.listen(8)
    token = secrets.token_hex(16)
    write_conn_file(path, srv.getsockname()[1], token)
    start_watcher()
    threading.Thread(target=accept_loop, args=(srv, token), daemon=True).start()
    for raw in sys.stdin.buffer:
        try:
            msg = json.loads(raw)
        except json.JSONDecodeError as e:
            write_out({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error: %s" % e}})
            continue
        answer_request(msg)
    remove_own_conn_file(path, token)


def remove_own_conn_file(path, token):
    """連線檔裡的 token 是自己的才刪；別支 server 換上的連線檔不動（D11）。"""
    try:
        with open(path, "rb") as f:
            conn = json.loads(f.read())
    except FileNotFoundError:
        return  # 有人先刪了，要的結果一樣
    except json.JSONDecodeError:
        return  # 讀不懂的不是自己寫的
    except UnicodeDecodeError:
        return
    if isinstance(conn, dict) and conn.get("token") == token:
        os.remove(path)


if __name__ == "__main__":
    main(sys.argv)
