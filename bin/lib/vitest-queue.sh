#!/usr/bin/env bash
# opsx vitest-queue '<command>': runs the command once the machine-wide vitest lock is free, so only one vitest runs
# at a time. hooks/vitest-queue.sh rewrites the vitest commands of queued repos into this. Exit code is the command's.

opsx_vitest-queue() {
  [ $# -eq 1 ] || die "用法：opsx vitest-queue '<指令>'（整串指令當一個參數）"
  ensure_dir "$OPSX_STATE_DIR"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/vitestqueue.py" "$OPSX_STATE_DIR/vitest.lock" "$1"
}
