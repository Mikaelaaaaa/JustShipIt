#!/usr/bin/env python3
"""opsx 看板的本機 server（herdr-board D1）。python3 標準庫，零依賴（要 3.11+，tomllib）。

    server.py [--port N] [--collect <json 檔>] [--state <dir>]

GET /            回 web/index.html。
GET /healthz     回 {"ok": true, "app": "opsx-board", "pid": <本行程 pid>, "token_fp": <sha256(token) 前 12 hex>}，不用 token，給 open-board.sh 探活；
                 app 與 pid 讓 open-board.sh 和 opsx stop --board 確認 pid 檔指的就是這支 server 才 kill；
                 token_fp 讓 open-board.sh 認出 board-token 檔換過、這支 server 的網址會一直 401。
GET /api/collect 回上一次 `opsx collect` 的結果（成功或失敗），超過 CACHE_S 秒就在背景刷新；--collect 給了檔就回那個檔（測試用）。
                 同一時間只跑一支 collect。server 剛啟動還沒有結果、或結果舊過 STALE_MAX_S 時，GET 等新的一輪跑完。
                 動作 POST 呼叫過 opsx 後快取作廢並在背景開跑一輪，之後的 GET 等到動作之後才開始的那輪結果。
                 背景監看到卡檔（status.json、gates.md、inbox.md）、dispatch.json、stop-said/ 變了，只在背景開跑一輪，GET 不等。
                 沒有請求、檔也沒變時不跑。
GET /api/log[?since=<iso>] 回 `opsx timeline [--since …]` 的輸出（紀錄 tab、抽屜、banner 用，開才拉，不快取）。
GET /api/card-files?card=<repo>/<slug>[&path=<相對路徑>] 列出或讀取卡目錄底下的檔。卡目錄取 collect 結果裡那張卡的 path，repo 要在 repo_paths 裡；
                 沒給 path 回 {ok, files[{p, s}], subs}，給了回 {ok, p, s, t}，超過 MAX_FILE 改回 {ok, p, s, big}。
                 路徑含 ..、絕對路徑、任何一段是符號連結回 400；卡或檔不存在回 404。specs/board-card-files/spec.md。
GET /api/output?card=<repo>/<slug> 由 runtime.read 從 <state>/dispatch.json 查出這張卡的 pane，跑 `herdr agent read <pane> --lines 10 --format text`，
                 回 {ok, text} 或 {ok: false, error}（抽屜「最後輸出」）。card 格式不對或沒給 card 回 400；查不到 pane 回 {ok: false, error}，都不叫 herdr。
POST /api/seen {at} 把 at 寫進 <state>/last-seen（banner 按「關閉」時送）。
POST /api/{answer,dispatch,merge,stop,new,file,drop,merge-card,split-out,sync,note} 轉呼叫對應的 `opsx` 子命令，POST /api/focus 跑 herdr agent focus <slug>；都回 {ok, stdout, stderr}。
POST /api/archive {slug, repo} 在 repo 根跑 `openspec archive <slug> -y`；只對 collect 裡已合併（mr.merged_at）而且沒有活 pane
                 （dispatch 是 null 或 agent_status 是 unknown）的活卡，不符回 422、不叫 openspec。specs/board-actions「歸檔已合併的卡」。
POST /api/priority {repo, slug, level, reason} 轉 `opsx priority <slug> --set <level> --reason <理由> --repo <repo>`；
                 level 不是 P0/P1/P2 或理由空白回 400，不叫 opsx。
POST /api/paste {name, text, repo?, not_security?, files: [{name, data(base64)}]} 把檔寫進暫存資料夾，轉呼叫 `opsx new --name <卡名> [--repo] [--not-security <理由>] [--evidence <多行貼上的全文>] --attach <檔>… -- <一句話>`，
                 跑完刪暫存。body 上限 PASTE_MAX_BODY，其他 POST 是 MAX_BODY。

/api/* 要 header X-Opsx-Token 等於 <state>/board-token（第一次啟動時產生，之後重用）。只聽 127.0.0.1。
opsx 用 plugin 自己的 bin/opsx（不靠 PATH），並把 --state 透過 OPSX_STATE_DIR 傳下去，兩邊讀同一份狀態。
動作本身在 bin/lib/{answer,merge,dispatch,stop,new,file,drop,sync,note}.sh；
sync 以退出碼 3 結束（另一支同步還在跑）回 409，這裡只做參數對應與驗證。
"""
from __future__ import annotations

import argparse
import base64
import binascii
import datetime
import errno
import glob
import hashlib
import json
import os
import pathlib
import re
import secrets
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import tomllib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "bin" / "lib"))
import runtime  # noqa: E402

