#!/usr/bin/env bash
# agent 啟動參數：dispatch 與 relaunch 共用，交給 `herdr agent start … -- "${LAUNCH_ARGS[@]}"`。
# 結果放在全域陣列 LAUNCH_ARGS：bash 函式回傳不了陣列，走 stdout 的話含空白的路徑會被拆開。呼叫完要馬上用。

launch_args() { # <agent> <model> <mode> <repo> <herdr 名> <主 repo>
  local agent="$1" model="$2" mode="$3" repo="$4" name="$5" top="$6"
  LAUNCH_ARGS=()
  # claude 兩種模式都帶 --settings；--permission-mode 與 allow / deny 只有 autopilot 才有。
  # settings 檔按模式分名，重派不會蓋掉 pane 還沒關的另一個模式那份
  if [ "$agent" = claude ]; then
    LAUNCH_ARGS+=(--model "$model")
    local settings="$OPSX_STATE_DIR/settings/$repo-$name-$mode.json"; ensure_dir "$(dirname "$settings")"
    write_settings "$settings" "$repo" "$top/openspec" "$mode" "$name" || return 1
    if [ "$mode" != interactive ]; then LAUNCH_ARGS+=(--permission-mode dontAsk); fi   # dontAsk：不在 allow 的直接拒絕不跳框；跳框會讓 herdr 判 blocked，drive 送不進下一句
    LAUNCH_ARGS+=(--settings "$settings")
    # Claude Code 的沙盒只准寫 working directories；卡的檔在主 repo 的 openspec/（worktree 裡沒有），hook 消耗 once 與 status 鏡像寫 state dir。
    # 旗標只活在這個行程；重啟後 --settings 有沒有被帶回、additionalDirectories 還在不在，尚未實測（add-dir-lost 1.1）
    LAUNCH_ARGS+=(--add-dir "$top/openspec" --add-dir "$OPSX_STATE_DIR")
  else
    if [ "$mode" = interactive ]; then LAUNCH_ARGS+=(-a on-request -s workspace-write); else LAUNCH_ARGS+=(-a never -s workspace-write); fi
    # 卡的檔在主 repo 的 openspec/，不在 worktree；沒有這兩個，規則叫它寫的 gates.md / status.json 寫不進
    LAUNCH_ARGS+=(--add-dir "$top/openspec" --add-dir "$OPSX_STATE_DIR")
    # codex 沒有 --settings 的 env：OPSX_CARD 讓 opsx new 與 git 端 commit 閘門認出 dispatch 的 agent
    LAUNCH_ARGS+=(-c "shell_environment_policy.set.OPSX_CARD=\"$name\"")
  fi
}

