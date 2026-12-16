#!/usr/bin/env bash
# 交協調者判斷的 gate：通知附上同卡 decisions.tsv 裡內容重疊的使用者裁示，同主題較晚的覆蓋較早的。
# 驗收：openspec/changes/gate-attach-user-rulings/specs/gate-user-rulings/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"
CHAN="$OPSX_STATE_DIR/coordinator-channel.json"
fake_channel "$FX/chan.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
up_round() { cp "$FX/chan.json" "$CHAN"; OPSX_TEST_COORDINATOR_UP=1 round; }
down_round() { rm -f "$CHAN"; round; }
notes() { count '^notification show'; }

# 使用者裁示的範本：證據卡 k-r1-followups 第 46 到 49 行的內容，換成借書系統，記成使用者自己答的「你」列
R46='R02 維持（館員管理者只認 library_admin，櫃台人員與 site_admin 不算）；R03 A：遷移刪掉個人書架裡給社團的舊分享，筆數寫進部署報告'
R47='R01 A 維持唯讀；R07 只有 owner_id 為空的書單變唯讀，例外：library_admin 可指定新擁有者、刪除與移進垃圾桶'
R48='R06 拿掉書單上傳清掃；改由子卡把上傳與掛版本合成一個作業，失敗立刻刪檔回錯'
R49='R07 A，不加唯讀，擁有者已離開（含 owner_id 為空）全部走需要指定擁有者；擁有者為空時加附件只算總用量，指定後用量跟著新擁有者（覆蓋前一筆 R07 唯讀的紀錄）'
GATE='## lm-r3
type: decision
status: open
問題: 邏輯表重建後有兩列待決定，請逐列回答
已確認: 兩列的程式碼都是本卡改的
還需要你答:
1. R01 · 館員管理者只剩角色是 library_admin 的人，site_admin 不算；但儲存上限仍讓兩者都能設定。
   A 管理者也算 site_admin
   B（Recommended）維持只有 library_admin
2. R02 · 書單沒有擁有者（owner_id 為空）時，新增、取代、移除附件都不調整任何人的用量。
   A（Recommended）沒有擁有者時算在動手的人名下
   B 擁有者為空時一律拒絕
選項: 1B 2A (Recommended) | 其他
建議: 照推薦
'