OPSX = pathlib.Path(os.environ.get("OPSX_TEST_OPSX") or HERE.parent / "bin" / "opsx")   # 測試換成假的 opsx
INDEX = HERE / "web" / "index.html"
SLUG_RE = re.compile(r"^[a-z][a-z0-9_-]{0,63}$")
REPO_LABEL_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
TOKEN_RE = re.compile(r"^[A-Za-z0-9_-]{32,}$")
COLLECT_TIMEOUT = 60
TIMELINE_TIMEOUT = 60
OUTPUT_TIMEOUT = 10
ACTION_TIMEOUT = 120
CACHE_S = 3
STALE_MAX_S = float(os.environ.get("OPSX_TEST_STALE_MAX_S") or 30)   # 快取舊過這個秒數，GET 等新一輪；測試縮短
WATCH_S = float(os.environ.get("OPSX_TEST_WATCH_S") or 1)   # 監看卡檔的間隔；測試縮短
CARD_FILES = ("status.json", "gates.md", "inbox.md")
MAX_BODY = 64 * 1024
PASTE_MAX_BODY = 64 * 1024 * 1024   # base64 多三分之一，夠一次帶四個 10 MB 的檔（五個是 69.9 MB）
NAME_MAX = 128
NAME_MAX_BYTES = 255   # 多數檔案系統的單一檔名上限是 255 bytes，CJK 一字三 bytes
# 一句話會進 argv，太長的一行（壓縮過的 JSON、log）會讓 exec 回 E2BIG；全文另存在 paste.md
ONE_LINER_MAX = 200
EVIDENCE_MAX = 4000   # 2 MB 的貼上整段當參數會超過系統的參數長度上限
MAX_FILE = 60_000   # 卡內單檔超過就只回大小，不回內文
FILE_ORDER = ("inbox.md", "explore.md", "grill.md", "proposal.md", "design.md", "tasks.md",
              "report.md", "logic-map.md", "gates.md", "mr.md")

# 每個動作：有沒有 slug（有就是第一個位置參數）、必填欄位、選填 flag、尾端文字。
# arg：第二個位置參數取哪個欄位（照 slug 的格式檢查）；有它的動作把 slug 與它放在 flag 之後，因為 split-out 的參數迴圈遇到第一個非選項就停。
ACTIONS = {
    "answer": {"slug": True, "required": ("gate", "text"), "flags": ("sub", "gate", "grant", "repo"), "trailing": "text"},
    "approve": {"slug": True, "required": (), "flags": ("repo", "sha"), "trailing": None},
    "merge": {"slug": True, "required": (), "flags": ("repo",), "trailing": None},
    "stop": {"slug": True, "required": (), "flags": ("repo",), "trailing": None},
    "dispatch": {"slug": True, "required": (), "flags": ("agent", "model", "mode", "kind", "repo", "note"), "trailing": None},
    "new": {"slug": False, "required": ("name", "text"), "flags": ("name", "repo", "not_security"), "trailing": "text"},
    "file": {"slug": True, "required": ("repo",), "flags": ("repo",), "trailing": None},
    "drop": {"slug": True, "required": ("text",), "flags": ("repo",), "trailing": "text"},
    "merge-card": {"slug": True, "required": ("into", "repo"), "flags": ("into", "repo"), "trailing": None},
    "split-out": {"slug": True, "required": ("id", "repo"), "flags": ("repo",), "trailing": None, "arg": "id"},
    "sync": {"slug": False, "required": (), "flags": ("source",), "trailing": None},
    "note": {"slug": True, "required": ("text",), "flags": ("repo",), "trailing": "text"},
    "reap": {"slug": False, "required": (), "flags": ("pane",), "trailing": None},
    # 不轉給 opsx：server 自己檢查條件後跑 openspec archive
    "archive": {"slug": True, "required": ("repo",), "flags": ("repo",), "trailing": None},
}
PANE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9:_-]{0,31}$")   # 不能以 - 開頭，免得被 herdr 當成旗標
FLAG_RE = {
    "sub": SLUG_RE,   # 會拼進 changes/<slug>/subs/<sub> 路徑，不能有 / 或 ..
    "into": SLUG_RE,   # 會拼進 changes/<into> 路徑
    "gate": re.compile(r"^[A-Za-z0-9_.-]{1,64}$"),
    "grant": re.compile(r"^(this|card|repo)$"),
    "agent": re.compile(r"^(claude|codex)$"),
    "model": re.compile(r"^[A-Za-z0-9_.:-]{1,64}$"),
    "mode": re.compile(r"^(interactive|autopilot|drive)$"),
    "kind": re.compile(r"^(dev|bug-fix|refactoring|perf|experiment|ops|chore)$"),
    "repo": re.compile(r"^/[^\0]{1,1024}$"),
    "source": re.compile(r"^(gitlab|github|debt|obsidian|api)$"),
    "note": re.compile(r"^[^\n\r\0]{1,2000}\Z"),   # \Z 不是 $：$ 會放過結尾的 \n
    "sha": re.compile(r"^[0-9a-f]{7,40}\Z"),
    "pane": PANE_RE,
    "name": re.compile(r"^(?=.{1,32}\Z)[a-z][a-z0-9]*(?:-[a-z0-9]+)*\Z"),   # 卡名規則同 opsx new --name（kebab-case，最多 32 字）
    "not_security": re.compile(r"^[^\n\r\0]{1,2000}\Z"),   # 一句話含守衛字眼時 opsx new 要的「不是安全問題的理由」，單行
}
LEVELS = ("P0", "P1", "P2")


class Config:
    def __init__(self, state: pathlib.Path, collect_file: pathlib.Path | None):
        self.state = state.absolute()   # 子行程的 cwd 是 state，相對路徑會在 state 底下再解析一次
        self.collect_file = collect_file
        self.token = load_token(state / "board-token")
        self.cond = threading.Condition()
        # (at, started, status, payload)，at == 0 代表還沒有結果；失敗的結果（502）也存，下一個 GET 才看得到錯誤
        self.cached: tuple[float, float, int, dict] = (0.0, 0.0, 0, {})
        self.running = False
        # 動作 POST 呼叫完 opsx 的時間。在這之前開始的 collect 結束時仍會寫快取，靠比開始時間把它當作過期
        self.invalidated_at = 0.0
        # 最近一次成功的 collect 回的 repo_paths：監看卡檔要看哪些 repo
        self.repos: dict = {}
        # 卡檔在 collect 跑的時候變了：這輪跑完再補一輪。不動 invalidated_at，GET 照舊先回快取
        self.dirty = False


