"""opsx coordinate 的一輪：讀 opsx collect，依序收尾已合併的卡、把有建議的 decision gate 交協調者 session 判斷、通知等人答的 gate、停等依賴的卡、重派死掉的卡、派新卡。

每個動作是一條外部指令（opsx / git / openspec）。推節點（送 /<stage>）是每張卡的 drive 的事，這裡不送。
合併永遠由人按（板上的「合併」或 forge 網頁），這裡從不呼叫 opsx merge。
規則見 openspec/specs/opsx-coordinate/spec.md。
用法：coordinate.py <state dir> [--dry]
"""
import datetime
import fcntl
import functools
import glob
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from argslost import args_lost, claude_argv  # noqa: E402
import attempts  # noqa: E402
import authz  # noqa: E402
import chain  # noqa: E402
import coordq  # noqa: E402
import dedup  # noqa: E402
import drivepid  # noqa: E402
import gaterule  # noqa: E402
import jsonfile  # noqa: E402
import late  # noqa: E402
import mechrun  # noqa: E402
import mechshape  # noqa: E402
import oneshot  # noqa: E402
import panewatch  # noqa: E402
import priority  # noqa: E402
import reap  # noqa: E402
import ring3  # noqa: E402
import rulings  # noqa: E402
import runtime  # noqa: E402
import safefile  # noqa: E402
import scenariocheck  # noqa: E402
import submit  # noqa: E402
import todo  # noqa: E402
import workplanwrite  # noqa: E402

# 討論卡：派工指示有一條含這句。開卡端寫的是「做到 propose 完成就停（留在待指派），不要 apply」，檔裡只放前半句，括號裡改了也認得
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "propose-stop-note.txt"), encoding="utf-8") as _f:
    PROPOSE_STOP = _f.read().strip()
# 協調者補的收件匣卡：派工指示是 PROPOSE_STOP 接這個記號，propose 完照記號放掉 pane
AUTOFILL_MARK = "協調者補卡"
# lead 大功能 intake 開的殼與總說明卡：inbox.md 的 ## 來源 段第一行以這句開頭。批次由 lead 照使用者的話派，coordinate 不補
INTAKE_SOURCE = re.compile(r"^## 來源[ \t]*\n(?:[ \t]*\n)*intake：總說明卡", re.M)
MAX_DISPATCH = 6
# 同時工作中的 pane 數上限預設值；<state>/max-working 可改
DEFAULT_MAX_WORKING = 8
# 可派待指派的下限預設值，低於它才從收件匣補卡；<state>/inbox-floor 可改
DEFAULT_INBOX_FLOOR = 2
# herdr 回報這些狀態就是 pane 上有 agent 在用，活著的 pane 佔派工名額，除非它的卡都在等外部（released_keys）或卡已結束（finished_panes）。
# done 是 agent 跑完一輪停下，不佔名額
LIVE_AGENT = ("working", "idle", "blocked")
# 同等級的待指派卡，站越後面越先派
NEAR_DONE = ("archive", "babysit", "pr", "review", "apply", "propose", "grill", "explore")
# apply 之前的站別（collect.sh PRE_APPLY）：派出去的卡 pane 在工作時 collect 分到進行中，其餘分到待指派
PRE_APPLY = ("explore", "grill", "propose")
# 停在空提示算死掉的站別：PRE_APPLY 的閒置歸 revive 的 relaunch（接回原 session），babysit、archive 閒著是在等 MR 或合併
EMPTY_PROMPT_STAGES = ("apply", "review", "pr")
REDISPATCH_MINUTES = gaterule.REDISPATCH_MINUTES
# 看板「等 agent 修」交回 agent 時記在 babysit-attempts 的原因
LOGIC_FIX = "邏輯表要改"
# 看板的 agent hold（collect.sh 的 AGENT_HOLDS 寫的字串）交回哪個 skill：hold → (記在 babysit-attempts 的原因, skill, 交不回時通知的去重種類)。
# 把要改的列轉成 task、重產邏輯表的是 pr；要不要重跑全套、審後改動算不算數由 babysit 6b 自己判斷（design D5）。
# 「等 agent 修」的去重種類沿用 logic-fix，升級前已經通知過的卡不會再通知一次。
HAND_BACK = {
    "等 agent 修": (LOGIC_FIX, "pr", "logic-fix"),
    "等 agent 產邏輯表": ("邏輯表沒產", "pr", "map-missing"),
    "等 agent 跑全套": ("全套沒過", "babysit", "full-suite"),
    "等 agent 判審後改動": ("審後改動沒判", "babysit", "changed-after"),
}
# dispatch 鎖被占沒開成的 install-deps 題（bin/lib/dispatch.sh write_install_gate），協調者下一輪補開
INSTALL_PENDING = "install-deps.pending"
# 等協調者的卡重派幾次仍卡住就改通知人
REVIVE_LIMIT = 2
# 同一張卡（或 session）opsx dispatch 累計失敗幾次就停派、通知人；started_at 變了（人重派過）才歸零
DISPATCH_FAIL_LIMIT = 2
# 不是 gate 的 waiting：沒有 pane 要停、沒有題要回答
NOT_GATES = ("可以合併", "report 待你決定", "等你審")
# relaunch 失敗後同一個 pane 不再試的時間；跟重派同一個節流，不會每輪對壞掉的 pane 送 Esc、/exit
RELAUNCH_MINUTES = REDISPATCH_MINUTES
# relaunch.sh 寫的是當下時間，晚於現在超過這麼久的 relaunching_at 不可能是它寫的
CLOCK_SKEW_MINUTES = 1
# pid_t 是 32 位元有號整數，os.kill 收更大的值會 OverflowError
PID_MAX = 2**31 - 1
# 真實訊息是 `Usage limit reached[ again] · …`，前面只有 Claude Code 畫的 ⎿ │ 與空白；引用、清單、diff 行都不算
USAGE_LIMIT_LINE = re.compile(r"[\s⎿│]*(?:Usage limit reached(?: again)?|You['’]ve hit your weekly limit)\s*·")
# 換帳號或按 esc 之後 Claude Code 不再自己續跑，停在這行等人送話。跟上限訊息一樣只容許 Claude Code 畫的空白、⎿、│ 在前面
AUTO_CONTINUE_LINE = re.compile(r"[\s⎿│]*Automatic continue stopped")
# 停住訊息帶這段時是登入換了，要開新 session，送「繼續」接不回來
LOGIN_CHANGED = "login changed"
USAGE_LIMIT_STALE_MINUTES = 30
# 一般用量上限的時窗：過期通知的起算點不晚於進入暫停後這麼久
USAGE_LIMIT_WINDOW_HOURS = 5
# 放掉的 pane 前景只剩這些 shell 才算沒人在用（login shell 的 argv0 前面帶 -）
SHELLS = ("zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh")
# 每輪讀 pane 畫面的行數：輸入框下方的 agent 樹可能很長，停住訊息在它上面
SCREEN_LINES = 30
# 用量上限只認輸入框上方最後這幾行內容
USAGE_LIMIT_LINES = 10
USAGE_LIMIT_WARNING = "grace allowance"   # 「還有一小段寬限」是警告，agent 還在跑，不算停下
USAGE_LIMIT_RESET = re.compile(r"(?:limit resets|continuing automatically at)\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)", re.IGNORECASE)
# 週上限的重置時刻帶月日：resets Nov 21 at 11pm
USAGE_LIMIT_RESET_DATED = re.compile(r"resets\s+([A-Za-z]{3})\s+(\d{1,2})\s+at\s+(\d{1,2})(?::(\d{2}))?\s*([ap]m)", re.IGNORECASE)
MONTHS = ("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec")
# 合併後交給卡自己的 /archive（它標 workplan merged、叫 opsx chain）；過了這麼久還沒歸檔就要人看
ARCHIVE_GRACE_MINUTES = 30
# 主 checkout 跟不上 main 時，只有這個原因有改動可看；通知與看板 banner 只對它提示 git status
MAIN_BLOCKED = "沒 commit 的改動擋住 pull"
MAIN_PULL_TIMEOUT = int(os.environ.get("OPSX_MAIN_PULL_TIMEOUT", "60"))
# 收尾前 scenario 比對開的題：少了 scenario 的題 id 是這個前綴加上少掉清單的摘要（清單變了算新的一題），讀不了規格的題只有一個
SCENARIO_DROP_GATE = "scenario-drop-"
SCENARIO_FAILED_GATE = "scenario-check-failed"
SCENARIO_NAME_GATE = "scenario-name-"
SCENARIO_SUBS_GATE = scenariocheck.SUBS_GATE
# 少 scenario 的題答這個選項才照樣歸檔；答別的、delta 還是少，就不歸檔
SCENARIO_DROP_OK = "刻意拿掉：照樣歸檔"
SCENARIO_SUBS_OK = scenariocheck.SUBS_OK
# 比對沒跑成的題答這個選項，就等人自己收尾，不再開下一輪
SCENARIO_SELF_ARCHIVE = "自己跑 /opsx-workflow:archive"
# 跟 stage.sh 的背景工作、背景 subagent 上限一樣：Stop hook 只在 Stop 時算，agent 閒著就沒人算
STALE_WAIT_SECONDS = 7200
STALE_WAIT_REASONS = ("等背景工作", "等背景 subagent")
# 等待中的卡最後動靜超過這麼久（不含）就推協調者
WAITING_QUIET_MINUTES = 30
# 輸入框上方還在跑的 subagent。下方狀態列的「← N agents」是殘留，不算
# 認 still running／running in the background，或行首（略過縮排與 ⏺ 這類符號）是 subagent 列「<名字>(說明) 數字」：Explore(…) 2。
# 單一個 running 或沒有 (說明) 的「字 數字」會認到 `⎿  Running…`、`Read 3 files` 這類一般 tool 輸出
RUNNING_AGENT = re.compile(r"still running|running in the background|^\W*[A-Za-z][\w-]*\([^)]*\) \d", re.IGNORECASE)
# 協調者 session 在 herdr 裡的 agent 名；hooks 與 common.sh 的 COORDINATOR_AGENT 是同一個名字
COORDINATOR = "opsx-coordinator"
# _notified 的值帶這個前綴，表示只送到桌面、協調者還沒收到：協調者回來那輪要補送
DESKTOP_ONLY = "desktop "
AGENT_NAME = chain.AGENT_NAME
# answer.sh --by coordinator 寫進 decisions.tsv 的文字開頭；可以合併通知的代決清單只認這種列
PROXY_PREFIX = "自動採用："
# coordinate 以前照建議機械代答時寫的開頭與結尾，舊卡的 decisions.tsv 還留著這種列；代決清單只列建議本身。
# 協調者 session 判斷後答的「協調者判斷：…依據：…」整段保留
PROXY_HEADS_OLD = ("協調者代決，照建議：", "照建議：")
PROXY_TAIL_OLD = "（套用 ponytail 原則：最小改動、不加沒人要的東西）"
# lead 依 openspec/rules.md 或照使用者先前的裁示答 gate 的答案開頭（lead 職責 2）
RULE_HEADS = ("依使用者既定規則：", "依使用者裁示：")
# 協調者在 pane 回 AskUserQuestion 後用 opsx log 記的列：誰欄是 coordinator，文字是「<題目> → 協調者判斷：<選擇>。依據：…」（lead 職責 2）
PANE_WHO = "coordinator"
PANE_MARK = " → 協調者判斷："
REBASIS_HEAD = "補依據 "
# 代決清單每項附的題目長度
PROXY_QUESTION_CHARS = 60
# gates.md 一題裡的欄位行（問題:、選項:、建議: …）：題目的接續行到這種行為止
FIELD_LINE = re.compile(r"^[^\s:：]+:")
# gaterule.decide 回「留給人」時，各理由代碼寫進 log 的那行與通知標題後半
GATE_HUMAN = {
    "stuck": ("?? %(key)s gate %(gate)s 是 drive 或 Stop hook 卡住時寫的，建議欄是給人看的提示，不代答：%(q100)s", "卡住了，要你看"),
    "run": ("?? %(key)s gate %(gate)s 要人在終端機跑指令再貼結果，不代答：%(rec100)s", "要你在終端機跑指令"),
    "merge-grant": ("?? %(key)s gate %(gate)s 要合併授權，不代答：合併由人在板上按", "要合併授權"),
    "type": ("?? %(key)s gate %(gate)s 的 type 沒寫或不在 approval | decision，不代答，要人看：%(q100)s", "的 type 不明"),
    "merge": ("?? %(key)s gate %(gate)s 是合併類決定題，不代答：%(q100)s → %(pick60)s", "是合併的決定"),
    "level3": ("?? %(key)s gate %(gate)s 是部署／CI／secrets、花錢或對外的決定，不代答：%(q100)s → %(pick60)s", "是部署／CI／secrets、花錢或對外的決定"),
    "no-pick": ("?? %(key)s gate %(gate)s 沒有選項也沒有建議，要人看：%(q120)s", "沒有選項也沒有建議"),
    "no-rec": ("?? %(key)s gate %(gate)s 有選項沒有建議，要你選：%(q100)s → %(opts60)s", "有選項沒有建議，要你選"),
    "hands": ("?? %(key)s gate %(gate)s 要人動手，不代答：%(q100)s → %(pick60)s", "要你動手"),
    "approval": ("?? %(key)s gate %(gate)s 要授權，不代答：%(q100)s", "要你授權"),
    "dispatch": ("?? %(key)s gate %(gate)s 是拆卡後的派卡題，不代答，由你在看板派或照派工上限派：%(q100)s", "是派卡題，要你決定派不派"),
    "interactive": ("?? %(key)s gate %(gate)s 是互動模式的卡的決定，不代答：%(q100)s → %(pick60)s", "是互動模式的決定，要你選"),
    "forwarded": ("?? %(key)s gate %(gate)s 是協調者判斷後轉給你的純產品偏好題：%(q100)s → %(pick60)s", "協調者轉給你，要你選"),
    # gaterule.decide 回「協調者代跑」或「協調者判斷」：不記 ??，這題不用人看；通知照樣先送協調者 session
    "coordinator-run": ("-- %(key)s gate %(gate)s 交協調者代跑，coordinate 不跑也不答：%(rec100)s", "要協調者代跑"),
    "coordinator-judge": ("-- %(key)s gate %(gate)s 交協調者判斷，coordinate 不答：%(q100)s", "要協調者判斷"),
}


class CoordinateError(Exception):
    """這一輪讀不到該讀的狀態：寫 log、非 0 結束，不對任何卡動手。"""


class DispatchFieldError(Exception):
    """dispatch.json 某個條目的欄位格式不合：只停那一張卡，記 ?? 並通知，這輪其他卡照跑。"""

    def __init__(self, key, field, value, reason):
        super().__init__("dispatch.json 條目 %s 的 %s=%s：%s" % (key, field, json.dumps(value, ensure_ascii=False), reason))
        self.key, self.field, self.value = key, field, value


