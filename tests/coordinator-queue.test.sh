#!/usr/bin/env bash
# bin/lib/coordq.py：事件經協調者的 channel 送，不讀輸入框、不排隊；也測判讀 Claude Code 輸入框的 box_state（送話給卡的地方用）。
# 驗收：openspec/specs/opsx-coordinate/spec.md「事件先送協調者 session，不在或卡住才發桌面通知」「Stop hook 對不到協調者時發桌面錯誤」，
# REMOVED「協調者輸入框有字時事件排隊，空了合成一則送出」的「不再寫出佇列檔（反例）」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr
export OPSX_FAKE_LOG="$FX/herdr.log"; : > "$OPSX_FAKE_LOG"
PY="$(cat "$OPSX_STATE_DIR/python")"
CHAN="$OPSX_STATE_DIR/coordinator-channel.json"
SAMPLE="$OPSX_ROOT/tests/fakes/herdr-samples/agent-read.txt"
fake_channel "$FX/chan.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
# 沒人在聽的 port：bind 完就關
"$PY" -I -c 'import json, socket, sys
s = socket.socket(); s.bind(("127.0.0.1", 0)); json.dump({"port": s.getsockname()[1], "token": "t1"}, open(sys.argv[1], "w"))' "$FX/chan-dead.json"
reset() { : > "$OPSX_FAKE_LOG"; rm -f "$FX/chan-mode"; cp "$FX/chan.json" "$CHAN"; unset OPSX_TEST_NOTIFY_ERR; }
say() { "$PY" -I "$OPSX_ROOT/bin/lib/coordq.py" say "$OPSX_STATE_DIR" "$1" 2>"$FX/err"; }
no_queue() { assert_eq "$(ls "$OPSX_STATE_DIR" | grep -c 'coordinator-queue' || true)" 0 "$1 不寫佇列也不寫補送批次"; }
LOST_RE='^notification show \[opsx\] 協調者 opsx-coordinator 對不到活著的 pane（在它的 pane 重開 session，或跑 opsx lead） --body \[c\] 停住 --sound request$'

# --- channel 收下：印 sent、退出 0，fake channel 原樣收到一行，不叫 herdr ---
reset; got="$(say '[c] 停住')"; rc=$?
assert_eq "$got $rc" "sent 0" "channel 收下"
assert_grep '^channel t1 \[c\] 停住$' "$OPSX_FAKE_LOG"
assert_eq "$(grep -vc '^channel' "$OPSX_FAKE_LOG" || true)" 0 "channel 收下不叫 herdr：$(cat "$OPSX_FAKE_LOG")"
no_queue "channel 收下"
# 事件裡的換行換成空白：channel 一次只收一行
reset; say "$(printf '[c] 第一行\n第二行')" > /dev/null || fail "換行事件 rc：$(cat "$FX/err")"
assert_grep '^channel t1 \[c\] 第一行 第二行$' "$OPSX_FAKE_LOG"

# --- channel 收不到（Scenario Outline，正例）：發桌面錯誤，發出退出 3 ---
lost() { # <說明>：呼叫前設好連線檔或 chan-mode
  local got rc; got="$(say '[c] 停住')"; rc=$?
  assert_eq "$got $rc" "unavailable 3" "$1"
  assert_grep "$LOST_RE" "$OPSX_FAKE_LOG"
  no_queue "$1"
}
reset; rm -f "$CHAN"; lost "state 目錄沒有連線檔"
reset; cp "$FX/chan-dead.json" "$CHAN"; lost "連線檔的 port 沒有人在聽"
reset; printf 'token\n' > "$FX/chan-mode"; lost "channel 回 token 錯誤"
# 連線檔讀不懂也當成協調者對不到（D30）
reset; printf 'not json' > "$CHAN"; lost "連線檔不是 JSON"
reset; printf '{"port": 12' > "$CHAN"; lost "連線檔內容被截斷"
reset; printf '\377\376{"port": 1}' > "$CHAN"; lost "連線檔是非 UTF-8 位元組"
assert_not_grep 'Traceback' "$FX/err"
reset; printf '{"port": 1}' > "$CHAN"; lost "連線檔缺 token"
# port 不是 1 到 65535 的整數、token 不是字串：照樣當成對不到，不帶 traceback（R6.1）
badconn() { # <連線檔內容> <說明>
  reset; printf '%s' "$1" > "$CHAN"; lost "$2"
  assert_not_grep 'Traceback' "$FX/err"
}
badconn '{"port": "abc", "token": "t"}' "port 是字串"
badconn '{"port": 99999, "token": "t"}' "port 超出範圍"
badconn '{"port": -1, "token": "t"}' "port 是負數"
badconn '{"port": 0, "token": "t"}' "port 是 0"
badconn '{"port": 1.5, "token": "t"}' "port 是小數"
badconn '{"port": true, "token": "t"}' "port 是 true"
badconn '{"port": null, "token": "t"}' "port 是 null"
badconn '{"port": 1, "token": 7}' "token 是數字"
badconn '[1, 2]' "連線檔是陣列"
# 桌面錯誤也發不出去：退出 1，呼叫者下次再試
printf 'boom\n' > "$FX/nerr"
reset; rm -f "$CHAN"; got="$(OPSX_TEST_NOTIFY_ERR="$FX/nerr" say '[c] 停住')"; rc=$?
assert_eq "$got $rc" "unavailable 1" "桌面錯誤發不出去"
assert_grep boom "$FX/err"

