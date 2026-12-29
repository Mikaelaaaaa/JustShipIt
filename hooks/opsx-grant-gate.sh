#!/usr/bin/env bash
# PreToolUse(Bash / Edit / Write / codex 的 apply_patch)：autopilot 模式下的授權閘門。要求檔 §3.6 授權三級、§8.5。
#   第三級（永遠要人）一律 deny；第二級查受保護位置的 grants.toml（repo 永遠）與 authz.json（這張卡、這次）；
#   互動模式或不在卡上就不管。deny 訊息要 worker 寫 gates.md 然後做能做的。
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
source "$(dirname "${BASH_SOURCE[0]}")/_env-file.sh"

top="$(repo_top)"; slug="$(card_slug)"
slug="${slug%%--*}"   # 子殼分支 <主>--<子> 沒有自己的 dispatch.json 條目，照主 change 的模式與授權
wt="$(wt_name)"; wt="${wt%%--*}"
[ -n "$top" ] || exit 0
repo="$(repo_name)"
# 對不到卡（分支不是三段，或 key 不在 dispatch.json，例如 subagent 的 worktree-agent-<id>、fanout 子分支）：
# repo 有 autopilot / drive 的卡在跑時只管第三級；第二級沒有卡可查授權，放行。
UNMAPPED=0
mode=""
# dispatch.json 壞掉時讀不到模式，就退回比對檔案原文：有 slug 的分支，裡面有這張卡的 key 才擋；
# 沒有 slug 的分支（對不到任何卡），裡面有這個 repo 的卡（key 前綴）才擋。沒有就不管。
# 讀不到檔時，$(<…) 會是空字串、比對不到，所以要先擋。
dispatch_broken() {
  local needle="\"$repo/$slug"; [ -n "$slug" ] && needle="$needle\""
  [ -r "$OPSX_STATE_DIR/dispatch.json" ] || deny "opsx 授權閘門：讀不到 $OPSX_STATE_DIR/dispatch.json，分不出 $repo 的卡的模式，先擋下。檢查這個檔案的權限"
  [[ $(<"$OPSX_STATE_DIR/dispatch.json") == *"$needle"* ]] || exit 0
  deny "opsx 授權閘門：$OPSX_STATE_DIR/dispatch.json 不是合法 JSON，讀不到 $repo 的卡的模式，先擋下。修好這個檔案"
}
if [ -n "$slug" ]; then
  mode="$(card_mode "$repo" "$slug" 寫回)" || dispatch_broken
fi
# dispatch.json 的 key 是派工時的名字，也就是 worktree 名（feature session 是 feature 名），可以跟 branch 的卡不同：兩個有一個受管就照受管的那個。
# 這個 key 也要記進受保護位置，否則 worker 改寬它就逃出閘門
case "$mode" in autopilot|drive) ;; *)
  if [ -n "$wt" ] && [ "$wt" != "$slug" ]; then
    wmode="$(card_mode "$repo" "$wt" 寫回 || true)"
    case "$wmode" in autopilot|drive) slug="$wt"; mode="$wmode" ;; esac
  fi ;;
esac
if [ -z "$mode" ]; then
  rc=0; repo_has_live_card "$repo" || rc=$?
  case "$rc" in 0) UNMAPPED=1 ;; 1) exit 0 ;; *) dispatch_broken ;; esac
else
  case "$mode" in autopilot|drive) ;; *) exit 0 ;; esac
fi
# 查授權要 python。沒有就明確 deny，因為 hook 非 0 結束 Claude Code 會當成放行。修法那一條指令本身放行。
# 對不到卡時第三級不用查授權，不需要 python。
if [ -z "$OPSX_PY" ] && [ "$UNMAPPED" = 0 ]; then
  [ "$(hook_cmd)" = "opsx init --global" ] && exit 0
  deny "opsx 授權閘門：讀不到授權，先擋下。$OPSX_PY_ERR"
fi
PY_FAIL="opsx 授權閘門：python 執行失敗（${OPSX_PY}），讀不到授權，先擋下。跑 opsx init --global"

tool="$(hook_tool)"; cmd="$(hook_cmd)"
GATE_MSG="用寫檔工具（Edit／Write／apply_patch）寫 gates.md（type: approval | decision，要使用者在終端機跑指令的另加 needs: run，decision 要等別張卡合進 main 才能做的另加 waits-on: <卡名>；問題、建議、證據、風險、沒回答的預設；不要用 Bash 寫，opened_at 不用寫，hook 會補），然後做能做的；人在板上回了會自動繼續"

level3() { deny "opsx 授權閘門：「$1」是永遠要人的動作（第三級），任何授權蓋不掉。$GATE_MSG"; }

# 合併唯一的例外：看板「合併」按鈕（opsx merge）在受保護位置（bin/lib/authz.py）這張卡寫了 merge_approved = <MR head sha>。
# dispatch.json 的同名欄位沙盒內寫得到，一律不看。herdr-board D5。
# 放行條件：指令整條就是 merge [--squash] [<MR 號碼>]（旗標與號碼的位置不拘，其他旗標與任何串接都不行）、合併的 MR 號碼等於卡的 report.md
# 那條、現在的 head sha 等於核准的 sha。核准不刪：它綁 sha，合併成功後 MR 變 merged 就自然不成立，又推了 commit 也不成立；
# 不在執行前刪，是因為 glab 可能失敗（405 要 rebase、網路），刪了人就得重按。放行後不 exit，後面的第三級檢查照跑。
merge_gate() { # 回 0 放行；否則 deny（deny 會 exit）
  # shellcheck source=/dev/null
  source "$OPSX_ROOT/bin/lib/mr.sh"
  local d="$top/openspec/changes/$slug" approved head want_iid cmd_iid
  # 整條原文（含換行）只准是 merge [--squash] [<iid>]：別的旗標（-R）、單一 &、換行、重導向都不是核准的那條指令
  local re='^(glab mr merge|gh pr merge)( +--squash)*( +([0-9]+))?( +--squash)* *$'
  [[ $cmd =~ $re ]] || deny "opsx 授權閘門：合併指令要單獨一條，只准 merge [--squash] [<MR 號碼>]，不能跟別的指令或旗標串在一起（收到：${c}）"
  cmd_iid="${BASH_REMATCH[4]}"
  approved="$(OPSX_KEY="$repo/$slug" OPSX_SD="$OPSX_STATE_DIR" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import authz
print(authz.load(os.environ["OPSX_SD"]).get(os.environ["OPSX_KEY"], {}).get("merge_approved") or "")
PY
)" || deny "$PY_FAIL"
  [ -n "$approved" ] || deny "opsx 授權閘門：merge 是永遠要人的動作（第三級）。要人在看板上按「合併」（opsx merge ${slug}）才會放行；在這之前把 MR 弄到五條件全綠（/opsx-workflow:babysit），不要自己合"
  want_iid="$(st_mr_url "$d" | grep -oE '[0-9]+$' || true)"
  if [ -n "$cmd_iid" ] && [ "$cmd_iid" != "$want_iid" ]; then
    deny "opsx 授權閘門：核准的是這張卡的 MR ${want_iid:-（report.md 沒有）}，指令要合併的是 ${cmd_iid}"
  fi
  head="$(OPSX_MR_CACHE_TTL=0 mr_json "$d" | "$OPSX_PY" -I -c 'import json,sys; print(json.load(sys.stdin).get("head_sha") or "")')" || deny "$PY_FAIL"
  if [ "$head" != "$approved" ]; then
    deny "opsx 授權閘門：看板核准的是 ${approved}，MR 現在的 head 是 ${head:-讀不到}（又推了 commit？）。寫 gates.md 請人在看板重新按「合併」"
  fi
  return 0
}
# autopilot 用 dontAsk 起，不在 settings allow 的指令 Claude 直接拒；所以有授權的動作要由這裡明說 allow，
# 板上事後給的「這次 / 這張卡」授權才生效。等整條指令所有檢查都過了才 allow，一段有授權不能替後面那段放行。
GRANTED=0; MERGE_GATED=0
GRANTED_ACTIONS=()   # 這條指令已查過、有授權的 action；逐段涵蓋只看這份清單，不再問授權
# 「這次」授權只在確定放行時才用掉：查的時候只看不用，後面任一段被擋就整個沒用到（codex 卡沒有 settings 檔，串起來的指令一定會被擋）
allow() {
  local a rc used=" "
  for a in ${GRANTED_ACTIONS[@]+"${GRANTED_ACTIONS[@]}"}; do
    case "$used" in *" $a "*) continue ;; esac
    used="$used$a "
    rc=0; has_grant "$repo" "$slug" "$a" || rc=$?
    case "$rc" in 0) ;; 3) deny "opsx 授權閘門：「${a}」的「這次」授權在放行前被別的指令用掉了，沒有授權可用。gate 寫 action: ${a}。$GATE_MSG" ;; *) deny "$PY_FAIL" ;; esac
  done
  jq -n '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"allow",permissionDecisionReason:"opsx 授權閘門：有授權"}}'; exit 0
}

