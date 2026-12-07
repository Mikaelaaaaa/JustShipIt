"""fake HTTP issue API：127.0.0.1 上聽隨機 port，給 tests/sync-api.test.sh 用。

    api_server.py <fixture.json> <port 檔> <request log>

fixture 每次請求重讀，測試改檔就換回應，不必重起。形狀是 {"<路徑>[?<cursor>]": {"status": 200, "json": …} 或 {"status": …, "text": "…"}}，可另帶 "location" 當 Location header、"delay" 當回應前等的秒數：
列表請求帶 cursor 參數時查 "<路徑>?<cursor 值>"，沒帶查 "<路徑>"；查不到回 404。
每個請求記一行 JSON 到 request log：path、query（原字串）、authorization、user_agent。
起好後把 port 寫進 port 檔（先寫暫存檔再 rename，讀的人不會讀到半行）。
"""
from __future__ import annotations

import http.server
import json
import os
import sys
import time
import urllib.parse

CURSOR_PARAM = "cursor"


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        with open(self.server.request_log, "a", encoding="utf-8") as f:
            f.write(json.dumps({"path": url.path, "query": url.query, "authorization": self.headers.get("Authorization"),
                                "user_agent": self.headers.get("User-Agent")}, ensure_ascii=False) + "\n")
        with open(self.server.fixture, encoding="utf-8") as f:
            routes = json.load(f)
        cursor = urllib.parse.parse_qs(url.query).get(CURSOR_PARAM)
        key = url.path + ("?%s" % cursor[0] if cursor else "")
        route = routes.get(key, {"status": 404, "text": "not found: %s" % key})
        if "json" in route:
            body, kind = json.dumps(route["json"], ensure_ascii=False).encode("utf-8"), "application/json"
        else:
            body, kind = route["text"].encode("utf-8"), "text/plain"
        time.sleep(route.get("delay", 0))
        self.send_response(route["status"])
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        if "location" in route:
            self.send_header("Location", route["location"])
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def main(fixture: str, port_file: str, request_log: str) -> None:
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.fixture, server.request_log = fixture, request_log
    with open(port_file + ".tmp", "w", encoding="utf-8") as f:
        f.write(str(server.server_address[1]))
    os.replace(port_file + ".tmp", port_file)
    server.serve_forever()


if __name__ == "__main__":
    main(*sys.argv[1:4])
