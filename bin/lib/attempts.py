"""叫 agent 修 MR（/opsx-workflow:babysit）的次數，drive 與協調者共用。

存在 <state>/babysit-attempts.json：{"<repo>/<slug>": {"head": "<sha>", "reasons": {"<原因>": {"n": 1, "at": "<ISO>", "gate": "<gate id>"}}}}。
同一個 MR head 的同一個原因最多叫 LIMIT 次，還沒好就在卡上開 gate；head 換了從 0 算。

命令列（drive 用）：
    attempts.py next <state> <repo/slug> <卡目錄> <head> <原因> <MR 網址>   印 call、gate、hold，或 busy（要開 gate 但 gates.md.lock 拿不到）
    attempts.py took <state> <repo/slug> <head> <原因>                      記一次
"""
import datetime
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jsonfile  # noqa: E402
import late  # noqa: E402
import safefile  # noqa: E402

LIMIT = 2
# agent 自己修得了的原因（mr_json 的 stuck 值）；canceled、manual、draft、已關閉要人決定
FIXABLE = ("CI 紅", "衝突", "要求修改")
RETRY = "再試"


def path(state):
    return os.path.join(state, "babysit-attempts.json")


def now_iso():
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def reasons_of(d, key, head):
    entry = d.get(key)
    return entry["reasons"] if entry and entry["head"] == head else {}


class Took:
    """jsonfile.update 的 mutate：這個 head 的這個原因多叫一次。"""

    def __init__(self, key, head, reason, at):
        self.key, self.head, self.reason, self.at = key, head, reason, at

    def __call__(self, d):
        reasons = reasons_of(d, self.key, self.head)
        rec = reasons.get(self.reason, {"n": 0})
        reasons[self.reason] = {**rec, "n": rec["n"] + 1, "at": self.at}
        d[self.key] = {"head": self.head, "reasons": reasons}


class Asked:
    """mutate：記下這個原因開的 gate。"""

    def __init__(self, key, head, reason, gate):
        self.key, self.head, self.reason, self.gate = key, head, reason, gate

    def __call__(self, d):
        d[self.key]["reasons"][self.reason]["gate"] = self.gate


class Restart:
    """mutate：使用者說再試，這個原因從 0 算。"""

    def __init__(self, key, head, reason):
        self.key, self.head, self.reason = key, head, reason

    def __call__(self, d):
        reasons_of(d, self.key, self.head).pop(self.reason, None)


def last_at(state, key, head):
    """這個 head 最近一次叫 agent 的時間（datetime），沒叫過回 None。"""
    times = [datetime.datetime.fromisoformat(r["at"]) for r in reasons_of(jsonfile.load(path(state)), key, head).values()]
    return max(times) if times else None


def took(state, key, head, reason, at=None):
    jsonfile.update(path(state), Took(key, head, reason, at or now_iso()))


def next_step(state, key, card_dir, head, reason, url):
    """call：可以再叫一次；gate：叫滿了，這次開了 gate；hold：gate 開過了，等使用者。"""
    rec = reasons_of(jsonfile.load(path(state)), key, head).get(reason)
    if rec is None or rec["n"] < LIMIT:
        return "call"
    gates_path = os.path.join(card_dir, "gates.md")
    if rec.get("gate"):
        section = late.gate_section(gates_path, rec["gate"]) or ""
        answer = re.search(r"(?m)^answer:\s*(.*)$", section)
        if not answer or not answer[1].startswith(RETRY):
            return "hold"
        jsonfile.update(path(state), Restart(key, head, reason))
        return "call"
    gate = open_gate(gates_path, head, reason, url)
    jsonfile.update(path(state), Asked(key, head, reason, gate))
    return "gate"


def open_gate(gates_path, head, reason, url):
    """拿不到 gates.md.lock 丟 safefile.GatesLockBusy；這時 next_step 還沒記 Asked，下一輪再開。"""
    with safefile.gates_lock(gates_path):
        n = 1
        while late.gate_section(gates_path, "babysit-stuck-%d" % n) is not None:
            n += 1
        gate = "babysit-stuck-%d" % n
        text = (
            "## %s\ntype: decision\nstatus: open\nopened_at: %s\n"
            "問題: MR 卡在「%s」，agent 對同一個版本修了 %d 次還沒好，怎麼辦？\n"
            "已確認: MR 的版本是 %s，這個原因已經叫過 agent %d 次\n"
            "選項: %s %d 次 | 我來處理\n證據: %s\n"
            "風險: 再試會再用掉 agent 的額度，原因沒變時多半還是修不好\n預設: 不再叫 agent，MR 留著不動\n"
        ) % (gate, now_iso(), reason, LIMIT, head[:7], LIMIT, RETRY, LIMIT, url)
        prefix = "\n" if os.path.exists(gates_path) and os.path.getsize(gates_path) else ""
        with safefile.open_append(gates_path) as f:
            f.write(prefix + text)
    return gate


def main(argv):
    if argv[0] == "next":
        try:
            print(next_step(*argv[1:7]))
        except safefile.GatesLockBusy as e:
            # drive 收到 busy 就等下一次輪詢：gate 沒開、Asked 沒記，下次再算一次
            print("attempts.py: babysit-stuck gate 沒開：%s" % e, file=sys.stderr)
            print("busy")
    elif argv[0] == "took":
        took(*argv[1:5])
    else:
        sys.exit("attempts.py: 不認得的動作 %s" % argv[0])


if __name__ == "__main__":
    main(sys.argv[1:])
