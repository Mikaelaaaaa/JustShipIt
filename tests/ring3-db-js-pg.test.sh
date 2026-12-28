#!/usr/bin/env bash
# ring3 建庫程式 DB_JS（bin/lib/ring3.py）對真的本機 Postgres：建、再建、刪、再刪，卡的角色碰不到別的庫。
# 驗收：openspec/changes/session-takes-ring3-sql-tests/subs/ring3-db-js-pg-test/specs/ring3-db-setup-integration/spec.md
# 要真的跑：OPSX_RING3_IT_URL 設本機 Postgres 管理帳號的 URL（連的庫名以 _test 結尾），
#          OPSX_RING3_IT_PKG 設裝了 postgres 套件的 package.json。沒設就印 SKIP: 並結束碼 0。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SELF="${BASH_SOURCE[0]}"

# 不連資料庫的檢查每台機器都跑：沒設變數要跳過，設錯要失敗。叫自己一次，內層不再叫
if [ -z "${OPSX_RING3_IT_SELF:-}" ]; then
  out="$(OPSX_RING3_IT_SELF=1 OPSX_RING3_IT_URL= OPSX_RING3_IT_PKG=/nonexistent bash "$SELF" 2>&1)"
  assert_eq "$?" 0 "沒設 OPSX_RING3_IT_URL 要結束碼 0：$out"
  case "$out" in "SKIP: "*OPSX_RING3_IT_URL*) ;; *) fail "沒設 OPSX_RING3_IT_URL 要印 SKIP: 行：$out" ;; esac
  for bad in "postgresql://10.0.0.9:5432/x_test" "postgresql://127.0.0.1:5432/x_prod"; do
    # PKG 給一個存在的檔，失敗只會來自 URL 檢查
    out="$(OPSX_RING3_IT_SELF=1 OPSX_RING3_IT_URL="$bad" OPSX_RING3_IT_PKG="$SELF" bash "$SELF" 2>&1)"
    [ "$?" -ne 0 ] || fail "URL 設錯要失敗：$bad"
    case "$out" in *SKIP:*) fail "URL 設錯不是跳過：$out" ;; esac
    case "$out" in *"OPSX_RING3_IT_URL 要連本機"*) ;; *) fail "URL 設錯要說是 URL 的問題：$out" ;; esac
  done
fi

if [ -z "${OPSX_RING3_IT_URL:-}" ] || [ -z "${OPSX_RING3_IT_PKG:-}" ]; then
  echo "SKIP: 沒設 OPSX_RING3_IT_URL（本機 Postgres 管理帳號、庫名 _test 結尾）或 OPSX_RING3_IT_PKG（裝了 postgres 套件的 package.json），沒連資料庫"
  exit 0
fi
# URL 帶密碼，錯誤訊息不印它
python3 -I -c 'import sys, urllib.parse as u
p = u.urlsplit(sys.argv[1])
sys.exit(0 if p.hostname in ("127.0.0.1", "localhost") and p.path.lstrip("/").endswith("_test") else 1)' "$OPSX_RING3_IT_URL" \
  || fail "OPSX_RING3_IT_URL 要連本機（127.0.0.1 或 localhost）、連的庫名以 _test 結尾"
[ -f "$OPSX_RING3_IT_PKG" ] || fail "OPSX_RING3_IT_PKG 不是檔案：$OPSX_RING3_IT_PKG"

URL="$OPSX_RING3_IT_URL" PKG="$OPSX_RING3_IT_PKG"
N="opsx_it_$$_test" PROBE="opsx_it_$$_probe_test" BAD="opsx_it_$$_bad"
ADMIN_DB="$(python3 -I -c 'import sys, urllib.parse as u; print(u.urlsplit(sys.argv[1]).path.lstrip("/"))' "$URL")"
DB_JS="$(python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import ring3; print(ring3.DB_JS)' "$OPSX_ROOT/bin/lib")" || fail "讀不到 ring3.DB_JS"
pw() { python3 -I -c 'import secrets; print(secrets.token_hex(16))'; }
# card_url <密碼>：卡的角色連它自己的庫，host 與 port 取管理 URL 的
card_url() {
  python3 -I -c 'import sys, urllib.parse as u
p = u.urlsplit(sys.argv[1])
port = ":%d" % p.port if p.port else ""
print(u.urlunsplit((p.scheme, "%s:%s@%s%s" % (sys.argv[2], sys.argv[3], p.hostname, port), "/" + sys.argv[2], p.query, "")))' "$URL" "$N" "$1"
}
# db <create|drop> <庫名> [密碼]：照 ring3.db_op 的環境變數跑 DB_JS，不經 sandbox-exec（沙盒是 ring3.run 的事）
db() {
  OPSX_RING3_DB_OP="$1" OPSX_RING3_DB_NAME="$2" OPSX_RING3_ROLE_PW="${3:-}" OPSX_RING3_BASE_URL="$URL" OPSX_RING3_PKG="$PKG" node -e "$DB_JS"
}
# q <URL> <SQL>：印每列第一欄；SQL 被拒時印 ERR <訊息第一行>、結束碼 3
Q_JS='
const pg = require("module").createRequire(process.env.Q_PKG)("postgres");
const sql = (pg.default || pg)(process.env.Q_URL, { max: 1, onnotice: () => {} });
sql.unsafe(process.env.Q_SQL)
  .then((rows) => { for (const r of rows) console.log(String(Object.values(r)[0])); return sql.end(); })
  .catch(async (e) => { console.log("ERR " + e.message.split("\n")[0]); await sql.end().catch(() => {}); process.exit(3); });
