#!/usr/bin/env bash
# opsx answer <slug> [--sub <子>] --gate <id> [--grant this|card|repo] [--by <誰>] [--repo <top>] [--cmd <指令> --output-file <檔> [--run-dir <目錄>] [--failed] | --unrecorded <原因>] <text…>：回一個 gate。
# --by <名字>（coordinator 以外）：decisions.tsv 記成「<名字> 已決定 <答案>」。派出去的卡的 pane（帶 OPSX_CARD）裡一定要帶 --by；「你」「系統」不收。
# --cmd 與 --output-file 一起給時，needs: run gate 的測試紀錄從輸出檔照指令解析，不解析答案文字；--failed 表示指令以非 0 結束。
# --run-dir 是測試實際跑的目錄：不是卡的 worktree 時不寫紀錄，指紋才不會記在沒跑過的內容上。不是 needs: run 的 gate 帶輸出檔或 --unrecorded 就不作答（design D6、D10）。
# --unrecorded <原因>：協調者存不了代跑的輸出，答案照寫，原因照實送給 agent，不叫它貼回輸出（design D7）。
# --by coordinator：協調者 session 判斷後作答，decisions.tsv 記成「協調者 已決定 自動採用：<答案>」。代跑 by: coordinator 的指令後貼回結果不帶 --by：白名單形狀由 coordinate 跑（bin/lib/mechrun.py），其他由協調者 session 跑（lead 職責 2）。
# 只有 --by coordinator 能重答一個已答的 gate，而且只限答案以「協調者代決，照建議」開頭的舊代答：新答案蓋掉 answer 與 answered_at，舊的留成 previous_answer。
# 先驗 gate，再把授權落檔（都寫受保護位置 bin/lib/authz.py：repo 寫 grants.toml，card 與 this 寫 authz.json 的 grants / once，閘門用掉 once 就刪），
# 把 gates.md 那段改成 answered，在 decisions.tsv 記一行（log_row），最後 herdr agent prompt 送給 agent。
# claude 卡的 push／mr 卡層授權（card、this）先 opsx relaunch，讓 pane 讀到帶 sandbox 區塊的新 settings 再送。卡沒派出就不送，agent 派出時會讀 gates.md；已交接的母卡（handed_to）照寫檔但不送。
# action 是 MCP 工具名清單（bin/lib/mcpgrant.py）時只收 card 與 repo，codex 卡不收 card；autopilot 的 claude 卡准了也 relaunch，讓 allow 帶上那些工具。
# pane 還在工作、relaunch 被拒時在 dispatch.json 記 relaunch_pending，由 drive 在 pane 閒下來時補 relaunch。
# --sub：gates.md 與 decisions.tsv 換成 changes/<slug>/subs/<子>/ 的；子 change 跑在主 change 的 session、不在 dispatch.json，
# 所以授權、派出判斷與送話對象都照主 change，送話一律帶 [<slug>/<子>] 讓 session 轉給對的 subagent。
# 看板的「回它」按鈕背後就是這支；終端機打也一樣。specs/board-actions/spec.md、要求檔 §3.6 授權三級。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/route.sh"

