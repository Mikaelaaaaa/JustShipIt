#!/usr/bin/env bash
# opsx drop：捨棄。驗收：specs/board-actions「捨棄收件卡」「沒有理由」「還在跑的卡」「捨棄待分類」（board-inbox 5.1）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes date
export OPSX_TEST_NOW="2026-11-06 14:30"
cd "$FX"   # 從 dispatch 的 worktree 跑時，cwd 不能讓 opsx new 把 fixture 的卡當成 agent 開的
A="$(mk_opsx_repo a)"; mkdir -p "$OPSX_STATE_DIR"
X="$(opsx new --name to-drop --repo "$A" -- 要捨棄的)"; Y="$(opsx new --name running --repo "$A" -- 還在跑的)"
CH="$A/openspec/changes"

# --- 沒有理由、多行理由：退出非零，檔案都沒變 ---
snap() { find "$CH" -type f -exec shasum {} + | sort; }
before="$(snap)"
assert_rc 2 opsx drop "$X" --repo "$A" -- ""
assert_rc 2 opsx drop "$X" --repo "$A" -- "$(printf 'a\nb')"
assert_rc 2 opsx drop nope --repo "$A" -- 理由
assert_eq "$(snap)" "$before"; assert_dir "$CH/$X"

# --- 還在跑的卡：拒絕，提示先停止；stopped 的可以捨棄 ---
printf '{"a/%s":{"mode":"autopilot","pane":"p4"}}' "$Y" > "$OPSX_STATE_DIR/dispatch.json"
err="$(opsx drop "$Y" --repo "$A" -- 不要了 2>&1 >/dev/null)"; rc=$?
[ $rc -ne 0 ] || fail "還在跑的卡不能捨棄"
case "$err" in *停止*) ;; *) fail "stderr 要提示先停止：$err" ;; esac
assert_dir "$CH/$Y"
HERDR_PANE_ID=p9 assert_rc 2 opsx drop "$Y" --repo "$A" -- 別人的 pane
HERDR_PANE_ID= assert_rc 2 opsx drop "$Y" --repo "$A" -- 沒有 pane id
assert_dir "$CH/$Y"
# 同 pane 但條目已交出去（handed_to 的母卡）或是 chain 派下的子卡（via）：不是自己併掉自己，照舊拒絕（D18）
printf '{"a/%s":{"mode":"autopilot","pane":"p4","handed_to":["other"]}}' "$Y" > "$OPSX_STATE_DIR/dispatch.json"
HERDR_PANE_ID=p4 assert_rc 2 opsx drop "$Y" --repo "$A" -- 交出去的母卡
printf '{"a/%s":{"mode":"autopilot","pane":"p4","via":"@feat"}}' "$Y" > "$OPSX_STATE_DIR/dispatch.json"
HERDR_PANE_ID=p4 assert_rc 2 opsx drop "$Y" --repo "$A" -- 母卡派下的子卡
assert_dir "$CH/$Y"