write_settings() { # <file> <repo> <主 repo openspec 目錄> <mode> <herdr 名>：autopilot 直接做那級 allow，永遠要人那級 deny；repo 永遠的授權也進 allow。interactive 只寫可寫目錄。兩種模式都寫 env OPSX_CARD（opsx new 靠它認出 dispatch 的 agent）與 vitest worker 上限
  OPSX_REPO="$2" OPSX_SD="$OPSX_STATE_DIR" OPSX_MODE="$4" OPSX_NAME="$5" "$OPSX_PY" -I - "$1" "$3" <<'PY'
import json,os,subprocess,sys,tomllib,urllib.parse
sys.path.insert(0, os.path.join(os.environ["OPSX_ROOT"], "bin", "lib")); import authz, jsonfile, mcpgrant, safefile

def remote_host(top):
    """主要 remote（gitlab，沒有就 origin）的主機名；兩個都沒有，或主要 remote 是 file:// 或本機路徑時回 None。"""
    for name in ("gitlab", "origin"):
        r = subprocess.run(["git", "-C", top, "config", "--get", f"remote.{name}.url"], capture_output=True, text=True)
        if r.returncode == 1: continue   # 這個 remote 不存在
        if r.returncode != 0: raise SystemExit(f"{top}: 讀 remote.{name}.url 失敗：{r.stderr.strip()}")
        url = r.stdout.strip()
        if "://" in url: return urllib.parse.urlsplit(url).hostname   # file:// 沒有主機，回 None
        if ":" in url.split("/", 1)[0]: return url.split("@", 1)[-1].split(":", 1)[0]   # git 的規則：第一個 / 之前有 : 才是 scp 寫法 user@host:path
        return None   # 本機路徑
    return None
sd=os.environ["OPSX_SD"]; repo=os.environ["OPSX_REPO"]
dirs=[sys.argv[2],sd]
# vitest 的 worker 上限：多張卡同時跑測試時，每個 worker 約 4GB，不設上限會把記憶體吃滿
env={"OPSX_CARD":os.environ["OPSX_NAME"],"VITEST_MAX_FORKS":"2","VITEST_MAX_THREADS":"1"}
# config.toml 的 vitest_queue_repos 列到的 repo，vitest 整台機器排隊跑（hooks/vitest-queue.sh 看這個 env 改寫指令）
cfg=os.path.join(sd,"config.toml")
try:
    queue=tomllib.load(open(cfg,"rb")).get("vitest_queue_repos",[])
except FileNotFoundError: queue=[]
except tomllib.TOMLDecodeError as e: raise SystemExit(f"{cfg}: TOML 壞了：{e}") from e
if not isinstance(queue,list) or not all(isinstance(r,str) for r in queue): raise SystemExit(f"{cfg}: vitest_queue_repos 要是 repo 名字的清單，拿到 {queue!r}")
if os.environ["OPSX_MODE"]=="interactive":
    safefile.write_atomic(sys.argv[1], json.dumps({"env":env,"permissions":{"additionalDirectories":dirs}},indent=2))
    sys.exit(0)
# 排隊改寫的是 allow 清單放行的形狀；互動卡沒有這份清單，pnpm test 照舊跳權限框，不排隊
if repo in queue: env["OPSX_VITEST_QUEUE"]="1"
allow=["Read","Edit","Write","Glob","Grep","Bash(git status:*)","Bash(git diff:*)","Bash(git log:*)","Bash(git add:*)","Bash(git commit:*)","Bash(git checkout:*)","Bash(git worktree:*)",
       "Bash(pnpm test:*)","Bash(pnpm vitest:*)","Bash(TEST_DATABASE_URL=* pnpm vitest:*)","Bash(TEST_DATABASE_URL=* pnpm test:*)","Bash(pnpm build:*)","Bash(pnpm lint:*)","Bash(pnpm typecheck:*)","Bash(npx vitest:*)","Bash(pytest:*)","Bash(uv run:*)","Bash(ruff:*)","Bash(go test:*)",
       "Bash(openspec:*)","Bash(opsx:*)","Bash(ls:*)","Bash(cat:*)","Bash(grep:*)","Bash(rg:*)","Bash(find:*)","Bash(node:*)","Bash(python3:*)",
       "Bash(jq:*)","Bash(head:*)","Bash(tail:*)","Bash(wc:*)","Bash(sed -n:*)","Bash(diff:*)","Bash(sort:*)","Bash(bash tests/:*)","Bash(bash tests/*)","Bash(tests/run.sh:*)","Bash(herdr agent:*)","Bash(herdr pane read:*)","Bash(orca status:*)","Bash(orca repo list:*)","Bash(orca repo add:*)","Bash(orca repo set:*)","Bash(orca worktree list:*)","Bash(orca tab create:*)","Bash(orca terminal read:*)",
       # Orca 引擎用的子指令，逐條放：不放 Bash(orca:*)，也不放 terminal switch、orchestration gate-*／task-*、computer、browser
       "Bash(orca terminal create:*)","Bash(orca terminal send:*)","Bash(orca terminal list:*)","Bash(orca terminal wait:*)","Bash(orca terminal close:*)",
       "Bash(orca orchestration worker-start:*)","Bash(orca orchestration worker-list:*)","Bash(orca orchestration worker-stop:*)","Bash(orca orchestration ask:*)","Bash(orca orchestration reply:*)","Bash(orca orchestration check:*)","Bash(orca orchestration send:*)",
       "Bash(git show:*)","Bash(git branch:*)","Bash(git rev-parse:*)","Bash(git fetch:*)","Bash(git merge-base:*)","Bash(git merge:*)","Bash(git remote:*)","Bash(mkdir:*)",
       # rm 不放字首：形狀嚴格的普通 rm 由 hooks/opsx-grant-gate.sh 明說放行，其他寫法照 dontAsk 拒
       "Bash(chmod +x:*)","Bash(git switch:*)","Bash(bash evals/prepare-run.sh:*)",
       # git rm 帶 -r／-f 仍被 opsx-grant-gate.sh 的 RE_DELETE 當第二級 delete
       "Bash(git mv:*)","Bash(git rm:*)",
       "Bash(glab mr view:*)","Bash(glab mr list:*)","Bash(glab mr diff:*)","Bash(glab ci view:*)","Bash(glab ci status:*)","Bash(glab ci list:*)","Bash(glab ci get:*)","Bash(glab ci trace:*)","Bash(gh pr view:*)","Bash(gh pr checks:*)","Bash(gh pr list:*)"]
# merge 不在 deny：settings 的 deny 蓋得過 hook 的放行，所以 merge 交給 opsx-grant-gate.sh 的 merge_gate 單獨把關；
# 放進 allow 是為了閘門放行那一次不再跳 Claude Code 自己的權限框。
allow += ["Bash(glab mr merge:*)", "Bash(gh pr merge:*)"]
# pnpm docs:api 在沙箱外跑（使用者層 excludedCommands）：只放行主 checkout 本來就有這條 script 的 repo，
# 免得 agent 在別的 repo 自己補一條 docs:api 就能在沙箱外跑任意指令。
# 放不放行只看主 checkout；執行時 pnpm 讀的是 worktree 的 package.json，有這條 script 的 repo 擋不了 agent 改它的內容
pkg=os.path.join(os.path.dirname(sys.argv[2]),"package.json")
try:
    data=json.load(open(pkg))
except FileNotFoundError: data={}
except json.JSONDecodeError as e: raise SystemExit(f"{pkg}: 不是合法 JSON：{e}") from e
if not isinstance(data,dict): raise SystemExit(f"{pkg}: 頂層要是物件，拿到 {data!r}")
scripts=data.get("scripts",{})
if not isinstance(scripts,dict): raise SystemExit(f"{pkg}: scripts 要是物件，拿到 {scripts!r}")
if "docs:api" in scripts: allow.append("Bash(pnpm docs:api:*)")
deny=["Bash(git push --force:*)","Bash(git push -f:*)","Bash(deploy.sh:*)","Bash(sops:*)","Bash(rm -rf /:*)"]
try:
    g=tomllib.load(open(os.path.join(sd,"grants.toml"),"rb")).get("repos",{}).get(repo,{})
except FileNotFoundError: g={}
if g.get("push"): allow.append("Bash(git push:*)")
if g.get("mr"): allow+=["Bash(glab mr create:*)","Bash(glab mr update:*)","Bash(glab mr note create:*)","Bash(glab mr note list:*)","Bash(gh pr create:*)","Bash(gh pr edit:*)","Bash(glab issue note:*)","Bash(glab issue comment:*)","Bash(gh issue comment:*)"]   # gh pr comment 與 glab api 不進 allow：規則放行形狀之外的寫法（-R other/repo、merge?x=/notes/1）
if g.get("migrate"): allow+=["Bash(pnpm db:migrate:*)","Bash(pnpm --filter * run db:migrate:*)","Bash(alembic upgrade:*)"]
# pane-env/<repo>-<卡>.json：這張卡自己的測試庫 env 與多放行的指令（協調者寫，讓 pane 自己跑 tsc 與 ring3）
# state dir 是 pane 自己寫得進的地方，所以這個檔不能拿來加任意放行、改卡的身分，或換掉沙盒外 hook 跑的程式（PATH、BASH_ENV）：
# env 只收 PANE_ENV 裡的鍵，allow 只收 PANE_ALLOW 裡的
PANE_ALLOW=("Bash(pnpm tsc:*)","Bash(pnpm typecheck:*)","Bash(pnpm test:*)","Bash(pnpm vitest:*)","Bash(pytest:*)")
PANE_ENV=("TEST_DATABASE_URL","DATABASE_URL","TEST_REDIS_URL","REDIS_URL")
pe=os.path.join(sd,"pane-env",f"{repo}-{os.environ['OPSX_NAME']}.json")
try:
    extra=json.load(open(pe))
except FileNotFoundError: extra={}
except (OSError,ValueError) as e: raise SystemExit(f"pane-env 檔 {pe} 讀不了：{e}")
if not (isinstance(extra,dict) and isinstance(extra.get("env",{}),dict) and isinstance(extra.get("allow",[]),list)):
    raise SystemExit(f"pane-env 檔 {pe} 要是 {{\"env\": {{…}}, \"allow\": […]}}")
# 連線值只收本機與 _test 庫：pane 寫得進這個檔，不能拿它把測試指到正式庫。主機照 libpq 真的會連的那台算，
# 所以帳密段裡的 127.0.0.1@ 不算，query 的 host／hostaddr 與多主機寫法不收。原因只寫鍵，值裡有密碼
def pane_env_reject(k,v):
    try: u=urllib.parse.urlsplit(v); host=u.hostname
    except ValueError: return "不是網址"
    if host not in ("127.0.0.1","localhost"): return "主機不是 127.0.0.1 或 localhost"
    if {"host","hostaddr"}&{q.lower() for q in urllib.parse.parse_qs(u.query)}: return "query 另指了主機"
    if "REDIS" not in k and not u.path.lstrip("/").endswith("_test"): return "庫名不是 _test 結尾"
    return ""
for k,v in extra.get("env",{}).items():
    if k not in PANE_ENV: continue
    why=pane_env_reject(k,str(v))
    if why: print(f"pane-env 檔 {pe} 的 {k} 沒帶進 pane：{why}",file=sys.stderr)
    else: env[k]=str(v)
allow+=[a for a in extra.get("allow",[]) if a in PANE_ALLOW and a not in allow]
settings={"env":env,"permissions":{"allow":allow,"deny":deny,"additionalDirectories":dirs}}
# dontAsk 下沒列進 allowedDomains 的網域一律被沙盒拒絕。git 在沙盒內連主機；
# glab 是 Go，沙盒內驗不過 TLS 憑證（gh 撞過 x509 -26276），放沙盒外跑，能不能跑仍由 allow 與 grant hook 決定
# 卡層授權（受保護位置這張卡的 grants）准了 push／mr 也要開：准了卻連不到主機等於沒准。範圍跟 repo 層一樣只開主要 remote 一台。
# 授權是開 pane 時讀的，pane 開著時才給或撤回的卡層授權要重開 pane 才生效
card=authz.load(sd).get(f"{repo}/{os.environ['OPSX_NAME']}",{})
card_grants=card.get("grants",[])+card.get("once",[])
# 准過的 MCP 工具：repo 層值為 true 的 mcp__ 鍵加卡層 grants 的 mcp__ 值。只到 server 的名字在 allow 裡等於放行整台，所以不合格就停
# 值只收布林：手改成 "true" 或 1 時默默略過會讓人以為准了，"false" 照真假值看又會算准
for k,v in g.items():
    if k.startswith(mcpgrant.PREFIX) and not isinstance(v,bool): raise SystemExit(f"grants.toml [repos.\"{repo}\"]: MCP 鍵「{k}」的值要是 true 或 false，拿到 {v!r}")
# 代管的 pane（feature session、fan-out）herdr 名是根卡的名字，卡層授權卻記在各成員卡名下：herdr 名相同、沒停也沒放掉的成員都算這個 pane 的
name=os.environ["OPSX_NAME"]; az=authz.load(sd)
served=[k for k,v in jsonfile.load(os.path.join(sd,"dispatch.json")).items() if k.startswith(repo+"/") and v.get("mode")!="stopped" and not v.get("released_at") and (v.get("herdr_name") or k.split("/",1)[1])==name]
mcp=[k for k,v in g.items() if k.startswith(mcpgrant.PREFIX) and v is True]+[a for k in dict.fromkeys([f"{repo}/{name}",*served]) for a in az.get(k,{}).get("grants",[]) if a.startswith(mcpgrant.PREFIX)]
for t in mcp:
    if not mcpgrant.TOOL.fullmatch(t): raise SystemExit(f"{repo}/{os.environ['OPSX_NAME']}: MCP 授權「{t}」不是完整工具名 mcp__<server>__<tool>（grants.toml 或受保護位置的 grants），先改掉再派")
allow+=[t for t in dict.fromkeys(mcp) if t not in allow]
forge=bool(g.get("push") or g.get("mr")) or "push" in card_grants or "mr" in card_grants
host=remote_host(os.path.dirname(sys.argv[2])) if forge else None
# opsx mr-update 在裡面跑 glab，跟 glab mr * 同條件放沙盒外；能不能跑由 grant hook 判
if host: settings["sandbox"]={"network":{"allowedDomains":[host]},"excludedCommands":["glab mr *","glab ci *","glab issue *","opsx mr-update *"]}
safefile.write_atomic(sys.argv[1], json.dumps(settings,indent=2))
PY
}