level2() { # <action> <label> [<擋下時多說的一句>]
  local rc=0
  has_grant "$repo" "$slug" "$1" peek || rc=$?
  case "$rc" in 0) GRANTED=1; GRANTED_ACTIONS+=("$1"); return 0 ;; 3) ;; *) deny "$PY_FAIL" ;; esac
  deny "opsx 授權閘門：「$2」要授權（第二級），$repo 沒有長期授權、這張卡也沒有。gate 寫 action: $1。${3:-}$GATE_MSG"
}

# 第二級的樣式：整串逐條查授權與逐段查涵蓋共用同一組
CMD_START='(^|[[:space:];&|(`]|\$\()'   # 命令可以緊接在 ; & | ( ` $( 後面，不一定隔著空白
# GIT_TOK、GIT_GOPT、GIT_PUSH 在 hooks/_git-re.sh；hooks/openspec-commit-gate.sh 沒 source 它，自己留一份
source "$(dirname "${BASH_SOURCE[0]}")/_git-re.sh"
RE_PUSH="${CMD_START}${GIT_PUSH}(\\s|;|&|\\||\$)"
RE_MR='(glab mr (create|update)|gh pr (create|edit)|glab issue (note|comment)|gh issue comment|opsx[[:space:]]+mr-update)'   # opsx 一律在 allow（Bash(opsx:*)），多打的空白不能繞過這條
RE_MIGRATE='db:migrate|drizzle-kit (migrate|push)|alembic upgrade'
RE_DELETE="${CMD_START}rm\\s+-(r|f|rf|fr)\\b"
RE_INSTALL='(pnpm (add|install|i)\b|npm (install|i|ci)\b|uv (add|sync)|pip install|yarn add|brew install)'
RE_REBASE="${CMD_START}git\\s+rebase(\\s|;|&|\\||\$)"
# 指令裡沒有這些字就不可能有外部呼叫，不用起 python 逐段看
RE_NET_WORD='(^|[^A-Za-z0-9_.-])(curl|wget|https?)([^A-Za-z0-9_.-]|$)'

