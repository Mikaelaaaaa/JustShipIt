"""health.py <healthz url> [<board-token 檔>]：open-board.sh 與 opsx stop --board 共用的看板 server 身分判讀。

印 healthz 回的 pid（app 是 opsx-board）；app 是 opsx-board 但沒有整數 pid 的舊版印 legacy；
有人在聽卻沒有有效回應（逾時、連線被重設、空回應）印 noanswer；連線被拒、回的不是 opsx-board 的 JSON 什麼都不印。
給了 board-token 檔時，healthz 的 token_fp 要等於檔案 token 的 sha256 前 12 hex 才印 pid，不等（含沒回 token_fp 的舊版）印 token-mismatch。
一律結束碼 0。不走 proxy：問的是 127.0.0.1。
"""

import hashlib
import http.client
import json
import pathlib
import sys
import urllib.error
import urllib.request


def main() -> None:
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(sys.argv[1], timeout=1) as r:
            d = json.load(r)
    except urllib.error.HTTPError:
        return
    except (OSError, http.client.HTTPException, ValueError) as e:
        err = e.reason if isinstance(e, urllib.error.URLError) else e
        # 連線被拒是沒人在聽；其他連線層錯誤是有人在聽卻不回，可能是卡住的自家 server
        if isinstance(err, (TimeoutError, ConnectionError)) and not isinstance(err, ConnectionRefusedError):
            print("noanswer")
        return
    if not (isinstance(d, dict) and d.get("app") == "opsx-board"):
        return
    if not isinstance(d.get("pid"), int):
        print("legacy")
        return
    if len(sys.argv) > 2:
        token = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8").strip()
        if d.get("token_fp") != hashlib.sha256(token.encode()).hexdigest()[:12]:
            print("token-mismatch")
            return
    print(d["pid"])


main()
