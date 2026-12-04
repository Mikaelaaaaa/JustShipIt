"""HTTP issue 平台來源：讀 sources.toml 的 [[api]] 表，一張表一個平台，欄位名與路徑都在設定，程式不認得任何平台。

    api.py list <sources.toml>                       每張表、每個 project 照 cursor 拉完列表，印 item 行；表撈完印 {"listed": name, "statuses": […]}
    api.py state <sources.toml> <name> <project> <id>  GET 單張，印它的 status 原值；失敗寫 stderr、退出 1

只留 assignees 含 assignee、status 在 statuses 的 issue；每張再 GET 單張取留言，接在內文後面一則一行。
設定或回應不對印 {"error", "name"} 一行、跳過那張表，其他表照跑。key 只放在 Authorization header，不進 URL 與任何輸出。
沒有 [[api]] 就什麼都不印。specs/api-source。
"""
from __future__ import annotations

import json
import re
import sys
import tomllib
import urllib.error
import urllib.parse
import urllib.request

NAME = re.compile(r"^[a-z][a-z0-9]*$")
# 既有 source 鍵的前綴：api 的 name 撞到就分不出卡從哪來
RESERVED = {"gitlab", "github", "obsidian", "shortcut", "me", "paste", "agent", "audit", "deepen"}
SLUG_MAX = 32
REQUIRED = {"name": str, "base_url": str, "token_file": str, "list_path": str, "issue_path": str,
            "projects": list, "assignee": str, "statuses": list, "limit": int, "fields": dict}
FIELDS = ("items", "next_cursor", "cursor_param", "id", "key", "title", "body", "status", "assignees", "updated",
          "comments", "comment_author", "comment_time", "comment_body")
USER_AGENT = "opsx-sync"


class ApiError(Exception):
    pass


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
    if not NAME.match(table["name"]) or table["name"] in RESERVED:
        raise ApiError("name 要是小寫英文開頭的英數字、不能是 %s，現在是：%r" % ("／".join(sorted(RESERVED)), table["name"]))
    for key in ("projects", "statuses"):
        if not all(isinstance(v, str) for v in table[key]):
            raise ApiError("%s 要是字串陣列，現在是：%r" % (key, table[key]))
    if "path" in table and not isinstance(table["path"], str):
        raise ApiError("path 要是字串，現在是：%r" % (table["path"],))
    for key in FIELDS:
        if not isinstance(table["fields"].get(key), str):
            raise ApiError("fields.%s 要是字串，現在是：%r" % (key, table["fields"].get(key)))
    for key, names in (("list_path", {"project": "p"}), ("issue_path", {"project": "p", "id": "i"})):
        try:
            table[key].format(**names)
        except (KeyError, IndexError, ValueError) as e:
            raise ApiError("%s 只能用 %s 佔位，現在是：%r" % (key, "、".join("{%s}" % n for n in names), table[key])) from e


def read_token(table: dict) -> str:
    try:
        with open(table["token_file"], encoding="utf-8") as f:
            token = f.read().strip()
    except OSError as e:
        raise ApiError("token_file %s 讀不了：%s" % (table["token_file"], e.strerror)) from e
    if not token:
        raise ApiError("token_file %s 是空的" % table["token_file"])
    return token


def get(url: str, token: str):
    req = urllib.request.Request(url, headers={"Authorization": "Bearer %s" % token, "User-Agent": USER_AGENT,
                                               "Accept": "application/json"})
    try:
        with OPENER.open(req, timeout=60) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        # 上游把 header 回顯在錯誤頁上也不能讓 key 進 sync.log
        body = e.read().decode("utf-8", "replace")[:200].replace(token, "<key>")
        raise ApiError("GET %s 回 HTTP %d：%s" % (url, e.code, body)) from e
    except OSError as e:
        raise ApiError("GET %s 失敗：%s" % (url, getattr(e, "reason", e))) from e
    try:
        return json.loads(raw)
    except (json.JSONDecodeError, UnicodeDecodeError) as e:
        raise ApiError("GET %s 回的不是 JSON：%s" % (url, raw[:200].decode("utf-8", "replace").replace(token, "<key>"))) from e


