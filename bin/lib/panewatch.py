"""pane 監看（watcher）：訂 herdr 的 pane 事件，卡片 pane 進入 blocked 時經協調者的 channel 送一行。

卡在權限提示的 pane 不會觸發 Stop hook，協調者只能靠這裡知道。同時只有一個 watcher（pane-watch.lock 的 flock）；
herdr 連線斷了就記一行結束，不重連，由 coordinate 下一輪補起。opsx lead 與 coordinate 都經 start() 起它。
用法：panewatch.py watch <state dir> | panewatch.py ensure <state dir>（不在跑就在背景起一個）
規則：openspec/specs/opsx-pane-watch/spec.md。
"""
import datetime
import fcntl
import json
import os
import socket
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import chain  # noqa: E402
import coordq  # noqa: E402
import jsonfile  # noqa: E402
import runtime  # noqa: E402
import safefile  # noqa: E402

LOCK = "pane-watch.lock"
OUT = "pane-watch.out"
# herdr 自己設的環境變數；launchd 起的 coordinate 沒有它，用 herdr 的預設位置
SOCKET_ENV = "HERDR_SOCKET_PATH"
DEFAULT_SOCKET = "~/.config/herdr/herdr.sock"
# 連線與等 herdr 回第一行的秒數；訂閱之後的事件流不設逾時
CONNECT_TIMEOUT = 5
BLOCKED = "[%s] 卡住：pane 在等確認（herdr blocked）"
GONE = "?? pane-watch：herdr 連線斷了，等 coordinate 補起"


class HerdrError(Exception):
    """herdr 回了錯誤，或推來讀不懂的行。"""


class Herdr:
    """herdr socket：一個連線一個 request。events.subscribe 之後那條連線只推事件，
    所以補訂新 pane 是開一條新連線、訂全部的 pane。"""

    def __init__(self, path):
        self.path = path

    def call(self, method, params, after):
        """送一個 request、讀第一行回應；回 (連線的檔案物件, result)。after 是讀完回應之後這條連線的逾時秒數，None 是不逾時。
        關掉回傳的檔案物件才真的關掉連線。"""
        s = socket.socket(socket.AF_UNIX)
        s.settimeout(CONNECT_TIMEOUT)
        f = None
        try:
            s.connect(self.path)
            f = s.makefile("rwb")
            f.write((json.dumps({"id": "pane-watch", "method": method, "params": params}) + "\n").encode("utf-8"))
            f.flush()
            raw = f.readline()
            try:
                answer = json.loads(raw)
            except json.JSONDecodeError as e:
                raise HerdrError("%s 回的不是 JSON：%r" % (method, raw[:200])) from e
            if "result" not in answer:
                raise HerdrError("%s 失敗：%s" % (method, raw[:200].decode("utf-8", "replace")))
            s.settimeout(after)
        except (OSError, HerdrError):
            if f is not None:
                f.close()
            s.close()
            raise
        s.close()
        return f, answer["result"]

    def panes(self):
        f, result = self.call("pane.list", {}, CONNECT_TIMEOUT)
        f.close()
        return [p["pane_id"] for p in result["panes"]]

    def subscribe(self, pane_ids):
        subs = [{"type": "pane.created"}] + [{"type": "pane.agent_status_changed", "pane_id": p} for p in pane_ids]
        # 事件可能隔很久才來，訂閱之後不逾時
        f, _ = self.call("events.subscribe", {"subscriptions": subs}, None)
        return f


