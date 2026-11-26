"""codex 是否信任現在這版 opsx hook。dispatch 派 codex autopilot 前用。

用法："$OPSX_PY" -I codex_trust.py <cwd>
  0：opsx-workflow plugin 的 hook 都在、都啟用、都 trusted（或由組織 managed）
  3：不是，stdout 印原因
  2：問不到 codex（找不到、app-server 起不來、逾時、回了錯誤），stdout 印原因

信任狀態問 codex 自己（`codex app-server` 的 hooks/list，回每支 hook 的 trustStatus），不自己算 config.toml
裡 trusted_hash 的雜湊：雜湊的算法沒有文件，codex 改版就會對不上。
"""
from __future__ import annotations

import json
import signal
import subprocess
import sys

PLUGIN = "opsx-workflow"
OK_STATUS = ("trusted", "managed")
TIMEOUT_S = 20


class NoAnswer(Exception):
    pass


def on_alarm(signum, frame):
    raise NoAnswer("codex app-server %d 秒內沒回 hooks/list" % TIMEOUT_S)


def send(proc: subprocess.Popen, msg: dict) -> None:
    proc.stdin.write(json.dumps(msg) + "\n")
    proc.stdin.flush()


def reply(proc: subprocess.Popen, want_id: int) -> dict:
    for line in proc.stdout:
        try:
            msg = json.loads(line)
        except json.JSONDecodeError as e:
            raise NoAnswer("codex app-server 回了不是 JSON 的一行：%s" % line.strip()[:200]) from e
        if msg.get("id") != want_id:
            continue
        if "error" in msg:
            raise NoAnswer("codex app-server 回錯誤：%s" % msg["error"])
        return msg["result"]
    raise NoAnswer("codex app-server 沒回答就結束了：%s" % proc.stderr.read().strip()[-500:])


def list_hooks(cwd: str) -> list:
    try:
        proc = subprocess.Popen(["codex", "app-server"], cwd=cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, text=True)
    except FileNotFoundError as e:
        raise NoAnswer("PATH 上找不到 codex") from e
    signal.signal(signal.SIGALRM, on_alarm)
    signal.alarm(TIMEOUT_S)
    try:
        send(proc, {"id": 1, "method": "initialize", "params": {"clientInfo": {"name": "opsx", "version": "0"}}})
        reply(proc, 1)
        send(proc, {"method": "initialized"})
        send(proc, {"id": 2, "method": "hooks/list", "params": {"cwds": [cwd]}})
        data = reply(proc, 2)["data"]
    finally:
        signal.alarm(0)
        proc.kill()
        proc.wait()
    return [h for entry in data for h in entry["hooks"]]


def problems(hooks: list) -> list:
    mine = [h for h in hooks if (h.get("pluginId") or "").split("@")[0] == PLUGIN]
    if not mine:
        return ["codex 沒有載入 %s plugin 的 hook（沒裝或沒啟用）" % PLUGIN]
    bad = []
    for h in mine:
        if not h["enabled"]:
            bad.append("%s 被停用" % h["key"])
        elif h["trustStatus"] not in OK_STATUS:
            bad.append("%s 是 %s" % (h["key"], h["trustStatus"]))
    return bad


def main(cwd: str) -> int:
    try:
        hooks = list_hooks(cwd)
    except NoAnswer as e:
        print(e)
        return 2
    bad = problems(hooks)
    if bad:
        print("；".join(bad))
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