# --- channel 出別的錯（反例）：不發桌面通知，退出 1，stderr 寫原因 ---
reset; printf 'silent\n' > "$FX/chan-mode"; got="$(say '[c] 停住')"; rc=$?
assert_eq "$got $rc" "error 1" "channel 逾時"
assert_grep '逾時' "$FX/err"
assert_not_grep '^notification show' "$OPSX_FAKE_LOG"
no_queue "channel 逾時"
# 收到連線不讀就關：送件端寫到一半斷管，回 error，不帶 traceback（R1.6）
"$PY" -I -c 'import json, os, socket, sys
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(8); s.settimeout(1)
with open(sys.argv[1] + ".tmp", "w") as f:
    json.dump({"port": s.getsockname()[1], "token": "t1"}, f)
os.replace(sys.argv[1] + ".tmp", sys.argv[1])
while os.path.isdir(sys.argv[2]):
    try:
        c, _ = s.accept()
    except TimeoutError:
        continue
    c.close()' "$FX/chan-close.json" "$FX" > /dev/null 2>&1 &
n=0; until [ -f "$FX/chan-close.json" ] || [ "$n" -ge 200 ]; do sleep 0.05; n=$((n + 1)); done
BIG="$("$PY" -I -c 'print("[c] " + "a" * 800000)')"
reset; cp "$FX/chan-close.json" "$CHAN"; got="$(say "$BIG")"; rc=$?
assert_eq "$got $rc" "error 1" "channel 不讀就關：$(cat "$FX/err")"
assert_not_grep 'Traceback' "$FX/err"
assert_not_grep '^notification show' "$OPSX_FAKE_LOG"

