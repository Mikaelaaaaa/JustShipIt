#!/usr/bin/env bash
# MR 五條件，drive / collect / merge / grant-gate 共用（herdr-board D5、specs/board-collect）。
#   mr_json  <card dir>  印 {"url","state","head_sha","conditions":{opened,not_draft,no_conflicts,pipeline,threads},"blocked_on","pipeline_status","stuck","error","created_at","merged_at"}
#            pipeline_status 是 CI 本身的狀態（GitLab 原值；GitHub 是 success、pending、failed、canceled、timed_out、manual），不受排在前面的條件遮住
#            stuck 是 MR 合不了、要人處理的第一個原因：已關閉（GitLab 合併中的 locked 不算）、CI 紅、pipeline 原值 canceled／skipped／manual／timed_out、
#              衝突、draft、要求修改；沒卡住、或查不到時是 null。CI 還在跑或其他 pipeline 狀態不給原因，但不遮住後面的原因。
#              Stop hook 的停住紀錄與 coordinate 的「MR 卡住」通知都讀它
#   mr_state <card dir>  印 ready | draft | conflicts | pipeline:<status> | threads:<n> | state:<s> | none（drive 用的短字串）
# 來源：report.md 的 ## MR 連結。project 從 URL 解出來用 -R 指定（不靠 cwd：server 的 cwd 不是那個 repo）。
#   gitlab 的 https://<host>/<group>/<proj>/-/merge_requests/<iid> 變成 glab mr view <iid> -R <host>/<group>/<proj> -F json；
#   github 的 https://github.com/<owner>/<repo>/pull/<n> 變成 gh pr view <n> -R <owner>/<repo> --json <fields>。
# 快取：$OPSX_STATE_DIR/cache/mr-<sha1(url) 前 12 碼>.json（鍵是 URL，不同 repo 同名卡不會串），
#   OPSX_MR_CACHE_TTL 秒（預設 60，0 = 每次都抓）；抓不到不寫快取；寫入用 mktemp，並行不互撞。
#   OPSX_MR_STALE_OK=1（只有 collect 帶）：過期的快取照樣回，重抓丟到背景；沒有快取時照舊同步抓。
# gh 沒有未解 thread 的欄位（reviewThreads 不是 --json 的欄位），threads 條件用 reviewDecision != CHANGES_REQUESTED 近似。

# forge CLI 的時間上限：OPSX_MR_TIMEOUT 秒，沒設就不限時（Stop hook 會設，它自己只有 10 秒；target-branch 沒設時用 30 秒）。
# 逾時先 SIGTERM、1 秒後 SIGKILL：gh / glab 是 Go 程式，runtime 接住 SIGALRM 不處理，alarm 殺不掉。
# 退出碼：124 逾時、127 找不到 perl 或那支 CLI；其餘照 CLI 的。
mr_forge() {
  [ -n "${OPSX_MR_TIMEOUT:-}" ] || { "$@"; return; }
  perl -e '
    my $t = shift; my $p = fork // die "fork: $!";
    if (!$p) { exec @ARGV or exit 127 }
    my $hit = 0;
    $SIG{ALRM} = sub { $hit++; kill($hit == 1 ? "TERM" : "KILL", $p); alarm 1 };
    alarm $t;
    my $r; do { $r = waitpid($p, 0) } while ($r < 0 && $!{EINTR});
    my $s = $?;
    exit($hit ? 124 : ($s & 127) ? 128 + ($s & 127) : $s >> 8);
  ' "$OPSX_MR_TIMEOUT" "$@"
}

