"""跑 panewatch.watch，herdr 換成假的事件來源：沙盒不准測試 bind Unix socket，所以不起假的 herdr socket。
pane 清單讀 <panes 檔>（空白分隔的 pane id），檔案不在就當 herdr 連不上。事件從 <事件檔>（測試給 FIFO）一行一行讀，讀到結尾就是 herdr 斷線。
每次連線在 <連線 log> 記一行：connect pane.list，或 connect events.subscribe <訂的 pane id…>。
用法：fake_herdr_events.py <state dir> <事件檔> <連線 log> <panes 檔>
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin", "lib"))
import panewatch  # noqa: E402


class Stream:
    """所有訂閱共用同一個事件檔：watcher 換訂閱時關掉舊的那條，不能把檔案關掉。"""

    def __init__(self, f):
        self.f = f

    def readline(self):
        return self.f.readline()

    def close(self):
        pass


class FakeHerdr:
    def __init__(self, events, log, panes):
        self.events, self.log, self.panes_path = events, log, panes
        self.f = None

    def note(self, line):
        with open(self.log, "a", encoding="utf-8") as f:
            f.write(line + "\n")

    def panes(self):
        self.note("connect pane.list")
        try:
            with open(self.panes_path, encoding="utf-8") as f:
                return f.read().split()
        except FileNotFoundError as e:
            raise ConnectionRefusedError("fake herdr 連不上") from e

    def subscribe(self, pane_ids):
        # 先開 FIFO 再記：測試等到這行才寫事件、關寫端，沒有讀端時關掉寫端會丟掉 FIFO 裡的資料
        if self.f is None:
            self.f = open(self.events, "rb")
        self.note("connect events.subscribe " + " ".join(pane_ids))
        return Stream(self.f)


if __name__ == "__main__":
    sys.exit(panewatch.watch(sys.argv[1], FakeHerdr(*sys.argv[2:5])))
