#!/usr/bin/env bash
# opsx collect [--root <dir>] [--state <dir>]：看板唯一的資料來源，印一份 JSON，不寫檔（mr.sh 的 cache/ 除外）。
# 讀三處：<root>/*/openspec/changes/*/（含 archive/）、<state>/{dispatch.json,workspaces.toml,unfiled/*.md} 與 <state>-protected/grants.toml、
# herdr agent list（不看 HERDR_ENV，叫不通記 errors）與 glab / gh（經 mr_json）。specs/board-collect/spec.md。
#
# 輸出：{generated_at, scopes[{workspace, repos[]}], repo_paths{repo: 實體路徑}, cards[], unfiled[{slug, title, source, found}],
#       debt{repo: [{file, line, limit, trigger}]}（<state>/debt.json，opsx sync 寫的 shortcut 快照；沒有檔時 {}），
#       last_sync（sync.log 最後一行，沒有檔時 null），
#       coordinator_stale（coordinator.log 最後一次「== 結束」超過 3 個協調週期、沒有結束列或沒有檔時 true）， coordinator_stale_minutes（判停的門檻，3 個協調週期的分鐘數，給看板 banner 顯示）， coordinator_unreachable（coordinate 判定事件送不進協調者 session）， coordinator_unreachable_since（判定送不到的開始時間，送得到時 null）， coordinator_session_up（斷線時協調者 session 還開著；沒斷線時 false），
#       dispatch_paused（<state>/dispatch-paused 在時 true：協調者不派新卡，看板顯示「暫停派新卡」）， main_checkout_stale{repo: {behind, reason, files[], since}}（<state>/main-stale/<repo>.json，主 checkout 跟不上 main 時 coordinate 寫的；沒有時 {}）， unmatched_agents[], errors[{source,message}],
#       progress{repo: {milestone, goal, remaining, mergeable, testing, developing, waiting_on_you, not_dispatched,
#         not_dispatched_planned[], at}}（每個 repo 一份；沒設 current_milestone 或 workplan 壞了時 milestone、goal 為 null，數全部活的 main change）}
# 每張卡：{repo, slug, title, kind, stage, section, since, waiting, open_gates[{id, opened_at}], dispatch,
#        mode（gaterule 看的派工模式，同 waiting.mode：條目的 mode，停掉的取停之前的；卡沒條目時看所屬 feature 的 session 條目；沒派出或已放掉是 null）, status, agent_status, mr,
#        source, upstream, stale, priority{level, reason, overridden}（已歸檔或算不出來時 null）,
#        dedup_checked（inbox frontmatter 的判過重複記號，opsx dedup 寫；沒有或空值時 null）,
#        notes[{at, text}]（inbox.md ## 派工指示，舊的在前）,
#        merged[{id, when, source, text, kind_of_work, type 或 area, evidence?}]（inbox.md 的 ## 併入： 段，依檔案順序；已歸檔的卡是 []）,
#        logic_map（卡目錄 logic-map.md 的全文，已歸檔的卡也讀；沒有檔時 null，讀不了時 null 並記一筆 errors）,
#        stopped{reason, at}（<state>/stop-said/<repo>-<slug> 的兩行，Stop hook 最後一次放行的原因與時間；沒有、不到兩行、讀不了、已歸檔時 null）,
#        hold（section 是等待中時說等什麼：等 CI | 等 <卡> 合併 | 等背景工作 | 等 agent 接手 | 等 agent 修（邏輯表只剩要改的列）| 等 agent 產邏輯表 | 等 agent 跑全套 | 等 agent 判審後改動 |
#              等協調者：邏輯表格式不對 | 等協調者：邏輯表沒產（MR 全綠、只差這幾條 report 類條件時，見 AGENT_HOLDS）| 等 relaunch | 使用者往後排 | 等協調者；其他欄 null）,
#        last_moved_at（status.json at、stopped.at、gate 最晚的 answered_at 三者最新的那個，ISO；三個都沒有時 null）,
#        session（收進 session 的主 change 才有："<repo>/<feature>"）,
#        feature{feature, main_done, main_total, sub_done, sub_total, current{slug, stage}|null, standalone}（卡所屬 workplan feature 的摘要，
#          跟 sessions[] 同鍵同算法；不在任何 feature 底下時自成一個：feature 是 slug、主 change 是卡自己、子 change 0/0、standalone true，
#          看板照它把 current null 寫成「已封存」而不是「已合併」）,
#        needs_you（卡上有要你回的題：待處理的卡，加上 pane 在工作、waiting 照 needs_human 要人的進行中卡；協調者的通知照這欄）,
#        progress_class ∈ mergeable | waiting_on_you | testing | developing | not_dispatched（不在進度範圍內為 null）}
# sessions[]：{repo, feature, section, main_done, main_total, sub_done, sub_total, current{slug, stage}|null,
#   mains[{slug, pr_status, stage, section, dispatch, agent_status, open_gates, waiting, subs[{slug, status, stage, worker, open_gates, waiting, hold（coordinate 代跑中的 ring3 題標示，否則 null）, needs_you}]}]}
#   section ∈ 待處理 | 進行中 | 等待中 | 待指派 | 收件匣 | 已完成（進行中＝pane 在工作，不分站別；apply 之後 herdr 讀不到也算、apply 之前 blocked 也算；
#   等待中＝apply 之後、pane 沒在工作；apply 之前 pane 閒著或 herdr 讀不到的算待指派；收件匣＝沒派出、stage 還是 explore）；
#   waiting.type ∈ 等待授權 | 等待決定 | type 不明 | 可以合併 | 終端機等待輸入 | report 待你決定；waiting.needs ∈ run | null；waiting.by ∈ coordinator | null
#
# gates.md 的格式（apply 步 5 寫、answer 改）：每個 gate 一段
#   ## <gate id>
#   type: approval | decision      action: push|mr|migrate|…（approval 才有）      status: open | answered      opened_at: <ISO>
#   needs: run（可選：建議欄是要人在終端機跑的指令；看板不給照建議）      type 沒寫或不在同義詞表內 → waiting.type 為 type 不明
#   by: coordinator（可選，跟 needs: run 一起寫：協調者 session 代跑，卡上只剩這種題時不進待處理）
#   waits-on: <卡名>（可選：這題要等那張卡合進 main 才能做；coordinate 只憑這個欄位停 pane，不從問題與建議的文字猜）
#   blocks-from: apply（可選：卡還沒有 tasks.md 時不算等人，不進 waiting，open_gates 照列；dispatch 的 install-deps 用）
#   問題: …   建議: …   選項: a | b (Recommended) | c（decision 才有）   證據: …   風險: …   預設: …
#   已確認: …（可多行，到下一個欄位為止）   answer: …（answered 時）

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/mr.sh"

opsx_collect() {
  local root="${OPSX_CODE_ROOT:-$HOME/code}" state="$OPSX_STATE_DIR"
  while [ $# -gt 0 ]; do
    case "$1" in
      --root) root="$2"; shift 2 ;;
      --state) state="$2"; shift 2 ;;
      *) die "collect: 不認得的參數 $1" ;;
    esac
  done
  [ -d "$root" ] || die "collect: --root 不是目錄：$root"
  # generated_at 在讀任何來源前取：看板拿它當 banner 看過的資料涵蓋到的時間點，不能晚於任何一次讀取
  local now; now="$(now_iso)"
  local work; work="$(mktemp -d "${TMPDIR:-/tmp}/opsx-collect.XXXXXX")"
  trap 'rm -rf "$work"' RETURN

  # bash 只掃目錄，每張卡寫一行 TSV（repo、slug、dir、archived、stage、mr 檔）給下面那段 python 組 JSON。
  # stage 用 stage_of，MR 用 mr_json，不另算；這裡不 fork python，1000 張卡就是 1000 次啟動。mr_json 只對有 MR 的卡跑。
  # archive 只取最新 N 張，已完成不能無限長。
  local repo_dir repo d slug archived stage mrfile no_mr n=0 archive_cap="${OPSX_COLLECT_ARCHIVE_CAP:-30}" seen_archive real
  : > "$work/cards.tsv"; : > "$work/legacy"; mkdir -p "$work/mr"
  # stage_of 判測試紀錄時順手寫下結果，下面的 python 讀它當卡的 tests，不讀 status.json 自報的
  local ST_VERDICT_DIR="$work/verdict"
  # repo 清單跟 sync、dispatch 同一份（sync.scan_repos）。sources.toml 寫壞或形狀不對只列 root 底下的 repo、記 errors；
  # 同名的兩個都不收、沒有 .git 的與讀不了的不收，都記 errors
  "$OPSX_PY" -I - "$root" "$state" > "$work/scan" <<'PY' || die "collect: 取 repo 清單失敗"
