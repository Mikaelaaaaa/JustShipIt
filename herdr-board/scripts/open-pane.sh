#!/usr/bin/env bash
# herdr action open-pane：在按鍵的 pane 右邊以 split 開看板的 TUI pane（manifest 的 [[panes]] board）；
# 這個 tab 已經有看板 pane 就只 focus 它，不疊第二個。鍵綁不到 pane，只綁得到 action，所以要這一層；綁法見 README 看板段。
# 只看本 tab：別的 tab 的看板 pane 要先 herdr tab focus 才跳得過去，按鍵的人要的是眼前看到看板。
set -euo pipefail
pane="${HERDR_PANE_ID:?HERDR_PANE_ID 未設：open-pane 要由 herdr action 叫}"
tab="${HERDR_TAB_ID:?HERDR_TAB_ID 未設：open-pane 要由 herdr action 叫}"
ws="${HERDR_WORKSPACE_ID:?HERDR_WORKSPACE_ID 未設：open-pane 要由 herdr action 叫}"
herdr="${HERDR_BIN_PATH:-herdr}"

# 先存起來再解析：pane list 失敗時在這裡就停，stderr 只留 herdr 自己的錯誤，不接著印 python 解析空輸出的 traceback
panes="$("$herdr" pane list --workspace "$ws")"

# label 是 manifest [[panes]] board 的 title；pane list 沒有 plugin id 可認
existing="$(python3 -I -c '
import json, sys
tab = sys.argv[1]
for p in json.load(sys.stdin)["result"]["panes"]:
    if p["tab_id"] == tab and p.get("label") == "opsx":
        print(p["pane_id"]); break
' "$tab" <<<"$panes")"

if [ -n "$existing" ]; then
  exec "$herdr" plugin pane focus "$existing"
fi
exec "$herdr" plugin pane open --plugin opsx-board --entrypoint board --placement split --direction right --target-pane "$pane" --focus
