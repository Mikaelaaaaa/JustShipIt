#!/usr/bin/env bash
# opsx sync 的 api 來源（sources.toml 的 [[api]] 表）。驗收：specs/api-source、specs/board-sync「只跑 api」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes glab gh
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"
ROOT="$FX/code"; mkdir -p "$ROOT"
LOG="$OPSX_STATE_DIR/sync.log"
UF="$OPSX_STATE_DIR/unfiled"
TOML="$OPSX_STATE_DIR/sources.toml"
lastsync() { awk -F'\t' '$2=="sync"' "$LOG" | tail -1; }
logcols() { lastsync | python3 -I -c 'import re,sys
ts,src,new,text=sys.stdin.read().rstrip("\n").split("\t")
m=re.fullmatch(r"新建 (\d+) · 更新 (\d+) · 沒變 (\d+) · 錯誤 (\d+)(?:：(.*))?",text)
assert m and m[1]==new, (new,text)
print("\t".join([m[1],m[2],m[3],m[4],m[5] or ""]))'; }
# 標題比對不用 ==：macOS awk 依 locale 的排序比字串，不同的中文標題會比成相等
sect() { awk -v h="## $1" '/^## /{f=(index($0,h)==1 && length($0)==length(h));next} f&&NF' "$2"; }
firstline() { sect "$1" "$2" | head -1; }

# --- fake API：背景起在 127.0.0.1，測試結束時收掉 ---
FIXTURE="$FX/api.json"; REQS="$FX/api-requests.log"
printf '{}' > "$FIXTURE"; : > "$REQS"
python3 -I "$OPSX_ROOT/tests/fakes/api_server.py" "$FIXTURE" "$FX/api.port" "$REQS" >/dev/null 2>&1 &
API_PID=$!
trap 'kill "$API_PID" 2>/dev/null; rm -rf "$FX"' EXIT
n=0; until [ -f "$FX/api.port" ] || [ "$n" -ge 200 ]; do sleep 0.05; n=$((n + 1)); done
[ -f "$FX/api.port" ] || fail "fake API 沒起來"
BASE="http://127.0.0.1:$(cat "$FX/api.port")"
TOKEN='sk-test-SECRET-9f3a'; printf '%s\n' "$TOKEN" > "$FX/key"
LIST=/api/v1/projects/p1/issues

# api_table <name> [key=TOML 值 | -key]...：一張預設欄位的 [[api]]，key=值 覆寫或新增，-key 拿掉
api_table() {
  python3 -I -c 'import sys
base, key, name, *over = sys.argv[1:]
top = {"name": "\"%s\"" % name, "base_url": "\"%s\"" % base, "token_file": "\"%s\"" % key,
       "list_path": "\"/api/v1/projects/{project}/issues\"", "issue_path": "\"/api/v1/projects/{project}/issues/{id}\"",
       "projects": "[\"p1\"]", "assignee": "\"u1\"", "statuses": "[\"todo\", \"in_progress\", \"backlog\"]", "limit": "100"}
for o in over:
    if o.startswith("-"):
        del top[o[1:]]
    else:
        k, _, v = o.partition("=")
        top[k] = v
fields = dict(items="data", next_cursor="nextCursor", cursor_param="cursor", id="id", key="displayId", title="title",
              body="description", status="status", assignees="assigneeIds", updated="updatedAt", comments="comments",
              comment_author="authorName", comment_time="createdAt", comment_body="body")
print("[[api]]")
print("".join("%s = %s\n" % kv for kv in top.items()), end="")
print("[api.fields]")
print("".join("%s = \"%s\"\n" % kv for kv in fields.items()))' "$BASE" "$FX/key" "$@"
}

# fx <issues JSON> [另外的路由 JSON]：寫 fake API 的 fixture。issue 欄位 key 必填；
# project（p1）、id（id-<key 小寫>）、assignees（["u1"]）、status（todo）、title、body、comments（[]）、updated、page（0）有預設。
# 每個 project 依 page 分頁，第 n 頁的下一頁 cursor 是 c<n+1>，最後一頁 null；每張 issue 另有單張路由（多帶 comments）
fx() {
  local extra="${2:-}"; [ -n "$extra" ] || extra='{}'
  python3 -I -c 'import json,sys
issues, extra = json.loads(sys.argv[2]), json.loads(sys.argv[3])
routes, pages = {}, {"p1": {0: []}}
for i in issues:
    i = dict({"project": "p1", "id": "id-" + i["key"].lower(), "assignees": ["u1"], "status": "todo", "title": "標題 " + i["key"],
              "body": "內文 " + i["key"], "comments": [], "updated": "2026-12-01T00:00:00Z", "page": 0}, **i)
    issue = {"id": i["id"], "displayId": i["key"], "title": i["title"], "description": i["body"], "status": i["status"],
             "assigneeIds": i["assignees"], "updatedAt": i["updated"]}
    pages.setdefault(i["project"], {}).setdefault(i["page"], []).append(issue)
    routes["/api/v1/projects/%s/issues/%s" % (i["project"], i["id"])] = {"status": 200, "json": dict(issue, comments=i["comments"])}
for project, by_page in pages.items():
    last = max(by_page)
    for n in range(last + 1):
        path = "/api/v1/projects/%s/issues" % project + ("?c%d" % n if n else "")
        routes[path] = {"status": 200, "json": {"data": by_page.get(n, []), "nextCursor": "c%d" % (n + 1) if n < last else None}}
routes.update(extra)
json.dump(routes, open(sys.argv[1], "w"), ensure_ascii=False)' "$FIXTURE" "$1" "$extra"
}
# 收到的請求：list_queries 印列表請求的 query，一行一個；detail_count <id> 印那張單張被 GET 幾次
list_queries() { python3 -I -c 'import json,sys
for l in open(sys.argv[1]):
    r = json.loads(l)
    if r["path"] == sys.argv[2]: print(r["query"])' "$REQS" "${1:-$LIST}"; }
detail_count() { grep -c "\"path\": \"$LIST/$1\"" "$REQS"; }
run_api() { opsx sync --root "$ROOT" --source api > "$FX/out" 2> "$FX/err"; }
# 分頁停不下來的話 run_api 會一直跑：最多等 10 秒，沒停就算失敗。
# set -m 讓背景的 run_api 自成一個 process group，逾時時連 opsx、sync.py、api.py 一起收掉，不留著 sync 鎖
run_api_bounded() {
  set -m; run_api & local pid=$! n=0; set +m
  while kill -0 "$pid" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
  if kill -0 "$pid" 2>/dev/null; then kill -- -"$pid"; wait "$pid"; fail "sync 10 秒沒跑完（$1）：$(tail -3 "$REQS")"; fi
  wait "$pid"
}
reset_cards() { rm -rf "$UF"; find "$ROOT" -path '*/openspec/changes/acme-*' -prune -exec rm -rf {} +; : > "$REQS"; }

# ========== 1.1 卡帶標題、內文與留言 · 進待分類 · key 只在 header · 只跑 api ==========
api_table acme > "$TOML"
fx '[{"key":"P-7","title":"匯出壞了","body":"按下去沒反應","comments":[{"authorName":"小明","createdAt":"2026-12-01T10:00:00Z","body":"我也遇到"},{"authorName":"小華","createdAt":"2026-12-02T09:00:00Z","body":"已重現"}]},
     {"key":"P-8","body":"只有內文"},{"key":"P-1"}]'
run_api; assert_eq "$?" 0 "sync api: $(cat "$FX/out" "$FX/err")"
C7="$UF/acme-p1-p-7.md"
assert_file "$C7"; assert_grep '^source: acme:p1:P-7$' "$C7"; assert_grep '^type: 功能$' "$C7"
assert_eq "$(firstline 一句話 "$C7")" 匯出壞了
assert_eq "$(sect 內文 "$C7")" "$(printf '按下去沒反應\n小明 · 2026-12-01T10:00:00Z：我也遇到\n小華 · 2026-12-02T09:00:00Z：已重現')" "內文後面依序接留言"
assert_grep '^upstream_updated: 2026-12-01T00:00:00Z$' "$C7"
assert_grep '^upstream_project: p1$' "$C7"; assert_grep '^upstream_id: id-p-7$' "$C7"
assert_eq "$(sect 證據 "$C7")" "- acme:p1:P-7 · $BASE$LIST/id-p-7"
# 沒有留言：內文只有 issue 內文
assert_eq "$(sect 內文 "$UF/acme-p1-p-8.md")" "只有內文" "沒有留言不加留言行"
# 沒設 path 進待分類
assert_grep '^source: acme:p1:P-1$' "$UF/acme-p1-p-1.md"
assert_eq "$(find "$ROOT" -path '*/openspec/changes/*' | wc -l | tr -d ' ')" 0 "沒設 path 不在 repo 建殼"
assert_eq "$(logcols)" "$(printf '3\t0\t0\t0\t')"
# key 只在 header：每個請求都帶 Bearer 與 User-Agent
assert_eq "$(python3 -I -c 'import json,sys
rows = [json.loads(l) for l in open(sys.argv[1])]
print(len(rows) > 0 and all(r["authorization"] == "Bearer " + sys.argv[2] and r["user_agent"] and not r["user_agent"].startswith("Python-urllib")
                            and sys.argv[2] not in r["path"] + r["query"] for r in rows))' "$REQS" "$TOKEN")" True "每個請求都要 Bearer 與自己的 User-Agent，key 不進 URL：$(cat "$REQS")"
assert_eq "$(detail_count id-p-7)" 1 "留言從單張 GET 取"
# 只跑 api：不呼叫 glab、gh，debt.json 不變（沒跑 debt 就不會有）
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "--source api 不呼叫 glab、gh"
assert_no_file "$OPSX_STATE_DIR/debt.json"
# 重跑不長新卡
files="$(find "$UF" -name '*.md' | sort)"
run_api; assert_eq "$?" 0
assert_eq "$(find "$UF" -name '*.md' | sort)" "$files"; assert_eq "$(logcols | cut -f1,4)" "$(printf '0\t0')"
# 兩個 project 顯示編號相同：source 鍵帶 project，各建一張
api_table acme 'projects=["p1", "p2"]' > "$TOML"; reset_cards
fx '[{"key":"P-12","project":"p1"},{"key":"P-12","project":"p2"}]'
run_api; assert_eq "$?" 0
assert_grep '^source: acme:p1:P-12$' "$UF/acme-p1-p-12.md"
assert_grep '^source: acme:p2:P-12$' "$UF/acme-p2-p-12.md"
assert_eq "$(logcols | cut -f1,4)" "$(printf '2\t0')"
# project 名很長：slug 截 <name>-<project> 那段，顯示編號整段留下
LONGP=a-very-long-project-name-0123456789
api_table acme "projects=[\"$LONGP\"]" > "$TOML"; reset_cards
fx "[{\"key\":\"P-1\",\"project\":\"$LONGP\"},{\"key\":\"P-2\",\"project\":\"$LONGP\"}]"
run_api; assert_eq "$?" 0
assert_eq "$(grep -l "^source: acme:$LONGP:P-1$" "$UF"/*.md | xargs -n1 basename)" acme-a-very-long-project-nam-p-1.md
assert_eq "$(grep -l "^source: acme:$LONGP:P-2$" "$UF"/*.md | xargs -n1 basename)" acme-a-very-long-project-nam-p-2.md
api_table acme > "$TOML"

# ========== 1.2 只拉指派給自己且狀態在清單內的 issue ==========
filter_row() { # <assignees JSON> <status> <有|沒有>
  reset_cards
  fx "[{\"key\":\"P-1\",\"assignees\":$1,\"status\":\"$2\"}]"
  run_api; assert_eq "$?" 0 "filter $1 $2"
  if [ "$3" = 有 ]; then
    assert_grep '^source: acme:p1:P-1$' "$UF/acme-p1-p-1.md"
  else
    assert_no_file "$UF/acme-p1-p-1.md"
    assert_eq "$(detail_count id-p-1)" 0 "篩掉的 issue 不 GET 單張（$1 $2）"
  fi
}
filter_row '["u1"]' todo 有
filter_row '["u1"]' in_progress 有
filter_row '["u1"]' backlog 有
filter_row '["u2"]' todo 沒有
filter_row '["u1"]' awaiting_decision 沒有
filter_row '["u1"]' done 沒有
filter_row '["u1"]' cancelled 沒有
filter_row '["u2","u1"]' todo 有
filter_row '[]' todo 沒有

# --- 沒有 [[api]] 不打任何 API ---
reset_cards; printf '# 沒有 api\n' > "$TOML"
run_api; assert_eq "$?" 0
assert_eq "$(wc -l < "$REQS" | tr -d ' ')" 0 "沒有 [[api]] 不打 API"
assert_eq "$(logcols | cut -f4)" 0

# --- 三頁都拉到：第 2、3 次帶前一頁的 cursor，每次都帶 limit ---
api_table acme > "$TOML"; reset_cards
fx '[{"key":"P-1","page":0},{"key":"P-2","page":1},{"key":"P-3","page":2}]'
run_api; assert_eq "$?" 0
assert_eq "$(logcols | cut -f1)" 3 "三頁各一張"
assert_eq "$(list_queries)" "$(printf 'limit=100\nlimit=100&cursor=c1\nlimit=100&cursor=c2')"

# --- 第一頁就沒有下一頁：只打一次列表 ---
reset_cards; fx '[{"key":"P-1"}]'
run_api; assert_eq "$?" 0
assert_eq "$(list_queries)" "limit=100"

# --- 最後一頁回空字串：停，不再拉 ---
reset_cards; fx '[]' "{\"$LIST\":{\"status\":200,\"json\":{\"data\":[],\"nextCursor\":\"\"}}}"
run_api_bounded 空字串; assert_eq "$?" 0
assert_eq "$(list_queries)" "limit=100"
assert_eq "$(logcols | cut -f4)" 0 "空字串不算錯：$(lastsync)"

# ========== 1.3 有 path 建殼進 repo ==========
A="$(mk_opsx_repo a)"; mv "$A" "$ROOT/a"; A="$(cd "$ROOT/a" && pwd -P)"
CH="$A/openspec/changes"
api_table acme "path=\"$A\"" > "$TOML"; reset_cards
fx '[{"key":"P-1","title":"舊標題"}]'
run_api; assert_eq "$?" 0 "path: $(cat "$FX/out" "$FX/err")"
I="$CH/acme-p1-p-1/inbox.md"
assert_file "$I"; assert_grep '^source: acme:p1:P-1$' "$I"
assert_no_file "$UF"
assert_eq "$(logcols | cut -f1,4)" "$(printf '1\t0')"

# --- path 不是 opsx repo：不建卡、記錯 ---
mkdir -p "$FX/plain"
api_table acme "path=\"$FX/plain\"" > "$TOML"
fx '[{"key":"P-9"}]'
run_api; assert_eq "$?" 0
assert_eq "$(find "$FX/plain" "$CH" -name 'acme-p1-p-9*' | wc -l | tr -d ' ')" 0 "path 不是 opsx repo 不建卡"
assert_no_file "$UF"
[ "$(logcols | cut -f4)" -ge 1 ] || fail "要記錯：$(lastsync)"
logcols | cut -f5 | grep -qF "$FX/plain" || fail "錯誤要含 path：$(lastsync)"

# ========== 1.4 上游變動只更新或標記已進 repo 的卡 ==========
api_table acme "path=\"$A\"" > "$TOML"
# --- 還沒 explore 的卡上游改了 ---
fx '[{"key":"P-1","title":"新標題","updated":"2026-12-03T00:00:00Z"}]'
run_api; assert_eq "$?" 0
assert_eq "$(firstline 一句話 "$I")" 新標題
assert_grep '^upstream_updated: 2026-12-03T00:00:00Z$' "$I"
assert_eq "$(logcols | cut -f2)" 1

# --- 狀態變成清單外：清單沒有它，查單張，不在 statuses 才標 closed ---
cp "$I" "$FX/open.md"
closed_row() { # <單張的 status> <closed|不變> [清單裡它的 assignees JSON]
  cp "$FX/open.md" "$I"; : > "$REQS"
  if [ -n "${3:-}" ]; then
    fx "[{\"key\":\"P-1\",\"title\":\"新標題\",\"updated\":\"2026-12-03T00:00:00Z\",\"assignees\":$3,\"status\":\"$1\"}]"
  else
    fx '[]' "{\"$LIST/id-p-1\":{\"status\":200,\"json\":{\"id\":\"id-p-1\",\"status\":\"$1\"}}}"
  fi
  run_api; assert_eq "$?" 0 "closed $1"
  assert_eq "$(detail_count id-p-1)" 1 "清單沒有它要查單張：$1"
  if [ "$2" = closed ]; then assert_grep '^upstream: closed$' "$I"; else assert_eq "$(cat "$I")" "$(cat "$FX/open.md")" "status $1 不動卡"; fi
  assert_eq "$(logcols | cut -f4)" 0 "closed $1：$(lastsync)"
}
closed_row done closed
closed_row cancelled closed
closed_row awaiting_decision closed
closed_row todo 不變 '["u2"]'
# 已標 closed 的不再查
closed_row done closed
: > "$REQS"; run_api
assert_eq "$(detail_count id-p-1)" 0 "已標 closed 的不再查"

# --- 上游刪掉：清單沒有它、單張回 404，標 closed，不記錯 ---
cp "$FX/open.md" "$I"; : > "$REQS"; fx '[]'
run_api; assert_eq "$?" 0
assert_eq "$(detail_count id-p-1)" 1 "清單沒有它要查單張：404"
assert_grep '^upstream: closed$' "$I"
assert_eq "$(logcols | cut -f2,4)" "$(printf '1\t0')" "404 標關閉不記錯：$(lastsync)"

# --- 查狀態回 503：只記錯，卡不動（不能把所有失敗都當上游刪了）---
cp "$FX/open.md" "$I"; : > "$REQS"; fx '[]' "{\"$LIST/id-p-1\":{\"status\":503,\"text\":\"busy\"}}"
run_api; assert_eq "$?" 0
assert_eq "$(cat "$I")" "$(cat "$FX/open.md")" "503 不動卡"
[ "$(logcols | cut -f4)" -ge 1 ] || fail "503 要記錯：$(lastsync)"
logcols | cut -f5 | grep -qF 'acme:p1:P-1' || fail "503 的錯誤要帶 source：$(lastsync)"

# --- 同表一張壞、其他照建：壞的那張記錯、不被當成消失去標關閉 ---
same_table_bad() { # <說明> <錯誤訊息含>
  cp "$FX/open.md" "$I"; : > "$REQS"; rm -rf "$CH/acme-p1-p-2"
  run_api; assert_eq "$?" 0 "同表一張壞（$1）"
  assert_grep '^source: acme:p1:P-2$' "$CH/acme-p1-p-2/inbox.md"
  assert_not_grep '^upstream: closed$' "$I"
  assert_eq "$(logcols | cut -f1,4)" "$(printf '1\t1')" "同表一張壞（$1）：$(lastsync)"
  logcols | cut -f5 | grep -qF -- "$2" || fail "錯誤要含 $2（$1）：$(lastsync)"
}
fx '[{"key":"P-1","title":"新標題","updated":"2026-12-03T00:00:00Z"},{"key":"P-2"}]' "{\"$LIST/id-p-1\":{\"status\":404,\"text\":\"gone\"}}"
same_table_bad 單張404 acme:p1:P-1
fx '[{"key":"P-1","title":"新標題","updated":"2026-12-03T00:00:00Z","comments":[{"authorName":null,"createdAt":"2026-12-01T10:00:00Z","body":"x"}]},{"key":"P-2"}]'
same_table_bad 留言作者null acme:p1:P-1
# 列表上的欄位壞：指派清單是 null 或不是字串陣列（讀不到編號前，錯誤只帶表名）、指派給自己的 status 是 null
fx '[{"key":"P-1","assignees":null},{"key":"P-2"}]'
same_table_bad 指派null assigneeIds
fx '[{"key":"P-1","assignees":[123]},{"key":"P-2"}]'
same_table_bad 指派是數字 assigneeIds
fx '[{"key":"P-1","status":null},{"key":"P-2"}]'
same_table_bad status是null acme:p1:P-1
# 單張 GET 卡住：20 秒逾時後那張記錯，不等到平台回應
fx '[{"key":"P-1","title":"新標題","updated":"2026-12-03T00:00:00Z"},{"key":"P-2"}]' "{\"$LIST/id-p-1\":{\"status\":200,\"delay\":25,\"json\":{\"id\":\"id-p-1\",\"displayId\":\"P-1\",\"title\":\"新標題\",\"description\":\"x\",\"status\":\"todo\",\"assigneeIds\":[\"u1\"],\"updatedAt\":\"2026-12-03T00:00:00Z\",\"comments\":[]}}}"
t0=$SECONDS; same_table_bad 單張逾時 acme:p1:P-1
[ $((SECONDS - t0)) -lt 25 ] || fail "單張逾時要在 20 秒放棄，這次等了 $((SECONDS - t0)) 秒"
rm -rf "$CH/acme-p1-p-2"

# --- 待分類的卡不動，也不查單張 ---
api_table acme > "$TOML"; reset_cards
fx '[{"key":"P-1","title":"原標題"}]'
run_api; assert_eq "$?" 0
assert_file "$UF/acme-p1-p-1.md"; cp "$UF/acme-p1-p-1.md" "$FX/uf.md"
: > "$REQS"
fx '[{"key":"P-1","title":"改過的標題","status":"done","updated":"2026-12-04T00:00:00Z"}]'
run_api; assert_eq "$?" 0
assert_eq "$(cat "$UF/acme-p1-p-1.md")" "$(cat "$FX/uf.md")" "待分類的卡不動"
assert_eq "$(detail_count id-p-1)" 0 "待分類的卡不查單張狀態"

# ========== 1.5 失敗只記錯，不中斷其他來源 ==========
# bad 的專案是 pb：列表與單張的回應各自設
BAD_LIST=/api/v1/projects/pb/issues
fail_row() { # <訊息含> <bad 表的覆寫...>
  local want="$1"; shift
  reset_cards
  { api_table bad 'projects=["pb"]' "$@"; api_table acme; } > "$TOML"
  run_api_bounded "$want"; assert_eq "$?" 0 "失敗也退出 0（${want}）：$(cat "$FX/out" "$FX/err")"
  assert_file "$UF/acme-p1-p-1.md"
  [ "$(logcols | cut -f4)" -ge 1 ] || fail "要記錯（${want}）：$(lastsync)"
  logcols | cut -f5 | grep -qF -- "$want" || fail "第一個錯誤要含 ${want}：$(lastsync)"
}
bad_issue='{"id":"b1","displayId":"B-1","title":"t","description":"d","status":"todo","assigneeIds":["u1"],"updatedAt":"2026-12-01T00:00:00Z"}'
fx '[{"key":"P-1"}]'
fail_row token_file 'token_file="/nonexistent/key"'
logcols | cut -f5 | grep -qF bad || fail "訊息帶表名：$(lastsync)"
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":500,\"text\":\"boom\"}}"
fail_row 500
logcols | cut -f5 | grep -qF bad || fail "訊息帶表名：$(lastsync)"
logcols | cut -f5 | grep -qF boom || fail "訊息帶回應 body：$(lastsync)"
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":401,\"text\":\"bad token\"}}"
fail_row 401
# 出錯時也不外洩
for f in "$FX/out" "$FX/err" "$LOG"; do assert_not_grep "$TOKEN" "$f"; done
[ -z "$(grep -rlF "$TOKEN" "$UF" "$ROOT")" ] || fail "key 出現在卡裡"
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":200,\"text\":\"<html>oops</html>\"}}"
fail_row JSON
logcols | cut -f5 | grep -qF bad || fail "訊息帶表名：$(lastsync)"
fx '[{"key":"P-1"}]'
fail_row assignee -assignee
logcols | cut -f5 | grep -qF bad || fail "訊息帶表名：$(lastsync)"
fail_row name -name
fail_row gitlab 'name="gitlab"'
logcols | cut -f5 | grep -qF name || fail "訊息點名 name：$(lastsync)"
fail_row Acme_1 'name="Acme_1"'
logcols | cut -f5 | grep -qF name || fail "訊息點名 name：$(lastsync)"
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":200,\"json\":{\"data\":[{\"id\":\"b1\",\"displayId\":\"B-1\",\"title\":\"t\",\"description\":\"d\",\"status\":\"todo\",\"assigneeIds\":\"u1\",\"updatedAt\":\"x\"}],\"nextCursor\":null}}}"
fail_row assigneeIds
logcols | cut -f5 | grep -qF bad || fail "訊息帶表名：$(lastsync)"
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":200,\"json\":{\"data\":[$bad_issue],\"nextCursor\":null}}}"
fail_row 404
logcols | cut -f5 | grep -qF bad || fail "訊息帶表名：$(lastsync)"
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":200,\"json\":{\"rows\":[],\"nextCursor\":null}}}"
fail_row data
fail_row limit 'limit="100"'
# 轉址不跟：跟了的話 Authorization 會被帶到轉址目標
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":302,\"text\":\"moved\",\"location\":\"/leak\"}}"
fail_row 302
assert_eq "$(grep -c '"path": "/leak"' "$REQS")" 0 "不跟著轉址送出 key"
# 分頁：回用過的 cursor、cursor 不是字串、limit 小於 1
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":200,\"json\":{\"data\":[],\"nextCursor\":\"c1\"}},\"$BAD_LIST?c1\":{\"status\":200,\"json\":{\"data\":[],\"nextCursor\":\"c1\"}}}"
fail_row 用過的
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":200,\"json\":{\"data\":[],\"nextCursor\":5}}}"
fail_row nextCursor
fx '[{"key":"P-1"}]'
fail_row limit 'limit=0'
# base_url 沒有 scheme、key 檔中間有換行：只壞那張表
fail_row base_url "base_url=\"127.0.0.1:${BASE##*:}\""
printf 'note\n%s\n' "$TOKEN" > "$FX/key2"
fail_row token_file "token_file=\"$FX/key2\""
for f in "$FX/out" "$FX/err" "$LOG"; do assert_not_grep "$TOKEN" "$f"; done
# 同名的兩張表、相對路徑的 path
reset_cards; { api_table acme; api_table acme 'projects=["pb"]'; } > "$TOML"
run_api_bounded 同名; assert_eq "$?" 0
assert_file "$UF/acme-p1-p-1.md"
logcols | cut -f5 | grep -qF 重複 || fail "同名要記錯：$(lastsync)"
fail_row path 'path="rel/dir"'
# 同名的第一張設定壞、第二張好：第二張也記重複，不讓 list 與 state 用到不同的表
reset_cards; { api_table acme 'limit=0'; api_table acme; } > "$TOML"
run_api_bounded 同名第一張壞; assert_eq "$?" 0
assert_no_file "$UF/acme-p1-p-1.md"
logcols | cut -f5 | grep -qF limit || fail "第一張要記 limit：$(lastsync)"
assert_eq "$(logcols | cut -f4)" 2 "第一張記 limit、第二張記重複：$(lastsync)"
# 佔位寫錯：{project.x}、{project[a]}；key 是全形字；name 結尾換行；name 是 customer
fx '[{"key":"P-1"}]'
fail_row list_path 'list_path="/p/{project.x}"'
fail_row list_path 'list_path="/p/{project[a]}"'
printf 'ａｂｃ\n' > "$FX/key3"
fail_row token_file "token_file=\"$FX/key3\""
fail_row name 'name="acme\n"'
fail_row name 'name="customer"'
# key 在錯誤內文第 190 字附近：先遮再截，key 的開頭也不能留下
PAD="$(printf '%190s' '' | tr ' ' x)"
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":401,\"text\":\"$PAD$TOKEN\"}}"
fail_row 401
for f in "$FX/out" "$FX/err" "$LOG"; do assert_not_grep "${TOKEN:0:8}" "$f"; done
[ -z "$(grep -rlF "${TOKEN:0:8}" "$UF" "$ROOT")" ] || fail "key 開頭出現在卡裡"
fx '[{"key":"P-1"}]' "{\"$BAD_LIST\":{\"status\":200,\"text\":\"$PAD$TOKEN\"}}"
fail_row JSON
for f in "$FX/out" "$FX/err" "$LOG"; do assert_not_grep "${TOKEN:0:8}" "$f"; done
[ -z "$(grep -rlF "${TOKEN:0:8}" "$UF" "$ROOT")" ] || fail "key 開頭出現在卡裡"

# --- 設定與回應都沒問題時不記錯 ---
api_table acme > "$TOML"; reset_cards
run_api; assert_eq "$?" 0
assert_eq "$(logcols | cut -f1,4)" "$(printf '1\t0')"

# --- key 不出現在任何輸出或檔案 ---
[ -z "$(grep -rlF "$TOKEN" "$OPSX_STATE_DIR" "$ROOT")" ] || fail "key 出現在 state 或 repo：$(grep -rlF "$TOKEN" "$OPSX_STATE_DIR" "$ROOT")"

echo ok
