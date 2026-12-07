"""HTTP issue 平台來源：讀 sources.toml 的 [[api]] 表，一張表一個平台，欄位名與路徑都在設定，程式不認得任何平台。

    api.py list <sources.toml>                       每張表、每個 project 照 cursor 拉完列表，印 item 行；表撈完印 {"listed": name, "statuses": […]}
    api.py state <sources.toml> <name> <project> <id>  GET 單張，印它的 status 原值；單張回 404 退出 4；其他失敗寫 stderr、退出 1

只留 assignees 含 assignee、status 在 statuses 的 issue；每張再 GET 單張取留言，接在內文後面一則一行。source 鍵是 <name>:<project>:<顯示編號>。
設定、列表或分頁不對印 {"error", "name"} 一行、跳過那張表，其他表照跑；只有某一張 issue 的單張 GET 或欄位不對時，
印 {"error", "name", "source"} 一行、跳過那一張，同表其他 issue 照印。key 只放在 Authorization header，不進 URL 與任何輸出。
沒有 [[api]] 就什麼都不印。specs/api-source。
"""
from __future__ import annotations

import http.client
import json
import os
import re
import sys
import tomllib
import urllib.error
import urllib.parse
import urllib.request

NAME = re.compile(r"[a-z][a-z0-9]*")
# 既有 source 鍵的前綴：api 的 name 撞到就分不出卡從哪來；customer 是舊範本留下的 customer:<id> 卡
RESERVED = {"gitlab", "github", "obsidian", "shortcut", "me", "paste", "agent", "audit", "deepen", "customer"}
SLUG_MAX = 32
REQUIRED = {"name": str, "base_url": str, "token_file": str, "list_path": str, "issue_path": str,
            "projects": list, "assignee": str, "statuses": list, "limit": int, "fields": dict}
FIELDS = ("items", "next_cursor", "cursor_param", "id", "key", "title", "body", "status", "assignees", "updated",
          "comments", "comment_author", "comment_time", "comment_body")
USER_AGENT = "opsx-sync"
# 每個請求的秒數；同步全程抱著 sync 鎖，平台卡住時每張 issue 各等這麼久
TIMEOUT = 20


class ApiError(Exception):
    pass


class NotFound(ApiError):
    pass


GONE = 4


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """3xx 當錯誤：urllib 跟轉址時會把 Authorization 一起送到轉址目標。"""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def check(table: dict) -> None:
    for key, kind in REQUIRED.items():
        if key not in table:
            raise ApiError("缺 %s 欄位" % key)
        # bool 是 int 的子類，limit = true 不算數字
        if not isinstance(table[key], kind) or isinstance(table[key], bool):
            raise ApiError("%s 要是 %s，現在是：%r" % (key, kind.__name__, table[key]))
    if not NAME.fullmatch(table["name"]) or table["name"] in RESERVED:
        raise ApiError("name 要是小寫英文開頭的英數字、不能是 %s，現在是：%r" % ("／".join(sorted(RESERVED)), table["name"]))
    for key in ("projects", "statuses"):
        if not all(isinstance(v, str) for v in table[key]):
            raise ApiError("%s 要是字串陣列，現在是：%r" % (key, table[key]))
    if not table["base_url"].startswith(("http://", "https://")):
        raise ApiError("base_url 要以 http:// 或 https:// 開頭，現在是：%r" % table["base_url"])
    if table["limit"] < 1:
        raise ApiError("limit 至少要 1，現在是：%r" % table["limit"])
    # sync 從哪個目錄跑都要對到同一個 repo
    if "path" in table and not (isinstance(table["path"], str) and os.path.isabs(table["path"])):
        raise ApiError("path 要是絕對路徑，現在是：%r" % (table["path"],))
    for key in FIELDS:
        if not isinstance(table["fields"].get(key), str):
            raise ApiError("fields.%s 要是字串，現在是：%r" % (key, table["fields"].get(key)))
    for key, names in (("list_path", {"project": "p"}), ("issue_path", {"project": "p", "id": "i"})):
        try:
            table[key].format(**names)
        # {project.x} 拋 AttributeError、{project[a]} 拋 TypeError
        except (KeyError, IndexError, ValueError, AttributeError, TypeError) as e:
            raise ApiError("%s 只能用 %s 佔位，現在是：%r" % (key, "、".join("{%s}" % n for n in names), table[key])) from e


