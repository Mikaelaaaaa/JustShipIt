"""dispatch.json 的 drive_pid 指的程序是不是這張卡的 drive。

drive 被 SIGKILL 或重開機後 pid 會留著，之後可能被別的程序重用，所以只看 signal 0 不夠，還要比對命令列。
route.sh 的 drive_pid_state 也呼叫這支（"$OPSX_PY" -I drivepid.py <pid> <repo> <slug>），兩邊同一套比對。
"""
import os
import subprocess
import sys

GONE = "gone"
MINE = "mine"
OTHER = "other"
UNKNOWN = "unknown"


def matches(cmd, repo, slug):
    """命令列含 `/opsx drive <slug>`，slug 後面接空格或結尾；帶 `--repo <路徑>` 時路徑最後一段要等於 repo。
    手動跑的 `opsx drive <slug>` 沒有 --repo，只能比 slug。路徑可能含空格，所以取到下一個 ` --` 或結尾。"""
    s = cmd + " "
    i = s.find("/opsx drive %s " % slug)
    if i < 0:
        return False
    rest = s[i:]
    j = rest.find(" --repo ")
    if j < 0:
        return True
    path = rest[j + len(" --repo "):]
    k = path.find(" --")
    if k >= 0:
        path = path[:k]
    return os.path.basename(path.strip().rstrip("/")) == repo


def state(pid, repo, slug):
    """回 (狀態, 命令列)，狀態是 GONE、MINE、OTHER、UNKNOWN 之一。
    沒有權限送 signal 的程序（重開機後常是 root 程序拿到這個 pid）一樣要讀命令列。
    沙盒裡 ps 跑不起來時回 UNKNOWN：分不出來，呼叫端不能把它當成死掉。"""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return GONE, ""
    except PermissionError:
        pass
    try:
        r = subprocess.run(["ps", "-p", str(pid), "-o", "command="], capture_output=True, text=True)
    except (PermissionError, FileNotFoundError):
        return UNKNOWN, ""
    cmd = r.stdout.strip()
    if r.returncode != 0 or not cmd:
        return UNKNOWN, ""
    return (MINE if matches(cmd, repo, slug) else OTHER), cmd


if __name__ == "__main__":
    print("%s\t%s" % state(int(sys.argv[1]), sys.argv[2], sys.argv[3]))
