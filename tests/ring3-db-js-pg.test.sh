#!/usr/bin/env bash
# ring3 建庫程式 DB_JS（bin/lib/ring3.py）對真的本機 Postgres：建、再建、刪、再刪，卡的角色碰不到別的庫。
# 驗收：openspec/changes/session-takes-ring3-sql-tests/subs/ring3-db-js-pg-test/specs/ring3-db-setup-integration/spec.md
# 要真的跑：OPSX_RING3_IT_URL 設本機 Postgres 管理帳號的 URL（連的庫名以 _test 結尾），
#          OPSX_RING3_IT_PKG 設裝了 postgres 套件的 package.json。沒設就印 SKIP: 並結束碼 0。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SELF="${BASH_SOURCE[0]}"
LIB="$OPSX_ROOT/bin/lib"

# self <URL> <PKG>：內層跑自己一次，不再叫自己
self() { OPSX_RING3_IT_SELF=1 OPSX_RING3_IT_URL="$1" OPSX_RING3_IT_PKG="$2" bash "$SELF" 2>&1; }
# 不連資料庫的檢查每台機器都跑：少一個變數要跳過，URL 設錯要失敗
if [ -z "${OPSX_RING3_IT_SELF:-}" ]; then
  out="$(self "" /nonexistent)"
  assert_eq "$?" 0 "沒設 OPSX_RING3_IT_URL 要結束碼 0：$out"
  case "$out" in "SKIP: "*OPSX_RING3_IT_URL*) ;; *) fail "沒設 OPSX_RING3_IT_URL 要印 SKIP: 行：$out" ;; esac
  out="$(self "postgresql://127.0.0.1:5432/x_test" "")"
  assert_eq "$?" 0 "沒設 OPSX_RING3_IT_PKG 要結束碼 0：$out"
  case "$out" in "SKIP: "*OPSX_RING3_IT_PKG*) ;; *) fail "沒設 OPSX_RING3_IT_PKG 要印 SKIP: 行：$out" ;; esac
  # PKG 給一個存在、但旁邊沒有 node_modules 的檔：失敗只會來自 URL 檢查，檢查退化時也在 require 就停，不會真的連線
  mkdir -p "$FX/nopkg"; printf '{}\n' > "$FX/nopkg/package.json"
  for bad in "postgresql://10.0.0.9:5432/x_test" "postgresql://127.0.0.1:5432/x_prod" "postgresql://127.0.0.1:5432/x_test?host=10.0.0.9" "http://127.0.0.1:5432/x_test" $'postgresql://127.0.0.1:5432/x_test\n?host=10.0.0.9'; do
    out="$(self "$bad" "$FX/nopkg/package.json")"
    [ "$?" -ne 0 ] || fail "URL 設錯要失敗：${bad}"
    case "$out" in *SKIP:*) fail "URL 設錯不是跳過：$out" ;; esac
    case "$out" in *"OPSX_RING3_IT_URL 不能用"*) ;; *) fail "URL 設錯要說是 URL 的問題（${bad}）：$out" ;; esac
  done
fi

if [ -z "${OPSX_RING3_IT_URL:-}" ] || [ -z "${OPSX_RING3_IT_PKG:-}" ]; then
  echo "SKIP: 沒設 OPSX_RING3_IT_URL（本機 Postgres 管理帳號、庫名 _test 結尾）或 OPSX_RING3_IT_PKG（裝了 postgres 套件的 package.json），沒連資料庫"
  exit 0
fi
# 用 ring3 自己的設定檢查（本機、沒有 ?host= 這類參數、庫名規則），URL 與密碼只經環境變數和 600 的暫存檔，不上命令列
CONF_DIR="$FX/ring3-it"
# base_url 只讀設定的第一行：環境變數要整個等於它通過的那一行，連線也只用那一行
got="$(python3 -I -c 'import os, sys
sys.path.insert(0, sys.argv[1])
import ring3
d, raw = sys.argv[2], os.environ["OPSX_RING3_IT_URL"]
os.makedirs(d, mode=0o700, exist_ok=True)
with open(os.open(os.path.join(d, ring3.CONF), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
    f.write(raw + "\n")
url, why = ring3.base_url(d)
if why is None and url != raw:
    why = "只能是一行 URL，前後不能有空白"
print("不能用：" + why if why else url)' "$LIB" "$CONF_DIR")" || fail "寫不了暫存的 ring3.conf"
case "$got" in "不能用："*) fail "OPSX_RING3_IT_URL $got" ;; esac
[ -f "$OPSX_RING3_IT_PKG" ] || fail "OPSX_RING3_IT_PKG 不是檔案：$OPSX_RING3_IT_PKG"

URL="$got" PKG="$OPSX_RING3_IT_PKG"
N="opsx_it_$$_test" PROBE="opsx_it_$$_probe_test" VICTIM="opsx_it_$$_victim_test" BAD="opsx_it_$$_bad"
DB_JS="$(python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import ring3; print(ring3.DB_JS)' "$LIB")" || fail "讀不到 ring3.DB_JS"
pw() { python3 -I -c 'import secrets; print(secrets.token_hex(16))'; }
# card_url <密碼>：照 ring3.card_url 組卡的角色連它自己的庫
card_url() { IT_DB="$N" IT_PW="$1" python3 -I -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import ring3; print(ring3.card_url(os.environ["OPSX_RING3_IT_URL"], os.environ["IT_DB"], os.environ["IT_PW"]))' "$LIB"; }
# db <create|drop> <庫名> [密碼]：照 ring3.db_op 的環境變數跑 DB_JS，不經 sandbox-exec（沙盒是 ring3.run 的事）
db() {
  OPSX_RING3_DB_OP="$1" OPSX_RING3_DB_NAME="$2" OPSX_RING3_ROLE_PW="${3:-}" OPSX_RING3_BASE_URL="$URL" OPSX_RING3_PKG="$PKG" node -e "$DB_JS"
}
# q <URL> <SQL>：印每列第一欄；SQL 被拒時印 ERR <SQLSTATE> <訊息第一行>、結束碼 3
Q_JS='
const pg = require("module").createRequire(process.env.Q_PKG)("postgres");
const sql = (pg.default || pg)(process.env.Q_URL, { max: 1, onnotice: () => {} });
sql.unsafe(process.env.Q_SQL)
  .then((rows) => { for (const r of rows) console.log(String(Object.values(r)[0])); return sql.end(); })
  .catch(async (e) => { console.log("ERR " + e.code + " " + e.message.split("\n")[0]); await sql.end().catch(() => {}); process.exit(3); });
'
q() { Q_PKG="$PKG" Q_URL="$1" Q_SQL="$2" node -e "$Q_JS"; }
# exists：「庫數 角色數」，只認 N
exists() { q "$URL" "select (select count(*) from pg_database where datname = '$N') || ' ' || (select count(*) from pg_roles where rolname = '$N')"; }
# denied <說明> <URL> <SQL>：要被拒，而且是權限不足（42501），不是語法錯或庫不存在
denied() {
  local out rc
  out="$(q "$2" "$3")"; rc=$?
  assert_eq "$rc" 3 "$1 要被拒：$out"
  case "$out" in "ERR 42501 "*) ;; *) fail "$1 要因權限不足被拒（42501）：$out" ;; esac
}