class Round:
    def __init__(self, state, dry):
        self.state = state
        self.dry = dry
        self.log_path = os.path.join(state, "coordinator.log")
        self.memo_path = os.path.join(state, "coordinator-memo.json")
        self.now = datetime.datetime.now().astimezone()
        self.memo = None
        self.dispatch_file = None
        self.agents = None
        self.plans = {}
        self.levels = {}
        self.level_errors = {}
        self.orders = {}
        self.redispatched_now = set()
        self.drove_now = set()
        # 這輪已經看過、或已經動過（叫醒、重派）的 pane 根條目：check_args 不再看
        self.args_checked = set()
        self.stages = {}
        self.woken_cards = set()
        self.max_working = None
        self.inbox_floor = None
        # dispatch_new 這輪派成功的卡 key：補卡算可派存量時扣掉
        self.dispatched_now = set()
        # 這輪派失敗的卡 key：這輪開始時它可派，補卡時照算進存量
        self.failed_now = set()
        # 這輪開始時佔名額的 pane（live_panes），與這輪成功新開的 pane 數（新派、開 session、重開死掉的 pane）
        self.busy_panes = set()
        # collect 判成 session-done 孤兒的 session 條目 key（<repo>/@<feature>）
        self.session_done = set()
        # 這輪叫醒的 pane（woke）。busy_panes 也含所有活著的 idle pane，判「剛叫醒、別當死掉」只能看這個
        self.woken = set()
        self.opened = 0
        # 這輪補起的 drive 數，dispatch_new 從這裡接著數每輪派數
        self.drives_started = 0
        self.worktrees = {}
        # (top, feature) 對到 session 這輪會接的 PR 分支（session_takes）
        self.takes = {}
        self.coordinator_up = None
        # 長駐協調者這輪的 herdr agent_status；不在是 None，讀不懂是 "unknown"（remember_coordinator 填）
        self.coordinator_status = None
        # 這輪畫面停在 Automatic continue stopped 的卡，一個 pane 一張（usage_limit_seen 讀畫面時收集）
        self.auto_stopped = []
        # 這輪讀過畫面的 pane 與它的分類（classify_screen）；working、unknown 的不讀，不在這裡
        self.screens = {}
        # 這輪畫面上輸入框上方有在跑的 agent 的 pane（同一次讀取）
        self.agents_running = set()
        # 用量上限這輪剛恢復時，暫停期間顯示過上限的 pane
        self.limit_over = set()
        # 這輪每次送協調者 channel 的 (結果, 原因)（coordq.channel）：watch_reachability 由它判斷送不送得到
        self.channel_results = []
        # 這輪頻道收下的事件的回執碼；下一輪起在回執檔找它們
        self.channel_tokens = []
        # 這輪頻道收下的回執碼對應的 _notified 鍵：斷線期間收下、沒回執的，恢復時清掉讓它重送（D26）
        self.channel_keys = {}
        # 這輪 run_mechanical 自己會跑的 (卡, gate)：重開協調者也不處理，不算進斷線件數（D25）
        self.mech_handled = set()
        # 這輪 coordinate 要交給使用者的 ring3 題：值是空字串表示交出去了，非空是 gates.md 改不了的原因（gate_human 照它通知）
        self.ring3_out = {}
        self.coordinator_session = None
        self.coordinator_pane = None

    def log(self, msg):
        line = "%s %s" % (self.now.strftime("%Y-%m-%d %H:%M:%S"), msg)
        print(line)
        with safefile.open_append(self.log_path) as f:
            f.write(line + "\n")

    def run(self, args, cwd=None, env=None, timeout=None):
        try:
            p = subprocess.run(args, cwd=cwd, capture_output=True, text=True, env=env, timeout=timeout)
        except subprocess.TimeoutExpired:
            return 124, "", "%d 秒沒結束，已中止" % timeout
        return p.returncode, p.stdout.strip(), p.stderr.strip()

    def process_info(self, pane):
        # process-info 是 herdr 專屬，不經 runtime（runtime-module D3）；argv 只寫在這一處
        return self.run(["herdr", "pane", "process-info", "--pane", pane])

    def act(self, args, cwd=None, env=None, timeout=None):
        if self.dry:
            self.log("DRY " + " ".join(args))
            return 0, "", ""
        rc, out, err = self.run(args, cwd, env, timeout)
        tail = (err or out).replace("\n", " ")[:200]
        self.log(("ok   " if rc == 0 else "rc%-2d " % rc) + " ".join(args)[:160] + (" → " + tail if tail else ""))
        return rc, out, err

    def load(self):
        self.max_working = read_max_working(os.path.join(self.state, "max-working"))
        self.inbox_floor = read_inbox_floor(os.path.join(self.state, "inbox-floor"))
        rc, out, err = self.run(["opsx", "collect"])
        if rc != 0:
            raise CoordinateError("opsx collect 失敗（rc %d）：%s" % (rc, err[:300]))
        try:
            data = json.loads(out)
        except json.JSONDecodeError as e:
            raise CoordinateError("opsx collect 的輸出不是 JSON：%s" % e) from e
        herdr = [e["message"] for e in data["errors"] if e["source"] == "herdr"]
        if herdr:
            raise CoordinateError("herdr 讀不到，agent 狀態不可得，這輪不動：%s" % "；".join(herdr))
        rc, out, err = self.run(runtime.list_agents())
        if rc != 0:
            raise CoordinateError("herdr agent list 失敗（rc %d），數不出名額：%s" % (rc, err[:300]))
        self.agents = parse_agents(out)
        self.memo = read_json(self.memo_path, "coordinator memo")
        for k in ("_parked", "_redispatched", "_redispatch_failed", "_dispatch_fails", "_fail_start", "_mr_unknown", "_notified", "_relaunched", "_continued", "_stuck", "_revived", "_drove", "_empty_prompt", "_archive_sent"):
            self.memo.setdefault(k, {})   # 沒有這個 key 就是還沒記過任何一張
        self.dispatch_file = read_json(os.path.join(self.state, "dispatch.json"), "dispatch.json")
        check_dispatch_entries(self.dispatch_file)
        self.stages = {card_key(c): c["stage"] for c in data["cards"]}
        return data

    def save(self):
        if self.dry:
            return
        safefile.write_atomic(self.memo_path, json.dumps(self.memo, ensure_ascii=False, indent=1))

    def workplan(self, top):
        if top not in self.plans:
            self.plans[top] = read_prs(os.path.join(top, "openspec", "workplan.yaml"))
        return self.plans[top]

    def repo_levels(self, top):
        """priority.levels(top)，每輪每個 repo 算一次。workplan 的 milestone 欄位不合格時是空 dict，每張卡都當成算不出來。"""
        if top not in self.levels and top not in self.level_errors:
            try:
                self.levels[top] = priority.levels(top)
            except priority.PriorityError as e:
                self.level_errors[top] = str(e)
        return self.levels.get(top, {})

    def level(self, top, slug):
        """卡的 {level, reason, overridden}，算不出來是 {error}。workplan 的 milestone 欄位不合格時那個 repo 每張卡都是 error。"""
        self.repo_levels(top)
        if top in self.level_errors:
            return {"error": self.level_errors[top]}
        if slug not in self.levels[top]:
            return {"error": "%s 不在 openspec/changes 也不在 workplan" % slug}
        return self.levels[top][slug]

    def rank(self, c, top):
        """派工順序：(等級, 站別, 不在 workplan, milestone 位置, workplan 位置)；算不出等級的排最後，反正不派。
        站別越接近完成越前面，不在 NEAR_DONE 裡的站（split、done）排在所有站之後。"""
        got = self.level(top, c["slug"])
        lv = priority.LEVELS.index(got["level"]) if "level" in got else len(priority.LEVELS)
        st = NEAR_DONE.index(c["stage"]) if c["stage"] in NEAR_DONE else len(NEAR_DONE)
        if top not in self.orders:
            self.orders[top] = plan_order(os.path.join(top, "openspec", "workplan.yaml"))
        pos = self.orders[top].get(c["slug"])
        return (lv, st, 1, 0, 0) if pos is None else (lv, st, 0) + pos

    def nobody_archiving(self, c, late_failed):
        """已合併但 agent 還在：歸檔、標 workplan、叫 chain 都是它自己 /opsx-workflow:archive 的事，這裡不搶。
        late_failed：這一輪 opsx late 沒過。它剛開的 gate 不在 collect 當時的 open_gates 裡，所以另外帶進來，不送 archive。
        過了寬限 agent 還 idle 或 done（done 是跑完一輪、pane 還沒人看過），代表沒人會送 /opsx-workflow:archive（例如人在網頁上合併、drive 早就結束），回傳 True 由這裡收尾。"""
        key = card_key(c)
        ago = self.now - datetime.datetime.fromisoformat(c["mr"]["merged_at"])
        minutes = ago.total_seconds() // 60
        if ago <= datetime.timedelta(minutes=ARCHIVE_GRACE_MINUTES):
            if not late_failed:
                self.send_archive(c)
            self.log("⏳ %s 已合併，等它自己 /opsx-workflow:archive" % key)
            return False
        # idle、done 也可能是在等人回 gate，或互動模式的人暫時離開：那兩種不收，收了等於替人答 gate、關掉人的 session
        waiting_human = c["open_gates"] or self.dispatch_file[key].get("mode") == "interactive"
        if c["agent_status"] in ("idle", "done") and not waiting_human:
            self.log("-- %s 合併 %d 分鐘了 agent 還 %s，沒人會 /opsx-workflow:archive，這裡收尾" % (key, minutes, c["agent_status"]))
            return True
        self.log("?? %s 合併 %d 分鐘了還沒歸檔，agent 是 %s，要人看它卡在哪" % (key, minutes, c["agent_status"]))
        # 只寫 log 等於沒交給人：每次合併通知一次。過了寬限還 working 也不正常，一樣送；blocked 另有 pane-watch 通知
        if c["agent_status"] in ("idle", "done", "working"):
            if c["agent_status"] == "working":
                why = "agent 是 working"
            elif c["open_gates"]:
                why = "卡上有 open gate"
            else:
                why = "dispatch 的 mode 是 interactive"
            self.notify(c, "merged-waiting", c["mr"]["merged_at"], "合併後等人收尾",
                        "%s 合併 %d 分鐘了還沒歸檔：%s，agent 是 %s，不會自己收尾" % (key, minutes, why, c["agent_status"]))
        return False

    def send_archive(self, c):
        """寬限內每次合併送一次 /opsx-workflow:archive <slug>，只送給 agent idle 或 done、沒有 open gate、合併後沒停在等背景工作的單卡 pane。
        session 成員與 fan-out 子卡的 pane 是共用的，送沒帶前綴的字會讓那個 pane 在別張卡的分支上歸檔，所以不送。
        _archive_sent 記 merged_at，重新合併（merged_at 不同）算新的一次；送失敗不記，下一輪再送。"""
        key = card_key(c)
        if c["agent_status"] not in ("idle", "done") or c["open_gates"] or not revivable(self.dispatch_file[key]):
            return
        s = c["stopped"]
        if (s and s["reason"].startswith(STALE_WAIT_REASONS)
                and datetime.datetime.fromisoformat(s["at"]) >= datetime.datetime.fromisoformat(c["mr"]["merged_at"])):
            return
        if self.memo["_archive_sent"].get(key) == c["mr"]["merged_at"]:
            return
        text = "/opsx-workflow:archive %s" % c["slug"]
        path = os.path.join(self.state, "dispatch.json")
        rc, out, err = self.act(runtime.prompt(text, "nowait", card=key, dispatch=path))
        if rc != 0:
            self.log("?? %s 已合併，送 /opsx-workflow:archive 失敗：%s" % (key, (err or out)[:200]))
            return
        self.memo["_archive_sent"][key] = c["mr"]["merged_at"]
        self.woke(self.dispatch_file[key].get("pane"))
        self.log("ok   %s 已合併、agent %s，送了 %s" % (key, c["agent_status"], text))
        if not self.dry:
            self.confirm_sent(key, text)

    def no_late_commits(self, top, c):
        """合併後分支沒有多出的 commit（或多出的已經有人答了 gate）才回 True，卡才收尾；收尾會刪分支，多出的 commit 本機就沒了。
        多出 commit 時 opsx late 已在卡上開 gate，這裡通知一次；查不出來不通知（不是人能處理的事件），下一輪再查。"""
        key = card_key(c)
        rc, out, err = self.act(["opsx", "late", c["slug"], "--repo", top, "--open-gate"])
        if rc == 0:
            return True
        if rc == 3:
            # gates.md 的鎖被占，late gate 還沒開：通知留到題真的開了那輪（通知鍵是 sha，送過就不再送）
            self.log("?? %s 合併後分支多了 commit，late gate 這輪沒開，下一輪再開：%s" % (key, one_line(err or out)[:200]))
            return False
        m = re.match(r"late (\d+) (\w+) ", out + " ") if rc == 1 else None
        if rc == 1 and m:
            n, sha = m.groups()
            self.log("?? %s 合併後分支又多了 %s 個 commit，不收尾；卡上有 gate late-%s" % (key, n, sha))
            self.notify(c, "late", sha, "合併後分支又多了 %s 個 commit" % n, "看板：%s 的 gate late-%s" % (c["slug"], sha))
        else:
            self.log("?? %s opsx late 查不出來（rc %d），不收尾：%s" % (key, rc, (err or out).replace("\n", " ")[:200]))
        return False

    def clean_up(self, top, merged):
        """agent 已經不在的已合併卡：代做 /opsx-workflow:archive 的事。回傳收尾成功的卡。主 checkout 跟上 main 是每輪的 update_main，不在這裡。"""
        done = [c for c in merged if self.archive_card(top, c)]
        self.act(["git", "-C", top, "worktree", "prune"])
        return done

    def primary_remote(self, top):
        """跟 bin/lib/common.sh 的 primary_remote 同一條規則：repo 有 gitlab 遠端就是 gitlab，否則 origin。"""
        rc, out, _ = self.run(["git", "-C", top, "remote"])
        return "gitlab" if rc == 0 and "gitlab" in out.split("\n") else "origin"

    def behind_main(self, top, remote):
        """主 checkout 的 HEAD 落後本機 <remote>/main 幾個 commit，回 (落後數, None)；讀不到回 (None, 錯誤訊息)。只讀本機 ref，不 fetch。"""
        rc, out, err = self.run(["git", "-C", top, "rev-list", "--count", "HEAD..%s/main" % remote])
        if rc != 0 or not out.isdigit():
            return None, (err or out)[:200]
        return int(out), None

    def update_main(self, repo, top):
        """每輪每個 repo 一次：主 checkout 在 main 而且落後主遠端的 main 才 pull --ff-only，有沒 commit 的改動也照樣試。
        ff-only 會不會蓋掉改動交給 git 判斷，它碰到會被蓋掉的檔就拒絕、什麼都不動。主 checkout 是別的 session 共用的，絕不 checkout、stash、reset。"""
        rc, branch, err = self.run(["git", "-C", top, "rev-parse", "--abbrev-ref", "HEAD"])
        remote = self.primary_remote(top)
        if rc != 0:
            self.log("?? %s 讀不到主 checkout 的狀態，不 pull：%s" % (top, err[:200]))
            return
        if self.run(["git", "-C", top, "rev-parse", "-q", "--verify", "refs/remotes/%s/main" % remote])[0] != 0:
            # 預設分支不是 main、或只在本機的 repo 沒有可比的對象，不算落後；每輪記 ?? 只會淹掉真的錯誤
            self.log("-- %s 沒有 %s/main，不比落後" % (top, remote))
            self.mark_main_stale(repo, top, remote, 0, "", [], announce=False)
            return
        behind, why = self.behind_main(top, remote)
        if behind is None:
            self.log("?? %s 讀不到主 checkout 的狀態，不 pull：%s" % (top, why))
            return
        if branch != "main":
            # 主 checkout 在別的分支是有人故意切的，協調者動不了它：只記 log，不留落後狀態、不送恢復通知，
            # 落後 0 也一樣，本機 main 可能還是舊的
            self.log("-- %s 主 checkout 在 %s，落後 %s/main %d 個 commit，不 pull" % (top, branch, remote, behind))
            self.mark_main_stale(repo, top, remote, 0, "", [], announce=False)
            return
        reason, files = "", []
        if behind:
            # --no-autostash：使用者設了 merge.autoStash 時 git 會先 stash 主 checkout 的改動，套回衝突還回 0。
            # LC_ALL=C：下面靠 git 的英文訊息判斷「改動擋住 pull」，中文 locale 會翻譯掉。
            # 被擋時每輪都會再連一次遠端：GIT_TERMINAL_PROMPT=0 與時限讓要帳密或連不上的遠端不卡住整輪
            rc, _, err = self.act(["git", "-C", top, "pull", "-q", "--ff-only", "--no-autostash", remote, "main"],
                                  env={**os.environ, "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0"}, timeout=MAIN_PULL_TIMEOUT)
            if self.dry:
                return
            if rc == 0:
                behind, why = self.behind_main(top, remote)
                if behind is None:
                    self.log("?? %s pull 之後數不出落後數：%s" % (top, why))
                    return
                reason = "pull --ff-only 之後還落後"
            elif "would be overwritten by merge:" in err:
                reason, files = MAIN_BLOCKED, blocked_files(err)
            else:
                # 分岔時 git 先印好幾行 hint: 才印 fatal:，原因要的是錯誤那行
                lines = err.split("\n")
                first = next((l for l in lines if l.startswith(("fatal:", "error:"))), lines[0])
                reason = "pull --ff-only 失敗：%s" % first[:200]
        self.mark_main_stale(repo, top, remote, behind, reason, files)

    def mark_main_stale(self, repo, top, remote, behind, reason, files, announce=True):
        """<state>/main-stale/<repo>.json 在就是這個 repo 的主 checkout 正在落後，沒落後時刪掉（announce 才送恢復通知）。
        since 沿用舊檔的，同一段落後的通知鍵才不變、只送一次。dry 不寫檔也不通知。"""
        path = os.path.join(self.state, "main-stale", repo + ".json")
        try:
            with open(path, encoding="utf-8") as f:
                old = json.load(f)
        except FileNotFoundError:
            old = None
        except (OSError, ValueError):
            old = {}
        if old is not None and not isinstance(old, dict):
            old = {}
        if not behind:
            if old is None or self.dry:
                return
            # 恢復通知送出了才刪：先刪的話，這次沒送出就再也不會送
            if announce and not self.send_notification("%s/main-fresh/%s" % (repo, old.get("since")),
                                                       "[%s] 主 checkout 跟上 main" % repo, "%s 已跟上 %s/main" % (top, remote)):
                return
            os.remove(path)
            if announce:
                self.log("ok   %s 主 checkout 跟上 %s/main 了" % (top, remote))
            return
        self.log("?? %s 主 checkout 落後 %s/main %d 個 commit：%s%s" % (top, remote, behind, reason, "（%s）" % "、".join(files) if files else ""))
        if self.dry:
            return
        since = old.get("since") if old and old.get("since") else self.now.isoformat(timespec="seconds")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        safefile.write_atomic(path, json.dumps({"behind": behind, "reason": reason, "files": files, "since": since}, ensure_ascii=False))
        self.send_notification("%s/main-stale/%s" % (repo, since), "[%s] 主 checkout 落後 main" % repo,
                               "落後 %d 個 commit：%s%s%s"
                               % (behind, reason, "（%s）" % "、".join(files) if files else "",
                                  "。看哪些改動擋住：git -C %s status" % top if reason == MAIN_BLOCKED else ""))

    def unpushed(self, top, branch, head_sha=None):
        """本機分支上有只存在本機的 commit，或查不出來，回一句說明；沒有回 None。刪分支前叫它：-D 之後那些 commit 就沒了。
        排除 head_sha（MR 合併當下的分支 head）以前的 commit 與所有 remote ref 上的 commit；
        關 session 的路徑沒有 head_sha，只排除 remote ref（remote 分支被 forge 刪掉時會保守地留著分支）。"""
        args = ["git", "-C", top, "rev-list", "--count", "refs/heads/" + branch, "--not"]
        if head_sha:
            args.append(head_sha)
        rc, out, err = self.run(args + ["--remotes"])
        if rc != 0:
            return "查不出有沒有未推的 commit：%s" % err[:200]
        if not out.isdigit():
            return "rev-list --count 的輸出不是整數：%r" % out[:200]
        if int(out) != 0:
            return "有 %s 個只在本機的 commit" % out
        return None

    def archive_card(self, top, c):
        key = card_key(c)
        entry = self.dispatch_file.get(key)
        if not self.scenarios_kept(top, c):
            return False
        self.log("++ %s 已在 forge 合併、agent 不在，收尾" % key)
        session_key = "%s/@%s" % (c["repo"], entry["feature"]) if entry and entry.get("feature") else None
        if session_key in self.dispatch_file:
            return self.archive_member(top, c, entry, session_key)
        shared = self.session_siblings(key, top)
        # 單卡派的卡屬於 session 代管的 feature、session 還活著：依賴它的下一個主 change 要叫醒。
        # chain.children 從磁碟讀這張的條目，opsx stop 標 stopped 之前叫醒，不然它會當成人停的而不接
        owner = self.session_feature_of(top, c["repo"], c["slug"])
        session = self.dispatch_file.get("%s/@%s" % (c["repo"], owner)) if owner and not shared else None
        wake_session = bool(session) and chain.session_alive(session)
        stop = entry and entry.get("mode") != "stopped" and not shared
        if stop and not wake_session:
            self.act(["opsx", "stop", c["slug"], "--repo", top, "--by", "coordinate"])
        if not self.mark_merged(top, c["slug"]):
            return False
        rc, _, err = self.act(["openspec", "archive", c["slug"], "-y"], cwd=top)
        if rc != 0:
            self.log("?? %s openspec archive 失敗：%s" % (key, err[:200]))
            return False
        if wake_session:
            self.wake(top, c, owner, session)
            if stop:
                self.act(["opsx", "stop", c["slug"], "--repo", top, "--by", "coordinate"])
        if shared:
            # pane 與 worktree 是同 feature 的 session 共用的，它還在做 shared 這幾張：不送 opsx stop（會打到 session），
            # 只把這張的條目標 stopped，之後算「session 還有誰活著」、開新 session 撞名檢查才不會把它算進去
            self.log("-- %s 的 session %s 還在做 %s，不 stop pane、不移除 worktree，只標條目 stopped" % (key, entry["feature"], "、".join(shared)))
            entry["mode"] = "stopped"
            if self.dry:
                self.log("DRY dispatch.json %s 標 stopped" % key)
            else:
                jsonfile.update(os.path.join(self.state, "dispatch.json"), functools.partial(mark_stopped, key=key, at=self.now.isoformat(timespec="seconds")))
                authz.stop_mode(self.state, key)
            return True
        # 沒記 worktree 的是早期派的卡，當時 worktree 一律開在這裡
        wt = entry["worktree"] if entry and entry.get("worktree") else os.path.join(top, ".claude", "worktrees", c["slug"])
        if entry and entry.get("branch"):
            why = self.unpushed(top, entry["branch"], c["mr"]["head_sha"])
            if why:
                self.log("?? %s 分支 %s %s，分支與 worktree 都不刪，留給人" % (key, entry["branch"], why))
                return True
        if os.path.isdir(wt):
            # 不 --force：worktree 裡有沒 commit 的東西就刪不掉，留給人
            rc, _, err = self.act(["git", "-C", top, "worktree", "remove", wt])
            if rc != 0:
                self.log("?? %s worktree %s 刪不掉，分支也不刪：%s" % (key, wt, err[:200]))
                return True
        if not entry or not entry.get("branch"):
            self.log("?? %s dispatch.json 沒記分支，分支沒刪" % key)
            return True
        rc, _, err = self.act(["git", "-C", top, "branch", "-D", entry["branch"]])
        if rc != 0:
            self.log("?? %s 分支 %s 刪不掉：%s" % (key, entry["branch"], err[:200]))
        return True

    def scenarios_kept(self, top, c):
        """歸檔前比對 delta spec（scenariocheck，跟 opsx scenario-check 同一份）：回 True 才歸檔。
        `openspec archive -y` 會用 MODIFIED 整條換掉主規格的 requirement，delta 沒寫的 scenario 就靜默消失，所以少了就停下交人。
        讀不了規格也停：比對沒跑成等於不知道會不會掉。"""
        key = card_key(c)
        gates_path = os.path.join(top, "openspec", "changes", c["slug"], "gates.md")
        try:
            unsynced = scenariocheck.unsynced(top, c["slug"])
            lines, unmatched = scenariocheck.check(top, c["slug"])
        except scenariocheck.Unreadable as e:
            self.log("?? %s scenario 比對沒跑成，不歸檔：%s" % (key, e))
            gate_id, status = self.scenario_gate_round(gates_path, SCENARIO_FAILED_GATE, SCENARIO_SELF_ARCHIVE)
            if status == "ok":
                # 人選了自己收尾：不再開下一輪、不通知，只留 log
                self.log("-- %s gate %s 答了自己跑 /opsx-workflow:archive，等人收尾，不再開題" % (key, gate_id))
                return False
            self.open_scenario_gate(c, top, gate_id, "歸檔前比對 delta spec 與主規格的 scenario 沒跑成，這張卡要怎麼收？",
                                    "比對沒跑成：%s" % e, "修好規格檔後回這題，協調者下一輪重新比對 | %s %s 收尾" % (SCENARIO_SELF_ARCHIVE, c["slug"]))
            return False
        synced = self.subs_synced(c, top, gates_path, unsynced)
        named = self.names_matched(c, top, gates_path, unmatched) and synced
        if not lines:
            return named
        gate_id, status = self.scenario_gate_round(gates_path, SCENARIO_DROP_GATE + hashlib.sha1("\n".join(lines).encode("utf-8")).hexdigest()[:8], SCENARIO_DROP_OK)
        if status == "ok":
            self.log("-- %s delta 少了 scenario，gate %s 答了刻意拿掉：%s" % (key, gate_id, "；".join(lines)))
            return named
        self.log("?? %s delta 少了 scenario，不歸檔：%s" % (key, "；".join(lines)))
        if status is None and self.supersede_scenario_gates(gates_path, gate_id, SCENARIO_DROP_GATE):
            self.open_scenario_gate(c, top, gate_id, "已合併的 %s 歸檔時，delta spec 的 MODIFIED 會整條換掉主規格的 requirement，下面這些 scenario 會從主規格消失，要怎麼處理？" % c["slug"],
                                    "；".join(lines), "已把少的 scenario 補回 delta，照常歸檔 | " + SCENARIO_DROP_OK)
        return False

    def names_matched(self, c, top, gates_path, unmatched):
        """delta 的 MODIFIED 需求在主規格找不到同名的（多半是改名沒寫 RENAMED）：跟少掉的情境分開，另開「需求名稱對不上」一題。
        回 True 才算這部分可以歸檔；清單一變換新題號，答過、清單沒變卻還對不上就開下一輪；答自己跑 archive 的不再開。"""
        if not unmatched:
            return True
        key = card_key(c)
        base = SCENARIO_NAME_GATE + hashlib.sha1("\n".join(unmatched).encode("utf-8")).hexdigest()[:8]
        gate_id, status = self.scenario_gate_round(gates_path, base, SCENARIO_SELF_ARCHIVE)
        if status == "ok":
            self.log("-- %s gate %s 答了自己跑 /opsx-workflow:archive，等人收尾，不再開題" % (key, gate_id))
            return False
        self.log("?? %s 需求名稱對不上，不歸檔：%s" % (key, "；".join(unmatched)))
        if status is None:
            self.open_scenario_gate(c, top, gate_id, "已合併的 %s 歸檔前，delta spec 的 MODIFIED 需求在主規格找不到同名的（需求名稱對不上，多半是改名沒寫 RENAMED），這幾條沒比 scenario，要怎麼處理？" % c["slug"],
                                    "；".join(unmatched), "已在 delta 補 RENAMED 或改回主規格的名字，協調者下一輪重新比對 | %s %s 收尾" % (SCENARIO_SELF_ARCHIVE, c["slug"]))
        return False

    def subs_synced(self, c, top, gates_path, unsynced):
        """子殼 spec 有需求或 scenario 沒抄進主殼 specs/：openspec archive 只同步主殼，沒抄的進不了主規格，另開一題。
        問題跟少 scenario 那題不同（不是 MODIFIED 換掉），所以不共用那題。回 True 才算這部分可以歸檔。"""
        if not unsynced:
            return True
        key = card_key(c)
        # opsx check 用同一個 id 認刻意不收的答案，id 只能從 scenariocheck 來
        base = scenariocheck.subs_gate(unsynced)
        gate_id, status = self.scenario_gate_round(gates_path, base, SCENARIO_SUBS_OK)
        if status == "ok":
            self.log("-- %s 子殼沒抄進主殼，gate %s 答了刻意不收：%s" % (key, gate_id, "；".join(unsynced)))
            return True
        self.log("?? %s 子殼沒抄進主殼，不歸檔：%s" % (key, "；".join(unsynced)))
        if status is None and self.supersede_scenario_gates(gates_path, gate_id, SCENARIO_SUBS_GATE, "沒抄進主殼的清單變了"):
            self.open_scenario_gate(c, top, gate_id, "已合併的 %s 歸檔前，子 change 的 spec 有需求或 scenario 沒抄進主殼 specs/，openspec archive 只同步主殼 specs/，這些不會進主規格，要怎麼處理？" % c["slug"],
                                    "；".join(unsynced), "已把主殼 specs/ 補齊或刪掉，協調者下一輪重新比對 | " + SCENARIO_SUBS_OK,
                                    risk="沒抄齊就歸檔，子 change 的需求與 scenario 進不了主規格")
        return False

    @staticmethod
    def scenario_gate_round(gates_path, base, ok=None):
        """答過、問題卻還在的 scenario gate 用新 id 再問（<base>、<base>-r2、-r3…），不然答了一次就只剩 log 沒人看。
        回 (id, 狀態)：狀態 "ok" 是某一輪答了 ok 開頭的答案，None 是這個 id 還沒開，"open" 是開著等人答。"""
        gate_id, n = base, 1
        while True:
            status = late.gate_status(gates_path, gate_id)
            if status in (None, "open"):
                return gate_id, status
            if ok and gate_answer(gates_path, gate_id).startswith(ok):
                return gate_id, "ok"
            n += 1
            gate_id = "%s-r%d" % (base, n)

    def supersede_scenario_gates(self, gates_path, new_id, prefix, reason="少掉的情境清單變了"):
        """清單變了、要開 new_id 這題前，把還開著、id 以 prefix 開頭的舊題標成被取代並關掉，看板上只剩新題等人答。
        在 gates.md.lock 內重讀再寫；拿不到鎖記 ?? 回 False，呼叫端這輪不開新題。"""
        if self.dry or not os.path.exists(gates_path):
            return True
        try:
            with safefile.gates_lock(gates_path):
                with open(gates_path, encoding="utf-8") as f:
                    parts = re.split(r"(?m)^(?=## )", f.read())
                now, changed = self.now.isoformat(timespec="seconds"), False
                for i, part in enumerate(parts):
                    gid = part.split("\n", 1)[0][3:].strip()
                    if not gid.startswith(prefix) or gid == new_id or not re.search(r"(?m)^status:\s*open\s*$", part):
                        continue
                    body = re.sub(r"(?m)^status:\s*open\s*$", "status: answered", part, count=1)
                    tail = len(body) - len(body.rstrip("\n"))
                    parts[i] = body.rstrip("\n") + "\nanswer: 被取代：%s，改看 %s\nanswered_at: %s\n" % (reason, new_id, now) + "\n" * max(tail - 1, 0)
                    self.log("-- gate %s 被 %s 取代，關掉" % (gid, new_id))
                    changed = True
                if changed:
                    safefile.write_atomic(gates_path, "".join(parts))
        except safefile.GatesLockBusy as e:
            self.log("?? 舊的 scenario gate 這輪沒標被取代、%s 沒開：%s" % (new_id, e))
            return False
        return True

    def open_pending_install_gate(self, c, top):
        """dispatch 開 install-deps 題時鎖被占，題留在卡的 install-deps.pending：這裡補開，開成了才刪（design D9）。
        題已經在 gates.md（開著或答過）就只刪檔，不開第二題。"""
        card_dir = os.path.join(top, "openspec", "changes", c["slug"])
        pending = os.path.join(card_dir, INSTALL_PENDING)
        if self.dry or not os.path.isfile(pending):
            return
        try:
            text = open(pending, encoding="utf-8").read().lstrip("\n")
        except (OSError, UnicodeDecodeError) as e:
            self.log("?? %s %s 讀不了：%s" % (card_key(c), INSTALL_PENDING, e))
            return
        m = re.match(r"## (\S+)", text)
        if not m:
            self.log("?? %s %s 第一行不是 ## <gate id>，不補開" % (card_key(c), INSTALL_PENDING))
            return
        gates_path = os.path.join(card_dir, "gates.md")
        if late.gate_status(gates_path, m.group(1)) is None:
            if not self.write_gate(c, gates_path, m.group(1), text):
                return
            self.log("ok   %s 補開 dispatch 沒開成的 gate %s" % (card_key(c), m.group(1)))
        os.remove(pending)

    def write_gate(self, c, gates_path, gate_id, text):
        """協調者開 gate 都走這裡：拿不到 gates.md.lock 就記 ?? 回 False，呼叫端這輪不通知；開 gate 前都會先查題在不在，下一輪重來不會開兩題。"""
        try:
            append_gate(gates_path, text)
        except safefile.GatesLockBusy as e:
            self.log("?? %s gate %s 這輪沒開，下一輪再開：%s" % (card_key(c), gate_id, e))
            return False
        return True

    def open_scenario_gate(self, c, top, gate_id, question, confirmed, options,
                           risk="沒比對好就歸檔，主規格會少掉 delta 沒寫的 scenario"):
        """scenario 比對擋下歸檔時在卡的 gates.md 開一題、通知一次；這題已經在（開著或答過）就不再開。沒有建議：規格要留哪些 scenario 是人的事。"""
        card_dir = os.path.join(top, "openspec", "changes", c["slug"])
        gates_path = os.path.join(card_dir, "gates.md")
        if self.dry or late.gate_status(gates_path, gate_id) is not None:
            return
        if not self.write_gate(c, gates_path, gate_id, (
            "## %s\ntype: decision\nstatus: open\nopened_at: %s\n問題: %s\n已確認: %s\n選項: %s\n"
            "證據: opsx scenario-check %s --repo %s\n風險: %s\n預設: 不回答就不歸檔\n"
        ) % (gate_id, self.now.isoformat(timespec="seconds"), question, confirmed, options, c["slug"], top, risk)):
            return
        self.notify(c, "gate", gate_id, "歸檔前 scenario 比對擋下", "看板：%s 的 gate %s" % (c["slug"], gate_id))

    def archive_member(self, top, c, entry, session_key):
        """有 session 條目的成員主 change。不送 opsx stop <slug>：它會把 stop 送進共用的 session。
        歸檔後把同 feature 接得上的主 change 交給 session，之後同 feature 沒有活成員就關掉 session。"""
        key, feature = card_key(c), entry["feature"]
        if not self.mark_merged(top, c["slug"]):
            return False
        rc, _, err = self.act(["openspec", "archive", c["slug"], "-y"], cwd=top)
        if rc != 0:
            self.log("?? %s openspec archive 失敗：%s" % (key, err[:200]))
            return False
        session = self.dispatch_file[session_key]
        if chain.session_alive(session):
            # chain.children 從磁碟讀這張的條目，標 stopped 之前叫醒，不然它會當成人停的而不接
            self.wake(top, c, feature, session)
        else:
            self.log("-- %s 的 session %s 不活，不叫醒下一個主 change" % (key, session_key))
        entry["mode"] = "stopped"
        if self.dry:
            self.log("DRY dispatch.json %s 標 stopped" % key)
        else:
            jsonfile.update(os.path.join(self.state, "dispatch.json"), functools.partial(mark_stopped, key=key, at=self.now.isoformat(timespec="seconds")))
            authz.stop_mode(self.state, key)
        members = chain.session_members(top, c["repo"], feature, self.dispatch_file)
        if members:
            self.log("-- %s 的 session %s 還在做 %s，不關 session" % (key, session_key, "、".join(members)))
        elif session.get("mode") == "stopped":
            self.log("-- %s 是人停的，pane、worktree、分支與條目留給人" % session_key)
        else:
            self.close_session(top, c["repo"], feature)
        return True

    def wake(self, top, c, feature, session):
        """同 feature 依賴這張、依賴都合了、主殼有 tasks.md 的主 change（chain.children）：寫成員條目，直接用 herdr 送第一句。
        coordinate 在沙盒外，不寫 herdr 佇列。"""
        path = os.path.join(self.state, "dispatch.json")
        try:
            rows = chain.children(top, c["repo"], c["slug"], path, feature)
        except SystemExit as e:
            self.log("?? %s 算不出同 feature 的下一個主 change，不叫醒：%s" % (card_key(c), e))
            return
        for row in rows:
            if row[0] == "skip":
                self.log("-- %s 沒有要叫醒的主 change：%s" % (card_key(c), row[1]))
                continue
            _, slug, branch, kind = row
            child = "%s/%s" % (c["repo"], slug)
            new = chain.session_member(session, feature, slug, branch, kind, session["model"], session["mode"], self.now.isoformat(timespec="seconds"))
            if self.dry:
                self.log("DRY dispatch.json 寫 %s（via @%s）" % (child, feature))
            else:
                jsonfile.update(path, functools.partial(put_entry, key=child, entry=new))
            self.dispatch_file[child] = new
            self.woken_cards.add(child)
            # 用 session 條目找名字：dry-run 不寫子卡條目，用子卡 key 會退回子卡 slug
            session_key = "%s/@%s" % (c["repo"], feature)
            text = "[%s] /opsx-workflow:%s %s" % (slug, self.stages[child], slug)
            rc, out, err = self.act(runtime.prompt(text, "nowait", card=session_key, dispatch=path))
            if rc != 0:
                self.log("?? %s 送不到 session %s，條目已寫，下一輪由 session 重派接手：%s" % (child, feature, (err or out)[:200]))
            else:
                self.args_checked.add(session_key)
                self.woke((self.dispatch_file.get(session_key) or {}).get("pane"))
                if not self.dry:
                    self.confirm_sent(session_key, text)

    def close_session(self, top, repo, feature):
        """同 feature 沒有活成員了：停 session、移 worktree、刪已合併成員的分支、拿掉 session 條目。哪一步失敗就停在那一步，留給人。"""
        session_key = "%s/@%s" % (repo, feature)
        self.log("-- %s 沒有活的成員了，關 session" % session_key)
        rc, _, err = self.act(["opsx", "stop", "@" + feature, "--repo", top, "--by", "coordinate"])
        if rc != 0:
            self.log("?? %s opsx stop 失敗，worktree、分支與條目留給人：%s" % (session_key, err[:200]))
            return
        wt = self.dispatch_file[session_key]["worktree"]
        if os.path.isdir(wt):
            # 不 --force：worktree 裡有沒 commit 的東西就刪不掉，留給人
            rc, _, err = self.act(["git", "-C", top, "worktree", "remove", wt])
            if rc != 0:
                self.log("?? %s 的 worktree %s 刪不掉，分支與 session 條目留給人：%s" % (session_key, wt, err[:200]))
                return
        prs = self.workplan(top)
        for k, v in self.dispatch_file.items():
            if not k.startswith(repo + "/") or v.get("via") != "@" + feature or not v.get("branch"):
                continue
            pr = pr_of(prs, k.split("/", 1)[1])
            if pr is None or pr.get("status") != "merged":
                continue
            # 上一次關同名 session 時刪過的成員分支，條目還留著；--quiet 下退出 1 才是分支不在，其他是 git 自己出錯
            rc, _, err = self.run(["git", "-C", top, "rev-parse", "--verify", "--quiet", "refs/heads/" + v["branch"]])
            if rc == 1:
                continue
            if rc != 0:
                self.log("?? %s 查不了分支 %s，session 條目留給人：%s" % (session_key, v["branch"], err[:200]))
                return
            why = self.unpushed(top, v["branch"])
            if why:
                # session 條目要拿掉：留著它會停在 stopped，dispatch_features 當成人停的，同 feature 剩下的 PR 不再開 session
                self.log("?? %s 分支 %s %s，不刪，留給人" % (session_key, v["branch"], why))
                continue
            rc, _, err = self.act(["git", "-C", top, "branch", "-D", v["branch"]])
            if rc != 0:
                self.log("?? %s 分支 %s 刪不掉，session 條目留給人：%s" % (session_key, v["branch"], err[:200]))
                return
        if self.dry:
            self.log("DRY dispatch.json 拿掉 %s" % session_key)
            return
        jsonfile.update(os.path.join(self.state, "dispatch.json"), functools.partial(drop_entry, key=session_key))
        del self.dispatch_file[session_key]

    def merged_marks(self, top, slug):
        """卡合併後 workplan 要改的 (PR, 要寫的項目, 跟著標 done 的已歸檔兄弟, 還沒 done 的兄弟)；只留和現值不同的項目。
        不在 workplan 裡是 None。"""
        pr = pr_of(self.workplan(top), slug)
        if pr is None:
            return None
        names = [x.get("name") for x in pr.get("changes") or []]
        if slug not in names:
            # 主 change 合併：PR 標 merged，還沒 done 的子 change 一起標 done
            pending, archived = [], []
            marks = [("changes", x.get("name"), "done") for x in pr.get("changes") or [] if x.get("status") != "done"] + [("prs", pr["name"], "merged")]
        else:
            # drop 與手動 openspec archive 只搬目錄、不改 workplan；只是目錄不在的可能還沒 propose，不算
            unfinished = [x.get("name") for x in pr.get("changes") or [] if x.get("name") != slug and x.get("status") != "done"]
            archived = [n for n in unfinished if chain.is_archived(top, n)]
            pending = [n for n in unfinished if n not in archived]
            marks = [("changes", n, "done") for n in [slug] + archived] + ([] if pending else [("prs", pr["name"], "merged")])
        now = {("changes", x.get("name")): x.get("status") for x in pr.get("changes") or []}
        now[("prs", pr["name"])] = pr.get("status")
        return pr, [m for m in marks if now[m[:2]] != m[2]], archived, pending

    def mark_merged(self, top, slug):
        """workplan 裡這個 change 標 done；它的 PR 每個 change 都 done 了才標 merged，依賴它的卡這輪就派得出去。
        不在 workplan 裡的卡沒東西要標；都已是要標的值就不寫檔、不記 log。"""
        path = os.path.join(top, "openspec", "workplan.yaml")
        got = self.merged_marks(top, slug)
        if got is None:
            self.log("-- %s 不在 %s，沒有 PR 要標 merged" % (slug, path))
            return True
        pr, marks, archived, pending = got
        if not marks:
            return True
        if self.dry:
            self.log("DRY workplan %s 標 %s" % (path, "、".join("%s %s" % (n, v) for _, n, v in marks)))
            return True
        with workplanwrite.WorkplanLock(top):
            with open(path, encoding="utf-8") as f:
                lines = f.read().split("\n")
            for key, name, value in marks:
                i = status_line(lines, key, name)
                if i is None:
                    self.log("?? %s 找不到 %s 的 status 行，不收尾" % (path, name))
                    return False
                lines[i] = re.sub(r"status:.*$", "status: " + value, lines[i])
            safefile.write_atomic(path, "\n".join(lines))
        self.plans.pop(top, None)
        if archived:
            self.log("ok   workplan 的 change %s 已歸檔、沒更新，跟著標 done" % "、".join(archived))
        if pending:
            self.log("ok   workplan 的 change %s 標 done；PR %s 還有 %s 沒 done，不標 merged" % (slug, pr["name"], "、".join(pending)))
        else:
            self.log("ok   workplan 的 change %s 標 done、PR %s 標 merged" % (slug, pr["name"]))
        return True

    def notify(self, c, kind, ident, event, body, scope=None, desktop=True):
        """這裡處理不了、要人去處理的事。每輪從狀態重算，送過的鍵記在 _notified，所以事件觸發那輪漏掉的由定時那輪補，也不會重送。
        scope 是去重鍵的前綴，預設是這張卡；feature session 的事屬於整個 session，傳 <repo>/@<feature>。
        先經協調者的 channel 推進它的 session（coordq.channel），不碰輸入框；channel 收不到才發桌面通知。
        只送到桌面的鍵值帶 DESKTOP_ONLY 前綴：協調者之後在的那輪補送，channel 收下才換成時間；桌面通知一個鍵只發一次。
        desktop 為假的事件 channel 收不到時不發桌面、不記，每輪再試 channel。
        herdr 的通知沒有點擊動作，內文要寫去哪裡處理；退到桌面時標題後加協調者不在的說明。"""
        self.send_notification("%s/%s/%s" % (scope or card_key(c), kind, ident), "[%s] %s" % (card_key(c), event), body, desktop)

    def ensure_pane_watch(self):
        """pane 監看不在跑就在背景起一個（specs/opsx-pane-watch）。判斷靠 pane-watch.lock 拿不拿得到，不看 pid。
        鎖檔或輸出檔是 symlink 時不起，記 ?? 後照常跑這輪。"""
        try:
            if panewatch.running(self.state):
                return
            if self.dry:
                self.log("DRY pane-watch 補起")
                return
            panewatch.start(self.state)
        except safefile.SymlinkRefused as e:
            self.log("?? pane-watch 起不來：%s" % e)
            return
        self.log("ok pane-watch 補起")

    def remember_coordinator(self):
        """每輪開頭查一次協調者：在就把它的 Claude session id 記進 coordinator.json（SessionStart hook 憑它把名字掛回換過的 pane），
        同時填好這輪的 coordinator_up 與 coordinator_status，之後不再多查。dry 不寫檔。"""
        rc, out, _ = self.run(runtime.get(agent=COORDINATOR))
        self.coordinator_up = rc == 0
        if rc != 0:
            return
        try:
            agent = json.loads(out)["result"]["agent"]
            self.coordinator_status = agent["agent_status"]
            self.coordinator_pane = agent.get("pane_id")
        except (json.JSONDecodeError, KeyError, TypeError):
            self.coordinator_status = "unknown"
            self.log("?? 協調者 %s 的 herdr agent get 讀不懂，這輪沒記 session id：%s" % (COORDINATOR, out.replace("\n", " ")[:200]))
            return
        sid = coordq.session_of(agent)
        self.coordinator_session = sid
        if self.dry or not sid:
            return
        # 身分檔寫不進去只少了自動掛名，不能讓整輪 coordinate 停下
        try:
            old = coordq.remember(self.state, sid)
        except OSError as e:
            self.log("?? 協調者身分檔 coordinator.json 寫不進去，這輪沒記 session id：%s" % e)
            return
        if old is not None and old != sid:
            self.log("?? 協調者 %s 的 session 從 %s 換成 %s（pane %s）；不是 /clear 的話，名字可能掛到了別的 session" % (COORDINATOR, old, sid, agent.get("pane_id")))

    def coordinator_reachable(self):
        """協調者這輪在不在。每輪只查一次、不寫 log：協調者不在時，只送到桌面的事件不必每輪各試一次 channel。
        只看 rc：herdr agent get 的真輸出沒有樣本（lead.sh 同樣只拿它判斷在不在）。"""
        if self.coordinator_up is None:
            rc, _, _ = self.run(runtime.get(agent=COORDINATOR))
            self.coordinator_up = rc == 0
        return self.coordinator_up

    def send_notification(self, key, title, body, desktop=True):
        """回這則有沒有送到過（這次或之前）；沒送出、dry 回 False。"""
        sent = self.memo["_notified"].get(key)
        if sent is not None and not sent.startswith(DESKTOP_ONLY):
            return True
        if sent is not None and not self.coordinator_reachable():
            return True
        stamp = self.deliver(key, title, body, desktop=desktop and sent is None)
        if stamp is None:
            return sent is not None
        self.memo["_notified"][key] = stamp
        # 送出就存：這輪後面的步驟出錯時，下一輪不會把同一則再送一次
        self.save()
        return True

    def deliver(self, key, title, body, desktop=True):
        """送一則給協調者；它不在或卡住、且 desktop 為真時改發桌面通知。不讀也不寫 memo，所以 load 失敗時也能用。
        送到 channel 回時間，只發到桌面的帶 DESKTOP_ONLY 前綴；沒送出、dry 回 None。"""
        token = coordq.new_token()
        line = coordq.with_receipt("%s：%s" % (title, body), token)
        if self.dry:
            self.log("DRY channel %s %s" % (COORDINATOR, line))
            return None
        result, why = coordq.channel(self.state, line)
        self.channel_results.append((result, why))
        stamp = self.now.isoformat(timespec="seconds")
        if result == "sent":
            self.channel_tokens.append(token)
            self.channel_keys[token] = key
            self.log("ok   channel %s 收下 %s（回執 %s）" % (COORDINATOR, key, token))
        if result == "unavailable":
            if not desktop:
                return None
            self.log("?? 協調者 %s 對不到活著的 pane，%s 改發桌面錯誤：%s" % (COORDINATOR, key, why.replace("\n", " ")[:200]))
            rc, out, err = self.act(runtime.notify(coordq.lost_title(title), body, sound="request"))
            why = "" if rc == 0 else (err or out)
            result = "sent" if rc == 0 else "error"
            stamp = DESKTOP_ONLY + stamp
        if result == "error":
            self.log("?? 通知 %s 送不出去，下一輪再送：%s" % (key, why.replace("\n", " ")[:200]))
            return None
        return stamp

    def notify_todo(self, cards):
        """等你回的題只歸使用者（D12）：needs_you 的卡集合跟上一輪記下的不同就發一則桌面通知。不走 send_notification，那會先送給協調者。
        集合不看欄位：pane 還在工作的進行中卡，卡上有要你回的題也算。送失敗不更新 _todo，下一輪再送；dry 時 act 不真的送，save 也不寫。"""
        now = sorted(card_key(c) for c in cards if c["needs_you"])
        # 沒有 _todo 是第一次跑，當作上一輪是空的
        before = self.memo.get("_todo", [])
        if now == before:
            return
        parts = []
        added = [k for k in now if k not in before]
        removed = [k for k in before if k not in now]
        if added:
            parts.append("新增：" + "、".join(added))
        if removed:
            parts.append("移除：" + "、".join(removed))
        title = "等你 %d 張卡" % len(now) if now else "等你的題清空"
        rc, out, err = self.act(runtime.notify(title, "；".join(parts), sound="request"))
        if rc != 0:
            self.log("?? 等你回的題變化通知送不出去，下一輪再送：%s" % (err or out).replace("\n", " ")[:200])
            return
        self.memo["_todo"] = now

    def log_coordinator_todo(self, data):
        """協調者待辦每輪從本輪的看板資料重算（todo.items），一件記一行；不另跑 collect。回這輪的待辦。"""
        items = todo.items(data)
        for label, gate, kind, _ in items:
            self.log("todo %s %s %s" % (label, gate, kind))
        return items

    def watch_reachability(self, items):
        """協調者送不送得到由這輪的 channel 結果更新（unreachable_since），開始時間記在 memo 的 _unreachable 給 collect 讀；
        送得到時沒有這個鍵。這輪沒有事件經頻道送時，有代跑待辦、已記斷線或協調者 session 開著就探測一次（coordq.probe）：
        換帳號 /login 斷線時沒有待辦也要說；判斷題交一次性，重開協調者也不處理，不為它探測、不算進件數（D18）。
        斷線與恢復各發一則桌面通知（D7），頻道斷了不能經頻道送；通知送不出去就不換狀態，下一輪再送。"""
        if self.dry:
            return
        runs = [i for i in items if i[2] == "run" and (i[0], i[1]) not in self.mech_handled]
        if not self.channel_results and (runs or "_unreachable" in self.memo or self.coordinator_up):
            self.channel_results.append(coordq.probe(self.state))
        self.check_receipts()
        before = self.memo.get("_unreachable")
        after = unreachable_since(before, [r for r, _ in self.channel_results], self.now.isoformat(timespec="seconds"))
        # 斷線時 session 在不在每輪更新，看板 banner 跟桌面通知一樣分兩種說法（D39）
        if after is None:
            self.memo.pop("_unreachable_up", None)
        else:
            self.memo["_unreachable_up"] = bool(self.coordinator_up)
        changed = (before is None) != (after is None)
        if not changed and not self.memo.get("_reach_unsent"):
            return
        # 看板讀的狀態先改，桌面通知發不出去也不影響看板（D30）
        if after is None:
            self.memo.pop("_unreachable", None)
            if changed:
                # 這個 session 寫得出回執；之後再斷線（例如換帳號）可以再送一次測試事件
                self.memo.pop("_receipt_ping", None)
        else:
            self.memo["_unreachable"] = after
        if after is None:
            title, body = "協調者已恢復", "頻道又收得下事件，看板的斷線 banner 會消失"
        else:
            # 補送那輪頻道可能只是沒回執，沒有 unavailable 的結果
            why = next((w for r, w in self.channel_results if r == "unavailable"), "還收不到回執")
            title = "協調者斷線，有 %d 件在等" % len(runs) if runs else "協調者斷線"
            # 協調者還在跑時 opsx lead 不開第二個，要先關掉它的 pane
            fix = ("它的 session 還開著，頻道斷了（用 /login 換帳號會這樣）。關掉它的 pane，再跑：opsx lead" if self.coordinator_up
                   else "協調者 session 不在，跑：opsx lead")
            body = "%s（%s）" % (fix, why)
        rc, out, err = self.act(runtime.notify(title, body, sound="request"))
        if rc != 0:
            self.memo["_reach_unsent"] = True
            self.log("?? %s 的通知送不出去，下一輪再送：%s" % (title, (err or out).replace("\n", " ")[:200]))
            return
        self.memo.pop("_reach_unsent", None)

    def check_receipts(self):
        """頻道收下不算送達，要協調者 session 的 hook 寫了回執才算（D12）。memo 的 _awaiting 記前幾輪收下的回執碼與送出時間；
        回執檔有其中一個，頻道就送得進 session，它和更早送的都不再等。還在等的回執碼，協調者閒著就是送不到；
        協調者在忙或開著選單等使用者時事件可能還排著，判不出（D17）。已記斷線時收下與探測都不算恢復，只認回執。
        送不到、頻道又活著、這輪沒有別的事件收下時送一則測試事件，同一個協調者 session 只送一次：回執 hook 在 session 啟動時才掛上，
        同一個 session 每輪叫醒也不會有回執；重開的 session 收到會寫回執，下一輪就恢復。最後把這輪收下的回執碼記進 _awaiting。"""
        now = self.now.isoformat(timespec="seconds")
        awaiting = self.memo.get("_awaiting", {})
        keys = self.memo.get("_awaiting_keys", {})
        got = coordq.receipts(self.state)
        heard = [at for token, at in awaiting.items() if token in got]
        if heard:
            # 比收到回執的那則更早送出、自己沒回執的事件沒進過 session，清掉 _notified 鍵讓它下一輪重送；
            # 恢復時（D26）與沒記斷線時（D38）都一樣，送達以回執為準
            lost = [keys.get(t) for t, at in awaiting.items() if t not in got and at <= max(heard)]
            for key in [k for k in lost if k and not self.memo["_notified"].get(k, DESKTOP_ONLY).startswith(DESKTOP_ONLY)]:
                del self.memo["_notified"][key]
                self.log("-- %s 頻道收下但沒回執，重送" % key)
            awaiting = {token: at for token, at in awaiting.items() if at > max(heard)}
        transport_ok = all(r != "unavailable" for r, _ in self.channel_results)
        down = "_unreachable" in self.memo
        # 讀不懂（unknown）就是不知道它在不在處理，跟 working 一樣不判；判錯的代價是使用者關掉還在工作的 session（D43）
        if awaiting and self.coordinator_status in ("working", "blocked", "unknown"):
            self.channel_results = [r for r in self.channel_results if r[0] != "sent"]
        elif awaiting:
            self.channel_results.append(("unavailable", "前幾輪頻道收下的 %d 則事件 session 都沒有回執，最早送出的是 %s"
                                         % (len(awaiting), min(awaiting.values()))))
            down = True
        if "_unreachable" in self.memo:
            self.channel_results = [r for r in self.channel_results if r[0] != "sent"]
            if heard:
                self.channel_results.append(("sent", "回執檔有前幾輪送出的事件"))
        # 同一個協調者 session 只叫醒一次（D18）；--resume 重開 session id 不變、讀不到 id 都是「不明」，所以連 pane 一起比，重開就再送（D44）
        sid = "%s@%s" % (self.coordinator_session or "不明", self.coordinator_pane or "不明")
        if (down and not heard and transport_ok and not self.channel_tokens and self.coordinator_up
                and self.memo.get("_receipt_ping") != sid):
            token = coordq.new_token()
            result, why = coordq.channel(self.state, coordq.with_receipt("[opsx] 頻道回執測試，不用處理", token))
            if result == "sent":
                self.channel_tokens.append(token)
                self.memo["_receipt_ping"] = sid
            else:
                self.log("?? 頻道回執測試沒送出：%s" % why.replace("\n", " ")[:200])
        awaiting = dict(awaiting, **{token: now for token in self.channel_tokens})
        keys = {t: k for t, k in dict(keys, **self.channel_keys).items() if t in awaiting}
        if awaiting:
            self.memo["_awaiting"] = awaiting
        else:
            self.memo.pop("_awaiting", None)
        if keys:
            self.memo["_awaiting_keys"] = keys
        else:
            self.memo.pop("_awaiting_keys", None)

    def watch_line(self, cards, items):
        """進行中 0 張且協調者待辦不是空的就是整條線停了（D6），通知使用者並附第一件待辦。
        通知過的那組待辦（排序後的卡與 gate id）記在 memo 的 _line_stopped，同一組不再通知；線沒停記成空的。
        coordinate 自己代跑的題（mech_handled）不算，跟 opsx todo 與斷線件數同一份（D34）。"""
        items = [i for i in items if (i[0], i[1]) not in self.mech_handled]
        stopped = [] if any(c["section"] == "進行中" for c in cards) else sorted([i[0], i[1]] for i in items)
        # 沒有 _line_stopped 是還沒通知過，跟記成空的一樣
        if stopped == self.memo.get("_line_stopped", []):
            return
        if stopped:
            label, gate, _, where = items[0]
            rc, out, err = self.act(runtime.notify("整條線停了，原因：%s 停在 gate %s" % (label, gate), where, sound="request"))
            if rc != 0:
                self.log("?? 整條線停了的通知送不出去，下一輪再送：%s" % (err or out).replace("\n", " ")[:200])
                return
        self.memo["_line_stopped"] = stopped

    def run_mechanical(self, items, repo_paths):
        """coordinate 會自己代跑的 run 待辦（mechrun.runnable：白名單形狀、有 sandbox-exec、卡的 worktree 在），在那個 worktree 背景跑，
        跑完由子程序作答。這輪不等；這輪所有可代跑的題交給同一支子程序一題接一題跑，全機器已有代跑子程序在跑就這輪都不起（mechrun.start）。
        不代跑的題由 gate_human 照一般代跑題交協調者。
        ring3 形狀的題走 run_ring3，看板讀的標示寫進 <state>/ring3/status.json。"""
        marks = {}
        jobs = []
        for label, gate, kind, rec in items:
            if kind != "run":
                continue
            repo, slug = label.split("/")[:2]
            key, sub = "%s/%s" % (repo, slug), label[len(repo) + len(slug) + 2:]
            entry = self.dispatch_file.get(key)
            if not entry or entry.get("mode") == "stopped":
                continue
            wt = entry.get("worktree")
            # ring3 題歸 coordinate 跑（lead 不接）：worktree 不在時交使用者，不轉給協調者（D28）
            if mechshape.ring3_files(rec) is not None and not (wt and os.path.isdir(wt)):
                self.ring3_to_user(label, gate, repo_paths[repo], slug, sub, "卡沒有 worktree 可跑（dispatch.json 記 %s）" % wt)
                continue
            files = mechshape.auto_ring3(rec, wt)
            if files is not None:
                self.run_ring3(label, gate, files, repo_paths[repo], slug, sub, wt, marks)
                continue
            argv = mechrun.runnable(rec, wt, self.state, label, gate)
            if argv is None:
                if mechshape.command(rec) is not None:
                    if mechshape.sandbox() is None:
                        why = "找不到 sandbox-exec"
                    elif mechshape.runnable(rec, wt) is None:
                        why = "卡沒有 worktree 可跑（dispatch.json 記 %s）" % wt
                    else:
                        why = "上次跑完答不進去"
                    self.log("?? %s gate %s 是白名單指令但%s，不代跑，交協調者：%s" % (label, gate, why, rec))
                continue
            self.mech_handled.add((label, gate))
            cmd = shlex.join(argv)
            if self.dry:
                self.log("DRY 代跑 %s %s：%s" % (label, gate, cmd))
            else:
                jobs.append((repo_paths[repo], slug, sub, gate, wt, label, cmd))
        if not self.dry:
            os.makedirs(ring3.path(self.state, ""), exist_ok=True)
            safefile.write_atomic(ring3.path(self.state, "status.json"), json.dumps(marks, ensure_ascii=False) + "\n")
        if not jobs:
            return
        if mechrun.start(self.state, jobs):
            top, slug, sub, gate, wt, label, cmd = jobs[0]
            self.log("ok   代跑 %s %s：%s（%s）" % (label, gate, cmd, wt))
            for _, _, _, gate, wt, label, cmd in jobs[1:]:
                self.log("ok   代跑排隊 %s %s：接在 %s 後面跑：%s（%s）" % (label, gate, jobs[0][5], cmd, wt))
        else:
            # 還是 coordinate 自己會跑的題（mech_handled），不算斷線件數、不進停線待辦（D25、D34）
            for _, _, _, gate, _, label, _ in jobs:
                self.log("-- 代跑 %s %s：還有代跑在跑，等它跑完的下一輪再起" % (label, gate))

    def ring3_db_left(self, key, db, want):
        """已歸檔卡的測試庫名跟現在設定算出的對不上，程式不刪（D29）：通知使用者手動清。卡已歸檔、看板不列它的 gates.md，所以走通知。"""
        self.send_notification("%s/ring3-drop/%s" % (key, db), "[%s] 測試庫沒刪" % key,
                               "卡已歸檔，登記的測試庫 %s 跟現在 ring3.conf 算出的 %s 不同，程式不刪。要你手動刪庫 %s 與同名角色" % (db, want, db))

    def ring3_to_user(self, label, gate, top, slug, sub, why):
        """拿掉 ring3 題的 by: coordinator、寫明原因。gates.md 改不了時記下原因，gate_human 照它通知，卡才不會靜靜停著（D27）。"""
        gates_md = os.path.join(top, "openspec", "changes", slug, *(["subs", sub] if sub else []), "gates.md")
        if self.dry:
            self.log("DRY ring3 %s gate %s 交使用者：%s" % (label, gate, why))
            return
        try:
            ring3.hand_to_user(gates_md, gate, why)
        except OSError as e:
            self.ring3_out[(label, gate)] = "%s（%s）" % (why, e.strerror or e)
            self.log("?? %s gate %s ring3 不自動跑，但 gates.md 改不了：%s" % (label, gate, e))
            return
        self.ring3_out[(label, gate)] = ""
        self.log("?? %s gate %s ring3 不自動跑，交使用者：%s" % (label, gate, why))

    def run_ring3(self, label, gate, files, top, slug, sub, wt, marks):
        """這個 gate 正在跑：標程式在跑，其餘都不看（它跑完自己作答）。
        設定不是本機測試庫、找不到 sandbox-exec、上次跑完答不進去、有檔已紅 3 次、讀不到剩餘記憶體：拿掉 by: coordinator 交使用者。
        記憶體低於門檻或別張卡在跑：這輪不起，gate 留著。其餘拿 ring3 鎖起背景子程序（ring3.run），這輪不等。
        marks 收這個 gate 在看板上的標示。"""
        me = "%s\t%s" % (label, gate)
        self.mech_handled.add((label, gate))
        if ring3.holder(self.state) == me:
            marks[me] = ring3.RUNNING
            self.log("-- ring3 %s %s 還在跑，不重起：%s（%s）" % (label, gate, " ".join(files), wt))
            return
        base, why = ring3.base_url(self.state)
        pct = None
        if base is not None:
            over = ring3.over_limit(self.state, label, files)
            if mechshape.sandbox() is None:
                why = "找不到 sandbox-exec"
            elif os.path.exists(mechshape.failed_mark(self.state, label, gate, shlex.join(list(mechshape.RING3) + files))):
                why = "上次代跑起不來或跑完答不進去"
            elif over:
                why = "%s 紅了 %d 次" % (over, ring3.RED_LIMIT)
            else:
                pct = ring3.free_percent()
                why = "讀不到剩餘記憶體（memory_pressure -Q）" if pct is None else None
        if why:
            self.mech_handled.discard((label, gate))
            self.ring3_to_user(label, gate, top, slug, sub, why)
            return
        floor = ring3.mem_floor()
        if pct < floor:
            marks[me] = ring3.QUEUED_MEM
            self.log("-- %s gate %s %s（剩 %d%%，門檻 %d%%），下一輪再看" % (label, gate, ring3.QUEUED_MEM, pct, floor))
            return
        if self.dry:
            self.log("DRY ring3 %s %s：%s" % (label, gate, " ".join(files)))
            return
        busy = ring3.start(self.state, top, slug, sub, gate, wt, label, files)
        if busy is None or busy == me:
            marks[me] = ring3.RUNNING
            self.log(("ok   ring3 代跑 %s %s：%s（%s）" if busy is None else "-- ring3 %s %s 還在跑，不重起：%s（%s）") % (label, gate, " ".join(files), wt))
        else:
            marks[me] = ring3.QUEUED_LOCK
            self.log("-- %s gate %s %s（%s）" % (label, gate, ring3.QUEUED_LOCK, busy.replace("\t", " ") or "鎖在別人手上"))

    def wake_one_shot(self, items, data):
        """judge 待辦交一次性 claude -p（oneshot），長駐協調者在不在忙都起：兩邊答同一題時 opsx answer 的鎖只讓一個寫進去（oneshot-load-limits D6、D7）。
        已有一次性在跑就不起。一次只處理一個 repo 的 judge 待辦，一次性的 cwd 是那個 repo 的主 checkout。
        一個一次性最多放 oneshot.prompt 的題數上限，其餘留在待辦等下一個（oneshot-load-limits D1）；
        repo 照 memo 的 _oneshot_repo 輪流，上一個起過的 repo 排到最後，題多的 repo 才不會讓別的 repo 一直等。
        一題組不出 prompt 時跳過那題、加 by: user 並通知，其他題照常交（D23）。"""
        judge = [i for i in items if i[2] == "judge"]
        if not judge:
            return
        repos = list(dict.fromkeys(i[0].split("/")[0] for i in judge))
        last = self.memo.get("_oneshot_repo")
        repo = next((r for r in repos[repos.index(last) + 1:]), repos[0]) if last in repos else repos[0]
        mine = [i for i in judge if i[0].split("/")[0] == repo]
        gates = "、".join("%s %s" % (i[0], i[1]) for i in mine)
        if not self.dry and oneshot.busy(self.state):
            self.log("-- 一次性還在跑，不重起：%s" % gates)
            return
        top = data["repo_paths"][repo]
        shells = {label: d for c in data["cards"] for label, d in todo.shells(c)}
        card_dirs = {card_key(c): c["path"] for c in data["cards"]}
        rows = []
        for i in mine:
            card_dir = card_dirs["/".join(i[0].split("/")[:2])]
            rows.append((i, shells[i[0]], card_dir, self.ruling_note(i[0], i[1], shells[i[0]], card_dir)))
        skipped = []
        try:
            built = oneshot.prompt(top, rows, skipped)
        except (OSError, UnicodeDecodeError, ValueError) as e:
            # 原則檔是每題共用的，讀不到就沒有一題判得了：照 D23 一題一題轉給使用者，卡才不會靜靜停住（D33）
            self.log("?? %s 組不出一次性的 prompt（原則檔讀不到），這輪不起一次性：%s" % (gates, e))
            for i, gate_dir, _, _ in rows:
                self.hand_unbuildable(i[0], i[1], gate_dir, "原則檔讀不到：%s" % e)
            return
        for (i, gate_dir, _, _), e in skipped:
            self.hand_unbuildable(i[0], i[1], gate_dir, e)
        if built is None:
            return
        text, taken = built
        mine = [r[0] for r in taken]
        gates = "、".join("%s %s" % (i[0], i[1]) for i in mine)
        if self.dry:
            self.log("DRY 起一次性判斷 %s" % gates)
        elif oneshot.start(self.state, top, text, [(i[0], shells[i[0]], i[1]) for i in mine]):
            self.memo["_oneshot_repo"] = repo
            self.log("ok   起一次性判斷 %s（%s）" % (gates, top))
        else:
            self.log("-- 一次性還在跑，不重起：%s" % gates)

    def hand_unbuildable(self, label, gate_id, gate_dir, err):
        """組不出 prompt 的題轉給使用者：加 by: user、通知一次（D23）。gate 段落本身找不到時加不了 by: user，照樣通知。dry 只記。"""
        self.log("?? %s %s 組不出一次性的 prompt，加 by: user 轉給你：%s" % (label, gate_id, err))
        if self.dry:
            return
        try:
            status = oneshot.mark_user(gate_dir, gate_id)
            if status is None:
                self.log("?? %s gate %s 加不了 by: user：gates.md 沒有這題" % (label, gate_id))
        except safefile.GatesLockBusy as e:
            self.log("?? %s gate %s 這輪不轉給你，題還 open：%s" % (label, gate_id, e))
            return
        except (OSError, UnicodeDecodeError, StopIteration) as e:
            status = None
            self.log("?? %s gate %s 加不了 by: user：%s" % (label, gate_id, str(e) or "gates.md 沒有這題"))
        # 使用者在這之前答掉了：不轉、不通知
        if status not in (None, "open"):
            return
        # 轉給使用者的題直接發桌面，不先送協調者頻道，跟 oneshot.run 轉人一致（D27）；鍵只記一次，段落找不到時每輪都會來。
        # 標題與鍵用含子 change 的標籤，子 change 同名的 gate 才不共用一則通知（D36）
        key = "%s/unbuildable/%s" % (label, gate_id)
        if key in self.memo["_notified"]:
            return
        rc, out, err2 = self.act(runtime.notify("[%s] gate %s 組不出一次性的 prompt，轉給你" % (label, gate_id),
                                                "%s；看板上答這題" % one_line(str(err))[:200], sound="request"))
        if rc != 0:
            self.log("?? %s gate %s 轉給你的通知送不出去：%s" % (label, gate_id, (err2 or out).replace("\n", " ")[:200]))
            return
        self.memo["_notified"][key] = self.now.isoformat(timespec="seconds")
        self.save()

    def ruling_note(self, label, gate_id, gate_dir, card_dir):
        """讀不了裁示照樣交這題，註明讀不到、記 ??：附帶資訊不能擋住判斷題。"""
        try:
            return oneshot.ruling_note(gate_dir, card_dir, gate_id)
        except (OSError, UnicodeDecodeError) as e:
            self.log("?? %s gate %s 的使用者裁示讀不到：%s" % (label, gate_id, e))
            return "讀不到（%s）" % e

    def forget_waiting(self, c, live):
        """卡沒在等人了：清掉它 gate 與 blocked 的通知紀錄，同一個 pane 之後再卡、或 gate id 被重用時才會再通知。
        session 的 blocked 鍵是整個 session 的：同 session 還有卡在等那個 pane 就留著，不然下一張還卡著的卡會再送一次。"""
        prefixes = tuple("%s/%s/" % (card_key(c), kind) for kind in ("gate", "blocked"))
        for key in [k for k in self.memo["_notified"] if k.startswith(prefixes)]:
            del self.memo["_notified"][key]
        scope = session_scope(c)
        if scope:
            still = {"%s/blocked/%s" % (scope, o["dispatch"].get("pane")) for o in live
                     if session_scope(o) == scope and o["waiting"] and o["waiting"]["type"] == "終端機等待輸入"}
            for key in [k for k in self.memo["_notified"] if k.startswith(scope + "/blocked/") and k not in still]:
                del self.memo["_notified"][key]

    def forget_mr_stuck(self, c, keep):
        """清掉這張卡 MR 卡住紀錄裡不是 keep（CI 原因是 <head sha>/<原因>，其他是 <原因>；MR 不卡時是 None）的鍵：
        MR 恢復、換了原因或 CI 原因換了 commit 之後再卡住（同一個 commit 的 CI 重跑又紅也算）要再通知。"""
        prefix = "%s/mr-stuck/" % card_key(c)
        kept = prefix + keep if keep else None
        for key in [k for k in self.memo["_notified"] if k.startswith(prefix) and k != kept]:
            del self.memo["_notified"][key]

    def hand_back(self, c, reason, skill="babysit"):
        """MR 卡在 agent 自己修得了的原因（attempts.FIXABLE）、autopilot 卡派出去而沒有 drive、agent 閒著：送 /opsx-workflow:<skill> 給這張卡的 pane。
        看板 agent hold 的原因（HAND_BACK）照表上的 skill 送，MR 卡住的送 babysit。
        次數跟 drive 共用 attempts，綁 MR head 與原因，叫滿了由 attempts 在卡上開 gate。
        叫過之後等 REDISPATCH_MINUTES 再決定（回 True，等 agent 修）；送不出去時回 False，由呼叫端通知人。
        有 drive 時 babysit 是 drive 的事；session 的 pane 在做別張卡、互動模式的 pane 前有人，都不打斷。"""
        d = c["dispatch"]
        if reason not in attempts.FIXABLE + tuple(r for r, _, _ in HAND_BACK.values()) or not d or not c["mr"] or d.get("mode") == "interactive" or session_scope(c):
            return False
        # relaunch 的空窗裡 drive_pid 已清、agent 閒著或 /exit 後一時是 unknown，送出去的指令會被 /exit 吃掉，還白用一次 attempts；
        # 要在看 agent_status 之前查，unknown 時回 False 呼叫端會通知 MR 卡住
        try:
            if self.relaunching(c):
                return True
        except DispatchFieldError as e:
            self.bad_dispatch(c, e)
            return False
        if d.get("drive_pid") is not None or c["agent_status"] not in ("idle", "done"):
            return False
        key, head = card_key(c), c["mr"]["head_sha"]
        last = attempts.last_at(self.state, key, head)
        if last and self.now - last < datetime.timedelta(minutes=REDISPATCH_MINUTES):
            return True
        if self.dry:
            self.log("DRY %s MR 卡在%s，會交回 agent 或開 gate" % (key, spaced(reason)))
            return True
        try:
            step = attempts.next_step(self.state, key, c["path"], head, reason, c["mr"]["url"])
        except safefile.GatesLockBusy as e:
            # 叫滿了要開 gate 卻拿不到鎖：attempts 還沒記開過，下一輪再開；這輪當成已交回，不通知
            self.log("?? %s MR 卡在%s，babysit-stuck gate 這輪沒開：%s" % (key, spaced(reason), e))
            return True
        if step != "call":
            self.log("-- %s MR 卡在%s，同一個版本叫過 %d 次，%s" % (key, spaced(reason), attempts.LIMIT, "開 gate 等使用者" if step == "gate" else "等使用者"))
            return True
        text = "/opsx-workflow:%s %s" % (skill, c["slug"])
        rc, out, err = self.act(runtime.prompt(text, "nowait", card=key, dispatch=os.path.join(self.state, "dispatch.json")))
        if rc != 0:
            self.log("?? %s MR 卡在%s，送 %s 失敗：%s" % (key, spaced(reason), text, one_line(err or out)[:200]))
            return False
        attempts.took(self.state, key, head, reason, self.now.isoformat(timespec="seconds"))
        self.woke(d.get("pane"))
        self.log("ok   %s MR 卡在%s，交回 agent 送 %s" % (key, spaced(reason), text))
        self.confirm_sent(key, text)
        return True

    def notify_sub_gates(self, sessions, repo_paths):
        """session 裡子 change 的 open gate（卡本身的 waiting 只帶主 change 的 gate），照 handle_gate 同一套處置，
        只是 session pane 不停：等別張卡的記 ⏳，等的卡合進 main 那輪才通知人；交協調者代跑、交協調者判斷與留給人的
        照 GATE_HUMAN 記一行並通知。"""
        for s in sessions:
            for m in s.get("mains") or []:
                for sub in m.get("subs") or []:
                    w = sub.get("waiting")
                    if not w:
                        continue
                    verdict = gaterule.decide(w)
                    top = repo_paths[s["repo"]]
                    c = {"repo": s["repo"], "slug": "%s/%s" % (m["slug"], sub["slug"]),
                         "path": os.path.join(top, "openspec", "changes", m["slug"], "subs", sub["slug"])}
                    q = one_line(w.get("question") or "")[:100]
                    if verdict[0] == "park" and chain.merged_into_main(top, self.workplan(top), verdict[1]):
                        self.log("?? %s gate %s 等的 %s 已合進 main，要你回 gate：%s" % (card_key(c), w["gate_id"], verdict[1], q))
                        self.notify_gate(c, w, "等的 %s 已合進 main，要你回" % verdict[1])
                    elif verdict[0] == "park":
                        self.log("⏳ %s gate %s 等 %s，session pane 不停：%s" % (card_key(c), w["gate_id"], verdict[1], q))
                    else:
                        self.gate_human(c, w, verdict)

    def handed_off(self, c, top):
        """母卡已交接給子卡：pane 歸子卡，不重派、不看啟動參數。子卡全歸檔時開 handed-done gate 問母卡要不要歸檔。
        子卡在 changes/ 與 archive/ 都找不到（寫錯或被刪）時開 handed-missing gate，母卡進待處理，通知一次。"""
        kids = c["dispatch"]["handed_to"]
        self.log("-- %s 已交接給 %s，不重派" % (card_key(c), "、".join(kids)))
        changes = os.path.join(top, "openspec", "changes")
        missing = [k for k in kids if not os.path.isdir(os.path.join(changes, k)) and not chain.is_archived(top, k)]
        if missing:
            self.open_handed_missing_gate(c, top, missing)
            return
        if all(chain.is_archived(top, k) for k in kids):
            self.open_handed_done_gate(c, top, kids)

    def open_handed_done_gate(self, c, top, kids):
        """子卡全歸檔：在母卡開 handed-done gate，母卡進待處理，開的那輪通知一次；開過就不再開。
        只通知的話漏看一次，母卡就一直以已交接的狀態留在看板上（D51）。題沒有建議，協調者不代答。"""
        card_dir = os.path.join(top, "openspec", "changes", c["slug"])
        gates_path = os.path.join(card_dir, "gates.md")
        if self.dry or late.gate_status(gates_path, "handed-done") is not None:
            return
        if not os.path.isdir(card_dir):
            self.log("?? %s 的卡目錄不在（collect 之後歸檔或刪了），gate handed-done 沒開" % card_key(c))
            return
        names = "、".join(kids)
        if not self.write_gate(c, gates_path, "handed-done", (
            "## handed-done\ntype: decision\nstatus: open\nopened_at: %s\n"
            "問題: 母卡交接的子卡 %s 都已歸檔，母卡要歸檔嗎？\n"
            "已確認: 子卡都在 openspec/changes/archive/；協調者不重派母卡\n"
            "選項: 母卡歸檔（/opsx-workflow:archive %s） | 母卡還有事要做，留著\n"
            "風險: 不處理的話母卡一直以已交接的狀態留在看板上\n預設: 不回答就一直停著\n"
        ) % (self.now.isoformat(timespec="seconds"), names, c["slug"])):
            return
        self.log("-- %s 交接的子卡 %s 都已歸檔，開 gate handed-done" % (card_key(c), names))
        self.notify(c, "gate", "handed-done", "子卡全歸檔，母卡可以歸檔", "看板：母卡在待處理，gate handed-done")

    def open_handed_missing_gate(self, c, top, missing):
        """還有一題開著就不再開、不再通知：通知只在開 gate 那輪送，用 gate 的鍵，下一輪 handle_gate 當成已通知。
        題都答了而子卡仍找不到，另開 handed-missing-<時間> 再問一次（D45）。"""
        card_dir = os.path.join(top, "openspec", "changes", c["slug"])
        gates_path = os.path.join(card_dir, "gates.md")
        if self.dry:
            return
        if not os.path.isdir(card_dir):
            self.log("?? %s 的卡目錄不在（collect 之後歸檔或刪了），gate handed-missing 沒開" % card_key(c))
            return
        text = ""
        if os.path.isfile(gates_path):
            with open(gates_path, encoding="utf-8") as f:
                text = f.read()
        asked = re.findall(r"(?m)^## (handed-missing(?:-[0-9]{14})?)$", text)
        if any(late.gate_status(gates_path, g) == "open" for g in asked):
            return
        gate_id = "handed-missing-" + self.now.strftime("%Y%m%d%H%M%S") if asked else "handed-missing"
        names = "、".join(missing)
        if not self.write_gate(c, gates_path, gate_id, (
            "## %s\ntype: decision\nstatus: open\nopened_at: %s\n"
            "問題: 母卡交接的子卡 %s 在 changes/ 與 archive/ 都找不到（名字寫錯或被刪），這張母卡要怎麼收？\n"
            "已確認: dispatch.json 的 handed_to 是 %s；協調者不重派母卡\n"
            "選項: 改正 dispatch.json 的 handed_to | 子卡不做了，母卡歸檔 | 重開子卡\n"
            "證據: %s\n風險: 不處理的話母卡一直停在交接狀態，沒人推也沒人收\n預設: 不回答就一直停著\n"
        ) % (gate_id, self.now.isoformat(timespec="seconds"), names, "、".join(c["dispatch"]["handed_to"]),
             os.path.join(self.state, "dispatch.json"))):
            return
        self.log("?? %s 交接的子卡 %s 找不到，開 gate %s" % (card_key(c), names, gate_id))
        self.notify(c, "gate", gate_id, "交接的子卡 %s 找不到" % names, "看板：母卡在待處理，gate %s" % gate_id)

    def notify_gate(self, c, w, why, desktop=True):
        self.notify(c, "gate", w["gate_id"], "gate %s %s" % (w["gate_id"], why), "看板：" + one_line(w.get("question") or ""),
                    desktop=desktop)

    def usage_limit_seen(self, live):
        """派出去、沒在 working 也不是 unknown 的 agent，讀畫面最後 SCREEN_LINES 行，看有沒有用量上限訊息（usage_limit_shown）。
        working 的不讀：它在跑，代表已經續上。回 (顯示訊息的 pane 清單, 最晚的重置時刻或 None)。
        同一次讀畫面把每個 pane 的分類記到 self.screens，停在 Automatic continue stopped 的卡收集到 self.auto_stopped。"""
        hits, times, panes = [], [], set()
        for c in live:
            if not c["dispatch"] or c["agent_status"] in ("working", "unknown"):
                continue
            pane = c["dispatch"].get("pane")
            if not pane or pane in panes:
                continue
            panes.add(pane)
            try:
                argv = runtime.read(card=card_key(c), dispatch=os.path.join(self.state, "dispatch.json"), lines=SCREEN_LINES)
            except runtime.MissingHandle as e:
                self.log("?? %s 的畫面讀不到，用量上限看不了：%s" % (card_key(c), e))
                continue
            rc, out, err = self.run(argv)
            if rc != 0:
                self.log("?? %s 的畫面讀不到，用量上限看不了：%s" % (card_key(c), err[:200]))
                continue
            kind = classify_screen(out)
            self.screens[pane] = kind
            if agents_running(out):
                self.agents_running.add(pane)
            # login changed 的 pane 能重派就交給 dead_reason；不能重派的（互動卡、session 成員、fan-out 子卡）照舊送「繼續」
            if kind == "auto_continue" or (kind == "login_changed" and not revivable(c["dispatch"])):
                self.auto_stopped.append(c)
            if kind == "usage_limit":
                resets_at = parse_usage_limit(out, self.now)[1]
                if resets_at and resets_at <= self.now:
                    continue   # 畫面上的重置時刻已過：上限已重置，留在畫面上的是舊訊息
                hits.append(pane)
                if resets_at:
                    times.append(resets_at)
        return hits, max(times) if times else None

    def usage_limit_paused(self, live):
        """用量上限到了就暫停：不派、不重派、不處理 gate。暫停只看這輪的畫面：有 pane 顯示上限訊息就暫停，沒有就恢復。
        進入暫停時記下的重置時刻只當「重置時刻過了仍暫停」通知的起算點，不決定暫不暫停。
        重置時刻只在進入暫停時記一次：訊息還在時每輪重算會一直往後推（時刻過了還顯示，算出來是明天）。"""
        panes, resets_at = self.usage_limit_seen(live)
        held = self.memo.get("_usage_limit")
        if panes and not held:
            self.memo["_usage_limit"] = held = {"seen_at": self.now.isoformat(timespec="seconds"),
                                                "resets_at": resets_at.isoformat(timespec="seconds") if resets_at else None}
            if resets_at:
                self.log("!! 用量上限到了，預計 %s 恢復，暫停派卡與重派" % resets_at.strftime("%m-%d %H:%M"))
                body = "預計 %s 恢復；Claude Code 到時間會自己續跑" % resets_at.strftime("%m-%d %H:%M")
            else:
                self.log("?? 看得到用量上限訊息但讀不出重置時刻，不猜：暫停到畫面不再出現")
                body = "讀不出重置時刻，畫面不再顯示上限訊息才恢復派卡"
            self.send_notification("usage-limit/paused/" + held["seen_at"], "[usage-limit] 用量上限，暫停派卡", body)
        if panes:
            # 舊版寫的暫停紀錄沒有 panes，等於還沒記到任何 pane
            held["panes"] = sorted(set(held.get("panes", [])) | set(panes))
            # 過了重置時刻還有 pane 顯示訊息（停在等人的 gate、parked、按過 esc 的 pane）：沒人會替它續跑，要人看
            # 週上限或手動重置後，畫面上的舊訊息會把記下的重置時刻留在幾天後：起算點最晚是進入暫停後 USAGE_LIMIT_WINDOW_HOURS
            seen_at = datetime.datetime.fromisoformat(held["seen_at"])
            stale_from = seen_at
            if held["resets_at"]:
                stale_from = min(seen_at + datetime.timedelta(hours=USAGE_LIMIT_WINDOW_HOURS),
                                 datetime.datetime.fromisoformat(held["resets_at"]))
            if self.now > stale_from + datetime.timedelta(minutes=USAGE_LIMIT_STALE_MINUTES):
                self.log("?? 重置時刻已過 %d 分鐘（讀不出時刻就從進入暫停起算，最晚從進入暫停後 %d 小時起算），pane %s 還顯示上限訊息，繼續暫停" % (USAGE_LIMIT_STALE_MINUTES, USAGE_LIMIT_WINDOW_HOURS, "、".join(panes)))
                self.send_notification("usage-limit/stale/" + held["seen_at"], "[usage-limit] 重置時刻過了仍暫停",
                                       "pane %s 還顯示上限訊息；看過它再回板上" % "、".join(panes))
            return True
        if held:
            self.log("ok   用量已重置，恢復派卡與重派")
            self.send_notification("usage-limit/resumed/" + held["seen_at"], "[usage-limit] 用量已重置", "恢復派卡與重派")
            self.limit_over = set(held.get("panes", []))
            del self.memo["_usage_limit"]
        return False

    def send_continue(self, live, paused):
        """停在 Automatic continue stopped 的 pane 送「繼續」，暫停中也送：這行只在換帳號或按 esc 後出現，等重置時刻不會自己續跑。
        同一個 pane 不滿 REDISPATCH_MINUTES 不再送；滿了畫面還停著、沒在暫停、卡能重派的，交給 dead_pane 重派，不再送。
        _continued 只留還在 dispatch.json 裡、這輪仍停在那行的 pane：續上過的 pane 下次停住要重新從送「繼續」開始。
        pane 上任一張卡 parked、被 opsx stop 停掉、有 open gate，就是在等人，不替它續跑。"""
        continued = self.memo["_continued"]
        known = {e.get("pane") for e in self.dispatch_file.values()}
        working = {c["dispatch"].get("pane") for c in live if c["dispatch"] and c["agent_status"] == "working"}
        for pane in [p for p in continued if p not in known or p in working or (p in self.screens and self.screens[p] not in ("auto_continue", "login_changed"))]:
            del continued[pane]
        path = os.path.join(self.state, "dispatch.json")
        for c in self.auto_stopped:
            key, pane = card_key(c), c["dispatch"]["pane"]
            on_pane = [x for x in live if x["dispatch"] and x["dispatch"].get("pane") == pane]
            if any(card_key(x) in self.memo["_parked"] or x["dispatch"].get("mode") == "stopped" or x["open_gates"] for x in on_pane):
                self.log("-- %s 的 pane %s 停在 Automatic continue stopped，卡在等人（parked、stopped 或有 open gate），不送「繼續」" % (key, pane))
                continue
            if not continue_due(continued.get(pane), self.now):
                self.log("-- %s 的 pane %s 停在 Automatic continue stopped，%s 才送過「繼續」，不再送" % (key, pane, continued[pane]))
                continue
            if pane in continued and not paused and revivable(c["dispatch"]):
                self.log("-- %s 的 pane %s 送「繼續」%s 後仍停住，不再送，交給重派" % (key, pane, continued[pane]))
                continue
            rc, out, err = self.act(runtime.prompt("繼續", "nowait", card=key, dispatch=path))
            if rc != 0:
                self.log("?? %s 的 pane %s 停在 Automatic continue stopped，送「繼續」失敗：%s" % (key, pane, (err or out)[:200]))
                continue
            continued[pane] = self.now.isoformat(timespec="seconds")
            self.woke(pane)
            self.log("ok   %s 的 pane %s 停在 Automatic continue stopped，送了「繼續」" % (key, pane))
            if not self.dry:
                self.confirm_sent(key, "繼續")

    def confirm_sent(self, key, text):
        """送出後的輸入框檢查（submit.check）；補了 Enter 字仍在框裡時記一行 ?? 含 pane id。"""
        result, pane = submit.check(self.state, key, text, self.run, self.act, time.sleep)
        if result == "stuck":
            self.log("?? %s 的 pane %s 補按了 Enter，輸入框仍是剛送的「%s」，到 pane 看一下" % (key, pane, text))

    def submit_sweep(self, live):
        """閒著的 pane 輸入框裡還是 opsx 送的那句（dispatch 條目的 last_prompt）就補按 Enter，再看一次：框不再是那句才清 last_prompt，
        還是那句記一行 ??。超過 REDISPATCH_MINUTES 的 last_prompt 不補、直接清，免得之後人打出同一句被送出。
        一個 pane 一輪比對讀一次，跟同 pane 每個條目（session 與成員）的 last_prompt 比。
        session 條目（<repo>/@<feature>）不是卡，pane 的狀態取自派在同一個 pane 的卡；其中一張不是 idle 或 done 就不補。"""
        status = {}
        for c in live:
            if c["dispatch"] and c["dispatch"].get("pane"):
                status.setdefault(c["dispatch"]["pane"], set()).add(c["agent_status"])
        path = os.path.join(self.state, "dispatch.json")
        prompts, expired = {}, {}
        for key, entry in self.dispatch_file.items():
            if not entry.get("pane") or not entry.get("last_prompt"):
                continue
            if prompt_fresh(entry.get("last_prompt_at"), self.now):
                prompts.setdefault(entry["pane"], {})[key] = entry["last_prompt"]
            else:
                expired[key] = entry["last_prompt"]
        if expired and not self.dry:
            jsonfile.update(path, functools.partial(submit.forget, sent=expired))
        for pane, texts in prompts.items():
            if not status.get(pane) or not status[pane] <= {"idle", "done"}:
                continue
            result, matched = submit.nudge(pane, texts, self.run, self.act, time.sleep)
            if self.dry:
                continue
            if result == "entered":
                self.woke(pane)
                jsonfile.update(path, functools.partial(submit.forget, sent=matched))
            elif result == "stuck":
                self.log("?? %s 的 pane %s 補按了 Enter，輸入框仍是 opsx 送的那句，到 pane 看一下" % ("、".join(matched), pane))

    def handle_gate(self, c, top):
        """派出去的卡的第一個 open gate：照 gaterule.decide 的處置停 pane、通知人，或通知協調者 session 代跑或判斷。
        代跑與判斷都由協調者 session 做，這裡不跑建議裡的指令、不答 gate。"""
        w, key = c["waiting"], card_key(c)
        verdict = gaterule.decide(w)
        q = w.get("question") or ""
        if verdict[0] == "park" and chain.merged_into_main(top, self.workplan(top), verdict[1]):
            self.log("?? %s gate %s 等的 %s 已合進 main，不停 pane，要你回 gate：%s" % (key, w["gate_id"], verdict[1], q[:100]))
            self.notify_gate(c, w, "等的 %s 已合進 main，要你回" % verdict[1])
            return
        if verdict[0] == "park" and c["dispatch"].get("mode") == "interactive":
            # 互動卡的 pane 是使用者在用的：不停，題標成等那張卡，合進 main 那輪走上面的通知（D49）
            self.log("⏳ %s gate %s 等 %s，互動卡 pane 留著：%s" % (key, w["gate_id"], verdict[1], q[:100]))
            return
        if verdict[0] == "park":
            self.log("⏳ %s gate %s 等 %s，先停 pane，有卡合進 main 那輪再派：%s" % (key, w["gate_id"], verdict[1], q[:100]))
            rc, _, _ = self.act(["opsx", "stop", c["slug"], "--repo", top, "--by", "coordinate"])
            if rc == 0:
                # 互動卡不會停到這裡；記 mode 是讓這支 PR 之前停下的互動卡（舊紀錄）照 D39 重派回互動
                self.memo["_parked"][key] = {"at": self.now.isoformat(timespec="seconds"), "gate": w["gate_id"],
                                             "merged": merged_prs(self.workplan(top)), "waits_on": verdict[1],
                                             "mode": keep_mode(c["dispatch"])}
            return
        if verdict[1] == "terminal":
            pane = c["dispatch"].get("pane")
            self.log("?? %s 在 pane %s 等終端機輸入（autopilot 不該問 pane），要人看" % (key, pane))
            self.notify(c, "blocked", pane, "在終端機等輸入", "pane %s：%s" % (pane, one_line(q)),
                        scope=session_scope(c))
            return
        self.gate_human(c, w, verdict)

    def gate_human(self, c, w, verdict):
        """gaterule 回留給人、協調者代跑或協調者判斷的題：照 GATE_HUMAN 記一行並通知。
        coordinate 會代跑的題由 run_mechanical 跑、子程序作答，判斷題由 wake_one_shot 交一次性，都只記一行、不通知任何人。
        白名單形狀但沒有 sandbox-exec、卡的 worktree 不在、或上次跑完答不進去的，照一般代跑題通知協調者（D16、D19、D21）。"""
        q = w.get("question") or ""
        # 子 change 的 c 是 <主>/<子>，標籤照 run_mechanical 帶子 change，worktree 看主卡的派工條目（D28）
        label = card_key(c)
        wt = (self.dispatch_file.get("/".join(label.split("/")[:2])) or {}).get("worktree")
        if verdict == ("coordinator", "run") and mechrun.runnable(w.get("recommended"), wt, self.state, label, w["gate_id"]) is not None:
            self.log("-- %s gate %s 是白名單指令，coordinate 代跑：%s" % (card_key(c), w["gate_id"], w.get("recommended")))
            return
        out = self.ring3_out.get((label, w["gate_id"]))
        if verdict == ("coordinator", "run") and out is not None:
            # 交出去的題下一輪以使用者的題出現；gates.md 改不了的題不會出現，現在就通知（D27）
            if out:
                self.notify_gate(c, w, "ring3 不自動跑，gates.md 又改不了：%s" % out)
            return
        if verdict == ("coordinator", "run") and mechshape.auto_ring3(w.get("recommended"), wt) is not None:
            self.log("-- %s gate %s 是 ring3，coordinate 自動跑：%s" % (card_key(c), w["gate_id"], w.get("recommended")))
            return
        pick = w.get("recommended") or (w.get("options") or [None])[0] or ""
        line, why = GATE_HUMAN["coordinator-" + verdict[1] if verdict[0] == "coordinator" else verdict[1]]
        self.log(line % {"key": card_key(c), "gate": w["gate_id"], "q100": q[:100], "q120": q[:120], "pick60": pick[:60],
                         "rec100": (w.get("recommended") or "")[:100],
                         "opts60": "、".join(w.get("options") or [])[:60]})
        # 協調者的待辦送不到時不各發桌面：斷線通知一次帶待辦件數（watch_reachability，D7）
        if verdict != ("coordinator", "judge"):
            self.notify_gate(c, w, why, desktop=verdict[0] != "coordinator")

    def open_stale_wait_gate(self, c, top):
        """停在等背景工作超過上限的卡開一個 decision gate；同一次停住（同一個 stopped.at）開過就不再開，答過也不開。
        這輪不通知：下一輪 collect 讀到 open gate，handle_gate 照規則通知。
        這輪 check_args 剛 relaunch 過這個 pane 就不看：collect 的 agent_status 是動手前讀的，已經過時。"""
        last = self.memo["_relaunched"].get(self.pane_chain(c)[-1])
        if last and last["at"] == self.now.isoformat(timespec="seconds"):
            return
        card_dir = os.path.join(top, "openspec", "changes", c["slug"])
        gate_id = stale_wait_gate(c, self.now, card_dir)
        if gate_id is None:
            return
        gates_path = os.path.join(card_dir, "gates.md")
        if late.gate_status(gates_path, gate_id) is not None:
            return
        key, s, hours = card_key(c), c["stopped"], STALE_WAIT_SECONDS // 3600
        if self.dry:
            self.log("DRY 開 gate %s（%s 停在%s超過 %d 小時）" % (gate_id, key, s["reason"], hours))
            return
        text = (
            "## %s\ntype: decision\nstatus: open\nopened_at: %s\n"
            "問題: 卡停在%s超過 %d 小時、agent 閒著，背景工作要怎麼處理？\n"
            "已確認: 停住紀錄時間 %s；Stop hook 只在 Stop 時算 %d 秒上限，agent 閒著不會再算\n"
            "選項: 接著做（背景工作已不算在跑） (Recommended) | 停掉背景工作再接站\n"
            "建議: 回答後 agent 接著做這站；背景工作不該再跑才選停掉。\n"
            "證據: %s\n風險: 停掉的話背景工作做到一半的結果會丟。\n預設: 不回答就一直停著\n"
        ) % (gate_id, self.now.isoformat(timespec="seconds"), s["reason"], hours, s["at"], STALE_WAIT_SECONDS,
             os.path.join(self.state, "stop-said", "%s-%s" % (c["repo"], c["slug"])))
        if self.write_gate(c, gates_path, gate_id, text):
            self.log("?? %s 停在%s超過 %d 小時，開 gate %s" % (key, s["reason"], hours, gate_id))

    def session_siblings(self, key, top):
        """同 feature 還活著的其他卡的 key（chain.session_siblings）。"""
        repo, slug = key.split("/", 1)
        return ["%s/%s" % (repo, s) for s in chain.session_siblings(top, repo, slug, self.dispatch_file)]

    def redispatch_feature(self, c, top, why):
        """session 的 pane 不在了：只停 session 條目 <repo>/@<feature>，再整個 feature 重派一次。memo 以同一個 key 記。
        成員條目不動：還是 stopped 的就是人停的，dispatch --feature 會跳過它。"""
        feature = c["dispatch"]["feature"]
        key = "%s/@%s" % (c["repo"], feature)
        last = self.memo["_redispatched"].get(key)
        if last and self.now - datetime.datetime.fromisoformat(last) < datetime.timedelta(minutes=REDISPATCH_MINUTES):
            self.log("-- %s %s，%d 分鐘內重派過，這輪不再派" % (key, why, REDISPATCH_MINUTES))
            # 這一輪剛重派過（同 feature 的第二張卡走到這裡）不算又掛了
            if key not in self.redispatched_now:
                self.notify(c, "dead", last, "重派後 %d 分鐘內又掛了" % REDISPATCH_MINUTES,
                            "pane %s：%s；看板上重派或停掉" % (c["dispatch"].get("pane"), why), scope=key)
            return
        if "agent" not in c["dispatch"]:
            self.log("?? %s %s，但 dispatch.json 沒記 agent，不知道派給誰" % (key, why))
            return
        try:
            plan = chain.feature_plan(top, feature)
        except SystemExit as e:
            self.log("?? %s 算不出能交給 session 的卡，不重派：%s" % (key, e))
            return
        only = self.session_split(c["repo"], feature, plan)[0]
        if not only:
            self.log("-- %s 現在沒有能交給 session 的卡（單卡派過或人停的不算），不重派" % key)
            return
        failed = self.redispatch_failed(key)
        if failed:
            self.log(self.failed_line(key, failed))
            return
        self.log("!! %s %s，停 session 後整個 feature 重派" % (key, why))
        self.act(["opsx", "stop", "@" + feature, "--repo", top, "--by", "coordinate"])
        rc, _, err = self.act(["opsx", "dispatch", "--feature", feature, "--only", ",".join(only), "--agent", c["dispatch"]["agent"], "--mode", keep_mode(c["dispatch"]), "--repo", top])
        if rc != 0:
            self.dispatch_failed(c, key, err, "重派開不了 session",
                                 "pane %s：%s；opsx dispatch --feature 失敗：%s；看板上重派或停掉" % (c["dispatch"].get("pane"), why, one_line(err)[:150]), scope=key)
            return
        self.dispatch_ok(key)
        self.memo["_redispatched"][key] = self.now.isoformat(timespec="seconds")
        self.redispatched_now.add(key)
        self.args_checked.add(key)
        self.count_reopened(c)

    def pane_chain(self, c):
        """從卡自己的條目沿 via 往上到代管 pane 的根條目，加上 session 條目；最後一筆是根。
        fan-out 子卡 via 父卡、成員卡 via @<feature>，pane 與它的 settings 檔、relaunch 標記都屬於根。"""
        keys, k = [], card_key(c)
        while k in self.dispatch_file and k not in keys:
            keys.append(k)
            via = self.dispatch_file[k].get("via")
            if not via:
                break
            k = "%s/%s" % (c["repo"], via)
        scope = session_scope(c)
        if scope and scope not in keys:
            keys.append(scope)
        return keys or [card_key(c)]

    def relaunching(self, c):
        """opsx relaunch 正在重開這張卡的 pane：回 (條目 key, relaunching_at)，否則 None。
        過了 RELAUNCH_MINUTES 的是被 kill 的 relaunch 留下的，不算。"""
        for k in self.pane_chain(c):
            entry = self.dispatch_file.get(k) or {}
            at = parse_relaunching_at(k, entry, self.now)
            if at and self.now - at < datetime.timedelta(minutes=RELAUNCH_MINUTES):
                return k, entry["relaunching_at"]
        return None

    def bad_dispatch(self, c, e):
        """卡的 dispatch.json 欄位格式不合：這輪不對它做死了沒、在不在 relaunch、重派的判斷，記 ?? 並通知。
        同一張卡、欄位、原值只通知一次；沒有人修之前每輪都會記 ??。"""
        self.log("?? %s %s，這輪不處理這張卡" % (card_key(c), e))
        self.notify(c, "bad-dispatch", "%s/%s=%s" % (e.key, e.field, json.dumps(e.value, ensure_ascii=False)), "dispatch.json 欄位不合", one_line(str(e)))

    def redispatch(self, c, top, why):
        if self.slot_full(c, why):
            return
        if c["dispatch"].get("feature"):
            self.redispatch_feature(c, top, why)
            return
        key = card_key(c)
        last = self.memo["_redispatched"].get(key)
        if last and self.now - datetime.datetime.fromisoformat(last) < datetime.timedelta(minutes=REDISPATCH_MINUTES):
            self.log("-- %s %s，%d 分鐘內重派過，這輪不再派" % (key, why, REDISPATCH_MINUTES))
            if key not in self.redispatched_now:
                self.notify(c, "dead", last, "重派後 %d 分鐘內又掛了" % REDISPATCH_MINUTES,
                            "pane %s：%s；看板上重派或停掉" % (c["dispatch"].get("pane"), why))
            return
        if "agent" not in c["dispatch"]:
            self.log("?? %s %s，但 dispatch.json 沒記 agent，不知道派給誰" % (key, why))
            return
        failed = self.redispatch_failed(key)
        if failed:
            self.log(self.failed_line(key, failed))
            return
        self.log("!! %s %s，stop 後重派" % (key, why))
        self.act(["opsx", "stop", c["slug"], "--repo", top, "--by", "coordinate"])
        rc, _, err = self.act(["opsx", "dispatch", c["slug"], "--agent", c["dispatch"]["agent"], "--mode", keep_mode(c["dispatch"]), "--kind", c["kind"], "--repo", top])
        if rc != 0:
            # 卡已經 stop 成協調者停，之後由 dispatch_new 重派；記下時刻與次數，它才不每輪重試
            self.dispatch_failed(c, key, err, "重派開不了",
                                 "pane %s：%s；opsx dispatch 失敗：%s；看板上重派或停掉" % (c["dispatch"].get("pane"), why, one_line(err)[:150]))
            return
        self.dispatch_ok(key)
        self.memo["_redispatched"][key] = self.now.isoformat(timespec="seconds")
        self.redispatched_now.add(key)
        self.args_checked.add(self.pane_chain(c)[-1])
        self.count_reopened(c)

    def revive(self, c, top):
        """autopilot 單卡的進行中保底：補起 drive（restart_drive），看板上「等協調者」滿 REDISPATCH_MINUTES 就重派，
        重派 REVIVE_LIMIT 次仍卡住改通知一次。重開次數記著當時的站別，站別往前或卡離開進行中／等待中才歸零：重派後新 pane 一時在工作不算恢復。
        有 open gate 的卡卡在 gate 上，重開 pane 解不了，不重開；drive 以交回人收工的卡也不重開。
        session 成員、fan-out 子卡與互動模式本來就沒有 drive；停在 propose 的討論卡不往下推。"""
        d, key = c["dispatch"], card_key(c)
        if d.get("mode") not in ("autopilot", "drive") or d.get("via") or d.get("feature"):
            return
        # 討論卡要停在 propose 完；propose 完被派去 apply 的（有 tasks.md）就是一般 autopilot 卡
        if stops_at_propose(c) and not os.path.isfile(os.path.join(c["path"], "tasks.md")):
            return
        if c["mr"] and c["mr"].get("stuck"):
            # MR 卡住歸 MR 卡住那條路：交回 agent 或通知人。這裡再補 drive 或重開會跟它搶同一個 pane，drive 的 babysit 也沒有次數上限
            self.memo["_stuck"].pop(key, None)
            return
        if mr_unknown(c["mr"]):
            # 計時照走：查得到之後若還卡著，不必再等滿 REDISPATCH_MINUTES
            self.log("-- %s MR 狀態查不到，這輪不重開" % key)
            since = self.memo["_mr_unknown"].setdefault(key, self.now.isoformat(timespec="seconds"))
            if self.now - datetime.datetime.fromisoformat(since) >= datetime.timedelta(minutes=REDISPATCH_MINUTES):
                self.notify(c, "mr-unknown", since, "MR 狀態一直查不到",
                            "%d 分鐘以上查不到 MR 狀態（%s），卡不重開；看 glab 能不能用" % (REDISPATCH_MINUTES, one_line(c["mr"].get("error") or "快取沒有 stuck 欄位")[:150]))
            return
        self.memo["_mr_unknown"].pop(key, None)
        self.restart_drive(c, top)
        # drive 活著（死的 drive 在呼叫端已重派）就由它推進，可能正睡著等下一次輪詢；重開會連 drive 一起停掉（D48）
        if d.get("drive_pid") is not None:
            self.memo["_stuck"].pop(key, None)
            return
        # 派出去還在 explore／grill／propose 的卡 hold 是 null，pane 在工作時在進行中、閒著時在待指派，閒著就算卡住
        pre_apply = c["stage"] in PRE_APPLY and c["section"] in ("待指派", "進行中")
        stuck = c["hold"] == "等協調者" or (pre_apply and c["agent_status"] in ("idle", "done"))
        rec = self.revived_rec(c)
        # 往回退不歸零：review 重開 2 次後被退回 apply 又從 0 算，來回幾次就永遠不通知人（D51）。紀錄留著到過最遠的站
        moved = rec and rec["stage"] != c["stage"] and not moved_back(rec["stage"], c["stage"])
        if rec and (moved or not (pre_apply or c["section"] in ("進行中", "等待中"))):
            self.drop_revived(key)
            rec = None
        # drive 交回人的卡在等人，重開會把它推下去
        if not stuck or c["open_gates"] or d.get("drive_ended") == "交回人":
            self.memo["_stuck"].pop(key, None)
            return
        since = self.memo["_stuck"].setdefault(key, self.now.isoformat(timespec="seconds"))
        # 這輪剛補起 drive：補 drive 比重開輕（D2），先讓它推，下輪還卡住再重開；同一輪重開會把剛補的 drive 停掉（D50）。
        # 這輪剛開 drive-down 的卡也一樣：題要人看，重派會再起一支 drive
        if key in self.drove_now:
            return
        minutes =(self.now - datetime.datetime.fromisoformat(since)).total_seconds() // 60
        if minutes < REDISPATCH_MINUTES:
            return
        revived = rec["n"] if rec else 0
        if revived >= REVIVE_LIMIT:
            self.log("?? %s 等協調者 %d 分鐘，重開 %d 次仍卡住，要人看" % (key, minutes, revived))
            self.notify(c, "stuck-revive", str(revived), "重開 %d 次仍卡住" % revived,
                        "等協調者 %d 分鐘，pane %s；看板上看它卡在哪" % (minutes, d.get("pane")))
            return
        if self.slot_full(c, "等協調者 %d 分鐘" % minutes):
            # 等名額的時間不算卡住：計時停在剛滿 REDISPATCH_MINUTES，名額一空就重開
            self.memo["_stuck"][key] = (self.now - datetime.timedelta(minutes=REDISPATCH_MINUTES)).isoformat(timespec="seconds")
            return
        if pre_apply:
            # explore／grill／propose 的 context 在 session 裡，relaunch 接回原 session；重派會開新 session 從頭讀卡
            last = self.memo["_relaunched"].get(key)
            if last and not last["ok"] and self.now - datetime.datetime.fromisoformat(last["at"]) < datetime.timedelta(minutes=RELAUNCH_MINUTES):
                self.log("-- %s relaunch %s 失敗過，%d 分鐘內不再試" % (key, last["at"], RELAUNCH_MINUTES))
                return
            self.log("-- %s 停在 %s、閒了 %d 分鐘，relaunch 接回原 session" % (key, c["stage"], minutes))
            rc, out, err = self.act(["opsx", "relaunch", c["slug"], "--repo", top])
            if rc != 0:
                # 只記失敗，跟 check_args 共用節流；記成功會讓 check_args 把之後丟了 --settings 當成 relaunch 沒修好
                self.memo["_relaunched"][key] = {"at": self.now.isoformat(timespec="seconds"), "ok": False}
                self.log("?? %s relaunch 失敗：%s" % (key, one_line(err or out)[:200]))
                self.notify(c, "relaunch", c["stage"], "relaunch 失敗",
                            "pane %s 留著沒關，到 pane 看" % d.get("pane"), scope=key)
                return
            self.woke(d.get("pane"))
            self.count_reopened(c)
        else:
            self.redispatch(c, top, "等協調者 %d 分鐘" % minutes)
            if key not in self.redispatched_now:
                return
        stage = rec["stage"] if rec and moved_back(rec["stage"], c["stage"]) else c["stage"]
        # start 留 null：下一輪看到的 started_at 是這次重開留下的，由 revived_rec 記下
        self.memo["_revived"][key] = {"n": revived + 1, "stage": stage, "start": None}
        self.memo["_stuck"][key] = self.now.isoformat(timespec="seconds")

    def revived_rec(self, c):
        """這張卡的重開紀錄 _revived。紀錄的 start 是協調者看過的條目 started_at：
        start 是 null（協調者剛重開過，或升級前沒有這欄的紀錄）就記下這輪的 started_at；
        started_at 換成別的值是人重派了，刪掉紀錄、從 0 算。"""
        key = card_key(c)
        rec = self.memo["_revived"].get(key)
        if rec is None:
            return None
        started = c["dispatch"].get("started_at")
        if rec.get("start") is None:
            rec["start"] = started
        elif rec["start"] != started:
            self.log("-- %s 的條目被重派過（started_at %s → %s），重開次數從 0 算" % (key, rec["start"], started))
            self.drop_revived(key)
            return None
        return rec

    def drop_revived(self, key):
        del self.memo["_revived"][key]
        for k in [k for k in self.memo["_notified"] if k.startswith("%s/stuck-revive/" % key)]:
            del self.memo["_notified"][k]

    def dead_pane(self, c, top):
        """畫面看得出 pane 死掉（dead_reason）就在原 worktree 重派。跟 revive 共用 redispatch 的節流與名額，
        也共用 _revived 的重開次數：重開 REVIVE_LIMIT 次仍死掉改通知一次，不再重派。"""
        key = card_key(c)
        why = self.dead_reason(c)
        if why is None:
            return
        rec = self.revived_rec(c)
        revived = rec["n"] if rec else 0
        if revived >= REVIVE_LIMIT:
            self.log("?? %s %s，重開 %d 次仍卡住，要人看" % (key, why, revived))
            self.notify(c, "stuck-revive", str(revived), "重開 %d 次仍卡住" % revived,
                        "pane %s：%s；看板上看它卡在哪" % (c["dispatch"].get("pane"), why))
            return
        self.redispatch(c, top, why)
        if key in self.redispatched_now:
            self.memo["_empty_prompt"].pop(key, None)
            stage = rec["stage"] if rec and moved_back(rec["stage"], c["stage"]) else c["stage"]
            self.memo["_revived"][key] = {"n": revived + 1, "stage": stage, "start": None}

    def dead_reason(self, c):
        """這輪畫面說 pane 死掉的原因，沒死或不該由這裡重派回 None；順便維護停在空提示的起算時刻 _empty_prompt。
        只管 autopilot 單卡（revivable）；有 open gate、等背景工作、這輪剛叫醒（woken）的不算。
        revive 刻意不動的 drive 交回人、MR 卡住的卡這裡也不動。"""
        d, key = c["dispatch"], card_key(c)
        pane = d.get("pane")
        kind = self.screens[pane] if pane in self.screens else None
        eligible = (kind is not None and revivable(d) and not c["open_gates"] and c["hold"] != "等背景工作"
                    and pane not in self.woken and not d.get("drive_ended")
                    and not (c["mr"] and c["mr"].get("stuck")) and not mr_unknown(c["mr"]))
        # 等 CI、等別張卡合併的 hold 是在等外面，閒著不算死；只有沒在等任何東西（等協調者）的才算。
        # drive 活著時可能正睡著等下一次輪詢，重派會連它一起停掉，跟 revive 一樣交給 drive
        empty = (kind == "empty_prompt" and c["hold"] == "等協調者" and c["stage"] in EMPTY_PROMPT_STAGES
                 and d.get("drive_pid") is None)
        if not (eligible and empty):
            self.memo["_empty_prompt"].pop(key, None)
        if not eligible:
            return None
        # 暫停時顯示過上限，恢復後畫面正常或在等外面的 pane 已經自己續上了；drive 活著的交給 drive，同空提示那條
        if (pane in self.limit_over and kind in ("usage_limit", "empty_prompt") and c["hold"] == "等協調者"
                and d.get("drive_pid") is None):
            return "用量上限已過"
        if kind == "login_changed":
            return "login changed"
        last = self.memo["_continued"].get(pane)
        if kind == "auto_continue" and last and continue_due(last, self.now):
            return "繼續後仍停住（%s 送過）" % last
        if not empty:
            return None
        since = self.memo["_empty_prompt"].setdefault(key, self.now.isoformat(timespec="seconds"))
        minutes = (self.now - datetime.datetime.fromisoformat(since)).total_seconds() // 60
        return "停在空提示 %d 分鐘" % minutes if minutes >= REDISPATCH_MINUTES else None

    def watch_waiting(self, c):
        """等待中的卡驗證它的 hold，不成立、最後動靜超過 WAITING_QUIET_MINUTES 或讀不出最後動靜就推協調者。去重鍵 waiting/<卡>/<hold>：
        同一張卡同一個 hold 只推一次，hold 變了或離開等待中就清掉舊鍵，下次再推。等合併與等 CI 的 MR 檢查在別處，這裡只管時限。"""
        prefix = "waiting/%s/" % card_key(c)
        hold = c["hold"] if c["section"] == "等待中" else None
        for k in [k for k in self.memo["_notified"] if k.startswith(prefix) and k != prefix + str(hold)]:
            del self.memo["_notified"][k]
        # 使用者往後排是人自己停的，等的是人重新派，協調者推了也沒事可做
        if hold is None or hold == "使用者往後排":
            return
        minutes = self.quiet_minutes(c)
        pane = c["dispatch"].get("pane") if c["dispatch"] else None
        # 「等協調者：<原因>」是沒有 skill 能自己處理的卡，跟沒寫原因的等協調者一樣沒有人在接
        if hold.startswith("等協調者"):
            why = "沒有人在接"
        elif hold == "等背景工作" and pane in self.screens and pane not in self.agents_running:
            why = "輸入框上方沒有在跑的 agent"
        elif minutes is None:
            why = "時限沒法算"
        elif minutes > WAITING_QUIET_MINUTES:
            why = "超過 %d 分鐘沒動" % WAITING_QUIET_MINUTES
        else:
            return
        moved = "最後動靜 %d 分鐘前" % minutes if minutes is not None else "讀不出最後動靜"
        # pr 5c 看到 `## 邏輯表` 已指到本卡就不重產，revive 也不重派這種卡（D3、D9），所以推播直接寫出修法
        todo = ("刪 report.md 的 ## 邏輯表 那一行，再跑 /opsx-workflow:pr %s" % c["slug"]
                if hold.startswith("等協調者：邏輯表") else "看板上看它卡在哪")
        self.send_notification(prefix + hold, "[%s] 等待中：%s" % (card_key(c), hold),
                               "%s，%s；pane %s，%s" % (why, moved, pane, todo))

    def quiet_minutes(self, c):
        """最後動靜離現在幾分鐘（取整）：collect 的 last_moved_at，沒有就用 dispatch 的 started_at；都沒有記 ?? 回 None。"""
        at = c["last_moved_at"] or (c["dispatch"].get("started_at") if c["dispatch"] else None)
        if not at:
            self.log("?? %s 在等待中（%s），讀不出最後動靜，推協調者（同一個 hold 一次）" % (card_key(c), c["hold"]))
            return None
        return int((self.now - datetime.datetime.fromisoformat(at)).total_seconds() // 60)

    def restart_drive(self, c, top):
        """該有 drive 卻沒有就補起來，不算重開；補過一次就等 drive_pid 出現，不再補。不補的：drive 還在、MR 可以合併、
        drive 自己收工（dispatch.json 的 drive_ended：交回人、拆卡、已合併這類）。MR 卡住的卡 revive 不會叫到這裡，歸 hand_back。
        --bg 回 0 不代表 drive 活著：補過之後下一輪還是沒有 drive_pid，或補不起來，記 ?? 並通知 lead 一次。
        補的 drive 沒起來時在卡的 gates.md 開 drive-down gate，卡進待處理；開過就不再補，等人看。drive_pid 出現過才重新算。"""
        d, key = c["dispatch"], card_key(c)
        down = "%s/drive-down/" % key
        if d.get("drive_pid") is not None:
            self.memo["_drove"].pop(key, None)
            for k in [k for k in self.memo["_notified"] if k.startswith(down)]:
                del self.memo["_notified"][k]
            return
        if (d.get("drive_ended") or (c["mr"] and c["mr"]["state"] == "ready")
                or any(k.startswith(down) for k in self.memo["_notified"])):
            return
        drove = self.memo["_drove"].get(key)
        drive_log = os.path.join(self.state, "drive-%s-%s.log" % (c["repo"], c["slug"]))
        # _drove 在 drive_pid 出現時就清掉，還在就是補過的 drive 從沒起來，隔多久都一樣（機器睡著時下一輪可能隔很久）
        if drove:
            self.drive_down(c, top, drove, "%s 補過 drive，下一輪仍沒有 drive_pid" % drove, "補的 drive 沒起來",
                            "pane %s；drive 的 log：%s" % (d.get("pane"), drive_log))
            return
        # 補 drive 會叫醒 pane，跟派新卡共用每輪派數與進行中上限
        idle = d.get("pane") not in self.busy_panes
        if self.drives_started >= MAX_DISPATCH:
            self.log("-- 這輪派滿 %d 張，%s 的 drive 下輪補" % (MAX_DISPATCH, key))
            return
        if idle and self.slots_used() >= self.max_working:
            self.log("-- 同時在跑 %d 個 pane，達上限 %d，%s 的 drive 下輪補" % (self.slots_used(), self.max_working, key))
            return
        self.log("-- %s 沒有 drive，補起 drive" % key)
        rc, out, err = self.act(["opsx", "drive", c["slug"], "--repo", top, "--bg"])
        self.drives_started += 1
        if rc == 0:
            self.memo["_drove"][key] = self.now.isoformat(timespec="seconds")
            self.drove_now.add(key)
            if idle:
                self.opened += 1
            return
        why = one_line(err or out)[:200]
        self.drive_down(c, top, self.now.isoformat(timespec="seconds"), "opsx drive --bg 失敗：%s" % why, "補 drive 起不來", why)

    def drive_down(self, c, top, at, confirmed, title, body):
        """drive 補不起來（--bg 失敗，或補過下一輪仍沒有 drive_pid）：開 drive-down gate、卡進待處理、通知一次。
        通知鍵記在 drive-down/ 底下，restart_drive 看到就不再補，drive_pid 出現過才重新算。"""
        key = card_key(c)
        gate_id = "drive-down-" + datetime.datetime.fromisoformat(at).strftime("%Y%m%d%H%M%S")
        drive_log = os.path.join(self.state, "drive-%s-%s.log" % (c["repo"], c["slug"]))
        # revive 這輪不重派（D50）：collect 的 open_gates 看不到這輪才開的題；鎖被占、題沒開成時也一樣，題下一輪再開
        self.drove_now.add(key)
        # gate 沒寫成就不通知、不記鍵：通知鍵在，restart_drive 就不再補也不再開
        if not self.open_drive_down_gate(c, top, gate_id, confirmed, drive_log):
            return
        self.log("?? %s %s，開 gate %s" % (key, title, gate_id))
        self.notify(c, "drive-down", at, title, body)
        # 下一輪 handle_gate 讀到這個 gate 時當成已通知，不再送一次
        sent = self.memo["_notified"].get("%s/drive-down/%s" % (key, at))
        if sent is not None:
            self.memo["_notified"]["%s/gate/%s" % (key, gate_id)] = sent

    def open_drive_down_gate(self, c, top, gate_id, confirmed, drive_log):
        """補的 drive 起不來：在卡的 gates.md 開一個交人的 gate（gaterule.STUCK_GATE），卡進待處理。
        只有 gates.md.lock 拿不到時回 False；dry、題已在、卡目錄不在都照舊回 True。"""
        card_dir = os.path.join(top, "openspec", "changes", c["slug"])
        gates_path = os.path.join(card_dir, "gates.md")
        if self.dry or late.gate_status(gates_path, gate_id) is not None:
            return True
        if not os.path.isdir(card_dir):
            self.log("?? %s 的卡目錄不在（collect 之後歸檔或刪了），gate %s 沒開" % (card_key(c), gate_id))
            return True
        return self.write_gate(c, gates_path, gate_id, (
            "## %s\ntype: decision\nstatus: open\nopened_at: %s\n"
            "問題: 協調者補 drive 起不來，協調者不再補，這張卡要怎麼接？\n"
            "已確認: %s\n"
            "選項: 看過 drive 的 log、手動起 drive（opsx drive %s --repo %s） | 停掉這張卡\n"
            "證據: %s\n風險: 沒有 drive 就沒人推這張卡往下一站\n預設: 不回答就一直停著，協調者不再補 drive\n"
        ) % (gate_id, self.now.isoformat(timespec="seconds"), confirmed, c["slug"], top, drive_log))

    def slot_full(self, c, why):
        """重派或 relaunch 要開或叫醒的 pane 佔進行中名額，滿了這輪不動、記 log 回 True。
        卡自己的 pane 還在工作的，換掉不多佔，不擋。"""
        if c["dispatch"].get("pane") in self.busy_panes or self.slots_used() < self.max_working:
            return False
        self.log("-- 同時在跑 %d 個 pane，達上限 %d，%s %s，等名額" % (self.slots_used(), self.max_working, card_key(c), why))
        return True

    def count_reopened(self, c):
        """重派成功開了新 pane。舊 pane 在 busy_panes 裡（drive 死了、agent 還在）時 stop 關掉它再開一個，不多佔名額；
        不在 busy_panes 裡的（agent 死了、卡在等外部、舊條目沒記 worktree、pane id 被重用）新 pane 多佔一個名額。"""
        if c["dispatch"].get("pane") not in self.busy_panes:
            self.opened += 1

    def check_args(self, c, top):
        """pane 裡的 claude 丟了 dispatch 給的 --settings（herdr 還原 pane、手動 resume）就 opsx relaunch。
        只看 autopilot 或 drive 的 claude、idle 或 blocked、settings 檔在的卡；session 成員共用 pane，一輪只看一次。
        讀不到、判不了、relaunch 失敗都記 ?? 並通知，不改走 stop 加重派：那會開新 session、丟掉原本的 context。"""
        d = c["dispatch"]
        if d.get("mode") not in ("autopilot", "drive") or d.get("agent") != "claude" or c["agent_status"] not in ("idle", "blocked"):
            return
        # 這輪叫醒、重派過的 pane 已記在 args_checked：collect 的 agent_status 是動手前讀的，已經過時
        key = self.pane_chain(c)[-1]
        if key in self.args_checked:
            return
        self.args_checked.add(key)
        # launch_args 用根條目的 herdr 名（單卡是 slug，session 是 feature 名）與 mode 命名 settings 檔；fan-out 會把父卡的 drive 轉成子卡的 autopilot。
        # 根條目不在 dispatch.json 時（session 條目已被拿掉），用卡自己的條目
        name = key.split("/", 1)[1].lstrip("@")
        mode = (self.dispatch_file.get(key) or d)["mode"]
        settings = os.path.join(self.state, "settings", "%s-%s-%s.json" % (c["repo"], name, mode))
        if not os.path.isfile(settings):
            return
        last = self.memo["_relaunched"].get(key)
        if last and not last["ok"] and self.now - datetime.datetime.fromisoformat(last["at"]) < datetime.timedelta(minutes=RELAUNCH_MINUTES):
            self.log("-- %s relaunch %s 失敗過，%d 分鐘內不再試" % (key, last["at"], RELAUNCH_MINUTES))
            return
        pane = d["pane"]
        rc, out, err = self.process_info(pane)
        if rc != 0:
            self.args_unknown(c, key, pane, "unknown", "herdr pane process-info 失敗（rc %d）：%s" % (rc, (err or out).replace("\n", " ")[:200]))
            return
        try:
            lost = args_lost(claude_argv(json.loads(out)), settings)
        except ValueError as e:
            self.args_unknown(c, key, pane, "unknown", str(e))
            return
        if not lost:
            for k in [k for k in self.memo["_notified"] if k.startswith(key + "/args/")]:
                del self.memo["_notified"][k]
            if last and last["ok"]:
                del self.memo["_relaunched"][key]
            return
        if last and last["ok"]:
            # 上一次 relaunch 回 0 卻沒把參數帶回來：再 relaunch 只會一再對 pane 送 Esc、/exit，等人看過、參數判讀正常一次才再試
            self.args_unknown(c, key, pane, "unfixed", "relaunch 後仍沒帶 --settings %s（上次 relaunch %s）" % (settings, last["at"]))
            return
        self.log("!! %s pane %s 的 claude 沒帶 --settings %s，relaunch" % (key, pane, settings))
        rc, out, err = self.act(["opsx", "relaunch", c["slug"], "--repo", top])
        at = self.now.isoformat(timespec="seconds")
        self.memo["_relaunched"][key] = {"at": at, "ok": rc == 0}
        if rc == 0:
            self.woke(pane)
        else:
            self.log("?? %s opsx relaunch 失敗，%d 分鐘內不再試：%s" % (key, RELAUNCH_MINUTES, (err or out).replace("\n", " ")[:200]))
            self.notify(c, "relaunch", at, "relaunch 失敗", "pane %s 留著沒關，到 pane 看；%d 分鐘後 coordinator 再試" % (pane, RELAUNCH_MINUTES),
                        scope=key)

    def args_unknown(self, c, key, pane, reason, why):
        """reason 是 unknown（判不了）或 unfixed（relaunch 沒修好），兩件事各通知一次。"""
        self.log("?? %s pane %s 的啟動參數判不了，不 relaunch：%s" % (key, pane, why))
        self.notify(c, "args", "%s/%s" % (pane, reason), "啟動參數判不了", "pane %s：%s" % (pane, one_line(why)), scope=key)

    def settle_parked(self, cards):
        """人手動重派了的 parked 卡不再由這裡管。人在板上把那個 gate 答掉了，記成已答，
        dispatch_new 照派卡規則重派：卡是 coordinator 停的，不重派就沒有 agent 讀得到答案。"""
        for c in cards:
            key = card_key(c)
            parked = self.memo["_parked"].get(key)
            if not parked:
                continue
            if c["dispatch"]:
                self.log("-- %s 已經又派出去，不再 parked" % key)
                del self.memo["_parked"][key]
            elif not parked.get("answered") and parked["gate"] not in [g["id"] for g in c["open_gates"]]:
                self.log("-- %s 等的 gate %s 被人答掉，記成已答，照派卡規則重派" % (key, parked["gate"]))
                parked["answered"] = True

    def woke(self, pane):
        """這輪叫醒了一個 pane（答 gate、送繼續、補按 Enter、relaunch）：它接著會工作，照佔名額，同一個 pane 只算一次。"""
        if pane:
            self.busy_panes.add(pane)
            self.woken.add(pane)

    def slots_used(self):
        """佔掉的派工名額：這輪開始時工作中的 pane，加上這輪新開的。"""
        return len(self.busy_panes) + self.opened

    def woken_by(self, key, parked, top):
        """喚醒 parked 的卡的 PR。gate 寫了 waits-on 就只認那張（卡名或 PR 名）是不是 merged，停下之前或之後合的都算；
        舊的 parked 記錄沒有 waits_on、或 waits-on 對不到 workplan 裡任何 PR 時，照停下之後任何新合併的 PR 都喚醒。"""
        prs = self.workplan(top)
        merged = merged_prs(prs)
        newly = [p for p in merged if p not in parked["merged"]]
        waits_on = parked.get("waits_on")
        if not waits_on:
            return newly
        pr = pr_of(prs, waits_on)
        if pr is None:
            if newly:
                self.log("?? %s 的 gate 等 %s，workplan 沒有這張卡或 PR，照任何新合併的 PR 喚醒" % (key, waits_on))
            return newly
        return [pr["name"]] if pr["name"] in merged else []

    def close_gone_released(self):
        """opsx release 放掉、herdr agent 清單裡已沒有它的 agent 的條目記 pane_closed_at：reap 收不到不在的 agent，
        不記的話 dispatch_new 與 opsx dispatch 會一直等它被收。跟 live_panes 一樣比 cwd，pane id 在但 cwd 不在條目的
        worktree 底下，是 herdr 把 id 重用給了別的 pane。relaunch 中的不動：claude 已 /exit，看起來就是不在。"""
        by_pane = {a.get("pane_id"): a for a in self.agents}
        at = self.now.isoformat(timespec="seconds")
        for key, entry in sorted(self.dispatch_file.items()):
            if not chain.released_waiting(entry):
                continue
            try:
                since = parse_relaunching_at(key, entry, self.now)
            except DispatchFieldError as e:
                self.log("?? %s %s，這輪不收它的 pane" % (key, e))
                continue
            if since and self.now - since < datetime.timedelta(minutes=RELAUNCH_MINUTES):
                self.log("-- %s 放掉了，但從 %s 起在 relaunch，不收 pane" % (key, entry["relaunching_at"]))
                continue
            if not entry.get("worktree"):
                self.log("?? %s 放掉的條目沒記 worktree，比不了 pane %s 的 cwd，這輪不收" % (key, entry.get("pane")))
                continue
            a = by_pane.get(entry.get("pane"))
            if a and chain.in_worktree(a, entry["worktree"]):
                continue
            if a:
                # id 已經是別人的 pane：原本的 pane 早就關了，再關會關掉別人的
                self.log("-- %s 放掉的 pane %s 已被 herdr 重用在別處，記成已收" % (key, entry["pane"]))
            else:
                # claude 退出後 pane 剩 shell 還開著，不關的話同一棵 worktree 會再開出第二個 pane；herdr 回錯當作已不在。
                # 人可能接手在那個 shell 裡跑別的程式，只剩 shell 或沒有前景行程才關
                rc, out, err = self.process_info(entry["pane"])
                busy = foreground_busy(out) if rc == 0 else None
                if rc != 0 and "pane_not_found" in out + err:
                    self.log("-- %s 放掉的 pane %s 已經不在 herdr，記成已收" % (key, entry["pane"]))
                elif busy is None:
                    self.log("?? %s 放掉的 pane %s 讀不到前景行程，不關：%s" % (key, entry["pane"], one_line(err or out)[:200]))
                    continue
                elif busy:
                    self.log("-- %s 放掉的 pane %s 有人在用（前景：%s），不關" % (key, entry["pane"], "、".join(busy)))
                    continue
                else:
                    self.log("-- %s 放掉的 pane %s 已不在 herdr agent 清單，關掉並記成已收" % (key, entry["pane"]))
                    self.act(runtime.close("pane", card=key, dispatch=os.path.join(self.state, "dispatch.json")))
            entry["pane_closed_at"] = at
            if not self.dry:
                jsonfile.update(os.path.join(self.state, "dispatch.json"), functools.partial(mark_pane_closed, key=key, at=at))

    def dispatch_new(self, cards, repo_paths):
        n = self.drives_started
        ranked = sorted((self.rank(c, repo_paths[c["repo"]]), i, c) for i, c in enumerate(cards))
        for _, _, c in ranked:
            key, top = card_key(c), repo_paths[c["repo"]]
            entry = self.dispatch_file.get(key)
            parked = self.memo["_parked"].get(key)
            # 收件匣的討論卡派去跑 explore 到 propose：還沒有 tasks.md 也派
            discuss = c["section"] == "收件匣" and stops_at_propose(c)
            requeued = not parked and coordinate_stopped(entry)
            if human_stopped(entry, parked):
                continue   # 人在板上停掉的就是往後排，parked 的卡 gate 答了也一樣
            if parked:
                # gate 由人答。還沒答：等的 PR 合了（不管是卡自己 /archive 標的，還是這裡收尾時標的）就通知人，不派。
                # 人答了（settle_parked 記成已答，或上一輪派失敗）就往下照派卡規則重派
                # propose 前被 park 的卡沒有 tasks.md，collect 分到收件匣
                if c["section"] not in ("待指派", "收件匣", "待處理", "進行中", "等待中"):
                    continue
                if not parked.get("answered"):
                    newly = self.woken_by(key, parked, top)
                    if newly:
                        self.log("?? %s 停下之後合進 main 的 PR：%s，等你回 gate %s 才重派" % (key, "、".join(newly), parked["gate"]))
                        self.notify(c, "gate", parked["gate"], "gate %s 等的 PR 合了，要你回" % parked["gate"],
                                    "看板：停下之後合進 main 的 PR：%s；回了這個 gate 才重派" % "、".join(newly))
                    continue
            elif key in self.woken_cards:
                continue   # 這輪收尾時已交給 session；collect 是收尾前讀的，還當它待指派
            elif requeued:
                # 協調者停的卡不管站別都重派：collect 把 explore 站的分到收件匣，沒有 tasks.md 的 agent 從所在站接著跑
                if c["section"] not in ("待指派", "收件匣"):
                    continue
            elif c["section"] != "待指派" and not discuss:
                continue
            elif c["dispatch"]:
                continue   # collect 認為已派出（條目沒停、沒放掉）：還在 explore／grill／propose、pane 沒在工作的卡也分到待指派，opsx dispatch 會拒
            failed = self.redispatch_failed(key)
            if failed:
                self.log(self.failed_line(key, failed))
                continue
            if never_dispatched(entry, parked, os.path.isfile(os.path.join(c["path"], "tasks.md")), discuss, c["mr"]):
                continue
            # 成環排在 session 代管之前：session 也開不了成環的卡，不先查的話這張卡只會一直記「由 session 做」
            features = read_features(os.path.join(top, "openspec", "workplan.yaml"))
            cycle = chain.dep_cycle(top, self.workplan(top), features, c["slug"])
            if cycle:
                self.log("?? %s 依賴成環：%s，改 workplan" % (key, " → ".join(cycle)))
                continue
            # parked 的卡是這裡自己停下的，重派是接回原本那個 pane 的工作；交給 session 的話，它的 worktree 會擋住 session。
            # 放掉後 worktree 還在的補卡也一樣，分支還 checkout 在那棵 worktree
            owner = None if parked or (entry and released_in_worktree(entry)) else self.session_owner(top, c["repo"], c["slug"])
            if owner:
                self.log("-- %s 屬於 feature %s，由那個 session 做，不單獨派" % (key, owner))
                continue
            missing = deps_unmet(top, c["slug"], self.workplan(top), features)
            if missing:
                self.log("⏳ %s 等 %s merged 才派" % (key, "、".join(missing)))
                continue
            if not AGENT_NAME.match(c["slug"]):
                self.log("-- %s 不是合法的 agent 名，跳過" % key)
                continue
            # opsx release 放掉、reap 還沒收的 pane 還在同一棵 worktree 上，先派會開出第二個 pane
            if entry and chain.released_waiting(entry):
                # 超過一輪還沒收：agent 停在 blocked 或一直 working，reap 不會收，要人去看
                if self.now - datetime.datetime.fromisoformat(entry["released_at"]) > datetime.timedelta(minutes=REDISPATCH_MINUTES):
                    status = {a.get("pane_id"): a.get("agent_status") for a in self.agents}.get(entry.get("pane"))
                    self.log("?? %s 放掉超過 %d 分鐘、pane %s 還沒收（agent %s）" % (key, REDISPATCH_MINUTES, entry.get("pane"), status))
                else:
                    self.log("-- %s 放掉了，等 reap 收 pane 才派" % key)
                continue
            # 排在等級與額度之前：已經有 pane 在做的卡不該吃掉這輪的額度
            holder = self.branch_holder(top, c["slug"])
            if holder:
                live = self.live_entry(holder)
                if live:
                    self.log("-- %s 的分支已經 checkout 在 %s，%s（pane %s）在做，不派" % (key, holder, live[0], live[1].get("pane")))
                else:
                    self.notify(c, "held", holder, "分支被 %s 佔著，沒有活的 pane" % holder, "收掉那棵 worktree，或手動派進去")
                    self.log("-- %s 的分支已經 checkout 在 %s，那棵 worktree 沒有活的 pane，不派，等人處理" % (key, holder))
                continue
            got = self.level(top, c["slug"])
            if "error" in got:
                self.log("?? %s 等級算不出來：%s" % (key, got["error"]))
                continue
            # P0（自己判出或繼承來的）排最前、一起派，不佔每輪上限；在跑的卡一律不停
            p0 = got["level"] == "P0"
            if not p0 and n >= MAX_DISPATCH:
                self.log("-- 這輪派滿 %d 張，%s 下輪" % (MAX_DISPATCH, key))
                continue
            if not p0 and self.slots_used() >= self.max_working:
                self.log("-- 同時在跑 %d 個 pane，達上限 %d，%s 下輪" % (self.slots_used(), self.max_working, key))
                continue
            agent = entry["agent"] if entry and "agent" in entry else "claude"
            # parked 的卡停下後 dispatch.json 是 stopped，原本的模式記在 parked 裡；沒記模式的舊紀錄模式不明，當互動。
            # 協調者停的卡停之前的模式記在條目的 stopped_mode（opsx stop 與 mark_stopped 跟 stopped_by 一起寫）
            if requeued:
                mode = keep_mode({"mode": entry["stopped_mode"]})
            elif not parked:
                mode = "autopilot"
            elif "mode" in parked:
                mode = parked["mode"]
            else:
                mode = "interactive"
            rc, _, err = self.act(["opsx", "dispatch", c["slug"], "--agent", agent, "--mode", mode, "--kind", c["kind"], "--repo", top])
            if not p0:
                n += 1
            if rc != 0:
                self.dispatch_failed(c, key, err, "派不出去", "opsx dispatch 失敗：%s；看板上重派或停掉" % one_line(err)[:150])
                continue
            # P0 不受上限擋，但它開的 pane 照佔名額
            self.opened += 1
            self.dispatched_now.add(key)
            self.memo["_parked"].pop(key, None)
            self.dispatch_ok(key)
        return n

    def redispatch_failed(self, key):
        """這張卡或 session 現在不能再派：上次 opsx dispatch 失敗還不滿 REDISPATCH_MINUTES 回失敗時刻，
        累計失敗已到 DISPATCH_FAIL_LIMIT 次回「派了 n 次都失敗」（等人處理）；都不是回 None。"""
        n = self.memo["_dispatch_fails"].get(key, 0)
        # 條目的 started_at 跟最後一次失敗時不同：人在看板重派過，失敗紀錄不再算數
        starts = self.memo["_fail_start"]
        if key in starts and (self.dispatch_file.get(key) or {}).get("started_at") != starts[key]:
            self.dispatch_ok(key)
            return None
        if n >= DISPATCH_FAIL_LIMIT:
            return "派了 %d 次都失敗" % n
        failed = self.memo["_redispatch_failed"].get(key)
        if failed and self.now - datetime.datetime.fromisoformat(failed) < datetime.timedelta(minutes=REDISPATCH_MINUTES):
            return failed
        return None

    def failed_line(self, key, failed):
        """redispatch_failed 回的原因寫成 log 行。"""
        if self.memo["_dispatch_fails"].get(key, 0) >= DISPATCH_FAIL_LIMIT:
            return "-- %s %s，不再派，等人處理" % (key, failed)
        return "-- %s %s 重派失敗，%d 分鐘後再試" % (key, failed, REDISPATCH_MINUTES)

    def dispatch_failed(self, c, key, err, title, body, scope=None):
        """opsx dispatch 非 0：記失敗時刻與累計次數。第一次失敗通知 title；累計到 DISPATCH_FAIL_LIMIT 次改通知要人看一次，中間不重複通知。"""
        n = self.memo["_dispatch_fails"].get(key, 0) + 1
        self.memo["_dispatch_fails"][key] = n
        self.memo["_redispatch_failed"][key] = self.now.isoformat(timespec="seconds")
        self.memo["_fail_start"][key] = (self.dispatch_file.get(key) or {}).get("started_at")
        self.failed_now.add(key)
        self.log("?? %s %s：%s" % (key, title, one_line(err)[:200]))
        if n >= DISPATCH_FAIL_LIMIT:
            self.notify(c, "dispatch-failed", str(n), "派了 %d 次都失敗，要人看" % n,
                        "opsx dispatch 失敗：%s；看板上重派或停掉" % one_line(err)[:150], scope=scope)
        elif n == 1:
            self.notify(c, "dead", "dispatch-failed", title, body, scope=scope)

    def dispatch_ok(self, key):
        self.memo["_redispatch_failed"].pop(key, None)
        self.memo["_dispatch_fails"].pop(key, None)
        self.memo["_fail_start"].pop(key, None)

    def ready(self, c, top):
        """現在就能派的卡，照 dispatch_new 的規則：待指派裡有 tasks.md 的卡，或協調者停、等重派與 gate 已答的 parked 卡（收件匣也算、沒有 tasks.md 也算，
        重派失敗未滿 REDISPATCH_MINUTES 的不算）；沒有 MR、等級算得出來、依賴都合了、沒有活的條目、不是人停的、parked 的 gate 已答，
        而且不是 dispatch_new 會跳過的卡（parked 以外 session 的 feature 卡但放掉後 worktree 還在的除外、slug 不合 agent 名、放掉但 pane 還沒收、
        分支被別的 worktree 佔著）。"""
        key = card_key(c)
        entry, parked = self.dispatch_file.get(key), self.memo["_parked"].get(key)
        requeued = not parked and coordinate_stopped(entry)
        if requeued or (parked and parked.get("answered")):
            if c["section"] not in ("待指派", "收件匣"):
                return False
        elif c["section"] != "待指派" or not os.path.isfile(os.path.join(c["path"], "tasks.md")):
            return False
        if self.redispatch_failed(key) or (c["mr"] and not requeued) or human_stopped(entry, parked) or (parked and not parked.get("answered")):
            return False
        if entry and (chain.session_alive(entry) or chain.released_waiting(entry)):
            return False
        if not AGENT_NAME.match(c["slug"]) or self.branch_holder(top, c["slug"]):
            return False
        if not parked and not (entry and released_in_worktree(entry)) and self.session_owner(top, c["repo"], c["slug"]):
            return False
        if "error" in self.level(top, c["slug"]):
            return False
        return not deps_unmet(top, c["slug"], self.workplan(top), read_features(os.path.join(top, "openspec", "workplan.yaml")))

    def filling(self, c):
        """補出去還沒做完 propose 的卡：條目活著、派工指示有補卡記號、還沒有 tasks.md。它 propose 完就回待指派，先算進存量。"""
        entry = self.dispatch_file.get(card_key(c))
        return (bool(entry) and chain.session_alive(entry) and any(AUTOFILL_MARK in n["text"] for n in c["notes"])
                and not os.path.isfile(os.path.join(c["path"], "tasks.md")))

    def fill_inbox(self, cards, repo_paths, n):
        """可派存量（這輪開始時可派的待指派，扣掉 dispatch_new 這輪派出的）低於下限時，從收件匣補沒派過的卡去做到 propose，P2 排最後。
        n 接著 dispatch_new、dispatch_features 的這輪派數。P0 不看下限與名額但照佔名額；補出的 P0 也算進補到下限的張數。"""
        stock = sum(1 for c in cards if self.filling(c) or card_key(c) in self.failed_now
                    or (card_key(c) not in self.dispatched_now and self.ready(c, repo_paths[c["repo"]])))
        picks = []
        for i, c in enumerate(cards):
            key, top = card_key(c), repo_paths[c["repo"]]
            if c["section"] != "收件匣" or stops_at_propose(c) or key in self.dispatch_file or from_intake(c):
                continue
            got = self.level(top, c["slug"])
            if "error" in got:
                continue
            if not AGENT_NAME.match(c["slug"]):
                self.log("-- %s 不是合法的 agent 名，不補" % key)
                continue
            failed = self.redispatch_failed(key)
            if failed:
                self.log(self.failed_line(key, failed))
                continue
            # since 是 null 的卡排在同等級最後面：沒日期的卡不搶先
            picks.append(((priority.LEVELS.index(got["level"]), c["since"] is None, c["since"] or "", c["slug"]), i, c))
        filled, taken = 0, []
        for (lv, _, _, _), _, c in sorted(picks):
            key, top = card_key(c), repo_paths[c["repo"]]
            # 派失敗的也算已挑：下一輪它還沒有條目會再補，這輪改補較新的那張會讓兩張都開 pane
            files = dedup.card_files(top, c["path"])
            twin = next((k for k, t, f in taken if t == top and f & files), None)
            if twin:
                self.log("-- 收件匣 %s 跟這輪補的 %s 提到同一個檔案，疑似重複，這輪不補" % (key, twin))
                continue
            taken.append((key, top, files))
            p0 = lv == priority.LEVELS.index("P0")
            if not p0 and stock + filled >= self.inbox_floor:
                break
            if not p0 and n >= MAX_DISPATCH:
                self.log("-- 這輪派滿 %d 張，收件匣 %s 下輪補" % (MAX_DISPATCH, key))
                break
            if not p0 and self.slots_used() >= self.max_working:
                self.log("-- 同時在跑 %d 個 pane，達上限 %d，收件匣 %s 下輪補" % (self.slots_used(), self.max_working, key))
                break
            note = "%s（%s）" % (PROPOSE_STOP, AUTOFILL_MARK)
            rc, _, err = self.act(["opsx", "dispatch", c["slug"], "--agent", "claude", "--mode", "autopilot", "--kind", c["kind"], "--repo", top, "--note", note])
            if not p0:
                n += 1
            if rc != 0:
                self.dispatch_failed(c, key, err, "補卡派不出去", "opsx dispatch 失敗：%s；看板上重派或停掉" % one_line(err)[:150])
                continue
            self.dispatch_ok(key)
            self.opened += 1
            filled += 1

    def branch_holder(self, top, slug):
        """workplan 裡這張卡的 PR 分支被別的 worktree checkout 時，回那棵 worktree 的路徑。
        卡自己的 .claude/worktrees/<slug> 不算；不在 workplan 或 PR 沒寫 branch 不查（分支名要 dispatch.sh 才推得出來，它自己會擋）。"""
        pr = pr_of(self.workplan(top), slug)
        if pr is None or not pr.get("branch"):
            return None
        if top not in self.worktrees:
            rc, out, err = self.run(["git", "-C", top, "worktree", "list", "--porcelain"])
            if rc != 0:
                # 這輪不擋；真的被佔時 dispatch.sh 開 worktree 前的檢查會擋下
                self.log("?? %s 的 git worktree list 失敗，這輪不查分支被誰佔：%s" % (top, err[:200]))
            self.worktrees[top] = worktree_branches(out) if rc == 0 else {}
        wt = self.worktrees[top].get(pr["branch"])
        if wt is None or os.path.realpath(wt) == os.path.realpath(os.path.join(top, ".claude", "worktrees", slug)):
            return None
        return wt

    def live_entry(self, wt):
        """dispatch.json 裡 worktree 指向 wt、pane 還活著的條目 (key, entry)；沒有就是 None。路徑兩邊都 realpath。"""
        real = os.path.realpath(wt)
        for k, v in self.dispatch_file.items():
            if v.get("worktree") and os.path.realpath(v["worktree"]) == real and chain.session_alive(v):
                return k, v
        return None

    def session_feature_of(self, top, repo, slug):
        pr = pr_of(self.workplan(top), slug)
        for f in session_features(top, repo, read_features(os.path.join(top, "openspec", "workplan.yaml")), self.repo_levels(top), self.dispatch_file):
            if pr is not None and any(p.get("name") == pr.get("name") for p in f.get("prs") or []):
                return f.get("name")
        return None

    def session_owner(self, top, repo, slug):
        """session 這輪會接這張卡時回 feature 名，不接回 None：不接的卡照單卡派。
        人停的 session 不重開，它底下的卡也照舊等，回 feature 名。"""
        owner = self.session_feature_of(top, repo, slug)
        if owner is None or human_stopped(self.dispatch_file.get("%s/@%s" % (repo, owner)), None):
            return owner
        pr = pr_of(self.workplan(top), slug)
        return owner if pr is not None and pr.get("branch") in self.session_takes(top, repo, owner) else None

    def session_takes(self, top, repo, feature):
        """feature 的 session 會接的 PR 分支：session_split 交給 session 的卡的分支。feature 被活著的單卡擋住，
        或 dispatch --feature 累計失敗到 DISPATCH_FAIL_LIMIT 時一條都不接，卡照單卡派。
        用分支比不用卡名比：同一個 PR 的其他卡跟主 change 共用分支，session 接了主 change 就會依序做到它們。每輪每個 feature 算一次。"""
        if (top, feature) not in self.takes:
            try:
                plan = chain.feature_plan(top, feature)
            except SystemExit:
                plan = []
            only, blocked = self.session_split(repo, feature, plan)
            key = "%s/@%s" % (repo, feature)
            # 先經過 redispatch_failed：人在看板重派過，它會清掉失敗紀錄
            self.redispatch_failed(key)
            fails = self.memo["_dispatch_fails"].get(key, 0)
            if only and fails >= DISPATCH_FAIL_LIMIT:
                # 成員條目還活著的卡 dispatch_new 不派，它的分支還 checkout 在 session 的 worktree 裡
                entries = {s: self.dispatch_file.get("%s/%s" % (repo, s)) for s in only}
                member = [s for s in only if entries[s] and chain.session_alive(entries[s])]
                handed = [s for s in only if s not in member]
                if handed:
                    self.log("-- %s 的 feature %s 派了 %d 次都失敗，卡改成單卡派：%s" % (repo, feature, fails, "、".join(handed)))
                if member:
                    self.log("?? %s 的 feature %s 派了 %d 次都失敗，%s 還掛在 session 條目上，要人看" % (repo, feature, fails, "、".join(member)))
            branches = {p[1] for p in plan if p[0] in only}
            self.takes[(top, feature)] = set() if blocked["live"] or fails >= DISPATCH_FAIL_LIMIT else branches
        return self.takes[(top, feature)]

    def session_split(self, repo, feature, plan):
        """feature_plan 的卡分成 (交給 session 的卡, 不交的單卡分類)。開 session、重派 session 與判斷 session 接不接都用這一份。
        單卡派過的卡（holds_branch）分成 live（條目活著，擋住整個 feature）、released（放掉了、worktree 還在）、
        stopped（停了、worktree 還在）、orphaned（pane 已收、條目沒停、worktree 還在）；pane 已收、worktree 也不在的交回 session。
        人停的成員不交，也不算進分類。交出的卡照 plan 順序，不做等級過濾。"""
        def entry(s):
            return self.dispatch_file["%s/%s" % (repo, s)]
        single = [p[0] for p in plan if self.holds_branch(repo, p[0], feature)]
        live = [s for s in single if chain.session_alive(entry(s))]
        released = [s for s in single if s not in live and entry(s).get("released_at")]
        stopped = [s for s in single if s not in live and s not in released and entry(s).get("mode") == "stopped"]
        orphaned = [s for s in single if s not in live + released + stopped
                    and "worktree" in entry(s) and os.path.isdir(entry(s)["worktree"])]
        held = live + released + stopped + orphaned
        only = [p[0] for p in plan if p[0] not in held
                and not chain.human_stopped(self.dispatch_file.get("%s/%s" % (repo, p[0])), feature)]
        return only, {"live": live, "released": released, "stopped": stopped, "orphaned": orphaned}

    def dispatch_features(self, repo_paths, n):
        """feature 的 depends-on 都合了、還有沒合的 PR、session 條目不存在或不活：開一個 session（opsx dispatch --feature）。
        人停的條目不開；協調者停的（redispatch_feature 停了 session 又派失敗）照開，派失敗的節流與上限跟單卡一樣。
        n 是這輪單卡派掉的張數；每輪上限與同時上限跟單卡派一樣算，開成的 session 佔一個 pane。回傳加上這裡派數的 n。"""
        for repo, top in sorted(repo_paths.items()):
            prs = self.workplan(top)
            features = read_features(os.path.join(top, "openspec", "workplan.yaml"))
            levels = self.repo_levels(top)
            for f in features:
                if not AGENT_NAME.match(f.get("name") or "") and (chain.counted_prs(top, f, levels) >= 2 or f.get("depends-on")):
                    self.log("?? %s 的 feature %s 不是合法的 agent 名，開不了 session，它的卡照單卡派" % (repo, f.get("name")))
            for f in session_features(top, repo, features, levels, self.dispatch_file):
                name = f.get("name")
                if all(p.get("status") == "merged" for p in f.get("prs") or []):
                    continue
                # 成環的依賴永遠等不到合併，寫成「等 … merged」會讓人以為只是還沒輪到
                cycle = next((got for got in (chain.dep_cycle(top, prs, features, p.get("name")) for p in f.get("prs") or []) if got), None)
                if cycle:
                    owners = [g.get("name") for g in features if any(p.get("name") in cycle for p in g.get("prs") or [])]
                    self.log("?? %s 的 feature %s 依賴成環：%s（feature %s），改 workplan" % (repo, name, " → ".join(cycle), "、".join(owners)))
                    # 只寫 log 的話沒人看得到，這個 feature 會一直不開；鍵用環的內容，同一個環只通知一次
                    self.send_notification("%s/cycle/%s" % (repo, "→".join(sorted(set(cycle)))), "[%s] feature %s 依賴成環" % (repo, name),
                                           "%s（feature %s），改 %s/openspec/workplan.yaml" % (" → ".join(cycle), "、".join(owners), top))
                    continue
                missing = [d for d in f.get("depends-on") or [] if not chain.dep_met(top, prs, d)]
                if missing:
                    self.log("⏳ %s 的 feature %s 等 %s merged 才開 session" % (repo, name, "、".join(missing)))
                    continue
                key = "%s/@%s" % (repo, name)
                session = self.dispatch_file.get(key)
                if human_stopped(session, None):
                    self.log("-- %s 是人停的，不重開 session" % key)
                    continue
                if session and chain.session_alive(session):
                    # reap 不關 interactive 的 session-done pane，條目就一直算活著：沒這行，feature 剩下的卡安靜地永遠不派
                    if key in self.session_done and session.get("mode") == "interactive":
                        try:
                            left = [p[0] for p in chain.feature_plan(top, name)]
                        except SystemExit:
                            left = []
                        if left:
                            self.log("?? %s 等人關 pane %s，feature %s 還有 %s 能開工" % (key, session.get("pane"), name, "、".join(left)))
                            # 只寫 log 人看不到：同一個 session（pane）發一次通知
                            self.send_notification("%s/session-done/%s" % (key, session.get("pane")), "[%s] session 做完，等你關 pane" % key,
                                                   "到 pane %s 關掉它，feature %s 的 %s 才會開新 session" % (session.get("pane"), name, "、".join(left)))
                    continue
                last = self.memo["_redispatched"].get(key)
                if last and self.now - datetime.datetime.fromisoformat(last) < datetime.timedelta(minutes=REDISPATCH_MINUTES):
                    continue   # redispatch_feature 剛派過（這輪或十分鐘內）
                failed = self.redispatch_failed(key)
                if failed:
                    self.log(self.failed_line(key, failed))
                    continue
                if not AGENT_NAME.match(name):
                    self.log("-- %s 的 feature %s 不是合法的 agent 名，跳過" % (repo, name))
                    continue
                try:
                    plan = chain.feature_plan(top, name)
                except SystemExit as e:
                    self.log("-- %s 的 feature %s 不開 session：%s" % (repo, name, e))
                    continue
                # 單卡派過的卡（上線前派的、人手動派的）只要 worktree 還在就佔著它的分支，dispatch --feature 會在 worktree add 撞上
                slugs, blocked = self.session_split(repo, name, plan)
                live, released, stopped, orphaned = blocked["live"], blocked["released"], blocked["stopped"], blocked["orphaned"]
                if live:
                    self.log("-- %s 的 feature %s 不開 session：%s 已經單卡派著" % (repo, name, "、".join(live)))
                    continue
                # 停了、放掉或 pane 已收但 worktree 還在的單卡不會自己合併，擋整個 feature 就永遠不開；只把它從 --only 拿掉，它的分支留給它自己
                single = released + stopped + orphaned
                # 協調者停的卡 dispatch_new 同一輪就單卡派回去，只有人停的才真的不會自動派
                requeued = [s for s in stopped if coordinate_stopped(self.dispatch_file.get("%s/%s" % (repo, s)))]
                stopped = [s for s in stopped if s not in requeued]
                if released:
                    self.log("-- %s 的 feature %s 不交 %s：放掉了、worktree 還在，照單卡派" % (repo, name, "、".join(released)))
                if stopped:
                    self.log("-- %s 的 feature %s 不交 %s：單卡派過、停了但 worktree 還在" % (repo, name, "、".join(stopped)))
                if requeued:
                    self.log("-- %s 的 feature %s 不交 %s：協調者停下等重派、worktree 還在，照單卡派" % (repo, name, "、".join(requeued)))
                if orphaned:
                    self.log("-- %s 的 feature %s 不交 %s：pane 已收、條目沒停，worktree 還在，照單卡派" % (repo, name, "、".join(orphaned)))
                if single and not slugs:
                    if released or orphaned or requeued:
                        self.log("-- %s 的 feature %s 不開 session：能開工的卡都照單卡派（%s）" % (repo, name, "、".join(released + orphaned + requeued)))
                    if stopped:
                        self.log("-- %s 的 feature %s 不開 session：%s 停了，不會自動派" % (repo, name, "、".join(stopped)))
                    continue
                levels = [(s, self.level(top, s)) for s in slugs]
                held = ["%s %s" % (s, got["error"]) for s, got in levels if "error" in got]
                ready = [(priority.LEVELS.index(got["level"]), i, s) for i, (s, got) in enumerate(levels) if "error" not in got]
                if not ready:
                    self.log("-- %s 的 feature %s 能開工的卡都是等級算不出來或人停的，不自動開 session：%s" % (repo, name, "；".join(held) or "全部人停"))
                    continue
                # 照等級排、同等級保留 workplan 順序：第一句給排第一的，P0 不會排在 P1 後面
                ranked = sorted(ready)
                only = [s for _, _, s in ranked]
                p0 = ranked[0][0] == priority.LEVELS.index("P0")
                if not p0 and n >= MAX_DISPATCH:
                    self.log("-- 這輪派滿 %d 個，feature %s 下輪" % (MAX_DISPATCH, name))
                    continue
                if not p0 and self.slots_used() >= self.max_working:
                    self.log("-- 同時在跑 %d 個 pane，達上限 %d，feature %s 下輪" % (self.slots_used(), self.max_working, name))
                    continue
                rc, _, err = self.act(["opsx", "dispatch", "--feature", name, "--only", ",".join(only), "--agent", "claude", "--mode", "autopilot", "--repo", top])
                if rc != 0:
                    self.dispatch_failed({"repo": repo, "slug": "@" + name}, key, err, "feature %s 派不出去" % name,
                                         "opsx dispatch --feature 失敗：%s；看板上重派或停掉" % one_line(err)[:150])
                    # dispatch_new 算 session_takes 時還沒有這次失敗，fill_inbox 要看到到上限後的結果
                    self.takes.pop((top, name), None)
                    continue
                self.dispatch_ok(key)
                if not p0:
                    n += 1
                self.opened += 1
        return n

    def holds_branch(self, repo, slug, feature):
        """<slug> 有條目、不是這個 feature 的 session 成員，而且沒停、或停了但 worktree 還在（opsx stop 不收 worktree）。
        放掉且 pane 已收、worktree 也不在的條目不算：那是協調者補的卡，propose 完交給 session 接手；worktree 還在就還佔著分支。"""
        entry = self.dispatch_file.get("%s/%s" % (repo, slug))
        if not entry or entry.get("via") == "@" + feature or (chain.released_done(entry) and not released_in_worktree(entry)):
            return False
        return entry.get("mode") != "stopped" or ("worktree" in entry and os.path.isdir(entry["worktree"]))


def unreachable_since(since, results, now):
    """這輪之後協調者送不到的開始時間，送得到回 None。since 是上一輪記的，results 是這輪每次 channel 的結果。
    回 unavailable 就是送不到，開始時間沿用上一輪的；收下算送得到；這輪沒送、或只有 error（逾時，下一輪再送）沿用上一輪。"""
    if "unavailable" in results:
        return since or now
    if "sent" in results:
        return None
    return since


def parse_agents(out):
    """herdr agent list 輸出裡的 result.agents。讀不懂（不是 JSON、沒有 result.agents、不是物件的 list）丟 CoordinateError。"""
    try:
        agents = json.loads(out)["result"]["agents"]
    except (json.JSONDecodeError, KeyError, TypeError) as e:
        raise CoordinateError("herdr agent list 讀不懂，數不出名額：%s" % e) from e
    if not isinstance(agents, list):
        raise CoordinateError("herdr agent list 讀不懂，數不出名額：result.agents 要是 list，拿到 %r" % (agents,))
    for a in agents:
        if not isinstance(a, dict):
            raise CoordinateError("herdr agent list 讀不懂，數不出名額：result.agents 的元素要是物件，拿到 %r" % (a,))
    return agents


def waits_outside(card):
    """collect 的這張卡在等外部：分在待處理，或 hold 是「等 <卡> 合併」、「等 CI」。"""
    hold = card["hold"]
    return card["section"] == "待處理" or hold == "等 CI" or (hold is not None and hold.startswith("等 ") and hold.endswith(" 合併"))


def released_keys(cards):
    """collect 的卡裡在等外部、讓出派工名額的 key。collect 沒有的卡（已歸檔、session 條目、沒掃到的 repo）不在裡面。"""
    return {card_key(c) for c in cards if waits_outside(c)}


def finished_panes(orphans):
    """collect 判成孤兒、原因是卡已結束的 pane：reap 還沒關之前也讓出派工名額。stopped、released 的條目 session_alive 已不算。
    session-done 只在 agent idle 時讓出（reap 這輪就關，interactive 由人關也一樣不佔）；working、blocked 照佔。"""
    return {o["pane"] for o in orphans
            if o["reason"] in reap.CARD_FINISHED or (o["reason"] == "session-done" and o["agent_status"] == "idle")}


def live_panes(entries, agents, released, finished):
    """dispatch.json 的條目與 herdr agent list 裡佔派工名額的 pane 集合。協調者與 opsx dispatch 的警告共用這個數法。
    一筆條目讓它的 pane 佔名額：條目沒停、沒被 opsx 關掉，記了 worktree，herdr 有這個 pane 的 agent 而且狀態在 LIVE_AGENT 裡，
    agent 的 cwd 或 foreground_cwd 是那個 worktree 或在它底下，條目的 key 不在 released（released_keys：卡在等外部）裡，
    而且 pane 不在 finished（finished_panes：卡已結束的孤兒）裡。
    比 cwd 是因為 herdr 會重用 pane id，只憑 id 會把別人的 pane 算進來。
    同一個 pane 代管幾張卡都只算一次，要每張都在等外部才讓出。"""
    by_pane = {a.get("pane_id"): a for a in agents}
    busy = set()
    for key, e in entries.items():
        a = by_pane.get(e["pane"]) if e.get("pane") else None
        if not a or not e.get("worktree") or not chain.session_alive(e) or key in released or e["pane"] in finished:
            continue
        if a.get("agent_status") in LIVE_AGENT and chain.in_worktree(a, e["worktree"]):
            busy.add(e["pane"])
    return busy


def released_in_worktree(entry):
    """opsx release 放掉、pane 已收，但 worktree 還在：分支還 checkout 在那棵 worktree，只能單卡派回去。"""
    return chain.released_done(entry) and "worktree" in entry and os.path.isdir(entry["worktree"])


def read_max_working(path):
    """同時佔名額的 pane 數上限。launchd、--kick 與 opsx dispatch 的警告都讀這個檔；沒有檔是預設值，內容不合法就拒跑。"""
    return read_positive(path, DEFAULT_MAX_WORKING)


def read_inbox_floor(path):
    """可派待指派的下限（fill_inbox）；沒有檔是預設值，內容不合法就拒跑。"""
    return read_positive(path, DEFAULT_INBOX_FLOOR)


def read_positive(path, default):
    if not os.path.exists(path):
        return default
    with open(path, encoding="utf-8") as f:
        raw = f.read().strip()
    if not re.fullmatch(r"[0-9]+", raw) or int(raw) < 1:
        raise CoordinateError("%s 要是正整數，拿到 %r" % (path, raw))
    return int(raw)


def parse_usage_limit(text, now):
    """畫面文字裡有沒有用量上限訊息，以及它說的重置時刻：(有沒有, 時刻或 None)。
    訊息只寫時刻（7pm），沒有日期：取 now 之後的下一個該時刻。週上限帶月日（resets Nov 21 at 11pm）：照那天算，
    早於 now 半年內的照原日期回傳（已重置），更早的是明年的。多個時刻取最晚的。
    畫面停在 Automatic continue stopped（auto_continue_stopped）：那個 pane 已經不在等重置，不算。
    跟送「繼續」用同一個判斷，pane 不是暫停就是收到繼續。"""
    if auto_continue_stopped(text) or not usage_limit_shown(text):
        return False, None
    times, text = [], "\n".join(recent_above_box(text))
    for hour, minute, ampm in USAGE_LIMIT_RESET.findall(text):
        if not 1 <= int(hour) <= 12 or int(minute or 0) > 59:
            continue
        at = now.replace(hour=int(hour) % 12 + (12 if ampm.lower() == "pm" else 0), minute=int(minute or 0), second=0, microsecond=0)
        times.append(at if at > now else at + datetime.timedelta(days=1))
    for month, day, hour, minute, ampm in USAGE_LIMIT_RESET_DATED.findall(text):
        if month.lower() not in MONTHS or not 1 <= int(hour) <= 12 or int(minute or 0) > 59:
            continue
        try:
            at = now.replace(month=MONTHS.index(month.lower()) + 1, day=int(day), hour=int(hour) % 12 + (12 if ampm.lower() == "pm" else 0),
                             minute=int(minute or 0), second=0, microsecond=0)
            # 早於 now 半年內是已經重置過（重置後才看到這行）；更早的是跨年，指明年那天
            times.append(at if at > now - datetime.timedelta(days=183) else at.replace(year=now.year + 1))
        except ValueError:   # Feb 30 這類不存在的日期，或明年沒有的 Feb 29
            continue
    return True, max(times) if times else None


def usage_limit_shown(text):
    """輸入框上方最後 USAGE_LIMIT_LINES 行內容裡有用量上限訊息；更上面的是往上捲走的舊訊息，agent 之後已經又跑過。"""
    return any(USAGE_LIMIT_LINE.match(line) and USAGE_LIMIT_WARNING not in line for line in recent_above_box(text))


def recent_above_box(text):
    return [line for line in above_box(text) if line.strip()][-USAGE_LIMIT_LINES:]


def above_box(text):
    """輸入框上面的行；看不到輸入框時是整段畫面。"""
    lines = text.splitlines()
    span = coordq.box_span([coordq.bright_text(line) for line in lines])
    return lines[:span[0]] if span else lines


def last_above_box(text):
    """輸入框上面最後一行內容；看不到輸入框時取整段畫面的最後一行內容，畫面沒有內容回空字串。"""
    content = [line for line in above_box(text) if line.strip()]
    return content[-1] if content else ""


def agents_running(text):
    return any(RUNNING_AGENT.search(line) for line in above_box(text))


def auto_continue_stopped(text):
    """畫面停在 Automatic continue stopped：那行是輸入框上面最後一行內容，之後只有空行、輸入框和狀態列。
    之後還有內容（已送過繼續、agent 回了話）就是續上了。"""
    return AUTO_CONTINUE_LINE.match(last_above_box(text)) is not None


def login_changed(text):
    """停住訊息帶 login changed（`Automatic continue stopped · your login changed`）：session 的登入換了，送「繼續」接不回來。"""
    return auto_continue_stopped(text) and LOGIN_CHANGED in last_above_box(text)


def prompt_empty(text):
    return coordq.box_state(text) == "empty"


# 依序比對，第一個成立的就是畫面的分類。login changed 也是一種停住訊息，排在停住前面；
# 停住排在上限前面：上限之後換帳號停住的 pane 已經不在等重置
SCREEN_KINDS = (
    ("login_changed", login_changed),
    ("auto_continue", auto_continue_stopped),
    ("usage_limit", usage_limit_shown),
    ("empty_prompt", prompt_empty),
)


def classify_screen(text):
    """一次畫面讀取歸成 SCREEN_KINDS 的一類，都不是回 other。"""
    return next((kind for kind, seen in SCREEN_KINDS if seen(text)), "other")


def revivable(d):
    """dispatch 條目是 coordinate 可以停掉重派的 autopilot 單卡：session 成員、fan-out 子卡、互動卡、人停的卡都不是。"""
    return d.get("mode") in ("autopilot", "drive") and not d.get("via") and not d.get("feature")


def foreground_busy(text):
    """herdr pane process-info 的輸出裡，前景行程中不是 shell 的那些名字；只剩 shell 或沒有前景行程回空 list。
    輸出認不得回 None：不確定就當讀不到。"""
    try:
        procs = json.loads(text)["result"]["process_info"]["foreground_processes"]
    except (json.JSONDecodeError, KeyError, TypeError):
        return None
    if not isinstance(procs, list) or not all(isinstance(p, dict) and isinstance(p.get("argv0"), str) for p in procs):
        return None
    return [p["argv0"] for p in procs if os.path.basename(p["argv0"]).lstrip("-") not in SHELLS]


def mr_unknown(mr):
    """卡有 MR，但快取分不出卡住沒有：查詢出錯（error），或升級前的快取沒有 stuck 欄位。"""
    return bool(mr) and (bool(mr.get("error")) or "stuck" not in mr)


def prompt_fresh(at, now):
    """last_prompt 的送出時刻（ISO 字串）距 now 還不滿 REDISPATCH_MINUTES。沒記時刻的是舊版留下的，算過期。"""
    return at is not None and now - datetime.datetime.fromisoformat(at) < datetime.timedelta(minutes=REDISPATCH_MINUTES)


def continue_due(last, now):
    """上次送「繼續」的時刻（memo 的 ISO 字串，沒送過是 None）距 now 滿 REDISPATCH_MINUTES 才再送。"""
    return last is None or now - datetime.datetime.fromisoformat(last) >= datetime.timedelta(minutes=REDISPATCH_MINUTES)


def mark_stopped(d, key, at):
    """jsonfile.update 的 mutate：條目標 stopped，不碰 pane。跟 opsx stop --by coordinate 一樣記 stopped_by，看板才不當成人停的。"""
    if d[key]["mode"] != "stopped":
        d[key]["stopped_mode"] = d[key]["mode"]
        d[key]["stopped_by"] = "coordinate"
    d[key]["mode"] = "stopped"
    d[key]["stopped_at"] = at


def human_stopped(entry, parked):
    """條目是人停的，跟 collect.sh human_stopped 同一條規則：記了 stopped_by 就看它；沒記的舊條目 parked 的算協調者停（D22）。"""
    if not entry or entry.get("mode") != "stopped" or entry.get("released_at"):
        return False
    if "stopped_by" in entry:
        return entry["stopped_by"] != "coordinate"
    return not parked


def coordinate_stopped(entry):
    """協調者停、等重派的條目：opsx stop --by coordinate 或 mark_stopped 停的，還沒放掉。"""
    return bool(entry) and entry.get("mode") == "stopped" and entry.get("stopped_by") == "coordinate" and not entry.get("released_at")


def never_dispatched(entry, parked, has_tasks, discuss, has_mr):
    """dispatch_new 不管站別都跳過的卡：人停、有 MR（協調者停等重派的除外）、沒有 tasks.md 又不是討論卡、
    不是協調者停等重派的、也不是 gate 已答的 parked 卡（D27）。opsx dispatch --queue 遇滿額用它決定退出 4 還是排進待指派。"""
    requeued = not parked and coordinate_stopped(entry)
    answered = bool(parked) and bool(parked.get("answered"))
    return human_stopped(entry, parked) or (bool(has_mr) and not requeued) or not (discuss or requeued or answered or has_tasks)


def mark_pane_closed(d, key, at):
    """jsonfile.update 的 mutate：條目記 pane 已收。"""
    d[key]["pane_closed_at"] = at


def put_entry(d, key, entry):
    """jsonfile.update 的 mutate：寫一筆條目。"""
    d[key] = entry


def drop_entry(d, key):
    """jsonfile.update 的 mutate：拿掉一筆條目。"""
    del d[key]


def card_key(c):
    return "%s/%s" % (c["repo"], c["slug"])


def spaced(reason):
    """MR 卡住原因接在「卡在」後面：英文開頭空一格，中文直接接。Stop hook 的 babysit_reason 用同一條規則。"""
    return " " + reason if reason[0].isascii() and reason[0].isalpha() else reason


def session_scope(c):
    """卡屬於 feature session 時的通知鍵前綴 <repo>/@<feature>，否則 None。session 內的卡共用 pane，一件事不分卡。"""
    if c["dispatch"] and c["dispatch"].get("feature"):
        return "%s/@%s" % (c["repo"], c["dispatch"]["feature"])
    return None


def one_line(text):
    return text.split("\n", 1)[0][:100]


def blocked_files(err):
    """git pull 拒絕時，would be overwritten by merge: 之後縮排列出的檔名，一行一個，最多 3 個。git 改了格式讀不到就是空清單。"""
    files = []
    for line in err.partition("would be overwritten by merge:\n")[2].split("\n"):
        if not line.startswith(("\t", " ")):
            break
        files.append(line.strip())
    return files[:3]


def read_json(path, what):
    """不存在等於空的；存在但讀不懂就失敗，不當成空的（parked 會無聲消失）。"""
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as f:
        text = f.read()
    try:
        return json.loads(text or "{}")
    except json.JSONDecodeError as e:
        raise CoordinateError("%s（%s）不是合法 JSON：%s" % (what, path, e)) from e


def check_dispatch_entries(entries):
    """dispatch.json 是 {<repo>/<slug>: 條目物件}；別的形狀讓後面每個 .get() 都丟 AttributeError，所以載入時就點名 key 與型別。"""
    if not isinstance(entries, dict):
        raise CoordinateError("dispatch.json 要是 JSON 物件，拿到 %s" % type(entries).__name__)
    for key, entry in entries.items():
        if not isinstance(entry, dict):
            raise CoordinateError("dispatch.json 的條目 %s 要是 JSON 物件，拿到 %s：%s" % (key, type(entry).__name__, json.dumps(entry, ensure_ascii=False)[:100]))


def read_features(path):
    """workplan.yaml 的 features，用 chain.py 同一個 parser。沒有檔就是沒有 feature。"""
    if not os.path.exists(path):
        return []
    return chain.load_workplan(path).get("features") or []


def read_prs(path):
    """workplan.yaml 所有 feature 底下的 PR。沒有檔就是沒有 PR、沒有依賴。"""
    return [pr for f in read_features(path) for pr in f.get("prs") or []]


def plan_order(path):
    """change 名到 (所屬 feature 的 milestone 在 milestones 的位置, 在 workplan 出現的位置)。feature 沒寫 milestone 排在有寫的後面。"""
    if not os.path.exists(path):
        return {}
    wp = chain.load_workplan(path)
    names = [m.get("name") for m in wp.get("milestones") or []]
    out = {}
    for f in wp.get("features") or []:
        ms = names.index(f.get("milestone")) if f.get("milestone") in names else len(names)
        for pr in f.get("prs") or []:
            for c in pr.get("changes") or []:
                out.setdefault(c.get("name"), (ms, len(out)))
    return out


def worktree_branches(porcelain):
    """git worktree list --porcelain 的輸出轉成 {分支名: worktree 路徑}；detached 的 worktree 沒有分支，不列。"""
    out, wt = {}, None
    for line in porcelain.splitlines():
        if line.startswith("worktree "):
            wt = line[len("worktree "):]
        elif line.startswith("branch refs/heads/"):
            out[line[len("branch refs/heads/"):]] = wt
    return out


def merged_prs(prs):
    return [p.get("name") for p in prs if p.get("status") == "merged"]


def pr_of(prs, slug):
    """卡所屬的 PR：卡名是 PR 名（主 change）或 PR 底下的 change 名；workplan 裡沒有就是 None。"""
    return chain.find_pr(prs, slug)


def session_features(top, repo, features, levels, dispatch):
    """由 session 代管的 feature（chain.session_managed）：依賴合了才由 coordinate 開 session，它的卡不單獨派。"""
    return [f for f in features if chain.session_managed(top, f, levels, chain.session_live(dispatch, repo, f.get("name")))]


def deps_unmet(top, slug, prs, features):
    """卡的 workplan 依賴（chain.card_deps：所屬 PR 的 depends-on 加上所屬 feature 的 depends-on）裡還沒滿足的：
    沒合、沒歸檔、MR 也還沒開（chain.dep_met）。MR 開了就能開工，apply 開工時疊上依賴分支。"""
    return [d for d in chain.card_deps(prs, features, slug) if not chain.dep_met(top, prs, d)]


def waiting_on(prs, slug):
    """depends-on 裡有這張卡所屬的 PR、自己還沒 merged 的 PR 名。"""
    pr = pr_of(prs, slug)
    if pr is None:
        return []
    return [p.get("name") for p in prs if pr["name"] in (p.get("depends-on") or []) and p.get("status") != "merged"]


def status_line(lines, key, name):
    """`key:`（prs 或 changes）底下 `- name: <name>` 那一項自己的 status 行的 index；找不到是 None。"""
    item_indent = None
    for i, line in enumerate(lines):
        m = re.match(r"^( *)%s:\s*$" % key, line)
        if m:
            item_indent = len(m.group(1)) + 2
            continue
        if item_indent is None or not re.match(r"""^ {%d}- name:\s*(["']?)%s\1\s*(#.*)?$""" % (item_indent, re.escape(name)), line):
            continue
        for j in range(i + 1, len(lines)):
            if re.match(r"^ {%d}status:" % (item_indent + 2), lines[j]):
                return j
            if lines[j].strip() and len(lines[j]) - len(lines[j].lstrip(" ")) <= item_indent:
                return None
        return None
    return None


def parse_drive_pid(key, entry):
    """dispatch.json 條目的 drive_pid：缺或 null 回 None，大於 0 的整數回它，其餘 raise DispatchFieldError。
    drive.sh 用 null 清 pid，所以 null 與缺都是「沒有」。"""
    pid = entry.get("drive_pid")
    if pid is None:
        return None
    if type(pid) is not int:
        raise DispatchFieldError(key, "drive_pid", pid, "要是整數")
    if not 0 < pid <= PID_MAX:
        raise DispatchFieldError(key, "drive_pid", pid, "要在 1 到 %d 之間" % PID_MAX)
    return pid


def parse_relaunching_at(key, entry, now):
    """dispatch.json 條目的 relaunching_at：缺或 null 回 None，帶時區、不晚於 now 加 CLOCK_SKEW_MINUTES 的 ISO 8601 字串回 datetime，其餘 raise DispatchFieldError。
    relaunch.sh 用 pop 清標記，所以 null 與缺都是「沒有」。"""
    at = entry.get("relaunching_at")
    if at is None:
        return None
    if not isinstance(at, str):
        raise DispatchFieldError(key, "relaunching_at", at, "要是 ISO 8601 字串")
    try:
        parsed = datetime.datetime.fromisoformat(at)
    except ValueError as e:
        raise DispatchFieldError(key, "relaunching_at", at, "不是 ISO 8601：%s" % e) from e
    if parsed.tzinfo is None:
        raise DispatchFieldError(key, "relaunching_at", at, "沒有時區")
    if parsed - now > datetime.timedelta(minutes=CLOCK_SKEW_MINUTES):
        raise DispatchFieldError(key, "relaunching_at", at, "晚於現在超過 %d 分鐘" % CLOCK_SKEW_MINUTES)
    return parsed


def drive_dead(key, slug, disp):
    """drive 死了回重派原因；還活著或分不出來回 None。"""
    pid = parse_drive_pid(key, disp)
    if pid is None:
        return None
    st, cmd = drivepid.state(pid, key.split("/", 1)[0], slug)
    if st == drivepid.GONE:
        return "drive pid %d 已經不在" % pid
    if st == drivepid.OTHER:
        return "drive pid %d 被別的程序用了（%s）" % (pid, one_line(cmd))
    return None


def is_merged(c):
    """forge 說合了才算；只看 workplan 的 merged 不算，那可能是卡自己 /opsx-workflow:archive 做到一半。"""
    return bool(c["mr"] and c["mr"]["merged_at"])


def moved_back(old, new):
    """站別往回退（review 被退回 apply 這類）：兩站都在 NEAR_DONE 裡、new 離完成更遠。"""
    return old in NEAR_DONE and new in NEAR_DONE and NEAR_DONE.index(new) > NEAR_DONE.index(old)


def stops_at_propose(c):
    return any(PROPOSE_STOP in n["text"] for n in c["notes"])


def from_intake(c):
    return bool(INTAKE_SOURCE.search(priority.read_text(os.path.join(c["path"], "inbox.md"))))


def keep_mode(d):
    """重派沿用卡原本的派工模式：互動卡重派後仍是 interactive，產品 gate 仍交使用者。舊的 drive 模式跟 autopilot 是同一件事。"""
    return "interactive" if d["mode"] == "interactive" else "autopilot"


def owner_gone(c):
    """已合併的卡的 agent 不在了。drive pid 死掉不算：/opsx-workflow:archive 是 pane 裡的 agent 做的，不是 drive。"""
    return not c["dispatch"] or c["agent_status"] == "unknown"


def subagent_running(card_dir, now):
    """卡的子 change 有 subagent 還在跑：subs/*/status.json 有一份 worker 是 subagent-*、step < total、at 在上限內。
    跟 hook 的 st_subagent_running 同一個時間基準（最後一次更新）；讀不了或格式不對的 status.json 不算在跑，hook 那邊 jq 失敗也是不算。"""
    for path in glob.glob(os.path.join(card_dir, "subs", "*", "status.json")):
        try:
            with open(path, encoding="utf-8") as f:
                st = json.load(f)
        except (OSError, UnicodeDecodeError, json.JSONDecodeError):
            continue
        if not (isinstance(st, dict) and isinstance(st.get("worker"), str) and st["worker"].startswith("subagent-")
                and type(st.get("step")) in (int, float) and type(st.get("total")) in (int, float)
                and st["step"] < st["total"] and isinstance(st.get("at"), str)):
            continue
        try:
            at = datetime.datetime.fromisoformat(st["at"])
        except ValueError:
            continue
        if at.tzinfo is not None and 0 <= (now - at).total_seconds() <= STALE_WAIT_SECONDS:
            return True
    return False


def append_gate(gates_path, text):
    """協調者自己開的 gate 接在卡的 gates.md 最後，跟前一段空一行。在 gates.md.lock 內追加，拿不到丟 safefile.GatesLockBusy。"""
    with safefile.gates_lock(gates_path):
        prefix = "\n" if os.path.exists(gates_path) and os.path.getsize(gates_path) else ""
        with safefile.open_append(gates_path) as f:
            f.write(prefix + text)


def gate_answer(gates_path, gate_id):
    """gates.md 裡 ## <gate_id> 那段 answer: 的值；沒有這段或沒答回空字串。"""
    m = re.search(r"(?m)^answer:\s*(.*)$", late.gate_section(gates_path, gate_id) or "")
    return m.group(1).strip() if m else ""


def stale_wait_gate(c, now, card_dir):
    """派出去的卡 agent 閒著、沒有 open gate、停在等背景工作超過上限：回這次停住的 gate id，否則 None。
    agent 在 working 時停住紀錄是舊的，不看；等背景 subagent 時子 change 的 subagent 還在跑也不看。"""
    s = c["stopped"]
    if not (c["dispatch"] and c["agent_status"] in ("idle", "done") and not c["open_gates"] and s
            and s["reason"].startswith(STALE_WAIT_REASONS)):
        return None
    at = datetime.datetime.fromisoformat(s["at"])
    if (now - at).total_seconds() <= STALE_WAIT_SECONDS:
        return None
    if s["reason"].startswith("等背景 subagent") and subagent_running(card_dir, now):
        return None
    return "stale-wait-" + at.strftime("%Y%m%d%H%M%S")


def proxy_question(gates_path, gate_id):
    """代決清單裡那題的題目前 PROXY_QUESTION_CHARS 字，取自同一個殼的 gates.md：「問題:」那行加上底下到下一個欄位行之前的接續行，
    各行以一個空白接起來。找不到這題、沒有問題行或題目是空的回 None。"""
    part = late.gate_section(gates_path, gate_id)
    lines = part.splitlines() if part is not None else []
    start = next((i for i, line in enumerate(lines) if line.startswith("問題:")), None)
    if start is None:
        return None
    rest = []
    for line in lines[start + 1:]:
        if FIELD_LINE.match(line):
            break
        rest.append(line)
    text = " ".join(s for s in (line.strip() for line in [lines[start][len("問題:"):]] + rest) if s)
    return text[:PROXY_QUESTION_CHARS] or None


def proxy_answer(r, gates_path):
    """代決列的答案：協調者代答只留建議本身；lead 依 rules.md 或照使用者裁示答的保留 RULE_HEADS 的開頭，讓人分得出依據是什麼。
    RULE_HEADS 的列誰欄要是「你」（不帶 --by 的 opsx answer 寫的）、第 5 欄要是 gates_path 裡的 gate id：
    worker 與 grill 也會用 opsx log 記這些開頭，那是引用，不是答案。不是代決列回 None。"""
    if len(r) < 5:
        return None
    if r[1] == "協調者" and r[3].startswith(PROXY_PREFIX):
        return r[3][len(PROXY_PREFIX):].removeprefix(PROXY_HEADS_OLD[0]).removeprefix(PROXY_HEADS_OLD[1]).removesuffix(PROXY_TAIL_OLD)
    if r[1] == rulings.USER_WHO and any(h in r[3] for h in RULE_HEADS) and r[4] and late.gate_section(gates_path, r[4]) is not None:
        return r[3]
    return None


def proxy_rows(shell_dir, label):
    """一個殼的 decisions.tsv 裡替使用者答掉的 gate：協調者代答的列（answer.sh 寫的「協調者 已決定 自動採用：<答案> <gate id>」）
    與 lead 依 rules.md 或照使用者裁示答的列（「依使用者既定規則：<規則>」「依使用者裁示：<裁示原文>（decisions.tsv <時間>）」），回「<label><gate id> <題目> → <答案>」。decisions.tsv 不存在等於沒有代決。
    同一個 gate id 只列一筆：答案取最後一列，位置照第一次出現（dict 保留插入順序）。gates.md 對不到題目的 gate 不列。
    協調者在 pane 回 AskUserQuestion 沒有 gate，lead 用 opsx log 記成「coordinator 已決定 <題目> → 協調者判斷：…」，每列照原樣列成「<label>pane <那段文字>」。
    同樣格式但開頭是「補依據 <這個殼的 gate id> 」的列，是協調者補完依據的答案（lead 職責 2），取代那題原本的答案；
    沒有這個標記的列即使第一個詞碰巧是 gate id，也照原樣列成 pane。"""
    try:
        with open(os.path.join(shell_dir, "decisions.tsv"), encoding="utf-8") as f:
            lines = f.read().split("\n")
    except FileNotFoundError:
        return []
    gates_path = os.path.join(shell_dir, "gates.md")
    answers = {}
    for i, r in enumerate(line.split("\t") for line in lines):
        if len(r) >= 4 and r[1] == PANE_WHO and PANE_MARK in r[3]:
            head = r[3][len(REBASIS_HEAD):].split(" ", 1)[0] if r[3].startswith(REBASIS_HEAD) else None
            if head is not None and late.gate_section(gates_path, head) is not None:
                answers[head] = "協調者判斷：" + r[3].split(PANE_MARK, 1)[1]
            else:
                answers[(PANE_WHO, i)] = r[3]
            continue
        answer = proxy_answer(r, gates_path)
        if answer is not None:
            answers[r[4]] = answer
    questions = {g: proxy_question(gates_path, g) for g in answers if isinstance(g, str)}
    return ["%spane %s" % (label, a) if not isinstance(g, str) else "%s%s %s → %s" % (label, g, questions[g], a)
            for g, a in answers.items() if not isinstance(g, str) or questions[g] is not None]


def proxy_line(card_dir):
    """可以合併通知的代決行：主殼與每個子 change 的 decisions.tsv，子 change 的列標 <子>/。回 (那行, 讀不到的錯誤或 None)。
    讀不了照樣回一行：清單是附帶資訊，不能擋住可以合併通知；錯誤由呼叫端記 log。"""
    subs = sorted(os.path.dirname(p) for p in glob.glob(os.path.join(card_dir, "subs", "*", "decisions.tsv")))
    try:
        rows = proxy_rows(card_dir, "")
        for sub_dir in subs:
            rows += proxy_rows(sub_dir, os.path.basename(sub_dir) + "/")
    except (OSError, UnicodeDecodeError) as e:
        return "代決：讀不到（%s）" % e, e
    return "代決：" + ("；".join(rows) or "無"), None


def main():
    state, dry = sys.argv[1], "--dry" in sys.argv[2:]
    rerun = os.path.join(state, "coordinator.rerun")
    # process 死掉時 kernel 會放掉 flock，所以不用處理殘留的 lock 檔
    with safefile.open_lock(os.path.join(state, "coordinator.lock")) as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            # 不等也不搶：同時跑兩輪會答同一個 gate、重派同一張卡兩次。拿著 lock 的那輪結束前會看到記號補跑
            if not dry:
                with safefile.open_lock(rerun):
                    pass
            Round(state, dry).log("-- 另一輪 coordinator 在跑，留下重跑記號")
            return 0
        rc = one_round(state, dry)
        # 補跑一次為限：事件連發時不一直跑下去，之後的記號留給下一次
        if not dry and os.path.exists(rerun):
            os.remove(rerun)
            rc = one_round(state, dry) or rc
    return rc


def one_round(state, dry):
    r = Round(state, dry)
    # 失敗要跨輪記住，但 load 失敗時 memo 可能讀不到，所以另用一個標記檔：有它就是上一則送出的是「跑不起來」
    failing = os.path.join(state, "coordinate-failing")
    try:
        data = r.load()
    except CoordinateError as e:
        r.log("!! coordinator 這輪不跑：%s" % e)
        if not os.path.exists(failing) and r.deliver("coordinate-failing", "協調者跑不起來", "這輪不跑：%s" % str(e)[:300]):
            safefile.write_atomic(failing, r.now.isoformat(timespec="seconds") + "\n")
        return 1
    r.log("== coordinator 開始" + ("（dry）" if r.dry else ""))
    r.ensure_pane_watch()
    r.remember_coordinator()
    repo_paths = data["repo_paths"]
    items = r.log_coordinator_todo(data)
    r.run_mechanical(items, repo_paths)
    if not r.dry:
        ring3.drop_archived(state, chain.is_archived, r.log, r.ring3_db_left)
    r.wake_one_shot(items, data)
    cards = [c for c in data["cards"] if not c["archived"]]
    r.busy_panes = live_panes(r.dispatch_file, r.agents, released_keys(cards), finished_panes(data["orphans"]))
    r.session_done = {"%s/%s" % (o["repo"], o["slug"]) for o in data["orphans"] if o["reason"] == "session-done"}
    r.close_gone_released()
    # agent 自己 /archive 是收尾的正常路徑，不會經過 clean_up：主 checkout 每輪都要比一次
    for repo, top in sorted(repo_paths.items()):
        r.update_main(repo, top)

    merged = [c for c in cards if is_merged(c)]
    # 收不收尾都先標 workplan，依賴它的卡才不被擋；opsx late 每次都 git fetch，有東西要標才跑
    late_ok = {}
    for c in merged:
        top = repo_paths[c["repo"]]
        got = r.merged_marks(top, c["slug"])
        if got and got[1]:
            late_ok[card_key(c)] = r.no_late_commits(top, c)
            if late_ok[card_key(c)]:
                r.mark_merged(top, c["slug"])
    merged_keys = {card_key(c) for c in merged}
    for k in [k for k in r.memo["_archive_sent"] if k not in merged_keys]:
        del r.memo["_archive_sent"][k]
    orphans = []
    for c in merged:
        if card_key(c) not in r.dispatch_file:
            waiting = waiting_on(r.workplan(repo_paths[c["repo"]]), c["slug"])
            r.log("?? %s 已合併但從沒派過，歸檔留給人%s" % (card_key(c), "；在等它的 PR：" + "、".join(waiting) if waiting else ""))
        elif owner_gone(c) or r.nobody_archiving(c, late_ok.get(card_key(c)) is False):
            orphans.append(c)
    orphans = [c for c in orphans if (late_ok[card_key(c)] if card_key(c) in late_ok else r.no_late_commits(repo_paths[c["repo"]], c))]
    done = []
    for repo in sorted({c["repo"] for c in orphans}):
        done += r.clean_up(repo_paths[repo], [c for c in orphans if c["repo"] == repo])
    live = [c for c in cards if c not in merged]
    r.settle_parked(live)
    paused = r.usage_limit_paused(live)
    r.send_continue(live, paused)
    if not paused:
        r.submit_sweep(live)
        # 已合併、這輪沒收尾的卡不走下面的 handle_gate，但 Stop 檢查照樣為歸協調者的題擋停，所以題要送到
        for c in [c for c in merged if c not in orphans and c["waiting"]]:
            verdict = gaterule.decide(c["waiting"])
            if verdict == ("coordinator", "judge") or (verdict == ("coordinator", "run") and c["dispatch"]):
                r.gate_human(c, c["waiting"], verdict)

    for c in live:
        w = c["waiting"]
        if not w:
            r.forget_waiting(c, live)
        # NOT_GATES 只通知人，或只列在看板
        if c["dispatch"] and w and w["type"] not in NOT_GATES and not paused:
            try:
                r.handle_gate(c, repo_paths[c["repo"]])
            except DispatchFieldError as e:
                r.bad_dispatch(c, e)
        elif w and w["type"] not in NOT_GATES and not paused:
            # 沒派出的卡只處理交協調者判斷的題：判斷不需要 pane；留給人的看板上就看得到，代跑沒有 worktree 可跑
            verdict = gaterule.decide(w)
            if verdict == ("coordinator", "judge"):
                r.gate_human(c, w, verdict)
        # 推了新 commit 再全綠是新的一次，所以綁 head sha；同一個 head 之後又代答了題，人要看到新的清單，所以也綁清單內容
        if w and w["type"] == "可以合併":
            card_dir = os.path.join(repo_paths[c["repo"]], "openspec", "changes", c["slug"])
            proxy, err = proxy_line(card_dir)
            if err is not None:
                r.log("?? %s 代決清單讀不到：%s" % (card_key(c), err))
            # 讀不到時錯誤訊息每輪可能不同，鍵用固定字，不然同一個 head 會一直重送
            digest = hashlib.sha1(("讀不到" if err is not None else proxy).encode("utf-8")).hexdigest()[:8]
            r.notify(c, "ready", "%s/%s" % (c["mr"]["head_sha"], digest), "可以合併", "看板按「合併」：%s · 邏輯表：[logic-map.md](file://%s) · %s"
                     % (c["mr"]["url"], os.path.join(card_dir, "logic-map.md"), proxy))
        if w and w["type"] == "report 待你決定":
            r.notify(c, "report", c["mr"]["head_sha"] + "/" + w["question"], "report 待你決定", w["question"] + "：" + c["mr"]["url"])
        # 沒有 stuck 是升級前的 MR 快取、有 error 是查不到：都分不出卡住沒有，不推也不清鍵
        if c["mr"] and "stuck" in c["mr"] and not c["mr"]["error"]:
            reason = c["mr"]["stuck"]
            # 使用者還沒審過的 MR 不修也不通知，CI 紅與衝突等審過再一次處理；被關掉就沒得審了，要說
            if c["stage"] == "wait" and reason != "已關閉":
                reason = None
            ident = "%s/%s" % (c["mr"]["head_sha"], reason) if reason else None
            # 只有 CI 原因跟 commit 有關：新 commit 的 CI 結果是新的一件事，其他原因換 commit 還是同一件事
            if reason in ("已關閉", "衝突", "draft", "要求修改"):
                ident = reason
            r.forget_mr_stuck(c, ident)
            # session 的 pane 共用 agent 狀態：pane 在做別張卡時，這張卡的 MR 沒人在修
            # 用量上限暫停時 pane 沒額度，不交回，照舊通知人
            if reason and (c["agent_status"] != "working" or session_scope(c)) and (paused or not r.hand_back(c, reason)):
                r.notify(c, "mr-stuck", ident, "MR 卡在" + spaced(reason), "看板／MR：" + c["mr"]["url"])
        # 只剩 agent 處理得了的 report 項目時 pane 閒著沒人叫它，卡會一直停在等待中
        back = HAND_BACK.get(c["hold"])
        if (not paused and back and (c["agent_status"] != "working" or session_scope(c))
                and not r.hand_back(c, back[0], back[1])):
            r.notify(c, back[2], c["mr"]["head_sha"] if c["mr"] else "", "%s但交不回 pane" % c["hold"],
                     "卡在%s，pane 是互動模式、有 drive 或沒派出：在 pane 跑 /opsx-workflow:%s %s" % (spaced(back[0]), back[1], c["slug"]))
        # 用量上限暫停時 pane 沒額度，等待中一律會超時，推了也沒人能動
        if not paused:
            r.watch_waiting(c)
    if not paused:
        r.notify_sub_gates(data.get("sessions") or [], repo_paths)
    for c in live:
        if paused or not c["dispatch"] or card_key(c) in r.memo["_parked"]:
            continue
        # 等使用者審：pane 收掉是正常的，不重派
        if c["stage"] == "wait":
            continue
        if c["dispatch"].get("handed_to"):
            r.handed_off(c, repo_paths[c["repo"]])
            continue
        r.open_pending_install_gate(c, repo_paths[c["repo"]])
        try:
            # relaunch 的空窗裡 claude 已經 /exit、drive_pid 已清，看起來像 agent 不在、沒有 drive；這時動 pane 會打斷 relaunch
            busy = r.relaunching(c)
            if busy:
                r.log("-- %s %s 從 %s 起在 relaunch，這輪不動 pane" % (card_key(c), busy[0], busy[1]))
                continue
            dead = drive_dead(card_key(c), c["slug"], c["dispatch"])
            if c["agent_status"] == "unknown":
                r.redispatch(c, repo_paths[c["repo"]], "agent 不在 herdr 裡（pane %s）" % c["dispatch"].get("pane"))
            elif dead:
                r.redispatch(c, repo_paths[c["repo"]], dead)
            else:
                r.check_args(c, repo_paths[c["repo"]])
                r.open_stale_wait_gate(c, repo_paths[c["repo"]])
                r.dead_pane(c, repo_paths[c["repo"]])
                if card_key(c) not in r.redispatched_now:
                    r.revive(c, repo_paths[c["repo"]])
        except DispatchFieldError as e:
            r.bad_dispatch(c, e)
    # <state>/dispatch-paused 在時不派新卡、不補收件匣；重派死掉的卡、gate 通知照常。每輪記一行，看 log 就知道為什麼沒派
    pause_file = os.path.join(r.state, "dispatch-paused")
    if os.path.exists(pause_file):
        r.log("-- dispatch-paused 在，暫停派新卡（刪 %s 恢復）" % pause_file)
    elif not paused:
        r.fill_inbox(live, repo_paths, r.dispatch_features(repo_paths, r.dispatch_new(live, repo_paths)))
    # 用量上限暫停時照樣比對：通知不佔 pane
    r.notify_todo(cards)
    r.watch_reachability(items)
    r.watch_line(cards, items)
    r.act(["opsx", "reap"])   # 失敗 act 已經記 log；孤兒的判斷與關閉條件都在 opsx reap
    r.save()
    # collect 的存活檢查讀這一列：dry 不算真的跑過一輪，不寫。時間取跑完的這一刻，跑得久的一輪才不會被當成停了
    if not r.dry:
        r.now = datetime.datetime.now().astimezone()
        r.log("== 結束：%d 張卡，收尾 %d 張" % (len(live), len(done)))
        # 跑完一輪才算恢復：讀到資料後中途壞掉的一輪不送
        if os.path.exists(failing) and r.deliver("coordinate-recovered", "協調者已恢復", "這輪照常跑"):
            os.remove(failing)
    return 0


if __name__ == "__main__":
    sys.exit(main())
