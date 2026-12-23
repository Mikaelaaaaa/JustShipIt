"""fake 協調者 channel：127.0.0.1 上聽，token 是 t1，連線檔照 channelserver.py 的格式寫成 {"port", "token"}。
收到的每個連線記一行 channel-accept、每行事件原樣記成 `channel <整行>` 到 log。
mode 檔每個連線取走第一行決定回什麼：ok（沒檔或檔空也是）、token（回 token 錯誤）、silent（不回話，等送件端自己關）。
回 ok 的事件照協調者 session 的 UserPromptSubmit hook 那樣寫回執到 $OPSX_STATE_DIR（健康的 session）；<mode 檔>.noreceipt 存在時不寫（伺服器收下、session 沒收到）。
連線檔所在的目錄被刪掉（測試的 $FX 清掉）就退出，不必靠呼叫端的 trap 收。
用法：fake_channel.py <連線檔> <log> <mode 檔>
"""
import json
import os
import socket
import sys
import threading

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin", "lib"))
import coordq  # noqa: E402


def log(path, line):
    with open(path, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def pop_mode(path):
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        return "ok"
    if not lines:
        return "ok"
    with open(path, "w", encoding="utf-8") as f:
        f.write("".join(line + "\n" for line in lines[1:]))
    return lines[0]


def serve(c, log_path, mode_path):
    with c:
        log(log_path, "channel-accept")
        raw = c.makefile("rb").readline().decode("utf-8").rstrip("\n")
        log(log_path, "channel " + raw)
        mode = pop_mode(mode_path)
        if mode == "silent":
            c.recv(1)
        elif mode == "token" or raw.partition(" ")[0] != "t1":
            c.sendall("error: token 不對\n".encode("utf-8"))
        elif not raw.partition(" ")[2]:
            c.sendall("error: 事件是空的\n".encode("utf-8"))
        else:
            if not os.path.exists(mode_path + ".noreceipt"):
                coordq.record_receipts(os.environ["OPSX_STATE_DIR"], '<channel source="%s">\n%s\n</channel>' % (coordq.COORDINATOR, raw.partition(" ")[2]))
            c.sendall(b"ok\n")


def main(conn_path, log_path, mode_path):
    srv = socket.socket()
    srv.bind(("127.0.0.1", 0))
    srv.listen(8)
    srv.settimeout(1)
    with open(conn_path + ".tmp", "w", encoding="utf-8") as f:
        json.dump({"port": srv.getsockname()[1], "token": "t1"}, f)
    os.replace(conn_path + ".tmp", conn_path)
    home = os.path.dirname(os.path.abspath(conn_path))
    while os.path.isdir(home):
        try:
            conn, _ = srv.accept()
        except TimeoutError:
            continue
        conn.settimeout(None)
        threading.Thread(target=serve, args=(conn, log_path, mode_path), daemon=True).start()


if __name__ == "__main__":
    main(*sys.argv[1:4])
