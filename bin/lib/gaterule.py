"""一個 gate 要通知人、停 pane 等別張卡、交協調者 session 代跑，還是交協調者 session 判斷；協調者與 collect 共用。
只看 waiting，不看 repo、不讀檔、不跑指令、不通知。autopilot 與沒派出的卡，有建議的 decision 交協調者 session
查規格、對照原則後作答（建議只是參考，這裡不替它選）；互動模式的卡（waiting 的 mode 是 interactive）的 decision
交使用者，只有一個主 change 的 split 除外；approval、第三級、花錢、對外、合併與要人動手的題由使用者答。
代跑是照建議跑一次指令、把結果貼回，不是替人做決定。

decide(waiting) 回傳四種處置之一：
  ("human", reason)          留給人；reason 是理由代碼，文字由呼叫端對照
  ("park", waits_on)         等 waits_on 那張卡合進 main
  ("coordinator", "run")     needs: run 且 by: coordinator，協調者 session 照建議跑
  ("coordinator", "judge")   有建議的 decision，協調者 session 判斷後作答；沒有建議的題留給人
"""
import re

# 建議裡有這些字，代表要人動手
HUMAN_WORDS = (
    "使用者", "沙盒外", "自己跑", "本人", "人工", "跑指令", "跑腳本", "貼路徑",
    "你自己", "你在終端機", "你的終端機", "在你平常的", "你在 sandbox 外", "你在沙盒外", "要你做", "要你跑", "你一條命令",
    "你在看板")
# 要人錄音錄影；記錄、紀錄、目錄、收錄、附錄、語錄、登錄、抄錄不算
HUMAN_RECORD = re.compile(r"(?<![記紀目收附語登抄])錄(完|一次|下)")
HUMAN_QUESTION = ("只有你能做", "誰來跑")
# 協調者會照抄建議去跑，git merge origin/main 這類指令也不能交給它，所以代跑檢查刻意用寬的字詞比對
MERGE_WORDS = ("合併", "merge")
# 只認 MR 語境的合併：合併兩個 helper、git merge origin/main、合併卡片都不算。中文前後不能用 \b，因為 Python 把中文當成 \w
MR_MERGE = re.compile(
    r"mr-merge|merge[ _-]request|(merge|合併) ?api(?![a-z])"
    r"|(合併|merge) ?((mr|pr)s?|![0-9]+)(?![a-z0-9])|(?<![a-z])((mr|pr)s?|![0-9]+) ?(合併|merge)"
    r"|合進 ?main(?![a-z])|merge (into|to) main(?![a-z])|按合併|合 ?[!#][0-9]"
    # 「MR 要進 main」與直接推 main 的效果就是合併；「進 main 前」是在講時機，不算
    r"|(?<![a-z])(mr|pr)s?(?![a-z])[^，,。？?！!；;\n]{0,10}進 ?(main|master)(?![a-z0-9_/-])(?! ?[之以]?前)"
    r"|(push|推) ?(--?[a-z-]+ )*((origin|gitlab|github|upstream) )?([a-z0-9_/.-]+:|[到上進至]|to )? ?((origin|gitlab|github|upstream)/)?(main|master)(?![a-z0-9_/-])",
    re.IGNORECASE)
# 白名單沒寫到的說法改看兩個訊號：先拿掉 BRANCH_SYNC 比中的說法，剩下的同時有合併字眼與 MR 錨點才算。origin/main 是本地同步，不算錨點
MERGE_WORD = re.compile(r"合併|merge", re.IGNORECASE)
MR_ANCHOR = re.compile(
    r"(?<![a-z])(mr|pr)s?(?![a-z])|merge[ _-]request|pull[ _-]request|[!#][0-9]+|(?<!origin/)(?<![a-z])(main|master)(?![a-z])",
    re.IGNORECASE)
# 把 main 合進這張卡自己的分支、解合併衝突的說法（git merge --abort、merge gitlab/main、合併衝突）是本地同步，不是合併 MR。
# 光寫的 merge main 常是「把 MR 合進 main」，所以要有 git 或 remote 前綴才剝
MAIN_INTO_BRANCH = (
    r"git merge (--[a-z-]+ )*([a-z0-9_-]+/)?(main|master)(?![a-z0-9_-])"
    r"|merge (--[a-z-]+ )*[a-z0-9_-]+/(main|master)(?![a-z0-9_-])"
    r"|把 ?([a-z0-9_-]+/)?(main|master) ?(合併|併|合)進")
BRANCH_SYNC = re.compile(
    r"git merge --(abort|continue)|" + MAIN_INTO_BRANCH + r"|(合併|merge) ?衝突|merge conflicts?",
    re.IGNORECASE)
