"""herdr-board/tui_model.py：TUI 的純函式（排序、游標、範圍、輸入框、各鍵的 argv）；MainLoopTest 用假的 curses 視窗跑 tui.main 的按鍵迴圈。畫面長相不在這裡測。
驗收：specs/board-plugin/spec.md「最小 TUI」的 Scenario（herdr-board 5.2、tui-keys/tui-new-keys）。
跑法：python3 -I herdr-board/tests/test_tui.py
"""
import curses
import datetime
import importlib.util
import os
import pathlib
import subprocess
import threading
import time
import unittest
from unittest import mock

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("tui_model", HERE.parent / "tui_model.py")
tm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tm)
tui_spec = importlib.util.spec_from_file_location("tui", HERE.parent / "tui.py")
tui = importlib.util.module_from_spec(tui_spec)
tui_spec.loader.exec_module(tui)


def card(slug, section, pane=None, waiting=None, status=None, repo="a"):
    return {"repo": repo, "slug": slug, "title": slug + " 標題", "section": section, "stage": "apply", "since": "2026-11-05",
            "waiting": waiting, "dispatch": {"pane": pane, "agent": slug} if pane else None, "status": status,
            "agent_status": "working" if pane else None, "mr": None,
            "feature": {"feature": slug, "main_done": 0, "main_total": 1, "sub_done": 0, "sub_total": 0, "current": {"slug": slug, "stage": "apply"}}}


def in_progress_header(data):
    return next(r for r in tm.rows(data, done_open=False) if r["kind"] == "header" and r["section"] == "進行中")


DATA = {"generated_at": "t", "scopes": [], "errors": [], "unmatched_agents": [],
        "cards": [
            card("done1", "已完成"),
            card("inbox1", "收件匣"),
            card("ready1", "待指派"),
            card("run1", "進行中", pane="p5", status={"phase": "apply", "step": "3", "total": "8", "label": "x"}),
            card("ask1", "待處理", pane="p4", waiting={"type": "等待授權", "question": "push?", "recommended": "允許"}),
            card("ask2", "待處理", pane="p2", waiting={"type": "可以合併", "question": "MR 全綠", "recommended": "合併"}),
        ]}


class RowsTest(unittest.TestCase):
    def test_sections_in_order_and_done_collapsed(self):
        rows = tm.rows(DATA, done_open=False)
        kinds = [(r["kind"], r.get("section") or r.get("card", {}).get("slug")) for r in rows]
        self.assertEqual(kinds[0], ("header", "待處理"))
        slugs = [r["card"]["slug"] for r in rows if r["kind"] == "card"]
        self.assertEqual(slugs, ["ask1", "ask2", "run1", "ready1"], "待處理在最上，已完成收起")
        headers = [r["section"] for r in rows if r["kind"] == "header"]
        self.assertEqual(headers, ["待處理", "進行中", "等待中", "待指派", "收件匣", "已完成"])
        collapsed = {r["section"]: r["collapsed"] for r in rows if r["kind"] == "header"}
        self.assertTrue(collapsed["收件匣"] and collapsed["已完成"], "收件匣與已完成預設收起")

    def test_waiting_section_between_running_and_ready(self):
        data = dict(DATA, cards=DATA["cards"] + [card("wait1", "等待中", pane="p6", status={"phase": "babysit", "step": "1", "total": "1", "label": "x"})])
        rows = tm.rows(data, done_open=False)
        slugs = [r["card"]["slug"] for r in rows if r["kind"] == "card"]
        self.assertEqual(slugs, ["ask1", "ask2", "run1", "wait1", "ready1"], "等待中在進行中與待指派之間")
        counts = {r["section"]: r["count"] for r in rows if r["kind"] == "header"}
        self.assertEqual((counts["進行中"], counts["等待中"]), (1, 1), "等待中的卡不算在進行中")
        self.assertEqual(next(r["mark"] for r in rows if r["kind"] == "card" and r["card"]["slug"] == "wait1"), "◌")

    def test_inbox_open_lists_inbox_before_done(self):
        slugs = [r["card"]["slug"] for r in tm.rows(DATA, done_open=True, inbox_open=True) if r["kind"] == "card"]
        self.assertEqual(slugs[-2:], ["inbox1", "done1"])

    def test_inbox_open_lists_shortcut_counts_per_repo(self):
        hit = {"file": "x.py", "line": 1, "limit": "l", "trigger": "t"}
        data = {**DATA, "debt": {"a": [hit, hit], "b": [hit], "c": []}}
        debt = [r for r in tm.rows(data, done_open=False, inbox_open=True) if r["kind"] == "debt"]
        self.assertEqual([(r["repo"], r["count"]) for r in debt], [("a", 2), ("b", 1)], "只列有 shortcut 的 repo，數量照筆數")
        self.assertIn("2", debt[0]["text"])
        self.assertEqual([r for r in tm.rows(data, done_open=False) if r["kind"] == "debt"], [], "收件匣收起時不列")
        self.assertEqual([r for r in tm.rows(DATA, done_open=False, inbox_open=True) if r["kind"] == "debt"], [], "沒有 debt 鍵（舊資料）不列")
        self.assertEqual(tm.enter(debt[0]), None, "Enter 在 shortcut 行什麼都不做")

    def test_done_open_lists_done_cards(self):
        slugs = [r["card"]["slug"] for r in tm.rows(DATA, done_open=True) if r["kind"] == "card"]
        self.assertEqual(slugs[-1], "done1")

    def test_in_progress_header_counts_orphans(self):
        self.assertEqual(in_progress_header({**DATA, "orphans": [{"pane": "w1:p1"}, {"pane": "w1:p2"}]})["orphans"], 2)
        self.assertEqual(in_progress_header(DATA)["orphans"], 0, "舊資料沒有 orphans 這個鍵")

    def test_card_line_text(self):
        rows = tm.rows(DATA, done_open=False)
        ask = next(r for r in rows if r["kind"] == "card" and r["card"]["slug"] == "ask1")
        self.assertIn("等待授權", ask["text"])
        self.assertIn("push?", ask["text"])
        run = next(r for r in rows if r["kind"] == "card" and r["card"]["slug"] == "run1")
        self.assertIn("apply 3/8", run["text"])

    def test_codex_card_listed_with_worker_status(self):
        codex = dict(card("cx1", "進行中", pane="p9", status={"phase": "apply", "step": "1", "total": "3", "label": "寫測試"}),
                     dispatch={"pane": "p9", "agent": "codex", "herdr_name": "cx1"})
        row = next(r for r in tm.rows(dict(DATA, cards=DATA["cards"] + [codex]), done_open=False)
                   if r["kind"] == "card" and r["card"]["slug"] == "cx1")
        self.assertIn("apply 1/3 · 寫測試", row["text"])
        self.assertEqual(tm.enter(row), tm.runtime.focus(agent="cx1"), "Enter 聚焦 Codex 卡的 herdr agent")

    def test_card_line_stopped_without_waiting(self):
        c = dict(card("s1", "進行中", pane="p1", status={"phase": "review", "step": "2", "total": "5", "label": "x"}),
                 stopped={"reason": "等 reviewer（review 站）", "at": "2026-11-16T10:05:00+08:00"}, agent_status="idle")
        line = tm._line(c)
        self.assertIn("停住：等 reviewer（review 站）", line)
        self.assertIn("10:05", line)

    def test_card_line_stopped_date_when_not_today(self):
        tz = datetime.timezone(datetime.timedelta(hours=8))
        today = datetime.datetime.now(tz).replace(hour=9, minute=7, second=0, microsecond=0).isoformat()
        base = dict(card("s5", "待指派"), agent_status=None)
        self.assertIn("停住：等 reviewer 09:07", tm._line(dict(base, stopped={"reason": "等 reviewer", "at": today})), "今天的只有時:分")
        old = {"reason": "等 reviewer", "at": "2026-11-10T14:03:00+08:00"}
        self.assertIn("停住：等 reviewer 11/10 14:03", tm._line(dict(base, stopped=old)), "不是今天的加月/日")

    def test_card_line_working_hides_stopped(self):
        stopped = {"reason": "等 reviewer（review 站）", "at": "2026-11-16T10:05:00+08:00"}
        c = dict(card("s4", "進行中", pane="p1", status={"phase": "review", "step": "2", "total": "5", "label": "x"}), stopped=stopped)
        self.assertNotIn("停住：", tm._line(c), "agent 在跑時不顯示舊的停住")
        self.assertIn("停住：", tm._line(dict(c, agent_status=None)), "herdr 查不到時照舊顯示")

    def test_card_line_waiting_hides_stopped(self):
        c = dict(card("s2", "待處理", pane="p1", waiting={"type": "等待決定", "question": "快取放哪"}),
                 stopped={"reason": "等人答 gate（apply 站）", "at": "2026-11-16T10:05:00+08:00"})
        line = tm._line(c)
        self.assertIn("快取放哪", line)
        self.assertNotIn("停住：", line)

    def test_card_line_stopped_null_shows_progress(self):
        c = dict(card("s3", "進行中", pane="p1", status={"phase": "apply", "step": "3", "total": "6", "label": "寫測試"}), stopped=None)
        line = tm._line(c)
        self.assertIn("apply 3/6 · 寫測試", line)
        self.assertNotIn("停住：", line)

    def test_card_line_names_gate_without_question(self):
        # specs/board-tui-fixes「TUI 詳情寫出在等什麼」：gate 沒有題目也沒有 action 時，詳情不能只剩「等待決定：」
        bare = dict(card("s6", "待處理", pane="p1", waiting={"type": "等待決定", "gate_id": "card-agent-handoff"}))
        self.assertIn("s6  等待決定：card-agent-handoff  ", tm._line(bare))
        asked = dict(bare, waiting={"type": "等待決定", "gate_id": "cache-where", "question": "快取放哪"})
        self.assertIn("等待決定：cache-where 快取放哪", tm._line(asked), "有題目時 gate id 在題目前")
        self.assertIn("等待授權：push?", tm._line(dict(bare, waiting={"type": "等待授權", "question": "push?"})), "沒有 gate id 的等待照舊")

    def test_card_line_stopped_reason_before_stage(self):
        # 窄 pane 先看到停住原因，站名與進度排在後面
        stopped = {"reason": "r", "at": "2026-11-16T10:05:00+08:00"}
        c = dict(card("s7", "進行中", pane="p1", status={"phase": "review", "step": "2", "total": "5", "label": "x"}),
                 stopped=stopped, agent_status="idle")
        self.assertTrue(tm._line(c).startswith("s7  停住：r 11/16 10:05 · review 2/5 · x  "), tm._line(c))
        bare = dict(card("s8", "待指派"), stopped=stopped, agent_status=None)
        self.assertTrue(tm._line(bare).startswith("s8  停住：r 11/16 10:05 · 階段 apply  "), tm._line(bare))