'
q() { Q_PKG="$PKG" Q_URL="$1" Q_SQL="$2" node -e "$Q_JS"; }
# exists：「庫數 角色數」，只認 N
exists() { q "$URL" "select (select count(*) from pg_database where datname = '$N') || ' ' || (select count(*) from pg_roles where rolname = '$N')"; }

# 中途失敗或被中斷也刪掉建出的庫與角色；kill -9 時不跑，名稱前綴 opsx_it_ 可手動刪
cleanup() {
  db drop "$N" > /dev/null 2>&1
  q "$URL" "drop database if exists $PROBE" > /dev/null 2>&1
  rm -rf "$FX"
}
trap cleanup EXIT

# ---------- 建庫、再建、刪庫走真的 Postgres ----------
PW1="$(pw)"
out="$(db create "$N" "$PW1" 2>&1)" || fail "第一次建：$out"
assert_eq "$out" "created $N" "第一次建的輸出"
assert_eq "$(exists)" "1 1" "第一次建後庫與角色都存在"
assert_eq "$(q "$URL" "select pg_get_userbyid(datdba) from pg_database where datname = '$N'")" "$N" "庫的 owner 是同名角色"
echo "$out"

# ---------- 卡的角色碰不到別的庫 ----------
CARD="$(card_url "$PW1")"
assert_eq "$(q "$CARD" "select rolsuper::text from pg_roles where rolname = current_user")" false "卡的角色不是 superuser"
# 先確定它不是管理庫的 owner，才試刪管理庫：這兩條沒過就不能冒刪掉真庫的險
assert_eq "$(q "$CARD" "select (pg_get_userbyid(datdba) = current_user)::text from pg_database where datname = '$ADMIN_DB'")" false "卡的角色不是管理庫的 owner"
out="$(q "$CARD" "create table opsx_probe (id int)")" || fail "在自己的庫建表要成功：$out"
out="$(q "$CARD" "create database $PROBE")"; rc=$?
assert_eq "$rc" 3 "卡的角色建庫要被拒：$out"
out="$(q "$CARD" "drop database $ADMIN_DB")"; rc=$?
assert_eq "$rc" 3 "卡的角色刪管理帳號連的庫要被拒：$out"
assert_eq "$(q "$URL" "select count(*) from pg_database where datname = '$ADMIN_DB'")" 1 "管理庫還在"

# ---------- 已建過再建一次：kept，換了新密碼後能登入 ----------
PW2="$(pw)"
out="$(db create "$N" "$PW2" 2>&1)" || fail "再建一次：$out"
assert_eq "$out" "kept $N" "再建一次的輸出"
assert_eq "$(exists)" "1 1" "再建後庫與角色都存在"
assert_eq "$(q "$(card_url "$PW2")" "select current_user")" "$N" "再建後用新密碼登入"
echo "$out"

# ---------- 庫名不以 _test 結尾：程式自己擋，Postgres 上沒有這個庫 ----------
out="$(db create "$BAD" "$(pw)" 2>&1)" && fail "庫名不以 _test 結尾要失敗：$out"
assert_eq "$(q "$URL" "select count(*) from pg_database where datname = '$BAD'")" 0 "沒建出 $BAD"

# ---------- 刪、再刪 ----------
out="$(db drop "$N" 2>&1)" || fail "刪：$out"
assert_eq "$out" "dropped $N" "刪的輸出"
assert_eq "$(exists)" "0 0" "刪後庫與角色都不存在"
out="$(db drop "$N" 2>&1)" || fail "再刪一次：$out"
assert_eq "$out" "dropped $N" "刪不存在的庫不報錯"
assert_eq "$(exists)" "0 0" "再刪後庫與角色都不存在"
echo "$out"

echo "ring3-db-js-pg ok"