# --- 派在自己 pane 的卡（explore 判重複併掉自己）：放行，條目標 stopped，pane 不關 ---
SELF="$(opsx new --name self-drop --repo "$A" -- 自己捨棄自己)"
printf '{"a/%s":{"mode":"autopilot","pane":"p4","drive_pid":null}}' "$SELF" > "$OPSX_STATE_DIR/dispatch.json"
mkdir -p "${OPSX_STATE_DIR}-protected"; printf '{"a/%s":{"mode":"autopilot"}}' "$SELF" > "${OPSX_STATE_DIR}-protected/authz.json"
out="$(HERDR_PANE_ID=p4 opsx drop "$SELF" --repo "$A" -- 重複 2>&1)"; assert_eq "$?" 0 "drop 自己的 pane: $out"
# review R3.7：歸檔時停自己也把受保護位置的卡模式改成 stopped（design D14）
assert_eq "$(jq -r --arg k "a/$SELF" '.[$k].mode' "${OPSX_STATE_DIR}-protected/authz.json")" stopped "drop 停自己要改受保護位置的模式"
assert_no_file "$CH/$SELF"
arch=("$CH"/archive/*-"$SELF"); assert_dir "${arch[0]}"
assert_eq "$(jq -r --arg k "a/$SELF" '.[$k] | "\(.mode) \(.stopped_mode) \(.pane) \(.pane_closed_at)"' "$OPSX_STATE_DIR/dispatch.json")" "stopped autopilot p4 null"

# --- 捨棄收件卡 ---
out="$(opsx drop "$X" --repo "$A" -- 跟 y 重複 2>&1)"; assert_eq "$?" 0 "drop: $out"
assert_no_file "$CH/$X"
# 歸檔日期是 openspec archive 取的真實今天，假 date 管不到，所以照 slug 找
arch=("$CH"/archive/*-"$X"); assert_eq "${#arch[@]}" 1 "archive/*-$X"; D="${arch[0]}"; assert_dir "$D"
assert_grep '^outcome: declined$' "$D/.openspec.yaml"
assert_grep '^## 捨棄理由$' "$D/inbox.md"; assert_grep '^跟 y 重複$' "$D/inbox.md"
assert_grep '捨棄' "$D/decisions.tsv"; assert_grep '跟 y 重複' "$D/decisions.tsv"
assert_grep $'\t你\t已決定\t捨棄：跟 y 重複\t' "$D/decisions.tsv"

printf '{"a/%s":{"mode":"stopped","pane":"p4"}}' "$Y" > "$OPSX_STATE_DIR/dispatch.json"
assert_rc 0 opsx drop "$Y" --repo "$A" -- 停了再丟
arch=("$CH"/archive/*-"$Y"); assert_eq "${#arch[@]}" 1 "archive/*-$Y"; assert_dir "${arch[0]}"

# --- 捨棄待分類：移到 unfiled/dropped/，不刪 ---
U="$(opsx new --name not-needed -- 不需要的)"
assert_rc 2 opsx drop "$U" -- ""
assert_file "$OPSX_STATE_DIR/unfiled/$U.md"
assert_rc 0 opsx drop "$U" -- 不需要
assert_no_file "$OPSX_STATE_DIR/unfiled/$U.md"
assert_file "$OPSX_STATE_DIR/unfiled/dropped/$U.md"; assert_grep '^不需要$' "$OPSX_STATE_DIR/unfiled/dropped/$U.md"
assert_rc 2 opsx drop nope -- 理由

# --- 同名再新增、再捨棄：dropped/ 裡已有同名檔，不能蓋掉 ---
U2="$(opsx new --name not-needed -- 第二個不需要的)"; assert_eq "$U2" "$U"
assert_rc 0 opsx drop "$U2" -- 也不需要
assert_grep '^不需要的$' "$OPSX_STATE_DIR/unfiled/dropped/$U.md"
assert_grep '^第二個不需要的$' "$OPSX_STATE_DIR/unfiled/dropped/$U-2.md"

# --- 捨棄待分類帶著附件：資料夾跟 .md 同名；dropped/ 只剩同名資料夾也不能蓋掉 ---
printf 'png-bytes' > "$FX/shot.png"
export OPSX_TEST_NOW="2026-11-06 15:00"
P="$(opsx new --name attach-drop --attach "$FX/shot.png" -- 有附件不需要)"
assert_rc 0 opsx drop "$P" -- 不需要
assert_file "$OPSX_STATE_DIR/unfiled/dropped/$P.md"
assert_eq "$(cat "$OPSX_STATE_DIR/unfiled/dropped/$P/attachments/shot.png")" png-bytes
assert_no_file "$OPSX_STATE_DIR/unfiled/$P.md"; assert_no_file "$OPSX_STATE_DIR/unfiled/$P"
rm "$OPSX_STATE_DIR/unfiled/dropped/$P.md"
P2="$(opsx new --name attach-drop --attach "$FX/shot.png" -- 又一個)"; assert_eq "$P2" "$P"
assert_rc 0 opsx drop "$P2" -- 也不要
assert_file "$OPSX_STATE_DIR/unfiled/dropped/$P-2.md"; assert_file "$OPSX_STATE_DIR/unfiled/dropped/$P-2/attachments/shot.png"
assert_no_file "$OPSX_STATE_DIR/unfiled/dropped/$P.md"

# --- 還有 ## 併入 段的卡：拒絕，列出 id、提示先 opsx split-out，什麼都不動（併入項目不能跟著歸檔）---
export OPSX_TEST_NOW="2026-11-06 16:00"
M="$(opsx new --name has-merged --repo "$A" -- 有併入的)"
printf '\n## 併入：2026-11-06T16:00:00+08:00 agent:foo\n\n- id: agent-20261106-1600\n- kind_of_work: planned\n- area: hooks\n\n別人的問題\n' >> "$CH/$M/inbox.md"
before="$(snap)"
err="$(opsx drop "$M" --repo "$A" -- 不要了 2>&1 >/dev/null)"; rc=$?
[ $rc -ne 0 ] || fail "還有併入段的卡不能捨棄"
case "$err" in *agent-20261106-1600*split-out*|*split-out*agent-20261106-1600*) ;; *) fail "stderr 要列出 id 並提示 split-out：$err" ;; esac
assert_eq "$(snap)" "$before"; assert_dir "$CH/$M"

# --- 併入段的 id 行含 \r：讀不懂也不能當成沒有併入段而歸檔（card-auto-merge「讀併入段不轉換行」）---
export OPSX_TEST_NOW="2026-11-06 15:30"
M2="$(opsx new --name merge-cr --repo "$A" -- 併入段有 CR)"
printf '\n## 併入：2026-11-06T16:01:00+08:00 agent:foo\n\n- id: a\rb\n- kind_of_work: planned\n- type: bug\n\n別人的問題\n' >> "$CH/$M2/inbox.md"
before="$(snap)"
err="$(opsx drop "$M2" --repo "$A" -- 不要了 2>&1 >/dev/null)"; rc=$?
[ $rc -ne 0 ] || fail "併入段 id 行含 \\r 的卡不能捨棄"
case "$err" in *'\r'*) ;; *) fail "stderr 要指出 \\r：$err" ;; esac
assert_eq "$(snap)" "$before"; assert_dir "$CH/$M2"
rm -rf "$CH/$M2"

# --- 整段 CRLF 的併入段數得到 id，但拆不出：訊息要叫人先修好，不叫人先 split-out（design D7）---
M3="$(opsx new --name merge-crlf --repo "$A" -- 併入段整段 CRLF)"
printf '\r\n## 併入：2026-11-06T15:30:00+08:00 agent:foo\r\n\r\n- id: c1\r\n- kind_of_work: planned\r\n- type: bug\r\n\r\n整段 CRLF\r\n' >> "$CH/$M3/inbox.md"
before="$(snap)"
err="$(opsx drop "$M3" --repo "$A" -- 不要了 2>&1 >/dev/null)"; rc=$?
[ $rc -ne 0 ] || fail "整段 CRLF 併入段的卡不能捨棄"
case "$err" in *先修好*'\r'*) ;; *) fail "stderr 要叫人先修好並指出 \\r：$err" ;; esac
case "$err" in *split-out*) fail "CRLF 段拆不出，訊息不能叫人先 split-out：$err" ;; esac
assert_eq "$(snap)" "$before"; assert_dir "$CH/$M3"
rm -rf "$CH/$M3"

# --- 手打的變體標題也算併入段：格式錯，拒絕捨棄（card-auto-merge「變體標題的卡不能捨棄」）---
M4="$(opsx new --name merge-variant --repo "$A" -- 併入段標題是變體)"
cp "$CH/$M4/inbox.md" "$FX/variant-base.md"
for head in '## 併入 ：2026-11-06T16:01:00+08:00 agent:foo' '## 併入 2026-11-06T16:01:00+08:00 agent:foo' \
  '## 併入︰2026-11-06T16:01:00+08:00 agent:foo' '## 併入:2026-11-06T16:01:00+08:00 agent:foo' '## 併入2026-11-06T16:01:00+08:00 agent:foo' \
  '##  併入：2026-11-06T16:01:00+08:00 agent:foo' '##併入：2026-11-06T16:01:00+08:00 agent:foo'; do
  cp "$FX/variant-base.md" "$CH/$M4/inbox.md"
  printf '\n%s\n\n- id: a\n- kind_of_work: planned\n- type: bug\n\n別人的問題\n' "$head" >> "$CH/$M4/inbox.md"
  before="$(snap)"
  err="$(opsx drop "$M4" --repo "$A" -- 不要了 2>&1 >/dev/null)"; rc=$?
  [ $rc -ne 0 ] || fail "標題 $head 的併入段被當成不存在，卡被捨棄了"
  case "$err" in *"$head"*) ;; *) fail "stderr 要含標題 ${head}：$err" ;; esac
  assert_eq "$(snap)" "$before"; assert_dir "$CH/$M4"
done

# --- 全形標題照舊數得到 id；不以 ## 併入 開頭的段裡的 - id: 不算（card-auto-merge「全形標題照舊」「其他標題不算併入段」）---
cp "$FX/variant-base.md" "$CH/$M4/inbox.md"
printf '\n## 併入：2026-11-06T16:01:00+08:00 agent:foo\n\n- id: a\n- kind_of_work: planned\n- type: bug\n\n別人的問題\n' >> "$CH/$M4/inbox.md"
assert_eq "$("$(cat "$OPSX_STATE_DIR/python")" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" ids "$CH/$M4")" a
cp "$FX/variant-base.md" "$CH/$M4/inbox.md"
tail -n 3 "$CH/$M4/inbox.md" | grep -q '^## 證據$' || fail "opsx new 的卡要以 ## 證據 段結尾：$(cat "$CH/$M4/inbox.md")"
printf -- '- id: a\n' >> "$CH/$M4/inbox.md"
# 三個 # 是別的層級，不算併入段（gaterule-merge-heading）
printf '\n### 併入：2026-11-06T16:01:00+08:00 agent:foo\n\n- id: a\n' >> "$CH/$M4/inbox.md"
assert_rc 0 opsx drop "$M4" --repo "$A" -- 不要了
assert_no_file "$CH/$M4"
export OPSX_TEST_NOW="2026-11-06 16:00"   # 後面的案例沿用上面那段的時間

# --- drop-card-lock：另一個行程持卡鎖時，drop 的無鎖預檢已過；它放鎖前寫進一段併入，drop 取得鎖後要重查並拒絕 ---
PYBIN="$(cat "$OPSX_STATE_DIR/python")"; LIBDIR="$OPSX_ROOT/bin/lib"
hold_lock() { # hold_lock <卡目錄> <動作>：持卡鎖，等 $FX/go 出現後做動作（merge 併入一段 / move 搬走目錄）再放鎖
  rm -f "$FX/held" "$FX/go"
  "$PYBIN" -I -c '
import os, sys, time
sys.path.insert(0, sys.argv[1]); import safefile, inboxmerge
card, act = sys.argv[2], sys.argv[3]
with safefile.CardLock(card):
    open(sys.argv[4], "w").close()
    while not os.path.exists(sys.argv[5]):
        time.sleep(0.02)
    if act == "merge":
        p = os.path.join(card, "inbox.md")
        with open(p, encoding="utf-8") as f:
            cur = f.read()
        safefile.write_atomic(p, cur + "\n" + inboxmerge.section("late-1", "2026-11-11T10:00:00+08:00", "agent:t", "planned", "", "hooks", "晚到的併入"))
    else:
        os.rename(card, card + ".moved")
' "$LIBDIR" "$1" "$2" "$FX/held" "$FX/go" &
  HOLDER=$!
  for _ in $(seq 100); do [ -e "$FX/held" ] && break; sleep 0.05; done
  [ -e "$FX/held" ] || fail "持鎖的 process 沒有拿到鎖"
}
L="$(opsx new --name recheck --repo "$A" -- 鎖內重查)"
hold_lock "$CH/$L" merge
opsx drop "$L" --repo "$A" -- 不要了 > "$FX/drop.out" 2>&1 &
DROP=$!
sleep 1; : > "$FX/go"
wait "$HOLDER"; wait "$DROP"; rc=$?
[ $rc -ne 0 ] || fail "鎖內重查發現併入段，drop 要失敗：$(cat "$FX/drop.out")"
assert_grep 'late-1' "$FX/drop.out"
assert_dir "$CH/$L"; assert_not_grep '^outcome: declined$' "$CH/$L/.openspec.yaml"; assert_not_grep '捨棄理由' "$CH/$L/inbox.md"
arch=("$CH"/archive/*-"$L"); [ ! -e "${arch[0]}" ] || fail "卡不能被歸檔"

# --- drop-card-lock：取得鎖時卡目錄已被搬走：非 0 退出、指出路徑、不建任何東西 ---
L2="$(opsx new --name moved-away --repo "$A" -- 拿鎖前被搬走)"
hold_lock "$CH/$L2" move
opsx drop "$L2" --repo "$A" -- 不要了 > "$FX/drop.out" 2>&1 &
DROP=$!
sleep 1; : > "$FX/go"
wait "$HOLDER"; wait "$DROP"; rc=$?
[ $rc -ne 0 ] || fail "卡目錄被搬走，drop 要失敗：$(cat "$FX/drop.out")"
assert_grep "$CH/$L2" "$FX/drop.out"
assert_no_file "$CH/$L2"; assert_not_grep '捨棄' "$CH/$L2.moved/decisions.tsv"
assert_not_grep '^outcome: declined$' "$CH/$L2.moved/.openspec.yaml"; assert_not_grep '捨棄理由' "$CH/$L2.moved/inbox.md"

# --- drop-card-lock：archive 進行中，另一個行程要把別張卡併進同一張卡：等鎖，放鎖後併不進（不是併進歸檔的卡）---
mkdir -p "$FX/slowbin"
opsx new --name late-merge --repo "$A" -- 晚到的併入 > /dev/null 2>&1 || fail "late-merge 建不起來"
T=target
mkdir -p "$CH/$T"; printf 'schema: opsx\n' > "$CH/$T/.openspec.yaml"
printf -- '---\ntype: 功能\nsource: me\nfound: 2026-11-10\nrelated:\nkind_of_work: planned\n---\n\n## 一句話\n\n要被捨棄的\n\n## 證據\n\nbin/x.sh\n' > "$CH/$T/inbox.md"
printf '#!/usr/bin/env bash\n: > "$OPSX_TEST_ARCHIVING"\nwhile [ ! -e "$OPSX_TEST_RELEASE" ]; do sleep 0.02; done\nmkdir -p openspec/changes/archive\nmv "openspec/changes/$2" "openspec/changes/archive/2026-11-11-$2"\n' > "$FX/slowbin/openspec"; chmod +x "$FX/slowbin/openspec"
export OPSX_TEST_ARCHIVING="$FX/archiving" OPSX_TEST_RELEASE="$FX/release"; rm -f "$OPSX_TEST_ARCHIVING" "$OPSX_TEST_RELEASE"
PATH="$FX/slowbin:$PATH" opsx drop "$T" --repo "$A" -- 不要了 > "$FX/drop.out" 2>&1 &
DROP=$!
for _ in $(seq 100); do [ -e "$OPSX_TEST_ARCHIVING" ] && break; sleep 0.05; done
[ -e "$OPSX_TEST_ARCHIVING" ] || fail "drop 沒有跑到 archive：$(cat "$FX/drop.out")"
opsx merge-card late-merge --into "$T" --repo "$A" > "$FX/late.out" 2>&1 &
LATE=$!
sleep 2
kill -0 "$LATE" 2>/dev/null || fail "歸檔中 merge-card 要等鎖：$(cat "$FX/late.out")"
assert_not_grep '晚到的併入' "$CH/$T/inbox.md"
: > "$OPSX_TEST_RELEASE"
wait "$DROP"; assert_eq "$?" 0 "drop: $(cat "$FX/drop.out")"
wait "$LATE" && fail "卡已歸檔，不能併進去：$(cat "$FX/late.out")"
assert_grep '併不進' "$FX/late.out"
assert_dir "$CH/late-merge"
assert_not_grep '晚到的併入' "$CH/archive/2026-11-11-$T/inbox.md"

# --- 今天已有同名歸檔時拒絕捨棄（specs/slug-archive-unique）：什麼都不寫，卡留在 changes/ ---
# openspec archive 用真實時間的 UTC 日期命名（假 date 管不到）。在 UTC+14 與 UTC-12 各跑一次：
# 任何時刻至少一個時區的本地日期不是 UTC 日期，取本地日期的實作必有一次放行
TODAY="$("$PYBIN" -I -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc).date())')"
export OPSX_TEST_NOW="2026-11-06 17:00"
Z="$(opsx new --name archived-today --repo "$A" -- 今天歸檔撞名)"
mkdir -p "$CH/archive/$TODAY-$Z"
before="$(snap)"
err="$(TZ=Etc/GMT-14 opsx drop "$Z" --repo "$A" -- 不要了 2>&1 >/dev/null)"; rc=$?
[ $rc -ne 0 ] || fail "今天（UTC）已有同名歸檔，UTC+14 下 drop 要拒絕"
case "$err" in *"archive/$TODAY-$Z"*) ;; *) fail "stderr 要指出撞名的歸檔路徑：$err" ;; esac
err="$(TZ=Etc/GMT+12 opsx drop "$Z" --repo "$A" -- 不要了 2>&1 >/dev/null)"; rc=$?
[ $rc -ne 0 ] || fail "今天（UTC）已有同名歸檔，UTC-12 下 drop 要拒絕"
assert_eq "$(snap)" "$before" "撞名時卡的檔案都不能動"; assert_dir "$CH/$Z"

# --- 別天的同名歸檔不擋捨棄：openspec 寫的歸檔在 UTC 日期 ---
export OPSX_TEST_NOW="2026-11-06 17:01"
O="$(opsx new --name archived-before --repo "$A" -- 別天歸檔過)"
mkdir -p "$CH/archive/2020-01-01-$O"
assert_rc 0 opsx drop "$O" --repo "$A" -- 不要了
assert_dir "$CH/archive/$TODAY-$O"; assert_no_file "$CH/$O"

# ========== 捨棄失敗時卡還原、捨棄確認卡已歸檔（board-actions）==========
keep() { # <slug>：存下三個檔；原本沒有的不存
  rm -rf "$FX/keep"; mkdir -p "$FX/keep"
  local f; for f in .openspec.yaml inbox.md decisions.tsv; do [ ! -f "$CH/$1/$f" ] || cp "$CH/$1/$f" "$FX/keep/$f"; done
}
restored() { # <slug> <說明>：卡還在 changes/，三個檔跟 keep 時逐位元組相同，原本沒有的還是沒有
  assert_dir "$CH/$1"
  local f; for f in .openspec.yaml inbox.md decisions.tsv; do
    if [ -f "$FX/keep/$f" ]; then cmp -s "$FX/keep/$f" "$CH/$1/$f" || fail "$2：$f 沒還原：$(diff "$FX/keep/$f" "$CH/$1/$f")"
    else assert_no_file "$CH/$1/$f"; fi
  done
}
drop_fails() { # <slug> <說明> <stderr 要含>：drop 退出非零、stdout 沒說已捨棄、stderr 說已還原並含原因
  opsx drop "$1" --repo "$A" -- 不要了 > "$FX/drop.out" 2> "$FX/drop.err" && fail "$2：drop 要失敗：$(cat "$FX/drop.out")"
  assert_not_grep '已捨棄並歸檔' "$FX/drop.out"
  assert_grep '已還原' "$FX/drop.err"; assert_grep "$3" "$FX/drop.err"
}
mkdir -p "$FX/archfailbin" "$FX/nomovebin"
printf '#!/usr/bin/env bash\necho "openspec 壞了" >&2\nexit 1\n' > "$FX/archfailbin/openspec"; chmod +x "$FX/archfailbin/openspec"
printf '#!/usr/bin/env bash\necho "Validation failed. Please fix the errors before archiving."\nexit 0\n' > "$FX/nomovebin/openspec"; chmod +x "$FX/nomovebin/openspec"

# --- decisions.tsv 唯讀，記錄寫不進去 ---
export OPSX_TEST_NOW="2026-11-06 17:10"
R1="$(opsx new --name ro-log --repo "$A" -- 記錄寫不進去)"
opsx log "$R1" claude 已決定 先記一列 x --repo "$A" >/dev/null
keep "$R1"; chmod 444 "$CH/$R1/decisions.tsv"
drop_fails "$R1" "decisions.tsv 唯讀" decisions.tsv
chmod 644 "$CH/$R1/decisions.tsv"; restored "$R1" "decisions.tsv 唯讀"

# --- openspec archive 退出 1 ---
export OPSX_TEST_NOW="2026-11-06 17:11"
R2="$(opsx new --name archive-fails --repo "$A" -- 歸檔失敗)"
opsx log "$R2" claude 已決定 先記一列 x --repo "$A" >/dev/null
keep "$R2"
PATH="$FX/archfailbin:$PATH" drop_fails "$R2" "openspec 退出 1" 'openspec 壞了'
restored "$R2" "openspec 退出 1"

# --- openspec exit 0 卻沒搬卡 ---
export OPSX_TEST_NOW="2026-11-06 17:12"
R3="$(opsx new --name archive-no-move --repo "$A" -- 歸檔沒搬)"
keep "$R3"
PATH="$FX/nomovebin:$PATH" drop_fails "$R3" "exit 0 沒搬卡" 'Validation failed'
restored "$R3" "exit 0 沒搬卡"

# --- 開始前沒有 decisions.tsv，openspec archive 退出 1：還原時刪掉 ---
export OPSX_TEST_NOW="2026-11-06 17:13"
R4="$(opsx new --name no-log-before --repo "$A" -- 原本沒有記錄)"
rm -f "$CH/$R4/decisions.tsv"; keep "$R4"
PATH="$FX/archfailbin:$PATH" drop_fails "$R4" "原本沒有 decisions.tsv" 'openspec 壞了'
restored "$R4" "原本沒有 decisions.tsv"

# --- 真的 openspec 驗 delta spec 失敗：exit 0 沒搬卡，算失敗 ---
export OPSX_TEST_NOW="2026-11-06 17:14"
V="$(opsx new --name bad-spec --repo "$A" -- delta spec 不合格)"
mkdir -p "$CH/$V/specs/a"; printf '## ADDED Requirements\n\n### Requirement: 沒有情境\nThe system SHALL do a thing.\n' > "$CH/$V/specs/a/spec.md"
keep "$V"
drop_fails "$V" "驗證失敗" 'Validation failed'
restored "$V" "驗證失敗"

# --- 歸檔指令搬走卡目錄後才退出 1：卡已歸檔，算捨棄成功、不還原（design D7）---
export OPSX_TEST_NOW="2026-11-06 17:17"
mkdir -p "$FX/movefailbin"
printf '#!/usr/bin/env bash\nmkdir -p openspec/changes/archive\nmv "openspec/changes/$2" "openspec/changes/archive/2026-11-11-$2"\necho "搬完才壞" >&2\nexit 1\n' > "$FX/movefailbin/openspec"; chmod +x "$FX/movefailbin/openspec"
MV="$(opsx new --name moved-then-fail --repo "$A" -- 搬完才失敗)"
out="$(PATH="$FX/movefailbin:$PATH" opsx drop "$MV" --repo "$A" -- 不要了 2>&1)"; assert_eq "$?" 0 "搬走卡目錄後退出 1 要算成功：$out"
case "$out" in *已捨棄並歸檔*) ;; *) fail "要印已捨棄並歸檔：$out" ;; esac
assert_no_file "$CH/$MV"; assert_grep '^outcome: declined$' "$CH/archive/2026-11-11-$MV/.openspec.yaml"

# --- 歸檔指令複製到 archive/ 後退出 1、卡目錄還在：訊息要說三個檔已還原、指出歸檔副本，並叫人先把缺的檔搬回來再刪（design D9、D12）---
export OPSX_TEST_NOW="2026-11-06 17:18"
mkdir -p "$FX/copyfailbin"
printf '#!/usr/bin/env bash\nmkdir -p openspec/changes/archive\ncp -R "openspec/changes/$2" "openspec/changes/archive/2026-11-12-$2"\necho "刪不掉" >&2\nexit 1\n' > "$FX/copyfailbin/openspec"; chmod +x "$FX/copyfailbin/openspec"
CP="$(opsx new --name copied-then-fail --repo "$A" -- 複製後失敗)"
keep "$CP"
PATH="$FX/copyfailbin:$PATH" opsx drop "$CP" --repo "$A" -- 不要了 > "$FX/drop.out" 2> "$FX/drop.err" && fail "卡目錄還在要算失敗：$(cat "$FX/drop.out")"
assert_grep "archive/2026-11-12-$CP" "$FX/drop.err"; assert_grep '手動' "$FX/drop.err"; assert_grep '搬回' "$FX/drop.err"
assert_not_grep '已還原成捨棄前的樣子' "$FX/drop.err"
restored "$CP" "複製後失敗"

# --- 歸檔中別張卡 other-<slug> 剛好歸檔：那份不是這次留下的副本，不能叫人刪（design D14）---
mkdir -p "$FX/otherbin"
printf '#!/usr/bin/env bash\nmkdir -p "openspec/changes/archive/2026-11-12-other-$2"\necho "沒搬" >&2\nexit 1\n' > "$FX/otherbin/openspec"; chmod +x "$FX/otherbin/openspec"
OT="$(opsx new --name tail-match --repo "$A" -- 尾巴相同)"
keep "$OT"
PATH="$FX/otherbin:$PATH" opsx drop "$OT" --repo "$A" -- 不要了 > "$FX/drop.out" 2> "$FX/drop.err" && fail "卡目錄還在要算失敗：$(cat "$FX/drop.out")"
assert_not_grep "other-$OT" "$FX/drop.err"; assert_grep '已還原成捨棄前的樣子' "$FX/drop.err"
restored "$OT" "尾巴相同"

# --- 捨棄成功：保留捨棄紀錄，decisions.tsv 多一列 ---
export OPSX_TEST_NOW="2026-11-06 17:15"
S="$(opsx new --name drop-ok --repo "$A" -- 成功捨棄)"
rm -f "$CH/$S/decisions.tsv"; opsx log "$S" claude 已決定 先記一列 x --repo "$A" >/dev/null
assert_rc 0 opsx drop "$S" --repo "$A" -- 不要了
assert_grep '^outcome: declined$' "$CH/archive/$TODAY-$S/.openspec.yaml"
assert_grep '^## 捨棄理由$' "$CH/archive/$TODAY-$S/inbox.md"
assert_eq "$(wc -l < "$CH/archive/$TODAY-$S/decisions.tsv" | tr -d ' ')" 2 "歸檔的 decisions.tsv 有 2 列"
assert_eq "$(sed -n 2p "$CH/archive/$TODAY-$S/decisions.tsv" | grep -c '捨棄：不要了')" 1 "第 2 列是捨棄紀錄"

# ========== 半形冒號的併入段擋住捨棄（card-auto-merge）==========
export OPSX_TEST_NOW="2026-11-06 17:16"
H="$(opsx new --name half-colon --repo "$A" -- 半形冒號)"
printf '\n## 併入:2026-11-22T21:21:26+08:00 me\n\n- id: h1\n- kind_of_work: planned\n- type: bug\n\n手打的段\n' >> "$CH/$H/inbox.md"
before="$(snap)"
err="$(opsx drop "$H" --repo "$A" -- 不要了 2>&1 >/dev/null)" && fail "半形冒號的併入段要擋住捨棄"
case "$err" in *全形*) ;; *) fail "stderr 要叫人改成全形冒號：$err" ;; esac
assert_eq "$(snap)" "$before" "半形冒號：卡不動"; assert_dir "$CH/$H"

# ========== 捨棄時從 workplan 拿掉，依賴它的 depends-on 一併改掉 ==========
# 驗收：opsx-runtime-fixes specs/collect-chain-workplan/spec.md「捨棄 workplan 裡的卡（正例）」「不在 workplan 的卡（反例）」
W="$(mk_opsx_repo w)"
WX="$(opsx new --name wx --repo "$W" -- 要捨棄的)"; WQ="$(opsx new --name wq --repo "$W" -- 不在 workplan)"
printf '%s\n' 'features:' '  - name: fw' '    prs:' '      - name: wx' '        branch: feat/wx/m' '        status: pending' '        changes:' '          - name: wx' '            status: pending' \
  '      - name: wy  # 註解留著' '        branch: feat/wy/m' '        status: pending' '        depends-on: [wx, wz]' '        changes:' '          - name: wy' '            status: pending' \
  '      - name: wz' '        branch: feat/wz/m' '        status: pending' '        depends-on:' '          - wx' '        changes:' '          - name: wz' '            status: pending' > "$W/openspec/workplan.yaml"
out="$(opsx drop "$WX" --repo "$W" -- 不要了 2>&1)"; assert_eq "$?" 0 "drop workplan 裡的卡：$out"
wp() { python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import chain
fs = chain.load_workplan(sys.argv[2] + "/openspec/workplan.yaml").get("features") or []
print(" ".join("%s:%s" % (p["name"], ",".join(p.get("depends-on") or [])) for f in fs for p in f.get("prs") or []))' "$OPSX_ROOT/bin/lib" "$W"; }
assert_eq "$(wp)" "wy:wz wz:" "workplan 沒有 wx，wy、wz 的 depends-on 沒有 wx"
assert_grep '- name: wy  # 註解留著' "$W/openspec/workplan.yaml"
# 捨棄的卡有還沒合的依賴（design D27）：依賴它的卡接手 wa（pending），已合的 wm 不接、已有的 wc 不重複
WD="$(opsx new --name wd --repo "$W" -- 中間那張)"
cp "$W/openspec/workplan.yaml" "$W/wp-keep.yaml"
printf '%s\n' 'features:' '  - name: fd' '    prs:' '      - name: wa' '        branch: feat/wa/m' '        status: pending' '        changes:' '          - name: wa' '            status: pending' \
  '      - name: wm' '        branch: feat/wm/m' '        status: merged' '        changes:' '          - name: wm' '            status: done' \
  '      - name: wc' '        branch: feat/wc/m' '        status: pending' '        changes:' '          - name: wc' '            status: pending' \
  '      - name: wd' '        branch: feat/wd/m' '        status: pending' '        depends-on: [wa, wm, wc]' '        changes:' '          - name: wd' '            status: pending' \
  '      - name: wb' '        branch: feat/wb/m' '        status: pending' '        depends-on: [wd, wc]' '        changes:' '          - name: wb' '            status: pending' > "$W/openspec/workplan.yaml"
out="$(opsx drop "$WD" --repo "$W" -- 不要了 2>&1)"; assert_eq "$?" 0 "drop 有依賴的卡：$out"
assert_eq "$(wp)" "wa: wm: wc: wb:wa,wc" "wb 不再等 wd，接手 wd 還沒合的 wa，不接已合的 wm，wc 不重複"
# 依賴寫在被捨棄卡所屬的 feature 上（design D27）：依賴它的卡也要接手
WE="$(opsx new --name we --repo "$W" -- feature 層有依賴)"
printf '%s\n' 'features:' '  - name: ff' '    prs:' '      - name: wg' '        branch: feat/wg/m' '        status: pending' '        changes:' '          - name: wg' '            status: pending' \
  '  - name: fe' '    depends-on: [wg]' '    prs:' '      - name: we' '        branch: feat/we/m' '        status: pending' '        changes:' '          - name: we' '            status: pending' \
  '  - name: fh' '    prs:' '      - name: wh' '        branch: feat/wh/m' '        status: pending' '        depends-on: [we]' '        changes:' '          - name: wh' '            status: pending' > "$W/openspec/workplan.yaml"
out="$(opsx drop "$WE" --repo "$W" -- 不要了 2>&1)"; assert_eq "$?" 0 "drop feature 層有依賴的卡：$out"
assert_eq "$(wp)" "wg: wh:wg" "wh 不再等 we，接手 we 所屬 feature 還沒合的 wg"
# 捨棄的是 PR 底下的子 change（design D27）：同 PR 依賴它的子 change 接手它還沒做完的兄弟依賴 wt，做完的 wu 不接
WR="$(opsx new --name wr --repo "$W" -- 子 change 中間那個)"
printf '%s\n' 'features:' '  - name: fk' '    prs:' '      - name: wk' '        branch: feat/wk/m' '        status: pending' '        changes:' \
  '          - name: wt' '            status: pending' '          - name: wu' '            status: done' \
  '          - name: wr' '            status: pending' '            depends-on: [wt, wu]' \
  '          - name: ws' '            status: pending' '            depends-on: [wr]' > "$W/openspec/workplan.yaml"
out="$(opsx drop "$WR" --repo "$W" -- 不要了 2>&1)"; assert_eq "$?" 0 "drop 子 change：$out"
wc_deps() { python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import chain
fs = chain.load_workplan(sys.argv[2] + "/openspec/workplan.yaml").get("features") or []
print(" ".join("%s:%s" % (c["name"], ",".join(c.get("depends-on") or [])) for f in fs for p in f.get("prs") or [] for c in p.get("changes") or []))' "$OPSX_ROOT/bin/lib" "$W"; }
assert_eq "$(wc_deps)" "wt: wu: ws:wt" "ws 不再等 wr，接手 wr 還沒做完的 wt，不接做完的 wu"
# 別支 PR 依賴被捨棄的子 change（使用者 2026-12-23 R02→A）：改等子 change 所屬的 PR 合併，不是什麼都不等
XB="$(opsx new --name xb --repo "$W" -- 別支 PR 依賴的子 change)"
printf '%s\n' 'features:' '  - name: fx' '    prs:' '      - name: xp' '        branch: feat/xp/m' '        status: pending' '        changes:' \
  '          - name: xa' '            status: pending' '          - name: xb' '            status: pending' \
  '      - name: xq' '        branch: feat/xq/m' '        status: pending' '        depends-on: [xb]' '        changes:' '          - name: xq' '            status: pending' > "$W/openspec/workplan.yaml"
out="$(opsx drop "$XB" --repo "$W" -- 不要了 2>&1)"; assert_eq "$?" 0 "drop 別支 PR 依賴的子 change：$out"
assert_eq "$(wp)" "xp: xq:xp" "xq 不再等 xb，改等 xb 所屬的 PR xp 合併"
mv "$W/wp-keep.yaml" "$W/openspec/workplan.yaml"
before="$(shasum "$W/openspec/workplan.yaml")"
out="$(opsx drop "$WQ" --repo "$W" -- 不要了 2>&1)"; assert_eq "$?" 0 "drop 不在 workplan 的卡照樣成功：$out"
assert_eq "$(shasum "$W/openspec/workplan.yaml")" "$before" "不在 workplan 的卡：workplan 不變"
assert_no_file "$W/openspec/changes/$WQ"
# workplan 讀不了（runtime-fixes-followups D8，取代 #368 D22 的「卡照樣捨棄」）：動卡前就擋，回非 0、說讀不到哪個檔、卡不動
WV="$(opsx new --name wv --repo "$W" -- workplan 壞了)"
# workplan.yaml 是資料夾：讀它就 OSError（壞掉的 YAML 讀成空的，drop_card 只會回「不在 workplan」）
rm -f "$W/openspec/workplan.yaml"; mkdir "$W/openspec/workplan.yaml"
rc=0; out="$(opsx drop "$WV" --repo "$W" -- 不要了 2>&1)" || rc=$?
[ "$rc" -ne 0 ] || fail "workplan 讀不了要回非 0：$out"
assert_dir "$W/openspec/changes/$WV"; assert_not_grep '^outcome: declined$' "$W/openspec/changes/$WV/.openspec.yaml"
arch=("$W"/openspec/changes/archive/*-"$WV"); [ ! -e "${arch[0]}" ] || fail "workplan 讀不了，卡不能被歸檔"
case "$out" in *"$W/openspec/workplan.yaml"*) ;; *) fail "要說讀不到哪個檔：$out" ;; esac
case "$out" in *"沒有捨棄"*) ;; *) fail "卡沒動，要說沒有捨棄：$out" ;; esac
# workplan 讀得了但寫不進去（#368 D22 照舊）：試算過了，卡照樣歸檔，回非 0、說 workplan 沒拿掉
rmdir "$W/openspec/workplan.yaml"
printf '%s\n' 'features:' '  - name: fv' '    prs:' '      - name: wv' '        branch: feat/wv/m' '        status: pending' '        changes:' '          - name: wv' '            status: pending' \
  '      - name: wy' '        branch: feat/wy/m' '        status: pending' '        depends-on: [wv]' '        changes:' '          - name: wy' '            status: pending' > "$W/openspec/workplan.yaml"
assert_file "$W/openspec/workplan.lock"
# openspec/ 不能開新檔：write_atomic 的暫存檔建不起來；changes/ 底下照樣能歸檔
chmod 555 "$W/openspec"
rc=0; out="$(opsx drop "$WV" --repo "$W" -- 不要了 2>&1)" || rc=$?
chmod 755 "$W/openspec"
[ "$rc" -ne 0 ] || fail "workplan 寫不進去要回非 0：$out"
assert_no_file "$W/openspec/changes/$WV"
case "$out" in *"已捨棄並歸檔，但 workplan 沒拿掉"*) ;; *) fail "要說已歸檔、workplan 沒拿掉：$out" ;; esac
assert_grep '^      - name: wv$' "$W/openspec/workplan.yaml"
# 試算過了、歸檔時才有人把 workplan 改成形狀不對（D10）：訊息說卡已歸檔、要手動拿掉，不能再說沒有動卡
WK="$(opsx new --name wk --repo "$W" -- 歸檔後 workplan 才壞)"
printf '%s\n' 'features:' '  - name: fk' '    prs:' '      - name: wk' '        branch: feat/wk/m' '        status: pending' '        changes:' '          - name: wk' '            status: pending' > "$W/openspec/workplan.yaml"
# close_card 換成「搬進 archive 後把 feature 的 depends-on 改成字串」：試算時形狀還是對的
rc=0; out="$(python3 -I -B -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import inboxmerge
def close_then_break(card_dir, *_):
    os.makedirs(os.path.join(os.path.dirname(card_dir), "archive"), exist_ok=True)
    os.rename(card_dir, os.path.join(os.path.dirname(card_dir), "archive", "2026-12-24-wk"))
    with open(sys.argv[3], "a", encoding="utf-8") as f:
        f.write("    depends-on: wz\n")
    return 0
inboxmerge.close_card = close_then_break
sys.exit(inboxmerge.drop(sys.argv[2], "不要了", []))' "$OPSX_ROOT/bin/lib" "$W/openspec/changes/$WK" "$W/openspec/workplan.yaml" 2>&1)" || rc=$?
assert_eq "$rc" 4 "歸檔後 workplan 才壞：回 4（已捨棄，workplan 沒拿掉）：$out"
assert_no_file "$W/openspec/changes/$WK"
case "$out" in *"卡已歸檔"*) ;; *) fail "歸檔後才壞：要說卡已歸檔：$out" ;; esac
case "$out" in *"手動"*"depends-on"*) ;; *) fail "歸檔後才壞：要說手動從 workplan 拿掉它與依賴它的 depends-on：$out" ;; esac
case "$out" in *"沒有動卡"*) fail "歸檔後才壞：不能說沒有動卡：$out" ;; esac

# ========== 捨棄前先驗 workplan 形狀（drop-workplan-shape-check）==========
S2="$(mk_opsx_repo s2)"; SX="$(opsx new --name wx --repo "$S2" -- 要捨棄的)"; SCH="$S2/openspec/changes"
shape_refused() { # <說明> <訊息要含> <workplan 的各行…>：drop 回非 0，卡、decisions.tsv、workplan 都不動，沒有歸檔目錄
  local what="$1" word="$2"; shift 2
  printf '%s\n' "$@" > "$S2/openspec/workplan.yaml"
  local before; before="$(find "$SCH" -type f -exec shasum {} + | sort; shasum "$S2/openspec/workplan.yaml")"
  local rc=0 out; out="$(opsx drop "$SX" --repo "$S2" -- 不要了 2>&1)" || rc=$?
  SHAPE_OUT="$out"
  [ "$rc" -ne 0 ] || fail "${what}：形狀不對要拒絕：$out"
  case "$out" in *"$word"*) ;; *) fail "${what}：訊息要提到 ${word}：$out" ;; esac
  case "$out" in *"沒有捨棄"*) ;; *) fail "${what}：要說沒有捨棄：$out" ;; esac
  assert_eq "$(find "$SCH" -type f -exec shasum {} + | sort; shasum "$S2/openspec/workplan.yaml")" "$before" "${what}：卡與 workplan 都不動"
  assert_dir "$SCH/$SX"
  local arch=("$SCH"/archive/*-"$SX"); [ ! -e "${arch[0]}" ] || fail "${what}：卡不能被歸檔"
}
pr_lines() { # <PR 名> [depends-on 的值]
  printf '%s\n' "      - name: $1" "        branch: feat/$1/m" '        status: pending'
  [ -z "${2:-}" ] || printf '        depends-on: %s\n' "$2"
  printf '%s\n' '        changes:' "          - name: $1" '            status: pending'
}
shape_refused "features 是字串" features 'features: abc'
# depends-on 三列比對只有形狀錯才有的「<哪一層> 的 depends-on 不是 list」：wx-2 那列換成「改不乾淨」的錯也會提到 depends-on
shape_refused "PR 的 depends-on 是字串" "PR wx 的 depends-on 不是 list" 'features:' '  - name: fs' '    prs:' "$(pr_lines wx wy)"
shape_refused "最上層是 list" 最上層 '- features'
shape_refused "prs 是 mapping" prs 'features:' '  - name: fs' '    prs:' '      wx: pending'
shape_refused "changes 的元素是字串" changes 'features:' '  - name: fs' '    prs:' '      - name: wx' '        branch: feat/wx/m' '        status: pending' '        changes: [wx]'
shape_refused "feature 的 depends-on 是字串" "feature fs 的 depends-on 不是 list" 'features:' '  - name: fs' '    depends-on: fz' '    prs:' "$(pr_lines wx)"
shape_refused "無關 PR 的 depends-on 是字串 wx-2" "PR wy 的 depends-on 不是 list" 'features:' '  - name: fs' '    prs:' "$(pr_lines wx)" "$(pr_lines wy wx-2)"
case "$SHAPE_OUT" in *"改不乾淨"*) fail "無關 PR 的 depends-on 是字串 wx-2：要在形狀檢查擋下，不是走到改不乾淨：$SHAPE_OUT" ;; esac
# 形狀對：照常捨棄，依賴改寫照舊
printf '%s\n' 'features:' '  - name: fs' '    prs:' "$(pr_lines wx)" "$(pr_lines wy '[wx]')" > "$S2/openspec/workplan.yaml"
out="$(opsx drop "$SX" --repo "$S2" -- 不要了 2>&1)"; assert_eq "$?" 0 "形狀對的 workplan 照常捨棄：$out"
assert_no_file "$SCH/$SX"; arch=("$SCH"/archive/*-"$SX"); assert_dir "${arch[0]}"
assert_eq "$(python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import chain
fs = chain.load_workplan(sys.argv[2] + "/openspec/workplan.yaml").get("features") or []
print(" ".join("%s:%s" % (p["name"], ",".join(p.get("depends-on") or [])) for f in fs for p in f.get("prs") or []))' "$OPSX_ROOT/bin/lib" "$S2")" "wy:" "workplan 沒有 wx，wy 的 depends-on 沒有 wx"
# 沒有 workplan：照常捨棄
S3="$(mk_opsx_repo s3)"; S3X="$(opsx new --name wx --repo "$S3" -- 沒有 workplan)"
rm -f "$S3/openspec/workplan.yaml"
out="$(opsx drop "$S3X" --repo "$S3" -- 不要了 2>&1)"; assert_eq "$?" 0 "沒有 workplan 照常捨棄：$out"
assert_no_file "$S3/openspec/changes/$S3X"; arch=("$S3"/openspec/changes/archive/*-"$S3X"); assert_dir "${arch[0]}"
echo ok
