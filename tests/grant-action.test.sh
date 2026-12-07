#!/usr/bin/env bash
# 第二級授權動作的合法值只有 grantactions.py 一份；閘門 hook 的 level2 呼叫要與它一致。
# 驗收：specs/grant-action/spec.md（第二級授權動作的合法值只有一份定義）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
HOOK="$OPSX_ROOT/hooks/opsx-grant-gate.sh"

# 每個 level2 呼叫的第一個字；函式定義是 level2() {，後面沒有空白，不會被抽到
calls_of() { grep -oE 'level2 +[^ (]+' "$1" | awk '{print $2}'; }
# 動作字是小寫字母、字與字之間單一連字號；其他寫法（底線、數字、變數、引號）代表這份檢查看不懂那個呼叫
bad_calls_of() { calls_of "$1" | grep -vE '^[a-z]+(-[a-z]+)*$' || true; }

hook_actions="$(calls_of "$HOOK" | sort -u | tr '\n' ' ')"
[ -n "$hook_actions" ] || fail "hook 裡抽不到任何 level2 呼叫"
case " $hook_actions" in *" env "*) ;; *) fail "抽到的動作要含 env：$hook_actions" ;; esac
assert_eq "$(bad_calls_of "$HOOK")" "" "hook 裡每個 level2 動作都要是小寫字母加連字號"
case " $hook_actions" in *" test-path "*) ;; *) fail "抽到的動作要含 test-path：$hook_actions" ;; esac

py_actions="$(OPSX_LIB="$OPSX_ROOT/bin/lib" python3 -I -c '
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import grantactions
print(" ".join(sorted(grantactions.ACTIONS)))')"
assert_eq "${hook_actions% }" "$py_actions" "hook 的 level2 動作集合要等於 grantactions.ACTIONS"
assert_eq "$(printf '%s' "$py_actions" | wc -w | tr -d ' ')" 9 "九個動作"
# MCP 工具名另成一類授權（mcp-grant），不進合法值、閘門 hook 也不查它
grep -q 'mcp__' "$HOOK" && fail "閘門 hook 不該查 MCP 工具名"
assert_eq "$(OPSX_LIB="$OPSX_ROOT/bin/lib" python3 -I -c '
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import grantactions, mcpgrant
print(mcpgrant.parse("push"), mcpgrant.parse("mcp__claude_ai_Claude_Docs__read"), [a for a in grantactions.ACTIONS if mcpgrant.parse(a)])')" \
  "None ['mcp__claude_ai_Claude_Docs__read'] []" "Bash 動作不是 MCP action，MCP 工具名不在 ACTIONS"

# 抽取要抓得到壞呼叫：帶底線、數字、變數的動作字，不能被默默略過；連字號是合法寫法
BAD="$FX/hook-bad.sh"; cp "$HOOK" "$BAD"
printf 'level2 db_seed "seed"\nlevel2 npm2 "x"\nlevel2 "$act" "dyn"\nlevel2 test-path "ok"\n' >> "$BAD"
assert_eq "$(bad_calls_of "$BAD" | wc -l | tr -d ' ')" 3 "三個壞呼叫都要被抓到"
bad_calls_of "$BAD" | grep -qx 'test-path' && fail "帶連字號的合法動作不算壞呼叫"

# 抽屜的授權按鈕要看 waiting.options 才畫：沒有授權選項的 gate（merge、表外 action）不能出現必失敗的按鈕
WEB="$OPSX_ROOT/herdr-board/web/index.html"
for opt in '這次' '這張卡' '這個 repo 永遠'; do
  grep -qF "has('${opt}')" "$WEB" || fail "抽屜的授權按鈕要依 options 含「${opt}」才畫"
done
# MCP action 格式不對只給拒絕時，抽屜要列出 collect 給的 action_error（mcp-grant D31）
grep -qF "w.action_error" "$WEB" || fail "抽屜要顯示 waiting.action_error"
grep -qF "w.action==='merge'" "$WEB" && fail "抽屜不該再用 action==='merge' 決定按鈕，改看 options"
echo ok