SESSION = {"repo": "a", "feature": "fb", "section": "進行中", "main_done": 1, "main_total": 2, "sub_done": 5, "sub_total": 7,
           "current": {"slug": "bt", "stage": "review"},
           "mains": [{"slug": "bt", "pr_status": "in-progress", "stage": "review", "section": "進行中",
                      "dispatch": {"pane": "p9", "agent": "claude", "herdr_name": "fb"}, "agent_status": "working",
                      "open_gates": [], "waiting": None, "subs": []}]}
def feat(feature, md, mt, sd, st, current):
    return {"feature": feature, "main_done": md, "main_total": mt, "sub_done": sd, "sub_total": st, "current": current}


SDATA = {"cards": [dict(card("bt", "進行中", pane="p9"), session="a/fb"), card("solo", "進行中")],
         "sessions": [SESSION], "unmatched_agents": [], "errors": []}


def section_rows(rows, section):
    """某一區標頭之後、下一個標頭之前的列。"""
    i = next(i for i, r in enumerate(rows) if r["kind"] == "header" and r["section"] == section)
    j = next((k for k in range(i + 1, len(rows)) if rows[k]["kind"] == "header"), len(rows))
    return rows[i], rows[i + 1:j]

class CardFeatureLineTest(unittest.TestCase):
    def test_card_line_starts_with_slug_ends_with_feature(self):
        """specs/board-plugin「TUI 卡片行以卡名開頭」：卡名（slug）在前，feature 摘要（同網頁 sessionLine）在行尾。"""
        cases = [
            (feat("fb", 1, 2, 1, 3, {"slug": "pb", "stage": "apply"}), "fb · 主 change 1/2 · 子 change 1/3 · pb apply"),
            (feat("lone", 0, 1, 0, 0, {"slug": "lone", "stage": "grill"}), "lone · 主 change 0/1 · 子 change 0/0 · lone grill"),
            (feat("ff", 1, 1, 0, 0, None), "ff · 主 change 1/1 · 子 change 0/0 · 已合併"),
            (feat("fb", 1, 2, 1, 3, {"slug": "pb", "stage": None}), "fb · 主 change 1/2 · 子 change 1/3 · pb"),
            (dict(feat("gone", 1, 1, 0, 0, None), standalone=True), "gone · 主 change 1/1 · 子 change 0/0 · 已封存"),
            (dict(feat("ff", 1, 1, 0, 0, None), standalone=False), "ff · 主 change 1/1 · 子 change 0/0 · 已合併"),
        ]
        for f, want in cases:
            slug = f["feature"]
            c = dict(card(slug, "進行中", pane="p1", status={"phase": "apply", "step": "3", "total": "8", "label": "x"}), feature=f)
            self.assertEqual(tm._line(c), "%s  apply 3/8 · x  a  2026-11-05  %s 標題  %s" % (slug, slug, want), "完整順序：slug、狀況、repo、日期、title、摘要")
        row = next(r for r in tm.rows(SDATA, done_open=False) if r["kind"] == "card" and r["card"]["slug"] == "solo")
        self.assertEqual(row["text"], "solo  階段 apply  a  2026-11-05  solo 標題  solo · 主 change 0/1 · 子 change 0/0 · solo apply")

    def test_card_line_title_same_as_slug_is_not_repeated(self):
        c = dict(card("bare-slug", "進行中"), title="bare-slug")
        summary = tm._session_line(c["feature"])
        self.assertEqual(tm._line(c), "bare-slug  階段 apply  a  2026-11-05  " + summary)
        self.assertEqual(tm._line(dict(c, title=None)), "bare-slug  階段 apply  a  2026-11-05  " + summary, "title 空時也一樣")

    def test_card_line_empty_fields_leave_no_gap(self):
        line = tm._line(dict(card("pb", "進行中"), repo="", since=None))
        self.assertNotIn("   ", line, line)

    def test_same_feature_cards_differ_within_60_columns(self):
        """窄 pane：60 欄是 tui.py 畫的 "▲ " + 一列截到 57；title 是整行一句話、repo 與 slug 都長時，slug 與等什麼仍完整可見。"""
        f = feat("cross-provider-opsx", 2, 9, 0, 0, {"slug": "someone-else", "stage": "grill"})
        long_title = "已派工的卡切換 Claude／Codex 並沿用原 worktree 與 MR，另外還有一整段很長的說明文字讓標題超過一個視窗"
        wait = {"type": "等待授權", "question": "push?"}
        a = dict(card("guard-commit-alias-unscanned", "待處理", waiting=wait, repo="opsx-workflow"), title=long_title, feature=f)
        b = dict(card("card-agent-handoff", "等待中", repo="opsx-workflow"), title=long_title, feature=f)
        la, lb = tm.fit("▲ " + tm._line(a), 57), tm.fit("▲ " + tm._line(b), 57)
        self.assertTrue(la.startswith("▲ guard-commit-alias-unscanned  等待授權：push?  "), la)
        self.assertTrue(lb.startswith("▲ card-agent-handoff  "), lb)