opsx_answer() {
  local slug="" sub="" gate="" grant="" top="" by="" text=() run_cmd="" run_out="" run_given="" run_dir="" run_failed="" run_unrec=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --cmd) [ $# -ge 2 ] || die "answer: --cmd 要接指令"; run_cmd="$2"; run_given=1; shift 2 ;;
      --output-file) [ $# -ge 2 ] || die "answer: --output-file 要接檔案"; run_out="$2"; run_given=1; shift 2 ;;
      --run-dir) [ $# -ge 2 ] || die "answer: --run-dir 要接目錄"; run_dir="$2"; shift 2 ;;
      --unrecorded) [ $# -ge 2 ] && [ -n "$2" ] || die "answer: --unrecorded 要接原因"; run_unrec="$2"; shift 2 ;;
      --failed) run_failed=1; shift ;;
      --sub) sub="$2"; shift 2 ;;
      --by) by="$2"; shift 2 ;;
      --gate) gate="$2"; shift 2 ;;
      --grant) grant="$2"; shift 2 ;;
      --repo) top="$2"; shift 2 ;;
      --) shift; text+=("$@"); break ;;   # 之後全是文字（答案本身以 -- 開頭時用；server 一律這樣送）
      --*) die "answer: 不認得的選項 $1（答案以 -- 開頭請先放一個 --）" ;;
      *) if [ -z "$slug" ]; then slug="$1"; else text+=("$1"); fi; shift ;;
    esac
  done
  [ -n "$slug" ] && [ -n "$gate" ] && [ ${#text[@]} -gt 0 ] || die "answer: 用法 opsx answer <slug> [--sub <子>] --gate <id> [--grant this|card|repo] [--cmd <指令> --output-file <檔> [--run-dir <目錄>] [--failed]] <text…>"
  [ -z "$run_unrec" ] || [ -z "$run_given$run_dir$run_failed" ] || die "answer: --unrecorded 不跟 --cmd、--output-file、--run-dir、--failed 一起給"
  if [ -n "$run_given" ]; then
    [ -n "$run_out" ] && [ -n "$run_cmd" ] || die "answer: --output-file 與 --cmd 要一起給，都不能是空的"
    [ -f "$run_out" ] && [ -r "$run_out" ] || die "answer: 讀不到 --output-file $run_out"
    [ -z "$run_dir" ] || [ -d "$run_dir" ] || die "answer: --run-dir $run_dir 不是目錄"
  elif [ -n "$run_failed" ]; then
    die "answer: --failed 要跟 --output-file、--cmd 一起給"
  elif [ -n "$run_dir" ]; then
    die "answer: --run-dir 要跟 --output-file、--cmd 一起給"
  fi
  case "$grant" in ""|this|card|repo) ;; *) die "answer: --grant 要是 this|card|repo，收到 $grant" ;; esac
  case "$(printf '%s' "$by" | tr -d '[:space:]')" in 你|系統) die "answer: --by 不能是「${by}」，用答題者自己的名字（例如 claude、codex）" ;; esac
  # 不帶 --by 的答案記成「你」，協調者會當成使用者裁示。dispatch 起的 claude 與 codex 都帶 OPSX_CARD，subagent 繼承它
  if [ -z "$by" ] && [ -n "${OPSX_CARD:-}" ]; then
    die "answer: 在派出去的卡的 pane 裡答 gate 要帶 --by <你的名字>；不帶 --by 的答案會記成使用者的裁示"
  fi
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "answer: 不在 git repo 裡，或給 --repo"
  top="$(cd "$top" && pwd -P)"
  local repo d answer; repo="$(basename "$top")"; d="$top/openspec/changes/$slug"; answer="${text[*]}"
  [ -d "$d" ] || die "answer: 沒有這張卡：$d"
  if [ -n "$sub" ]; then
    d="$d/subs/$sub"
    [ -d "$d" ] || die "answer: $slug 底下沒有子 change：$d"
  fi
  [ -f "$d/gates.md" ] || die "answer: $slug${sub:+/$sub} 沒有 gates.md，沒有 gate 可回"
  local handed; handed="$(card_handed "$repo" "$slug")" || die "answer: 讀不懂 dispatch.json"
  mkdir -p "$OPSX_STATE_DIR"

  # 一段 python 做完驗證與所有檔案改動：失敗在哪一步就印哪一步，退出 2（gates.md 的鎖被占退出 3）；成功印 "dispatched" 或 "undispatched"
  local result
  result="$(OPSX_A_RECORD="$run_given$run_unrec" OPSX_A_DIR="$d" OPSX_A_GATE="$gate" OPSX_A_BY="$by" OPSX_A_GRANT="$grant" OPSX_A_TEXT="$answer" OPSX_A_REPO="$repo" OPSX_A_SLUG="$slug" \
            OPSX_A_SD="$OPSX_STATE_DIR" OPSX_A_NOW="$(now_iso)" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - <<'PY'
import os, re, sys, time, tomllib
sys.path.insert(0, os.environ["OPSX_LIB"]); import authz, cardtasks, gatetype, grantactions, jsonfile, mcpgrant, safefile
e = os.environ
d, gate, grant, text, repo, slug, sd, now = (e["OPSX_A_DIR"], e["OPSX_A_GATE"], e["OPSX_A_GRANT"], e["OPSX_A_TEXT"],
                                             e["OPSX_A_REPO"], e["OPSX_A_SLUG"], e["OPSX_A_SD"], e["OPSX_A_NOW"])
key = "%s/%s" % (repo, slug)
def fail(msg):
    print(msg, file=sys.stderr); sys.exit(2)

