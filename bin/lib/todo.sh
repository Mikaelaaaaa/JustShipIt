#!/usr/bin/env bash
# opsx todo：協調者待辦，一件一行 <卡>\t<gate id>\t<run|judge>\t<停在哪>；沒有待辦時不印。
# 分類在 todo.py（逐 gate 跑 gaterule.decide）；這裡跑一次 collect 餵給它。驗收：specs/coordinator-todo/spec.md

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/collect.sh"

opsx_todo() {
  [ $# -eq 0 ] || die "todo: 不收參數：$*"
  opsx_collect | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/todo.py" "$OPSX_STATE_DIR"
}
