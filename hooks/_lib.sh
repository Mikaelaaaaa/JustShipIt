#!/usr/bin/env bash
# hooks 共用。每支 hook 先 source 這個。讀 stdin 的 hook JSON，提供：
#   HOOK_INPUT · hook_cmd · hook_cwd · hook_tool · hook_file · hook_files · repo_top · card_slug · card_dir · card_stage · deny · ctx
# 狀態判斷在 bin/lib/stage.sh（跟 drive.sh 共用）。要求檔 §8.5。
set -euo pipefail
HOOK_INPUT="$(cat)"
OPSX_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# export：stage.sh 不經 bin/opsx 直接起 testrecord.py，它從環境讀這個變數
export OPSX_STATE_DIR="${OPSX_STATE_DIR:-$HOME/.local/state/opsx}"
# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/stage.sh"
# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/python.sh"
opsx_python_load || true   # 沒有 python 的 hook（router 等）照跑；grant-gate 自己處理 OPSX_PY 為空

jqr() { printf '%s' "$HOOK_INPUT" | jq -r "$1 // empty" 2>/dev/null || true; }
hook_cmd()  { jqr '.tool_input.command'; }
hook_tool() { jqr '.tool_name'; }
hook_file() { jqr '.tool_input.file_path'; }
hook_cwd()  { local c; c="${OPSX_CWD:-$(jqr '.cwd')}"; printf '%s' "${c:-$PWD}"; }
# 這次呼叫要寫的檔，一行一個。codex 的 apply_patch 沒有 file_path，只給整段 patch（tool_input.command），
# 檔名在 Add File / Update File / Delete File / Move to 那幾行，相對於 cwd。標頭前後的空白與 CR 先去掉，
# 不然 `.env ` 這種寫法比對不到規則，閘門就被繞過。
# 整段 patch 可以一起縮排：第一個非空行的縮排是整段的縮排，每行最多剪掉這麼多（縮排比它少的行照樣讀，不會被剪壞而漏掉標頭）。
# 剪完縮排後，哪些行是內容（像標頭也不算）看所在段落（design D15）：Add File 段只有 + 開頭的行；Update File（含 Move to）段是
# +、- 與「一個空白接非空白」開頭的行；Delete File 段沒有內容行。其餘像標頭的行一律當標頭，寧可多擋
hook_files() {
  [ "$(hook_tool)" = apply_patch ] || { hook_file; return; }
  local cwd f; cwd="$(hook_cwd)"
  while IFS= read -r f; do
    case "$f" in /*) printf '%s\n' "$f" ;; *) printf '%s\n' "$cwd/$f" ;; esac
  done < <(hook_cmd | tr -d '\r' | awk '
    !set && /[^[:space:]]/ { match($0, /^[[:space:]]*/); base = RLENGTH; set = 1 }
    set {
      match($0, /^[[:space:]]*/); cut = RLENGTH < base ? RLENGTH : base
      line = substr($0, cut + 1)
      if (sec == "Add File" && line ~ /^\+/) next
      if ((sec == "Update File" || sec == "Move to") && (line ~ /^[+-]/ || line ~ /^ [^[:space:]]/)) next
      if (match(line, /^[[:space:]]*\*\*\*[[:space:]]*(Add File|Update File|Delete File|Move to):[[:space:]]*/)) {
        head = substr(line, 1, RLENGTH); name = substr(line, RLENGTH + 1); sub(/[[:space:]]+$/, "", name)
        if (name != "") print name
        if (head ~ /Add File/) sec = "Add File"
        else if (head ~ /Delete File/) sec = "Delete File"
        else if (head ~ /Move to/) sec = "Move to"
        else sec = "Update File"
      }
    }')
}
hook_prompt() { jqr '.prompt'; }
# 指令骨架：只留真的會執行的部分（引號字串、heredoc 本體不算；bash -c、eval、$(…) 內的算）。比對指令用它，不要對原始字串 grep。
cmd_skeleton() { printf '%s' "$1" | perl "$OPSX_ROOT/hooks/cmd-skeleton.pl"; }
# 第三級比對用的文字：原文，只扣掉 commit 訊息、opsx answer 答案、寫檔 heredoc 三種容器的資料部分。認不得的寫法都留著。
cmd_l3text() { printf '%s' "$1" | perl "$OPSX_ROOT/hooks/cmd-containers.pl"; }
# 同上，只扣 commit 訊息（commit 閘門數 [no-change] 用，答案與寫檔 heredoc 裡的標記不算）
cmd_l3commit() { printf '%s' "$1" | perl "$OPSX_ROOT/hooks/cmd-containers.pl" --commit-only; }
# push 的 force / main 檢查用：cmd_l3text 之後再照 shell 解析參數的方式去引號、併續行（hooks/cmd-normalize.pl）
cmd_l3norm() { printf '%s' "$1" | perl "$OPSX_ROOT/hooks/cmd-containers.pl" | perl "$OPSX_ROOT/hooks/cmd-normalize.pl" "${@:2}"; }
hook_event() { jqr '.hook_event_name'; }