def sub_of(slug, waiting, needs_you=None):
    return {"slug": slug, "status": "pending", "stage": "apply", "worker": None, "open_gates": [],
            "waiting": {"type": "等待決定", "question": "?"} if waiting else None,
            "needs_you": waiting if needs_you is None else needs_you}


def main_of(slug, subs_waiting=(), subs_idle=(), subs_coord=()):
    # subs_coord：有開著的題但協調者在處理（collect 的 needs_you 是 False）的子 change
    return {"slug": slug, "pr_status": "pending", "stage": "apply", "section": None, "dispatch": None, "agent_status": None,
            "open_gates": [], "waiting": None, "subs": [sub_of(s, True) for s in subs_waiting] + [sub_of(s, False) for s in subs_idle]
            + [sub_of(s, True, needs_you=False) for s in subs_coord]}


class SessionMainRowsTest(unittest.TestCase):
    """specs/board-plugin「TUI 主卡照自己的 section 一張一行」。"""

    def test_main_card_sits_in_its_own_section(self):
        # Scenario Outline「主卡照自己的 section 出現」：session 是待處理，主卡各在自己的區
        examples = [("spaces", "進行中"), ("versions", "等待中"), ("read", "待指派"), ("r2-trash", "收件匣"), ("merged-one", "已完成")]
        cards = [dict(card(slug, sec), session="a/knowledge", feature=feat("knowledge", 0, 5, 0, 0, {"slug": slug, "stage": "apply"}))
                 for slug, sec in examples]
        data = {"cards": cards, "sessions": [dict(SESSION, feature="knowledge", section="待處理", mains=[main_of(s) for s, _ in examples])],
                "unmatched_agents": [], "errors": []}
        rows = tm.rows(data, done_open=True, inbox_open=True)
        for slug, sec in examples:
            with self.subTest(slug=slug):
                head, body = section_rows(rows, sec)
                line = next(r for r in body if r["kind"] == "card" and r["card"]["slug"] == slug)
                self.assertTrue(line["text"].startswith(slug + "  階段 apply  a  "), line["text"])
                self.assertIn("knowledge · ", line["text"])
                self.assertEqual(head["count"], 1, "%s 區計數含 %s" % (sec, slug))
        head, body = section_rows(rows, "待處理")
        self.assertEqual((head["count"], body), (0, []), "session 的 section 不再拉卡進待處理")

    def test_no_session_row(self):
        rows = tm.rows(SDATA, done_open=False)
        head, body = section_rows(rows, "進行中")
        self.assertEqual([(r["kind"], r["card"]["slug"]) for r in body], [("card", "bt"), ("card", "solo")])
        self.assertEqual(head["count"], 2)
        self.assertFalse(any(r["kind"] == "session" for r in tm.rows(SDATA, done_open=True, inbox_open=True)))


class SubWaitingRowTest(unittest.TestCase):
    """specs/board-plugin「TUI 子 change 等你的一行」。"""

    def data(self, section):
        return {"cards": [dict(card("bt", section, pane="p9"), session="a/fb")],
                "sessions": [dict(SESSION, mains=[main_of("bt", subs_waiting=("s1", "s2"), subs_idle=("s3",))])],
                "unmatched_agents": [], "errors": []}

    def test_sub_waiting_row(self):
        rows = tm.rows(self.data("進行中"), done_open=False)
        head, body = section_rows(rows, "待處理")
        self.assertEqual([r["text"] for r in body], ["子 change 等你 · bt · s1、s2"])
        self.assertEqual(head["count"], 0, "這一行不算進待處理計數")
        self.assertEqual([r["card"]["slug"] for r in section_rows(rows, "進行中")[1]], ["bt"])
        cur = tm.Cursor(rows)
        self.assertEqual(rows[cur.index]["kind"], "subwait", "游標可停在這一行")
        self.assertEqual(tm.open_argv("/root", rows[cur.index]), ["bash", "/root/herdr-board/scripts/open-board.sh", "a/bt"])
        self.assertEqual(tm.enter(rows[cur.index]), tm.enter(section_rows(rows, "進行中")[1][0]))

    def test_main_already_pending_is_not_listed_twice(self):
        rows = tm.rows(self.data("待處理"), done_open=False)
        _, body = section_rows(rows, "待處理")
        self.assertEqual([(r["kind"], r["card"]["slug"]) for r in body], [("card", "bt")])

    def test_archived_main_gets_no_sub_waiting_row(self):
        # specs/board-tui-fixes「子 change 等待數不算已歸檔的卡」：跟網頁 liveCards 一樣，只看還沒歸檔的卡
        data = dict(self.data("已完成"), cards=[dict(card("bt", "已完成"), session="a/fb", archived=True)])
        self.assertFalse(any(r["kind"] == "subwait" for r in tm.rows(data, done_open=True, inbox_open=True)))
        merged = dict(self.data("已完成"), cards=[dict(card("bt", "已完成"), session="a/fb", archived=False)])
        self.assertEqual([r["text"] for r in tm.rows(merged, done_open=False) if r["kind"] == "subwait"],
                         ["子 change 等你 · bt · s1、s2"], "合併了還沒歸檔的主卡照列")

    def test_no_sub_waiting(self):
        data = dict(self.data("進行中"), sessions=[dict(SESSION, mains=[main_of("bt", subs_idle=("s1",))])])
        self.assertFalse(any(r["kind"] == "subwait" for r in tm.rows(data, done_open=True, inbox_open=True)))

    def test_sub_waiting_follows_needs_you(self):
        # 使用者 2026-12-23 題 2A：跟 collect 一致看 needs_you；協調者在處理的題（waiting 有、needs_you 沒有）不列
        data = dict(self.data("進行中"), sessions=[dict(SESSION, mains=[main_of("bt", subs_waiting=("s1",), subs_coord=("s2",))])])
        self.assertEqual([r["text"] for r in tm.rows(data, done_open=False) if r["kind"] == "subwait"],
                         ["子 change 等你 · bt · s1"])
        only_coord = dict(self.data("進行中"), sessions=[dict(SESSION, mains=[main_of("bt", subs_coord=("s2",))])])
        self.assertFalse(any(r["kind"] == "subwait" for r in tm.rows(only_coord, done_open=True, inbox_open=True)))