# 多行答案會在 gates.md 裡變成新欄位甚至新 gate（`ok\nstatus: open` 會把已答的 gate 重開），所以壓成一行
text = " ".join(text.splitlines()).strip()
if not text:
    fail("answer: 答案壓成一行後是空的")

gates_path = os.path.join(d, "gates.md")
# 長駐協調者與一次性可能同時答同一題：從讀 status 到寫完都鎖著，第二個讀到的已是 answered（oneshot-load-limits D7）。
# 行程結束才放：留著 gates_held 的參照，不然 generator 被回收時鎖就放了
gates_held = safefile.gates_lock(gates_path)
try:
    gates_held.__enter__()
except safefile.GatesLockBusy as ex:
    # 鎖被占是暫時的：exit 3 跟其他失敗分開，代跑（mechrun.py）收到它下一輪重答，不當成答不進去
    print("answer: %s，gates.md 沒改，稍後再答" % ex, file=sys.stderr); sys.exit(3)
src = open(gates_path, encoding="utf-8").read()
# 只給測試用：讀完停幾秒，讓另一個作答一定在這次寫入前來（tests/answer.test.sh 雙答）
time.sleep(float(e.get("OPSX_TEST_ANSWER_READ_DELAY") or 0))
parts = re.split(r"(?m)^(?=## )", src)
def field_of(section, name):
    m = re.search(r"(?m)^%s:\s*(.*)$" % name, section); return m.group(1).strip() if m else ""
def title_of(section): return section.split("\n", 1)[0][3:].strip()
def first_word(section): return (title_of(section).split() or [""])[0].lower()
titled = [i for i, p in enumerate(parts) if p.startswith("## ")]
named = [i for i in titled if title_of(parts[i]) == gate]
by_word = not named
if by_word:
    named = [i for i in titled if first_word(parts[i]) == gate.lower()]
if not named:
    fail("answer: gates.md 裡沒有 gate「%s」（有：%s）" % (gate, ", ".join(title_of(parts[i]) for i in titled) or "無"))
open_named = [i for i in named if field_of(parts[i], "status") == "open"]
if by_word and len(open_named) > 1:
    fail("answer: 「%s」對到好幾個 open 的 gate，不猜；請用完整標題：%s" % (gate, "；".join(title_of(parts[i]) for i in open_named)))
idx = open_named[0] if open_named else None
# 舊制 coordinate 照抄建議的代答沒人判斷過，協調者重判後要能蓋掉它（design D30）；使用者的答案與帶依據的判斷不開這條路
redo = None
if idx is None and e["OPSX_A_BY"] == "coordinator":
    olds = [i for i in named if field_of(parts[i], "status") == "answered"
            and field_of(parts[i], "answer").startswith("協調者代決，照建議")]
    if by_word and len(olds) > 1:
        fail("answer: 「%s」對到好幾個舊代答，不猜；請用完整標題：%s" % (gate, "；".join(title_of(parts[i]) for i in olds)))
    redo = olds[0] if olds else None
    idx = redo
if idx is None:
    fail("answer: gate「%s」不是 open（status: %s），不能再回" % (gate, "、".join(field_of(parts[i], "status") or "缺" for i in named)))
sec = parts[idx]
def field(name): return field_of(sec, name)
gtype, action = field("type"), field("action")
# 一次性協調者（bin/lib/oneshot.py）跑的 opsx answer：只答交辦給它的判斷題
job_path = e.get("OPSX_ONESHOT_JOB")
if job_path:
    if grant:
        fail("answer: 一次性協調者不能給授權（--grant），授權只由使用者給")
    # 不帶 --by 的答案在 decisions.tsv 記成「你 已決定」，之後會被當成使用者的裁示（D32）
    if e["OPSX_A_BY"] != "coordinator":
        fail("answer: 一次性協調者作答要帶 --by coordinator，照使用者裁示答也一樣")
    if gatetype.normalize(gtype) == gatetype.APPROVAL:
        fail("answer: 一次性協調者不能答 type: approval 的 gate「%s」，approval 只由使用者答" % title_of(sec))
    try:
        job_gates = jsonfile.load(job_path)["gates"]
    except (OSError, ValueError, KeyError, TypeError) as ex:
        fail("answer: 一次性協調者的交辦清單 %s 讀不了（%s），不作答" % (job_path, ex))
    if (os.path.realpath(d), title_of(sec)) not in {(os.path.realpath(gd), gid) for _, gd, gid in job_gates}:
        fail("answer: 「%s」不在這次交辦給一次性協調者的題目裡，不能答" % title_of(sec))
