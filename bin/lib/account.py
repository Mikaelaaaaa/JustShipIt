"""目前登入 Claude Code 的帳號，與 dispatch.json 條目記的開 session 帳號比對。規格 openspec/specs/opsx-relaunch/spec.md。

帳號在 CLAUDE_CONFIG_DIR 底下的 .claude.json（沒設時 ~/.claude.json）的 oauthAccount.accountUuid，路徑規則同 claude-trust.py。
用法：
  account.py current                     印目前帳號，讀不到印空字串
  account.py compare <dispatch.json> <key>  印 same、other 或 unknown
"""
import json
import os
import sys


def config_path():
    config_dir = os.environ.get("CLAUDE_CONFIG_DIR")
    if config_dir:
        return os.path.join(config_dir, ".claude.json")
    return os.path.expanduser("~/.claude.json")


def current():
    try:
        with open(config_path(), encoding="utf-8") as f:
            return ((json.load(f) or {}).get("oauthAccount") or {}).get("accountUuid") or ""
    except (OSError, ValueError, AttributeError):
        return ""


def compare(recorded, now):
    if not recorded or not now:
        return "unknown"
    return "same" if recorded == now else "other"


def main():
    if sys.argv[1:2] == ["current"]:
        print(current())
    elif sys.argv[1:2] == ["compare"] and len(sys.argv) == 4:
        with open(sys.argv[2], encoding="utf-8") as f:
            entry = json.load(f).get(sys.argv[3]) or {}
        print(compare(entry.get("account"), current()))
    else:
        sys.exit("用法：account.py current | compare <dispatch.json> <key>")


if __name__ == "__main__":
    main()