import os, pathlib, sys
sys.path.insert(0, os.path.join(os.environ["OPSX_ROOT"], "bin", "lib"))
import sync
root, state = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2])
try:
    sources = sync.source_paths(state)
except ValueError as e:
    print("error\t%s\t%s" % (state / "sources.toml", sync.sources_message(e)))
    sources = []
repos, conflicts, worktrees, skipped = sync.scan_repos(root, sources)
for name, path in repos.items():
    print("repo\t%s\t%s" % (name, path))
for name in worktrees:
    print("worktree\t%s" % name)
for name, paths in conflicts.items():
    print("error\trepos\t%s" % sync.conflict_message(name, paths))
for message in skipped.values():
    print("error\trepos\t%s" % message)
PY
  awk -F'\t' '$1=="repo"{print $2 "\t" $3}' "$work/scan" > "$work/repos"
  awk -F'\t' '$1=="worktree"{print $2}' "$work/scan" > "$work/worktrees"
  awk -F'\t' '$1=="error"{print $2 "\t" $3}' "$work/scan" > "$work/repo_errors"
  # mr_json 會跑 glab / gh，清單從 fd 3 讀，不讓它們吃掉 stdin
  while IFS=$'\t' read -r repo real <&3; do
    repo_dir="$real/"
    seen_archive=0
    for d in "$repo_dir"openspec/changes/*/ $(ls -1dt "$repo_dir"openspec/changes/archive/*/ 2>/dev/null); do
      [ -d "$d" ] || continue
      d="${d%/}"; slug="${d##*/}"
      case "$d" in
        */changes/archive) continue ;;
        */changes/archive/*) seen_archive=$((seen_archive+1)); [ "$seen_archive" -le "$archive_cap" ] || continue
           archived=true; slug="${slug#[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-}"; stage=archive ;;
        *) if collect_is_legacy "$d"; then printf '%s\n' "$repo" >> "$work/legacy"; continue; fi
           archived=false; stage="$(stage_name "${repo_dir%/}" "$slug")" ;;
      esac
      mrfile=""; no_mr=false
      if [ "$archived" = false ] && st_mr_in_report "$d"; then n=$((n+1)); mrfile="$work/mr/$n.json"; OPSX_MR_STALE_OK=1 mr_json "$d" > "$mrfile"; fi
      # archive 站有兩種：workplan 已 merged（做完了），或沒有 MR、還在等 /archive（沒做完）
      if [ "$archived" = false ] && [ "$stage" = archive ] && st_no_mr_done "${repo_dir%/}" "$slug"; then no_mr=true; fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$repo" "$slug" "$d" "$archived" "$stage" "$mrfile" "$no_mr" >> "$work/cards.tsv"
    done
  done 3< "$work/repos"

  # herdr：一律問（它靠 socket，不需要在 pane 裡）；失敗記 errors，不中斷
  local herdr_err=""
  runtime_list > "$work/agents.json" 2>"$work/agents.err" || herdr_err="herdr agent list 失敗：$(head -c 200 "$work/agents.err")"

  # 讀卡的檔與全域狀態，組 JSON
  OPSX_C_WORK="$work" OPSX_C_STATE="$state" OPSX_C_HERDR_ERR="$herdr_err" OPSX_C_NOW="$now" OPSX_C_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - <<'PY'
import datetime, glob, json, os, re, sys, tomllib
sys.path.insert(0, os.environ["OPSX_C_LIB"])
import chain
import coordq
import gateowed
import gaterule
import mechshape
import mergeready

sys.path.insert(0, os.path.join(os.environ["OPSX_ROOT"], "bin", "lib"))
import authz
import inboxmerge
import priority

work, state = os.environ["OPSX_C_WORK"], os.environ["OPSX_C_STATE"]
errors = []
if os.environ["OPSX_C_HERDR_ERR"]:
    errors.append({"source": "herdr", "message": os.environ["OPSX_C_HERDR_ERR"]})

def read(path, default=""):
    try:
        with open(path, encoding="utf-8") as f: return f.read()
    except FileNotFoundError:
        return default

def load_json(path, default):
    try:
        return json.loads(read(path) or "null") if os.path.exists(path) else default
    except json.JSONDecodeError as e:
        errors.append({"source": path, "message": "JSON 壞了：%s" % e}); return default

def load_toml(path):
    try:
        return tomllib.loads(read(path))
    except tomllib.TOMLDecodeError as e:
        errors.append({"source": path, "message": "TOML 壞了：%s" % e}); return {}

errors += [dict(zip(("source", "message"), l.split("\t", 1))) for l in read(os.path.join(work, "repo_errors")).split("\n") if l]
repo_paths = dict(l.split("\t", 1) for l in read(os.path.join(work, "repos")).split("\n") if l)
repos = list(repo_paths)
worktrees = [r for r in read(os.path.join(work, "worktrees")).split("\n") if r]
workspaces = load_toml(os.path.join(state, "workspaces.toml")).get("repos", {})
grants = load_toml(authz.grants_path(state)).get("repos", {})
dispatch = load_json(os.path.join(state, "dispatch.json"), {}) or {}
# 協調者還沒跑過就沒有 memo，memo 裡還沒停過卡就沒有 _parked：兩者都是沒有 parked 的卡
memo = load_json(os.path.join(state, "coordinator-memo.json"), {}) or {}
parked = memo.get("_parked", {})
# coordinate 這輪給自己接手的 ring3 題的標示（程式在跑、排隊），鍵是 <repo>/<slug>[/<子>]\t<gate>（bin/lib/ring3.py）
ring3_marks = load_json(os.path.join(state, "ring3", "status.json"), {}) or {}
# coordinate 送不到協調者、只發了桌面通知叫人回的鍵（值帶 coordinate.DESKTOP_ONLY 的前綴 "desktop "）
desktop_only = {k for k, v in memo.get("_notified", {}).items() if str(v).startswith("desktop ")}
# 其餘的值是協調者經 channel 收下的時間：判斷題的寬限從這裡起算（design D28）
received = {k: str(v) for k, v in memo.get("_notified", {}).items() if k not in desktop_only}
# coordinate 判定協調者送不到時記開始時間（coordinate.watch_reachability），送得到時沒有這個鍵
coordinator_unreachable_since = memo.get("_unreachable")
# 斷線時協調者 session 還開著嗎：看板 banner 照這個換說法（design D39）
coordinator_session_up = bool(memo.get("_unreachable_up"))

# 等級跟 opsx priority 同一個計算，一個 repo 算一次（依賴繼承要看整個 repo）。workplan 壞了：那個 repo 的卡都沒有等級
# workplan 壞了的 repo plans 為 None：進度照沒設 current milestone 算
levels, plans, unreadable = {}, {}, {}
for r, top in repo_paths.items():
    plans[r] = None
    try:
        levels[r] = priority.levels(top)
        plans[r] = priority.load_plan(top)
    except priority.WorkplanUnreadable as e:
        levels[r] = None   # sessions 那段多半也會記同一個檔；輸出前才補記它沒記到的，一個檔一筆
        unreadable[os.path.join(top, "openspec", "workplan.yaml")] = str(e)
    except priority.PriorityError as e:
        errors.append({"source": os.path.join(top, "openspec", "workplan.yaml"), "message": str(e)})
        levels[r] = None

def priority_of(repo, slug, archived, inbox_path):
    if archived or levels[repo] is None:
        return None
    got = levels[repo].get(slug)   # 掃目錄之後才算等級，中間被 archive 搬走的卡不在裡面
    if got is None:
        return None
    if "error" in got:
        errors.append({"source": inbox_path, "message": got["error"]})
        return None
    return got

# scopes：每個 workspace 底下掛哪些 repo；沒掛的 repo 歸在 workspace null
by_ws = {}
for r in repos:
    by_ws.setdefault(workspaces.get(r), []).append(r)
scopes = [{"workspace": ws, "repos": rs} for ws, rs in by_ws.items() if ws is not None]
if None in by_ws:
    scopes.append({"workspace": None, "repos": by_ws[None]})

# herdr agents：真格式（tests/fakes/herdr-samples/agent-list.json，2026-11-06 實跑）
#   {"id":"cli:agent:list","result":{"agents":[{"agent":"claude","agent_status":"idle","pane_id":"w1:p2","tab_id":"w1:t2",
#    "workspace_id":"w1","terminal_title_stripped":"…","agent_session":{"value":"<uuid>"}}],"type":"agent_list"}}
# 沒有 agent 名字；卡對 agent 只靠 pane_id == dispatch.json 的 pane。
agents = None   # None = herdr 不可用（agent_status 一律 null）；[] = herdr 在但沒有 agent（派出的卡都是 unknown）
agents_path = os.path.join(work, "agents.json")
if os.path.exists(agents_path) and not os.environ["OPSX_C_HERDR_ERR"]:
    try:
        raw = json.loads(read(agents_path) or "{}")
        agents = raw["result"]["agents"]
    except (json.JSONDecodeError, KeyError, TypeError) as e:
        agents = None
        errors.append({"source": "herdr", "message": "agent list 讀不懂（要 result.agents）：%s" % e})

OPENED_AT_SLACK = datetime.timedelta(seconds=60)   # 同一秒寫入與時鐘誤差

def opened_at_of(g, path, now_dt):
    """不合格的 opened_at 給 None 並記 errors：沒時區比不出先後，晚於現在會讓 banner 每次都列它。"""
    raw = g.get("opened_at")
    if not raw: return None
    try:
        t = datetime.datetime.fromisoformat(raw)
    except ValueError:
        why = "解析不了"
    else:
        if t.tzinfo is None: why = "沒有時區"
        elif t > now_dt + OPENED_AT_SLACK: why = "晚於現在"
        else: return raw
    errors.append({"source": path, "message": "gate %s 的 opened_at 不合格（%s）：%s" % (g["id"], why, raw)})
    return None

def answered_at_of(gates, path):
    """最晚一個合格的 answered_at（datetime），沒有回 None。沒時區或解析不了的記 errors、不算：比不出跟停住時間誰新。"""
    times = []
    for g in gates:
        raw = g.get("answered_at")
        if not raw: continue
        try:
            t = datetime.datetime.fromisoformat(raw)
        except ValueError:
            t = None
        if t is None or t.tzinfo is None:
            errors.append({"source": path, "message": "gate %s 的 answered_at 不合格：%s" % (g["id"], raw)})
            continue
        times.append(t)
    return max(times) if times else None

def status_at_of(status, path):
    """status.json 的 at（datetime）；沒有 at 回 None，有但不合格記 errors 回 None。"""
    raw = status.get("at") if isinstance(status, dict) else None
    if raw is None: return None
    try:
        t = datetime.datetime.fromisoformat(raw) if isinstance(raw, str) else None
    except ValueError:
        t = None
    if t is None or t.tzinfo is None:
        errors.append({"source": path, "message": "status.json 的 at 不合格：%r" % (raw,)})
        return None
    return t

def one_liner(inbox):
    m = re.search(r"^## 一句話\s*\n+(.+?)$", inbox, re.M)
    return m.group(1).strip() if m else None

def frontmatter(inbox, key):
    m = re.search(r"^%s:[ \t]*(.*)$" % key, inbox, re.M)
    return m.group(1).strip() or None if m else None

# 段落範圍跟 note.sh 的 note_append 寫入時認的一樣，兩邊認定不同就會寫得進去、看板看不到
def notes_of(inbox, slug, path):
    lines = inbox.splitlines()
    head = next((i for i, l in enumerate(lines) if re.fullmatch(r"## 派工指示\s*", l)), None)
    if head is None: return []
    notes = []
    for l in lines[head + 1:]:
        if l.startswith("## "): break
        if not l.strip(): continue
        m = re.fullmatch(r"- (\S+) (.+)", l)
        if m: notes.append({"at": m.group(1), "text": m.group(2).strip()})
        else: errors.append({"source": path, "message": "%s 的派工指示格式不對：%s" % (slug, l)})
    return notes

# 格式與讀法都以 split-out 為準（inboxmerge.parse、newline=""）：看板列得出來的項目一定拆得回來
def merged_of(slug, path):
    try:
        with open(path, encoding="utf-8", newline="") as f: inbox = f.read()
    except FileNotFoundError:
        inbox = ""
    items = []
    for head, got in inboxmerge.sections(inbox):
        if isinstance(got, ValueError):
            errors.append({"source": path, "message": "%s 的併入段格式不對：%s（%s）" % (slug, head, got)})
        else:
            items.append(got)
    return items

# logic-map.md 是 review 產表步的 subagent 在看板刷新時寫的，讀到半個檔只壞這一張卡，不拖垮整份 collect
def logic_map_of(path, key):
    try:
        return read(path, None)
    except (UnicodeDecodeError, OSError) as e:
        errors.append({"source": path, "message": "%s 的 logic-map.md 讀不了：%s" % (key, e)})
        return None

# 停住紀錄是 Stop hook 放行時寫的（hooks/openspec-stop-gate.sh）：第一行原因、第二行時間。舊格式只有一行，讀不了也只是看板少一行
def stopped_of(path):
    try:
        lines = read(path).split("\n")
    except (UnicodeDecodeError, OSError):
        return None
    if len(lines) < 2 or not lines[0] or not lines[1]:
        return None
    try:
        datetime.datetime.fromisoformat(lines[1])
    except ValueError:
        return None
    return {"reason": lines[0], "at": lines[1]}

def kind_of(d):
    m = re.search(r"^kind:\s*(\S+)", read(os.path.join(d, ".openspec.yaml")), re.M)
    return m.group(1) if m else "dev"

# 回沒過的條件，空清單才是可以合併。呼叫時主殼已經沒有 open gate。子殼的 open gate 也擋，跟 opsx merge 的 st_open_gates 同一個範圍。
# report.md 讀不了只壞這一張卡（同 logic_map_of）：記 errors、不標可以合併
def merge_blockers(card, agent_status):
    d = card["dir"]
    report_path = os.path.join(d, "report.md")
    try:
        report = read(report_path)
        tasks = read(os.path.join(d, "tasks.md"))
    except (UnicodeDecodeError, OSError) as e:
        errors.append({"source": report_path, "message": "%s 的 report.md 讀不了，不標可以合併：%s" % (card["slug"], e)})
        return [mergeready.NOT_READY]
    sub_open = any(g.get("status", "").strip() == "open"
                   for p in glob.glob(os.path.join(d, "subs", "*", "gates.md")) for g in gateowed.gates_in_force(gateowed.parse_gates(read(p)), os.path.dirname(p)))
    top = os.path.dirname(os.path.dirname(os.path.dirname(d)))   # d 是 <top>/openspec/changes/<slug>
    return mergeready.blockers(card["slug"], card["mr"], sub_open, agent_status, report, card["logic_map"], tasks,
                               chain.unmerged_deps(top, card["slug"]))

# report 類條件是 MR 全綠、只差 report.md 或邏輯表的條件，每條都有一個處理者。要人決定的兩條另外列；
# 其餘照站序排：pr 處理的在 babysit 前面，因為 pr 修完後 babysit 會在新的 head 上重跑全套（design D4），
# 協調者那兩條排最後，因為沒有 skill 會自己重產已經指到本卡的邏輯表（design D3）。
# coordinate.py 的 HAND_BACK 用同樣的 hold 字串查要送哪個 skill，tests/hold-table-sync.test.sh 對兩邊。
FOR_HUMAN = {mergeready.OPEN_REVIEW, mergeready.UNHANDLED_MAP}
# mergeready 只說邏輯表沒產好；那一行已經指到本卡時 pr 5c 不重產，看板另外記成這一條
MAP_LOST = "邏輯表那一行指到本卡但沒產好"
AGENT_HOLDS = (
    (mergeready.UNHANDLED_FIX, "等 agent 修"),
    (mergeready.MAP_NOT_READY, "等 agent 產邏輯表"),
    (mergeready.FULL_SUITE, "等 agent 跑全套"),
    # 全套行讀不懂時 babysit 6b 照樣重跑、改寫那一行，跟全套沒過交給同一個處理者
    (mergeready.FULL_SUITE_UNREADABLE, "等 agent 跑全套"),
    (mergeready.CHANGED_AFTER, "等 agent 判審後改動"),
    (mergeready.MAP_FORMAT, "等協調者：邏輯表格式不對"),
    (MAP_LOST, "等協調者：邏輯表沒產"),
)
REPORT_ONLY = FOR_HUMAN | {b for b, _ in AGENT_HOLDS}
# babysit 處理的 hold 在背景全套跑完前交回會讓 6b 再跑一次全套，所以排在等背景之後（design D6）
BABYSIT_HOLDS = {h for b, h in AGENT_HOLDS if b in (mergeready.FULL_SUITE, mergeready.FULL_SUITE_UNREADABLE, mergeready.CHANGED_AFTER)}

def map_points_here(card):
    """report.md `## 邏輯表` 那一行含本卡的 logic-map.md 路徑；行尾多了字也算，pr 5c 看到就不重產。"""
    try:
        line = mergeready.logic_map_line(read(os.path.join(card["dir"], "report.md")))
    except (UnicodeDecodeError, OSError):
        return False
    return "openspec/changes/%s/logic-map.md" % card["slug"] in (line or "")

def waiting_of(card, gates, agent_status):
    for g in gates:
        if g.get("status", "").strip() != "open": continue
        return gateowed.gate_waiting(card, g)
    # MR 已合併或關閉就沒有東西可以審：合併的由協調者收尾，關閉的由協調者通知
    if card.get("stage") == "wait" and agent_status != "working" and (card["mr"] or {}).get("state", "").lower() not in ("state:merged", "state:closed"):
        return {"type": "等你審", "action": "approve", "gate_id": None, "needs": None, "options": ["審過了"], "question": "MR 與邏輯表都好了，看完按「審過了」",
                "recommended": None, "evidence": card["mr"]["url"] if card["mr"] else None, "risk": None,
                "default_if_unanswered": "MR 留著不動，沒有人會修 CI 或衝突", "confirmed": None, "mode": card["mode"]}
    blockers = merge_blockers(card, agent_status) if card["mr"] else None
    if blockers == []:
        return {"type": "可以合併", "action": "merge", "gate_id": None, "needs": None, "options": ["合併"], "question": "MR 五條件全綠", "recommended": "合併",
                "evidence": card["mr"]["url"], "risk": None, "default_if_unanswered": "留在進行中", "confirmed": None, "mode": card["mode"]}
    # 只對 pane 還在、閒著的卡：沒派出、被停掉、pane 不在或 herdr 讀不到時，唯一的動作「開啟 pane」沒有作用
    # 依賴沒合只擋合併，不把要人決定的事藏起來
    own = {mergeready.reason_kind(b) for b in blockers or [] if not mergeready.is_dep_blocker(b)}
    if mergeready.MAP_NOT_READY in own and map_points_here(card):
        own = own - {mergeready.MAP_NOT_READY} | {MAP_LOST}
    report_only = own <= REPORT_ONLY and agent_status in ("idle", "done")
    # 旁邊有要人決定的項目時整張卡標給人；沒有時交給表上第一個處理者
    for_human = FOR_HUMAN & own
    card["agent_hold"] = next((h for b, h in AGENT_HOLDS if b in own), None) if report_only and not for_human else None
    if for_human and report_only:
        return {"type": "report 待你決定", "action": None, "gate_id": None, "needs": None, "options": ["開啟 pane"],
                "question": "、".join(blockers), "recommended": None, "evidence": card["mr"]["url"], "risk": None,
                "default_if_unanswered": "MR 不合併", "confirmed": None, "mode": card["mode"]}
    if agent_status == "blocked":
        return {"type": "終端機等待輸入", "action": None, "gate_id": None, "needs": None, "options": ["開啟 pane", "停止", "重新指派"],
                "question": "agent 在終端機等輸入，板上沒有對應的 gate", "recommended": "開啟 pane", "evidence": None, "risk": "照規則不該發生：要授權的動作應寫 gate",
                "default_if_unanswered": "agent 停在那裡", "confirmed": None, "mode": card["mode"]}
    return None

# 全部 open gate 都是「等別張卡合進 main」、交協調者代跑或交協調者判斷，就不用人現在處理（跟 progress_class、coordinate 的 handle_gate 同一條判斷）；
# 沒有 open gate（MR 可合併、終端機等輸入）一律要人；MR 可合併但有 open gate 時照 gate 判，只有等別張卡的 gate 照舊要人：MR 已經可以合。
# 代跑題只在卡派出去時跳過：沒派出或已停的卡，代跑題沒人會跑。判斷題派沒派出協調者都判斷，寬限內不算要人。
# 判斷題開過寬限（一個協調週期乘上全看板開著的判斷題數，協調者收下過就從收下時算）還開著，是協調者答不了（不在、暫停、轉給使用者），要人；opened_at 不合格的分不出多久，當成已過寬限
def needs_human(card, gates, agent_status, top, prs, dispatched, opened):
    open_gates = [g for g in gates if g.get("status", "").strip() == "open"]
    if not open_gates: return True
    ready = bool(card["mr"]) and card["mr"].get("state") == "ready"
    verdicts = [(g, gaterule.decide(waiting_of(card, [g], agent_status))) for g in open_gates]
    judge = ("coordinator", "judge")
    grace = datetime.timedelta(minutes=gaterule.REDISPATCH_MINUTES) * judge_total
    for g, verdict in verdicts:
        if verdict == ("coordinator", "run"):
            if not dispatched: return True
            continue
        if verdict == judge:
            # 已經發桌面通知叫人回，看板要同時列出，不等寬限（design D13）
            key = "%s/%s/gate/%s" % (card["repo"], card["slug"], g["id"])
            if key in desktop_only: return True
            at = received.get(key) or opened[g["id"]]
            # 讀不出開了多久就當成已過寬限，免得協調者沒答掉的題永遠不回到人手上
            if not at or now_dt - datetime.datetime.fromisoformat(at) >= grace: return True
            continue
        if verdict[0] != "park" or ready or chain.merged_into_main(top, prs, verdict[1]): return True
    return False

PRE_APPLY = ("explore", "grill", "propose")
BACKGROUND_WAIT = ("等背景", "等 reviewer")
# 答案送進 pane 後一個協調週期內還沒接手，就交回等協調者，revive 才會接著處理
TAKEOVER = datetime.timedelta(minutes=gaterule.REDISPATCH_MINUTES)
# mr.sh 也當卡住的 pipeline 狀態：不會自己往下走，不是在等 CI
PIPELINE_ENDED = ("failed", "canceled", "skipped", "manual", "timed_out")
DEFERRED = "使用者往後排"

# coordinate 寫的 ring3 標示，鍵跟它寫的一樣是 <repo>/<卡名>[/<子 change>]\t<gate>（子 change 的 card slug 已是 <主卡>/<子>，D30）。
# 標示只給還交 coordinate 跑的 ring3 題：交給使用者時 coordinate 已拿掉 by: coordinator，舊標示不算。
# 協調者停了標示就不再更新，留著的是失效狀態，不算（design D8）
def ring3_hold(card, waiting):
    if coordinator_stale: return None
    mark = waiting and waiting["gate_id"] and ring3_marks.get("%s/%s\t%s" % (card["repo"], card["slug"], waiting["gate_id"]))
    return mark if mark and waiting["by"] == "coordinator" and mechshape.ring3_files(waiting["recommended"]) is not None else None

# 走到這裡的 waiting 只剩等別張卡或交協調者代跑的 gate。herdr 讀不到（None）分不出有沒有在工作，算在工作
def hold_of(card, waiting, agent_status, stopped, answered):
    if waiting and waiting["waits_on"]: return "等 %s 合併" % waiting["waits_on"]
    if agent_status in ("working", None): return None
    mark = ring3_hold(card, waiting)
    if mark: return mark
    if agent_status == "unknown": return "等協調者"   # pane 已經不在，CI 與停住原因都不準
    if card["mr"] and card["mr"].get("blocked_on") == "pipeline" and card["mr"].get("pipeline_status") not in PIPELINE_ENDED: return "等 CI"
    hold = card.get("agent_hold")
    if hold and hold not in BABYSIT_HOLDS: return hold
    if stopped and stopped["reason"].startswith(BACKGROUND_WAIT): return "等背景工作"
    if hold: return hold
    # 停住時間比回答新，是 agent 接手後又停了，答案不再是它在等的事
    stopped_at = aware(stopped["at"]) if stopped else None
    if answered and (stopped_at is None or answered > stopped_at) and now_dt - answered <= TAKEOVER: return "等 agent 接手"
    return "等協調者"

def aware(raw):
    """有時區的 ISO 時間轉成 datetime，沒時區回 None：跟有時區的時間比會 raise。"""
    t = datetime.datetime.fromisoformat(raw)
    return t if t.tzinfo is not None else None

def last_moved_of(status_at, stopped, answered):
    """status.json at、停住時間、最後一個回答三者最新的那個，印成 ISO；三個都沒有回 None。"""
    times = [t for t in (status_at, aware(stopped["at"]) if stopped else None, answered) if t is not None]
    return max(times).isoformat() if times else None

def mcp_card_of(key):
    """answer 收不收這張卡的 MCP「這張卡」授權，判法跟 answer 一樣：有條目、沒 stopped、不是 codex、不是 interactive。
    released 照算（answer 不看 released_at）；沒記 agent 的舊條目是 claude（同 coordinate）"""
    e = dispatch.get(key)
    if not e or e.get("mode") in ("stopped", "interactive"): return False
    return (e["agent"] if "agent" in e else "claude") != "codex"

cards, matched_panes, legacy = [], set(), {}
for r in read(os.path.join(work, "legacy")).split("\n"):
    if r: legacy[r] = legacy.get(r, 0) + 1
now = os.environ["OPSX_C_NOW"]
now_dt = datetime.datetime.fromisoformat(now)
# 協調者存活：coordinator.log 最後一列「== 結束」（coordinate 用本機時間、不帶時區寫）超過 3 個週期就是 coordinate 停了。
# 沒有檔、有檔沒有結束列（--dry 不寫結束列）都算停了。log 會一直長，只讀檔尾 64KB。建卡時的 ring3 標示要用，所以先算
coord_log = os.path.join(state, "coordinator.log")
coordinator_stale = True
coordinator_stale_minutes = 3 * gaterule.REDISPATCH_MINUTES
if os.path.isfile(coord_log):
    with open(coord_log, "rb") as f:
        f.seek(max(0, os.path.getsize(coord_log) - 65536))
        ends = [l for l in f.read().decode("utf-8", "replace").split("\n") if l[20:].startswith("== 結束")]
    coordinator_stale = not ends or now_dt - datetime.datetime.strptime(ends[-1][:19], "%Y-%m-%d %H:%M:%S").astimezone() \
        >= datetime.timedelta(minutes=coordinator_stale_minutes)
# 協調者是一個佇列、一輪判斷一題：寬限按全看板開著的判斷題總數算，子 change 的題也排在同一個佇列（design D24、D33）。
# 判斷題的處置只看 gate 與派工模式，用不到 agent 狀態；子 change 的模式跟主卡
live_cards = [tuple(l.split("\t")[:3]) for l in read(os.path.join(work, "cards.tsv")).split("\n") if l and l.split("\t")[3] != "true"]
judge_total = sum(1 for o in gateowed.owed(live_cards, dispatch, parked, plans, state) if o[3] == gateowed.JUDGE)
for line in read(os.path.join(work, "cards.tsv")).split("\n"):
    if not line: continue
    repo_, slug_, dir_, archived_, stage_, mrfile, no_mr_ = line.split("\t")
    c = {"repo": repo_, "slug": slug_, "dir": dir_, "archived": archived_ == "true", "stage": stage_,
         "mr": json.loads(read(mrfile)) if mrfile else None}
    d = c["dir"]
    c["logic_map"] = logic_map_of(os.path.join(d, "logic-map.md"), "%s/%s" % (repo_, slug_))
    if c["mr"] and c["mr"].get("error"):
        errors.append({"source": "glab" if "glab" in c["mr"]["error"] else "gh", "message": "%s/%s：%s" % (repo_, slug_, c["mr"]["error"])})
    inbox = read(os.path.join(d, "inbox.md"))
    key = "%s/%s" % (c["repo"], c["slug"])
    disp = gateowed.live_entry(dispatch, key)
    c["mode"] = gateowed.mode_of(dispatch, plans, repo_, slug_)
    c["mcp_card"] = mcp_card_of(key)
    c["relaunch_pending"] = bool(disp and disp.get("relaunch_pending"))
    agent_status = mergeready.agent_status_of(agents, disp.get("pane")) if disp else None
    if disp and agents is not None and any(str(a.get("pane_id")) == str(disp.get("pane")) for a in agents): matched_panes.add(str(disp.get("pane")))
    gates_path = os.path.join(d, "gates.md")
    gates = gateowed.parse_gates(read(gates_path)) if not c["archived"] else []
    in_force = gateowed.gates_in_force(gates, d)
    opened = {g["id"]: opened_at_of(g, gates_path, now_dt) for g in gates if g.get("status", "").strip() == "open"}
    waiting = None if c["archived"] else waiting_of(c, in_force, agent_status)
    plan = plans.get(repo_)
    prs = [pr for f in (plan["features"] if plan else []) for pr in f.get("prs") or []]
    stopped = None if c["archived"] else stopped_of(os.path.join(state, "stop-said", "%s-%s" % (repo_, slug_)))
    status_path = os.path.join(d, "status.json")
    status = load_json(status_path, None)
    if isinstance(status, dict):
        # tests 只顯示紀錄的判定；這一輪沒判（tasks 還沒全勾、已有 report）就不顯示，不拿 agent 自報的頂
        status = {k: v for k, v in status.items() if k != "tests"}
        verdict = read(os.path.join(work, "verdict", repo_, slug_)).split("\n")
        if verdict[0]:
            status["tests"] = verdict[0]
            status["tests_why"] = verdict[1] if len(verdict) > 1 else ""
    answered = answered_at_of(gates, gates_path)
    hold, needs_you = None, False
    if c["archived"] or c["stage"] == "split" or (c["stage"] == "archive" and no_mr_ != "true"): section = "已完成"
    # 人停就是往後排：有 open gate 也不進待處理，gate 照樣列在 open_gates，重新派時還在
    elif gateowed.human_stopped(dispatch, parked, key): section, hold = "等待中", DEFERRED
    # 進行中要等於實際在工作的 pane 數：pane 寫完 gate 還在跑就不算等人，停下後下一輪才進待處理；blocked 是停在終端機提示等人，不算。
    # 待 relaunch 的卡 pane 在跑也拿不到 MCP，照下面的規則
    # 卡上要你回的題不因 pane 在跑而延後通知：needs_you 照同一條 needs_human 判斷
    elif agent_status == "working" and not c["relaunch_pending"]:
        section = "進行中"
        needs_you = bool(waiting) and needs_human(c, in_force, agent_status, repo_paths[repo_], prs, disp is not None, opened)
    elif waiting and needs_human(c, in_force, agent_status, repo_paths[repo_], prs, disp is not None, opened): section, needs_you = "待處理", True
    # 准了 MCP 而 pane 還沒 relaunch：哪個階段都一樣在等 drive
    elif c["relaunch_pending"]: section, hold = "等待中", "等 relaunch"
    # apply 之前的卡大多做到 propose 就停，herdr 讀不到時當成沒在動，不把進行中算多
    # blocked 是 pane 停在終端機提示上、仍佔著 pane，跟 working 一起算
    elif (disp or waiting) and c["stage"] in PRE_APPLY: section = "進行中" if agent_status in ("working", "blocked") else "待指派"
    elif disp or waiting:
        hold = hold_of(c, waiting, agent_status, stopped, answered)
        section = "等待中" if hold else "進行中"
    elif c["stage"] == "explore": section = "收件匣"
    else: section = "待指派"
    cards.append({
        "repo": c["repo"], "slug": c["slug"], "title": one_liner(inbox) or c["slug"], "kind": kind_of(d),
        "stage": c["stage"], "section": section, "hold": hold, "needs_you": needs_you, "archived": c["archived"],
        "since": frontmatter(inbox, "found") or (re.search(r"^created:\s*(\S+)", read(os.path.join(d, ".openspec.yaml")), re.M) or [None, None])[1],
        "waiting": waiting, "open_gates": [{"id": g["id"], "opened_at": opened[g["id"]]} for g in gates if g.get("status") == "open"],
        "dispatch": disp, "mode": c["mode"], "status": status, "last_moved_at": last_moved_of(status_at_of(status, status_path), stopped, answered),
        "agent_status": agent_status, "mr": c["mr"],
        "grants_repo": grants.get(c["repo"]), "path": d,
        "source": frontmatter(inbox, "source"), "upstream": frontmatter(inbox, "upstream"), "stale": frontmatter(inbox, "stale") == "true",
        "priority": priority_of(c["repo"], c["slug"], c["archived"], os.path.join(d, "inbox.md")),
        "dedup_checked": frontmatter(inbox, "dedup_checked"),
        "notes": notes_of(inbox, c["slug"], os.path.join(d, "inbox.md")),
        "merged": [] if c["archived"] else merged_of(c["slug"], os.path.join(d, "inbox.md")),
        "logic_map": c["logic_map"],
        "stopped": stopped,
    })

order = {"待處理": 0, "進行中": 1, "等待中": 2, "待指派": 3, "收件匣": 4, "已完成": 5}

def wp_list(owner, key, where):
    """load_workplan 認不出形狀時不會 raise（features: oops 會變字串），這裡檢查：key 不在或空是 []，其餘要是有 name 的 mapping list。"""
    v = owner.get(key) or []
    if not isinstance(v, list) or not all(isinstance(x, dict) and x.get("name") for x in v):
        raise ValueError("%s 的 %s 要是有 name 的 list：%r" % (where, key, v))
    return v

def sub_stage(d, status):
    if status is not None: return status.get("phase")
    if not os.path.isdir(d): return None
    if not os.path.exists(os.path.join(d, "proposal.md")): return "inbox"
    if not os.path.exists(os.path.join(d, "tasks.md")): return "propose"
    return "apply" if re.search(r"^\s*- \[ \]", read(os.path.join(d, "tasks.md")), re.M) else "done"

def sub_node(repo, main_slug, ch, mode, mcp_card, dispatched):
    d = os.path.join(repo_paths[repo], "openspec", "changes", main_slug, "subs", ch["name"])
    status_path = os.path.join(d, "status.json")
    status = load_json(status_path, None)
    if status is not None and not isinstance(status, dict):   # 跟 JSON 壞掉同樣處理：記 errors、站點改由檔推，不讓一個檔毀掉整份
        errors.append({"source": status_path, "message": "status.json 要是 object：%r" % (status,)}); status = None
    gates_path = os.path.join(d, "gates.md")
    gates = gateowed.parse_gates(read(gates_path))
    opened = {g["id"]: opened_at_of(g, gates_path, now_dt) for g in gates if g.get("status", "").strip() == "open"}
    # 協調者記子 change gate 的鍵是 <repo>/<主卡>/<子 change>/gate/<id>，slug 照這個寫，收下時間與桌面通知才對得上
    card = {"repo": repo, "slug": "%s/%s" % (main_slug, ch["name"]), "mr": None, "mode": mode, "mcp_card": mcp_card}
    waiting = waiting_of(card, gates, None)
    plan = plans.get(repo)
    prs = [pr for f in (plan["features"] if plan else []) for pr in f.get("prs") or []]
    needs_you = bool(waiting) and needs_human(card, gates, None, repo_paths[repo], prs, dispatched, opened)
    if needs_you:
        # waiting 取要人回的那題：排在前面的代跑題不用人回，拿它當 waiting 樹上就印不出、答不到要人回的題（design D7）
        first = next((g for g in gates if g.get("status", "").strip() == "open"
                      and needs_human(card, [g], None, repo_paths[repo], prs, dispatched, opened)), None)
        if first: waiting = waiting_of(card, [first], None)
    # 跟主卡一樣，要人回的題在時不給標示，標示不能把它蓋掉
    return {"slug": ch["name"], "status": ch.get("status"), "stage": sub_stage(d, status),
            "worker": status.get("worker") if status is not None else None,
            "open_gates": [{"id": g["id"], "opened_at": opened[g["id"]]} for g in gates if g.get("status") == "open"],
            "waiting": waiting, "hold": None if needs_you else ring3_hold(card, waiting),
            "needs_you": needs_you}

def main_node(repo, pr, by_key):
    c = by_key.get((repo, pr["name"]))
    if c:
        vals = {k: c[k] for k in ("stage", "section", "dispatch", "agent_status", "open_gates", "waiting")}
    else:   # 已歸檔超出 archive cap，或還沒建卡
        merged = pr.get("status") == "merged"
        vals = {"stage": "archive" if merged else None, "section": "已完成" if merged else None,
                "dispatch": None, "agent_status": None, "open_gates": [], "waiting": None}
    mode, mcp_card = gateowed.mode_of(dispatch, plans, repo, pr["name"]), mcp_card_of("%s/%s" % (repo, pr["name"]))
    return {"slug": pr["name"], "pr_status": pr.get("status"), **vals,
            "subs": [sub_node(repo, pr["name"], ch, mode, mcp_card, vals["dispatch"] is not None) for ch in wp_list(pr, "changes", "PR %s" % pr["name"])]}

def counted_subs(repo, m, by_key):
    """算進子 change 數的 changes[]：PR 的殼有 subs/ 時全算；殼在但沒有 subs/ 是平放的 change，不算；
    殼不在（超出 archive cap 或還沒建卡）看不出來，照 workplan 算，只扣掉列 PR 自己的那項。"""
    c = by_key.get((repo, m["slug"]))
    d = c["path"] if c else os.path.join(repo_paths[repo], "openspec", "changes", m["slug"])
    if os.path.isdir(os.path.join(d, "subs")): return m["subs"]
    if os.path.isdir(d): return []
    return [s for s in m["subs"] if s["slug"] != m["slug"]]

def session_of(repo, f, by_key):
    prs = wp_list(f, "prs", "feature %s" % f["name"])
    mains = [main_node(repo, pr, by_key) for pr in prs]
    subs = [s for m in mains for s in m["subs"]]
    counted = [s for m in mains for s in counted_subs(repo, m, by_key)]
    cur = next((m for m in mains if m["pr_status"] != "merged"), None)
    live = [m for m in mains if m["section"] != "已完成"]
    if not live: section = "已完成"
    elif any(s["needs_you"] for s in subs): section = "待處理"
    # 沒有卡、還沒合併的主 change：workplan 排了但還沒建卡，算待指派
    else: section = min((m["section"] or "待指派" for m in live), key=order.__getitem__)
    return {"repo": repo, "feature": f["name"], "section": section,
            "main_done": sum(1 for m in mains if m["pr_status"] == "merged"), "main_total": len(mains),
            "sub_done": sum(1 for s in counted if s["status"] == "done"), "sub_total": len(counted),
            "current": {"slug": cur["slug"], "stage": cur["stage"]} if cur else None, "mains": mains}

# 每張卡的 feature 摘要跟 session 行同一個算法（session_of）：卡名是 feature 某個 PR 名或列在某個 PR 的 changes[] 就屬於它，
# 同時在兩個 feature 取先出現的。sessions（board-tree D4）只收 feature 底下有 PR 掛子殼（changes/<PR>/subs/）的
FEATURE_KEYS = ("feature", "main_done", "main_total", "sub_done", "sub_total", "current")
by_key = {}
for c in cards: by_key.setdefault((c["repo"], c["slug"]), c)
sessions = []
for repo in repos:
    wp_path = os.path.join(repo_paths[repo], "openspec", "workplan.yaml")
    if not os.path.exists(wp_path): continue
    try:
        features = wp_list(chain.load_workplan(wp_path), "features", "workplan")
    except ValueError as e:   # UnicodeDecodeError 也是 ValueError
        errors.append({"source": wp_path, "message": "workplan 讀不懂：%s" % e}); continue
    # 一個 feature 的 prs／changes 形狀不對只略過它：它的卡落到下面自成一個 feature，其他 feature 照算
    summed = []
    for f in features:
        try:
            summed.append((f, session_of(repo, f, by_key)))
        except ValueError as e:
            errors.append({"source": wp_path, "message": "feature %s 讀不懂：%s" % (f["name"], e)})
    for f, s in summed:
        prs = f.get("prs") or []
        names = dict.fromkeys([pr["name"] for pr in prs] + [ch["name"] for pr in prs for ch in pr.get("changes") or []])
        for name in names:
            c = by_key.get((repo, name))
            if not c: continue
            if "feature" in c:
                errors.append({"source": wp_path, "message": "%s 同時在 feature %s 與 %s，卡的 feature 與 session 取前者" % (name, c["feature"]["feature"], f["name"])})
            else:
                c["feature"] = dict({k: s[k] for k in FEATURE_KEYS}, standalone=False)
        if not any(os.path.isdir(os.path.join(repo_paths[repo], "openspec", "changes", pr["name"], "subs")) for pr in prs): continue
        for m in s["mains"]:
            c = by_key.get((repo, m["slug"]))
            # 卡的 feature 已取了前一個 feature 時不歸這個 session，session 跟進度行才是同一個 feature
            if c and "session" not in c and c["feature"]["feature"] == s["feature"]: c["session"] = "%s/%s" % (repo, s["feature"])
        sessions.append(s)
# 不在任何 feature 底下（含沒有 workplan 或 workplan 讀不懂的 repo）：自成一個 feature，主 change 是卡自己
for c in cards:
    if "feature" not in c:
        c["feature"] = {"feature": c["slug"], "main_done": 1 if c["archived"] else 0, "main_total": 1, "sub_done": 0, "sub_total": 0,
                        "current": None if c["archived"] else {"slug": c["slug"], "stage": c["stage"]}, "standalone": True}

PROGRESS_CLASSES = ("mergeable", "waiting_on_you", "testing", "developing", "not_dispatched")
ARCHIVED_NAME = re.compile(r"^\d{4}-\d{2}-\d{2}-(.+)$")

def progress_class(c):
    """由上往下取第一個符合的；不看協調者在不在跑、不看 agent_status。dispatch 為 None 包含 stopped。"""
    w = c["waiting"]
    # 協調者推「可以合併」也照 waiting.type，計數器跟事件一致
    if w and w["type"] == "可以合併": return "mergeable"
    # 跟分區同一條判斷（needs_human 看全部 open gate）：派出去的卡交協調者代跑或交協調者判斷的、停 pane 等的卡還沒合的不算等你
    if w and c["section"] == "待處理": return "waiting_on_you"
    # 不在「已完成」的 archive 卡只有沒 MR、只差歸檔的那種
    if c["stage"] in ("review", "pr", "wait", "babysit", "archive"): return "testing"
    if c["dispatch"]: return "developing"
    return "not_dispatched"

def has_shell(top, name):
    changes = os.path.join(top, "openspec", "changes")
    if os.path.isdir(os.path.join(changes, name)): return True
    archive = os.path.join(changes, "archive")
    return any((m := ARCHIVED_NAME.match(n)) and m[1] == name for n in (os.listdir(archive) if os.path.isdir(archive) else []))

def auto_p2(c):
    """自動掛進 workplan 的卡（priority_auto）沒人排過，人改等級前不算進 milestone 進度（workplan-attach D17）。"""
    return priority.frontmatter(priority.read_text(os.path.join(c["path"], "inbox.md")))[0].get("priority_auto") == "true"

# 進度以 main change 為單位：有殼的卡，加上 workplan 排了還沒建殼的 PR；子 change 與拆過的母卡不算
progress = {}
for repo in repos:
    plan = plans.get(repo)
    current = plan["current"] if plan else None
    scoped = [f for f in (plan["features"] if plan else []) if not current or f.get("milestone") == current]
    owned = {pr["name"] for f in scoped for pr in f.get("prs") or []} if current else None
    counts = dict.fromkeys(PROGRESS_CLASSES, 0)
    for c in cards:
        if c["repo"] != repo: continue
        live = c["section"] != "已完成" and not auto_p2(c)
        c["progress_class"] = progress_class(c) if live and (owned is None or c["slug"] in owned) else None
        if c["progress_class"]: counts[c["progress_class"]] += 1
    planned = [pr["name"] for f in scoped for pr in f.get("prs") or []
               if pr.get("status") != "merged" and not has_shell(repo_paths[repo], pr["name"])]
    counts["not_dispatched"] += len(planned)
    progress[repo] = {"milestone": current, "goal": plan["goals"][current] if current else None,
                      "remaining": sum(counts.values()), **counts, "not_dispatched_planned": planned, "at": now}

cards.sort(key=lambda x: (order[x["section"]], x["repo"], x["slug"]))
unfiled_dir = os.path.join(state, "unfiled")
unfiled = []
for name in sorted(os.listdir(unfiled_dir)) if os.path.isdir(unfiled_dir) else []:
    if not name.endswith(".md"): continue
    text = read(os.path.join(unfiled_dir, name))
    unfiled.append({"slug": name[:-3], "title": one_liner(text) or name[:-3], "source": frontmatter(text, "source"), "found": frontmatter(text, "found")})
# 上次同步：sync.log（opsx log --sync 的格式 ts · source · 新卡數 · 文字）最後一列 source = sync，文字是 sync.py 的 Tally.summary()。
# debt.sh 自己寫的 debt 掃描列、別的工具寫的列不算。
SYNC_TEXT = re.compile(r"新建 (\d+) · 更新 (\d+) · 沒變 (\d+) · 錯誤 (\d+)(?:：(.*))?")
last_sync = None
for line in reversed([l for l in read(os.path.join(state, "sync.log")).split("\n") if l]):
    cols = line.split("\t")
    m = SYNC_TEXT.fullmatch(cols[3]) if len(cols) == 4 and cols[1] == "sync" else None
    if m:
        last_sync = {"at": cols[0], "created": int(m[1]), "updated": int(m[2]), "unchanged": int(m[3]), "errors": int(m[4]), "first_error": m[5] or ""}
        break

# shortcut 快照：opsx sync --source debt 寫的 <state>/debt.json，{repo: [{file, line, limit, trigger, …}]}；
# 看板只顯示各 repo 的數量與清單，不開卡。沒有檔是 {}；不是 {repo: [物件]} 的形狀記 errors 並當成 {}
debt_path = os.path.join(state, "debt.json")
debt_raw = load_json(debt_path, {})
debt = {}
if not isinstance(debt_raw, dict) or not all(isinstance(v, list) and all(isinstance(h, dict) for h in v) for v in debt_raw.values()):
    errors.append({"source": debt_path, "message": "debt.json 要是 {repo: [shortcut 物件]}：%s" % json.dumps(debt_raw, ensure_ascii=False)[:100]})
else:
    keep = ("file", "line", "limit", "trigger")
    debt = {r: [{k: h[k] for k in keep if k in h} for h in hits] for r, hits in debt_raw.items()}

# 孤兒 pane：cwd（或 foreground_cwd）在 <repo>/.claude/worktrees/<slug>/ 底下（或 dispatch.json 記的 worktree），
# 而且這張卡已歸檔、已拆（stage split）、dispatch.json 標 stopped 或 released_at（opsx release 放掉）、或卡目錄不在，而且這個 pane 就是 dispatch.json 該條記的 pane。
# 三個都要：只看 cwd，人在同名 worktree 自己開的 pane 會被認領；只看 pane id，herdr 重用 id 時會指到別人的 pane。
# 判斷只在這裡算一次，coordinate / reap / 看板都讀 orphans。
# workplan 標 merged 的卡（stage archive）還沒歸檔，agent 可能正在跑 /archive，不算。
# 同一個 slug 先歸檔後又建活卡時活卡優先，所以歸檔的先放、活的後蓋。
card_by_key = {(c["repo"], c["slug"]): c for c in cards if c["archived"]}
card_by_key.update({(c["repo"], c["slug"]): c for c in cards if not c["archived"]})
# session 條目（key <repo>/@<feature>）與它的成員共用一棵 worktree：worktree 一律算給 session 條目，pane 上沒有活成員時它才是孤兒
worktree_of = {}
for k, e in sorted(dispatch.items(), key=lambda kv: kv[0].split("/", 1)[1].startswith("@")):
    if e.get("worktree"):
        worktree_of[e["worktree"].rstrip("/")] = tuple(k.split("/", 1))

def worktree_owner(path):
    for p in {path, os.path.realpath(path)}:
        for wt, key in worktree_of.items():
            if p == wt or p.startswith(wt + "/"): return key
        for repo_, top in repo_paths.items():
            prefix = top + "/.claude/worktrees/"
            if p.startswith(prefix) and p[len(prefix):].split("/")[0]: return (repo_, p[len(prefix):].split("/")[0])
    return None

def orphan_reason(key, pane):
    # .claude/worktrees/ 也放別的工具自己開的 worktree：dispatch.json 沒記過、或記的不是這個 pane 的，不是 opsx 開的 pane
    entry = dispatch.get("%s/%s" % key)
    if entry is None or str(entry.get("pane")) != str(pane): return None
    # opsx 自己已經關掉這個 pane（stop 記 pane_closed_at、reap 記 reaped_at）：同一個 id 現在是別人的 pane
    if entry.get("pane_closed_at") or entry.get("reaped_at"): return None
    # 這次沒掃到的 repo（同名被丟掉、sources.toml 壞了）看不到它的卡，判不出 pane 還有沒有人用
    if key[0] not in repo_paths: return None
    if entry.get("released_at"): return "released"
    # session 條目不是卡：走到這裡代表 pane 上已沒有活成員（live_panes 先擋掉了）
    if key[1].startswith("@"): return "session-done"
    c = card_by_key.get(key)
    if c is None:
        # 卡不在 cards 裡不等於卡目錄不存在：repo 沒被這次掃描、或被當舊卡濾掉的活卡不能算
        top = repo_paths.get(key[0])
        return "card-missing" if top and not os.path.isdir(os.path.join(top, "openspec", "changes", key[1])) else None
    if c["archived"]: return "archived"
    if c["stage"] == "split": return "split"
    if entry.get("mode") == "stopped": return "stopped"
    if gateowed.waits_for_review(c, entry): return "waiting-approval"
    return None

# 活卡（沒歸檔、不是 split、不是等使用者審、dispatch.json 不是 stopped 也沒有 released_at）佔著的 pane：續接、代管（via）的卡共用同一個 pane 與 worktree，
# worktree_of 又是最後一筆勝出，所以 pane 上只要還有活卡，這個 pane 就不是孤兒，不管 worktree 現在算給誰。
live_panes = set()
for k, e in dispatch.items():
    key = tuple(k.split("/", 1)); c = card_by_key.get(key)
    if c is None or c["archived"] or c["stage"] == "split" or e.get("mode") == "stopped" or e.get("released_at"): continue
    if gateowed.waits_for_review(c, e): continue
    live_panes.add(str(e.get("pane")))
    if e.get("via"): live_panes.add(str((dispatch.get("%s/%s" % (key[0], e["via"])) or {}).get("pane")))

# 授權閘門信的卡模式（受保護位置）只有沙盒外寫得進，協調者在沙盒裡停卡時留在 autopilot（design D14）。
# collect 在沙盒外跑：dispatch.json 那張卡已停、而且 herdr 裡找不到它的 pane 時補成 stopped。
# pane 還在就不補，worker 自己把 dispatch.json 改成 stopped 不能放寬（D8）。dispatch.json 的 pane、worktree、via 都是 worker 寫得到的，
# feature session 的成員卡也不住在 .claude/worktrees/<卡名>，所以只信 herdr：那個 repo（主 checkout 與底下所有 worktree）裡
# 有任何 agent 就不補，寧可晚一點放寬。repo 路徑不知道、herdr 讀不到時都不補。
def pane_gone(key, e):
    if any(str(a.get("pane_id")) == str(e.get("pane")) for a in agents): return False
    top = repo_paths.get(key.split("/", 1)[0])
    if not top: return False
    root = os.path.realpath(top)
    cwds = {os.path.realpath(p) for a in agents for p in (a.get("cwd"), a.get("foreground_cwd")) if p}
    return not any(c == root or c.startswith(root + "/") for c in cwds)

MANAGED = ("autopilot", "drive")
if agents is not None:
    loosen = [k for k, pe in authz.load(state).items()
              if isinstance(pe, dict) and pe.get("mode") in MANAGED and isinstance(dispatch.get(k), dict)
              and dispatch[k].get("mode") == "stopped" and pane_gone(k, dispatch[k])]
    if loosen:
        def to_stopped(d):
            # 快照之後卡可能已重派：在受保護位置的鎖裡重讀 dispatch.json，那筆仍是 stopped、pane 沒換才改
            try:
                now = json.load(open(os.path.join(state, "dispatch.json"), encoding="utf-8"))
            except (OSError, ValueError):
                return
            for k in loosen:
                cur = now.get(k) if isinstance(now, dict) else None
                if not (isinstance(cur, dict) and cur.get("mode") == "stopped" and cur.get("pane") == dispatch[k].get("pane")): continue
                if isinstance(d.get(k), dict) and d[k].get("mode") in MANAGED: d[k]["mode"] = "stopped"
        try:
            authz.update(state, to_stopped)
        except SystemExit as e:
            errors.append({"source": "authz", "message": str(e)})

orphans = []
for a in (agents or []):
    if str(a.get("pane_id")) in live_panes: continue
    key = next((k for k in (worktree_owner(p) for p in (a.get("cwd"), a.get("foreground_cwd")) if p) if k), None)
    reason = orphan_reason(key, a.get("pane_id")) if key else None
    if reason:
        orphans.append({"pane": a.get("pane_id"), "cwd": a.get("cwd"), "agent_status": a.get("agent_status"),
                        "repo": key[0], "slug": key[1], "reason": reason})
orphan_panes = {str(o["pane"]) for o in orphans}
unmatched = [{"name": a.get("terminal_title_stripped") or a.get("agent") or "", "pane": a.get("pane_id"),
              "agent_status": a.get("agent_status"), "cwd": a.get("cwd"), "workspace": a.get("workspace_id"),
              "orphan": str(a.get("pane_id")) in orphan_panes, "coordinator": a.get("name") == coordq.COORDINATOR}
             for a in (agents or []) if str(a.get("pane_id")) not in matched_panes]
# 主 checkout 落後：coordinate 在跟不上 main 時寫 <state>/main-stale/<repo>.json，跟上時刪掉。壞掉的檔記 errors、不列。
# 已不登記的 repo 沒人會再刪它的檔，略過，banner 才不會永遠掛著
main_checkout_stale = {}
for p in sorted(glob.glob(os.path.join(state, "main-stale", "*.json"))):
    if os.path.basename(p)[:-len(".json")] not in repo_paths:
        continue
    got = load_json(p, None)
    if isinstance(got, dict):
        main_checkout_stale[os.path.basename(p)[:-len(".json")]] = got
    elif got is not None:
        errors.append({"source": p, "message": "落後狀態要是 object：%r" % (got,)})
reported = {e["source"] for e in errors}
errors.extend({"source": p, "message": m} for p, m in unreadable.items() if p not in reported)
print(json.dumps({"generated_at": now, "scopes": scopes, "repo_paths": repo_paths, "cards": cards, "sessions": sessions, "unfiled": unfiled, "debt": debt, "last_sync": last_sync, "coordinator_stale": coordinator_stale, "coordinator_stale_minutes": coordinator_stale_minutes, "coordinator_unreachable": coordinator_unreachable_since is not None, "coordinator_unreachable_since": coordinator_unreachable_since, "coordinator_session_up": coordinator_session_up,
                  "dispatch_paused": os.path.exists(os.path.join(state, "dispatch-paused")), "main_checkout_stale": main_checkout_stale, "unmatched_agents": unmatched, "orphans": orphans, "errors": errors,
                  "progress": progress, "legacy": legacy, "worktrees_skipped": worktrees}, ensure_ascii=False))
PY
}
