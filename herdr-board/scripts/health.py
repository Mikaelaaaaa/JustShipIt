"""health.py <healthz url>：open-board.sh 與 opsx stop --board 共用的看板 server 身分判讀。

印 healthz 回的 pid（app 是 opsx-board）；app 是 opsx-board 但沒有整數 pid 的舊版印 legacy；
有人在聽卻沒有有效回應（逾時、連線被重設、空回應）印 noanswer；連線被拒、回的不是 opsx-board 的 JSON 什麼都不印。
一律結束碼 0。不走 proxy：問的是 127.0.0.1。
"""

import http.client
import json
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
    if isinstance(d, dict) and d.get("app") == "opsx-board":
        print(d["pid"] if isinstance(d.get("pid"), int) else "legacy")


main()