# dispatch 給這個 agent 的 settings 的 Bash allow 樣式（bin/lib/launch.sh write_settings 寫的），要用到才讀
ALLOW_LOADED=0; ALLOW_PATTERNS=()
load_allow() {
  [ "$ALLOW_LOADED" = 1 ] && return 0
  # feature session 的 settings 檔以 feature 名寫（dispatch.sh 把 feature 當 slug），條目的 herdr_name 就是那個名字
  local name f raw line
  name="$(jq -r --arg k "$repo/$slug" '.[$k].herdr_name // .[$k].feature // empty' "$OPSX_STATE_DIR/dispatch.json")" || deny "opsx 授權閘門：讀不到 dispatch.json 裡 ${repo}/${slug} 的 herdr 名，先擋下"
  f="$OPSX_STATE_DIR/settings/$repo-${name:-$slug}-$mode.json"
  [ -r "$f" ] || deny "opsx 授權閘門：串起來的指令有幾段要查這個 agent 的 settings allow，讀不到 ${f}，先擋下。把指令拆開，每條單獨送"
  raw="$(jq -r '.permissions.allow[]? | select(startswith("Bash(")) | .[5:-1]' "$f")" || deny "opsx 授權閘門：${f} 不是合法 JSON，讀不到 allow，先擋下"
  while IFS= read -r line; do [ -z "$line" ] || ALLOW_PATTERNS+=("$line"); done <<< "$raw"
  ALLOW_LOADED=1
}
in_allow() { # <段>：Bash(<前綴>:*) 看前綴，Bash(<整句>) 看相等
  local p prefix
  for p in ${ALLOW_PATTERNS[@]+"${ALLOW_PATTERNS[@]}"}; do
    case "$p" in
      *:\*) prefix="${p%:\*}"; case "$1" in "$prefix"|"$prefix "*) return 0 ;; esac ;;
      *) [ "$1" = "$p" ] && return 0 ;;
    esac
  done
  return 1
}
# 把指令拆成段，第一個沒涵蓋的存進 UNCOVERED（它缺的授權 action 存進 UNCOVERED_ACTION，是 allow 外的段則為空）、回 0；都涵蓋回 1。
# 涵蓋：段屬於某個第二級類別而且那個類別有授權；是不碰網路的小指令，而且沒有寫檔目標或目標都已授權；是 cp、mv、tee、git mv，而且目標都已授權；或在 settings allow 裡
L2_ACTIONS=(push mr migrate delete install rebase)
L2_REGEXES=("$RE_PUSH" "$RE_MR" "$RE_MIGRATE" "$RE_DELETE" "$RE_INSTALL" "$RE_REBASE")
action_granted() { # <action>：整串逐條查授權時已放行的 action
  local a
  for a in ${GRANTED_ACTIONS[@]+"${GRANTED_ACTIONS[@]}"}; do [ "$a" = "$1" ] && return 0; done
  return 1
}
# 外部呼叫逐段判斷：命令字（去掉 NAME=值、sudo、env、timeout 等包裝後）是 curl、wget、http(ie)，而且不是每個網址參數的主機都是
# localhost 或 127.0.0.1，那段才是外部呼叫。只在參數或別的指令裡出現的這些字不算。
# 段照 first_uncovered_segment 同一份骨架切，印出來的段文字才對得上；骨架把含 | & ; < > ( ) 的引號值換成空引號，帶查詢字串的
# URL 會跟著不見，所以這種空引號照 --keep-operators 骨架同位置的字補回來（運算子換成 _，主機部分不受影響）。
# 對不上位置、讀不出來（變數、命令替換、空白的引號值）的參數不是本機網址，那段就算外部。
URL_CHECKED=0; URL_SEGS=""
url_external_segment() { # [<段>]：給段時問那段，沒給時問整條指令有沒有外部呼叫
  if [ "$URL_CHECKED" = 0 ]; then
    URL_CHECKED=1
    # 原文也要看：骨架把 python3 -c "…" 這類內嵌程式碼的引號值清空，網路指令字只在原文裡
    if printf '%s %s' "$sk_url" "$cmd" | grep -qE "$RE_NET_WORD"; then
      URL_SEGS="$(OPSX_CMD="$cmd" OPSX_LIB="$OPSX_ROOT/bin/lib" OPSX_SKEL="$OPSX_ROOT/hooks/cmd-skeleton.pl" "$OPSX_PY" -I - <<'PY'
import os, re, subprocess, sys
sys.path.insert(0, os.environ["OPSX_LIB"])
import cmdsegments as cs

def skeleton(*opts):
    p = subprocess.run(["perl", os.environ["OPSX_SKEL"], *opts], input=os.environ["OPSX_CMD"], capture_output=True, text=True)
    if p.returncode:
        sys.exit("cmd-skeleton.pl: " + p.stderr.strip())
    return p.stdout

NET = ("curl", "wget", "http", "https")
RUNNERS = ("xargs", "find", "watch", "parallel", "eval", "sh", "bash", "zsh", "dash", "ssh")
# 這幾個的參數常只是搜尋字或檔名，看不到的程式碼也只能看原文：擋下時多印一行記號，訊息說怎麼改寫（記號以 # 開頭，跟真正的段對不上）
ARG_RUNNERS = ("xargs", "find", "watch", "parallel")
ARG_HINT = "#arg-runner"
HIDDEN_HINT = "#hidden-code"
# 帶 -c／-e 跑內嵌程式碼的直譯器：程式碼在骨架裡是空引號，看不到要叫什麼，只能看整條原文有沒有網路指令字
INTERP = re.compile(r"(python[0-9.]*|node|nodejs|perl|ruby|php|deno|bun)")
INLINE = re.compile(r"-[A-Za-z]*[ce]|--eval|--print|-p")
RAW_NET = re.compile(r"(^|[^A-Za-z0-9_.-])(curl|wget|https?)([^A-Za-z0-9_.-]|$)")
# 吃一個值、值不是目的地的選項
VALUED = {
    "curl": {"-o", "--output", "-d", "--data", "--data-binary", "--data-raw", "--data-ascii", "--data-urlencode", "-H", "--header",
             "-T", "--upload-file", "-u", "--user", "-F", "--form", "-b", "--cookie", "-c", "--cookie-jar", "-D", "--dump-header",
             "-w", "--write-out", "-X", "--request", "-A", "--user-agent", "-e", "--referer", "-m", "--max-time", "--connect-timeout",
             "--retry", "--retry-delay", "--retry-max-time", "--cacert", "--cert", "-E", "--key", "-r", "--range", "-z", "--time-cond",
             "--output-dir", "-Y", "--speed-limit", "-y", "--speed-time", "--limit-rate", "--json"},
    "wget": {"-O", "--output-document", "-o", "--output-file", "-a", "--append-output", "-P", "--directory-prefix", "-t", "--tries",
             "-T", "--timeout", "-U", "--user-agent", "--header", "--user", "--password", "--post-data", "--post-file", "--body-data",
             "--body-file", "--method", "-w", "--wait", "-l", "--level", "-Q", "--quota", "--limit-rate", "--ca-certificate",
             "--certificate", "--private-key", "--referer"},
}
# 改寫目的地或從別處讀網址的選項：有就算外部
REDIRECT = {
    "curl": {"-x", "--proxy", "--preproxy", "--resolve", "--connect-to", "-K", "--config", "--socks4", "--socks4a", "--socks5",
             "--socks5-hostname", "--url-query"},
    "wget": {"-e", "--execute", "-i", "--input-file", "-B", "--base", "--config"},
    "http": {"--proxy"},
    "https": {"--proxy"},
}
SHELLS = ("sh", "bash", "zsh", "dash")
SHELL_VALUED = ("-o", "-O", "+o", "+O", "--rcfile", "--init-file")

def shell_reads_unseen(args):
    """shell 跑的程式碼不在骨架裡：腳本檔之前有 -c／-s，或沒有腳本檔（從管線讀）。重導向與它的目標、吃值選項的值不是腳本檔；
    here-string（<<<）的字串就是程式碼；/dev/stdin、/dev/fd/* 與 cmdsegments split 換成單獨 X 的 $(…)、<(…) 也是看不到的來源。
    腳本檔之後的字是腳本自己的參數，不看。"""
    rest = iter(args)
    for w in rest:
        if w.lstrip("0123456789").startswith("<<<"):
            return True
        if cs.REDIRECT_OP.fullmatch(w) or w in SHELL_VALUED:
            next(rest, None)
        elif cs.REDIRECT_OP.match(w):
            continue
        elif w.startswith("-") or w.startswith("+"):
            if re.fullmatch(r"-[A-Za-z]*[cs][A-Za-z]*", w):
                return True
        else:
            # 名叫 X 的腳本檔也當看不到，寧可多擋
            return w in ("/dev/stdin", "X") or w.startswith("/dev/fd/")
    return True

def hidden_code(words):
    """words[0] 跑的程式碼在骨架裡看不到：shell 見 shell_reads_unseen，直譯器帶內嵌程式碼選項"""
    name, args = words[0].rsplit("/", 1)[-1], words[1:]
    if name in SHELLS:
        return shell_reads_unseen(args)
    return bool(INTERP.fullmatch(name)) and any(INLINE.fullmatch(w) for w in args)

def local_url(word):
    m = re.fullmatch(r"(?:[A-Za-z][A-Za-z0-9+.-]*://)?([^/?#]*)(?:[/?#].*)?", word)
    host = m.group(1).rsplit("@", 1)[-1] if m else ""
    return re.sub(r":[0-9]*$", "", host).lower() in ("localhost", "127.0.0.1")

def external(segment):
    words = cs.command_words(segment.split())
    words = words[cs.run_command_index(words):]
    name = words[0].rsplit("/", 1)[-1] if words else ""
    # 寧可多擋：看不到的程式碼（sh -c 的字串、管線進 shell、find -exec perl -e）只要同一條指令別處提到網路指令字就算外部
    if words and any(hidden_code(words[i:]) for i in range(len(words) if name in RUNNERS else 1)):
        return HIDDEN_HINT if RAW_NET.search(os.environ["OPSX_CMD"]) else False
    # 這些指令把後面的字當指令跑（find 的 -exec／-ok、sh -c 的字串、ssh 遠端指令）：後面任一字是網路指令就算外部呼叫。
    # 寧可多擋：find -name curl 這種只是當參數提到的也擋，要放行改寫成不提網路指令名的寫法
    if name in RUNNERS:
        return any(w.strip("'\"").rsplit("/", 1)[-1] in NET for w in words[1:])
    if name not in NET:
        return False
    valued, redirect = VALUED.get(name, set()), REDIRECT.get(name, set())
    urls, rest = [], words[1:]
    while rest:
        word, rest = rest[0], rest[1:]
        if word == "--":
            urls += rest
            break
        if word.startswith("--"):
            opt, eq, value = word.partition("=")
            if opt in redirect:
                return True
            if opt == "--url":
                if not eq:
                    value, rest = (rest[0], rest[1:]) if rest else ("", rest)
                urls.append(value)
            elif not eq and opt in valued:
                rest = rest[1:]
        elif word.startswith("-") and word != "-":
            for k, ch in enumerate(word[1:], 1):
                if "-" + ch in redirect:
                    return True
                if "-" + ch in valued:
                    if k == len(word) - 1:
                        rest = rest[1:]
                    break
        else:
            urls.append(word)
    if name in ("http", "https"):
        # httpie：網址前可以有方法，網址後是要送的欄位與標頭；:3000/x 是本機的簡寫
        urls = [u for u in urls if not re.fullmatch(r"[A-Z]+", u)][:1]
        urls = ["localhost" + u if u.startswith(":") else u for u in urls]
    # 沒寫網址（curl --version、wget --help）不連線，不算外部（使用者 2026-12-23 R05→A）；從設定檔或 stdin 讀網址的選項在上面 REDIRECT 已算外部
    return bool(urls) and not all(local_url(u) for u in urls)

sk, keep = skeleton(), skeleton("--keep-operators")
a, b = re.split(r"(\s+)", sk), re.split(r"(\s+)", keep)
merged = sk
if len(a) == len(b):
    out = []
    for x, y in zip(a, b):
        y = re.sub(r"[|&;<>()]", "_", y)
        out.append(y if x in ('""', "''") and re.fullmatch(r"[^\s\"'$`\\]+", y) else x)
    merged = "".join(out)
segs, msegs = cs.split_text(sk, cs.SPLIT_SUBST), cs.split_text(merged, cs.SPLIT_SUBST)
if len(segs) != len(msegs):
    msegs = segs
def arg_runner(segment):
    words = cs.command_words(segment.split())
    words = words[cs.run_command_index(words):]
    return bool(words) and words[0].rsplit("/", 1)[-1] in ARG_RUNNERS

for seg, m in zip(segs, msegs):
    verdict = external(m)
    if verdict:
        print(seg)
        if verdict == HIDDEN_HINT:
            print(HIDDEN_HINT)
        if arg_runner(m):
            print(ARG_HINT)
PY
)" || deny "opsx 授權閘門：分不出指令裡哪段呼叫外部網址（${OPSX_PY} 執行失敗），先擋下"
    fi
  fi
  [ -n "$URL_SEGS" ] || return 1
  [ $# = 0 ] && return 0
  printf '%s\n' "$URL_SEGS" | grep -qxF -- "$1"
}
# 看不到的程式碼與 find、xargs、watch、parallel 參數裡的網路指令字照擋（寧可多擋），擋下時告訴 agent 不提網路指令名的寫法
url_hint() {
  if printf '%s\n' "$URL_SEGS" | grep -qxF -- '#hidden-code'; then
    printf '%s' "sh -c 的字串、管線進 shell 的內容、直譯器 -c／-e 的內嵌程式碼，閘門看不到內容，整條指令只要提到 curl、wget、http 或 https 就當外部呼叫。不是要連網的話把那段程式碼直接寫成一條指令，不經 shell 或直譯器，或改寫成不提這些字的寫法，例如 'cur[l]'。"
  fi
  printf '%s\n' "$URL_SEGS" | grep -qxF -- '#arg-runner' || return 0
  printf '%s' "find、xargs、watch、parallel 後面的字有 curl、wget、http 或 https，就算只是搜尋字或檔名也當外部呼叫。不是要連網的話改寫成不提這些字的寫法，例如 find . -name 'cur[l]'、grep -l 'wge[t]'，或把那段拆成單獨一條不經這幾個指令的指令。"
}
UNCOVERED=""; UNCOVERED_ACTION=""
WRITE_GRANTED=()   # bash_write_checks 查過授權、放行的寫檔目標；小指令的重導向與 cp、mv、tee 的目標都在這裡才算涵蓋
write_target_ok() { # <目標>：已授權，或是這幾個裝置本身
  local w
  case "$1" in /dev/null|/dev/stdout|/dev/stderr|/dev/tty|/dev/fd/[0-9]*) return 0 ;; esac
  for w in ${WRITE_GRANTED[@]+"${WRITE_GRANTED[@]}"}; do [ "$w" = "$1" ] && return 0; done
  return 1
}
first_uncovered_segment() {
  local segs seg i matched info kind targets t ungranted n
  segs="$(cmd_skeleton "$cmd" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" split)" || deny "opsx 授權閘門：拆不開指令的段（${OPSX_PY} cmdsegments.py split 失敗），先擋下"
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    matched=0
    for i in "${!L2_ACTIONS[@]}"; do
      printf '%s' "$seg" | grep -qE "${L2_REGEXES[$i]}" || continue
      matched=1
      if ! action_granted "${L2_ACTIONS[$i]}"; then UNCOVERED="$seg"; UNCOVERED_ACTION="${L2_ACTIONS[$i]}"; return 0; fi
    done
    if url_external_segment "$seg"; then
      matched=1
      if ! action_granted external; then UNCOVERED="$seg"; UNCOVERED_ACTION=external; return 0; fi
    fi
    [ "$matched" = 1 ] && continue
    # 命令種類與寫檔目標（cmdsegments.py segment）：小指令不在 settings allow，帶重導向就得靠已授權的目標涵蓋；cp、mv、tee、git mv 同理
    info="$(printf '%s' "$seg" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" segment)" || deny "opsx 授權閘門：讀不懂這段指令的寫檔目標（cmdsegments.py segment 失敗）：${seg}，先擋下"
    kind="${info%%$'\n'*}"; targets=""
    case "$info" in *$'\n'*) targets="${info#*$'\n'}" ;; esac
    ungranted=0; n=0
    while IFS= read -r t; do
      [ -n "$t" ] || continue
      n=$((n + 1)); write_target_ok "$t" || ungranted=1
    done <<< "$targets"
    case "$kind" in
      cd|echo|pwd|true|false|date|basename|dirname) [ "$ungranted" = 0 ] && continue ;;
      writer) [ "$ungranted" = 0 ] && [ "$n" -gt 0 ] && continue ;;
    esac
    load_allow
    in_allow "$seg" && continue
    UNCOVERED="$seg"; UNCOVERED_ACTION=""; return 0
  done <<< "$segs"
  return 1
}