class WidthTest(unittest.TestCase):
    def test_cjk_counts_two_columns(self):
        self.assertEqual(tm.width("ab"), 2)
        self.assertEqual(tm.width("中文"), 4)
        self.assertEqual(tm.width("a中"), 3)

    def test_fit_never_splits_a_wide_char(self):
        self.assertEqual(tm.fit("中文字", 4), "中文")
        self.assertEqual(tm.fit("中文字", 5), "中文")
        self.assertEqual(tm.fit("abc", 2), "ab")
        self.assertEqual(tm.fit("", 3), "")


class CursorTest(unittest.TestCase):
    def test_moves_only_over_cards_and_stays_in_bounds(self):
        rows = tm.rows(DATA, done_open=False)
        cur = tm.Cursor(rows)
        self.assertEqual(rows[cur.index]["card"]["slug"], "ask1", "起始在第一張卡")
        cur.move(-1)
        self.assertEqual(rows[cur.index]["card"]["slug"], "ask1", "上面沒有了就不動")
        cur.move(1); cur.move(1); cur.move(1)
        self.assertEqual(rows[cur.index]["card"]["slug"], "ready1")
        cur.move(1)
        self.assertEqual(rows[cur.index]["card"]["slug"], "ready1", "最後一列按 ↓ 不動")
        self.assertTrue(all(rows[i]["kind"] == "card" for i in [cur.index]))

    def test_cursor_keeps_card_across_refresh(self):
        rows = tm.rows(DATA, done_open=False)
        cur = tm.Cursor(rows); cur.move(2)
        key = cur.key
        rows2 = tm.rows(DATA, done_open=True)
        cur.rebind(rows2)
        self.assertEqual(cur.key, key)

    def test_enter_focuses_pane_only_when_dispatched(self):
        rows = tm.rows(DATA, done_open=False)
        cur = tm.Cursor(rows)
        self.assertEqual(tm.enter(rows[cur.index]), ["herdr", "agent", "focus", "ask1"])   # agent 名 = slug，不是 pane id
        cur.move(3)
        self.assertEqual(rows[cur.index]["card"]["slug"], "ready1")
        self.assertIsNone(tm.enter(rows[cur.index]), "沒派出的卡 Enter 不做事")

    def test_enter_on_card_uses_herdr_name_else_slug(self):
        # specs/board-tui-fixes「TUI Enter 用 herdr_name 聚焦」：沒有 session 的卡也照派工條目的 herdr_name
        named = dict(card("c", "進行中", pane="p3"), dispatch={"pane": "p3", "agent": "claude", "herdr_name": "f"})
        self.assertEqual(tm.enter({"kind": "card", "card": named}), ["herdr", "agent", "focus", "f"])
        bare = dict(card("c", "進行中", pane="p3"), dispatch={"pane": "p3", "agent": "claude"})
        self.assertEqual(tm.enter({"kind": "card", "card": bare}), ["herdr", "agent", "focus", "c"])

    def test_enter_on_session_main_uses_herdr_name_else_slug(self):
        # agent-runtime「看板的 herdr 呼叫」邊界場景：帶 session 的主卡行用 herdr_name，沒有就用 slug
        named = dict(card("bt", "進行中"), session="a/fb", dispatch={"pane": "p9", "agent": "claude", "herdr_name": "feat-x"})
        self.assertEqual(tm.enter({"kind": "card", "card": named}), ["herdr", "agent", "focus", "feat-x"])
        bare = dict(card("bt", "進行中"), session="a/fb", dispatch={"pane": "p9", "agent": "claude"})
        self.assertEqual(tm.enter({"kind": "card", "card": bare}), ["herdr", "agent", "focus", "bt"])
        self.assertIsNone(tm.enter({"kind": "card", "card": dict(card("bt", "進行中"), session="a/fb")}), "沒派出不做事")

    def test_empty_board(self):
        rows = tm.rows({"cards": [], "unmatched_agents": [], "errors": []}, done_open=False)
        cur = tm.Cursor(rows)
        self.assertIsNone(cur.index)
        cur.move(1)
        self.assertIsNone(cur.index)


def proc(argv, rc=0, out="", err=""):
    return subprocess.CompletedProcess(argv, rc, out, err)


class ZoomTest(unittest.TestCase):
    def test_zoom_argv(self):
        self.assertEqual(tm.ZOOM_ARGV, ["herdr", "pane", "zoom", "--current", "--toggle"])

    def test_outcome_shows_ok_text_or_first_80_of_stderr(self):
        self.assertEqual(tm.outcome(tm.ZOOM_ARGV, proc(tm.ZOOM_ARGV), "全屏切換了"), "全屏切換了")
        note = tm.outcome(tm.ZOOM_ARGV, proc(tm.ZOOM_ARGV, rc=1, err="  " + "x" * 100 + "\n"), "全屏切換了")
        self.assertEqual(note, "herdr pane zoom --current --toggle 失敗：" + "x" * 80)


SCOPES = [{"workspace": "w1", "repos": ["a"]}, {"workspace": None, "repos": ["b"]}]
WDATA = {"scopes": SCOPES, "repo_paths": {"a": "/r/a", "b": "/r/b"}, "unmatched_agents": [], "errors": [],
         "cards": [card("ka", "待處理", repo="a"), card("kb", "待處理", repo="b"), dict(card("kt", "進行中", repo="b"), session="b/fb")],
         "sessions": [dict(SESSION, repo="b")]}