# 主 repo 的根（linked worktree 裡也回主 repo：卡在主 repo 的 openspec/，dispatch.json 的 key 是主 repo 名）
repo_top() {
  local common; common="$(git -C "$(hook_cwd)" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  [ -n "$common" ] || return 0
  ( cd "$(dirname "$common")" && pwd -P )
}
repo_name() { basename "$(repo_top)"; }
branch() { git -C "$(hook_cwd)" rev-parse --abbrev-ref HEAD 2>/dev/null || true; }
# dispatch 開的 worktree 根是 <top>/.claude/worktrees/<名>，名是派工時的 slug 或 feature 名；不在那種 worktree 裡印空
wt_name() {
  local t w; t="$(repo_top)"
  w="$(git -C "$(hook_cwd)" rev-parse --show-toplevel 2>/dev/null || true)"
  [ -n "$t" ] && [ -n "$w" ] && w="$(cd "$w" && pwd -P)" && [ "${w%/*}" = "$t/.claude/worktrees" ] && printf '%s' "${w##*/}"
  true
}
# branch 對得到卡就用 branch：feature session 的 worktree 用 feature 名，同一個 worktree 會切換多個主 change 的 branch。
# branch 對不到卡（PR 名 ≠ 卡名）才用 worktree 名。
card_slug() {
  local t s w; t="$(repo_top)"
  s="$(branch)"; case "$s" in */*/*) s="$(printf '%s' "$s" | cut -d/ -f2)" ;; *) s='' ;; esac
  [ -n "$t" ] && [ -n "$s" ] && [ -d "$(st_card_dir "$t" "$s")" ] && { printf '%s' "$s"; return 0; }
  w="$(wt_name)"
  [ -n "$w" ] && [ -d "$(st_card_dir "$t" "$w")" ] && { printf '%s' "$w"; return 0; }
  printf '%s' "$s"
}
# 分支推出的卡跟這個 pane 的卡不同時印「分支推出 <b>，pane 的卡是 <p>」回 0（stage.sh 的 st_slug_conflict）。
# pane 的卡是 dispatch worktree 名；在主 checkout 是 OPSX_CARD；subagent 的 isolation worktree 不在兩者，沒有 pane 的卡。card_slug 不變
card_conflict() {
  local t b p; t="$(repo_top)"; [ -n "$t" ] || return 1
  b="$(branch)"; case "$b" in */*/*) b="$(printf '%s' "$b" | cut -d/ -f2)" ;; *) b='' ;; esac
  p="$(wt_name)"
  if [ -z "$p" ] && [ "$(git -C "$(hook_cwd)" rev-parse --path-format=absolute --git-dir 2>/dev/null)" = "$(git -C "$(hook_cwd)" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" ]; then
    p="${OPSX_CARD:-}"
  fi
  st_slug_conflict "$t" "$b" "$p"
}
card_dir() { local t s d; t="$(repo_top)"; s="$(card_slug)"; [ -n "$t" ] && [ -n "$s" ] && d="$(st_card_dir "$t" "$s")" && [ -d "$d" ] && printf '%s' "$d" || printf ''; }
card_kind() { st_card_kind "$1"; }
status_tests() { st_status_tests "$1"; }
tasks_open() { st_tasks_open "$1"; }
tasks_done() { st_tasks_done "$1"; }
session_wt() { git -C "$(hook_cwd)" rev-parse --show-toplevel 2>/dev/null || true; }
card_stage() { stage_of "$(repo_top)" "$(card_slug)" "$(session_wt)"; }

# 這次要 commit 的 index（pathspec commit 時 git 用 GIT_INDEX_FILE 指到另一份）跟測過的工作目錄同一棵樹回 0；不同印原因回 1
commit_index_check() {
  local cwd idx work files; cwd="$(hook_cwd)"
  idx="$(git -C "$cwd" write-tree)" && work="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" fingerprint "$cwd")" \
    && files="$(git -C "$cwd" -c core.quotePath=false diff --name-only "$idx" "$work")" \
    || { printf '%s' "opsx commit 閘門：比不出要 commit 的內容跟測過的工作目錄一不一樣，先擋下（上面是 git 的錯誤）。"; return 1; }
  [ -n "$files" ] || return 0
  printf '%s' "opsx commit 閘門：測試跑在工作目錄上，但這些檔的內容沒有進這次 commit，別的 checkout 跑起來可能是紅的：
$(printf '%s\n' "$files" | sed 's/^/- /')
屬於這次改動的先 git add（pathspec commit 要把它列進去）；不屬於的移出 worktree 或寫進 .git/info/exclude，重跑測試再 commit。"
  return 1
}

# commit 閘門（PreToolUse 與 git 端）共用：要查的 task 的「測試：」「相關：」檔，都要有跑在這次要 commit 的內容上的綠紀錄。
# 通過回 0 不印；不通過印擋下的原因回 1。which 是 checked（一般卡）或 all（子殼的 subagent 勾不到，每個 task 都查）。
# 第五個參數 index 只有 git 端給：紀錄測的是工作目錄，commit 的是 index，兩邊不同就擋（PreToolUse 時 index 還不是這次要 commit 的）。
commit_record_check() { # <top> <卡資料夾> <checked|all> <卡> [index]
  local top="$1" d="$2" which="$3" slug="$4" with_index="${5:-}" tf_out tf_rc=0 v_out v_rc=0 wt f st why b r bad='' runs=''
  local files=()
  [ -n "${OPSX_PY:-}" ] || { printf '%s' "opsx commit 閘門：讀不到 python，沒辦法判定測試紀錄，先擋下。${OPSX_PY_ERR:-}"; return 1; }
  tf_out="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/taskfiles.py" "$d/tasks.md" "$which" 2>&1)" || tf_rc=$?
  if [ "$tf_rc" = 2 ]; then
    printf '%s' "opsx commit 閘門：${d#"$top"/}/tasks.md 這些 task 的「測試：」「相關：」要改：
${tf_out}
只列測試檔的路徑，或沒有可驗收行為時寫「測試：無 · <原因>」。"
    return 1
  fi
  [ "$tf_rc" = 0 ] || { printf '%s' "opsx commit 閘門：讀 ${d#"$top"/}/tasks.md 的測試檔失敗（退出 ${tf_rc}）：${tf_out}"; return 1; }
  [ -n "$tf_out" ] || return 0
  while IFS= read -r f; do files+=("$f"); done <<< "$tf_out"
  v_out="$(bash "$OPSX_ROOT/bin/opsx" test-record verdict "$slug" --repo "$(hook_cwd)" "${files[@]}" 2>&1)" || v_rc=$?
  if [ "$v_rc" = 0 ]; then
    [ "$with_index" = index ] || return 0
    commit_index_check
    return
  fi
  wt="$(git -C "$(hook_cwd)" rev-parse --show-toplevel)"
  while IFS=$'\t' read -r f st why; do
    case "$st" in red|missing) ;; *) continue ;; esac
    bad="${bad}- ${f}：${st}（${why}）"$'\n'
    b="${f##*/}"
    if [[ "$b" == *.test.sh ]] && [ -f "$wt/tests/run.sh" ]; then r="bash tests/run.sh /${b%.sh}"
    elif [[ "$f" == herdr-board/tests/test_*.py ]] && [ -f "$wt/tests/run.sh" ]; then r="bash tests/run.sh ${b%.py}"
    elif [[ "$b" == *.py ]]; then r="pytest $f"
    else r="pnpm vitest run $f"; fi
    runs="${runs}- ${r}"$'\n'
  done <<< "$v_out"
  [ -n "$bad" ] || { printf '%s' "opsx commit 閘門：判定測試紀錄失敗（退出 ${v_rc}）：${v_out}"; return 1; }
  printf '%s' "opsx commit 閘門：${d#"$top"/}/tasks.md 的 task 列的測試，沒有跑在這次要 commit 的內容上的綠紀錄（passed≥1、skipped=0、failed=0）：