def collect_once(cfg: Config, env: dict, started: float) -> None:
    """背景 thread 跑一輪 collect，寫進 cfg.cached 並叫醒等結果的 GET。"""
    # thread 裡丟出去的例外沒人接；不管怎麼結束都要放掉 running 並存一份結果，不然等結果的 GET 永遠卡住
    status, payload = 502, {"error": "opsx collect 沒跑完", "stderr": ""}
    try:
        try:
            r = run(["bash", str(OPSX), "collect"], COLLECT_TIMEOUT, env)
        except OSError as e:
            r = {"ok": False, "stderr": "opsx collect 跑不起來：%s" % e}
        if not r["ok"]:
            status, payload = 502, {"error": "opsx collect 失敗", "stderr": r["stderr"]}
        else:
            try:
                status, payload = 200, json.loads(r["stdout"])
            except json.JSONDecodeError as e:
                status, payload = 502, {"error": "opsx collect 回的不是 JSON：%s" % e}
            if status == 200 and not isinstance(payload, dict):
                status, payload = 502, {"error": "opsx collect 回的 JSON 不是物件，是 %s" % type(payload).__name__}
    finally:
        with cfg.cond:
            cfg.cached = (time.monotonic(), started, status, payload)
            if status == 200:
                cfg.repos = payload.get("repo_paths") or {}   # 舊版 collect 或測試 shim 沒給 repo_paths：沒有 repo 可看
            cfg.running = False
            # 跑到一半有動作作廢了快取：這輪不一定看得到動作寫的檔，馬上再跑一輪給動作之後的 GET
            if started <= cfg.invalidated_at or cfg.dirty:
                cfg.dirty = False
                kick(cfg, env)
            cfg.cond.notify_all()


def kick(cfg: Config, env: dict) -> None:
    """沒有 collect 在跑就在背景開跑一輪。呼叫端要握著 cfg.cond。"""
    if cfg.running:
        return
    cfg.running = True
    threading.Thread(target=collect_once, args=(cfg, env, time.monotonic()), daemon=True).start()


def invalidate(cfg: Config, env: dict) -> None:
    """作廢快取並在背景開跑一輪；已經有一支在跑時，它結束後 collect_once 會再開一輪。呼叫端不用握 cfg.cond。"""
    with cfg.cond:
        cfg.invalidated_at = time.monotonic()
        if cfg.collect_file is None:
            kick(cfg, env)


def stamp(path: str) -> tuple:
    try:
        st = os.stat(path)
    except OSError:   # glob 列到之後才被刪：記成讀不到，跟上一次比自然不同
        return (path, None, None)
    return (path, st.st_mtime_ns, st.st_size)


def signature(state: pathlib.Path, repos: list[str]) -> tuple:
    """卡檔與狀態檔的 (路徑, mtime, 大小)；檔或整個卡目錄消失時路徑從清單裡掉出去，簽名也跟著變。"""
    paths = [str(state / "dispatch.json"), *glob.glob(str(state / "stop-said" / "*"))]
    for repo in repos:
        changes = os.path.join(repo, "openspec", "changes")
        for name in CARD_FILES:
            paths += glob.glob(os.path.join(changes, "*", name)) + glob.glob(os.path.join(changes, "*", "subs", "*", name))
    return tuple(stamp(p) for p in sorted(paths))


def watch(cfg: Config, env: dict) -> None:
    """背景 thread：卡檔或狀態檔一變就在背景跑一輪 collect。repo 清單變了（第一次 collect 回來）只記下，不算卡變了。"""
    last_repos, last = None, None
    while True:
        with cfg.cond:
            repos = sorted(cfg.repos.values())
        sig = signature(cfg.state, repos)
        if repos == last_repos and sig != last:
            with cfg.cond:
                if cfg.running:
                    cfg.dirty = True
                else:
                    kick(cfg, env)
        last_repos, last = repos, sig
        time.sleep(WATCH_S)


def opsx_env(cfg: Config) -> dict:
    # 看板從 dispatch 的 agent pane 啟動時繼承 OPSX_CARD；留著，使用者按的 opsx new 會被當成 agent 開的卡
    env = {k: v for k, v in os.environ.items() if k != "OPSX_CARD"}
    return dict(env, OPSX_STATE_DIR=str(cfg.state))


def load_token(path: pathlib.Path) -> str:
    try:
        existing = path.read_text(encoding="utf-8").strip()
    except FileNotFoundError:
        existing = ""
    if TOKEN_RE.match(existing):
        return existing
    token = secrets.token_urlsafe(32)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)   # 一開始就 0600，沒有 0644 的窗口
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(token + "\n")
    os.replace(tmp, path)
    return token


def repo_ok(path: str) -> bool:
    """repo 只接受真的 repo 根（有 openspec/changes 的目錄），不是任意絕對路徑。"""
    p = pathlib.Path(path)
    return p.is_absolute() and (p / "openspec" / "changes").is_dir()


def write_atomic(path: pathlib.Path, text: str) -> None:
    tmp = path.with_suffix(".tmp")
    tmp.write_text(text, encoding="utf-8")
    os.replace(tmp, path)


def aware_iso(value: str) -> bool:
    """帶時區的 ISO 8601。沒有時區的時間跟 decisions.tsv 的列比不出先後。"""
    try:
        return datetime.datetime.fromisoformat(value).tzinfo is not None
    except ValueError:
        return False


