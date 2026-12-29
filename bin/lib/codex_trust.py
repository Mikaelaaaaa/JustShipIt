"""codex 是否信任現在這版 opsx hook。dispatch 派 codex autopilot 前用。

用法："$OPSX_PY" -I codex_trust.py <cwd>
  0：opsx-workflow plugin 的 hook 都在、都啟用、都 trusted（或由組織 managed）
  3：不是，stdout 印原因與每種原因的修法
  2：問不到 codex（找不到、app-server 起不來、逾時、回了錯誤），stdout 印原因

信任狀態問 codex 自己（`codex app-server` 的 hooks/list，回每支 hook 的 trustStatus），不自己算 config.toml
裡 trusted_hash 的雜湊：雜湊的算法沒有文件，codex 改版就會對不上。
"""
from __future__ import annotations

import json
import os
import shlex
import signal
import subprocess
import sys
import threading
from pathlib import Path

PLUGIN = "opsx-workflow"
OK_STATUS = ("trusted", "managed")
# 比對副本的目錄：hooks/ 與 bin/ 是 codex 跑的閘門，skills/ 是 codex worker 照著做卡的規則，其餘三個是 skill 讀的檔（design D7）
PLUGIN_DIRS = ("hooks", "bin", "skills", "references", "templates", "schemas")
try:
    TIMEOUT_S = int(os.environ.get("OPSX_CODEX_TRUST_TIMEOUT") or 20)
except ValueError:
    TIMEOUT_S = 20


class NoAnswer(Exception):
    pass


def on_alarm(signum, frame):
    raise NoAnswer("codex app-server %d 秒內沒回 hooks/list" % TIMEOUT_S)


class StderrTail:
    """另一條執行緒一直讀 codex 的 stderr：不讀的話 codex 寫滿管線就卡住，等到逾時才誤報沒回答。只留最後 500 個字給訊息用。"""

    def __init__(self, stream):
        self.tail = b""
        self.thread = threading.Thread(target=self.drain, args=(stream,), daemon=True)
        self.thread.start()

    def drain(self, stream) -> None:
        for chunk in iter(lambda: stream.read(65536), b""):
            self.tail = (self.tail + chunk)[-500:]

    def text(self) -> str:
        self.thread.join(timeout=1)
        return self.tail.decode("utf-8", "replace").strip()


def send(proc: subprocess.Popen, err: StderrTail, msg: dict) -> None:
    try:
        proc.stdin.write((json.dumps(msg) + "\n").encode())
        proc.stdin.flush()
    except OSError as e:
        raise NoAnswer("codex app-server 提前結束（%s）：%s" % (e, err.text())) from e


def response_field(obj: dict, field: str, expected: type):
    if field not in obj:
        raise NoAnswer(f"問不到 codex（回應缺欄位 {field}）")
    value = obj[field]
    if not isinstance(value, expected):
        raise NoAnswer(f"問不到 codex（回應缺欄位 {field}：格式錯誤 {value!r}）")
    return value


def reply(proc: subprocess.Popen, err: StderrTail, want_id: int) -> dict:
    for raw in proc.stdout:
        try:
            line = raw.decode("utf-8")
        except UnicodeDecodeError as e:
            raise NoAnswer("問不到 codex（app-server 的回答不是 UTF-8：%s）" % e) from e
        try:
            msg = json.loads(line)
        except json.JSONDecodeError as e:
            raise NoAnswer("codex app-server 回了不是 JSON 的一行：%s" % line.strip()[:200]) from e
        if not isinstance(msg, dict):
            raise NoAnswer(f"問不到 codex（回應缺欄位 result：格式錯誤 {msg!r}）")
        if msg.get("id") != want_id:
            continue
        if "error" in msg:
            raise NoAnswer("codex app-server 回錯誤：%s" % msg["error"])
        return response_field(msg, "result", dict)
    raise NoAnswer("codex app-server 沒回答就結束了：%s" % err.text())


def list_hooks(cwd: str) -> list:
    try:
        proc = subprocess.Popen(["codex", "app-server"], cwd=cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE)
    except FileNotFoundError as e:
        raise NoAnswer("PATH 上找不到 codex") from e
    except OSError as e:
        raise NoAnswer("codex 跑不起來：%s" % e) from e
    err = StderrTail(proc.stderr)
    signal.signal(signal.SIGALRM, on_alarm)
    signal.alarm(TIMEOUT_S)
    try:
        send(proc, err, {"id": 1, "method": "initialize", "params": {"clientInfo": {"name": "opsx", "version": "0"}}})
        reply(proc, err, 1)
        send(proc, err, {"method": "initialized"})
        send(proc, err, {"id": 2, "method": "hooks/list", "params": {"cwds": [cwd]}})
        data = response_field(reply(proc, err, 2), "data", list)
    finally:
        signal.alarm(0)
        proc.kill()
        proc.wait()
    hooks = []
    for entry in data:
        if not isinstance(entry, dict):
            raise NoAnswer(f"問不到 codex（回應缺欄位 hooks：格式錯誤 {entry!r}）")
        for hook in response_field(entry, "hooks", list):
            if not isinstance(hook, dict):
                raise NoAnswer(f"問不到 codex（回應缺欄位 key：格式錯誤 {hook!r}）")
            response_field(hook, "key", str)
            response_field(hook, "enabled", bool)
            response_field(hook, "trustStatus", str)
            plugin = hook.get("pluginId")
            if plugin is not None:
                response_field(hook, "pluginId", str)
            if plugin and plugin.split("@")[0] == PLUGIN:
                response_field(hook, "sourcePath", str)
            hooks.append(hook)
    return hooks