# 中途失敗、被中斷也刪掉建出的庫與角色；卡的角色擁有的庫先刪，角色才刪得掉。kill -9 時不跑，名稱前綴 opsx_it_ 可手動刪
cleanup() {
  q "$URL" "drop database if exists $PROBE with (force)" > /dev/null 2>&1
  q "$URL" "drop database if exists $VICTIM with (force)" > /dev/null 2>&1
  db drop "$N" > /dev/null 2>&1
  q "$URL" "drop database if exists $BAD with (force)" > /dev/null 2>&1
  q "$URL" "drop role if exists $BAD" > /dev/null 2>&1
  rm -rf "$FX"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP

# ---------- 建庫、再建、刪庫走真的 Postgres ----------
PW1="$(pw)"
out="$(db create "$N" "$PW1" 2>&1)" || fail "第一次建：$out"
assert_eq "$out" "created $N" "第一次建的輸出"
assert_eq "$(exists)" "1 1" "第一次建後庫與角色都存在"
assert_eq "$(q "$URL" "select pg_get_userbyid(datdba) from pg_database where datname = '$N'")" "$N" "庫的 owner 是同名角色"
echo "$out"

# ---------- 卡的角色碰不到別的庫 ----------
CARD="$(card_url "$PW1")"
assert_eq "$(q "$CARD" "select (rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls)::text from pg_roles where rolname = current_user")" false "卡的角色沒有 superuser、createdb、createrole、replication、bypassrls"
assert_eq "$(q "$CARD" "select count(*) from pg_auth_members where member = (select oid from pg_roles where rolname = current_user)")" 0 "卡的角色不屬於任何角色"
out="$(q "$CARD" "create table opsx_probe (id int)")" || fail "在自己的庫建表要成功：$out"
denied "卡的角色建庫" "$CARD" "create database $PROBE"
# 試刪的是管理帳號另建的一次性庫：權限真的壞掉時只會刪到它，不會刪到管理 URL 連的庫
out="$(q "$URL" "create database $VICTIM")" || fail "管理帳號建一次性庫：$out"
denied "卡的角色刪別人的庫" "$CARD" "drop database $VICTIM"
assert_eq "$(q "$URL" "select count(*) from pg_database where datname = '$VICTIM'")" 1 "別人的庫還在"

# ---------- 已建過再建一次：kept，換了新密碼後能登入 ----------
PW2="$(pw)"
out="$(db create "$N" "$PW2" 2>&1)" || fail "再建一次：$out"
assert_eq "$out" "kept $N" "再建一次的輸出"
assert_eq "$(exists)" "1 1" "再建後庫與角色都存在"
assert_eq "$(q "$(card_url "$PW2")" "select current_user")" "$N" "再建後用新密碼登入"
echo "$out"

# ---------- 庫名不以 _test 結尾：程式自己擋，Postgres 上沒有這個庫 ----------
out="$(db create "$BAD" "$(pw)" 2>&1)" && fail "庫名不以 _test 結尾要失敗：$out"
assert_eq "$(q "$URL" "select count(*) from pg_database where datname = '$BAD'")" 0 "沒建出 $BAD 庫"
assert_eq "$(q "$URL" "select count(*) from pg_roles where rolname = '$BAD'")" 0 "沒建出 $BAD 角色"

# ---------- 刪、再刪 ----------
out="$(db drop "$N" 2>&1)" || fail "刪：$out"
assert_eq "$out" "dropped $N" "刪的輸出"
assert_eq "$(exists)" "0 0" "刪後庫與角色都不存在"
out="$(db drop "$N" 2>&1)" || fail "再刪一次：$out"
assert_eq "$out" "dropped $N" "刪不存在的庫不報錯"
assert_eq "$(exists)" "0 0" "再刪後庫與角色都不存在"
echo "$out"

echo "ring3-db-js-pg ok"