def build_args(action: str, body: dict) -> list[str]:
    """把 POST body 對成 opsx 的參數。欄位不合格就 raise ValueError，呼叫端回 400。"""
    spec = ACTIONS[action]
    for k in (("slug",) if spec["slug"] else ()) + spec["required"]:
        if not isinstance(body.get(k), str) or not body[k].strip():
            raise ValueError("缺 %s" % k)
    args = [action, "--source", "me"] if action == "new" else [action]   # 看板是使用者按的；opsx new 在 agent worktree 裡拒絕 --source me，所以呼叫端用 state 目錄當 cwd
    positional = []
    if spec["slug"]:
        if not SLUG_RE.match(body["slug"]):
            raise ValueError("slug 不合格：%r" % body["slug"])
        positional.append(body["slug"])
    if "arg" in spec:
        v = body[spec["arg"]]
        if not SLUG_RE.match(v):
            raise ValueError("%s 不合格：%r" % (spec["arg"], v))
        positional.append(v)
    else:
        args += positional
        positional = []
    for flag in spec["flags"]:
        v = body.get(flag)
        if v is None or v == "":
            continue
        if not isinstance(v, str) or not FLAG_RE[flag].match(v):
            raise ValueError("%s 不合格：%r" % (flag, v))
        if flag == "repo" and not repo_ok(v):
            raise ValueError("repo 不是 opsx repo 的根目錄：%r" % v)
        args += ["--%s" % flag.replace("_", "-"), v]
    args += positional
    if action == "new":
        args += security_args(body, body[spec["trailing"]])
    if action == "approve":
        # 明講要或不要，opsx 才不會把沒給當成還沒問
        if not isinstance(body.get("auto_merge"), bool):
            raise ValueError("auto_merge 要是 true 或 false")
        args.append("--auto-merge" if body["auto_merge"] else "--no-auto-merge")
    if spec["trailing"]:
        text = body[spec["trailing"]]
        if "\n" in text or "\r" in text or "\0" in text:
            raise ValueError("text 不能有換行（會變成 gates.md 的新欄位）")
        args += ["--", text]   # 答案以 -- 開頭也送得進去
    return args


def security_args(body: dict, evidence: str) -> list[str]:
    """勾了「是安全問題」（security: true）就把卡標成安全事故，證據是一句話；跟 not_security 二擇一。"""
    security = body.get("security")
    if security is None or security is False:
        return []
    if security is not True:
        raise ValueError("security 要是 true 或 false：%r" % security)
    if body.get("not_security"):
        raise ValueError("security 與 not_security 只能給一個")
    return ["--kind-of-work", "incident", "--impact", "security", "--evidence", evidence]


def paste_parts(body: dict) -> tuple[list[str], list[tuple[str, bytes]], str]:
    """把 /api/paste 的 body 拆成 (--name 與 --repo 參數, [(檔名, 內容)], 一句話)。欄位不合格就 raise ValueError，呼叫端回 400。"""
    card_name, text, files = body.get("name"), body.get("text"), body.get("files")
    if not isinstance(card_name, str) or not FLAG_RE["name"].match(card_name):
        raise ValueError("name 不合格：%r" % card_name)
    if not isinstance(text, str):
        raise ValueError("text 要是字串：%r" % text)
    if "\0" in text:
        raise ValueError("text 不能有 NUL")
    if not isinstance(files, list):
        raise ValueError("files 要是陣列：%r" % files)
    decoded = []
    for f in files:
        if not isinstance(f, dict):
            raise ValueError("files 的每一筆要是物件：%r" % f)
        name, data = f.get("name"), f.get("data")
        if (not isinstance(name, str) or not name or len(name) > NAME_MAX or name.startswith(".")
                or any(ch in "/\\" or ord(ch) < 0x20 or ord(ch) == 0x7f for ch in name)):
            raise ValueError("檔名不合格：%r" % name)
        try:
            name_bytes = len(name.encode("utf-8"))
        except UnicodeEncodeError as e:
            raise ValueError("檔名不是合法的 UTF-8：%r" % name) from e
        if name_bytes > NAME_MAX_BYTES:
            raise ValueError("檔名超過 %d bytes：%r" % (NAME_MAX_BYTES, name))
        if not isinstance(data, str):
            raise ValueError("%s 的 data 要是 base64 字串：%r" % (name, data))
        try:
            decoded.append((name, base64.b64decode(data, validate=True)))
        except binascii.Error as e:
            raise ValueError("%s 的 data 不是合法 base64：%s" % (name, e)) from e
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    if not lines and not decoded:
        raise ValueError("text 與 files 至少要有一個非空")
    # 多行或第一行太長時，一句話取第一行開頭，全文另存成附件，opsx new 的單行規則就不必放寬。
    # 全文去掉換行另當 --evidence，守衛字眼在第二行以後 opsx new 才看得到
    evidence = ""
    if len(lines) > 1 or (lines and len(lines[0]) > ONE_LINER_MAX):
        decoded.insert(0, ("paste.md", text.encode("utf-8")))
        evidence = " ".join(lines)[:EVIDENCE_MAX]
    one_liner = lines[0][:ONE_LINER_MAX] if lines else "附件：%s" % decoded[0][0]
    repo = body.get("repo")
    flag_args = ["--name", card_name]
    if repo is not None and repo != "":
        if not isinstance(repo, str) or not FLAG_RE["repo"].match(repo) or not repo_ok(repo):
            raise ValueError("repo 不是 opsx repo 的根目錄：%r" % repo)
        flag_args += ["--repo", repo]
    reason = body.get("not_security")
    if reason is not None and reason != "":
        if not isinstance(reason, str) or not FLAG_RE["not_security"].match(reason):
            raise ValueError("not_security 不合格：%r" % reason)
        flag_args += ["--not-security", reason]
    security = security_args(body, evidence or one_liner)
    if evidence and not security:
        flag_args += ["--evidence", evidence]
    flag_args += security
    return flag_args, decoded, one_liner


