"""MCP 工具授權的 action 格式：逗號分隔的完整工具名 mcp__<server>__<tool>，不收整台 server。

answer（授權）、collect（看板按鈕）、launch（settings 的 allow）共用。MCP 工具名不在 grantactions.ACTIONS：
那份是 Bash 閘門會查的動作，MCP 呼叫不經那支 hook。
server 名本身可含底線，所以 TOOL 只拿來驗證，不拿來切出 server 與 tool。
"""
from __future__ import annotations

import re

PREFIX = "mcp__"
TOOL = re.compile(r"mcp__[A-Za-z0-9_-]+__[A-Za-z0-9_-]+")


def parse(action: str) -> list[str] | None:
    """回 action 裡的工具名清單；沒有一個值以 mcp__ 開頭時不是 MCP action，回 None。

    有值以 mcp__ 開頭、但不是每個值都合格（只到 server、萬用字元、空值、空白、混了 Bash 動作）時
    raise ValueError，參數是第一個不合格的值。
    """
    values = [v.strip() for v in action.split(",")]
    if not any(v.startswith(PREFIX) for v in values):
        return None
    for v in values:
        if not TOOL.fullmatch(v):
            raise ValueError(v)
    return values