if e["OPSX_A_RECORD"] and field("needs") != "run":
    fail("answer: gate「%s」不是 needs: run，代跑的輸出與原因都不會記；拿掉 --cmd、--output-file、--unrecorded 再答" % title_of(sec))
if grant and gatetype.normalize(gtype) != gatetype.APPROVAL:
    fail("answer: --grant 只對 type: approval 的 gate 有意義，「%s」是 %s" % (gate, gtype or "沒寫 type"))
if grant == "repo" and action == "merge":
    fail("answer: merge 永遠要人，不能給「這個 repo 永遠」")
if grant and not action:
    fail("answer: gate「%s」沒寫 action:，不知道要授權哪個動作" % gate)
mcp = None
if grant:
    try:
        mcp = mcpgrant.parse(action)
    except ValueError as ex:
        fail("answer: gate「%s」的 action「%s」裡「%s」不是完整的 MCP 工具名；要寫 mcp__<server>__<tool>，多支用逗號分隔，不能只寫到 server，也不能混 Bash 動作" % (gate, action, ex.args[0]))
if grant and mcp is None and action not in grantactions.ACTIONS:
    fail("answer: gate「%s」的 action「%s」不是閘門會查的動作，授權不會生效；合法值：%s" % (gate, action, ", ".join(grantactions.ACTIONS)))
if mcp and grant == "this":
    fail("answer: gate「%s」是 MCP 工具授權，只給「這張卡」或「這個 repo 永遠」，不給「這次」" % gate)
acts = mcp or [action]

moved = authz.migrate_grants(sd)
if moved:
    print(moved, file=sys.stderr)

dispatch_path = os.path.join(sd, "dispatch.json")
dispatch = jsonfile.load(dispatch_path)
dispatched = key in dispatch and dispatch[key].get("mode") != "stopped"
# 沒記 agent 的舊條目是 claude（同 coordinate、看板）
agent = (dispatch[key]["agent"] if "agent" in dispatch[key] else "claude") if dispatched else None
def add_card_grant(dd):
    gl = dd.setdefault(key, {}).setdefault("grants", [])
    for a in acts:
        a in gl or gl.append(a)
def add_once(dd): ol = dd.setdefault(key, {}).setdefault("once", []); action in ol or ol.append(action)
if grant == "repo":
    gp = authz.grants_path(sd)
    try:
        g = tomllib.load(open(gp, "rb"))
    except FileNotFoundError:
        g = {}
    except tomllib.TOMLDecodeError as ex:
        fail("answer: grants.toml 壞了：%s" % ex)
    repos = g.get("repos", {})
    # 底下整份重寫會把手寫的 "false"、1 改成 true/false，等於繞過 write_settings 對 MCP 值的檢查
    for r, t in repos.items():
        for k, v in t.items():
            if k.startswith(mcpgrant.PREFIX) and not isinstance(v, bool):
                fail("answer: grants.toml [repos.\"%s\"] 的 MCP 鍵「%s」值要是 true 或 false，拿到 %r；先改掉再授權" % (r, k, v))
    repos.setdefault(repo, {}).update(dict.fromkeys(acts, True))
    # 只重寫 [repos."…"] 那些表；第一個 [repos. 之前的註解與別的表原樣留著
    try:
        old = open(gp, encoding="utf-8").read()
    except FileNotFoundError:
        old = authz.GRANTS_HEADER
    head = re.split(r'(?m)^\[repos\.', old, maxsplit=1)[0].rstrip("\n")
    lines = [head] if head else []
    for r, acts in repos.items():
        lines.append('\n[repos."%s"]' % r)
        for a, v in acts.items():
            lines.append("%s = %s" % (a, "true" if v else "false"))
    authz.write_grants(sd, "\n".join(lines) + "\n")
elif grant == "card":
    if not dispatched:
        fail("answer: 「這張卡」的授權要有 agent 才有意義，但 %s 沒派出（不在 dispatch.json）；用 --grant repo 或不帶 --grant" % key)
    if mcp and agent == "codex":
        fail("answer: %s 是 codex 派出的，codex 讀不到 MCP 授權（只有 claude pane 的 settings 會帶）；用 --grant repo 給之後派的 claude pane" % key)
    if mcp and dispatch[key].get("mode") == "interactive":
        fail("answer: %s 是 interactive 派出的，interactive pane 的 settings 不寫 MCP allow，卡層授權讀不到；用 --grant repo" % key)
    authz.update(sd, add_card_grant)