# ---------- 純函式：rulings.attach（每個 Scenario 一組） ----------
# pick <gate 段落> <gate id> <decisions.tsv 內容> → 每筆附上的「<行號> 覆蓋 <行號,…>」一行
pick() {
  "$(cat "$OPSX_STATE_DIR/python")" -I - "$OPSX_ROOT/bin/lib" "$1" "$2" "$3" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import rulings
got = rulings.attach(sys.argv[2], rulings.user_rulings(sys.argv[4], {sys.argv[3]}))
for r, covered in got:
    print(r[0], "覆蓋", ",".join(str(c[0]) for c in covered) or "-")
PY
}
row() { printf '2026-12-10T%s+08:00\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:-}"; }

# 邏輯表題附上使用者先前的裁示（正例）：R01 那列對到第 1 行
tsv="$(row 10:51:25 你 已決定 "$R46")"
assert_eq "$(pick "$GATE" lm-r3 "$tsv")" "1 覆蓋 -" "R01 要附第 1 行"

# 沒有內容重疊就不附（反例）
OTHER='## g9
type: decision
status: open
問題: ring3 測試要在哪個庫重跑？
選項: 乾淨庫 (Recommended) | 共用庫
建議: 乾淨庫
'
assert_eq "$(pick "$OTHER" g9 "$tsv")" "" "無關的題不附"

# 編號相同但內容不同不算重疊（反例）
NUM='## g8
type: decision
status: open
問題: 一列待決定
還需要你答:
1. R01 · 書架事件改記成書單目標
   A（Recommended）維持
選項: 1A (Recommended)
建議: 1A
'
assert_eq "$(pick "$NUM" g8 "$(row 10:00:00 你 已決定 'R01 A：櫃台人員也算館員')")" "" "只有 R01 相同不附"

# 每列最多附 3 筆（正例）：五筆各自只跟題目共用一段字、彼此不重疊，共同詞照行號遞增 4、5、6、7、8，
# 取「行號最前 3 筆」的實作會附第 1、2、3 行而失敗
RUN='甲乙丙丁戊己庚辛壬癸子丑寅卯辰巳午未申酉戌亥春夏秋冬東南西北金木水火土'
TOP="## g7
type: decision
status: open
問題: ${RUN}
選項: A (Recommended) | B
建議: A
"
five="$(row 10:00:01 你 已決定 金木水火土)
$(row 10:00:02 你 已決定 秋冬東南西北)
$(row 10:00:03 你 已決定 未申酉戌亥春夏)
$(row 10:00:04 你 已決定 癸子丑寅卯辰巳午)
$(row 10:00:05 你 已決定 甲乙丙丁戊己庚辛壬)"
assert_eq "$(pick "$TOP" g7 "$five" | tr '\n' ' ')" "3 覆蓋 - 4 覆蓋 - 5 覆蓋 - " "只附共同詞最多的 3 筆，照行號排"

# 選項寫成編號列時問題本身照比（D12）：只有「還需要你答：」底下的編號列各算一題
OPTS='## g5
type: decision
status: open
問題: 甲乙丙丁戊要不要改？
選項:
1. 照舊
2. 改掉
建議: 1
'
assert_eq "$(pick "$OPTS" g5 "$(row 10:00:00 你 已決定 甲乙丙丁戊己)")" "1 覆蓋 -" "選項是編號列時，跟問題重疊的裁示照樣附"

# 各種列算不算裁示（Scenario Outline，正例＋反例）：一列一個案例，對 R01 那列
LIB='館員管理者只認 library_admin，site_admin 不算'
GATES_WITH_RUN="$GATE
## run1
type: decision
status: open
needs: run
by: coordinator
問題: 跑一次測試
"
outline() { # <期望 1 或空> <誰> <tag> <文字> [證據欄] <說明>
  local got
  got="$("$(cat "$OPSX_STATE_DIR/python")" -I - "$OPSX_ROOT/bin/lib" "$GATES_WITH_RUN" "$(row 10:00:00 "$2" "$3" "$4" "${5:-}")" <<'PY'
import re
import sys
sys.path.insert(0, sys.argv[1])
import rulings
section = [p for p in re.split(r"(?m)^(?=## )", sys.argv[2]) if p.startswith("## lm-r3")][0]
skip = rulings.run_gate_ids(sys.argv[2]) | {"lm-r3"}
print(" ".join(str(r[0]) for r, _ in rulings.attach(section, rulings.user_rulings(sys.argv[3], skip))))
PY
)"
  assert_eq "$got" "$1" "$6"
}
outline 1 你 已決定 "$LIB" '' '你 已決定'
outline '' coordinator 已決定 "使用者 2026-12-10：$LIB" '' '協調者自稱轉述使用者不算'
outline '' 協調者 已決定 "使用者 2026-12-10：$LIB" '' '協調者（中文誰欄）自稱轉述使用者不算'
outline '' coordinator 已決定 "邏輯表 R03：$LIB" '' '協調者自己的判斷'
outline '' session 已決定 "$LIB" '' 'session 的決定'
outline '' 你 已指派 "$LIB" '' '你 已指派'
outline '' 你 已決定 "代跑結果（協調者）：館員管理者 library_admin site_admin 測試全綠" '' '代跑結果'
outline '' 你 已決定 "依使用者裁示：${LIB}（decisions.tsv 2026-12-10T10:51:25+08:00）" '' '依使用者裁示的轉述'
outline '' 你 已決定 "依使用者既定規則：$LIB" '' '依既定規則的轉述'
outline '' 你 已決定 "1C 2C。依使用者裁示：$LIB" '' '多列 gate 的答案，標記不在開頭'
outline '' 你 已決定 "1A 2A。依據：使用者既定規則：$LIB" '' '協調者照規則答、記成你'
outline '' 你 已決定 "$LIB" lm-r3 '這題自己的答案'
outline '' 你 已決定 "$LIB" run1 '代跑題的答案'