class ScopeTest(unittest.TestCase):
    def test_tab_cycles_all_then_workspaces_then_all(self):
        seen, scope = [], None
        for _ in range(3):
            scope = tm.next_scope(WDATA, scope)
            seen.append(tm.scope_label(scope))
        self.assertEqual(seen, ["w1", "沒掛的", "全部"])

    def test_tab_with_no_scopes_stays_all(self):
        self.assertIsNone(tm.next_scope({"cards": []}, None))

    def test_scope_filters_cards_but_not_pending_count(self):
        rows = tm.rows(WDATA, done_open=False, scope="w1")
        self.assertEqual([r["card"]["slug"] for r in rows if r["kind"] == "card"], ["ka"], "repo b 的主卡 kt 不在 w1")
        self.assertEqual(tm.top_line(WDATA, "w1"), " opsx  待處理 2  範圍 w1")
        unmounted = tm.rows(WDATA, done_open=False, scope=tm.next_scope(WDATA, "w1"))
        self.assertEqual([r["card"]["slug"] for r in unmounted if r["kind"] == "card"], ["kb", "kt"])

    def test_all_scope_keeps_everything(self):
        rows = tm.rows(WDATA, done_open=False, scope=None)
        self.assertEqual([r["card"]["slug"] for r in rows if r["kind"] == "card"], ["ka", "kb", "kt"])
        self.assertEqual(tm.top_line(WDATA, None), " opsx  待處理 2  範圍 全部")

    def test_top_line_counts_working_cards_that_need_you(self):
        cards = [{"section": "待處理", "needs_you": True}, {"section": "進行中", "needs_you": True}, {"section": "進行中", "needs_you": False}]
        self.assertEqual(tm.top_line({"cards": cards}, None), " opsx  待處理 1（進行中另有 1 張等你回）  範圍 全部")

    def test_vanished_workspace_falls_back_to_all(self):
        gone = dict(WDATA, scopes=[{"workspace": "w2", "repos": ["a"]}])
        self.assertIsNone(tm.keep_scope(gone, "w1"))
        self.assertIsNone(tm.next_scope(gone, "w1"), "從消失的範圍按 Tab 也回全部")
        self.assertEqual(tm.keep_scope(WDATA, "w1"), "w1")
        self.assertEqual(tm.keep_scope(WDATA, tm.UNMOUNTED), tm.UNMOUNTED)


def progress(milestone="1.0", at="2026-11-11T14:30:00+08:00", remaining=5):
    return {"milestone": milestone, "goal": "能開單出貨", "remaining": remaining, "mergeable": 1, "testing": 1, "developing": 1,
            "waiting_on_you": 1, "not_dispatched": 1, "not_dispatched_planned": ["x"], "at": at}


ONE_LINE = "進度 14:30 · 1.0：剩 5 張 · 可合併 1 · 測試中 1 · 開發中 1 · 等你 1 · 還沒派 1"
FIVE = dict(WDATA, scopes=[{"workspace": "w1", "repos": ["e", "d"]}, {"workspace": None, "repos": ["c", "b", "a"]}],
            progress={r: progress() for r in "abcde"})


class ProgressLinesTest(unittest.TestCase):
    """specs/board-plugin「TUI 頂列下的進度行」；預期字串與網頁 progressLine 的測試共用。"""

    def setUp(self):
        self.tz = os.environ.get("TZ")
        os.environ["TZ"] = "Asia/Taipei"
        time.tzset()

    def tearDown(self):
        if self.tz is None:
            del os.environ["TZ"]
        else:
            os.environ["TZ"] = self.tz
        time.tzset()

    def test_same_string_as_web(self):
        self.assertEqual(tm.progress_lines(dict(WDATA, progress={"a": progress()}), "w1"), [ONE_LINE])

    def test_no_milestone_says_in_progress(self):
        line = tm.progress_text("a", progress(milestone=None, remaining=4), False)
        self.assertIn("進行中 4 張", line)
        self.assertNotIn("剩", line)

    def test_time_is_local(self):
        os.environ["TZ"] = "UTC"
        time.tzset()
        self.assertTrue(tm.progress_text("a", progress(), False).startswith("進度 06:30 · "))

    def test_out_of_scope_repo_not_listed(self):
        data = dict(WDATA, progress={"a": progress(), "b": progress()})
        self.assertEqual(tm.progress_lines(data, "w1"), [ONE_LINE], "b 不在 w1，也只剩一個 repo 所以不加 repo 名")
        self.assertEqual(tm.top_line(data, "w1"), " opsx  待處理 2  範圍 w1", "頂列待處理數仍照全部算")

    def test_two_repos_prefix_repo_name_in_scopes_order(self):
        data = dict(WDATA, progress={"b": progress(), "a": progress()})
        self.assertEqual(tm.progress_lines(data, None), ["a " + ONE_LINE, "b " + ONE_LINE])

    def test_repo_without_progress_skipped(self):
        self.assertEqual(tm.progress_lines(dict(WDATA, progress={"b": progress()}), None), [ONE_LINE])

    def test_more_than_three_repos_collapse(self):
        self.assertEqual(tm.progress_lines(FIVE, None),
                         ["e " + ONE_LINE, "d " + ONE_LINE, "c " + ONE_LINE, "另 2 個 repo，⇥ 切範圍"])

    def test_no_progress_field_draws_nothing(self):
        self.assertEqual(tm.progress_lines(WDATA, None), [])
        self.assertEqual(tm.progress_lines(dict(tui.EMPTY), None), [], "一開始還沒資料也不報錯")

    def test_cards_start_below_progress_lines(self):
        scr = DrawScr()
        rows = tm.rows(FIVE, done_open=False)
        tui.draw(scr, rows, tm.Cursor(rows), FIVE, "", None, None)
        self.assertEqual([y for y, text in scr.lines if "另 2 個 repo" in text], [4])
        self.assertEqual(min(y for y, text in scr.lines if "待處理 ·" in text), 6, "卡片從 2 + 4 行進度之後開始")

    def test_short_terminal_still_shows_cursor_row(self):
        scr = DrawScr(h=9)
        rows = tm.rows(FIVE, done_open=False)
        cur = tm.Cursor(rows)
        cur.move(99)
        tui.draw(scr, rows, cur, FIVE, "", None, None)
        self.assertEqual(len(scr.reversed), 1, "游標在最後一張卡時反白列仍要畫出來：%s" % scr.lines)

    def test_cursor_row_shown_with_one_line_footer(self):
        scr = DrawScr(h=9)
        rows = tm.rows(FIVE, done_open=False)
        cur = tm.Cursor(rows)
        cur.move(99)
        tui.draw(scr, rows, cur, FIVE, "", None, tm.LineInput("+ 收件匣："))
        self.assertEqual(len(scr.reversed), 1, "輸入框開著（底列 1 行）時反白列要畫出來：%s" % scr.lines)

    def test_cursor_row_shown_with_three_line_footer(self):
        scr = DrawScr(h=12)
        rows = tm.rows(FIVE, done_open=False)
        cur = tm.Cursor(rows)
        cur.move(99)
        tui.draw(scr, rows, cur, FIVE, "x" * 300, None, None)
        self.assertEqual(len(scr.reversed), 1, "底列折成 3 行時反白列要畫出來：%s" % scr.lines)

    def test_tiny_terminal_does_not_write_outside(self):
        scr = DrawScr(h=4)
        rows = tm.rows(FIVE, done_open=False)
        tui.draw(scr, rows, tm.Cursor(rows), FIVE, "", None, None)
        self.assertEqual([t for _, t in scr.lines if "進度" in t or "另 2 個 repo" in t], [], "放不下卡片時不畫進度行")


def typed(*keys):
    box = tm.LineInput("+ 收件匣：")
    results = [box.feed(k) for k in keys]
    return box, results