def log(state, msg):
    line = "%s %s" % (datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"), msg)
    with safefile.open_append(os.path.join(state, "coordinator.log")) as f:
        f.write(line + "\n")


def agent_of(pane):
    """herdr agent list 裡 pane id 是 pane 的那個 agent；沒有回 None，叫不通或讀不懂丟 HerdrError。"""
    rc, out, err = coordq.run(runtime.list_agents())
    if rc != 0:
        raise HerdrError("herdr agent list 失敗（rc %d）：%s" % (rc, coordq.one_line(err or out)[:200]))
    try:
        agents = json.loads(out)["result"]["agents"]
    except (json.JSONDecodeError, KeyError, TypeError) as e:
        raise HerdrError("herdr agent list 讀不懂：%r" % out[:200]) from e
    return next((a for a in agents if a.get("pane_id") == pane), None)


def card_of(state, pane, agent):
    """dispatch.json 裡 pane 是它的條目 key（<repo>/<slug>）；沒有回 None。收到事件當下才讀：dispatch 寫條目可能晚於 pane 建立。
    挑法跟 coordinate.live_panes 一樣（D15）：停掉的、已交給子卡（handed_to）的、feature session（<repo>/@<feature>）的不算；
    herdr 會重用 pane id，所以只認 agent 的 cwd 在條目 worktree 底下的；剩多筆時取 started_at 最晚的。"""
    if agent is None:
        return None
    alive = []
    for key, entry in jsonfile.load(os.path.join(state, "dispatch.json")).items():
        if (entry.get("pane") != pane or key.split("/", 1)[-1].startswith("@") or entry.get("handed_to")
                or not chain.session_alive(entry) or not entry.get("worktree") or not chain.in_worktree(agent, entry["worktree"])):
            continue
        # 沒有 started_at 的舊條目當成最早寫的
        alive.append((entry.get("started_at") or "", key))
    return max(alive)[1] if alive else None


def report(state, pane):
    """照 coordinate.deliver 的結果表：channel 收不到發桌面通知，逾時或其他錯只記 log；不重送，下一次 blocked 會再送。"""
    key = card_of(state, pane, agent_of(pane))
    if key is None:
        return
    line = BLOCKED % key
    result, why = coordq.channel(state, line)
    if result == "sent":
        log(state, "ok   pane-watch channel 收下 %s" % line)
        return
    if result == "unavailable":
        log(state, "?? pane-watch：%s 送不進 channel，改發桌面通知：%s" % (line, why))
        rc, out, err = coordq.run(runtime.notify(coordq.lost_title(line), "pane %s" % pane, sound="request"))
        if rc != 0:
            log(state, "?? pane-watch：%s 的桌面通知也發不出去：%s" % (line, coordq.one_line(err or out)[:200]))
        return
    log(state, "?? pane-watch：%s 送不出去：%s" % (line, why))


def parse(raw):
    """herdr 推來的一行，回 (事件種類, pane id, agent 狀態)；pane_created 沒有狀態，是 None。
    格式照 herdr api schema（protocol 22）：
    {"event":"pane_created","data":{"type":"pane_created","pane":{"pane_id":…}}}
    {"event":"pane.agent_status_changed","data":{"pane_id":…,"agent_status":"blocked",…}}"""
    try:
        event = json.loads(raw)
        kind, data = event["event"], event["data"]
        if kind == "pane_created":
            return kind, data["pane"]["pane_id"], None
        if kind == "pane.agent_status_changed":
            return kind, data["pane_id"], data["agent_status"]
    except (json.JSONDecodeError, KeyError, TypeError) as e:
        raise HerdrError("讀不懂的事件：%r" % raw[:200]) from e
    raise HerdrError("沒訂過的事件 %s：%r" % (kind, raw[:200]))


def follow(state, herdr):
    """讀事件直到 herdr 斷線；回斷線的原因。補訂時重新列 pane：herdr 對已關掉的 pane 回 pane_not_found。"""
    stream = herdr.subscribe(herdr.panes())
    try:
        while True:
            raw = stream.readline()
            if not raw:
                return "讀到結尾"
            kind, pane, status = parse(raw)
            if kind == "pane_created":
                new = herdr.subscribe(herdr.panes())
                stream.close()
                stream = new
            elif status == "blocked":
                report(state, pane)
    finally:
        stream.close()


def watch(state, herdr):
    with safefile.open_lock(os.path.join(state, LOCK)) as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 0
        try:
            why = follow(state, herdr)
        except (OSError, HerdrError) as e:
            why = str(e) or type(e).__name__
        log(state, "%s（%s）" % (GONE, why))
    return 0


def running(state):
    """試拿鎖：拿得到就是沒有 watcher 在跑（拿到的鎖關檔時就放掉）。不看 pid。"""
    with safefile.open_lock(os.path.join(state, LOCK)) as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
    return False


def start(state):
    """在背景起一個 watcher，輸出接到 pane-watch.out；log 是 symlink 時 open_append 丟 SymlinkRefused，不起。叫的人不等它。"""
    with safefile.open_append(os.path.join(state, OUT)) as out:
        subprocess.Popen([sys.executable, "-I", os.path.abspath(__file__), "watch", state],
                         stdin=subprocess.DEVNULL, stdout=out, stderr=out, start_new_session=True)


def main(argv):
    if len(argv) == 3 and argv[1] == "watch":
        return watch(argv[2], Herdr(os.environ.get(SOCKET_ENV) or os.path.expanduser(DEFAULT_SOCKET)))
    if len(argv) == 3 and argv[1] == "ensure":
        if not running(argv[2]):
            start(argv[2])
        return 0
    print("usage: panewatch.py watch <state dir> | panewatch.py ensure <state dir>", file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv))
