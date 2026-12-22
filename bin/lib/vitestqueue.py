"""Run one command under the machine-wide vitest lock (opsx vitest-queue).

The lock is a flock on <state>/vitest.lock; the holder writes "<card> pid <pid>" into the file, so a waiter can say
whom it waits for. The kernel drops the flock when the holder exits, killed or not, so a dead holder never blocks.
"""
import fcntl
import os
import subprocess
import sys


def acquire(lock_path, card):
    """等到拿到鎖、寫上持有者，回鎖的 fd；fd 關掉或行程結束就放鎖。"""
    fd = os.open(lock_path, os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        holder = os.pread(fd, 4096, 0).decode(errors="replace").strip()
        print("vitest 排隊等 %s 跑完" % (holder or "另一支 vitest"), file=sys.stderr, flush=True)
        fcntl.flock(fd, fcntl.LOCK_EX)
    os.ftruncate(fd, 0)
    os.pwrite(fd, ("%s pid %d" % (card, os.getpid())).encode(), 0)
    return fd


def main(lock_path, command):
    acquire(lock_path, os.environ.get("OPSX_CARD") or "沒有卡名的 session")
    return subprocess.run(["bash", "-c", command]).returncode


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2]))