# 合併字旁邊有授權字（要授權合併嗎、Ready to merge?）是在問要不要合併，沒有 MR 錨點也交人
MERGE_AUTH = re.compile(r"授權|允許|可以|同意|批准|(?<![a-z])(ready|now|should)(?![a-z])", re.IGNORECASE)
# 把 main 併進分支的片段（「把 gitlab/main 合併進分支」）剝掉後，剩下的合併字加授權字（「git merge origin/main 有衝突，可以合併嗎」）
# 仍是問合併授權，交人。只講合併衝突的不算：「合併衝突解完，可以合併嗎」是在問合併 MR
MAIN_SYNC = re.compile(MAIN_INTO_BRANCH, re.IGNORECASE)
# 第三級動作（部署、動 prod、強推、刪資料、打 tag、改 CI、secrets）、花錢與對外發話。單獨的 CI 不算：「等 CI 綠」是操作題，不是改 CI。
# 英文字詞只有右字界，不比中更長的英文字（secretary、process.env、動 circuit），但 camelCase 的 clientSecret、redeploy 照比中
LEVEL3 = re.compile(
    r"deploy|部署"
    r"|force[- ]?push|push --force|push -f|強推|drop table|(?<![a-z])truncate(?![a-z])|刪資料|刪除資料"
    r"|drop (column|database|schema)|delete from|rm -rf|reset --hard|刪除?(欄位|表|分支)|git tag|打 ?tag|push --tags"
    r"|(?<![a-z0-9])prod(uction)?(?![a-z0-9])"
    r"|\.gitlab-ci|\.github/workflows|[改動] ?ci(?![a-z])|(?<![a-z])ci ?[設檔]"
    r"|(?<![a-z])ci[ ._-]?(ya?ml|pipelines?|config|workflows?|jobs?)(?![a-z])"
    r"|(?<![a-z])(update|change|edit|modify|fix|tweak) (the )?ci(?![a-z])"
    r"|secrets?(?![a-z])|(?<![a-z])sops(?![a-z])|(?<![a-z0-9_])\.env(?![a-z])|金鑰|憑證|api key|credentials?(?![a-z])"
    r"|花錢|付費|費用|購買|訂閱|(?<![a-z])billing(?![a-z])|對外|對客戶|發信|寄信|send email|發公告|issue 留言|issue comment",
    re.IGNORECASE)
# 建議開頭的選項代號（「A」「選 A（最快）」「建議選 b」「選 1。理由」「照 B」），它指向的選項全文也要比 LEVEL3、合併與要人動手
CHOICE = re.compile(r"\s*(?:照)?\s*(?:建議)?\s*(?:選項?)?\s*[(（]?([A-Za-z0-9]+)(?![A-Za-z0-9])")
# 邏輯表 ⚠ gate 的建議「1A 2B」是逐項選擇；ITEM 是 waiting.items 裡一項的題號
ITEM_PICK = re.compile(r"([0-9]+)\s*([A-Za-z])(?![A-Za-z0-9])")
ITEM = re.compile(r"\s*([0-9]+)\s")
# 同一張卡第 3 個產表失敗 gate 起交人：連續失敗多半不是重跑能解
LOGIC_MAP_FAILED = re.compile(r"logic-map-failed-([0-9]+)")
LOGIC_MAP_FAILED_LIMIT = 3
# explore 寫的拆法確認 gate 的 id
SPLIT_GATE = "split"
# explore 拆卡後問要不要派子卡的 gate id 開頭：派卡是使用者與 coordinate 的派工上限的事，有建議也不代答
DISPATCH_GATE = "dispatch-"
# 協調者一個週期的分鐘數：等協調者滿這麼久重開；collect 用它算交協調者判斷的題開著多久算協調者答不了、要人
REDISPATCH_MINUTES = 10
# drive、Stop hook 卡住，協調者等背景工作太久、補的 drive 起不來、交接的子卡找不到時寫的 gate 標題
# （drive-<站>-<n>、卡在接 /<站> [#<n>]、stale-wait-<時間>、drive-down-<時間>、handed-missing[-<時間>]）：建議欄是給人看的提示，不是答案
STUCK_GATE = re.compile(r"drive-[a-z]+-[0-9]+|卡在接 /[a-z]+( #[0-9]+)?|stale-wait-[0-9]+|handed-missing(-[0-9]+)?")


def is_mr_merge(text):
    rest = BRANCH_SYNC.sub(" ", text)
    return bool(MR_MERGE.search(text) or (MERGE_WORD.search(rest) and MR_ANCHOR.search(rest)))


def asks_merge_auth(text):
    # 剝掉併 main 那段再看：併 main 之外還問可不可以合併的，仍是合併授權
    rest = MAIN_SYNC.sub(" ", text)
    return bool(MERGE_WORD.search(rest) and MERGE_AUTH.search(rest))