def write_attachments(root: pathlib.Path, files: list[tuple[str, bytes]]) -> list[str]:
    """第 i 個檔寫進 root/<i>/，回 --attach 參數。同名（含只差大小寫）的檔各在自己的資料夾，opsx new 取 basename 時再改名成 -2。"""
    args = []
    for i, (name, data) in enumerate(files):
        d = root / str(i)
        d.mkdir()
        (d / name).write_bytes(data)
        args += ["--attach", str(d / name)]
    return args


def priority_args(body: dict) -> list[str]:
    """POST /api/priority 對成 `priority <slug> --set <level> --reason <理由> --repo <path>`。不合格 raise ValueError。"""
    slug, level, reason, repo = body.get("slug"), body.get("level"), body.get("reason"), body.get("repo")
    if not isinstance(slug, str) or not SLUG_RE.match(slug):
        raise ValueError("slug 不合格：%r" % slug)
    if level not in LEVELS:
        raise ValueError("level 要是 P0、P1、P2：%r" % level)
    if not isinstance(reason, str) or not reason.strip():
        raise ValueError("改等級要寫理由")
    if "\0" in reason:
        raise ValueError("reason 不能有 NUL")
    if not isinstance(repo, str) or not FLAG_RE["repo"].match(repo) or not repo_ok(repo):
        raise ValueError("repo 不是 opsx repo 的根目錄：%r" % repo)
    return ["priority", slug, "--set", level, "--reason", reason, "--repo", repo]


def valid_card(card: str) -> bool:
    """卡片身分 <repo>/<slug>：repo 是 collect 的 repo 標籤，slug 照 SLUG_RE。"""
    parts = card.split("/")
    return len(parts) == 2 and bool(REPO_LABEL_RE.fullmatch(parts[0])) and bool(SLUG_RE.fullmatch(parts[1]))


class CardFileError(Exception):
    """讀卡內檔案失敗：status 是要回的 HTTP 狀態，訊息給使用者看。"""

    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status


def card_dir(payload: dict, card: str) -> pathlib.Path:
    """collect 結果裡 <repo>/<slug> 的卡目錄。同名時取活卡；repo 沒登記、卡不在、目錄是符號連結或不在 repo 的 changes/ 底下都 raise。"""
    label, slug = card.split("/")
    repo = payload["repo_paths"].get(label)
    if repo is None:
        raise CardFileError(404, "repo 沒登記：%s" % label)
    hits = [c for c in payload["cards"] if c.get("repo") == label and c.get("slug") == slug]
    hits.sort(key=lambda c: bool(c.get("archived")))
    if not hits or not hits[0].get("path"):
        raise CardFileError(404, "找不到卡 %s" % card)
    d = pathlib.Path(hits[0]["path"].rstrip("/"))
    try:
        if stat.S_ISLNK(os.lstat(d).st_mode):
            raise CardFileError(400, "卡目錄是符號連結：%s" % card)
    except (FileNotFoundError, NotADirectoryError) as e:
        raise CardFileError(404, "卡目錄不在了：%s" % card) from e
    except PermissionError as e:
        raise CardFileError(400, "卡目錄讀不到：%s" % card) from e
    changes = os.path.realpath(os.path.join(repo, "openspec", "changes"))
    if os.path.commonpath([changes, os.path.realpath(d)]) != changes:
        raise CardFileError(400, "卡目錄不在 %s 底下：%s" % (changes, card))
    return d


def file_rank(rel: str) -> tuple:
    if rel in FILE_ORDER:
        return (0, FILE_ORDER.index(rel), rel)
    return (2 if rel.startswith("specs/") else 1, 0, rel)


class WalkRootError:
    """os.walk 的 onerror：卡目錄本身在走訪前被搬走（例如剛歸檔）或讀不到時，不回空清單而是 raise；
    子資料夾走訪中途消失或讀不到，只略過那個資料夾，其他檔照列。"""

    def __init__(self, root: pathlib.Path):
        self.root = os.path.realpath(root)

    def __call__(self, e: OSError) -> None:
        if os.path.realpath(e.filename) != self.root:
            return
        if isinstance(e, FileNotFoundError):
            raise CardFileError(404, "卡目錄不在了：%s" % e.filename) from e
        raise CardFileError(400, "卡目錄讀不到：%s" % e.filename) from e


def list_card_files(d: pathlib.Path) -> dict:
    """卡目錄底下的 .md（不跟符號連結）；subs/ 底下只算個數。"""
    files, subs = [], 0
    for root, _, names in os.walk(d, onerror=WalkRootError(d)):
        rel_root = os.path.relpath(root, d)
        in_subs = rel_root == "subs" or rel_root.startswith("subs" + os.sep)
        for name in names:
            full = os.path.join(root, name)
            try:
                st = os.lstat(full)
            except (FileNotFoundError, PermissionError):
                continue   # 走訪到一半被刪或讀不到的檔，清單不列
            if not name.endswith(".md") or not stat.S_ISREG(st.st_mode):
                continue
            if in_subs:
                subs += 1
            else:
                files.append({"p": os.path.relpath(full, d), "s": st.st_size})
    files.sort(key=lambda f: file_rank(f["p"]))
    return {"ok": True, "files": files, "subs": subs}