# report.md 的 MR 網址拆成 forge 的 -R 參數，放進呼叫端可讀的 MR_FORGE（github | gitlab）、MR_PROJ、MR_IID。
# mr_json 與 target-branch 共用，URL 只在這裡解析
mr_url_parts() { # <url>
  local host
  MR_IID="$(printf '%s' "$1" | grep -oE '[0-9]+$')"
  host="$(printf '%s' "$1" | sed -E 's#^https?://([^/]+)/.*#\1#')"
  case "$1" in
    *github.com/*) MR_FORGE=github; MR_PROJ="$(printf '%s' "$1" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/.*#\1#')" ;;
    *) MR_FORGE=gitlab; MR_PROJ="$host/$(printf '%s' "$1" | sed -E 's#^https?://[^/]+/(.*)/-/merge_requests/.*#\1#')" ;;
  esac
}

# Stop hook 的 forge 上限：hook 要在 8 秒內結束，forge 之後的 stop_reason 和寫狀態檔還要約 2 秒，
# 所以給 6 減已用秒數，至少 1、最多 5
mr_stop_timeout() { # <已用秒數>
  local t=$(( 6 - $1 ))
  [ "$t" -gt 5 ] && t=5
  [ "$t" -lt 1 ] && t=1
  printf '%s\n' "$t"
}

mr_cache() { # <url>
  printf '%s/cache/mr-%s.json\n' "$OPSX_STATE_DIR" "$(printf '%s' "$1" | shasum | cut -c1-12)"
}

mr_age() { # <path> 印距 mtime 幾秒；檔案不在時不印、回 1
  local mtime; mtime="$(file_mtime "$1")" || return 1
  echo $(( $(date +%s) - mtime ))
}

# 過期快取照回；舊到 MR_STALE_FACTOR 倍 TTL 表示背景重抓一直沒寫回（讀不到時不寫快取），在 error 說出來，其餘欄位照快取
MR_STALE_FACTOR=10
mr_stale_out() { # <快取內容> <快取年齡> <ttl>
  if [ "$2" -lt $(( $3 * MR_STALE_FACTOR )) ]; then printf '%s\n' "$1"; return; fi
  printf '%s\n' "$1" | OPSX_MR_ERR="MR 狀態是 ${2} 秒前的快取，重抓一直沒成功" "$OPSX_PY" -I -c '
import json, os, sys
d = json.load(sys.stdin)
d["error"] = os.environ["OPSX_MR_ERR"]
print(json.dumps(d))'
}

# 過期快取的背景重抓（只有 OPSX_MR_STALE_OK=1 的 collect 會走到）。一個 MR 同時只有一支：鎖是 <cache>.lock 目錄。
# setsid 讓它離開 collect 的 process group（server.py 逾時會 killpg collect）；三個 fd 都接 /dev/null，collect 的 stdout 才關得掉。
mr_refresh_bg() { # <card dir> <cache>
  local lock="$2.lock"
  if ! mkdir "$lock" 2>/dev/null; then
    # 持有者把自己的 pid 寫在 lock/pid：pid 已經不在就立即接手；pid 還活著也只讓它抓 120 秒（pid 可能被別的行程重用，
    # 活著的重抓有 OPSX_MR_TIMEOUT=60 秒的上限，不會超過這個時間）。
    # 讀不到 pid 是持有者剛 mkdir、還沒寫 pid 的空窗（或剛放鎖），等到 lock 超過 120 秒才當死鎖。
    # lock 目錄已經不在（持有者剛放鎖）就只試 mkdir：先 rmdir 可能刪掉別支剛建的鎖
    local holder age
    holder="$(cat "$lock/pid" 2>/dev/null)" || holder=""
    if age="$(mr_age "$lock")"; then
      if [ -z "$holder" ] || kill -0 "$holder" 2>/dev/null; then [ "$age" -ge 120 ] || return 0; fi
      rm -f "$lock/pid"; rmdir "$lock" 2>/dev/null || true
    fi
    mkdir "$lock" 2>/dev/null || return 0
  fi
  OPSX_MR_TIMEOUT=60 perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' bash "$OPSX_ROOT/bin/opsx" mr "$1" --refresh "$lock" </dev/null >/dev/null 2>&1 &
  # 背景行程可能已經跑完並拿掉 lock：目錄還在才寫，檢查之後才被拿掉也不算錯
  if [ -d "$lock" ]; then { printf '%s\n' "$!" > "$lock/pid"; } 2>/dev/null || true; fi
}

# opsx mr <card dir> [--refresh [<lock>]]：印 mr_json；--refresh 跳過快取重抓、寫快取；帶 <lock> 時最後放掉那個鎖（mr_refresh_bg 拿的）
opsx_mr() {
  local d="${1:?用法：opsx mr <card dir> [--refresh [<lock>]]}" rc=0
  case "${2:-}" in
    "") mr_json "$d" ;;
    --refresh)
      OPSX_MR_REFRESH=1 mr_json "$d" >/dev/null || rc=$?
      [ -z "${3:-}" ] || { rm -f "$3/pid"; rmdir "$3"; }
      return "$rc" ;;
    *) die "opsx mr：不認得的參數 $2" ;;
  esac
}

mr_json() { # <card dir>
  local d="$1" url ttl cache raw rc=0 forge iid proj out tmp age body errf errline
  url="$(st_mr_url "$d")"
  if [ -z "$url" ]; then
    printf '{"url": null, "state": "none", "head_sha": null, "conditions": null, "blocked_on": null, "pipeline_status": null, "stuck": null, "error": null, "created_at": null, "merged_at": null}\n'; return
  fi
  ttl="${OPSX_MR_CACHE_TTL:-60}"
  cache="$(mr_cache "$url")"
  # 年齡與內容各讀一次：快取在中間被刪掉時當沒有快取，往下同步抓（被背景重抓換掉時讀到的是新內容）
  if [ "$ttl" -gt 0 ] && [ "${OPSX_MR_REFRESH:-}" != 1 ] && age="$(mr_age "$cache")" && body="$(cat "$cache" 2>/dev/null)"; then
    if [ "$age" -lt "$ttl" ]; then printf '%s\n' "$body"; return; fi
    if [ "${OPSX_MR_STALE_OK:-}" = 1 ]; then mr_stale_out "$body" "$age" "$ttl"; mr_refresh_bg "$d" "$cache"; return; fi
  fi
  mr_url_parts "$url"; forge="$MR_FORGE"; proj="$MR_PROJ"; iid="$MR_IID"
  errf="$(mktemp "${TMPDIR:-/tmp}/opsx-mr-err.XXXXXX")"
  case "$forge" in
    github) raw="$(mr_forge gh pr view "$iid" -R "$proj" --json state,isDraft,mergeable,mergeStateStatus,statusCheckRollup,reviewDecision,headRefOid,createdAt,mergedAt 2>"$errf")" || rc=$? ;;
    *) raw="$(mr_forge glab mr view "$iid" -R "$proj" -F json 2>"$errf")" || rc=$? ;;
  esac
  errline="$(sed -n '/[^[:space:]]/{p;q;}' "$errf")"; rm -f "$errf"
  out="$(OPSX_MR_RAW="$raw" OPSX_MR_RC="$rc" OPSX_MR_ERRLINE="$errline" "$OPSX_PY" -I - "$url" "$forge" "$proj" "$iid" <<'PY'
import json, os, sys
url, forge, proj, iid = sys.argv[1:5]
raw = os.environ.get("OPSX_MR_RAW", "").strip()   # heredoc 占了 stdin，原始 JSON 走環境變數
out = {"url": url, "state": "none", "head_sha": None, "conditions": None, "blocked_on": None, "pipeline_status": None, "stuck": None, "error": None, "created_at": None, "merged_at": None}
tool = "gh pr view %s -R %s" % (iid, proj) if forge == "github" else "glab mr view %s -R %s" % (iid, proj)
if not raw:
    rc = os.environ["OPSX_MR_RC"]
    if rc == "124":
        out["error"] = "%s 逾時（%s 秒）" % (tool, os.environ["OPSX_MR_TIMEOUT"])
    elif rc == "127":
        out["error"] = "%s 跑不起來：找不到 perl 或 %s" % (tool, tool.split()[0])
    elif os.environ.get("OPSX_MR_ERRLINE"):
        out["error"] = "%s 失敗：%s" % (tool, os.environ["OPSX_MR_ERRLINE"])
    else:
        out["error"] = "%s 沒回東西（沒登入、沒網路、或 project 不對）" % tool
    print(json.dumps(out)); sys.exit()
try:
    d = json.loads(raw)
except json.JSONDecodeError as e:
    out["error"] = "%s 回的不是 JSON：%s" % (tool, e)
    print(json.dumps(out)); sys.exit()
if forge == "github":
    # 跟 GitLab 的 pipeline 一樣：還有 check 沒跑完就是 pending；全部跑完才依 GitLab 的用詞歸類，取消、逾時、要人核准各自報，其他都是 failed，有 failed 就報 failed
    checks_ok, ended, running = True, set(), False
    rollup = d.get("statusCheckRollup") or []
    for c in rollup:
        if "conclusion" in c:   # CheckRun：要跑完而且過
            ok = c.get("status") == "COMPLETED" and c.get("conclusion") in ("SUCCESS", "NEUTRAL", "SKIPPED")
            running = running or c.get("status") != "COMPLETED"
            if c.get("status") == "COMPLETED" and not ok:
                ended.add({"CANCELLED": "canceled", "TIMED_OUT": "timed_out", "ACTION_REQUIRED": "manual"}.get(c.get("conclusion"), "failed"))
        else:                   # StatusContext：只有 state
            ok = c.get("state") == "SUCCESS"
            running = running or c.get("state") in ("PENDING", "EXPECTED")
            if c.get("state") in ("FAILURE", "ERROR"):
                ended.add("failed")
        checks_ok = checks_ok and ok
    checks_ended = None if running else next((s for s in ("failed", "timed_out", "canceled", "manual") if s in ended), None)
    # 沒有任何 check 跟 GitLab 沒有 pipeline 一樣：null、條件算過
    ps = None if not rollup else "success" if checks_ok else checks_ended or "pending"
    decision = d.get("reviewDecision") or ""
    # 任一欄位說衝突就是衝突；mergeable 還是 UNKNOWN 時 GitHub 還在算，不知道不等於沒衝突
    conflict = d.get("mergeable") == "CONFLICTING" or d.get("mergeStateStatus") == "DIRTY"
    c = {"opened": d.get("state") == "OPEN", "not_draft": not d.get("isDraft"),
         "no_conflicts": not conflict and d.get("mergeable") != "UNKNOWN",
         "pipeline": ps is None or ps == "success", "threads": decision != "CHANGES_REQUESTED"}
    sha, n, state = d.get("headRefOid"), (1 if decision == "CHANGES_REQUESTED" else 0), d.get("state")
    out.update(created_at=d.get("createdAt"), merged_at=d.get("mergedAt"), pipeline_status=ps)
else:
    ps = (d.get("head_pipeline") or d.get("pipeline") or {}).get("status")
    n = d.get("unresolved_discussions_count")
    if n is None:
        n = 0 if d.get("blocking_discussions_resolved", True) else 1
    conflict = bool(d.get("has_conflicts"))
    c = {"opened": d.get("state") == "opened", "not_draft": not (d.get("draft") or d.get("work_in_progress")),
         "no_conflicts": not conflict, "pipeline": ps is None or ps == "success", "threads": n == 0}
    sha, state = d.get("sha") or (d.get("diff_refs") or {}).get("head_sha"), d.get("state")
    out.update(created_at=d.get("created_at"), merged_at=d.get("merged_at"), pipeline_status=ps)
first = next((k for k in ("opened", "not_draft", "no_conflicts", "pipeline", "threads") if not c[k]), None)
short = {"opened": "state:%s" % state, "not_draft": "draft", "no_conflicts": "conflicts" if conflict else "mergeable:unknown",
         "pipeline": "pipeline:%s" % ps, "threads": "threads:%d" % n, None: "ready"}[first]
pst = out["pipeline_status"]
# CI 紅不被 draft 等排在前面的條件遮住；其他 pipeline 狀態（還在跑、不認得的）不算卡住，但不遮住後面的原因
ci = "CI 紅" if pst == "failed" else pst if pst in ("canceled", "skipped", "manual", "timed_out") else None
# GitLab 的 locked 是合併進行中，馬上會變 merged，不算已關閉
closed = not c["opened"] and not (forge == "gitlab" and state == "locked")
reasons = ("已關閉" if closed else None, ci, "衝突" if conflict else None,
           None if c["not_draft"] else "draft", None if c["threads"] else "要求修改")
stuck = next((s for s in reasons if s), None)
out.update(state=short, head_sha=sha, conditions=c, blocked_on=first, stuck=stuck)
print(json.dumps(out))
PY
)"
  if [ -n "$raw" ] && [ "$ttl" -gt 0 ]; then
    mkdir -p "$(dirname "$cache")"
    tmp="$(mktemp "$cache.XXXXXX")" && printf '%s\n' "$out" > "$tmp" && mv -f "$tmp" "$cache" || rm -f "$tmp"
  fi
  printf '%s\n' "$out"
}

# MR 全綠時卡還過不了的第一條（依賴還沒合進 main、還有沒勾的 task、邏輯表沒產好或格式不對、使用者沒審過這個版本、Review Findings 有沒處理的列、report.md 有留給人決定的項）：collect 的「可以合併」也照這個判。
# stdin 是 mr_json 的輸出；MR 不是 ready、沒有擋的條件、JSON 讀不懂或沒有 python 時印空字串（Stop hook 不能以非 0 結束）
mr_card_blocker() { # <card dir> <slug>
  OPSX_SLUG="$2" OPSX_DIR="$1" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I -c '
import json, os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import chain, mergeready
mr = json.load(sys.stdin)
d = os.environ["OPSX_DIR"]
with open(os.path.join(d, "report.md"), encoding="utf-8") as f:
    report = f.read()
map_path = os.path.join(d, "logic-map.md")
map_text = None
if os.path.isfile(map_path):
    try:
        with open(map_path, encoding="utf-8") as f:
            map_text = f.read()
    except UnicodeDecodeError:
        map_text = None  # 寫到一半的表跟 collect 一樣當沒有表
tasks_path = os.path.join(d, "tasks.md")
tasks_text = ""
if os.path.isfile(tasks_path):
    with open(tasks_path, encoding="utf-8") as f:
        tasks_text = f.read()
top = os.path.dirname(os.path.dirname(os.path.dirname(d)))   # d 是 <top>/openspec/changes/<slug>
got = mergeready.card_blockers(os.environ["OPSX_SLUG"], report, map_text, mr.get("head_sha"), tasks_text,
                               chain.unmerged_deps(top, os.environ["OPSX_SLUG"]))
print(got[0] if mr.get("state") == "ready" and got else "")' 2>/dev/null
}

# mr_json 失敗時給人看的一句：有錯誤文字照印（stderr 優先），兩者都空就寫退出碼
mr_fail_text() { # <退出碼> <stderr> <stdout>
  if [ -n "$2$3" ]; then printf 'mr_json 失敗：%s' "${2:-$3}"; else printf 'mr_json 退出碼 %s，沒有輸出' "$1"; fi
}

mr_state() { # <card dir>
  mr_json "$1" | "$OPSX_PY" -I -c 'import json,sys; print(json.load(sys.stdin)["state"])'
}