class LineInputTest(unittest.TestCase):
    def test_edit_chinese_with_backspace(self):
        box, results = typed("修", "正", curses.KEY_BACKSPACE, "好")
        self.assertEqual(box.text, "修好")
        self.assertEqual(results, [None, None, None, None])

    def test_terminal_backspace_chars_and_empty_backspace(self):
        box, _ = typed("\x7f", "a", "b", "\x7f", "c", "\x08")
        self.assertEqual(box.text, "a")

    def test_enter_submits_stripped_text(self):
        self.assertEqual(typed(" ", "修", " ", "X", " ", "\n")[1][-1], ("submit", "修 X"))
        self.assertEqual(typed("y", curses.KEY_ENTER)[1][-1], ("submit", "y"))
        self.assertEqual(typed("y", "\r")[1][-1], ("submit", "y"))

    def test_esc_cancels_and_blank_enter_is_not_sent(self):
        self.assertEqual(typed("修", " ", "X", "\x1b")[1][-1], ("cancel",))
        self.assertEqual(typed(" ", " ", "\n")[1][-1], ("cancel",))
        self.assertEqual(typed("\n")[1][-1], ("cancel",))

    def test_other_keys_and_control_chars_are_ignored(self):
        box, results = typed("a", curses.KEY_LEFT, "\t", "b")
        self.assertEqual(box.text, "ab")
        self.assertEqual(results, [None, None, None, None])


class NewArgvTest(unittest.TestCase):
    def test_single_repo_scope_passes_repo_path(self):
        self.assertEqual(tm.new_argv("/root", WDATA, "w1", "fix-x", "修 X"),
                         ["bash", "/root/bin/opsx", "new", "--name", "fix-x", "--repo", "/r/a", "--", "修 X"])

    def test_all_scope_goes_to_unfiled(self):
        self.assertEqual(tm.new_argv("/root", WDATA, None, "fix-x", "修 X"), ["bash", "/root/bin/opsx", "new", "--name", "fix-x", "--", "修 X"])

    def test_multi_repo_scope_goes_to_unfiled(self):
        data = dict(WDATA, scopes=[{"workspace": "w1", "repos": ["a", "b"]}])
        self.assertEqual(tm.new_argv("/root", data, "w1", "fix-x", "修 X"), ["bash", "/root/bin/opsx", "new", "--name", "fix-x", "--", "修 X"])

    def test_unmounted_single_repo_uses_its_path(self):
        self.assertEqual(tm.new_argv("/root", WDATA, tm.UNMOUNTED, "y", "y"),
                         ["bash", "/root/bin/opsx", "new", "--name", "y", "--repo", "/r/b", "--", "y"])


OPEN = ["bash", "/root/herdr-board/scripts/open-board.sh"]


class OpenArgvTest(unittest.TestCase):
    def test_card_row_opens_repo_slug(self):
        row = next(r for r in tm.rows(DATA, done_open=False) if r["kind"] == "card" and r["card"]["slug"] == "ask1")
        self.assertEqual(tm.open_argv("/root", row), OPEN + ["a/ask1"])

    def test_session_main_row_opens_itself(self):
        row = next(r for r in tm.rows(SDATA, done_open=False) if r["kind"] == "card" and r["card"]["slug"] == "bt")
        self.assertEqual(tm.open_argv("/root", row), OPEN + ["a/bt"])

    def test_nothing_to_open(self):
        self.assertIsNone(tm.open_argv("/root", {"kind": "header", "section": "待處理"}))
        self.assertIsNone(tm.open_argv("/root", None), "游標不在卡上")


class KeysRunOut(Exception):
    """FakeScr 的按鍵用完：main 還在迴圈裡（沒被某個鍵關掉）。"""


AFTER_FLUSH = "<after-flush>"


class FakeScr:
    """照順序吐按鍵的 curses 視窗。字串是按鍵，可呼叫的項目在輪到時執行一次（模擬兩次按鍵之間發生的事）。"""

    def __init__(self, keys):
        self.keys = list(keys)

    def next(self):
        if not self.keys:
            raise KeysRunOut
        return self.keys.pop(0)

    def getch(self):
        k = self.next()
        if callable(k):
            k()
            return -1
        return ord(k) if isinstance(k, str) else k

    def get_wch(self):
        k = self.next()
        if callable(k):
            k()
            raise curses.error("no input")
        return k

    def flushinp(self):
        # AFTER_FLUSH 之後的鍵是緩衝清掉後使用者才打的，留著；沒有標記就全清
        if AFTER_FLUSH in self.keys:
            del self.keys[:self.keys.index(AFTER_FLUSH) + 1]
        else:
            self.keys.clear()

    def getmaxyx(self):
        return (24, 80)

    def timeout(self, ms):
        pass

    def erase(self):
        pass

    def addstr(self, *args):
        pass

    def move(self, y, x):
        pass

    def refresh(self):
        pass


class DrawScr(FakeScr):
    """記下 draw 每次 addstr 的 (y, 文字)，反白的列另記；跟真的 curses 一樣，寫到視窗外丟 curses.error。"""

    def __init__(self, h=24):
        super().__init__([])
        self.h = h
        self.lines = []
        self.reversed = []

    def getmaxyx(self):
        return (self.h, 80)

    def addstr(self, y, x, text, *attr):
        if y >= self.h:
            raise curses.error("addwstr() returned ERR")
        self.lines.append((y, text))
        if attr and attr[0] == curses.A_REVERSE:
            self.reversed.append(text)


class FakeFeed:
    def __init__(self, data):
        self.latest, self.seq = data, 1
        self.wake, self.stop = threading.Event(), threading.Event()

    def start(self):
        pass

    def fail(self):
        """下一份是 collect 失敗的結果（逾時）。"""
        with mock.patch.object(tui.subprocess, "run", side_effect=subprocess.TimeoutExpired("opsx", 60)):
            self.latest = tui.collect()
        self.seq += 1


class Runs:
    """代替 subprocess.run，記下每個 argv。"""

    def __init__(self):
        self.argvs = []
        self.kws = []

    def __call__(self, argv, **kw):
        self.argvs.append(argv)
        self.kws.append(kw)
        return proc(argv, out="me-1\n")


class Replies(Runs):
    """照順序回給定的結果，記下每個 argv；after_first 在第一次之後執行（模擬使用者接著打的鍵）。"""

    def __init__(self, replies, after_first=None):
        super().__init__()
        self.replies = iter(replies)
        self.after_first = after_first

    def __call__(self, argv, **kw):
        self.argvs.append(argv)
        self.kws.append(kw)
        if len(self.argvs) == 1 and self.after_first:
            self.after_first()
        return next(self.replies)


def curs_set(n):
    pass


def drive(feed, scr, runs=None):
    """跑 tui.main 直到按鍵用完；回 main 跑過的外部指令。main 自己 return（被某個鍵關掉）時 assert 失敗。runs 給了就由呼叫端讀它記下的 kwargs。"""
    runs = runs or Runs()
    with mock.patch.object(tui, "Feed", return_value=feed), mock.patch.object(tui.subprocess, "run", runs), \
            mock.patch.object(tui.curses, "curs_set", curs_set), mock.patch.object(tui.curses, "flushinp", scr.flushinp):
        try:
            tui.main(scr)
        except KeysRunOut:
            return runs.argvs
    raise AssertionError("main 在按鍵用完前就結束了（某個按鍵被當成 q／Esc）")