# 較晚的裁示覆蓋較早的（正例）：R02 那列只附第 4 行，註明覆蓋第 2 行
tsv="$(row 10:51:25 你 已決定 "$R46")
$(row 11:04:54 你 已決定 "$R47")
$(row 11:39:51 你 已決定 "$R48")
$(row 11:40:43 你 已決定 "$R49")"
got="$(pick "$GATE" lm-r3 "$tsv")"
case "$got" in *"4 覆蓋 2"*) ;; *) fail "R02 要附第 4 行並覆蓋第 2 行：$got" ;; esac
case "$got" in *"2 覆蓋"*) fail "被覆蓋的第 2 行不附：$got" ;; esac

# 不同主題的兩筆都附（反例）：第 1、2 行都提到 library_admin，主題不同不互相覆蓋
tsv="$(row 10:51:25 你 已決定 "$R46")
$(row 11:04:54 你 已決定 "$R47")"
BOTH='## g6
type: decision
status: open
問題: 館員管理者只認 library_admin、site_admin 不算之後，owner_id 為空的書單是不是唯讀、能不能指定新擁有者？
選項: A (Recommended) | B
建議: A
'
assert_eq "$(pick "$BOTH" g6 "$tsv" | tr '\n' ' ')" "1 覆蓋 - 2 覆蓋 - " "兩個主題都附、都沒有覆蓋"

# 覆蓋只在同一列對到的裁示之間算（D11）：第 2 行跟第 1 行同主題，但這題沒對到第 2 行，第 1 行照附
ONE='## g4
type: decision
status: open
問題: 甲乙丙丁戊
選項: A (Recommended) | B
建議: A
'
tsv="$(row 10:00:01 你 已決定 '甲乙丙丁戊 春夏秋冬東')
$(row 10:00:02 你 已決定 '春夏秋冬東 金木水火土')"
assert_eq "$(pick "$ONE" g4 "$tsv")" "1 覆蓋 -" "這題沒對到較晚那筆，較早那筆不被換掉"

# 三筆同主題連鎖只附最晚那筆（D11）：第 1、2 行重疊，第 2、3 行重疊，第 1、3 行不重疊
CHAINED='## g3
type: decision
status: open
問題: 甲乙丙丁戊 春夏秋冬東 金木水火土
選項: A (Recommended) | B
建議: A
'
tsv="$(row 10:00:01 你 已決定 '甲乙丙丁戊')
$(row 10:00:02 你 已決定 '甲乙丙丁戊 春夏秋冬東')
$(row 10:00:03 你 已決定 '春夏秋冬東 金木水火土')"
assert_eq "$(pick "$CHAINED" g3 "$tsv" | tr '\n' ' ')" "3 覆蓋 1,2 " "連鎖覆蓋只附第 3 行"

# 用「/」並列的中文不是路徑（D1）：照樣切出詞；真的路徑照舊去掉
SLASH='## g2
type: decision
status: open
問題: 新增/取代/移除附件
選項: A (Recommended) | B
建議: A
'
assert_eq "$(pick "$SLASH" g2 "$(row 10:00:00 你 已決定 '新增/取代/移除附件都算用量')")" "1 覆蓋 -" "用 / 並列的中文要切出詞"
PATHS='## g1
type: decision
status: open
問題: bin/lib/coordinate.py tests/run.sh docs/setup.md skills/lead/SKILL.md 要改嗎
選項: A (Recommended) | B
建議: A
'
assert_eq "$(pick "$PATHS" g1 "$(row 10:00:00 你 已決定 'bin/lib/coordinate.py tests/run.sh docs/setup.md skills/lead/SKILL.md 照舊')")" "" "只有路徑相同不附"

# 題目底下沒縮排的「A：照舊」不是欄位行，不截斷後面的題（D12）；「已確認」底下的編號列不算一題
ASKED='## g0
type: decision
status: open
問題: 兩列待決定
已確認:
1. 子丑寅卯辰巳
還需要你答:
1. 甲乙丙丁戊
A：照舊
2. 春夏秋冬東
建議: 1A
'
assert_eq "$(pick "$ASKED" g0 "$(row 10:00:00 你 已決定 '春夏秋冬東')")" "1 覆蓋 -" "沒縮排的「A：照舊」之後的第 2 題仍算一題"
assert_eq "$(pick "$ASKED" g0 "$(row 10:00:00 你 已決定 '子丑寅卯辰巳')")" "" "只跟「已確認」編號列重疊的裁示不附"

