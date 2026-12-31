"""問 hooks/ 底下的 PreToolUse hook 對一條指令的判決，不執行那條指令。specs/hook-probe。

用法：
    $OPSX_PY -I hookprobe.py probe <plugin 根> <hook 名> <cwd> <指令>
        印 allow 或 deny（有原因時接「：<原因>」），hook 沒輸出時印「allow：hook 沒有輸出」，
        輸出的 JSON 沒有判決欄位時印「allow：hook 沒有判決欄位」，
        超過 hooks.json 的 timeout（沒寫 600 秒）印「allow：hook 超過 <n> 秒，指令照樣會執行」；以上都退出 0。
        stderr 印實際跑的 hook 路徑。hook 不存在、不在 hooks/ 底下、不是 hooks.json 的 PreToolUse Bash hook、
        跑不起來、以任何非零碼結束（含 2），或退出 0 但輸出不是 JSON 時不印判決，stderr 印原因，退出 2。
    $OPSX_PY -I hookprobe.py input <cwd> <tool_name> <tool_input JSON>
        印 hook 讀的 PreToolUse 輸入。
    $OPSX_PY -I hookprobe.py decision|reason
        stdin 是 hook 的輸出，印判決或原因；空輸出是 allow。

tests/grant-gate-fixture.sh 也叫 input、decision 與 reason：測試餵給 hook 的跟 probe 餵的是同一份。
"""
from __future__ import annotations

import json
import math
import os
import signal
import subprocess
import sys


class Broken(Exception):
    """hook 找不到、不能跑，或輸出讀不懂：沒有判決可印。"""


def hook_input(cwd: str, tool_name: str, tool_input: dict) -> str:
    return json.dumps(dict(cwd=cwd, tool_name=tool_name, tool_input=tool_input, prompt="", hook_event_name="PreToolUse"))


def verdict(out: str) -> tuple:
    """(判決, 原因)。hook 什麼都沒印、或 JSON 沒有判決欄位就是放行，跟 Claude Code 一樣。"""
    decision, reason = stated(out)
    return decision or "allow", reason


def stated(out: str) -> tuple:
    """(hook 明說的判決或 None, 原因)。None 是沒輸出或 JSON 裡沒有判決欄位。"""
    if not out.strip():
        return None, ""
    try:
        data = json.loads(out)
    except ValueError as e:
        raise Broken("輸出不是 JSON：%s" % out.strip()[:200]) from e
    if not isinstance(data, dict):
        raise Broken("輸出不是 JSON 物件：%s" % out.strip()[:200])
    specific = data.get("hookSpecificOutput") or {}
    decision = specific.get("permissionDecision") or data.get("decision") or None
    reason = specific.get("permissionDecisionReason") or data.get("reason") or ""
    return decision, reason


DEFAULT_TIMEOUT = 600   # Claude Code 對沒寫 timeout 的 command hook 的上限（秒），https://code.claude.com/docs/en/hooks Timeouts


def timeout_limit(raw) -> float:
    """hooks.json 裡一支 hook 的 timeout 換成秒數；沒寫用 DEFAULT_TIMEOUT，不是有限正數時沒有上限可用。"""
    if raw is None:
        return DEFAULT_TIMEOUT
    if isinstance(raw, bool) or not isinstance(raw, (int, float)) or not math.isfinite(raw) or raw <= 0:
        raise Broken("hooks.json 的 timeout 不是正數：%r" % (raw,))
    return float(raw)


def bash_pretooluse(hooks: str) -> dict:
    """{hook 檔名: hooks.json 寫的 timeout，沒寫是 None}：掛在 PreToolUse、matcher 含 Bash 的 hook。
    別的檔（_lib.sh、Stop hook）沒有 Bash 判決可問。timeout 只在試問那支時才解析，別支寫壞不擋這支。"""
    try:
        with open(os.path.join(hooks, "hooks.json"), encoding="utf-8") as f:
            entries = json.load(f).get("hooks", {}).get("PreToolUse", [])
    except (OSError, ValueError, AttributeError) as e:
        raise Broken("讀不了 %s/hooks.json：%s" % (hooks, e)) from e
    names = {}
    for entry in entries:
        if "Bash" not in str(entry.get("matcher", "")).split("|"):
            continue
        for h in entry.get("hooks", []):
            names[os.path.basename(str(h.get("command", "")).strip('"'))] = h.get("timeout")
    return names