elif grant == "this":
    # 「這次」也要留痕，不然 agent 重試還是被 deny：寫進 once，閘門用掉就刪
    if not dispatched:
        fail("answer: 「這次」的授權要有 agent 才有意義，但 %s 沒派出（不在 dispatch.json）" % key)
    authz.update(sd, add_once)

# babysit 8b 問「審過之後行為變了」的 gate：答改回去就先多一個沒勾的 task 再標 answered，中間不會有一刻看起來可以合併
BACK = "改回審過的樣子"
if BACK in field("選項") and re.match(r"(選\s*|[A-Za-z]\s*[.、:：]?\s*)*" + BACK, text) and os.path.exists(os.path.join(d, "tasks.md")):
    try:
        cardtasks.add_ruling(d, "把審過之後變了的行為%s（gate %s）" % (BACK, title_of(sec)))
    except (ValueError, OSError) as ex:
        fail("answer: 加不進 tasks.md，gate 沒有改成 answered：%s" % ex)

if redo is not None:
    # 舊代答可能沒有 answered_at，所以先拿掉再跟新答案一起寫
    sec2 = re.sub(r"(?m)^answered_at:.*\n?", "", sec)
    sec2 = re.sub(r"(?m)^answer:.*$", lambda m: "answer: %s\nanswered_at: %s\nprevious_answer: %s" % (text, now, field("answer")),
                  sec2, count=1).rstrip("\n") + "\n"
else:
    sec2 = re.sub(r"(?m)^status:\s*open\s*$", "status: answered", sec, count=1).rstrip("\n")
    sec2 += "\nanswer: %s\nanswered_at: %s\n" % (text, now)
if grant: sec2 += "grant: %s\n" % grant
if idx + 1 < len(parts): sec2 += "\n"
parts[idx] = sec2
safefile.write_atomic(gates_path, "".join(parts))

# push／mr 的卡層授權要 settings 的 sandbox 區塊放行 remote 主機，跑中的 pane 讀不到新 settings，要 relaunch（D35）；
# settings 只有 claude 讀。MCP 工具在 allow 裡，同樣開 pane 時才讀；repo 層也要 relaunch，因為開這個 gate 的就是這個 pane。
# interactive 的 settings 不寫 allow，重開換不到工具，只會打斷人
forge_grant = grant in ("card", "this") and action in ("push", "mr")
mcp_relaunch = bool(mcp) and dispatched and dispatch[key].get("mode") == "autopilot"
out = "dispatched" if dispatched else "undispatched"
if dispatched and agent == "claude" and forge_grant: out += " relaunch"
elif agent == "claude" and mcp_relaunch: out += " relaunch mcp"
elif mcp and dispatched: out += " mcp-unread"
# 前三行給 bash 判斷要不要把答案當測試輸出解析，以及是哪一個 gate（--gate 可以只給標題第一個詞，這裡印完整標題）。
# 問題或建議在講測試的 needs: run 多帶 test：答案沒有測試輸出時要說一聲（design D37）；push 這類代跑的答案本來就沒有
TEST_GATE = re.compile(r"測試|vitest|pytest|tests/run\.sh|pnpm\s+test|ring[0-9]|\.test\.|\btest_")
if field("needs") == "run":
    print("needs-run test" if TEST_GATE.search(field("問題") + "\n" + field("建議")) else "needs-run")
else:
    print("-")