# ---------- 接上 coordinate：送給協調者的那一行 ----------
J='{"type":"等待決定","needs":null,"waits_on":null,"gate_id":"lm-r3","mode":null,"question":"邏輯表重建後有兩列待決定，請逐列回答","recommended":"照推薦","options":["1B 2A","其他"]}'
A1="$R/openspec/changes/a1"; mkcard a1
printf '%s' "$GATE" > "$A1/gates.md"
row 10:51:25 你 已決定 "$R46" > "$A1/decisions.tsv"

# 邏輯表題附上使用者先前的裁示（正例）：派出去的卡
rm -f "$MEMO"; cards '[{"slug":"a1","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":'"$J"'}]'
up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate lm-r3 要協調者判斷.*使用者裁示：第 1 行 2026-12-10T10:51:25\+08:00 你：R02 維持')" 1 "channel 行要附第 1 行：$(cat "$OPSX_FAKE_LOG")"
# 整列附上不截斷（D1）：第 1 行超過 100 字，結尾也要送到
assert_eq "$(count '^channel t1 \[demo/a1\] gate lm-r3 要協調者判斷.*使用者裁示：第 1 行.*筆數寫進部署報告')" 1 "裁示要整列附上：$(cat "$OPSX_FAKE_LOG")"

# 這題自己先前的答案不附（D2）：同一張卡的 tsv 有答 lm-r3 的「你」列
row 12:00:00 你 已決定 "$LIB" lm-r3 >> "$A1/decisions.tsv"
rm -f "$MEMO"; up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate lm-r3 要協調者判斷.*使用者裁示：第 1 行')" 1 "第 1 行照附：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '第 2 行')" 0 "這題自己的答案不附：$(cat "$OPSX_FAKE_LOG")"

# 沒派出的卡也附
rm -f "$MEMO"; cards '[{"slug":"a1","section":"待指派","waiting":'"$J"'}]'
up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate lm-r3 要協調者判斷.*使用者裁示：第 1 行')" 1 "沒派出的卡也附：$(cat "$OPSX_FAKE_LOG")"

# 沒有內容重疊就不附（反例）
J9='{"type":"等待決定","needs":null,"waits_on":null,"gate_id":"g9","mode":null,"question":"ring3 測試要在哪個庫重跑？","recommended":"乾淨庫","options":["乾淨庫","共用庫"]}'
printf '%s' "$OTHER" >> "$A1/gates.md"
rm -f "$MEMO"; cards '[{"slug":"a1","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":'"$J9"'}]'
up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate g9 要協調者判斷')" 1 "無關的題照送：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '使用者裁示')" 0 "無關的題不附：$(cat "$OPSX_FAKE_LOG")"

# 桌面通知不附裁示（反例）：協調者不在
rm -f "$MEMO"; cards '[{"slug":"a1","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":'"$J"'}]'
down_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(notes)" 1 "協調者不在要發桌面通知：$(cat "$OPSX_FAKE_LOG")"
assert_grep '^notification show \[demo/a1\] gate lm-r3 協調者不在，這題要你回 --body 看板：邏輯表重建後有兩列待決定，請逐列回答' "$OPSX_FAKE_LOG"
assert_eq "$(count '使用者裁示')" 0 "桌面通知不附：$(cat "$OPSX_FAKE_LOG")"

# 代跑題不附（反例）
JR='{"type":"等待決定","needs":"run","by":"coordinator","waits_on":null,"gate_id":"lm-r3","mode":null,"question":"邏輯表重建後有兩列待決定，請逐列回答","recommended":"bash tests/run.sh x","options":[]}'
rm -f "$MEMO"; cards '[{"slug":"a1","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":'"$JR"'}]'
up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate lm-r3 ')" 1 "代跑題照送：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '使用者裁示')" 0 "代跑題不附：$(cat "$OPSX_FAKE_LOG")"