class MainLoopTest(unittest.TestCase):
    def test_pasted_lines_after_submit_are_not_hotkeys(self):
        argvs = drive(FakeFeed(WDATA), FakeScr(["+", "n", "\n", "a", "b", "\n", "o", "q", AFTER_FLUSH, "\n"]))
        self.assertEqual(argvs, [["bash", str(HERE.parent.parent / "bin" / "opsx"), "new", "--name", "n", "--", "ab"]],
                         "只送出第一行；換行後的 o 不開網頁、q 不關 TUI")

    def test_new_does_not_pass_opsx_card_to_opsx(self):
        runs = Runs()
        with mock.patch.dict(os.environ,{"OPSX_CARD": "foo"}):
            drive(FakeFeed(WDATA), FakeScr(["+", "a", "\n", "b", "\n", AFTER_FLUSH, "\n"]), runs)
        self.assertEqual(len(runs.kws), 1)
        self.assertNotIn("OPSX_CARD", runs.kws[0]["env"])

    def test_new_asks_card_name_first(self):
        argvs = drive(FakeFeed(WDATA), FakeScr(["+", *"chat-keyboard", "\n", *"聊天視窗被鍵盤蓋住", "\n", AFTER_FLUSH, "\n"]))
        self.assertEqual(argvs, [["bash", str(HERE.parent.parent / "bin" / "opsx"), "new", "--name", "chat-keyboard", "--", "聊天視窗被鍵盤蓋住"]])

    def test_bad_card_name_keeps_name_box_and_says_the_rule(self):
        notes = []
        with mock.patch.object(tui, "draw", lambda *a: notes.append(a[4])):
            argvs = drive(FakeFeed(WDATA), FakeScr(["+", "B", "\n", "\x7f", "b", "\n", "x", "\n", AFTER_FLUSH, "\n"]))
        self.assertTrue(any("kebab-case" in n and "32" in n for n in notes), notes)
        self.assertEqual(argvs, [["bash", str(HERE.parent.parent / "bin" / "opsx"), "new", "--name", "b", "--", "x"]],
                         "不合規則時留在卡名框（文字留著，退格改掉再送），不開第二個框")

    def test_card_name_rule(self):
        for ok in ("a", "chat-keyboard", "kb-export2", "a" * 32):
            self.assertTrue(tm.card_name_ok(ok), ok)
        for bad in ("Chat Keyboard", "kb_export2", "a--b", "chat-", "-chat", "1chat", "a" * 33):
            self.assertFalse(tm.card_name_ok(bad), bad)

    def test_security_question_no_then_reason(self):
        # 開卡時先問 y/n，回 n 再問理由；兩步跟網頁的勾選框加理由欄同一套（spec-card-archive-mechanisms D42、D38）
        opsx = str(HERE.parent.parent / "bin" / "opsx")
        argvs = drive(FakeFeed(WDATA), FakeScr(["+", *"btn", "\n", *"放行壞了", "\n", AFTER_FLUSH, "n", "\n",
                                                AFTER_FLUSH, *"按鈕壞掉", "\n"]))
        self.assertEqual(argvs, [["bash", opsx, "new", "--name", "btn", "--not-security", "按鈕壞掉", "--", "放行壞了"]])

    def test_security_question_no_with_empty_reason(self):
        opsx = str(HERE.parent.parent / "bin" / "opsx")
        argvs = drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", "x", "\n", AFTER_FLUSH, *"否", "\n", AFTER_FLUSH, "\n"]))
        self.assertEqual(argvs, [["bash", opsx, "new", "--name", "b", "--", "x"]], "回 n、理由空的就不帶")

    def test_security_question_yes_marks_security_incident(self):
        opsx = str(HERE.parent.parent / "bin" / "opsx")
        for yes in ("y", "yes", "是", "Y"):
            argvs = drive(FakeFeed(WDATA), FakeScr(["+", *"gb", "\n", *"token寫進log", "\n", AFTER_FLUSH, *yes, "\n"]))
            self.assertEqual(argvs, [["bash", opsx, "new", "--name", "gb", "--kind-of-work", "incident", "--impact", "security",
                                      "--evidence", "token寫進log", "--", "token寫進log"]],
                             "回 %s 標成安全事故，一句話沒有守衛字眼也行" % yes)

    def test_security_question_other_answer_asks_again(self):
        # 「是因為…」這類字不猜成判決：留在安全欄、提示只收 y 或 n
        opsx = str(HERE.parent.parent / "bin" / "opsx")
        notes = []
        with mock.patch.object(tui, "draw", lambda *a: notes.append(a[4])):
            argvs = drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", "x", "\n", AFTER_FLUSH, *"是因為", "\n", AFTER_FLUSH, "y", "\n"]))
        self.assertTrue(any("y" in n and "n" in n for n in notes if n), notes)
        self.assertEqual(argvs, [["bash", opsx, "new", "--name", "b", "--kind-of-work", "incident", "--impact", "security",
                                  "--evidence", "x", "--", "x"]], "答錯不送，重問後才送")

    def test_security_question_reask_drops_pasted_lines(self):
        # 安全欄貼上多行：第一行被拒重問時，緩衝裡的下一行不能替使用者回答
        argvs = drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", "x", "\n", AFTER_FLUSH, *"see below", "\n", *"yes", "\n",
                                                AFTER_FLUSH, "\x1b"]))
        self.assertEqual(argvs, [], "重問後緩衝裡的 yes 不送出成安全事故")

    def test_security_question_empty_sends_plain(self):
        opsx = str(HERE.parent.parent / "bin" / "opsx")
        argvs = drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", "x", "\n", AFTER_FLUSH, "\n"]))
        self.assertEqual(argvs, [["bash", opsx, "new", "--name", "b", "--", "x"]], "空的就不帶安全旗標照送")

    def test_security_question_esc_cancels(self):
        self.assertEqual(drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", "x", "\n", AFTER_FLUSH, "\x1b"])), [], "Esc 取消，不送")

    def test_new_argv_security(self):
        self.assertEqual(tm.new_argv("/root", WDATA, None, "b", "x", security=True),
                         ["bash", "/root/bin/opsx", "new", "--name", "b", "--kind-of-work", "incident", "--impact", "security",
                          "--evidence", "x", "--", "x"])
        for yes in ("y", " Yes ", "是"):
            self.assertEqual(tm.security_answer(yes), "yes", yes)
        for no in ("n", "NO", "否"):
            self.assertEqual(tm.security_answer(no), "no", no)
        self.assertEqual(tm.security_answer(""), "skip")
        for other in ("!", "是因為", "yy", "按鈕壞掉"):
            self.assertIsNone(tm.security_answer(other), other)

    GUARD_REFUSED = proc([], rc=2, err="opsx: new: 一句話、--evidence 或附件點名守衛…要說是不是安全問題：…")

    def test_guard_refusal_asks_security_again_keeping_name_and_text(self):
        # D8：被守衛字眼擋下時回到安全欄，卡名與一句話留著，回 y 就用同一張卡重送
        opsx = str(HERE.parent.parent / "bin" / "opsx")
        notes = []
        with mock.patch.object(tui, "draw", lambda *a: notes.append(a[4])):
            argvs = drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", *"security-guard 放行了 symlink", "\n", AFTER_FLUSH, "\n",
                                                    AFTER_FLUSH, "y", "\n"]),
                          Replies([self.GUARD_REFUSED, proc([], out="me-1\n")]))
        self.assertEqual(argvs[1], ["bash", opsx, "new", "--name", "b", "--kind-of-work", "incident", "--impact", "security",
                                    "--evidence", "security-guard 放行了 symlink", "--", "security-guard 放行了 symlink"])
        self.assertIn(tm.GUARD_REASK, notes, "底列說明 y／n 各帶什麼")

    def test_guard_refusal_no_then_reason_resends(self):
        opsx = str(HERE.parent.parent / "bin" / "opsx")
        argvs = drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", *"放行", "\n", AFTER_FLUSH, "\n",
                                                AFTER_FLUSH, "n", "\n", AFTER_FLUSH, *"文件錯字", "\n"]),
                      Replies([self.GUARD_REFUSED, proc([], out="me-1\n")]))
        self.assertEqual(argvs[1], ["bash", opsx, "new", "--name", "b", "--not-security", "文件錯字", "--", "放行"])

    def test_guard_refusal_esc_drops_the_card(self):
        # 重問時按 Esc 只關掉輸入框；舊行為沒有框，Esc 會落到一般模式把 TUI 關掉
        argvs = drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", "放行", "\n", AFTER_FLUSH, "\n", AFTER_FLUSH, "\x1b"]),
                      Replies([self.GUARD_REFUSED]))
        self.assertEqual(len(argvs), 1, "Esc 放棄，不重送")

    def test_other_refusal_shows_error_without_asking_again(self):
        refused = proc([], rc=2, err="opsx: new: 卡名 b 已經有了")
        boxes, notes = [], []
        with mock.patch.object(tui, "draw", lambda *a: (notes.append(a[4]), boxes.append(a[6]))):
            argvs = drive(FakeFeed(WDATA), FakeScr(["+", "b", "\n", "x", "\n", AFTER_FLUSH, "\n", AFTER_FLUSH, "j"]),
                          Replies([refused]))
        self.assertEqual(len(argvs), 1, "被拒不再問、不重送")
        self.assertIsNone(boxes[-1], "不是安全問題的拒絕不開安全欄")
        self.assertTrue(any("已經有了" in n for n in notes), notes)

    def test_guard_refusal_marker_matches_opsx_new(self):
        # TUI 認拒絕靠這段字；new.sh 改了措辭這裡會紅
        self.assertIn(tm.GUARD_REFUSAL, (HERE.parent.parent / "bin" / "lib" / "new.sh").read_text())

    def test_new_argv_not_security(self):
        self.assertEqual(tm.new_argv("/root", WDATA, None, "b", "x", "不是守衛"),
                         ["bash", "/root/bin/opsx", "new", "--name", "b", "--not-security", "不是守衛", "--", "x"])

    def test_line_input_allow_empty(self):
        box = tm.LineInput("p", allow_empty=True)
        self.assertEqual(box.feed("\n"), ("submit", ""), "允許空白時 Enter 送出空字串")
        self.assertEqual(box.feed("\x1b"), ("cancel",))

    def test_empty_card_name_or_text_cancels(self):
        self.assertEqual(drive(FakeFeed(WDATA), FakeScr(["+", "\n"])), [], "卡名空的就取消")
        self.assertEqual(drive(FakeFeed(WDATA), FakeScr(["+", "a", "\n", "\n"])), [], "一句話空的也取消")

    def test_queued_keys_after_cancel_are_not_hotkeys(self):
        self.assertEqual(drive(FakeFeed(WDATA), FakeScr(["+", "a", "\x1b", "z", "\x1b"])), [], "Esc 取消後排隊的 z、Esc 不執行")

    def test_failed_collect_keeps_scope_and_board(self):
        feed = FakeFeed(WDATA)
        argvs = drive(feed, FakeScr(["\t", feed.fail, "+", "n", "\n", "x", "\n", AFTER_FLUSH, "\n"]))
        self.assertEqual(argvs[-1][-4:], ["--repo", "/r/a", "--", "x"], "collect 失敗一次，範圍仍是 w1")

    def test_failed_collect_replaces_only_errors(self):
        with mock.patch.object(tui.subprocess, "run", side_effect=subprocess.TimeoutExpired("opsx", 60)):
            err = tui.collect()
        kept = tm.refreshed(WDATA, err)
        self.assertEqual(kept["cards"], WDATA["cards"])
        self.assertEqual(kept["scopes"], WDATA["scopes"])
        self.assertIn("超過", kept["errors"][0]["message"])
        self.assertIs(tm.refreshed(WDATA, DATA), DATA, "collect 成功就整份換新")

    def test_kept_board_says_so_on_top_line(self):
        with mock.patch.object(tui.subprocess, "run", side_effect=subprocess.TimeoutExpired("opsx", 60)):
            err = tui.collect()
        self.assertIn("collect 失敗", tm.top_line(tm.refreshed(WDATA, err), "w1"), "底列有 note 時頂列仍看得出資料是舊的")
        self.assertIn("collect 失敗", tm.top_line(tm.refreshed(dict(tui.EMPTY), err), None), "一開始就失敗也要說")
        self.assertNotIn("collect 失敗", tm.top_line(tm.refreshed(tm.refreshed(WDATA, err), WDATA), "w1"), "下一次成功就拿掉")