def chosen_option(recommended, options):
    """建議開頭是選項代號時，回以那個代號開頭的選項全文；建議開頭不是代號，或沒有選項用那個代號開頭，回空字串。"""
    m = CHOICE.match(recommended)
    if m is None:
        return ""
    label = re.compile(r"\s*(?:選項\s*)?[(（]?" + re.escape(m.group(1)) + r"(?![A-Za-z0-9])", re.IGNORECASE)
    return next((o for o in options if label.match(o)), "")


def item_choices(recommended, items):
    """逐項建議（「1A 2B」）在 items 裡選中的每個選項文字，用空格接起來。items 一項一行，
    形如「1 D3 欄位：A 直接 DROP COLUMN (Recommended) | B 保留」：以 | 分段，代號在段首或冒號之後，從代號取到段尾。
    標題帶 path:line、選項文字自己帶冒號（「A 改設定：刪除分支」）時都照比整個選項。"""
    by_number = {}
    for line in items:
        m = ITEM.match(line)
        if m:
            by_number[m.group(1)] = line
    picked = []
    for number, label in ITEM_PICK.findall(recommended):
        option = re.compile(r"(?:^|[：:])\s*([(（]?" + re.escape(label) + r"(?![A-Za-z0-9]).*)", re.IGNORECASE)
        picked += [m.group(1) for m in (option.search(s.strip()) for s in by_number.get(number, "").split("|")) if m]
    return " ".join(picked)


def decide(w):
    if "mode" not in w:
        raise KeyError("waiting 缺 mode 欄位（卡的派工模式，沒派出是 None）")
    if w["gate_id"] and STUCK_GATE.fullmatch(w["gate_id"]):
        return ("human", "stuck")
    failed = LOGIC_MAP_FAILED.fullmatch(w["gate_id"] or "")
    if failed and int(failed.group(1)) >= LOGIC_MAP_FAILED_LIMIT:
        return ("human", "stuck")
    if (w["gate_id"] or "").startswith(DISPATCH_GATE):
        return ("human", "dispatch")
    # 排在 type 前：approval 型的 push 題也交協調者，使用者在協調者 pane 按權限提示。
    # 合併類、等別張卡、type 不明、split 不交，往下照原規則
    merge_text = ((w.get("action") or "") + " " + (w.get("question") or "")).lower()
    # 協調者跑的就是建議欄，所以這裡連建議也比
    run_text = merge_text + " " + (w.get("recommended") or "").lower()
    if w.get("needs") == "run" and w.get("by") == "coordinator" and LEVEL3.search(run_text):
        return ("human", "level3")
    if (w.get("needs") == "run" and w.get("by") == "coordinator" and not w.get("waits_on")
            and w["type"] != "type 不明" and w["gate_id"] != SPLIT_GATE
            and not any(k in run_text for k in MERGE_WORDS)):
        return ("coordinator", "run")
    if w.get("needs") == "run":
        return ("human", "run")
    if w["type"] == "等待授權":
        # 合併永遠由人按：action 不一定剛好寫成 merge（mr-merge、external 打合併 API），題目也要看
        if (w.get("action") or "").lower() == "merge" or is_mr_merge(merge_text):
            return ("human", "merge-grant")
        return ("human", "approval")
    if w["type"] == "終端機等待輸入":
        return ("human", "terminal")
    if w["type"] == "type 不明":
        return ("human", "type")
    q = w.get("question") or ""
    pick = w.get("recommended") or (w.get("options") or [None])[0]
    # gate 明寫 waits-on 才算等別張卡。要排在合併類規則前，不然會被它吃掉
    if w.get("waits_on"):
        return ("park", w["waits_on"])
    rec = w.get("recommended") or ""
    picked = chosen_option(rec, w.get("options") or []) + " " + item_choices(rec, w.get("items") or [])
    decision_text = " ".join((q, pick or "", picked))
    if is_mr_merge(decision_text) or asks_merge_auth(decision_text):
        return ("human", "merge")
    if LEVEL3.search(" ".join((q, rec, picked))):
        return ("human", "level3")
    if not pick:
        return ("human", "no-pick")
    hands_text = rec + " " + picked
    if any(k in hands_text for k in HUMAN_WORDS) or HUMAN_RECORD.search(hands_text) or any(k in q for k in HUMAN_QUESTION):
        return ("human", "hands")
    if not w.get("recommended"):
        return ("human", "no-rec")
    # split 帶著建議就只有一個主 change：collect 在兩個以上時拿掉建議
    if w["mode"] == "interactive" and w["gate_id"] != SPLIT_GATE:
        return ("human", "interactive")
    # 協調者判斷後轉給使用者的純產品偏好題，等的人已經是使用者
    if w.get("by") == "user":
        return ("human", "forwarded")
    return ("coordinator", "judge")