# 測試檔放非慣例位置：所在那一層（不含子目錄）在 cwd 所在 worktree 的追蹤檔裡沒有測試檔。要授權回 0，不用回 1。
# 檔名要先確認像測試、而且是 mapped 的卡（呼叫者做），git 才不會對每個檔都跑。
testpath_needs_grant() { # <絕對路徑>
  local file="$1" wtop base missing real tracked
  wtop="$(git -C "$(hook_cwd)" rev-parse --show-toplevel 2>/dev/null || true)"
  [ -n "$wtop" ] || return 1
  # 訊息不寫 file_path：codex 的 apply_patch 沒有這個欄位，只有標頭裡的路徑
  case "$file" in /*) ;; *) deny "opsx 授權閘門：要寫的測試檔路徑不是絕對路徑（${file}），分不出它在哪個 worktree，先擋下。改用絕對路徑；要問人的話，$GATE_MSG" ;; esac
  # 下面往上找目錄是逐段剪字串，`..` 會讓它爬到跟檔案實際位置不同的地方
  case "$file" in */../*|*/..) deny "opsx 授權閘門：要寫的測試檔路徑含 ..（${file}），分不出它實際在哪個 worktree，先擋下。改用不含 .. 的路徑；要問人的話，$GATE_MSG" ;; esac
  # 目錄還不存在時往上找最近存在的那層，用它判斷屬於哪個 worktree；進不去就擋，不讓 git 默默失敗後放行
  base="${file%/*}"; missing=0
  while [ -n "$base" ] && [ ! -d "$base" ]; do base="${base%/*}"; missing=1; done
  real="$(cd "${base:-/}" && pwd -P)" || deny "opsx 授權閘門：進不了 ${base:-/}，分不出 ${file} 屬於哪個 worktree，先擋下"
  base="$real"
  [ "$(git -C "$base" rev-parse --show-toplevel 2>/dev/null || true)" = "$wtop" ] || return 1
  if [ "$missing" = 0 ]; then
    # :(glob) 的 * 不跨 /，所以只列這一層；樣式跟檔名 case 同一組
    tracked="$(git -C "$base" ls-files -- ':(glob,icase)*.test.*' ':(glob,icase)*.spec.*' ':(glob,icase)test_*.py' ':(glob,icase)*_test.*')" || deny "opsx 授權閘門：git ls-files 失敗（${base}），分不出這一層有沒有既有測試，先擋下"
    [ -n "$tracked" ] && return 1
  fi
  return 0
}