TOKEN = "T" * 43
NO_OPENER = "opsx board: 沒有 open 或 xdg-open，自己開 http://127.0.0.1:8791/#token=%s&card=opsx-workflow/notification-toast-replays-on-load" % TOKEN


class OpenOutcomeTest(unittest.TestCase):
    def test_failure_starts_with_short_label_and_keeps_whole_message(self):
        argv = tm.open_argv("/Users/dev/code/opsx-workflow", {"kind": "card", "card": {"repo": "a", "slug": "x"}})
        note = tm.open_outcome(argv, proc(argv, rc=1, err=NO_OPENER + "\n"))
        self.assertTrue(note.startswith("open-board 失敗："), note)
        self.assertIn("#token=%s&card=" % TOKEN, note)
        lines = tm.wrap(note, 79, 3)
        self.assertEqual("".join(lines), note, "80 欄寬三行內放得下整個網址")
        self.assertTrue(all(tm.width(l) <= 79 for l in lines))

    def test_multiline_stderr_becomes_one_line(self):
        argv = tm.open_argv("/r", {"kind": "card", "card": {"repo": "a", "slug": "x"}})
        note = tm.open_outcome(argv, proc(argv, rc=1, err="opsx board: server 起不來\nTraceback (most recent call last):\n  x\n"))
        self.assertNotIn("\n", note)
        self.assertEqual(tm.open_outcome(argv, proc(argv)), "網頁開了 a/x")

    def test_wrap_keeps_at_most_n_rows_from_the_start(self):
        self.assertEqual(tm.wrap("中文字ab", 4, 3), ["中文", "字ab"])
        self.assertEqual(tm.wrap("abcdefg", 2, 2), ["ab", "cd"])
        self.assertEqual(tm.wrap("", 5, 3), [""])


if __name__ == "__main__":
    unittest.main()
