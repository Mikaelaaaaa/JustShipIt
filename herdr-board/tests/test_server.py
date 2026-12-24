"""herdr-board/server.py：本機 server。驗收：specs/board-web/spec.md「本機 server」四個 Scenario（herdr-board 4.1）。

起一支真的 server（--port 0 隨機 port、--collect 固定 JSON），PATH 前置一個記錄參數的 opsx shim，用 urllib 打。
跑法：python3 -I herdr-board/tests/test_server.py（目錄名有連字號，不能用 -m unittest 的模組路徑），或 bash tests/run.sh（它會叫這支）。
"""
import base64
import errno
import hashlib
import http.client
import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.parse
import urllib.request
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[2]
SERVER = ROOT / "herdr-board" / "server.py"
sys.path.insert(0, str(ROOT / "herdr-board"))
import server  # noqa: E402  讀檔函式的單元測試直接呼叫，不經 HTTP


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode("ascii")


def start_server(env: dict, fixture: pathlib.Path | None, cwd: pathlib.Path | None = None) -> tuple[subprocess.Popen, str, int]:
    """起一支 server（--port 0），回 (proc, host, port)；等到 /healthz 回應。fixture 是 None 就不帶 --collect，collect 走 opsx。"""
    proc = subprocess.Popen(
        [sys.executable, "-I", str(SERVER), "--port", "0", *(["--collect", str(fixture)] if fixture else [])],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, text=True, cwd=cwd,
    )
    line = proc.stdout.readline()
    m = re.search(r"http://(127\.0\.0\.1):(\d+)/", line)
    if not m:
        proc.kill()
        raise AssertionError("server 沒印出監聽位址：%r %s" % (line, proc.stderr.read()))
    for _ in range(50):
        try:
            urllib.request.urlopen("http://127.0.0.1:%s/healthz" % m.group(2), timeout=1); break
        except (urllib.error.URLError, ConnectionError):
            time.sleep(0.05)
    return proc, m.group(1), int(m.group(2))


class ServerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-server."))
        cls.state = cls.tmp / "state"
        cls.state.mkdir()
        cls.log = cls.tmp / "opsx.log"
        cls.fail_flag = cls.tmp / "opsx.fail"
        cls.rc_file = cls.tmp / "opsx.rc"   # 有這個檔就以檔裡的數字退出（測 sync 的退出碼 3）
        shim_dir = cls.tmp / "bin"
        shim_dir.mkdir()
        cls.env_log = cls.tmp / "env.log"
        cls.cwd_log = cls.tmp / "cwd.log"
        cls.card_log = cls.tmp / "card.log"
        cls.herdr_log = cls.tmp / "herdr.log"
        cls.attached = cls.tmp / "attached"   # shim 執行當下把 --attach 的檔複製到這裡，server 回應後暫存檔已刪
        cls.attached.mkdir()
        cls.contents = cls.tmp / "attached.b64"   # 同名的檔在 attached/ 會互蓋，這裡依 --attach 順序一行一個 base64
        # server 跑的是 plugin 自己的 bin/opsx，不靠 PATH；測試用 OPSX_TEST_OPSX 指到這支假的
        shim = shim_dir / "opsx"
        shim.write_text(
            "#!/usr/bin/env bash\n"
            f'printf "%s\\n" "$*" >> "{cls.log}"\n'
            f'prev=; for a in "$@"; do if [ "$prev" = --attach ]; then cp "$a" "{cls.attached}/"; base64 < "$a" | tr -d "\\n" >> "{cls.contents}"; echo >> "{cls.contents}"; fi; prev="$a"; done\n'
            f'printf "OPSX_STATE_DIR=%s\\n" "${{OPSX_STATE_DIR:-}}" >> "{cls.env_log}"\n'
            f'pwd -P >> "{cls.cwd_log}"\n'
            f'printf "OPSX_CARD=%s\\n" "${{OPSX_CARD-unset}}" >> "{cls.card_log}"\n'
            f'if [ -f "{cls.fail_flag}" ]; then echo "opsx: 假的失敗" >&2; exit 2; fi\n'
            f'if [ -f "{cls.rc_file}" ]; then echo "opsx: 假的退出碼 $*" >&2; exit "$(cat "{cls.rc_file}")"; fi\n'
            'if [ "$1" = timeline ]; then echo \'{"generated_at": "g", "last_seen": null, "events": [], "errors": []}\'; exit 0; fi\n'
            'echo "ok: $1"\n'
        )
        shim.chmod(0o755)
        herdr = shim_dir / "herdr"
        herdr.write_text("#!/usr/bin/env bash\n" f'printf "%s\\n" "$*" >> "{cls.herdr_log}"\n'
                         'if [ "$3" = "w9:p9" ]; then echo "pane not found" >&2; exit 1; fi\n'
                         'if [ "$1 $2 $3" = "agent focus gone" ]; then echo "agent not found" >&2; exit 1; fi\n'
                         'if [ "$1 $2" = "agent read" ]; then printf "line 1\\nline 2\\n"; exit 0; fi\n'
                         'echo "{}"\n')
        herdr.chmod(0o755)
        cls.open_log = cls.tmp / "open.log"
        open_shim = shim_dir / "open"
        open_shim.write_text("#!/usr/bin/env bash\n" f'printf "%s\\n" "$*" >> "{cls.open_log}"\n'
                             'if [ "$2" = "Nope" ]; then echo "Unable to find application named Nope" >&2; exit 1; fi\n')
        open_shim.chmod(0o755)
        cls.config = cls.state / "config.toml"
        cls.repo = cls.tmp / "repo"
        (cls.repo / "openspec" / "changes").mkdir(parents=True)   # --repo 只收真的 opsx repo 根
        cls.fixture = cls.tmp / "collect.json"
        cls.fixture.write_text(json.dumps({"generated_at": "t", "scopes": [], "cards": [{"slug": "x"}], "unmatched_agents": [], "errors": []}))
        # server 從 dispatch 的 agent pane 啟動時會繼承 OPSX_CARD；看板按的卡是使用者開的，子行程不能看到它
        env = dict(os.environ, HERDR_ENV="1", OPSX_CARD="foo", OPSX_STATE_DIR=str(cls.state), OPSX_TEST_OPSX=str(shim), PATH=f"{shim_dir}:{os.environ['PATH']}")
        cls.proc, cls.host, cls.port = start_server(env, cls.fixture)
        cls.base = "http://127.0.0.1:%d" % cls.port
        cls.token = (cls.state / "board-token").read_text().strip()

    @classmethod
    def tearDownClass(cls):
        cls.proc.kill()
        cls.proc.wait()

    def req(self, path, body=None, token=None, method=None):
        data = json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(self.base + path, data=data, method=method or ("POST" if data else "GET"))
        if data is not None:
            r.add_header("Content-Type", "application/json")
        if token:
            r.add_header("X-Opsx-Token", token)
        try:
            with urllib.request.urlopen(r, timeout=5) as resp:
                return resp.status, resp.headers.get("Content-Type", ""), resp.read().decode()
        except urllib.error.HTTPError as e:
            return e.code, e.headers.get("Content-Type", ""), e.read().decode()

    def setUp(self):
        self.log.write_text("")
        self.cwd_log.write_text("")
        if self.fail_flag.exists():
            self.fail_flag.unlink()
        if self.rc_file.exists():
            self.rc_file.unlink()
        self.open_log.write_text("")
        self.herdr_log.write_text("")
        if self.config.exists():
            self.config.unlink()
        shutil.rmtree(self.attached)
        self.attached.mkdir()
        self.contents.write_text("")

    def paste_dir(self, pattern: str) -> pathlib.Path:
        """log 這一行要整行符合 pattern（`(\\S+)` 抓暫存資料夾），回暫存資料夾。"""
        line = self.log.read_text().strip()
        m = re.fullmatch(pattern, line)
        self.assertIsNotNone(m, line)
        return pathlib.Path(m.group(1))

    def test_paste_with_file(self):
        data = bytes(range(256)) * 4
        status, _, body = self.req("/api/paste", {"name": "x", "text": "鍵盤蓋住輸入框", "files": [{"name": "shot.png", "data": b64(data)}]}, token=self.token)
        self.assertEqual(status, 200, body)
        out = json.loads(body)
        self.assertTrue(out["ok"], out)
        self.assertIn("ok: new", out["stdout"])
        d = self.paste_dir(r"new --source me --name x --attach (\S+)/shot\.png -- 鍵盤蓋住輸入框")
        self.assertEqual((self.attached / "shot.png").read_bytes(), data)
        self.assertFalse(d.exists(), "回應後暫存資料夾要刪掉")

    def test_paste_multiline_saves_paste_md_first(self):
        text = "第一行\nhttps://example.com/x\n第三行"
        status, _, body = self.req("/api/paste", {"name": "x", "text": text, "files": []}, token=self.token)
        self.assertEqual(status, 200, body)
        d = self.paste_dir(r"new --source me --name x --evidence 第一行 https://example\.com/x 第三行 --attach (\S+)/paste\.md -- 第一行")
        self.assertEqual((self.attached / "paste.md").read_text(encoding="utf-8"), text)
        self.assertFalse(d.exists())
        self.log.write_text("")
        status, _, body = self.req("/api/paste", {"name": "x", "text": "\n  標題  \n內文", "files": [{"name": "a.txt", "data": b64(b"a")}]}, token=self.token)
        self.assertEqual(status, 200, body)
        self.paste_dir(r"new --source me --name x --evidence 標題 內文 --attach (\S+)/paste\.md --attach \S+/a\.txt -- 標題")

    def test_paste_multiline_hands_every_line_to_guard_check(self):
        # R6.2（D25）：守衛字眼在第三行也要讓 opsx new 看到，一句話只取第一行，所以全文當 --evidence
        text = "commit 閘門判錯\n細節\n這條指令繞過了 grant-gate"
        status, _, body = self.req("/api/paste", {"name": "x", "text": text, "files": []}, token=self.token)
        self.assertEqual(status, 200, body)
        self.paste_dir(r"new --source me --name x --evidence commit 閘門判錯 細節 這條指令繞過了 grant-gate --attach (\S+)/paste\.md -- commit 閘門判錯")
        self.log.write_text("")
        status, _, body = self.req("/api/paste", {"name": "x", "text": text, "files": [], "security": True}, token=self.token)
        self.assertEqual(status, 200, body)
        line = self.log.read_text().strip()
        self.assertEqual(line.count("--evidence "), 1, line)
        self.assertIn("--impact security --evidence commit 閘門判錯 細節 這條指令繞過了 grant-gate --attach", line)

    def test_paste_single_line_with_file_has_no_paste_md(self):
        self.req("/api/paste", {"name": "x", "text": "  一行  \n\n", "files": [{"name": "a.txt", "data": b64(b"a")}]}, token=self.token)
        self.paste_dir(r"new --source me --name x --attach (\S+)/a\.txt -- 一行")

    def test_paste_only_files(self):
        status, _, body = self.req("/api/paste", {"name": "x", "text": "", "files": [{"name": "log.txt", "data": b64(b"x")}, {"name": "b.txt", "data": ""}]}, token=self.token)
        self.assertEqual(status, 200, body)
        self.paste_dir(r"new --source me --name x --attach (\S+)/log\.txt --attach \S+/b\.txt -- 附件：log\.txt")

    def test_paste_with_repo(self):
        r = str(self.repo)
        status, _, body = self.req("/api/paste", {"name": "x", "text": "x", "repo": r, "files": [{"name": "a.png", "data": b64(b"p")}]}, token=self.token)
        self.assertEqual(status, 200, body)
        self.paste_dir(r"new --source me --name x --repo %s --attach (\S+)/a\.png -- x" % re.escape(r))
        status, _, body = self.req("/api/paste", {"name": "x", "text": "x", "repo": "/tmp", "files": []}, token=self.token)
        self.assertEqual(status, 400, body)

    def test_paste_same_name_twice_keeps_both(self):
        status, _, body = self.req("/api/paste", {"name": "x", "text": "a\nb", "files": [{"name": "paste.md", "data": b64(b"mine")}, {"name": "paste.md", "data": b64(b"again")}]}, token=self.token)
        self.assertEqual(status, 200, body)
        line = self.log.read_text().strip()
        paths = re.findall(r"--attach (\S+)", line)
        self.assertEqual([p.rsplit("/", 1)[1] for p in paths], ["paste.md"] * 3, line)
        self.assertEqual(len(set(paths)), 3, "同名的檔不能互相蓋掉：%s" % line)

    def test_paste_names_like_an_index_or_differing_in_case_keep_every_file(self):
        for names in (["a", "a", "1"], ["1", "1"], ["A.png", "a.png"]):
            datas = [("%s-%d" % (n, i)).encode() for i, n in enumerate(names)]
            self.contents.write_text("")
            status, _, body = self.req("/api/paste", {"name": "x", "text": "x", "files": [{"name": n, "data": b64(d)} for n, d in zip(names, datas)]}, token=self.token)
            self.assertEqual(status, 200, "%r: %s" % (names, body))
            self.assertEqual(self.contents.read_text().split(), [b64(d) for d in datas], names)

    def test_paste_long_first_line_is_cut_and_kept_in_paste_md(self):
        text = "x" * (2 * 1024 * 1024)
        status, _, body = self.req("/api/paste", {"name": "x", "text": text, "files": []}, token=self.token)
        self.assertEqual(status, 200, body)
        m = re.fullmatch(r"new --source me --name x --evidence (x+) --attach \S+/paste\.md -- (x+)", self.log.read_text().strip())
        self.assertIsNotNone(m)
        self.assertLessEqual(len(m.group(2)), 200)
        # 證據截在 4000 字：整段 2 MB 當參數會超過系統的參數長度上限
        self.assertEqual(len(m.group(1)), 4000)
        self.assertEqual((self.attached / "paste.md").read_text(encoding="utf-8"), text)

    def test_paste_rejects_bad_names_and_data(self):
        for bad in ("../x", ".env", "", "a\\b", "a\0b", "x" * 129, None, "a\n## 派工指示", "a\rb", "a\x1fb", "a\x7fb", "\ud800.png", "中" * 86):
            status, _, body = self.req("/api/paste", {"name": "x", "text": "x", "files": [{"name": bad, "data": b64(b"1")}]}, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (bad, body))
        for bad in ("!!!", "YQ", None):
            status, _, body = self.req("/api/paste", {"name": "x", "text": "x", "files": [{"name": "a.txt", "data": bad}]}, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (bad, body))
        for body_ in ({"name": "x", "text": "x"}, {"name": "x", "files": []}, {"name": "x", "text": "x", "files": "a"}, {"name": "x", "text": 1, "files": []}, {"name": "x", "text": "x", "files": ["a"]}, {"name": "x", "text": "a\0b", "files": []}):
            status, _, body = self.req("/api/paste", body_, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (body_, body))
        self.assertEqual(self.log.read_text(), "")
        self.assertEqual(self.req("/api/paste", {"name": "x", "text": "x", "files": []})[0], 401)

    def test_paste_needs_text_or_files(self):
        status, _, body = self.req("/api/paste", {"name": "x", "text": "  \n ", "files": []}, token=self.token)
        self.assertEqual(status, 400, body)
        self.assertEqual(self.log.read_text(), "")

    def test_paste_accepts_more_than_64k(self):
        data = os.urandom(200 * 1024)
        status, _, body = self.req("/api/paste", {"name": "x", "text": "大檔", "files": [{"name": "big.bin", "data": b64(data)}]}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual((self.attached / "big.bin").read_bytes(), data)

    def post_declared(self, path: str, length: int) -> int:
        """只送 header（Content-Length 是 length）不送 body，回 HTTP 狀態；server 不該等 body。"""
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.putrequest("POST", path)
        conn.putheader("X-Opsx-Token", self.token)
        conn.putheader("Content-Type", "application/json")
        conn.putheader("Content-Length", str(length))
        conn.endheaders()
        status = conn.getresponse().status
        conn.close()
        return status

    def test_paste_over_limit_is_413(self):
        self.assertEqual(self.post_declared("/api/paste", 64 * 1024 * 1024 + 1), 413)
        self.assertEqual(self.log.read_text(), "")

    def test_other_endpoints_keep_64k_limit(self):
        self.assertEqual(self.post_declared("/api/new", 64 * 1024 + 1), 400)
        self.assertEqual(self.log.read_text(), "")

    def test_binds_loopback_only(self):
        self.assertEqual(self.host, "127.0.0.1")

    def test_index_is_html(self):
        status, ctype, body = self.req("/")
        self.assertEqual(status, 200)
        self.assertIn("text/html", ctype)
        self.assertIn("<title>", body)

    def test_dispatch_dialog_has_two_modes(self):
        _, _, body = self.req("/")
        self.assertEqual(re.findall(r'name="md" value="([a-z]+)"', body), ["interactive", "autopilot"])

    def test_token_is_generated_and_required(self):
        self.assertGreaterEqual(len(self.token), 32)
        status, _, _ = self.req("/api/collect")
        self.assertEqual(status, 401)
        status, _, _ = self.req("/api/collect", token="wrong-" + self.token)
        self.assertEqual(status, 401)

    def test_collect_returns_fixture(self):
        status, ctype, body = self.req("/api/collect", token=self.token)
        self.assertEqual(status, 200)
        self.assertIn("application/json", ctype)
        self.assertEqual(json.loads(body)["cards"][0]["slug"], "x")
        self.assertEqual(self.log.read_text(), "", "--collect 給了檔就不呼叫 opsx collect")

    def test_answer_forwards_to_opsx(self):
        r = str(self.repo)
        status, _, body = self.req("/api/answer", {"slug": "x", "gate": "g1", "grant": "repo", "text": "允許", "repo": r}, token=self.token)
        self.assertEqual(status, 200)
        out = json.loads(body)
        self.assertTrue(out["ok"], out)
        self.assertEqual(self.log.read_text().strip(), "answer x --gate g1 --grant repo --repo %s -- 允許" % r)
        self.assertIn("ok: answer", out["stdout"])

    def test_answer_forwards_sub(self):
        status, _, body = self.req("/api/answer", {"slug": "bt", "sub": "as", "gate": "g1", "text": "ok"}, token=self.token)
        self.assertEqual(status, 200)
        self.assertTrue(json.loads(body)["ok"], body)
        self.assertEqual(self.log.read_text().strip(), "answer bt --sub as --gate g1 -- ok")

    def test_answer_rejects_bad_sub(self):
        status, _, _ = self.req("/api/answer", {"slug": "bt", "sub": "../x", "gate": "g1", "text": "ok"}, token=self.token)
        self.assertEqual(status, 400)
        self.assertEqual(self.log.read_text(), "")

    def test_merge_and_stop_and_dispatch(self):
        r = str(self.repo)
        self.req("/api/merge", {"slug": "x", "repo": r}, token=self.token)
        self.req("/api/stop", {"slug": "x"}, token=self.token)
        self.req("/api/dispatch", {"slug": "x", "agent": "claude", "model": "claude-opus-5-5", "mode": "autopilot", "kind": "dev", "repo": r}, token=self.token)
        lines = self.log.read_text().strip().split("\n")
        self.assertEqual(lines[0], "merge x --repo %s" % r)
        self.assertEqual(lines[1], "stop x")
        self.assertEqual(lines[2], "dispatch x --agent claude --model claude-opus-5-5 --mode autopilot --kind dev --repo %s" % r)

    def test_approve(self):
        r = str(self.repo)
        self.req("/api/approve", {"slug": "x", "auto_merge": True, "repo": r}, token=self.token)
        self.req("/api/approve", {"slug": "x", "auto_merge": False, "repo": r}, token=self.token)
        self.assertEqual(self.log.read_text().strip().split("\n"), ["approve x --repo %s --auto-merge" % r, "approve x --repo %s --no-auto-merge" % r])
        self.req("/api/approve", {"slug": "x", "auto_merge": False, "sha": "abc1234def", "repo": r}, token=self.token)
        self.assertEqual(self.log.read_text().strip().split("\n")[-1], "approve x --repo %s --sha abc1234def --no-auto-merge" % r)
        self.assertEqual(self.req("/api/approve", {"slug": "x", "auto_merge": False, "sha": "main", "repo": r}, token=self.token)[0], 400)
        status, _, _ = self.req("/api/approve", {"slug": "x", "repo": r}, token=self.token)
        self.assertEqual(status, 400)

    def test_new_without_and_with_repo(self):
        r = str(self.repo)
        status, _, body = self.req("/api/new", {"name": "x", "text": "試試看"}, token=self.token)
        self.assertEqual(status, 200, body)
        status, _, body = self.req("/api/new", {"name": "x", "text": "試試看", "repo": r}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip().split("\n"), ["new --source me --name x -- 試試看", "new --source me --name x --repo %s -- 試試看" % r])

    def test_new_and_paste_run_outside_any_worktree(self):
        # server 可能從 agent worktree 啟動；opsx new 在 dispatch 的 worktree 裡會拒絕 --source me，所以看板的 new 與 paste 要在 state 目錄跑
        status, _, body = self.req("/api/new", {"name": "x", "text": "試試看"}, token=self.token)
        self.assertEqual(status, 200, body)
        status, _, body = self.req("/api/paste", {"name": "x", "text": "貼上", "files": []}, token=self.token)
        self.assertEqual(status, 200, body)
        want = str(self.state.resolve())
        self.assertEqual(self.cwd_log.read_text().split("\n")[:-1], [want, want])

    def test_server_env_opsx_card_is_not_passed_to_opsx(self):
        self.card_log.write_text("")
        status, _, body = self.req("/api/new", {"name": "x", "text": "試試看"}, token=self.token)
        self.assertEqual(status, 200, body)
        status, _, body = self.req("/api/paste", {"name": "x", "text": "貼上", "files": []}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.card_log.read_text().split("\n")[:-1], ["OPSX_CARD=unset", "OPSX_CARD=unset"])

    def test_relative_state_dir_reaches_opsx_as_absolute_path(self):
        # opsx new 的 cwd 是 state 目錄；state 給相對路徑時 OPSX_STATE_DIR 要先解成絕對路徑，不然 opsx 會在 state 底下再解析一次
        base = self.tmp / "rel"
        (base / "st").mkdir(parents=True)
        env = dict(os.environ, HERDR_ENV="1", OPSX_STATE_DIR="st", OPSX_TEST_OPSX=str(self.tmp / "bin" / "opsx"), PATH=f"{self.tmp / 'bin'}:{os.environ['PATH']}")
        proc, _, port = start_server(env, self.fixture, cwd=base)
        try:
            token = (base / "st" / "board-token").read_text().strip()
            r = urllib.request.Request("http://127.0.0.1:%d/api/new" % port, data=json.dumps({"name": "x", "text": "相對 state"}).encode(), method="POST")
            r.add_header("Content-Type", "application/json")
            r.add_header("X-Opsx-Token", token)
            with urllib.request.urlopen(r, timeout=5) as resp:
                self.assertEqual(resp.status, 200)
        finally:
            proc.kill()
            proc.wait()
        self.assertEqual(self.env_log.read_text().split("\n")[-2], "OPSX_STATE_DIR=%s" % (base / "st").resolve())

    def test_new_rejects_empty_or_multiline_text(self):
        for text in ("", "a\nb"):
            status, _, body = self.req("/api/new", {"name": "x", "text": text}, token=self.token)
            self.assertEqual(status, 400, body)
        self.assertEqual(self.log.read_text(), "")

    def test_new_and_paste_forward_card_name(self):
        status, _, body = self.req("/api/new", {"name": "chat-keyboard", "text": "聊天視窗被鍵盤蓋住"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip(), "new --source me --name chat-keyboard -- 聊天視窗被鍵盤蓋住")
        self.log.write_text("")
        status, _, body = self.req("/api/paste", {"name": "long-log", "text": "第一行\n第二行", "files": []}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertIn("--name long-log ", self.log.read_text())

    def test_new_and_paste_forward_not_security_reason(self):
        # 一句話含「放行」這類守衛字眼時 opsx new 要理由；看板的選填欄位有填才傳 --not-security（spec-card-archive-mechanisms D7）
        status, _, body = self.req("/api/new", {"name": "board-btn", "text": "看板的放行按鈕沒反應", "not_security": "按鈕壞掉不是守衛"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip(), "new --source me --name board-btn --not-security 按鈕壞掉不是守衛 -- 看板的放行按鈕沒反應")
        self.log.write_text("")
        status, _, body = self.req("/api/paste", {"name": "board-btn", "text": "放行\n第二行", "files": [], "not_security": "按鈕壞掉不是守衛"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertIn("--name board-btn --not-security 按鈕壞掉不是守衛 ", self.log.read_text())
        self.log.write_text("")
        for path, body_ in (("new", {"name": "x", "text": "x", "not_security": ""}), ("paste", {"name": "x", "text": "x", "files": [], "not_security": ""})):
            status, _, body = self.req("/api/" + path, body_, token=self.token)
            self.assertEqual(status, 200, body)
            self.assertNotIn("--not-security", self.log.read_text(), "沒填就不帶")
            self.log.write_text("")
        for path, body_ in (("new", {"name": "x", "text": "x", "not_security": "a\nb"}), ("paste", {"name": "x", "text": "x", "files": [], "not_security": "a\nb"}),
                            ("paste", {"name": "x", "text": "x", "files": [], "not_security": 3})):
            status, _, body = self.req("/api/" + path, body_, token=self.token)
            self.assertEqual(status, 400, (path, body_, body))
        self.assertEqual(self.log.read_text(), "")

    def test_new_and_paste_mark_security_incident(self):
        # 勾「是安全問題」：帶三個事故旗標，證據是一句話，不帶 --not-security（spec-card-archive-mechanisms D17）
        status, _, body = self.req("/api/new", {"name": "gate-bypass", "text": "grant-gate 放行了 git push", "security": True}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip(),
                         "new --source me --name gate-bypass --kind-of-work incident --impact security --evidence grant-gate 放行了 git push -- grant-gate 放行了 git push")
        self.log.write_text("")
        status, _, body = self.req("/api/paste", {"name": "gate-bypass", "text": "grant-gate 放行了\n重現：git push", "files": [], "security": True}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertIn("--name gate-bypass --kind-of-work incident --impact security --evidence grant-gate 放行了 ", self.log.read_text())
        self.log.write_text("")
        for path, body_ in (("new", {"name": "x", "text": "x", "security": False}), ("paste", {"name": "x", "text": "x", "files": [], "security": False})):
            status, _, body = self.req("/api/" + path, body_, token=self.token)
            self.assertEqual(status, 200, body)
            self.assertNotIn("--kind-of-work", self.log.read_text(), "沒勾就不帶")
            self.log.write_text("")
        # 兩個都給，或 security 不是布林：400，不叫 opsx
        for path, body_ in (("new", {"name": "x", "text": "x", "security": True, "not_security": "不是"}),
                            ("paste", {"name": "x", "text": "x", "files": [], "security": True, "not_security": "不是"}),
                            ("new", {"name": "x", "text": "x", "security": "yes"}),
                            ("paste", {"name": "x", "text": "x", "files": [], "security": 1})):
            status, _, body = self.req("/api/" + path, body_, token=self.token)
            self.assertEqual(status, 400, (path, body_, body))
        self.assertEqual(self.log.read_text(), "")

    def test_new_and_paste_reject_missing_or_bad_card_name(self):
        for path, body_ in (("new", {"text": "x"}), ("new", {"name": "", "text": "x"}), ("new", {"name": "Bad Name", "text": "x"}),
                            ("paste", {"text": "a\nb", "files": []}), ("new", {"name": "a--b", "text": "x"}),
                            ("new", {"name": "kb_export", "text": "x"}), ("new", {"name": "chat-", "text": "x"}),
                            ("paste", {"name": 3, "text": "a\nb", "files": []}), ("paste", {"name": "a" * 33, "text": "x", "files": []})):
            status, _, body = self.req("/api/" + path, body_, token=self.token)
            self.assertEqual(status, 400, "%s %r: %s" % (path, body_, body))
        self.assertEqual(self.log.read_text(), "")

    def test_note_forwards_to_opsx(self):
        r = str(self.repo)
        status, _, body = self.req("/api/note", {"slug": "x", "text": "先跑 lint", "repo": r}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertTrue(json.loads(body)["ok"], body)
        status, _, body = self.req("/api/note", {"slug": "x", "text": "-v 也要跑"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip().split("\n"), ["note x --repo %s -- 先跑 lint" % r, "note x -- -v 也要跑"])

    def test_note_rejects_missing_empty_or_multiline_text(self):
        for body_ in ({"slug": "x"}, {"slug": "x", "text": "   "}, {"slug": "x", "text": "第一行\nsource: evil"}, {"text": "沒有 slug"}):
            status, _, body = self.req("/api/note", body_, token=self.token)
            self.assertEqual(status, 400, (body_, body))
        self.assertEqual(self.log.read_text(), "")

    def test_dispatch_forwards_note(self):
        self.req("/api/dispatch", {"slug": "x", "mode": "autopilot", "note": "先跑 lint"}, token=self.token)
        self.req("/api/dispatch", {"slug": "x", "mode": "autopilot", "note": ""}, token=self.token)
        self.req("/api/dispatch", {"slug": "x", "mode": "autopilot"}, token=self.token)
        self.assertEqual(self.log.read_text().strip().split("\n"),
                         ["dispatch x --mode autopilot --note 先跑 lint", "dispatch x --mode autopilot", "dispatch x --mode autopilot"])

    def test_dispatch_rejects_multiline_or_huge_note(self):
        for note in ("第一行\nsource: evil", "a\rb", "a\0b", "x" * 2001):
            status, _, body = self.req("/api/dispatch", {"slug": "x", "note": note}, token=self.token)
            self.assertEqual(status, 400, body)
        self.assertEqual(self.log.read_text(), "")

    def test_file_needs_slug_and_repo(self):
        r = str(self.repo)
        status, _, body = self.req("/api/file", {"slug": "me-1", "repo": r}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip(), "file me-1 --repo %s" % r)
        status, _, body = self.req("/api/file", {"slug": "me-1"}, token=self.token)
        self.assertEqual(status, 400, body)

    def test_file_then_drop(self):
        r = str(self.repo)
        self.req("/api/file", {"slug": "me-1", "repo": r}, token=self.token)
        status, _, body = self.req("/api/drop", {"slug": "x", "repo": r, "text": "重複"}, token=self.token)
        self.assertEqual(status, 200, body)
        status, _, body = self.req("/api/drop", {"slug": "me-2", "text": "不需要"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip().split("\n"),
                         ["file me-1 --repo %s" % r, "drop x --repo %s -- 重複" % r, "drop me-2 -- 不需要"])
        status, _, body = self.req("/api/drop", {"slug": "x", "repo": r}, token=self.token)
        self.assertEqual(status, 400, "理由必填：%s" % body)

    def test_merge_card_forwards_to_opsx(self):
        # specs/board-web「server 轉呼叫 merge-card」
        r = str(self.repo)
        status, _, body = self.req("/api/merge-card", {"slug": "x", "into": "y", "repo": r}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertTrue(json.loads(body)["ok"], body)
        self.assertEqual(self.log.read_text().strip(), "merge-card x --into y --repo %s" % r)

    def test_merge_card_rejects_bad_fields(self):
        # specs/board-web「merge-card 缺 into」
        r = str(self.repo)
        for b in ({"slug": "x", "repo": r}, {"slug": "x", "into": "../y", "repo": r},
                  {"slug": "x", "into": "a/y", "repo": r}, {"slug": "x", "into": ""},
                  {"slug": "x", "into": "y"}, {"into": "y", "repo": r},
                  {"slug": "x", "into": "y", "repo": "/nonexistent-opsx-repo"}):
            status, _, body = self.req("/api/merge-card", b, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (b, body))
        self.assertEqual(self.log.read_text(), "")

    def test_split_out_forwards_to_opsx(self):
        # specs/board-actions「拆出來呼叫 split-out」：--repo 在兩個位置參數之前，split-out 的參數迴圈遇到非選項就停
        r = str(self.repo)
        status, _, body = self.req("/api/split-out", {"slug": "x", "id": "agent-20261111-1040", "repo": r}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertTrue(json.loads(body)["ok"], body)
        self.assertEqual(self.log.read_text().strip(), "split-out --repo %s x agent-20261111-1040" % r)

    def test_split_out_rejects_bad_fields(self):
        # specs/board-actions「id 格式不對回 400」
        r = str(self.repo)
        for b in ({"slug": "x", "id": "../etc", "repo": r}, {"slug": "x", "repo": r}, {"slug": "x", "id": "", "repo": r},
                  {"slug": "x", "id": "-rf", "repo": r}, {"slug": "x", "id": 7, "repo": r},
                  {"slug": "x", "id": "agent-1"}, {"id": "agent-1", "repo": r},
                  {"slug": "x", "id": "agent-1", "repo": "/nonexistent-opsx-repo"}):
            status, _, body = self.req("/api/split-out", b, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (b, body))
        self.assertEqual(self.log.read_text(), "")
        status, _, _ = self.req("/api/split-out", token=self.token)
        self.assertEqual(status, 405)

    def test_split_out_failure_passes_through(self):
        # specs/board-actions「split-out 失敗照實回」
        self.rc_file.write_text("2")
        status, _, body = self.req("/api/split-out", {"slug": "x", "id": "agent-20261111-1040", "repo": str(self.repo)}, token=self.token)
        self.assertEqual(status, 200, body)
        out = json.loads(body)
        self.assertFalse(out["ok"], body)
        self.assertEqual(out["rc"], 2, body)
        self.assertIn("agent-20261111-1040", out["stderr"])

    def test_sync_with_and_without_source(self):
        status, _, body = self.req("/api/sync", {}, token=self.token)
        self.assertEqual(status, 200, body)
        status, _, body = self.req("/api/sync", {"source": "debt"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip().split("\n"), ["sync", "sync --source debt"])

    def test_sync_obsidian(self):
        status, _, body = self.req("/api/sync", {"source": "obsidian"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip().split("\n"), ["sync --source obsidian"])

    def test_sync_api(self):
        status, _, body = self.req("/api/sync", {"source": "api"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip().split("\n"), ["sync --source api"])

    def test_sync_rejects_unknown_source(self):
        status, _, body = self.req("/api/sync", {"source": "customer"}, token=self.token)
        self.assertEqual(status, 400, body)
        self.assertEqual(self.log.read_text(), "")

    def test_sync_in_progress_is_409(self):
        self.rc_file.write_text("3")
        status, _, body = self.req("/api/sync", {}, token=self.token)
        self.assertEqual(status, 409, body)
        self.rc_file.write_text("3")
        status, _, body = self.req("/api/merge", {"slug": "x"}, token=self.token)
        self.assertEqual(status, 200, "只有 sync 的退出碼 3 是 409：%s" % body)

    def test_priority_forwards_to_opsx(self):
        # specs/board-web「改等級轉呼叫 opsx」
        r = str(self.repo)
        status, _, body = self.req("/api/priority", {"repo": r, "slug": "card-a", "level": "P0", "reason": "客戶明天上線"}, token=self.token)
        self.assertEqual(status, 200, body)
        out = json.loads(body)
        self.assertTrue(out["ok"], out)
        self.assertEqual(self.log.read_text().strip(), "priority card-a --set P0 --reason 客戶明天上線 --repo %s" % r)
        self.assertIn("ok: priority", out["stdout"])

    def test_priority_needs_reason(self):
        # specs/board-web「沒有理由」
        for reason in ("", "   ", None):
            status, _, body = self.req("/api/priority", {"repo": str(self.repo), "slug": "card-a", "level": "P0", "reason": reason}, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (reason, body))
        self.assertEqual(self.log.read_text(), "")

    def test_priority_rejects_unknown_level(self):
        # specs/board-web「不合格的等級」
        for level in ("P3", "p0", "", None):
            status, _, body = self.req("/api/priority", {"repo": str(self.repo), "slug": "card-a", "level": level, "reason": "x"}, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (level, body))
        self.assertEqual(self.log.read_text(), "")

    def test_priority_needs_token_and_real_repo(self):
        status, _, _ = self.req("/api/priority", {"repo": str(self.repo), "slug": "card-a", "level": "P0", "reason": "x"})
        self.assertEqual(status, 401)
        for repo in ("/tmp", None):
            status, _, body = self.req("/api/priority", {"repo": repo, "slug": "card-a", "level": "P0", "reason": "x"}, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (repo, body))
        self.assertEqual(self.log.read_text(), "")

    def test_index_has_the_orphan_row_and_its_buttons(self):
        _, _, body = self.req("/")
        for needle in ("孤兒 pane", 'data-act="reap"', 'data-act="reap-all"', "api.post('reap'"):
            self.assertIn(needle, body)

    def test_reap_one_pane_or_all(self):
        status, _, body = self.req("/api/reap", {"pane": "w1:p3"}, token=self.token)
        self.assertEqual(status, 200, body)
        status, _, body = self.req("/api/reap", {}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip().split("\n"), ["reap --pane w1:p3", "reap"])

    def test_reap_rejects_a_pane_that_looks_like_a_flag(self):
        status, _, body = self.req("/api/reap", {"pane": "--all"}, token=self.token)
        self.assertEqual(status, 400, body)
        self.assertEqual(self.log.read_text(), "")

    def test_reap_not_an_orphan_is_422(self):
        self.rc_file.write_text("2")
        status, _, body = self.req("/api/reap", {"pane": "w9:p1"}, token=self.token)
        self.assertEqual(status, 422, body)
        self.rc_file.write_text("2")
        status, _, body = self.req("/api/merge", {"slug": "x"}, token=self.token)
        self.assertEqual(status, 200, "只有 reap 的退出碼 2 是 422：%s" % body)

    def test_repo_must_be_an_opsx_root_and_text_single_line(self):
        status, _, body = self.req("/api/merge", {"slug": "x", "repo": "/tmp"}, token=self.token)
        self.assertEqual(status, 400, body)
        status, _, body = self.req("/api/answer", {"slug": "x", "gate": "g1", "text": "ok\nstatus: open"}, token=self.token)
        self.assertEqual(status, 400, body)
        self.assertEqual(self.log.read_text(), "")

    def test_state_dir_reaches_opsx(self):
        self.req("/api/stop", {"slug": "x"}, token=self.token)
        self.assertIn("OPSX_STATE_DIR=%s" % self.state, self.env_log.read_text())

    def test_collect_is_cached_and_single_flight(self):
        for _ in range(3):
            status, _, _ = self.req("/api/collect", token=self.token)
            self.assertEqual(status, 200)
        self.assertEqual(self.log.read_text(), "", "--collect 固定檔時不叫 opsx")

    def test_log_forwards_to_timeline(self):
        status, _, body = self.req("/api/log", token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(json.loads(body)["events"], [])
        self.assertEqual(self.log.read_text().strip(), "timeline")
        self.log.write_text("")
        status, _, body = self.req("/api/log?since=2026-11-06T09%3A00%3A00%2B08%3A00", token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip(), "timeline --since 2026-11-06T09:00:00+08:00")

    def test_log_needs_token_and_a_real_since(self):
        status, _, _ = self.req("/api/log")
        self.assertEqual(status, 401)
        status, _, body = self.req("/api/log?since=%E6%98%A8%E5%A4%A9", token=self.token)
        self.assertEqual(status, 400, body)
        status, _, body = self.req("/api/log?since=2026-11-06T09:00:00", token=self.token)
        self.assertEqual(status, 400, "沒有時區的時間要拒絕：%s" % body)
        self.assertEqual(self.log.read_text(), "")

    def test_seen_writes_last_seen(self):
        status, _, body = self.req("/api/seen", {"at": "2026-11-06T13:00:00+08:00"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertTrue(json.loads(body)["ok"])
        self.assertEqual((self.state / "last-seen").read_text().strip(), "2026-11-06T13:00:00+08:00")

    def test_seen_rejects_bad_time_and_needs_token(self):
        (self.state / "last-seen").write_text("2026-11-06T09:00:00+08:00\n")
        for bad in ("昨天", "2026-11-06T13:00:00", "", None):
            status, _, body = self.req("/api/seen", {"at": bad}, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (bad, body))
        status, _, _ = self.req("/api/seen", {"at": "2026-11-06T13:00:00+08:00"})
        self.assertEqual(status, 401)
        self.assertEqual((self.state / "last-seen").read_text().strip(), "2026-11-06T09:00:00+08:00")

    def write_dispatch(self, entries):
        (self.state / "dispatch.json").write_text(json.dumps(entries))

    def test_output_reads_the_cards_pane_from_dispatch(self):
        self.write_dispatch({"r/card-a": {"pane": "w5:pH"}, "r/other": {"pane": "w1:p1"}})
        status, _, body = self.req("/api/output?card=r%2Fcard-a", token=self.token)
        self.assertEqual(status, 200, body)
        out = json.loads(body)
        self.assertEqual((out["ok"], out["text"]), (True, "line 1\nline 2\n"), out)
        self.assertEqual(self.herdr_log.read_text().strip(), "agent read w5:pH --lines 10 --format text")

    def test_output_rejects_bad_card_without_calling_herdr(self):
        self.write_dispatch({"r/card-a": {"pane": "w5:pH"}})
        for query in ("card=r/x;rm", "card=r/--help", "card=card-a", "pane=w1:p2", "", "card=",
                      "card=-r/card-a", "card=r/Card-a", "card=r/card-a/x", "card=/card-a", "card=r/", "card=r%20/card-a"):
            status, _, body = self.req("/api/output?" + query, token=self.token)
            self.assertEqual(status, 400, "%r: %s" % (query, body))
        status, _, body = self.req("/api/output?pane=w1:p2", token=self.token)
        self.assertIn("card", json.loads(body)["error"], "舊的 ?pane= 要寫出改用 card")
        status, _, _ = self.req("/api/output?card=r/card-a")
        self.assertEqual(status, 401)
        self.assertEqual(self.herdr_log.read_text(), "", "壞參數不能叫到 herdr")

    def test_output_accepts_repo_label_punctuation(self):
        self.write_dispatch({"my.repo_2-x/card-a": {"pane": "w5:pH"}})
        status, _, body = self.req("/api/output?card=my.repo_2-x/card-a", token=self.token)
        self.assertEqual(status, 200, body)
        self.assertTrue(json.loads(body)["ok"], body)

    def test_output_card_without_pane_is_not_ok_and_skips_herdr(self):
        self.write_dispatch({"r/idle": {"pane": None}})
        for card in ("r/fresh", "r/idle"):
            status, _, body = self.req("/api/output?card=" + card, token=self.token)
            self.assertEqual(status, 200, body)
            out = json.loads(body)
            self.assertFalse(out["ok"], out)
            self.assertIn(card, out["error"])
        (self.state / "dispatch.json").unlink()
        status, _, body = self.req("/api/output?card=r/fresh", token=self.token)
        self.assertEqual((status, json.loads(body)["ok"]), (200, False), body)
        self.assertEqual(self.herdr_log.read_text(), "", "查不到 pane 不能叫到 herdr")

    def test_index_drawer_sends_card_identity(self):
        _, _, html = self.req("/")
        self.assertIn("/api/output?card=", html)
        self.assertIn("const k=key(c);\n  try{outputs[k]=await api.output(k);}", html)
        self.assertNotIn("output?pane=", html)

    def test_output_reports_herdr_failure(self):
        self.write_dispatch({"r/card-a": {"pane": "w9:p9"}})
        status, _, body = self.req("/api/output?card=r/card-a", token=self.token)
        self.assertEqual(status, 200, body)
        out = json.loads(body)
        self.assertFalse(out["ok"])
        self.assertIn("pane not found", out["error"])

    def test_focus_runs_herdr(self):
        status, _, body = self.req("/api/focus", {"agent": "retry-backoff"}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(self.herdr_log.read_text().strip(), "agent focus retry-backoff")
        status, _, _ = self.req("/api/focus", {"agent": "retry-backoff; rm -rf /"}, token=self.token)
        self.assertEqual(status, 400)
        status, _, _ = self.req("/api/focus", {"pane": "w1:p4"}, token=self.token)   # 舊欄位：herdr pane focus 不收 id，拒絕
        self.assertEqual(status, 400)

    def focus(self, agent="retry-backoff"):
        status, _, body = self.req("/api/focus", {"agent": agent}, token=self.token)
        self.assertEqual(status, 200, body)
        return json.loads(body)

    def test_focus_raises_terminal_app(self):
        self.config.write_text('terminal_app = "Warp"\n')
        out = self.focus()
        self.assertTrue(out["ok"])
        self.assertEqual(self.open_log.read_text().strip(), "-a Warp")
        self.assertNotIn("hint", out)

    def test_focus_without_terminal_app_hints(self):
        out = self.focus()
        self.assertTrue(out["ok"])
        self.assertEqual(self.open_log.read_text(), "", "沒設就不能叫 open")
        self.assertIn("請切到", out["hint"])
        self.assertIn("config.toml", out["hint"])

    def test_focus_app_launch_fails_hints(self):
        self.config.write_text('terminal_app = "Nope"\n')
        out = self.focus()
        self.assertTrue(out["ok"], "ok 只反映 herdr")
        self.assertIn("請切到 Nope", out["hint"])
        self.assertIn("Unable to find application", out["hint"])

    def test_focus_broken_config_hints(self):
        self.config.write_text("terminal_app = \n")
        out = self.focus()
        self.assertTrue(out["ok"])
        self.assertEqual(self.open_log.read_text(), "")
        self.assertIn("config.toml", out["hint"])
        self.assertIn("壞", out["hint"])

    def test_focus_unreadable_config_hints(self):
        self.config.write_bytes(b"\xff\xfe")   # 不是 UTF-8
        out = self.focus()
        self.assertTrue(out["ok"])
        self.assertIn("config.toml", out["hint"])
        self.config.unlink()
        self.config.mkdir()   # 是目錄：read_text 丟 IsADirectoryError
        try:
            out = self.focus()
        finally:
            self.config.rmdir()
        self.assertTrue(out["ok"])
        self.assertIn("config.toml", out["hint"])
        self.assertEqual(self.open_log.read_text(), "")

    def test_focus_config_without_usable_terminal_app_hints(self):
        for text in ('# terminal_app = "Warp"\n', 'other = 1\n', 'terminal_app = ""\n', 'terminal_app = 1\n', 'terminal_app = "War\\u0000p"\n'):
            self.config.write_text(text)
            out = self.focus()
            self.assertTrue(out["ok"], text)
            self.assertIn("請切到", out["hint"], text)
            self.assertEqual(self.open_log.read_text(), "", text)

    def test_focus_herdr_failure_does_not_raise_app(self):
        self.config.write_text('terminal_app = "Warp"\n')
        out = self.focus("gone")
        self.assertFalse(out["ok"])
        self.assertEqual(self.open_log.read_text(), "", "herdr 失敗不叫 open")

    def test_opsx_failure_is_reported_not_500(self):
        self.fail_flag.write_text("1")
        status, _, body = self.req("/api/merge", {"slug": "x"}, token=self.token)
        self.assertEqual(status, 200)
        out = json.loads(body)
        self.assertFalse(out["ok"])
        self.assertIn("假的失敗", out["stderr"])

    def test_post_needs_token_and_valid_slug(self):
        status, _, _ = self.req("/api/merge", {"slug": "x"})
        self.assertEqual(status, 401)
        status, _, body = self.req("/api/merge", {"slug": "../etc"}, token=self.token)
        self.assertEqual(status, 400, body)
        self.assertEqual(self.log.read_text(), "")
        status, _, _ = self.req("/api/answer", {"slug": "x", "text": "沒有 gate"}, token=self.token)
        self.assertEqual(status, 400)

    def test_unknown_action_404(self):
        status, _, _ = self.req("/api/nuke", {"slug": "x"}, token=self.token)
        self.assertEqual(status, 404)
        status, _, _ = self.req("/api/collect", {"slug": "x"}, token=self.token)
        self.assertEqual(status, 405)

    def test_healthz_needs_no_token(self):
        status, _, body = self.req("/healthz")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body)["ok"], True)

    def test_healthz_reports_pid(self):
        status, _, body = self.req("/healthz")
        self.assertEqual(status, 200)
        out = json.loads(body)
        self.assertEqual(out["app"], "opsx-board")
        self.assertEqual(out["pid"], self.proc.pid)

    def test_healthz_reports_token_fingerprint(self):
        status, _, body = self.req("/healthz")
        self.assertEqual(status, 200)
        out = json.loads(body)
        self.assertEqual(out["token_fp"], hashlib.sha256(self.token.encode()).hexdigest()[:12])
        self.assertEqual((out["ok"], out["app"]), (True, "opsx-board"))

    def test_healthz_ignores_wrong_token(self):
        status, _, _ = self.req("/healthz", token="x" * 40)
        self.assertEqual(status, 200)


class LogLineTest(unittest.TestCase):
    """server log 每行是 <方法> <路徑> <狀態碼>，路徑不含 query（specs/board-web「log 帶狀態碼」）。"""

    @classmethod
    def setUpClass(cls):
        cls.tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-server-log."))
        state = cls.tmp / "state"
        state.mkdir()
        fixture = cls.tmp / "collect.json"
        fixture.write_text(json.dumps({"generated_at": "t", "scopes": [], "cards": [], "unmatched_agents": [], "errors": []}))
        cls.logfile = cls.tmp / "board.log"
        cls.err = cls.logfile.open("w")
        cls.proc = subprocess.Popen(
            [sys.executable, "-I", str(SERVER), "--port", "0", "--collect", str(fixture), "--state", str(state)],
            stdout=subprocess.PIPE, stderr=cls.err, text=True,
        )
        m = re.search(r"http://127\.0\.0\.1:(\d+)/", cls.proc.stdout.readline())
        if not m:
            cls.proc.kill()
            raise AssertionError("server 沒印出監聽位址：%s" % cls.logfile.read_text())
        cls.base = "http://127.0.0.1:%s" % m.group(1)

    @classmethod
    def tearDownClass(cls):
        cls.proc.kill()
        cls.proc.wait()
        cls.err.close()
        shutil.rmtree(cls.tmp)

    def last_line(self, path: str) -> str:
        try:
            urllib.request.urlopen(self.base + path, timeout=5)
        except urllib.error.HTTPError:
            pass
        for _ in range(50):
            lines = self.logfile.read_text().splitlines()
            if lines and lines[-1].startswith("GET %s " % path.split("?")[0]):
                return lines[-1]
            time.sleep(0.05)
        self.fail("log 沒有 %s 的行：%r" % (path, self.logfile.read_text()))

    def test_line_carries_status(self):
        self.assertEqual(self.last_line("/api/collect"), "GET /api/collect 401")
        self.assertEqual(self.last_line("/healthz"), "GET /healthz 200")

    def test_line_drops_query(self):
        line = self.last_line("/api/collect?token=secret")
        self.assertEqual(line, "GET /api/collect 401")
        self.assertNotIn("secret", self.logfile.read_text())


class NoHerdrTest(unittest.TestCase):
    """server 不在 herdr pane 裡（HERDR_ENV 沒設）：最後輸出照樣叫 herdr（specs/board-log「server 不在 herdr pane 裡」）。"""

    @classmethod
    def setUpClass(cls):
        cls.tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-server-noherdr."))
        state = cls.tmp / "state"
        state.mkdir()
        shim_dir = cls.tmp / "bin"
        shim_dir.mkdir()
        cls.herdr_log = cls.tmp / "herdr.log"
        herdr = shim_dir / "herdr"
        herdr.write_text("#!/usr/bin/env bash\n" f'printf "%s\\n" "$*" >> "{cls.herdr_log}"\n' 'printf "line\\n"\n')
        herdr.chmod(0o755)
        fixture = cls.tmp / "collect.json"
        fixture.write_text(json.dumps({"generated_at": "t", "scopes": [], "cards": [], "unmatched_agents": [], "errors": []}))
        env = {k: v for k, v in os.environ.items() if k != "HERDR_ENV"}
        env.update(OPSX_STATE_DIR=str(state), PATH=f"{shim_dir}:{os.environ['PATH']}")
        (state / "dispatch.json").write_text(json.dumps({"r/card-a": {"pane": "w5:pH"}}))
        cls.proc, _, port = start_server(env, fixture)
        cls.base = "http://127.0.0.1:%d" % port
        cls.token = (state / "board-token").read_text().strip()

    @classmethod
    def tearDownClass(cls):
        cls.proc.kill()
        cls.proc.wait()

    def test_output_outside_herdr(self):
        r = urllib.request.Request(self.base + "/api/output?card=r/card-a")
        r.add_header("X-Opsx-Token", self.token)
        with urllib.request.urlopen(r, timeout=5) as resp:
            self.assertEqual(resp.status, 200)
            out = json.loads(resp.read().decode())
        self.assertTrue(out["ok"], out)
        self.assertEqual(out["text"], "line\n")
        self.assertIn("agent read w5:pH --lines 10 --format text", self.herdr_log.read_text())


class CacheInvalidationTest(unittest.TestCase):
    """不帶 --collect：動作後的 collect 不用舊快取（specs/board-web「動作後的 collect 不用舊快取」）。

    每個測試起一支新 server，快取從空的開始。shim 每次 collect 開始時記一行到 collect.begun、結束時記一行到 collect.log；
    collect 一開始就建 collect.started（測試等它，不靠固定的 sleep 猜 server 什麼時候開始跑）；
    有 collect.sleep 檔就先睡檔裡的秒數；有 collect.rc 檔就往 stderr 寫一行、以檔裡的退出碼結束；
    有 collect.out 檔就印它，沒有就印固定的空看板；有 opsx.fail 檔就讓 collect 以外的子命令退出 2；
    有 action.sleep 檔就讓 collect 以外的子命令先建 action.started、再睡檔裡的秒數。
    """

    @classmethod
    def setUpClass(cls):
        cls.tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-server-cache."))
        cls.state = cls.tmp / "state"
        cls.state.mkdir()
        cls.collect_log = cls.tmp / "collect.log"
        cls.sleep_file = cls.tmp / "collect.sleep"
        cls.started = cls.tmp / "collect.started"
        cls.begun_log = cls.tmp / "collect.begun"
        cls.rc_file = cls.tmp / "collect.rc"
        cls.out_file = cls.tmp / "collect.out"
        cls.bad_bytes = cls.tmp / "collect.bad"
        cls.fail_flag = cls.tmp / "opsx.fail"
        cls.action_sleep = cls.tmp / "action.sleep"
        cls.action_started = cls.tmp / "action.started"
        cls.repo = cls.tmp / "repo"
        (cls.repo / "openspec" / "changes").mkdir(parents=True)
        shim = cls.tmp / "opsx"
        shim.write_text(
            "#!/usr/bin/env bash\n"
            'if [ "$1" = collect ]; then\n'
            f'  echo collect >> "{cls.begun_log}"\n'
            f'  : > "{cls.started}"\n'
            f'  if [ -f "{cls.sleep_file}" ]; then sleep "$(cat "{cls.sleep_file}")"; fi\n'
            f'  echo collect >> "{cls.collect_log}"\n'
            f'  if [ -f "{cls.bad_bytes}" ]; then printf \'collect: \\377 壞掉的位元組\\n\' >&2; exit 1; fi\n'
            f'  if [ -f "{cls.rc_file}" ]; then echo "collect: 假的失敗" >&2; exit "$(cat "{cls.rc_file}")"; fi\n'
            f'  if [ -f "{cls.out_file}" ]; then cat "{cls.out_file}"; exit 0; fi\n'
            '  echo \'{"generated_at": "g", "scopes": [], "cards": [], "unmatched_agents": [], "errors": []}\'\n'
            "  exit 0\n"
            "fi\n"
            f'if [ -f "{cls.action_sleep}" ]; then : > "{cls.action_started}"; sleep "$(cat "{cls.action_sleep}")"; fi\n'
            f'if [ -f "{cls.fail_flag}" ]; then echo "opsx: 假的失敗" >&2; exit 2; fi\n'
            'echo "ok: $1"\n'
        )
        shim.chmod(0o755)
        cls.env = dict(os.environ, OPSX_STATE_DIR=str(cls.state), OPSX_TEST_OPSX=str(shim))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def setUp(self):
        self.collect_log.write_text("")
        self.begun_log.write_text("")
        for f in (self.sleep_file, self.fail_flag, self.started, self.action_sleep, self.action_started,
                  self.rc_file, self.out_file, self.bad_bytes):
            if f.exists():
                f.unlink()
        self.proc, _, port = start_server(self.env, None)
        self.base = "http://127.0.0.1:%d" % port
        self.token = (self.state / "board-token").read_text().strip()

    def tearDown(self):
        self.proc.kill()
        self.proc.wait()
        self.proc.stdout.close()
        self.proc.stderr.close()
        # collect 跑在自己的 session，server 被殺後還會跑完；等它寫完 log，免得算進下一個測試
        self.wait_lines(self.collect_log, self.begun())

    def req(self, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(self.base + path, data=data, method="POST" if data else "GET")
        r.add_header("Content-Type", "application/json")
        r.add_header("X-Opsx-Token", self.token)
        try:
            with urllib.request.urlopen(r, timeout=10) as resp:
                return resp.status
        except urllib.error.HTTPError as e:
            return e.code

    def collects(self) -> int:
        return len(self.collect_log.read_text().splitlines())

    def get_into(self, results: list) -> None:
        results.append(self.req("/api/collect"))

    def stop_into(self, results: list) -> None:
        results.append(self.req("/api/stop", {"slug": "x"}))

    def wait_for(self, path: pathlib.Path) -> None:
        deadline = time.monotonic() + 10
        while not path.exists():
            if time.monotonic() > deadline:
                raise AssertionError("10 秒內沒等到 %s" % path)
            time.sleep(0.02)

    def wait_lines(self, path: pathlib.Path, n: int) -> None:
        deadline = time.monotonic() + 10
        while len(path.read_text().splitlines()) < n:
            if time.monotonic() > deadline:
                raise AssertionError("10 秒內 %s 沒到 %d 行" % (path, n))
            time.sleep(0.02)

    def get_json(self) -> tuple[int, dict, float]:
        """GET /api/collect，回 (status, body, 花了幾秒)。"""
        r = urllib.request.Request(self.base + "/api/collect")
        r.add_header("X-Opsx-Token", self.token)
        t0 = time.monotonic()
        try:
            with urllib.request.urlopen(r, timeout=10) as resp:
                return resp.status, json.loads(resp.read().decode()), time.monotonic() - t0
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read().decode()), time.monotonic() - t0

    def get_until_changed(self, old: dict) -> tuple[int, dict]:
        """shim 寫完 log 到 server 寫進快取之間有一小段，輪詢到回的內容不再是 old。"""
        deadline = time.monotonic() + 10
        while True:
            status, body, _ = self.get_json()
            if body != old:
                return status, body
            if time.monotonic() > deadline:
                raise AssertionError("10 秒內 GET 一直回 %r" % old)
            time.sleep(0.02)

    def begun(self) -> int:
        return len(self.begun_log.read_text().splitlines())

    def restart(self, **env) -> None:
        """換一支帶額外環境變數的 server（縮短 STALE_MAX_S、WATCH_S），快取從空的開始。"""
        self.proc.kill()
        self.proc.wait()
        self.proc.stdout.close()
        self.proc.stderr.close()
        self.proc, _, port = start_server(dict(self.env, **env), None)
        self.base = "http://127.0.0.1:%d" % port

    def test_stale_cache_get_waits_for_fresh_collect(self):
        """specs/board-web「快取太舊時 GET 等新一輪」Scenario「快取舊過上限的 GET 等新一輪」"""
        self.restart(OPSX_TEST_STALE_MAX_S="1")
        self.out_file.write_text('{"n": 1}')
        self.assertEqual(self.get_json()[:2], (200, {"n": 1}))
        time.sleep(1.2)
        self.sleep_file.write_text("1")
        self.out_file.write_text('{"n": 2}')
        status, body, took = self.get_json()
        self.assertEqual((status, body), (200, {"n": 2}), "快取舊過上限，不回舊結果")
        self.assertGreaterEqual(took, 0.9, "等這個 GET 之後才開始的那輪 collect 跑完")

    def test_cache_within_stale_max_is_served_at_once(self):
        """specs/board-web「快取太舊時 GET 等新一輪」Scenario「上限內的 GET 立刻回快取」"""
        self.restart(OPSX_TEST_STALE_MAX_S="30")
        self.out_file.write_text('{"n": 1}')
        self.assertEqual(self.get_json()[:2], (200, {"n": 1}))
        time.sleep(3.2)   # 超過 CACHE_S、還在上限內
        self.sleep_file.write_text("1")
        self.out_file.write_text('{"n": 2}')
        status, body, took = self.get_json()
        self.assertEqual((status, body), (200, {"n": 1}))
        self.assertLess(took, 0.5)
        self.wait_lines(self.begun_log, 2)

    def watched_repo(self) -> pathlib.Path:
        """repo 底下兩張卡 x、y；collect 結果的 repo_paths 指到它，server 才知道要看哪個 repo。"""
        changes = self.repo / "openspec" / "changes"
        for slug in ("x", "y"):
            (changes / slug).mkdir(parents=True, exist_ok=True)
            (changes / slug / "gates.md").write_text("")
            (changes / slug / "status.json").write_text("{}")
        self.out_file.write_text(json.dumps({"repo_paths": {"r": str(self.repo)}}))
        self.restart(OPSX_TEST_WATCH_S="0.1")
        self.assertEqual(self.get_json()[0], 200)
        time.sleep(0.5)   # 監看記下第一份簽名
        self.assertEqual(self.begun(), 1)
        return changes

    def test_card_gates_change_reruns_collect(self):
        """specs/board-web「卡的檔案變了就刷新」Scenario「卡的 gates.md 改了就重跑 collect」"""
        changes = self.watched_repo()
        (changes / "x" / "gates.md").write_text("## g1\nstatus: open\n")
        self.wait_lines(self.begun_log, 2)

    def test_card_dir_gone_reruns_collect_and_keeps_watching(self):
        """specs/board-web「卡的檔案變了就刷新」Scenario「卡目錄消失也重跑 collect」"""
        changes = self.watched_repo()
        shutil.move(str(changes / "x"), str(self.tmp / "x-moved"))
        self.wait_lines(self.begun_log, 2)
        self.wait_lines(self.collect_log, 2)
        (changes / "y" / "status.json").write_text('{"phase": "apply"}')
        self.wait_lines(self.begun_log, 3)
        shutil.move(str(self.tmp / "x-moved"), str(changes / "x"))

    def test_dispatch_json_change_reruns_collect(self):
        """specs/board-web「卡的檔案變了就刷新」Scenario「dispatch.json 改了就重跑 collect」"""
        self.watched_repo()
        (self.state / "dispatch.json").write_text('{"r/x": {"pane": "p1"}}')
        self.wait_lines(self.begun_log, 2)
        (self.state / "dispatch.json").unlink()
        self.wait_lines(self.begun_log, 3)

    def test_non_object_json_is_502_and_does_not_wedge(self):
        """collect 印合法但不是物件的 JSON：回 502，之後的 collect 照常跑。"""
        self.out_file.write_text("[]")
        status, body, _ = self.get_json()
        self.assertEqual(status, 502)
        self.assertIn("list", body["error"])
        self.out_file.write_text('{"n": 1}')
        self.assertEqual(self.req("/api/stop", {"slug": "x"}), 200)
        self.assertEqual(self.get_json()[:2], (200, {"n": 1}))

    def test_card_change_does_not_block_get(self):
        """監看觸發的刷新只在背景跑：collect 要跑 1 秒，GET 照舊立刻回快取。"""
        changes = self.watched_repo()
        self.sleep_file.write_text("1")
        (changes / "x" / "gates.md").write_text("## g1\nstatus: open\n")
        self.wait_lines(self.begun_log, 2)
        status, _, took = self.get_json()
        self.assertEqual(status, 200)
        self.assertLess(took, 0.5, "卡檔變動不讓 GET 等 collect")

    def test_card_change_during_collect_reruns_after_it(self):
        """collect 跑到一半卡檔又變：跑完再補一輪。"""
        changes = self.watched_repo()
        self.sleep_file.write_text("1")
        (changes / "x" / "gates.md").write_text("a")
        self.wait_lines(self.begun_log, 2)
        (changes / "y" / "gates.md").write_text("b")
        self.wait_lines(self.begun_log, 3)

    def test_sub_inbox_and_stop_said_changes_rerun_collect(self):
        changes = self.watched_repo()
        (changes / "x" / "subs" / "s1").mkdir(parents=True, exist_ok=True)
        (changes / "x" / "subs" / "s1" / "gates.md").write_text("g")
        self.wait_lines(self.begun_log, 2)
        self.wait_lines(self.collect_log, 2)
        (changes / "y" / "inbox.md").write_text("i")
        self.wait_lines(self.begun_log, 3)
        self.wait_lines(self.collect_log, 3)
        (self.state / "stop-said").mkdir(exist_ok=True)
        (self.state / "stop-said" / "r-x").write_text("停住")
        self.wait_lines(self.begun_log, 4)
        shutil.rmtree(changes / "x" / "subs")
        (self.state / "stop-said" / "r-x").unlink()

    def test_no_file_change_no_collect(self):
        """specs/board-web「卡的檔案變了就刷新」Scenario「檔都沒變就不跑」"""
        self.watched_repo()
        time.sleep(1)
        self.assertEqual(self.begun(), 1, "檔都沒變、沒有 GET：不跑 collect")

    def test_first_get_waits_for_collect(self):
        self.sleep_file.write_text("1")
        self.out_file.write_text('{"n": 1}')
        status, body, took = self.get_json()
        self.assertEqual((status, body), (200, {"n": 1}))
        self.assertGreaterEqual(took, 0.9, "server 還沒有結果時，第一個 GET 要等 collect 跑完")

    def test_later_get_serves_last_result_and_refreshes_in_background(self):
        self.out_file.write_text('{"n": 1}')
        self.assertEqual(self.get_json()[:2], (200, {"n": 1}))
        time.sleep(3.2)   # 超過 CACHE_S
        self.sleep_file.write_text("1")
        self.out_file.write_text('{"n": 2}')
        status, body, took = self.get_json()
        self.assertEqual((status, body), (200, {"n": 1}), "有結果可回就回上一份，不等 collect")
        self.assertLess(took, 0.5)
        self.wait_lines(self.begun_log, 2)
        for _ in range(5):
            status, body, took = self.get_json()
            self.assertEqual((status, body), (200, {"n": 1}))
            self.assertLess(took, 0.5)
        self.assertEqual(self.begun(), 2, "背景刷新同一時間只跑一支")
        self.assertEqual(self.get_until_changed({"n": 1}), (200, {"n": 2}), "背景跑完後的 GET 拿到新結果")
        self.assertEqual(self.begun(), 2)

    def test_failed_background_collect_is_502_on_next_get(self):
        status, ok_body, _ = self.get_json()
        self.assertEqual(status, 200)
        time.sleep(3.2)
        self.rc_file.write_text("1")
        self.assertEqual(self.get_json()[:2], (200, ok_body), "背景刷新開跑時先回上一份成功的結果")
        status, body = self.get_until_changed(ok_body)
        self.assertEqual(status, 502, "背景刷新失敗後不能再回之前那份成功的結果")
        self.assertIn("error", body)
        self.assertIn("collect: 假的失敗", body["stderr"])

    def test_collect_output_that_is_not_utf8_is_502_and_does_not_wedge(self):
        self.bad_bytes.write_text("")
        status, body, _ = self.get_json()
        self.assertEqual(status, 502, "collect 的輸出解不開也要回錯誤，不能讓 GET 卡住")
        self.assertIn("壞掉的位元組", body["stderr"])
        self.bad_bytes.unlink()
        self.out_file.write_text('{"n": 1}')
        self.assertEqual(self.req("/api/stop", {"slug": "x"}), 200)
        self.assertEqual(self.get_json()[:2], (200, {"n": 1}), "之後的 collect 照常跑，動作後的 GET 不卡")

    def test_no_requests_no_collect(self):
        self.assertEqual(self.get_json()[0], 200)
        time.sleep(10)
        self.assertEqual(self.begun(), 1, "沒有請求時 server 不自己跑 collect")

    def test_action_starts_a_collect_in_background(self):
        self.assertEqual(self.get_json()[0], 200)
        self.assertEqual(self.req("/api/stop", {"slug": "x"}), 200)
        self.wait_lines(self.begun_log, 2)

    def test_action_during_a_collect_starts_another_after_it(self):
        self.sleep_file.write_text("1")
        results = []
        t = threading.Thread(target=self.get_into, args=(results,))
        t.start()
        self.wait_for(self.started)
        self.assertEqual(self.req("/api/stop", {"slug": "x"}), 200)
        t.join()
        self.assertEqual(results, [200])
        self.wait_lines(self.begun_log, 2)

    def test_get_right_after_action_gets_post_action_result(self):
        self.out_file.write_text('{"n": 1}')
        self.assertEqual(self.get_json()[:2], (200, {"n": 1}))
        self.out_file.write_text('{"n": 2}')
        self.assertEqual(self.req("/api/stop", {"slug": "x"}), 200)
        self.assertEqual(self.get_json()[:2], (200, {"n": 2}))

    def test_get_after_action_reruns_collect(self):
        self.assertEqual(self.req("/api/collect"), 200)
        self.assertEqual(self.req("/api/collect"), 200)
        self.assertEqual(self.collects(), 1, "沒有動作的 GET 共用快取")
        self.assertEqual(self.req("/api/stop", {"slug": "x"}), 200)
        self.assertEqual(self.req("/api/collect"), 200)
        self.assertEqual(self.collects(), 2)

    def test_failed_opsx_still_invalidates(self):
        self.req("/api/collect")
        self.fail_flag.write_text("1")
        self.assertEqual(self.req("/api/answer", {"slug": "x", "gate": "g1", "text": "好"}), 200)
        self.req("/api/collect")
        self.assertEqual(self.collects(), 2)

    def test_priority_invalidates(self):
        self.req("/api/collect")
        body = {"slug": "x", "level": "P1", "reason": "測試", "repo": str(self.repo)}
        self.assertEqual(self.req("/api/priority", body), 200)
        self.req("/api/collect")
        self.assertEqual(self.collects(), 2)

    def test_paste_invalidates(self):
        self.req("/api/collect")
        self.assertEqual(self.req("/api/paste", {"name": "x", "text": "第一行\n第二行", "files": []}), 200)
        self.req("/api/collect")
        self.assertEqual(self.collects(), 2, "貼上建卡也是動作，之後的 GET 要重跑 collect")

    def test_validation_failure_does_not_invalidate(self):
        self.req("/api/collect")
        self.assertEqual(self.req("/api/note", {"slug": "x"}), 400)
        self.assertEqual(self.req("/api/priority", {"slug": "x", "level": "P9"}), 400)
        self.req("/api/collect")
        self.assertEqual(self.collects(), 1)

    def test_seen_does_not_invalidate(self):
        self.req("/api/collect")
        self.assertEqual(self.req("/api/seen", {"at": "2026-11-10T00:00:00+08:00"}), 200)
        self.req("/api/collect")
        self.assertEqual(self.collects(), 1)

    def test_collect_started_before_action_is_not_fresh_cache(self):
        self.sleep_file.write_text("1")
        results = []
        t = threading.Thread(target=self.get_into, args=(results,))
        t.start()
        self.wait_for(self.started)
        self.assertEqual(self.req("/api/stop", {"slug": "x"}), 200)
        t.join()
        self.assertEqual(results, [200], "動作前送出的 GET 照樣拿到它等的那次結果")
        self.assertEqual(self.collects(), 1)
        self.sleep_file.unlink()
        self.req("/api/collect")
        self.assertEqual(self.collects(), 2, "第二個 GET 要重跑，不能拿動作前開始的那次")

    def test_collect_started_during_action_is_not_fresh_cache(self):
        # 作廢時間點要在 opsx 跑完之後記：動作跑到一半開始的 collect 可能還沒看到動作寫的檔
        self.action_sleep.write_text("1")
        results = []
        t = threading.Thread(target=self.stop_into, args=(results,))
        t.start()
        self.wait_for(self.action_started)
        self.assertEqual(self.req("/api/collect"), 200)
        self.assertEqual(self.collects(), 1, "動作進行中的 GET 跑了一次 collect")
        t.join()
        self.assertEqual(results, [200])
        self.req("/api/collect")
        self.assertEqual(self.collects(), 2, "動作結束後的 GET 要重跑，不能拿動作進行中開始的那次")


def board_server(tmp: pathlib.Path, collect: dict, path_dirs: list[pathlib.Path]) -> tuple[subprocess.Popen, str, str]:
    """起一支帶 --collect 的 server，PATH 前置 path_dirs；回 (proc, base, token)。"""
    state = tmp / "state"
    state.mkdir()
    fixture = tmp / "collect.json"
    fixture.write_text(json.dumps(collect))
    env = dict(os.environ, OPSX_STATE_DIR=str(state), PATH=":".join([*map(str, path_dirs), os.environ["PATH"]]))
    proc, _, port = start_server(env, fixture)
    return proc, "http://127.0.0.1:%d" % port, (state / "board-token").read_text().strip()


def call(base: str, path: str, token: str | None, body: dict | None = None) -> tuple[int, dict]:
    r = urllib.request.Request(base + path, data=json.dumps(body).encode() if body is not None else None,
                               method="POST" if body is not None else "GET")
    if token:
        r.add_header("X-Opsx-Token", token)
    try:
        with urllib.request.urlopen(r, timeout=10) as resp:
            return resp.status, json.loads(resp.read().decode())
    except urllib.error.HTTPError as e:
        raw = e.read().decode()
        return e.code, json.loads(raw) if raw.startswith("{") else {"raw": raw}


class CardFilesTest(unittest.TestCase):
    """GET /api/card-files：specs/board-card-files/spec.md。"""

    @classmethod
    def setUpClass(cls):
        cls.tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-server-files."))
        repo = cls.tmp / "a"
        changes = repo / "openspec" / "changes"
        cls.card = changes / "x"
        (cls.card / "specs" / "foo").mkdir(parents=True)
        (cls.card / "subs" / "s1").mkdir(parents=True)
        (cls.card / "tasks.md").write_text("- [ ] 1.1 做")
        (cls.card / "inbox.md").write_text("inbox")
        (cls.card / "specs" / "foo" / "spec.md").write_text("spec")
        (cls.card / "subs" / "s1" / "inbox.md").write_text("sub")
        (cls.card / "notes.txt").write_text("not md")
        (cls.card / "status.json").write_text("{}")
        (cls.card / "locked.md").write_text("locked")
        (cls.card / "locked.md").chmod(0)
        for name, size in (("r100.md", 100), ("r60000.md", 60000), ("r60001.md", 60001), ("r200000.md", 200000)):
            (cls.card / name).write_text("a" * size)
        outside = cls.tmp / "outside"
        (outside / "foo").mkdir(parents=True)
        (outside / "secret.md").write_text("SECRET")
        (outside / "foo" / "spec.md").write_text("SECRET")
        (changes / "y" / "specs").mkdir(parents=True)
        (changes / "y" / "inbox.md").write_text("y")
        os.symlink(outside / "secret.md", changes / "y" / "link.md")
        os.symlink(outside, changes / "y" / "specs" / "evil")
        os.symlink(outside, changes / "z")
        arch = changes / "archive" / "2026-11-20-old"
        arch.mkdir(parents=True)
        (arch / "proposal.md").write_text("old")
        cards = [{"repo": "a", "slug": "x", "archived": False, "path": str(cls.card) + "/"},
                 {"repo": "a", "slug": "y", "archived": False, "path": str(changes / "y") + "/"},
                 {"repo": "a", "slug": "z", "archived": False, "path": str(changes / "z") + "/"},
                 {"repo": "a", "slug": "old", "archived": True, "path": str(arch) + "/"},
                 {"repo": "a", "slug": "moved", "archived": False, "path": str(changes / "moved") + "/"},
                 {"repo": "b", "slug": "x", "archived": False, "path": str(cls.card) + "/"}]
        cls.proc, cls.base, cls.token = board_server(cls.tmp, {"generated_at": "t", "repo_paths": {"a": str(repo)}, "cards": cards}, [])

    @classmethod
    def tearDownClass(cls):
        cls.proc.kill()
        cls.proc.wait()

    def get(self, query, token=True):
        return call(self.base, "/api/card-files?" + query, self.token if token else None)

    def test_lists_live_card_files_in_order(self):
        status, body = self.get("card=a/x")
        self.assertEqual(status, 200, body)
        self.assertTrue(body["ok"])
        names = [f["p"] for f in body["files"]]
        self.assertEqual(names[:2], ["inbox.md", "tasks.md"])
        self.assertEqual(names[-1], "specs/foo/spec.md")
        self.assertNotIn("notes.txt", names)
        self.assertFalse(any(n.startswith("subs/") for n in names))
        self.assertEqual(body["subs"], 1)
        self.assertEqual(body["files"][1]["s"], len("- [ ] 1.1 做".encode()))

    def test_lists_archived_card_files(self):
        status, body = self.get("card=a/old")
        self.assertEqual(status, 200, body)
        self.assertEqual([f["p"] for f in body["files"]], ["proposal.md"])

    def test_card_not_in_collect_is_404(self):
        status, body = self.get("card=a/nope")
        self.assertEqual(status, 404)
        self.assertFalse(body["ok"])
        self.assertIn("a/nope", body["error"])

    def test_repo_not_registered_is_404(self):
        status, body = self.get("card=b/x")
        self.assertEqual(status, 404, body)
        self.assertFalse(body["ok"])

    def test_needs_token(self):
        status, _ = self.get("card=a/x", token=False)
        self.assertEqual(status, 401)

    def test_reads_small_file(self):
        status, body = self.get("card=a/x&path=tasks.md")
        self.assertEqual(status, 200, body)
        self.assertEqual(body["t"], "- [ ] 1.1 做")
        self.assertEqual(body["p"], "tasks.md")
        self.assertEqual(body["s"], len("- [ ] 1.1 做".encode()))

    def test_big_file_returns_only_size(self):
        for name, big in (("r100.md", False), ("r60000.md", False), ("r60001.md", True), ("r200000.md", True)):
            with self.subTest(name=name):
                status, body = self.get("card=a/x&path=" + name)
                self.assertEqual(status, 200, body)
                if big:
                    self.assertTrue(body.get("big"))
                    self.assertNotIn("t", body)
                else:
                    self.assertNotIn("big", body)
                    self.assertIn("t", body)

    def test_missing_file_is_404(self):
        status, body = self.get("card=a/x&path=nope.md")
        self.assertEqual(status, 404)
        self.assertIn("nope.md", body["error"])

    def test_blocked_paths_are_400(self):
        # NUL、清單列不出來的檔（不是 .md、在 subs/ 底下，D10）也擋
        for path in ("../y/inbox.md", "/etc/passwd", "specs/../../y/inbox.md", "..", "specs/..", "", "a\x00b",
                     "status.json", "notes.txt", "subs/s1/inbox.md"):
            with self.subTest(path=path):
                status, body = self.get("card=a/x&path=" + urllib.parse.quote(path, safe=""))
                self.assertEqual(status, 400, body)
                self.assertFalse(body["ok"])
                self.assertNotIn("t", body)

    def test_filesystem_errors_are_json(self):
        """檔案系統丟的錯都回 {ok:false, error}，不讓連線斷掉（D2）。"""
        for query, want in (("card=a/x&path=tasks.md/x.md", 404),   # 中間一段是檔案：NotADirectoryError
                            ("card=a/x&path=locked.md", 400),       # 權限 000：PermissionError
                            ("card=a/x&path=" + "a" * 300 + ".md", 400),   # 路徑段太長：ENAMETOOLONG
                            ("card=a/moved", 404),                  # 卡目錄被搬走（例如剛歸檔）
                            ("card=a/moved&path=inbox.md", 404)):
            with self.subTest(query=query):
                status, body = self.get(query)
                self.assertEqual(status, want, body)
                self.assertFalse(body["ok"])
                self.assertTrue(body["error"])

    def test_symlinks_are_refused(self):
        for query in ("card=a/y&path=link.md", "card=a/y&path=specs/evil/spec.md", "card=a/z", "card=a/z&path=secret.md"):
            with self.subTest(query=query):
                status, body = self.get(query)
                self.assertEqual(status, 400, body)
                self.assertNotIn("SECRET", json.dumps(body))

    def test_symlink_is_not_listed(self):
        status, body = self.get("card=a/y")
        self.assertEqual(status, 200, body)
        self.assertEqual([f["p"] for f in body["files"]], ["inbox.md"])

    def test_bad_card_is_400(self):
        for card in ("../x", "a", "a/X", "a/x/y"):
            with self.subTest(card=card):
                status, _ = self.get("card=" + urllib.parse.quote(card, safe=""))
                self.assertEqual(status, 400)

    def test_plain_subdirectory_is_readable(self):
        status, body = self.get("card=a/x&path=specs/foo/spec.md")
        self.assertEqual(status, 200, body)
        self.assertEqual(body["t"], "spec")


class StampTest(unittest.TestCase):
    def test_missing_path_is_recorded_not_raised(self):
        """glob 列到之後被刪的檔：stamp 記成讀不到，監看 thread 不死（design D4）。"""
        p = str(pathlib.Path(tempfile.mkdtemp(prefix="opsx-stamp.")) / "gone.md")
        self.assertEqual(server.stamp(p), (p, None, None))


class CardFileFunctionsTest(unittest.TestCase):
    """list_card_files、read_card_file 在 card_dir 之後才出錯的情況（HTTP 測試的卡目錄在 card_dir 就擋掉，走不到這裡）。"""

    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-cardfile-fn."))
        self.card = self.tmp / "x"
        (self.card / "specs" / "foo").mkdir(parents=True)
        (self.card / "specs" / "locked").mkdir()
        (self.card / "inbox.md").write_text("inbox")
        (self.card / "specs" / "foo" / "spec.md").write_text("spec")
        (self.card / "specs" / "locked" / "spec.md").write_text("hidden")
        (self.card / "specs" / "locked").chmod(0)

    def tearDown(self):
        (self.card / "specs" / "locked").chmod(0o755)
        shutil.rmtree(self.tmp)

    def test_card_dir_gone_before_walk_is_404(self):
        with self.assertRaises(server.CardFileError) as cm:
            server.list_card_files(self.tmp / "gone")
        self.assertEqual(cm.exception.status, 404)

    def test_unreadable_subdirectory_is_skipped(self):
        got = server.list_card_files(self.card)
        self.assertEqual([f["p"] for f in got["files"]], ["inbox.md", "specs/foo/spec.md"])

    def test_file_gone_or_swapped_at_open(self):
        """lstat 通過之後、os.open 之前檔案被刪或換成符號連結。"""
        for err, want in ((FileNotFoundError(errno.ENOENT, "gone"), 404), (OSError(errno.ELOOP, "loop"), 400)):
            with self.subTest(err=err), mock.patch.object(server.os, "open", side_effect=err):
                with self.assertRaises(server.CardFileError) as cm:
                    server.read_card_file(self.card, "inbox.md")
                self.assertEqual(cm.exception.status, want)


class ArchiveTest(unittest.TestCase):
    """POST /api/archive：specs/board-actions/spec.md「歸檔已合併的卡」。假的 openspec 記錄 cwd 與參數。"""

    MERGED = {"url": "u", "merged_at": "2026-11-20T10:00:00Z"}

    @classmethod
    def setUpClass(cls):
        cls.tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-server-archive."))
        cls.repo = cls.tmp / "a"
        (cls.repo / "openspec" / "changes").mkdir(parents=True)
        shim_dir = cls.tmp / "bin"
        shim_dir.mkdir()
        cls.log = cls.tmp / "openspec.log"
        cls.fail = cls.tmp / "openspec.fail"
        shim = shim_dir / "openspec"
        shim.write_text("#!/usr/bin/env bash\n"
                        f'printf "%s|%s\\n" "$(pwd -P)" "$*" >> "{cls.log}"\n'
                        f'if [ -f "{cls.fail}" ]; then echo boom >&2; exit 1; fi\n'
                        'echo archived\n')
        shim.chmod(0o755)
        live = {"agent": "claude", "pane": "w1:p1"}
        cards = [
            {"repo": "a", "slug": "ok", "archived": False, "mr": cls.MERGED, "dispatch": None, "agent_status": None},
            {"repo": "a", "slug": "busy", "archived": False, "mr": cls.MERGED, "dispatch": live, "agent_status": "working"},
            {"repo": "a", "slug": "idle", "archived": False, "mr": cls.MERGED, "dispatch": live, "agent_status": "idle"},
            {"repo": "a", "slug": "gonepane", "archived": False, "mr": cls.MERGED, "dispatch": live, "agent_status": "unknown"},
            {"repo": "a", "slug": "open", "archived": False, "mr": {"url": "u", "merged_at": None}, "dispatch": None, "agent_status": None},
            {"repo": "a", "slug": "nomr", "archived": False, "mr": None, "dispatch": None, "agent_status": None},
            {"repo": "a", "slug": "done", "archived": True, "mr": None, "dispatch": None, "agent_status": None},
            # 合併後又有 commit、opsx late 開了 gate：歸檔會讓 gate 從看板消失
            {"repo": "a", "slug": "gated", "archived": False, "mr": cls.MERGED, "dispatch": None, "agent_status": None,
             "open_gates": [{"id": "late-abc", "opened_at": "2026-11-21T10:00:00+08:00"}]},
            # dispatch.json 的條目被 stop 掉：collect 把它當 null，但 coordinate 仍會收尾
            {"repo": "a", "slug": "stopped", "archived": False, "mr": cls.MERGED, "dispatch": None, "agent_status": None},
            # 主卡自己沒 gate，子 change 還開著 gate（D17 顯示成等你）
            {"repo": "a", "slug": "subgated", "archived": False, "mr": cls.MERGED, "dispatch": None, "agent_status": None, "session": "a/f"},
        ]
        sessions = [{"repo": "a", "feature": "f", "mains": [{"slug": "subgated", "subs": [
            {"slug": "s1", "open_gates": [{"id": "g1", "opened_at": "2026-11-21T10:00:00+08:00"}], "waiting": {"type": "等待決定"}}]}]}]
        cls.proc, cls.base, cls.token = board_server(cls.tmp, {"generated_at": "t", "repo_paths": {"a": str(cls.repo)}, "cards": cards, "sessions": sessions,
                                                               "unmatched_agents": [{"name": "scratch", "pane": "p7", "coordinator": False}]}, [shim_dir])
        # coordinate 只收尾 dispatch.json 有條目的卡（bin/lib/coordinate.py one_round）
        (cls.tmp / "state" / "dispatch.json").write_text(json.dumps({
            "a/busy": {"pane": "w1:p1"}, "a/idle": {"pane": "w1:p1"}, "a/gonepane": {"pane": "w1:p9"},
            "a/stopped": {"pane": "w1:p8", "mode": "stopped"}}))

    @classmethod
    def tearDownClass(cls):
        cls.proc.kill()
        cls.proc.wait()

    def setUp(self):
        self.log.write_text("")
        if self.fail.exists():
            self.fail.unlink()

    def archive(self, slug, repo=None, token=True):
        return call(self.base, "/api/archive", self.token if token else None, {"slug": slug, "repo": str(repo or self.repo)})

    def test_archives_merged_card_without_pane(self):
        status, body = self.archive("ok")
        self.assertEqual(status, 200, body)
        self.assertTrue(body["ok"], body)
        self.assertEqual(self.log.read_text().strip(), "%s|archive ok -y" % self.repo.resolve())

    def test_conditions(self):
        # 只有 dispatch.json 沒條目的卡給歸檔（D19）：pane 不在（gonepane）、條目已 stop（stopped）都留給 coordinate
        for slug, want in (("ok", 200), ("busy", 422), ("open", 422), ("nomr", 422), ("gonepane", 422), ("idle", 422), ("gated", 422),
                           ("stopped", 422), ("subgated", 422)):
            with self.subTest(slug=slug):
                self.log.write_text("")
                status, body = self.archive(slug)
                self.assertEqual(status, want, body)
                called = self.log.read_text().strip() != ""
                self.assertEqual(called, want == 200)
                if want == 422:
                    self.assertFalse(body["ok"])
                    self.assertTrue(body["stderr"])

    def test_missing_or_archived_card_is_422(self):
        for slug in ("gone", "done"):
            with self.subTest(slug=slug):
                status, body = self.archive(slug)
                self.assertEqual(status, 422, body)
                self.assertIn(slug, body["stderr"])
                self.assertEqual(self.log.read_text(), "")

    def test_openspec_failure_is_reported(self):
        self.fail.write_text("")
        status, body = self.archive("ok")
        self.assertEqual(status, 200, body)
        self.assertFalse(body["ok"])
        self.assertIn("boom", body["stderr"])

    def test_bad_fields_are_400(self):
        status, _ = self.archive("Bad Slug")
        self.assertEqual(status, 400)
        status, _ = self.archive("ok", repo="/tmp")
        self.assertEqual(status, 400)
        self.assertEqual(self.log.read_text(), "")

    def test_needs_token(self):
        status, _ = self.archive("ok", token=False)
        self.assertEqual(status, 401)


class ArchiveWhileCoordinatorRunsTest(unittest.TestCase):
    """協調者 pane 開著也照樣能歸檔從沒派過的卡：coordinate 把那種卡留給人（D19），不看協調者 pane 在不在。"""

    @classmethod
    def setUpClass(cls):
        cls.tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-server-archive-coord."))
        cls.repo = cls.tmp / "a"
        (cls.repo / "openspec" / "changes").mkdir(parents=True)
        shim_dir = cls.tmp / "bin"
        shim_dir.mkdir()
        cls.log = cls.tmp / "openspec.log"
        cls.log.write_text("")
        shim = shim_dir / "openspec"
        shim.write_text("#!/usr/bin/env bash\n" f'printf "%s\\n" "$*" >> "{cls.log}"\n')
        shim.chmod(0o755)
        cards = [{"repo": "a", "slug": "ok", "archived": False, "mr": ArchiveTest.MERGED, "dispatch": None, "agent_status": None}]
        coordinator = {"name": "Opsx coordinator session duties", "pane": "w9:pM", "agent_status": "idle", "coordinator": True}
        cls.proc, cls.base, cls.token = board_server(cls.tmp, {"generated_at": "t", "repo_paths": {"a": str(cls.repo)}, "cards": cards,
                                                               "sessions": [], "unmatched_agents": [coordinator]}, [shim_dir])

    @classmethod
    def tearDownClass(cls):
        cls.proc.kill()
        cls.proc.wait()

    def test_never_dispatched_card_archives_while_coordinator_pane_is_open(self):
        status, body = call(self.base, "/api/archive", self.token, {"slug": "ok", "repo": str(self.repo)})
        self.assertEqual(status, 200, body)
        self.assertEqual(self.log.read_text().strip(), "archive ok -y")


class BadRequestLineTest(unittest.TestCase):
    """壞掉的請求第一行：回 400 / 414，log 照樣記一行、路徑欄是 -，server 照常回 healthz。stderr 寫進檔才讀得到 log。"""

    def test_bad_request_line_is_logged_and_server_keeps_serving(self):
        tmp = pathlib.Path(tempfile.mkdtemp(prefix="opsx-server-bad."))
        (tmp / "state").mkdir()
        fixture = tmp / "collect.json"
        fixture.write_text(json.dumps({"generated_at": "t", "scopes": [], "cards": [], "unmatched_agents": [], "errors": []}))
        err_path = tmp / "server.err"
        env = dict(os.environ, HERDR_ENV="1", OPSX_STATE_DIR=str(tmp / "state"))
        with err_path.open("w") as err:
            proc = subprocess.Popen([sys.executable, "-I", str(SERVER), "--port", "0", "--collect", str(fixture)],
                                    stdout=subprocess.PIPE, stderr=err, env=env, text=True)
            try:
                port = int(re.search(r"http://127\.0\.0\.1:(\d+)/", proc.stdout.readline()).group(1))
                for first, code in (("GARBAGE", 400), ("a" * 70000, 414)):
                    # 讀不懂的第一行沒有版本，標準庫照 HTTP/0.9 只回錯誤頁、不帶狀態列，所以從整個回應找狀態碼
                    with socket.create_connection(("127.0.0.1", port), timeout=5) as s, s.makefile("rb") as f:
                        s.sendall((first + "\r\n\r\n").encode())
                        resp = f.read().decode("latin-1")
                    self.assertIn("Error code: %d" % code, resp)
                with urllib.request.urlopen("http://127.0.0.1:%d/healthz" % port, timeout=5) as r:
                    self.assertEqual(r.status, 200)
                    self.assertEqual(json.load(r)["pid"], proc.pid)
            finally:
                proc.kill()
                proc.wait()
                proc.stdout.close()
        log = err_path.read_text()
        self.assertNotIn("AttributeError", log)
        self.assertRegex(log, r"(?m)^- - 400$")
        self.assertRegex(log, r"(?m)^- - 414$")
        shutil.rmtree(tmp)


if __name__ == "__main__":
    unittest.main()
