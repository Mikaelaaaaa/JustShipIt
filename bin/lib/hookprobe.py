"""問 hooks/ 底下的 PreToolUse hook 對一條指令的判決，不執行那條指令。specs/hook-probe。

用法：
    $OPSX_PY -I hookprobe.py probe <plugin 根> <hook 名> <cwd> <指令>
        印 allow 或 deny（有原因時接「：<原因>」），退出 0；hook 不存在、不在 hooks/ 底下、
        非零退出或輸出不是 JSON 時 stderr 印原因，退出 2。
    $OPSX_PY -I hookprobe.py input <cwd> <tool_name> <tool_input JSON>
        印 hook 讀的 PreToolUse 輸入。
    $OPSX_PY -I hookprobe.py decision|reason
        stdin 是 hook 的輸出，印判決或原因；空輸出是 allow。

tests/grant-gate-fixture.sh 也叫 input、decision 與 reason：測試餵給 hook 的跟 probe 餵的是同一份。
"""
from __future__ import annotations

import json
import os
import subprocess
import sys


class Broken(Exception):
    """hook 找不到、不能跑，或輸出讀不懂：沒有判決可印。"""


def hook_input(cwd: str, tool_name: str, tool_input: dict) -> str:
    return json.dumps(dict(cwd=cwd, tool_name=tool_name, tool_input=tool_input, prompt="", hook_event_name="PreToolUse"))


def verdict(out: str) -> tuple:
    """(判決, 原因)。hook 什麼都沒印就是放行，跟 Claude Code 一樣。"""
    if not out.strip():
        return "allow", ""
    try:
        data = json.loads(out)
    except ValueError as e:
        raise Broken("輸出不是 JSON：%s" % out.strip()[:200]) from e
    if not isinstance(data, dict):
        raise Broken("輸出不是 JSON 物件：%s" % out.strip()[:200])
    specific = data.get("hookSpecificOutput") or {}
    decision = specific.get("permissionDecision") or data.get("decision") or "allow"
    reason = specific.get("permissionDecisionReason") or data.get("reason") or ""
    return decision, reason


def resolve(root: str, name: str) -> str:
    """hook 名只收 hooks/ 正下方的檔：probe 不能拿來跑任意腳本。"""
    hooks = os.path.realpath(os.path.join(root, "hooks"))
    path = os.path.realpath(os.path.join(hooks, name))
    if os.path.dirname(path) != hooks:
        raise Broken("%s 不在 %s/ 底下" % (name, hooks))
    if not os.path.isfile(path):
        raise Broken("沒有這支 hook：%s" % path)
    return path


def probe(root: str, name: str, cwd: str, command: str) -> tuple:
    path = resolve(root, name)
    env = dict(os.environ)
    env.setdefault("CLAUDE_PLUGIN_ROOT", root)
    try:
        run = subprocess.run(["bash", path], input=hook_input(cwd, "Bash", {"command": command}),
                             capture_output=True, text=True, cwd=cwd, env=env, check=False)
    except OSError as e:
        raise Broken("%s 跑不起來：%s" % (name, e)) from e
    if run.returncode != 0:
        raise Broken("%s 退出 %d：%s" % (name, run.returncode, run.stderr.strip()[:500]))
    try:
        return verdict(run.stdout)
    except Broken as e:
        raise Broken("%s %s" % (name, e)) from e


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