# --- 判讀輸入框（Scenario Outline，正例＋反例）：box_state 回 empty、typed 或 unknown ---
judge() { # <期望 empty|typed|unknown> <畫面檔> <說明>
  assert_eq "$("$PY" -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import coordq; print(coordq.box_state(open(sys.argv[2], encoding="utf-8").read()))' "$OPSX_ROOT/bin/lib" "$2")" "$1" "$3"
}
screen() { # <檔名> <輸入框那一行換成什麼>：從實跑樣本做出畫面，只換輸入框
  sed "s/^❯\$/$2/" "$SAMPLE" > "$FX/$1"; printf '%s' "$FX/$1"
}
# 一般場景：實跑樣本（2026-11-16 協調者 pane w9:p2，--format ansi，輸入框空、裡面是 dim 的提示字）
EMPTY_ANSI="$OPSX_ROOT/tests/fakes/herdr-samples/coordinator-empty.ansi"
judge empty "$EMPTY_ANSI" "實跑樣本：輸入框只有 dim 的提示字"
# 有字的畫面是手寫的：使用者沒空在協調者打字取樣，照實跑空樣本把 dim 的提示字換成一般顏色的字，其餘位元組不動
perl -pe 's/\e\[2mPress up to edit queued messages/幫我看一下/' "$EMPTY_ANSI" > "$FX/typed.ansi"
grep -q '幫我看一下' "$FX/typed.ansi" || fail "手寫的有字樣本沒換到輸入框那一行"
judge typed "$FX/typed.ansi" "手寫樣本：❯ 後面有一般顏色的字"
# 舊版 Claude Code 的純文字樣本（沒有提示字）
judge empty "$SAMPLE" "實跑樣本：只有 ❯"
judge typed "$(screen typed '❯ 幫我看一下')" "❯ 後面有字"
# 邊界場景
judge empty "$(screen spaces '❯   ')" "❯ 後面只有空白"
{ printf '❯ 舊的一句\n\n'; cat "$SAMPLE"; } > "$FX/old"; judge empty "$FX/old" "上方對話有 ❯ 舊的一句，只看最後一個輸入框"
printf 'Do you want to proceed?\n  1. Yes\n  2. No\n' > "$FX/dialog"; judge unknown "$FX/dialog" "沒有 ❯ 開頭的行"
# 色碼裡的 2 不是 dim：38;2;r;g;b 是顏色，接在後面的字仍算使用者打的
printf '\e[38;2;88;166;255m────\e[0m\n\e[38;2;138;144;149m❯ \e[0m\e[38;2;230;237;243m打到一半\e[0m\n\e[38;2;88;166;255m────\e[0m\n' > "$FX/color2"
judge typed "$FX/color2" "38;2 顏色裡的 2 不當成 dim"
# dim 之後用 22 關掉：關掉之後的字算使用者打的
printf '────\n\e[38;2;138;144;149m❯ \e[0m\e[2m提示\e[22m真的字\n────\n' > "$FX/undim"
judge typed "$FX/undim" "22 關掉 dim 之後的字算有字"
# 輸入框有好幾行：第一行是 ❯ 開頭，後面接著打的字
awk '{ print } /^❯$/ && !d { print "第二行"; d=1 }' "$SAMPLE" > "$FX/multi"; judge typed "$FX/multi" "❯ 之後還有一行字"
# 上框線帶 session 標題：實跑樣本（--format ansi，只留輸入框附近幾行，輸入框裡是 dim 的提示字 /autocompact 400k）
TITLED="$OPSX_ROOT/tests/fakes/herdr-samples/coordinator-titled.ansi"
judge empty "$TITLED" "實跑樣本：上框線帶標題，輸入框只有 dim 的提示字"
# ❯ 後面接的是 NBSP，不是一般空白
perl -pe 's/^(❯\xc2\xa0\e\[0m)\e\[2m\/autocompact 400k/${1}幫我看一下/' "$TITLED" > "$FX/titled-typed.ansi"
grep -q '^❯.*幫我看一下' "$FX/titled-typed.ansi" || fail "手寫的帶標題有字樣本沒換到輸入框那一行"
judge typed "$FX/titled-typed.ansi" "手寫樣本：上框線帶標題，❯ 後面有一般顏色的字"
# 下框線之下的 agent 樹：實跑樣本沒抓到展開的樹，照 inbox 的描述手寫接在狀態列後面
printf '\e[38;2;63;185;80m⏺\e[0m main\r\n  \e[38;2;138;144;149m◯\e[0m Verify compaction settings\r\n' > "$FX/tree"
cat "$TITLED" "$FX/tree" > "$FX/titled-tree.ansi"; cat "$FX/titled-typed.ansi" "$FX/tree" > "$FX/titled-tree-typed.ansi"
judge empty "$FX/titled-tree.ansi" "上框線帶標題、下面有 agent 樹，輸入框只有提示字"
judge typed "$FX/titled-tree-typed.ansi" "上框線帶標題、下面有 agent 樹，輸入框有字"
printf '───── x ──\n❯\n────\n' > "$FX/onechar"; judge empty "$FX/onechar" "標題只有一個字"
printf '──── 一個很長的名稱\n❯\n────\n' > "$FX/longtitle"; judge empty "$FX/longtitle" "上框線的標題佔滿整行，沒留結尾橫線"
printf '────\n❯\n────\n  ⏵⏵ auto mode on\n──── Tasks ─\n  ◯ x\n' > "$FX/below-titled"; judge empty "$FX/below-titled" "輸入框下方有帶標題的橫線"
printf '────\n❯ 打到一半\n────\n  ⏵⏵ auto mode on\n────\n  ◯ x\n' > "$FX/below-rule"; judge typed "$FX/below-rule" "輸入框下方有整行橫線，輸入框有字"
printf '────\n❯\n────\n\n❯ 舊的一句\nDo you want to proceed?\n  1. Yes\n' > "$FX/dialog-prompt"; judge unknown "$FX/dialog-prompt" "最後一行 ❯ 的正上方不是框線"
# 下方有框線、正上方不是框線：只有上框線檢查擋得住
printf '────\n❯\n────\n說明\n❯ 舊的一句\n────\n' > "$FX/no-top"; judge unknown "$FX/no-top" "最後一行 ❯ 的正上方不是框線，下方有框線"

# --- 命令列參數不對：非 0，不叫 herdr、不連 channel；flush 動詞已拿掉 ---
reset; "$PY" -I "$OPSX_ROOT/bin/lib/coordq.py" say "$OPSX_STATE_DIR" >/dev/null 2>&1 && fail "say 少一則事件要非 0"
"$PY" -I "$OPSX_ROOT/bin/lib/coordq.py" nope "$OPSX_STATE_DIR" >/dev/null 2>&1 && fail "不認得的動詞要非 0"
"$PY" -I "$OPSX_ROOT/bin/lib/coordq.py" flush "$OPSX_STATE_DIR" >/dev/null 2>&1 && fail "flush 已拿掉，要非 0"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "參數不對不叫 herdr、不連 channel"

echo ok