# 沒有 decisions.tsv 就是沒有裁示（正例）
rm -f "$A1/decisions.tsv" "$MEMO"; cards '[{"slug":"a1","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":'"$J"'}]'
up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate lm-r3 要協調者判斷')" 1 "沒有 decisions.tsv 照送：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '使用者裁示')" 0 "沒有 decisions.tsv 不附：$(cat "$OPSX_FAKE_LOG")"
assert_not_grep '使用者裁示' "$LOG"

# decisions.tsv 讀不了照樣送（反例）：不是 UTF-8
printf '\xff\xfe\xfd\n' > "$A1/decisions.tsv"
rm -f "$MEMO"; up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/a1\] gate lm-r3 要協調者判斷.*使用者裁示：讀不到（')" 1 "讀不了照送並註明：$(cat "$OPSX_FAKE_LOG")"
grep -qF '?? demo/a1 gate lm-r3 的使用者裁示讀不到' "$LOG" || fail "讀不了要記 ?? 點名卡：$(cat "$LOG")"

# 子 change 的判斷題也比主 change 的裁示（正例）：裁示只在主 change，題在子 change
M="$R/openspec/changes/m1"; mkdir -p "$M/subs/s1"
row 10:51:25 你 已決定 "$R46" > "$M/decisions.tsv"
printf '%s' "$GATE" > "$M/subs/s1/gates.md"
rm -f "$MEMO"; cards '[]'
"$(cat "$OPSX_STATE_DIR/python")" -I - "$OPSX_TEST_COLLECT_JSON" "$J" <<'PY'
import json, sys
path, w = sys.argv[1], json.loads(sys.argv[2])
data = json.load(open(path, encoding="utf-8"))
data["sessions"] = [{"repo": "demo", "mains": [{"slug": "m1", "subs": [{"slug": "s1", "waiting": w}]}]}]
json.dump(data, open(path, "w", encoding="utf-8"), ensure_ascii=False)
PY
up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/m1/s1\] gate lm-r3 要協調者判斷.*使用者裁示：主 change 第 1 行')" 1 "子 change 要附主 change 的裁示：$(cat "$OPSX_FAKE_LOG")"

# 主 change 同名 gate 的使用者答案照附（D2 只跳過被比對的 gate 自己）：子 change 的 lm-r3 不是主 change 的 lm-r3
row 11:00:00 你 已決定 "$LIB" lm-r3 >> "$M/decisions.tsv"
rm -f "$MEMO"; up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/m1/s1\] gate lm-r3 要協調者判斷.*使用者裁示：主 change 第 2 行')" 1 "主 change 同名 gate 的答案要附：$(cat "$OPSX_FAKE_LOG")"

# 子、主兩份裁示合在一起照時間判斷覆蓋（gate logic-map-undecided-r2 1A）：哪一份的較晚就附哪一筆，註明覆蓋另一份的哪一行
S1="$M/subs/s1"
row 10:00:00 你 已決定 "$LIB" > "$S1/decisions.tsv"
row 11:00:00 你 已決定 "改成$LIB" > "$M/decisions.tsv"
rm -f "$MEMO"; up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/m1/s1\] gate lm-r3 要協調者判斷.*使用者裁示：主 change 第 1 行 2026-12-10T11:00:00\+08:00 你：.*（覆蓋第 1 行）$')" 1 "主 change 較晚：只附主 change 那筆：$(cat "$OPSX_FAKE_LOG")"
row 12:00:00 你 已決定 "$LIB" > "$S1/decisions.tsv"
rm -f "$MEMO"; up_round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^channel t1 \[demo/m1/s1\] gate lm-r3 要協調者判斷.*使用者裁示：第 1 行 2026-12-10T12:00:00\+08:00 你：.*（覆蓋主 change 第 1 行）$')" 1 "子 change 較晚：只附子 change 那筆：$(cat "$OPSX_FAKE_LOG")"

echo "PASS coordinate-user-rulings"
