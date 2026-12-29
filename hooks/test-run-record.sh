#!/usr/bin/env bash
# PostToolUse / PostToolUseFailure（Bash）：測試指令跑完，把真實輸出交給 opsx test-record add 寫成這張卡的執行紀錄。specs/test-run-record/spec.md。
# 認不認得指令與輸出、指紋、寫哪裡全在 bin/lib/testrecord.py；這裡只取輸出、對卡（跟 commit 閘門同一套 card_slug / card_dir）。
# 對不到卡就不寫、不報錯：不在 opsx 流程裡的測試不關任何卡的事。
# 輸出：PostToolUse 只取 tool_response.stdout，測試用 console.error 印的假檔行與假總結行在 stderr，不能算進去；
# PostToolUseFailure（結束碼非 0）只有合併的 error 字串，第一行 Exit code N 之後才是輸出，這種紀錄列到的檔一律判紅。
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
cmd="$(hook_cmd)"
# 連這些字都沒有的一定不是測試指令：不起 python、不叫 git，每個 Bash 呼叫都經過這裡
printf '%s' "$cmd" | grep -qE 'vitest|pnpm[[:space:]]+test|tests/run\.sh|pytest' || exit 0
d="$(card_dir)"
[ -n "$d" ] || exit 0
ev="$(hook_event)"; failed=""
case "$ev" in
  PostToolUse) out="$(jqr '.tool_response.stdout')" ;;
  PostToolUseFailure)
    out="$(jqr '.error')"; failed=--failed
    if [[ "${out%%$'\n'*}" =~ ^Exit\ code\ [0-9]+$ ]]; then out="${out#*$'\n'}"; fi ;;
  *) exit 0 ;;
esac
rc=0
err="$(printf '%s\n' "$out" | bash "$OPSX_ROOT/bin/opsx" test-record add --source hook ${failed:+"$failed"} --card "$(card_slug)" --repo "$(hook_cwd)" --cmd "$cmd" 2>&1 >/dev/null)" || rc=$?
# 退出 3 是不是測試指令或認不得輸出，本來就不寫；其中跑了測試卻帶 shell 運算子的（design D35），或指令認得、輸出認不得的
# （放背景跑、逾時轉背景，design D38），agent 會以為記到了，當下就說。其他失敗要讓 agent 知道這次沒有紀錄
# 每檔加總對不上總數、沒有每檔結果、檔不存在或在範圍外、兩行以上總結行、或檔裡沒有測試定義的，原因只在 err 裡，要原樣交給 agent 才知道怎麼重跑。
if [ "$rc" = 3 ]; then
  case "$err" in
    *shell\ 運算子*|*不認得的*輸出*) ctx "$ev" "opsx 測試紀錄：這次沒記到，要前景單獨跑同一條測試指令（不放背景，不接管線、重導、串接或 cd），commit 閘門才認得。" ;;
    *對不上*|*沒有每檔結果*|*不在這次指令的範圍內*|*行總結行*|*沒有測試定義*|*解析不了*|*讀不了*) ctx "$ev" "opsx 測試紀錄：這次沒記到。${err}" ;;
  esac
elif [ "$rc" != 0 ]; then
  ctx "$ev" "opsx 測試紀錄沒寫進去（退出 ${rc}）：${err}。這次測試不算數，修好後重跑同一條測試指令。"
else
  # 寫了紀錄，但沒有每檔結果，commit 閘門用不到（design D4）；或有檔整檔跳過、看不出是哪個，要加 -rs 重跑
  case "$err" in *不算任何檔*|*整檔跳過*) ctx "$ev" "opsx 測試紀錄：${err}" ;; esac
fi
exit 0