def read_card_file(d: pathlib.Path, rel: str) -> dict:
    """讀卡目錄底下、清單列得出來的一個 .md（不在 subs/）。每一段都 lstat，遇到符號連結就拒絕；最後一段再用 O_NOFOLLOW 開。"""
    parts = rel.split("/")
    if not rel or rel.startswith("/") or "\0" in rel or any(p in ("", ".", "..") for p in parts):
        raise CardFileError(400, "path 要是卡目錄底下的相對路徑，不能有 ..、空段或 NUL：%r" % rel)
    if not rel.endswith(".md") or parts[0] == "subs":
        raise CardFileError(400, "只讀清單列得出來的檔（subs/ 以外的 .md）：%r" % rel)
    cur = d
    for part in parts:
        cur = cur / part
        try:
            mode = os.lstat(cur).st_mode
        except (FileNotFoundError, NotADirectoryError) as e:
            raise CardFileError(404, "找不到 %s" % rel) from e
        except PermissionError as e:
            raise CardFileError(400, "%s 讀不到（權限）" % rel) from e
        except OSError as e:
            if e.errno != errno.ENAMETOOLONG:
                raise
            raise CardFileError(400, "%s 路徑太長" % rel) from e
        if stat.S_ISLNK(mode):
            raise CardFileError(400, "%s 經過符號連結，不讀" % rel)
    if not stat.S_ISREG(mode):
        raise CardFileError(400, "%s 不是一般檔" % rel)
    try:
        fd = os.open(cur, os.O_RDONLY | os.O_NOFOLLOW)
    except FileNotFoundError as e:
        raise CardFileError(404, "%s 在讀取前不見了" % rel) from e
    except PermissionError as e:
        raise CardFileError(400, "%s 讀不到（權限）" % rel) from e
    except OSError as e:
        if e.errno != errno.ELOOP:
            raise
        raise CardFileError(400, "%s 在讀取前換成了符號連結，不讀" % rel) from e
    with os.fdopen(fd, "rb") as f:
        size = os.fstat(f.fileno()).st_size
        if size > MAX_FILE:
            return {"ok": True, "p": rel, "s": size, "big": True}
        return {"ok": True, "p": rel, "s": size, "t": f.read().decode("utf-8", errors="replace")}


def archive_refusal(payload: dict, dispatch: dict, repo: str, slug: str) -> str | None:
    """歸檔條件不成立時回原因；成立回 None。repo 用實體路徑比對 collect 的 repo_paths。
    dispatch 是 <state>/dispatch.json：有條目的卡（含 stopped）由 opsx coordinate 收尾，看板只歸檔它留給人的那種。"""
    real = os.path.realpath(repo)
    labels = [k for k, v in payload["repo_paths"].items() if os.path.realpath(v) == real]
    card = next((c for c in payload["cards"] if c.get("repo") in labels and c.get("slug") == slug and not c.get("archived")), None)
    if card is None:
        return "%s 不是 %s 裡還沒歸檔的卡" % (slug, repo)
    if not (card.get("mr") or {}).get("merged_at"):
        return "%s 還沒合併，不能歸檔" % slug
    if "%s/%s" % (card["repo"], slug) in dispatch:
        return "%s 派過工，協調者會收尾（標 workplan、停 pane、清 worktree）" % slug
    if card.get("open_gates"):
        return "%s 還有開著的 gate（%s），先回答再歸檔" % (slug, "、".join(g["id"] for g in card["open_gates"]))
    subs = [s for sess in payload["sessions"] if sess["repo"] == card["repo"]
            for m in sess["mains"] if m["slug"] == slug for s in m["subs"] if s.get("open_gates")]
    if subs:
        return "%s 的子 change 還有開著的 gate（%s），先回答再歸檔" % (slug, "、".join(s["slug"] for s in subs))
    return None


def run(argv: list[str], timeout: int, env: dict, cwd: pathlib.Path | None = None) -> dict:
    """跑一個子行程；逾時殺整個 process group（collect 底下掛著幾百支 stage_of / python，只殺 bash 會留孤兒）。"""
    try:
        p = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace", env=env, cwd=cwd, start_new_session=True)
    except FileNotFoundError:
        return {"ok": False, "stdout": "", "stderr": "%s 不存在" % argv[0], "rc": 127}
    try:
        out, err = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        out, err = p.communicate()
        return {"ok": False, "stdout": out, "stderr": "%s 超過 %d 秒沒回，已整組殺掉" % (" ".join(argv[:2]), timeout), "rc": 124}
    return {"ok": p.returncode == 0, "stdout": out, "stderr": err, "rc": p.returncode}


def raise_terminal(state: pathlib.Path, env: dict) -> str | None:
    """把 config.toml 的 terminal_app 帶到前景；成功回 None，帶不起來回要給人看的一句話。"""
    path = state / "config.toml"
    where = "已在 herdr 切到該 pane，"
    try:
        app = tomllib.loads(path.read_text(encoding="utf-8")).get("terminal_app")
    except FileNotFoundError:
        app = None
    except (tomllib.TOMLDecodeError, UnicodeDecodeError, OSError) as e:
        return "%s但 %s 壞了或讀不到（%s），請切到終端機" % (where, path, e)
    if not isinstance(app, str) or not app or "\0" in app:
        return '%s請切到終端機。要自動帶到前景，在 %s 寫 terminal_app = "Warp"（換成你的 app）' % (where, path)
    r = run(["open", "-a", app], 10, env)
    if not r["ok"]:
        return "%s請切到 %s（open -a 失敗：%s）" % (where, app, r["stderr"].strip())
    return None