# secrets 樣式要找的是 repo 裡的密鑰檔，不是 repo 放在哪：印出 repo 根之後的路徑。
# 路徑在 session 的 repo（superproject，沒有就 toplevel，取 cwd 的字面路徑）底下就剝掉它；
# 不然 repo 根是字面路徑上最近一層有 .git、不是 submodule 的目錄。都不經 pwd -P，
# 所以 repo 內的 secrets/ 是 submodule、巢狀 repo 或 symlink 時照樣留在路徑裡。路徑含 ..、或找不到 repo 根時印整條路徑
session_root() {
  local c sup pre
  c="$(hook_cwd)"
  sup="$(git -C "$c" rev-parse --show-superproject-working-tree 2>/dev/null)" || return 0
  if [ -n "$sup" ]; then printf '%s' "$sup"; return; fi
  pre="$(git -C "$c" rev-parse --show-prefix 2>/dev/null)" || return 0
  c="${c%/}"; pre="${pre%/}"
  printf '%s' "${c%/"$pre"}"
}
repo_rel() { # <絕對路徑>
  local p="$1" d
  case "$p" in */../*|*/..) printf '%s' "$p"; return ;; esac
  d="$(session_root)"
  case "$p" in "$d"/*) [ -n "$d" ] && { printf '%s' "${p#"$d"/}"; return; } ;; esac
  d="${p%/*}"
  while [ -n "$d" ]; do
    if [ -e "$d/.git" ] && [ -z "$(git -C "$d" rev-parse --show-superproject-working-tree 2>/dev/null)" ]; then
      printf '%s' "${p#"$d"/}"; return
    fi
    d="${d%/*}"
  done
  printf '%s' "$p"
}
# 解開 symlink 後的路徑：檔案本身是 symlink 先跟到底，再把最近一層存在的目錄換成 pwd -P。解不開時印原路徑
real_path() { # <絕對路徑>：相對路徑照原樣印（底下一層層往上找目錄的迴圈要靠開頭的 / 才停得下來）
  local p="$1" t d rest="" n=0
  case "$p" in /*) ;; *) printf '%s' "$1"; return ;; esac
  while [ -L "$p" ] && [ "$n" -lt 40 ]; do
    t="$(readlink "$p")" || break
    case "$t" in /*) p="$t" ;; *) p="${p%/*}/$t" ;; esac
    n=$((n + 1))
  done
  d="$p"
  while [ -n "$d" ] && [ ! -d "$d" ]; do rest="${d#"${d%/*}"}$rest"; d="${d%/*}"; done
  d="$(cd -P "${d:-/}" 2>/dev/null && pwd -P)" || { printf '%s' "$1"; return; }
  printf '%s%s' "${d%/}" "$rest"
}
resolve_dots() { # <絕對路徑>：只照字串去掉 . 與 ..，不碰檔案系統。呼叫前已排除萬用字元，展開 $1 不會比對檔名
  local IFS=/ part out=()
  for part in $1; do
    case "$part" in
      ''|.) ;;
      ..) [ "${#out[@]}" -eq 0 ] || unset 'out[${#out[@]}-1]' ;;
      *) out+=("$part") ;;
    esac
  done
  [ "${#out[@]}" -eq 0 ] && { printf '/'; return; }
  # IFS 是 /：${out[*]} 用 / 接起各段，前面再補根目錄的 /
  printf '%s%s' "$IFS" "${out[*]}"
}
# opsx 自己的授權狀態檔：state 目錄的 dispatch.json 與 grants.toml（design D8）。專案裡同名的檔不算。
# 目錄讀不出來（含變數、萬用字元、~、引號）的同名檔分不出在哪，當成是；.. 先照字串解開再比（design D10）。
# 比字面路徑，也比解開 symlink 後的路徑（/tmp 與 /private/tmp）
is_state_file() { # <絕對路徑>
  local name dir sd real_dir real_sd
  name="$(printf '%s' "${1##*/}" | tr '[:upper:]' '[:lower:]')"
  case "$name" in dispatch.json|grants.toml) ;; *) return 1 ;; esac
  dir="${1%/*}"; sd="${OPSX_STATE_DIR%/}"
  case "$dir" in *[\$\`\*\?\[\{~\\\"\']*) return 0 ;; esac
  case "$dir" in
    /*) dir="$(resolve_dots "$dir")" ;;
    ..|../*|*/..|*/../*) return 0 ;;
  esac
  [ "$(printf '%s' "$dir" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$sd" | tr '[:upper:]' '[:lower:]')" ] && return 0
  real_dir="$(cd "$dir" 2>/dev/null && pwd -P)" || return 1
  real_sd="$(cd "$sd" 2>/dev/null && pwd -P)" || return 1
  [ "$real_dir" = "$real_sd" ]
}
# 一個寫檔目標是不是授權狀態檔。骨架把含 $ 或空白的引號字串換成 ""：目標讀不到，指令又提到這兩個檔，當成寫（design D12）
state_target_check() { # <寫檔目標>
  local abs
  case "$1" in *\"*|*\'*) level3 "改 opsx 的授權狀態（寫檔目標讀不到：${1}）" ;; esac
  case "$1" in /*) abs="$1" ;; *) abs="$(hook_cwd)/$1" ;; esac
  is_state_file "$abs" && level3 "改 opsx 的授權狀態（${1}）"
  return 0
}
# $cmd 的寫檔目標（cmdsegments.py writes），兩種骨架讀出來的聯集，任一種失敗就算失敗。預設骨架把引號裡的 $(…) 攤成
# 「 ; … ; 」，切斷外層指令，cp "$(x)" app/.env 讀不到 app/.env；--subshells 骨架把 bash -c 字串包成 $(…)，字串裡不成對的 )
# （case 樣式）會讓 writes 切錯段，bash -c 'case x in x) cp s app/.env;; esac' 讀不到 app/.env。
bash_write_targets() {
  local plain nested
  plain="$(cmd_skeleton "$cmd" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" writes)" || return 1
  nested="$(printf '%s' "$cmd" | perl "$OPSX_ROOT/hooks/cmd-skeleton.pl" --subshells | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" writes)" || return 1
  printf '%s\n%s\n' "$plain" "$nested"
}
# Bash 寫授權狀態檔：重導向、tee、cp、mv 的目標照 cmdsegments.py writes 算。sed -i 它認不得，另看 sed 那一段的檔案參數（design D8）。只讀不擋
# sed 原地改檔：這段任一旗標含 i（-i、-Ei、-E -i、-i.bak）或是 --in-place。旗標可以排在別的旗標後面
RE_SED_INPLACE='(^|\s)sed(\s+-[a-zA-Z]+)*\s+(-[a-zA-Z]*i|--in-place)'
bash_state_write_checks() {
  local targets t segs seg w words prev i j left
  printf '%s' "$l3" | grep -qiE '(dispatch\.json|grants\.toml)' || return 0
  [ -n "$OPSX_PY" ] || level3 "改 opsx 的授權狀態（讀不到 python，分不出這條指令寫不寫這兩個檔）"
  if printf '%s' "$l3" | grep -qE "$RE_SED_INPLACE"; then
    segs="$(cmd_skeleton "$cmd" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" split)" || deny "opsx 授權閘門：讀不懂指令的分段（cmdsegments.py split 失敗），先擋下"
    while IFS= read -r seg; do
      printf '%s' "$seg" | grep -qE "$RE_SED_INPLACE" || continue
      read -ra words <<< "$seg"
      prev=''
      for ((i = 0; i < ${#words[@]}; i++)); do
        w="${words[$i]}"
        case "$w" in
          # 緊接在 -i 後面的空字串，後面還有至少兩個不是選項的字時才是 BSD sed 的備份後綴（design D16）；
          # 否則它可能是含空白或 $ 的腳本（骨架換成空字串），腳本可以用 w 寫檔，照目標檢查
          '""'|"''")
            left=0
            for ((j = i + 1; j < ${#words[@]}; j++)); do
              case "${words[$j]}" in -*) ;; *) left=$((left + 1)) ;; esac
            done
            case "$prev" in -i|-[a-zA-Z]*i) [ "$left" -ge 2 ] || state_target_check "$w" ;; *) state_target_check "$w" ;; esac ;;
          *[Dd][Ii][Ss][Pp][Aa][Tt][Cc][Hh].[Jj][Ss][Oo][Nn]|*[Gg][Rr][Aa][Nn][Tt][Ss].[Tt][Oo][Mm][Ll]) state_target_check "$w" ;;
        esac
        prev="$w"
      done
    done <<< "$segs"
  fi
  targets="$(bash_write_targets)" || deny "opsx 授權閘門：讀不懂指令的寫檔目標（cmdsegments.py writes 失敗），先擋下"
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    state_target_check "$t"
  done <<< "$targets"
  return 0
}
secrets_text() { # <絕對路徑>：先看整條路徑，對上了才找 repo 根，不對的寫入不多跑 git
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in *secrets*|*.sops.*|sops/*|*/sops/*) ;; *) return 1 ;; esac
  case "$(repo_rel "$1" | tr '[:upper:]' '[:lower:]')" in *secrets*|*.sops.*|sops/*|*/sops/*) return 0 ;; esac
  return 1
}
# 字面路徑與真實路徑各比一次：字面的 secrets/ 是指向別處的 symlink 要擋，名字不含 secrets 的 symlink 指進 secrets/ 也要擋
is_secrets_path() { # <絕對路徑>
  local real
  secrets_text "$1" && return 0
  real="$(real_path "$1")"
  [ "$real" != "$1" ] && secrets_text "$real"
}
is_ci_path() { # <路徑>：Edit／Write 與 Bash 寫檔共用；APFS 預設不分大小寫。deploy.gitlab-ci.yml 這種被引入的設定檔也算
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in *.gitlab-ci.yml|.github/workflows|*/.github/workflows|.github/workflows/*|*/.github/workflows/*) return 0 ;; esac
  return 1
}

RE_CI_PATH='\.gitlab-ci\.yml|\.github/workflows'
# 唯讀、不寫檔的命令字；提到 CI 路徑的段只有這些（與下面的 git 唯讀子命令）放行。awk、sed 另外要過 ci_filter_check
RE_CI_READERS='^(cat|head|tail|more|grep|egrep|fgrep|rg|awk|sed|ls|wc|diff|file|stat|jq|yq)$'
RE_CI_GIT_READ='^[[:space:]]*git[[:space:]]+(log|show|diff|ls-files|status|blame|grep)([[:space:]]|$)'
# git 唯讀子命令裡會寫檔或跑程式的選項：--output（長選項可以縮成前綴）、git grep 的 -O 與 --open-files-in-pager
RE_CI_GIT_WRITE='[[:space:]](--ou[a-z-]*|--op[a-z-]*|-O[^[:space:]]*)([=[:space:]]|$)'
# 唯讀清單裡會跑程式或寫檔的選項：rg --pre 對每個檔跑程式，yq --split-exp（-s，可與其他短旗標連寫）寫出檔案
RE_CI_RG_RUN='[[:space:]]--pre([=[:space:]]|$)'
RE_CI_YQ_WRITE='[[:space:]](--split-exp([=[:space:]]|$)|-[A-Za-z]*s([[:space:]]|$))'
ci_mentions() { printf '%s' "$1" | grep -oiE "$RE_CI_PATH" | wc -l | tr -d ' ' || true; }
# 碰 CI 檔的 awk、sed：腳本在引號裡，骨架看不到，所以從原文讀。每個都要認得出是純讀；原文找不齊（bash -c 裡的、"$(…)" 裡的）也擋
ci_filter_check() { # <骨架裡碰 CI 檔的 awk、sed 段數>
  local found
  [ "$1" -gt 0 ] || return 0
  found="$(printf '%s' "$cmd" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" filters 2>/dev/null | grep -iE "$RE_CI_PATH")" || found=""
  if [ "$(printf '%s' "$found" | grep -c '^read')" -lt "$1" ] || printf '%s' "$found" | grep -q '^unsafe'; then
    level3 "改 CI / secrets（awk 或 sed 的腳本會寫檔、會跑程式，或讀不出來；只是要讀就用 cat 或 grep）"
  fi
}
# 提到 CI 路徑的每一段：寫檔目標是 CI 檔、搬走 CI 檔、命令不在唯讀清單或帶了寫檔的寫法、CI 路徑藏在骨架讀不到的引號裡，
# 或 CI 檔名經管線餵給 xargs、sh 這類程式，就是第三級
ci_write_check() {
  local sk_ci seg out kind t fed filters=0
  sk_ci="$(cmd_skeleton "$cmd")"
  [ "$(ci_mentions "$sk_ci")" -ge "$(ci_mentions "$l3")" ] || level3 "改 CI / secrets（CI 路徑在讀不出來的引號裡，分不出是不是寫 CI）"
  fed="$(printf '%s' "$sk_ci" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" piped)" || level3 "改 CI / secrets（讀不懂提到 CI 檔的管線）"
  printf '%s' "$fed" | grep -qiE "$RE_CI_PATH" && level3 "改 CI / secrets（CI 檔經管線交給 xargs、sh 這類程式執行）"
  while IFS= read -r seg; do
    printf '%s' "$seg" | grep -qiE "$RE_CI_PATH" || continue
    out="$(printf '%s' "$seg" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" segment)" || level3 "改 CI / secrets（讀不懂提到 CI 檔的指令）"
    kind="$(printf '%s\n' "$out" | head -n 1)"
    while IFS= read -r t; do
      [ -n "$t" ] || continue
      case "$t" in *\"*|*\'*) level3 "改 CI / secrets（提到 CI 檔、寫檔目標讀不出來：${t}）" ;; esac
      is_ci_path "$t" && level3 "改 CI / secrets（Bash 寫 ${t}）"
    done < <(printf '%s\n' "$out" | tail -n +2)
    # mv 的來源也會消失，所以提到 CI 檔的 mv 不管在哪一端都算；cp、tee 讀 CI 檔寫到別處不算
    if [ "$kind" = writer ]; then
      printf '%s' "$seg" | grep -qE '(^|[[:space:]/])mv[[:space:]]' && level3 "改 CI / secrets（mv 搬動 CI 檔）"
      continue
    fi
    case "$kind" in
      awk|sed) filters=$((filters + 1)) ;;
      rg) printf '%s' "$seg" | grep -qE "$RE_CI_RG_RUN" && level3 "改 CI / secrets（rg --pre 會對 CI 檔跑程式）" ;;
      yq) printf '%s' "$seg" | grep -qE "$RE_CI_YQ_WRITE" && level3 "改 CI / secrets（yq --split-exp 會寫檔）" ;;
    esac
    [[ $kind =~ $RE_CI_READERS ]] && continue
    if printf '%s' "$seg" | grep -qE "$RE_CI_GIT_READ"; then
      printf '%s' "$seg" | grep -qE "$RE_CI_GIT_WRITE" && level3 "改 CI / secrets（git 的選項會寫檔或跑程式）"
      continue
    fi
    level3 "改 CI / secrets（${kind:-?} 碰 CI 檔）"
  done < <(printf '%s' "$sk_ci" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" split)
  ci_filter_check "$filters"
}

# Bash 指令的寫檔目標（cmdsegments.py writes）套用 Edit / Write 同一套 env 與 test-path 判斷。
# 目錄讀不出來（含變數、命令替換、萬用字元、~、..）而檔名是 env 或測試檔時 deny；檔名本身讀不出來時照 _env-file.sh 的 env_path_held，
# 加不加引號都一樣。
# shortcut: 只看檔名像 env 或測試的目標，其餘寫檔不查；cwd 之後的 cd 不追蹤（相對路徑照 session cwd 解），等有人靠 cd 繞過再補
bash_write_checks() {
  local targets t name lname dir abs
  # 加了引號或跳脫的萬用字元是字面檔名，--shell-only 的骨架把它們換成 _，剩下的才會被 shell 展開
  case "$cmd" in
    *[*?[]*)
      targets="$(printf '%s' "$cmd" | perl "$OPSX_ROOT/hooks/cmd-skeleton.pl" --shell-only | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" writes)" || deny "opsx 授權閘門：讀不懂指令的寫檔目標（cmdsegments.py writes 失敗），先擋下"
      while IFS= read -r t; do
        case "${t##*/}" in
          *[*?[]*) deny "opsx 授權閘門：Bash 寫「${t}」，檔名帶萬用字元，執行時才知道寫到哪個檔，先擋下。改用字面檔名；檔名真的有這個字元就加引號" ;;
        esac
      done <<< "$targets" ;;
  esac
  targets="$(bash_write_targets)" || deny "opsx 授權閘門：讀不懂指令的寫檔目標（cmdsegments.py writes 失敗），先擋下"
  local checked=$'\n'
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    case "$t" in /dev/null|/dev/stdout|/dev/stderr|/dev/tty|/dev/fd/[0-9]*) continue ;; esac
    case "$t" in /*) abs="$t" ;; *) abs="$(hook_cwd)/$t" ;; esac
    # 跟 Edit / Write 同一組 secrets 樣式
    is_secrets_path "$abs" && level3 "改 CI / secrets（Bash 寫 ${t}）"
    name="${t##*/}"; dir="${t%/*}"; [ "$dir" = "$t" ] && dir=""
    # 檔名整個被引號包住（骨架把含 $ 或空白的字串換成 ""）：原文提到 env 或測試檔的樣子就當成讀不到，不放行
    case "$name" in
      *\"*|*\'*)
        if env_path_held "$name" "$cmd" || printf '%s' "$cmd" | grep -qE '\.test\.|\.spec\.|_test\.|test_[A-Za-z0-9_]*\.py'; then
          deny "opsx 授權閘門：Bash 寫的目標被引號或變數包住，讀不到實際檔名，而指令提到 env 或測試檔，分不出是不是要授權的寫入，先擋下。改用不含變數的字面路徑"
        fi
        continue ;;
    esac
    if ! is_env_file "$name" && path_unreadable "$name" && env_path_held "$name" "$cmd"; then
      glob_matches_env "$name" && deny "opsx 授權閘門：Bash 寫「${t}」，檔名的萬用字元配得到 env 檔名（.env、.env.local、prod.env），分不出是不是要授權的寫入，先擋下。改用字面檔名"
      deny "opsx 授權閘門：Bash 寫「${t}」，檔名含變數或命令替換，讀不到實際檔名，而指令提到 env，分不出是不是要授權的寫入，先擋下。改用不含變數的字面路徑"
    fi
    lname="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')"   # macOS 預設的檔案系統不分大小寫，.Env 與 .env 是同一個檔
    env_file=0; is_env_file "$name" && env_file=1
    if [ "$env_file" = 0 ]; then
      case "$lname" in *.test.*|*.spec.*|test_*.py|*_test.*) ;; *) continue ;; esac
    fi
    case "$dir" in
      *[\$\`\*\?\[\{~\\\"\']*|..|../*|*/..|*/../*) deny "opsx 授權閘門：Bash 寫「${t}」，目錄讀不到（含變數、命令替換、萬用字元、~ 或 ..），分不出它是不是 env 或沒有測試的目錄，先擋下。改用不含這些的字面路徑" ;;
    esac
    # 兩種骨架會印同一個目標，「這次」授權查一次就用掉，所以同一個目標只查一次；不同的目標各查一次（design D10）
    case "$checked" in *$'\n'"$t"$'\n'*) continue ;; esac
    checked+="$t"$'\n'
    if [ "$env_file" = 1 ]; then
      level2 env "Bash 寫 ${t}"; WRITE_GRANTED+=("$t")
    elif testpath_needs_grant "$abs"; then
      level2 test-path "Bash 把測試檔寫進沒有既有測試的目錄（${t}）"; WRITE_GRANTED+=("$t")
    fi
  done <<< "$targets"
}

if [ "$tool" = "Bash" ]; then
  [ -n "$cmd" ] || exit 0
  c="$(printf '%s' "$cmd" | tr '\n' ' ')"
  # 第三級比對原文，只扣掉三種容器（commit 訊息、opsx answer 答案、寫檔 heredoc）的資料部分，認不得的寫法都留著（grill D1）；
  # 第二級比對指令骨架（引號與 heredoc 內的字樣不算）。merge_gate 與訊息仍讀原文。
  l3="$(cmd_l3text "$cmd" | tr '\n' ' ')" || deny "opsx 授權閘門：perl 執行失敗，讀不到指令內容，先擋下。確認 perl 可用"
  sk="$(cmd_skeleton "$cmd" | tr '\n' ' ')" || deny "opsx 授權閘門：perl 執行失敗，讀不到指令骨架，先擋下。確認 perl 可用"
  sk_url="$(printf '%s' "$cmd" | perl "$OPSX_ROOT/hooks/cmd-skeleton.pl" --keep-operators | tr '\n' ' ')" || deny "opsx 授權閘門：perl 執行失敗，讀不到指令骨架，先擋下。確認 perl 可用"
  # 第三級（merge 放行後不 exit，其餘檢查照跑）
  if printf '%s' "$l3" | grep -qE '(glab mr merge|gh pr merge)'; then
    [ "$UNMAPPED" = 1 ] && level3 "merge"
    merge_gate && { GRANTED=1; MERGE_GATED=1; }
  fi
  # push 的旗標與 refspec 照 shell 解析完的樣子比（hooks/cmd-normalize.pl：去引號與反斜線、併續行；"main"、\main、$'main'、'+feat/x' 才跟 main、+feat/x 一樣被認出來）；
  # 旗標只在同一段 push 裡找，後面串的指令自己的 -f、+5 不算。git 與 push 之間的全域選項（-C、-c、--git-dir 等）照 GIT_PUSH 認
  # 比兩行，一行對上就算：第一行引號內的空白變 _（-C '/tmp/a b' 是一個參數），第二行留著（c="git push -f …"; $c 存在字串裡的指令）
  l3n="$(cmd_l3norm "$cmd")" || deny "opsx 授權閘門：perl 執行失敗，讀不到指令內容，先擋下。確認 perl 可用"
  l3n="${l3n}"$'\n'"$(cmd_l3norm "$cmd" --keep-space)" || deny "opsx 授權閘門：perl 執行失敗，讀不到指令內容，先擋下。確認 perl 可用"
  push_args="${GIT_PUSH}([[:space:]][^;&|]*)?[[:space:]]"
  # 短選項組合裡 o 之後的字是 -o 的值（-ofoo），不是旗標
  printf '%s' "$l3n" | grep -qE "${push_args}(--force[^[:space:]]*|--mirror|-[a-np-zA-Z]*f[a-zA-Z]*|\\+[^[:space:]]+)([[:space:]]|\$)" && level3 "force-push"
  # 能執行程式的設定鍵列不完，git 與 push 之間有 -c / --config-env / --exec-path，或同一段 git 前面有 GIT_CONFIG_*、GIT_EXEC_PATH，就一律當第三級
  push_inj="git([[:space:]]+(${GIT_GOPT}))*[[:space:]]+(-c|--config-env|--exec-path)([[:space:]]+|=)${GIT_TOK}([[:space:]]+(${GIT_GOPT}))*[[:space:]]+push([[:space:]]|\$)"
  if printf '%s' "$l3n" | grep -qE "$push_inj" || printf '%s' "$l3n" | grep -qE "(GIT_CONFIG_[A-Z0-9_]*|GIT_EXEC_PATH)=[^;&|]*${GIT_PUSH}([[:space:]]|\$)"; then
    level3 "push 帶設定注入（-c、--config-env、--exec-path、GIT_CONFIG_*、GIT_EXEC_PATH）"
  fi
  printf '%s' "$l3n" | grep -qE "${push_args}--(receive-pack|exec)(=|[[:space:]]|\$)" && level3 "push 帶會執行程式的參數"
  printf '%s' "$l3n" | grep -qE "${push_args}--all([[:space:]]|\$)" && level3 "push --all"
  # 同一段 push 內，refspec 目標是 main / master 才算；分支名只含 main 片段、push 以外的 main 字樣不算。這裡只用來分授權等級，
  # 擋直推 main 以 security-guard 為準（hooks/security-guard.sh 的 push_main 另外認 heads/main 簡寫與其他藏住目的地的寫法）
  push_main="${GIT_PUSH}\\b[^;&|]*[[:space:]:+\"']"'(refs/heads/)?(main|master)([^A-Za-z0-9._/:-]|$)'
  printf '%s' "$l3n" | grep -qE "$push_main" && level3 "push main"
  # 帶程式的 ssh 指令（GIT_SSH_COMMAND、core.sshCommand）讓 push 去執行任意程式：push 授權蓋不掉
  # git 設定的鍵不分大小寫（core.sshcommand 也算），環境變數名分
  if { printf '%s' "$l3" | grep -qE "(GIT_SSH_COMMAND|GIT_SSH)=" || printf '%s' "$l3" | grep -qiE "core\\.sshcommand="; } && printf '%s' "$l3" | grep -qE "${GIT_PUSH}"; then
    level3 "push 帶 ssh 指令"
  fi
  printf '%s' "$l3" | grep -qiE '(^|\s|/)deploy(\.sh)?(\s|$)' && level3 "deploy"
  printf '%s' "$l3" | grep -qiE 'drop\s+(table|database|schema)|truncate\s+table|db:reset' && level3 "刪資料"
  printf '%s' "$l3" | grep -qiE 'sops\s+(-e|--encrypt|edit)' && level3 "改 CI / secrets"
  # CI 檔只看寫檔目標：只讀或只在參數裡提到 CI 路徑的指令不算改 CI
  printf '%s' "$l3" | grep -qiE "$RE_CI_PATH" && ci_write_check
  # worker 自己改授權狀態（dispatch.json 的模式、grants.toml）
  bash_state_write_checks
  # 權限檔不放 rm：派工的 session（OPSX_CARD 的卡是 autopilot／drive，subagent 繼承這個 env）送出形狀嚴格的普通 rm 才在這裡明說放行。
  # 單行、只有 rm 一段、旗標只有 -v／-i、參數只含一般路徑字元且不以 - 開頭；其他寫法不出聲，交給 dontAsk 拒
  RE_PLAIN_RM='^rm( -[vi]+)*( [A-Za-z0-9._/@+=,:][A-Za-z0-9._/@+=,:-]*)+$'
  if [ -n "${OPSX_CARD:-}" ] && [[ $cmd =~ $RE_PLAIN_RM ]]; then
    # 工作目錄外的檔、Edit／Write 要授權的 .env 不在這裡放行；secrets（照字面與真實路徑比）是第三級，明說 deny。
    # 形狀已排除 glob 與引號，照空白拆參數是安全的。secrets 照 cwd 解成絕對路徑判斷，cwd 在 secrets/ 裡的 rm foo 也算
    held=0
    for a in ${cmd#rm }; do
      case "$a" in /*|..|../*|*/..|*/../*) held=1; continue ;; esac
      is_secrets_path "$(hook_cwd)/$a" && level3 "改 CI / secrets（刪 ${a}）"
      is_env_file "$a" && held=1
    done
    # feature 派出的 session 在 dispatch.json 只有 <repo>/@<feature> 這筆
    rm_mode="$(card_mode "$repo" "$OPSX_CARD" || true)"
    [ -n "$rm_mode" ] || rm_mode="$(card_mode "$repo" "@$OPSX_CARD" || true)"
    [ "$held" = 1 ] || case "$rm_mode" in autopilot|drive) allow ;; esac
  fi
  [ "$UNMAPPED" = 1 ] && exit 0
  # 第二級
  printf '%s' "$sk" | grep -qE "$RE_PUSH" && level2 push "git push"
  printf '%s' "$sk" | grep -qE "$RE_MR" && level2 mr "開 / 改 MR"
  printf '%s' "$sk" | grep -qE "$RE_MIGRATE" && level2 migrate "本機 migrate"
  printf '%s' "$sk" | grep -qE "$RE_DELETE" && level2 delete "刪檔（rm -r/-f）"
  printf '%s' "$sk" | grep -qE "$RE_INSTALL" && level2 install "裝套件"
  printf '%s' "$sk" | grep -qE "$RE_REBASE" && level2 rebase "git rebase"
  url_external_segment && level2 external "呼叫外部 API" "$(url_hint)"
  # 寫檔目標：Edit / Write 查的 env 與 test-path，改用 Bash 寫（重導向、tee、cp、mv、git mv）也一樣要查。先用骨架裡有沒有這些字眼擋掉大多數指令，不白起 python
  if printf '%s' "$sk" | grep -qE '>|tee|(cp|mv|sed)[[:space:]]'; then bash_write_checks; fi
  # 一段有授權不能替整串放行：串起來的指令每一段都要有授權、屬於不用授權的小指令、或在 dispatch 給這個 agent 的 settings allow 裡
  if [ "$GRANTED" = 1 ]; then
    [ "$MERGE_GATED" = 1 ] && allow
    if first_uncovered_segment; then
      [ -z "$UNCOVERED_ACTION" ] || deny "opsx 授權閘門：指令裡有一段「${UNCOVERED}」要授權（第二級），$repo 沒有長期授權、這張卡也沒有。gate 寫 action: ${UNCOVERED_ACTION}。$([ "$UNCOVERED_ACTION" = external ] && url_hint)$GATE_MSG"
      deny "opsx 授權閘門：這條指令有一段不在這個 agent 的 settings allow 裡：「${UNCOVERED}」。把它拆成單獨一條指令；它需要授權的話，$GATE_MSG"
    fi
    allow
  fi
  exit 0
fi

if [ "$tool" = "Edit" ] || [ "$tool" = "Write" ] || [ "$tool" = "apply_patch" ]; then
  files="$(hook_files)"
  if [ -z "$files" ]; then
    [ "$tool" = apply_patch ] && deny "opsx 授權閘門：讀不出這個 apply_patch 改哪些檔（找不到 *** Add File / Update File / Delete File / Move to 標頭），先擋下。$GATE_MSG"
    exit 0
  fi
  shopt -s nocasematch   # APFS 預設不分大小寫：.Env 與 .env 是同一個檔
  # 一個 patch 可以改好幾個檔：先看完全部的第三級，要 env 或 test-path 授權的檔各合起來只查（並用掉 once）一次（design D5）
  env_files=""; test_files=()
  while IFS= read -r f; do
    is_state_file "$f" && level3 "改 opsx 的授權狀態（${f}）"
    is_ci_path "$f" && level3 "改 CI / secrets（${f}）"
    is_secrets_path "$f" && level3 "改 CI / secrets（${f}）"
    if is_env_file "$f"; then
      env_files="$env_files $f"
    else
      case "${f##*/}" in *.test.*|*.spec.*|test_*.py|*_test.*) test_files+=("$f") ;; esac
    fi
  done <<< "$files"
  [ "$UNMAPPED" = 1 ] && exit 0
  env_label=""; test_label=""; test_need=""
  [ -z "$env_files" ] || env_label="寫${env_files}"
  for f in ${test_files[@]+"${test_files[@]}"}; do
    testpath_needs_grant "$f" && test_need="$test_need $f"
  done
  [ -z "$test_need" ] || test_label="測試檔寫進沒有既有測試的目錄（${test_need# }）"
  # 第二級的檢查只查不用：有一項沒授權就整個 patch 擋下，其他項的「這次」不會先被用掉（design D5）；allow 時才逐項用掉
  [ -z "$env_label" ] || level2 env "$env_label"
  [ -z "$test_label" ] || level2 test-path "$test_label"
  [ "$GRANTED" = 1 ] && allow
fi
exit 0