print(title_of(sec))
print(field("opened_at"))
print(field("建議"))
print(out)
PY
)" || { local rc=$?; [ "$rc" = 3 ] && exit 3; exit 2; }
  local needs_run title opened_at suggestion unrecorded=""
  needs_run="${result%%$'\n'*}"; result="${result#*$'\n'}"
  title="${result%%$'\n'*}"; result="${result#*$'\n'}"
  opened_at="${result%%$'\n'*}"; result="${result#*$'\n'}"
  suggestion="${result%%$'\n'*}"; result="${result#*$'\n'}"
  if [ "${needs_run%% *}" = needs-run ] && [ -n "$run_unrec" ]; then
    # 協調者那邊存輸出失敗（design D7）：不解析答案文字，原因照實說，不叫 agent 貼回它手上沒有的輸出
    unrecorded="協調者存不了代跑的輸出，沒寫成測試紀錄：$run_unrec"
    printf 'answer: %s\n' "$unrecorded" >&2
  elif [ "${needs_run%% *}" = needs-run ]; then
    unrecorded="$(answer_record_output "$top" "$slug${sub:+--$sub}" "$answer" "$title" "$opened_at" "${needs_run#needs-run}" "$suggestion" "$run_out" "$run_cmd" "$run_failed" "$run_dir")"
    [ -z "$unrecorded" ] || printf 'answer: %s\n' "$unrecorded" >&2
  fi
  if [ -n "$grant" ]; then log_row "$d" 你 已允許 "$answer" "$gate · $grant"
  elif [ "$by" = coordinator ]; then log_row "$d" 協調者 已決定 "自動採用：$answer" "$gate"
  elif [ -n "$by" ]; then log_row "$d" "$by" 已決定 "$answer" "$gate"
  else log_row "$d" 你 已決定 "$answer" "$gate"; fi

  if [ -n "$handed" ]; then
    # pane 已歸子卡，送話會打到子卡的 agent
    say "已寫入，$slug 的 pane 已歸 ${handed#*$'\t'}，沒有送進 agent"
  elif [ "${result%% *}" = dispatched ]; then
    local route via; route="$(card_route "$repo" "$slug")" || die "讀不懂 dispatch.json，不知道話要送給誰"; via="${route#*$'\t'}"
    local relaunch_err="" relaunch_failed="" pending="" note=""
    if [ "$result" = "dispatched relaunch" ]; then
      bash "$OPSX_ROOT/bin/opsx" relaunch "$slug" --repo "$top" \
        || die "answer: 授權已寫，但 relaunch 失敗，pane 讀不到新的 sandbox 設定；pane 停下後跑 opsx relaunch $slug --repo $top"
    elif [ "$result" = "dispatched relaunch mcp" ] && ! relaunch_err="$(bash "$OPSX_ROOT/bin/opsx" relaunch "$slug" --repo "$top" 2>&1 >/dev/null)"; then
      relaunch_failed=1
      # agent 開完 gate 多半還在工作，relaunch 會被拒：記待 relaunch，drive 等 pane 閒下來再補。
      # 代管卡沒有自己的 drive，drive 不在或讀不出是不是這張卡的也沒人補，這些照舊要人手動
      case "$relaunch_err" in
        *"只對 idle、blocked 或 done 動手"*) [ -n "$via" ] || ! answer_drive_alive "$repo" "$slug" || pending=1 ;;
      esac
      if [ -n "$pending" ]; then
        answer_mark_pending "$repo/$slug" || die "answer: 授權已寫，但 relaunch 被拒、待 relaunch 也記不進 dispatch.json；pane 停下後跑 opsx relaunch $slug --repo $top"
        note="（授權已寫；pane 還在工作，這一輪做完停下後 drive 會 relaunch，之後才叫得到那支工具）"
      else
        note="（授權已寫，但 pane 還沒 relaunch，讀不到新的 MCP allow；等 opsx relaunch $slug 之後再呼叫那支工具）"
      fi
    elif [ "$result" = "dispatched mcp-unread" ]; then
      note="（授權已寫，但這個 pane 讀不到，之後派的 autopilot claude pane 才有那支工具）"
    fi
    local prefix="${via:+[$slug] }"; [ -z "$sub" ] || prefix="[$slug/$sub] "
    runtime_prompt "$repo/$slug" "$prefix$answer$note${unrecorded:+（${unrecorded}）}" nowait >/dev/null || die "answer: gates.md 與 decisions 已寫，但 herdr agent prompt 失敗；agent 下次讀 gates.md 會看到答案"
    [ -n "$pending" ] || [ -z "$relaunch_failed" ] || die "answer: 授權已寫、答案已送，但 relaunch 失敗，pane 讀不到新的 MCP allow：${relaunch_err}
修好之後跑 opsx relaunch $slug --repo $top"
    say "answer: $slug 的 $gate 已回「${answer}」${grant:+（grant: ${grant}）}，已送進 agent"
  else
    say "answer: $slug 的 $gate 已回「${answer}」${grant:+（grant: ${grant}）}；這張卡沒派出，沒有 agent 可以通知，派出時它會讀 gates.md"
  fi
}