def pick(obj, field: str, kinds: tuple, url: str):
    if not isinstance(obj, dict) or field not in obj:
        raise ApiError("GET %s 的回應沒有 %s 欄位" % (url, field))
    if not isinstance(obj[field], kinds) or isinstance(obj[field], bool):
        raise ApiError("GET %s 的回應 %s 不是 %s：%r" % (url, field, "／".join(k.__name__ for k in kinds), obj[field]))
    return obj[field]


def issue_url(table: dict, project: str, issue_id) -> str:
    return table["base_url"].rstrip("/") + table["issue_path"].format(
        project=urllib.parse.quote(project, safe=""), id=urllib.parse.quote(str(issue_id), safe=""))


def slug_for(name: str, key: str) -> str:
    """<name>-<key 小寫>，非英數併成一個 -，不超過 32 字，截斷後去掉結尾的 -（規則同 sources.slug_for）。"""
    return re.sub(r"[^a-z0-9]+", "-", ("%s-%s" % (name, key)).lower())[:SLUG_MAX].rstrip("-")


def comment_line(c, f: dict, url: str) -> str:
    author = pick(c, f["comment_author"], (str,), url)
    when = pick(c, f["comment_time"], (str,), url)
    text = pick(c, f["comment_body"], (str,), url)
    return "%s · %s：%s" % (author, when, " ".join(text.split()))


def item(table: dict, project: str, issue: dict, token: str, url: str) -> dict:
    f = table["fields"]
    issue_id = pick(issue, f["id"], (str, int), url)
    key = str(pick(issue, f["key"], (str, int), url))
    detail_url = issue_url(table, project, issue_id)
    comments = pick(get(detail_url, token), f["comments"], (list,), detail_url)
    # 沒有內文的 issue 平台回 null
    body = pick(issue, f["body"], (str, type(None)), url) or ""
    lines = [comment_line(c, f, detail_url) for c in comments]
    updated = pick(issue, f["updated"], (str,), url)
    return {
        "source": "%s:%s" % (table["name"], key), "slug": slug_for(table["name"], key),
        "title": " ".join(pick(issue, f["title"], (str,), url).split()),
        "body": "\n\n".join(filter(None, (body.strip(), "\n".join(lines)))),
        "path": table.get("path"), "type": "功能", "updated_at": updated,
        "evidence": "- %s:%s · %s" % (table["name"], key, detail_url),
        "extra": {"upstream_updated": updated, "upstream_project": project, "upstream_id": issue_id},
    }


def table_items(table: dict, token: str) -> list[dict]:
    f = table["fields"]
    out = []
    for project in table["projects"]:
        base = table["base_url"].rstrip("/") + table["list_path"].format(project=urllib.parse.quote(project, safe=""))
        cursor = None
        while True:
            query = {"limit": table["limit"]}
            if cursor is not None:
                query[f["cursor_param"]] = cursor
            url = "%s?%s" % (base, urllib.parse.urlencode(query))
            page = get(url, token)
            for issue in pick(page, f["items"], (list,), url):
                if (table["assignee"] in pick(issue, f["assignees"], (list,), url)
                        and pick(issue, f["status"], (str,), url) in table["statuses"]):
                    out.append(item(table, project, issue, token, url))
            cursor = page.get(f["next_cursor"])
            if cursor is None:
                break
    return out


def tables(toml: str) -> list:
    with open(toml, "rb") as fh:
        found = tomllib.load(fh).get("api", [])
    if not isinstance(found, list):
        raise ApiError("api 要寫成 [[api]] 表的陣列，現在是：%r" % (found,))
    return found


def label(table, n: int) -> str:
    return table["name"] if isinstance(table, dict) and isinstance(table.get("name"), str) else "api[%d]" % n


def list_all(toml: str) -> None:
    try:
        found = tables(toml)
    except (tomllib.TOMLDecodeError, ApiError) as e:
        print(json.dumps({"error": "%s：%s" % (toml, e), "name": "sources"}, ensure_ascii=False))
        return
    for n, table in enumerate(found):
        name = label(table, n)
        try:
            if not isinstance(table, dict):
                raise ApiError("要是表，現在是：%r" % (table,))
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