${bad}在 worktree 根單獨跑下面的指令（不接管線、不先 cd，hook 才記得到），全綠再 commit：
${runs}有勾 task 的改動不能用 [no-change]。"
  return 1
}

deny() { # PreToolUse deny
  jq -n --arg reason "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$reason}}'
  exit 0
}
ctx() { # 注入一段 context（PreToolUse / UserPromptSubmit / SessionStart 都吃 additionalContext）
  jq -n --arg ev "$1" --arg text "$2" '{hookSpecificOutput:{hookEventName:$ev,additionalContext:$text}}'
}
stop_block() { jq -n --arg reason "$1" '{decision:"block",reason:$reason}'; exit 0; }

# grants：受保護位置（bin/lib/authz.py）的 grants.toml [repos."<repo>"] <action> = true（這個 repo 永遠）、這張卡的 grants 含 action（這張卡）、
# 或這張卡的 once 含 action（這次：用掉就刪；不記的話 agent 重試還是被 deny，等於沒答）。
# state 目錄的 grants.toml 與 dispatch.json 的 grants / once 沙盒內寫得到，一律不看。grants.toml 壞掉時當成沒授權，不放行。
# 第四個參數 peek：只查不用，「這次」授權留著（一個 apply_patch 要好幾種授權時先全部查過，才逐項用掉）
# opsx probe-hook 帶 OPSX_PROBE=1 跑 hook：一律 peek，問判決不能用掉授權
has_grant() { # <repo> <slug> <action> [peek]：0 有授權、3 沒授權，其他值是 python 本身失敗
  local peek="${4:-}"; [ -z "${OPSX_PROBE:-}" ] || peek=peek
  OPSX_REPO="$1" OPSX_SLUG="$2" OPSX_ACTION="$3" OPSX_PEEK="$peek" OPSX_SD="$OPSX_STATE_DIR" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - <<'PY'
import os, sys, tomllib
sys.path.insert(0, os.environ["OPSX_LIB"]); import authz
sd = os.environ["OPSX_SD"]; repo = os.environ["OPSX_REPO"]; slug = os.environ["OPSX_SLUG"]; act = os.environ["OPSX_ACTION"]
peek = os.environ["OPSX_PEEK"] == "peek"
key = "%s/%s" % (repo, slug)
try:
    g = tomllib.load(open(authz.grants_path(sd), "rb")).get("repos", {}).get(repo, {})
    if g.get(act) is True: sys.exit(0)
except FileNotFoundError:
    pass
except tomllib.TOMLDecodeError as e:
    print("opsx: grants.toml 壞了（%s），當成沒授權" % e, file=sys.stderr)
card = authz.load(sd).get(key, {})
if act in card.get("grants", []): sys.exit(0)
if act not in card.get("once", []): sys.exit(3)
if peek: sys.exit(0)
consumed = {"ok": False}
def consume(d):
    once = d.get(key, {}).get("once", [])
    if act in once:
        once.remove(act); consumed["ok"] = True
authz.update(sd, consume)
sys.exit(0 if consumed["ok"] else 3)
PY
}
# 卡模式另記一份在受保護位置的 authz.json（bin/lib/authz.py）：dispatch.json 沙盒內寫得到，worker 刪掉它或改寬自己的模式，閘門照受保護位置那份把關
protected_authz() { printf '%s-protected/authz.json' "${OPSX_STATE_DIR%/}"; }
LIVE_JQ='any(to_entries[]; (.key | startswith($p)) and (.key | startswith($s) | not) and (.value | type == "object") and (.value.mode == "autopilot" or .value.mode == "drive"))'
# repo 有沒有 autopilot / drive 的卡：0 有、1 沒有、其他值是 dispatch.json 讀不了。dispatch.json 或受保護位置任一處記著就算有。
# session 條目（<repo>/@<feature>）不是卡，session 在跑時它的成員卡條目自己帶 mode
repo_has_live_card() { # <repo>
  local f="$OPSX_STATE_DIR/dispatch.json" p
  p="$(protected_authz)"
  if [ -f "$p" ] && jq -e --arg p "$1/" --arg s "$1/@" "$LIVE_JQ" "$p" >/dev/null 2>&1; then return 0; fi
  [ -f "$f" ] || return 1
  jq -e --arg p "$1/" --arg s "$1/@" "$LIVE_JQ" "$f" >/dev/null 2>&1
}
# 兩處的模式取較嚴的：任一處是 autopilot／drive 就受管（dispatch.json 那處優先）；否則任一處 stopped 就是 stopped；否則 interactive 或空。
# stopped 在授權閘門是「不受管」，所以排在受管之後：worker 把自己改成 stopped 也逃不出閘門。
stricter_mode() { # <dispatch.json 的模式> <受保護位置的模式>
  local m
  for m in "$1" "$2"; do case "$m" in autopilot|drive) printf '%s\n' "$m"; return ;; esac; done
  for m in "$1" "$2"; do [ "$m" = stopped ] && { echo stopped; return; }; done
  printf '%s\n' "${1:-$2}"
}
managed_mode() { case "$1" in autopilot|drive) return 0 ;; esac; return 1; }
# 用 jq 不用 python：python 沒記或壞掉時，閘門仍要分得出哪些卡歸它管。
# dispatch.json 讀不了（壞掉、是陣列）時照受保護位置判：那裡記著受管就印它，否則回非 0 交給呼叫端處理。
card_mode() { # <repo> <slug> [寫回]：印 interactive、autopilot、drive、stopped，沒派過就空
  local f="$OPSX_STATE_DIR/dispatch.json" p dm="" pm=""
  p="$(protected_authz)"
  [ ! -f "$p" ] || pm="$(jq -r --arg k "$1/$2" '.[$k].mode // empty' "$p" 2>/dev/null || true)"
  if [ -f "$f" ] && ! dm="$(jq -r --arg k "$1/$2" '.[$k].mode // empty' "$f" 2>/dev/null)"; then
    managed_mode "$pm" && { printf '%s\n' "$pm"; return 0; }
    return 1
  fi
  [ -z "${3:-}" ] || record_card_mode "$1/$2" "$dm" "$pm"
  stricter_mode "$dm" "$pm"
}
# 把 dispatch.json 的模式抄進受保護位置（授權閘門在沙盒外跑，寫得進），只往嚴的方向：受保護位置還沒記，或 dispatch.json 受管而受保護位置不是。
# 往寬的方向只有人在沙盒外的動作能改（stop、dispatch、看板 collect）。抄寫失敗不擋：這次照兩處較嚴的判。
record_card_mode() { # <repo>/<slug> <dispatch.json 的模式> <受保護位置的模式>
  [ -n "$2" ] && [ -n "$OPSX_PY" ] || return 0
  if [ -n "$3" ]; then managed_mode "$2" && ! managed_mode "$3" || return 0; fi
  OPSX_KEY="$1" OPSX_MODE="$2" OPSX_SD="$OPSX_STATE_DIR" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I -c '
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import authz
MANAGED = ("autopilot", "drive")
def put(d):
    e = d.setdefault(os.environ["OPSX_KEY"], {})
    new = os.environ["OPSX_MODE"]
    if not e.get("mode") or (new in MANAGED and e["mode"] not in MANAGED):
        e["mode"] = new
authz.update(os.environ["OPSX_SD"], put)' >/dev/null 2>&1 || true
}
# 人按了停止：卡名條目、卡條目所屬 session 的 <repo>/@<feature> 條目、或 worktree 名（跟卡名不同時）的條目任一是 stopped
card_stopped() { # <repo> <slug> <worktree 名，可空>
  local f="$OPSX_STATE_DIR/dispatch.json"
  [ -f "$f" ] || return 1
  jq -e --arg r "$1" --arg s "$2" --arg w "$3" '
    . as $d
    | def stopped(k): ($d[k] | type == "object") and $d[k].mode == "stopped";
    ($d[$r + "/" + $s]) as $e
    | stopped($r + "/" + $s)
      or (($e | type == "object") and ($e.feature | type == "string") and stopped($r + "/@" + $e.feature))
      or ($w != "" and $w != $s and stopped($r + "/" + $w))
  ' "$f" >/dev/null 2>&1
}
# 這個 claude 有沒有帶 dispatch 給這張卡的 --settings（沒帶就寫不了主 repo 的 openspec/）。
# 回 0：有帶，或不判定（mode 不是 autopilot / drive、沒 python、settings 檔不存在表示沒派過）；回 1：遺失；
# 回 2：認不得（ps 失敗、不是 claude 的 cmdline、pane 讀不到），原因印在 stdout。
# hook 的父行程不一定是 pane 裡那個 claude：父行程看起來遺失時，以 pane 前景的 claude 定案（協調者 check_args 也看它）
args_lost_status() { # <repo> <slug> <mode>
  local settings="$OPSX_STATE_DIR/settings/$1-$2-$3.json" line out pane info rc=0
  case "$3" in autopilot|drive) ;; *) return 0 ;; esac
  [ -n "${OPSX_PY:-}" ] && [ -f "$settings" ] || return 0
  line="$(ps -o args= -p "$PPID" 2>&1)" || { printf 'ps 失敗：%s' "$line"; return 2; }
  out="$(printf '%s\n' "$line" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/argslost.py" "$settings" 2>&1)" || rc=$?
  if [ "$rc" -eq 1 ]; then
    rc=0
    pane="$(jq -r --arg k "$1/$2" '.[$k].pane // empty' "$OPSX_STATE_DIR/dispatch.json" 2>&1)" || { printf 'dispatch.json 讀不到 pane：%s' "$pane"; return 2; }
    [ -n "$pane" ] || { printf 'dispatch.json 的 %s 沒有 pane，無法確認 pane 裡的 claude' "$1/$2"; return 2; }
    info="$(herdr pane process-info --pane "$pane" 2>&1)" || { printf 'herdr pane process-info --pane %s 失敗：%s' "$pane" "$info"; return 2; }
    out="$(printf '%s' "$info" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/argslost.py" --process-info "$settings" 2>&1)" || rc=$?
  fi
  [ "$rc" -le 1 ] || printf '%s' "$out"
  # 判出結果就留標記給 drive 看（drive 在 agent 外面，看不到 agent 的 argv）：遺失就建，有帶就刪，認不得不動
  local mark="$OPSX_STATE_DIR/args-lost/$1-$2"
  case "$rc" in
    1) mkdir -p "${mark%/*}"; : > "$mark" ;;
    0) rm -f "$mark" ;;
  esac
  return "$rc"
}

# Stop hook 與 commit 閘門共用的規格格式檢查，呼叫端要先 source bin/lib/check.sh。規格都對時什麼都不印；
# check_gherkin 讀不到禁用模糊詞清單時回非 0，放不放行由呼叫端決定
spec_format_msg() { # <卡目錄> <slug> <最後一句：改好之後做什麼>
  local missing
  missing="$(check_gherkin "$1")" || return 1
  [ -n "$missing" ] || return 0
  printf '%s' "opsx：${2} 的 spec 不合 Gherkin 寫法（opsx check ${2}）：
$missing
$3"
}