class Handler(BaseHTTPRequestHandler):
    cfg: Config  # 由 serve() 設

    def log_request(self, code="-", size="-"):  # noqa: D102 - 不把 query 裡的 token 印進 log
        # 第一行讀不懂（400）或太長（414）時，標準庫在設 path 之前就回錯，command 是 None 或空字串
        path = self.path.split("?")[0] if hasattr(self, "path") else "-"
        sys.stderr.write("%s %s %d\n" % (self.command or "-", path, int(code)))

    def log_message(self, fmt, *args):  # noqa: D102 - send_error 之後還會走 log_request 記狀態碼，這裡不另寫一行
        pass

    def send_json(self, status: int, obj) -> None:
        data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def authorised(self) -> bool:
        token = self.headers.get("X-Opsx-Token") or ""
        return bool(TOKEN_RE.match(token)) and secrets.compare_digest(token, self.cfg.token)

    def opsx_env(self) -> dict:
        return opsx_env(self.cfg)

    def collect(self) -> tuple[int, dict]:
        cfg = self.cfg
        if cfg.collect_file is not None:
            try:
                return 200, json.loads(cfg.collect_file.read_text(encoding="utf-8"))
            except (FileNotFoundError, json.JSONDecodeError) as e:
                return 500, {"error": "--collect 檔讀不到或不是 JSON：%s" % e}
        with cfg.cond:
            # 只等這個 GET 進來前的動作：動作前就送出的 GET 拿到它等的那輪就好，不必連後來的動作一起等
            floor = cfg.invalidated_at
            # 太舊的快取（分頁藏著、隔很久才有人查）不回，跟動作後一樣等這個 GET 之後才開始的那輪
            if cfg.cached[0] and time.monotonic() - cfg.cached[0] >= STALE_MAX_S:
                floor = time.monotonic()
            while cfg.cached[0] == 0 or cfg.cached[1] <= floor:
                kick(cfg, self.opsx_env())
                cfg.cond.wait()
            at, _, status, payload = cfg.cached
            if time.monotonic() - at >= CACHE_S:
                kick(cfg, self.opsx_env())
            return status, payload

    def invalidate(self) -> None:
        """動作呼叫過 opsx。"""
        invalidate(self.cfg, self.opsx_env())

    def do_GET(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if path == "/healthz":
            fp = hashlib.sha256(self.cfg.token.encode()).hexdigest()[:12]
            self.send_json(200, {"ok": True, "app": "opsx-board", "pid": os.getpid(), "token_fp": fp}); return
        if path == "/":
            try:
                data = INDEX.read_bytes()
            except FileNotFoundError:
                self.send_json(500, {"error": "web/index.html 不存在"}); return
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data); return
        if path == "/api/collect":
            if not self.authorised():
                self.send_json(401, {"error": "token"}); return
            status, payload = self.collect()
            self.send_json(status, payload); return
        if path == "/api/output":
            if not self.authorised():
                self.send_json(401, {"error": "token"}); return
            query = parse_qs(self.path.split("?", 1)[1] if "?" in self.path else "")
            if "card" not in query:
                self.send_json(400, {"error": "要給 card=<repo>/<slug>（不再收 pane=）"}); return
            card = query["card"][0]
            if not valid_card(card):
                self.send_json(400, {"error": "card 要是 <repo>/<slug>：%r" % card}); return
            try:
                argv = runtime.read(card=card, dispatch=self.cfg.state / "dispatch.json", lines=10)
            except runtime.MissingHandle as e:
                self.send_json(200, {"ok": False, "error": str(e)}); return
            r = run(argv, OUTPUT_TIMEOUT, self.opsx_env())
            if not r["ok"]:
                self.send_json(200, {"ok": False, "error": (r["stderr"] or r["stdout"]).strip() or "herdr agent read 失敗"}); return
            self.send_json(200, {"ok": True, "text": r["stdout"]}); return
        if path == "/api/card-files":
            if not self.authorised():
                self.send_json(401, {"error": "token"}); return
            query = parse_qs(self.path.split("?", 1)[1] if "?" in self.path else "", keep_blank_values=True)
            card = query.get("card", [""])[0]
            if not valid_card(card):
                self.send_json(400, {"ok": False, "error": "card 要是 <repo>/<slug>：%r" % card}); return
            status, payload = self.collect()
            if status != 200:
                self.send_json(502, {"ok": False, "error": "collect 失敗，找不到卡目錄：%s" % payload.get("error")}); return
            try:
                d = card_dir(payload, card)
                self.send_json(200, read_card_file(d, query["path"][0]) if "path" in query else list_card_files(d)); return
            except CardFileError as e:
                self.send_json(e.status, {"ok": False, "error": str(e)}); return
        if path == "/api/log":
            if not self.authorised():
                self.send_json(401, {"error": "token"}); return
            query = parse_qs(self.path.split("?", 1)[1] if "?" in self.path else "")
            args = ["bash", str(OPSX), "timeline"]
            if "since" in query:
                since = query["since"][0]
                if not aware_iso(since):
                    self.send_json(400, {"error": "since 要是帶時區的 ISO 8601：%r" % since}); return
                args += ["--since", since]
            r = run(args, TIMELINE_TIMEOUT, self.opsx_env())
            if not r["ok"]:
                self.send_json(502, {"error": "opsx timeline 失敗", "stderr": r["stderr"]}); return
            try:
                payload = json.loads(r["stdout"])
            except json.JSONDecodeError as e:
                self.send_json(502, {"error": "opsx timeline 回的不是 JSON：%s" % e}); return
            self.send_json(200, payload); return
        if path.startswith("/api/"):
            self.send_json(405 if path[5:] in ACTIONS or path[5:] in ("focus", "paste") else 404, {"error": path}); return
        self.send_json(404, {"error": path})

    def do_POST(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if not path.startswith("/api/"):
            self.send_json(404, {"error": path}); return
        if not self.authorised():
            self.send_json(401, {"error": "token"}); return
        action = path[5:]
        if action == "collect":
            self.send_json(405, {"error": "collect 是 GET"}); return
        if action not in ACTIONS and action not in ("focus", "seen", "priority", "paste"):
            self.send_json(404, {"error": "沒有這個動作：%s" % action}); return
        try:
            n = int(self.headers.get("Content-Length") or 0)
            if action == "paste" and n > PASTE_MAX_BODY:
                self.send_json(413, {"error": "body 超過 %d bytes：%d" % (PASTE_MAX_BODY, n)}); return
            if n < 0 or n > (PASTE_MAX_BODY if action == "paste" else MAX_BODY):
                raise ValueError("body 大小不合理：%d" % n)
            body = json.loads(self.rfile.read(n).decode("utf-8") or "{}")
            if not isinstance(body, dict):
                raise ValueError("body 要是物件")
            if action == "seen":
                at = body.get("at")
                if not isinstance(at, str) or not aware_iso(at):
                    raise ValueError("at 要是帶時區的 ISO 8601：%r" % at)
                write_atomic(self.cfg.state / "last-seen", at + "\n")
                self.send_json(200, {"ok": True}); return
            if action == "focus":
                # herdr pane focus 只收 --direction；跳到某個 agent 用 agent focus <name>，agent 名 = slug
                agent = body.get("agent")
                if not isinstance(agent, str) or not SLUG_RE.match(agent):
                    raise ValueError("agent 不合格：%r" % agent)
                r = run(runtime.focus(agent=agent), 10, self.opsx_env())
                if r["ok"]:
                    hint = raise_terminal(self.cfg.state, self.opsx_env())
                    if hint:
                        r["hint"] = hint
                self.send_json(200, r); return
            if action == "paste":
                flag_args, files, one_liner = paste_parts(body)
            else:
                args = priority_args(body) if action == "priority" else build_args(action, body)
        except (ValueError, json.JSONDecodeError) as e:
            self.send_json(400, {"error": str(e)}); return
        if action == "archive":
            path = self.cfg.state / "dispatch.json"
            try:
                dispatch = json.loads(path.read_text(encoding="utf-8"))
            except FileNotFoundError:
                dispatch = {}   # 沒有檔就是沒派過任何卡
            except json.JSONDecodeError as e:
                self.send_json(422, {"ok": False, "stdout": "", "stderr": "%s 不是 JSON，判斷不了誰會收尾：%s" % (path, e)}); return
            status, payload = self.collect()
            why = "collect 失敗：%s" % payload.get("error") if status != 200 else archive_refusal(payload, dispatch, body["repo"], body["slug"])
            if why:
                self.send_json(422, {"ok": False, "stdout": "", "stderr": why}); return
            r = run(["openspec", "archive", body["slug"], "-y"], ACTION_TIMEOUT, self.opsx_env(), pathlib.Path(body["repo"]))
            self.invalidate()
            self.send_json(200, r); return
        if action == "paste":
            with tempfile.TemporaryDirectory(prefix="opsx-paste.") as d:
                attach = write_attachments(pathlib.Path(d), files)
                r = run(["bash", str(OPSX), "new", "--source", "me", *flag_args, *attach, "--", one_liner], ACTION_TIMEOUT, self.opsx_env(), self.cfg.state)
            self.invalidate()
            self.send_json(200, r); return
        r = run(["bash", str(OPSX), *args], ACTION_TIMEOUT, self.opsx_env(), self.cfg.state if action == "new" else None)
        self.invalidate()
        # sync 的退出碼 3 是已有一支在跑；reap 的退出碼 2 是指定的 pane 不是孤兒
        self.send_json(409 if action == "sync" and r["rc"] == 3 else 422 if action == "reap" and r["rc"] == 2 else 200, r)


def serve(port: int, state: pathlib.Path, collect_file: pathlib.Path | None) -> None:
    Handler.cfg = Config(state, collect_file)
    if collect_file is None:
        threading.Thread(target=watch, args=(Handler.cfg, opsx_env(Handler.cfg)), daemon=True).start()
    httpd = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    httpd.daemon_threads = True
    print("listening http://127.0.0.1:%d/" % httpd.server_address[1], flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()


def main() -> None:
    ap = argparse.ArgumentParser(description="opsx 看板 server")
    ap.add_argument("--port", type=int, default=int(os.environ.get("OPSX_BOARD_PORT", "8791")))
    ap.add_argument("--collect", type=pathlib.Path, default=None, help="固定回這個 JSON 檔，不呼叫 opsx collect（測試、對照原型用）")
    ap.add_argument("--state", type=pathlib.Path, default=pathlib.Path(os.environ.get("OPSX_STATE_DIR") or pathlib.Path.home() / ".local/state/opsx"))
    a = ap.parse_args()
    serve(a.port, a.state, a.collect)


if __name__ == "__main__":
    main()