# needs: run 的答案若貼了測試輸出，用紀錄 hook 同一套解析器寫成 source answer 的紀錄，指紋取卡 worktree 當下。
# 開 gate 之後內容變了也不寫：貼回的輸出測的不是現在的內容。認不得的答案（只說跑過、交給 CI）不寫，gate 在講測試時說一聲（design D37）。
# 帶了輸出檔與指令（協調者代跑）時改用它們：一行答案裡沒有每檔行，照指令解析才有範圍檢查。
# 沒寫成時印一行原因，給 stderr 與送給 agent 的話用；這一步失敗不擋答案，一律回 0。
answer_record_output() { # <top> <卡> <答案原文> <gate 標題> <opened_at> <" test" 或空> <gate 的建議> [<輸出檔> <指令> <1 表示指令失敗> <跑測試的目錄>]
  local wt rc=0 err
  if ! wt="$(st_card_worktree "$1" "$2")"; then
    printf '找不到 %s 的 worktree，貼回的輸出沒寫成測試紀錄' "$2"
    return 0
  fi
  # 子殼的代跑題在主卡 worktree 跑，子殼的紀錄卻認子殼自己的 worktree：兩邊內容不同，不寫
  if [ -n "${11:-}" ] && [ "$(cd "${11}" && pwd -P)" != "$(cd "$wt" && pwd -P)" ]; then
    printf '測試跑在 %s，不是卡的 worktree %s，代跑的輸出沒寫成測試紀錄；要算數就在 %s 自己跑一次' "${11}" "$wt" "$wt"
    return 0
  fi
  if [ -n "${8:-}" ]; then
    # 輸出檔是協調者自己跑的原始輸出，第一行沒有指令；照貼回答案的規矩在前面補上實際跑的指令，add 才認得是這條指令的輸出
    err="$({ printf '$ %s\n' "$9"; cat "$8"; } | bash "$OPSX_ROOT/bin/opsx" test-record add --source answer --card "$2" --repo "$wt" --cmd "$9" ${10:+--failed} --gate "$4" --opened-at "$5" 2>&1 >/dev/null)" || rc=$?
    case "$rc" in
      0) case "$err" in *不算任何檔*) printf '%s' "$err" ;; esac ;;
      *) printf '代跑的輸出沒寫成測試紀錄：%s' "$err" ;;
    esac
    return 0
  fi
  # 建議原文交給 add，由它取出測試指令判斷格式與 ::（design D5）
  err="$(printf '%s\n' "$3" | bash "$OPSX_ROOT/bin/opsx" test-record add --source answer --card "$2" --repo "$wt" --cmd "$7" --gate "$4" --opened-at "$5" 2>&1 >/dev/null)" || rc=$?
  case "$rc" in
    0) case "$err" in *不算任何檔*|*整檔跳過*) printf '%s' "$err" ;; esac ;;
    3)
      case "$err" in
        *對不上*|*沒有每檔結果*|*不在這次指令的範圍內*|*行總結行*|*沒有測試定義*|*解析不了*|*讀不了*) printf '貼回的輸出沒寫成測試紀錄：%s' "$err" ;;
        *) [ "${6:-}" != " test" ] || printf '答案裡沒有測試輸出，沒寫成紀錄；要算數就貼回完整的測試輸出' ;;
      esac ;;
    *) printf '貼回的輸出沒寫成測試紀錄：%s' "$err" ;;
  esac
  return 0
}

# 只有確定是這張卡的 drive 才算活著：ps 讀不到時分不出來，當成沒有，交人手動
answer_drive_alive() { # <repo> <slug>
  local pid
  pid="$(OPSX_KEY="$1/$2" "$OPSX_PY" -I -c 'import json,os,sys;p=json.load(open(sys.argv[1]))[os.environ["OPSX_KEY"]].get("drive_pid");print(p or "")' "$OPSX_STATE_DIR/dispatch.json")" || return 1
  [ -n "$pid" ] && drive_pid_state "$pid" "$1" "$2"
}

# drive 看到這個欄位就在 pane 閒下來時 relaunch，relaunch 成功後清掉；看板在那之前把卡放在等待中
answer_mark_pending() { # <repo/slug>
  OPSX_KEY="$1" OPSX_AT="$(now_iso)" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import jsonfile
def put(d):
    d[os.environ["OPSX_KEY"]]["relaunch_pending"] = os.environ["OPSX_AT"]
jsonfile.update(sys.argv[1], put)
PY
}