def read_token(table: dict) -> str:
    try:
        with open(table["token_file"], encoding="utf-8") as f:
            token = f.read().strip()
    except OSError as e:
        raise ApiError("token_file %s 讀不了：%s" % (table["token_file"], e.strerror)) from e
    if not token:
        raise ApiError("token_file %s 是空的" % table["token_file"])
    # 放進 header 前就擋：urllib 對含換行的 header 拋的 ValueError 會帶出整個 key，全形字編 header 時拋 UnicodeEncodeError
    if not token.isascii() or any(c.isspace() or not c.isprintable() for c in token):
        raise ApiError("token_file %s 的內容中間有空白、換行、控制字元或非 ASCII 字元，要只有 key 一行" % table["token_file"])
    return token


def get(url: str, token: str):
    req = urllib.request.Request(url, headers={"Authorization": "Bearer %s" % token, "User-Agent": USER_AGENT,
                                               "Accept": "application/json"})
    try:
        with OPENER.open(req, timeout=TIMEOUT) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        # 上游把 header 回顯在錯誤頁上也不能讓 key 進 sync.log；先遮再截，截斷點落在 key 中間也遮得到
        body = e.read().decode("utf-8", "replace").replace(token, "<key>")[:200]
        raise (NotFound if e.code == 404 else ApiError)("GET %s 回 HTTP %d：%s" % (url, e.code, body)) from e
    except (OSError, http.client.HTTPException) as e:
        raise ApiError("GET %s 失敗：%s" % (url, getattr(e, "reason", e))) from e
    try:
        return json.loads(raw)
    except (json.JSONDecodeError, UnicodeDecodeError) as e:
        raise ApiError("GET %s 回的不是 JSON：%s" % (url, raw.decode("utf-8", "replace").replace(token, "<key>")[:200])) from e


def pick(obj, field: str, kinds: tuple, url: str):
    if not isinstance(obj, dict) or field not in obj:
        raise ApiError("GET %s 的回應沒有 %s 欄位" % (url, field))
    if not isinstance(obj[field], kinds) or isinstance(obj[field], bool):
        raise ApiError("GET %s 的回應 %s 不是 %s：%r" % (url, field, "／".join(k.__name__ for k in kinds), obj[field]))
    return obj[field]


def issue_url(table: dict, project: str, issue_id) -> str:
    return table["base_url"].rstrip("/") + table["issue_path"].format(
        project=urllib.parse.quote(project, safe=""), id=urllib.parse.quote(str(issue_id), safe=""))


def slug_for(name: str, project: str, key: str) -> str:
    """<name>-<project>-<key> 轉小寫，非英數併成一個 -，不超過 32 字；太長時截 <name>-<project> 那段，顯示編號整段留下（同 sources.slug_for）。"""
    tail = "-" + re.sub(r"[^a-z0-9]+", "-", key.lower()).strip("-")
    head = re.sub(r"[^a-z0-9]+", "-", ("%s-%s" % (name, project)).lower()).strip("-")
    return head[: SLUG_MAX - len(tail)].rstrip("-") + tail


def comment_line(c, f: dict, url: str) -> str:
    author = pick(c, f["comment_author"], (str,), url)
    when = pick(c, f["comment_time"], (str,), url)
    text = pick(c, f["comment_body"], (str,), url)
    return "%s · %s：%s" % (author, when, " ".join(text.split()))


def item(table: dict, project: str, issue: dict, key: str, token: str, url: str) -> dict:
    f = table["fields"]
    issue_id = pick(issue, f["id"], (str, int), url)
    detail_url = issue_url(table, project, issue_id)
    comments = pick(get(detail_url, token), f["comments"], (list,), detail_url)
    # 沒有內文的 issue 平台回 null
    body = pick(issue, f["body"], (str, type(None)), url) or ""
    lines = [comment_line(c, f, detail_url) for c in comments]
    updated = pick(issue, f["updated"], (str,), url)
    return {
        "source": source_key(table, project, key), "slug": slug_for(table["name"], project, key),
        "title": " ".join(pick(issue, f["title"], (str,), url).split()),
        "body": "\n\n".join(filter(None, (body.strip(), "\n".join(lines)))),
        "path": table.get("path"), "type": "功能", "updated_at": updated,
        "evidence": "- %s · %s" % (source_key(table, project, key), detail_url),
        "extra": {"upstream_updated": updated, "upstream_project": project, "upstream_id": issue_id},
    }


def source_key(table: dict, project: str, key: str) -> str:
    return "%s:%s:%s" % (table["name"], project, key)