def resolve(root: str, name: str) -> tuple:
    """(hook 路徑, timeout 秒)。hook 名只收 hooks/ 正下方、hooks.json 掛在 PreToolUse Bash 的檔：probe 不能拿來跑任意腳本。"""
    hooks = os.path.realpath(os.path.join(root, "hooks"))
    path = os.path.realpath(os.path.join(hooks, name))
    if os.path.dirname(path) != hooks:
        raise Broken("%s 不在 %s/ 底下" % (name, hooks))
    if not os.path.isfile(path):
        raise Broken("沒有這支 hook：%s" % path)
    limits = bash_pretooluse(hooks)
    if os.path.basename(path) not in limits:
        raise Broken("%s 不是 hooks.json 裡 PreToolUse Bash 的 hook" % name)
    return path, timeout_limit(limits[os.path.basename(path)])


def probe(root: str, name: str, cwd: str, command: str) -> tuple:
    path, limit = resolve(root, name)
    cwd = os.path.abspath(cwd)
    print("probe-hook: 跑 %s" % path, file=sys.stderr)
    env = dict(os.environ)
    env["CLAUDE_PLUGIN_ROOT"] = root   # 判的是這次 opsx 的版本，不是環境裡已安裝那份的 _lib.sh（D20）
    env["OPSX_PROBE"] = "1"   # has_grant 只查不用，「這次」授權留給真的那一次
    try:
        proc = subprocess.Popen(["bash", path], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, text=True, cwd=cwd, env=env, start_new_session=True)
    except OSError as e:
        raise Broken("%s 跑不起來：%s" % (name, e)) from e
    try:
        out, err = proc.communicate(hook_input(cwd, "Bash", {"command": command}), timeout=limit)
    except subprocess.TimeoutExpired:
        # Claude Code 超時就中斷 hook、照樣執行指令。殺整個 process group：hook 的子行程握著 pipe 時 communicate 會一直等。
        # 用 setsid 離開 group 的子行程殺不到，所以不再讀到 pipe 關掉，只等 hook 本身結束
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        proc.stdout.close()
        proc.stderr.close()
        proc.wait()
        return "allow", "hook 超過 %g 秒，指令照樣會執行" % limit
    err = err.strip()[:500]
    # 非零退出（含 2）是 hook 出錯，不是判決（使用者 D18 沒有把 2 除外）
    if proc.returncode != 0:
        raise Broken("%s 退出 %d%s" % (name, proc.returncode, "：" + err if err else ""))
    if not out.strip():
        # 守衛放行時本來就不印東西，但沒做判斷就 exit 0 也長這樣：寫明，讓 reviewer 自己判斷（D5）
        return "allow", "hook 沒有輸出"
    try:
        decision, reason = stated(out)
    except Broken as e:
        raise Broken("%s %s" % (name, e)) from e
    if decision is None:
        return "allow", "hook 沒有判決欄位"   # Claude Code 也當放行，但跟明說 allow 分開寫（D19）
    return decision, reason


def main() -> None:
    args = sys.argv[1:]
    try:
        if args[:1] == ["probe"] and len(args) == 5:
            decision, reason = probe(*args[1:])
            print(decision + ("：" + reason if reason else ""))
        elif args[:1] == ["input"] and len(args) == 4:
            print(hook_input(args[1], args[2], json.loads(args[3])))
        elif args in (["decision"], ["reason"]):
            decision, reason = verdict(sys.stdin.read())
            print(decision if args[0] == "decision" else reason)
        else:
            print("用法：hookprobe.py probe <根> <hook> <cwd> <指令> | input <cwd> <tool> <JSON> | decision | reason", file=sys.stderr)
            sys.exit(2)
    except Broken as e:
        print("probe-hook: %s" % e, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