def tracked_files(root: Path) -> list | None:
    # design D13：.DS_Store、編輯器暫存檔不是程式。根目錄不是 git checkout（或列不出檔）時回 None，退回整目錄比對
    try:
        out = subprocess.run(["git", "-C", str(root), "ls-files", "-z", "--", *PLUGIN_DIRS],
                             capture_output=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None
    names = [Path(n.decode()) for n in out.split(b"\0") if n]
    return names or None


def tracked_plugin_files(root: Path, names: list) -> dict:
    files = {}
    for name in names:
        path = root / name
        files[name] = (path.read_bytes(), path.stat().st_mode & 0o111) if path.is_file() else None
    return files


def plugin_files(root: Path) -> dict:
    files = {}
    for name in PLUGIN_DIRS:
        for directory, subdirs, filenames in os.walk(root / name, onerror=raise_walk_error):
            # Python generates these independently in the checkout and the installed copy.
            if "__pycache__" in subdirs:
                subdirs.remove("__pycache__")
            for filename in filenames:
                path = Path(directory) / filename
                files[path.relative_to(root)] = path.read_bytes(), path.stat().st_mode & 0o111
    return files


def raise_walk_error(error: OSError) -> None:
    raise error


PRESS_TRUST = "開一次 codex，啟動畫面「Hooks need review」選 Trust all and continue"
TRUST_ALL = "在 terminal " + PRESS_TRUST
# codex 0.174 的說明：Use `/hooks` to view and manage lifecycle hooks.
ENABLE_HOOK = "在 terminal 開一次 codex，用 /hooks 打開被停用的 opsx hook"
REINSTALL_FIX = "重跑 codex plugin add %s@%s，再%s（重裝後內容變了，要重新信任）" % (PLUGIN, PLUGIN, PRESS_TRUST)


def install_fix(root: Path) -> str:
    return "在 terminal 跑 codex plugin marketplace add %s 與 codex plugin add %s@%s，再%s" % (
        shlex.quote(str(root)), PLUGIN, PLUGIN, PRESS_TRUST)


def problems(hooks: list, root: Path) -> list:
    """每條是 (原因, 修法)。四種原因的修法不同，放在一起才不會跟 dispatch 的訊息對不上（design D1）。"""
    mine = [h for h in hooks if (h.get("pluginId") or "").split("@")[0] == PLUGIN]
    if not mine:
        # design D4：沒裝與裝了但 plugin 停用，hooks/list 都回空，修法都是重裝
        return [("codex 沒有載入 %s plugin 的 hook（沒裝或沒啟用）" % PLUGIN, install_fix(root))]
    stale = stale_copy(mine, root)
    # 副本過期時重裝後一定要重新信任，重裝的修法已含 Trust all，未信任的原因就跟著它走，Trust all 只說一次
    trust_fix = REINSTALL_FIX if stale else TRUST_ALL
    bad = []
    for h in mine:
        if not h["enabled"]:
            bad.append(("%s 被停用" % h["key"], ENABLE_HOOK))
        if h["trustStatus"] not in OK_STATUS:
            bad.append(("%s 是 %s" % (h["key"], h["trustStatus"]), trust_fix))
    return bad + stale


def stale_copy(mine: list, root: Path) -> list:
    sources = {Path(h["sourcePath"]) for h in mine}
    current = None
    names = tracked_files(root)
    for source in sorted(sources):
        if source.is_absolute() and source.parts[-2:] == ("hooks", "hooks.json") and source.is_file():
            try:
                if names is not None:
                    if tracked_plugin_files(source.parent.parent, names) == tracked_plugin_files(root, names):
                        continue
                else:
                    if current is None:
                        current = plugin_files(root)
                    if plugin_files(source.parent.parent) == current:
                        continue
            except (OSError, ValueError) as e:
                return [(f"無法比對 codex plugin 副本 {source}：{e}", REINSTALL_FIX)]
        return [(f"codex plugin 副本 {source} 與目前的 opsx 不一致", REINSTALL_FIX)]
    return []


def message(bad: list) -> str:
    fixes = list(dict.fromkeys(fix for _, fix in bad))
    return "；".join(reason for reason, _ in bad) + "。修法：" + "；".join(fixes)


def main(cwd: str) -> int:
    try:
        hooks = list_hooks(cwd)
    except NoAnswer as e:
        print(e)
        return 2
    bad = problems(hooks, Path(__file__).resolve().parents[2])
    if bad:
        print(message(bad))
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