def table_items(table: dict, token: str) -> list[dict]:
    f = table["fields"]
    out = []
    for project in table["projects"]:
        base = table["base_url"].rstrip("/") + table["list_path"].format(project=urllib.parse.quote(project, safe=""))
        cursor, used = None, set()
        while True:
            query = {"limit": table["limit"]}
            if cursor is not None:
                query[f["cursor_param"]] = cursor
            url = "%s?%s" % (base, urllib.parse.urlencode(query))
            page = get(url, token)
            for issue in pick(page, f["items"], (list,), url):
                # 讀不到顯示編號前的錯沒有 source；讀到之後的錯帶 source，sync 才不把它當成消失去查關閉
                try:
                    assignees = pick(issue, f["assignees"], (list,), url)
                    if not all(isinstance(a, str) for a in assignees):
                        raise ApiError("GET %s 的回應 %s 要是字串陣列，現在是：%r" % (url, f["assignees"], assignees))
                    if table["assignee"] not in assignees:
                        continue
                    key = str(pick(issue, f["key"], (str, int), url))
                except ApiError as e:
                    out.append({"error": str(e), "name": table["name"]})
                    continue
                try:
                    if pick(issue, f["status"], (str,), url) in table["statuses"]:
                        out.append(item(table, project, issue, key, token, url))
                except ApiError as e:
                    out.append({"error": str(e), "name": table["name"], "source": source_key(table, project, key)})
            # 沒有這個欄位、null、空字串都是最後一頁
            cursor = page.get(f["next_cursor"])
            if cursor is None or cursor == "":
                break
            if not isinstance(cursor, str):
                raise ApiError("GET %s 的 %s 不是字串：%r" % (url, f["next_cursor"], cursor))
            if cursor in used:
                raise ApiError("GET %s 的 %s 回了用過的 cursor %r，停止分頁" % (url, f["next_cursor"], cursor))
            used.add(cursor)
    return out


def tables(toml: str) -> list:
    with open(toml, "rb") as fh:
        found = tomllib.load(fh).get("api", [])
    if not isinstance(found, list):
        raise ApiError("api 要寫成 [[api]] 表的陣列，現在是：%r" % (found,))
    return found


def label(table, n: int) -> str:
    # 不合規的 name（例如帶換行）不拿來當錯誤列的來源名
    return table["name"] if isinstance(table, dict) and isinstance(table.get("name"), str) and NAME.fullmatch(table["name"]) else "api[%d]" % n


def list_all(toml: str) -> None:
    try:
        found = tables(toml)
    except (tomllib.TOMLDecodeError, ApiError) as e:
        print(json.dumps({"error": "%s：%s" % (toml, e), "name": "sources"}, ensure_ascii=False))
        return
    names = set()
    for n, table in enumerate(found):
        name = label(table, n)
        try:
            if not isinstance(table, dict):
                raise ApiError("要是表，現在是：%r" % (table,))
            # 先擋同名再 check：前一張同名表設定壞了，state 也只會找到它
            if name in names:
                raise ApiError("name %r 跟前面的 [[api]] 重複" % name)
            names.add(name)
            check(table)
            rows = table_items(table, read_token(table))
        except ApiError as e:
            print(json.dumps({"error": str(e), "name": name}, ensure_ascii=False))
            continue
        for row in rows:
            print(json.dumps(row, ensure_ascii=False))
        print(json.dumps({"listed": name, "statuses": table["statuses"]}, ensure_ascii=False))


def state(toml: str, name: str, project: str, issue_id: str) -> int:
    try:
        table = next((t for t in tables(toml) if isinstance(t, dict) and t.get("name") == name), None)
        if table is None:
            raise ApiError("sources.toml 沒有 name = %r 的 [[api]]" % name)
        check(table)
        url = issue_url(table, project, issue_id)
        print(pick(get(url, read_token(table)), table["fields"]["status"], (str,), url))
    except NotFound as e:
        print("%s: %s" % (name, e), file=sys.stderr)
        return GONE
    except (tomllib.TOMLDecodeError, ApiError) as e:
        print("%s: %s" % (name, e), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    if sys.argv[1:2] == ["list"] and len(sys.argv) == 3:
        list_all(sys.argv[2])
    elif sys.argv[1:2] == ["state"] and len(sys.argv) == 6:
        sys.exit(state(*sys.argv[2:6]))
    else:
        sys.exit("用法：api.py list <sources.toml> | api.py state <sources.toml> <name> <project> <id>")
