#!/usr/bin/env bash

opsx_tui() {
  [ "$#" -eq 0 ] || die "tui: 不接受參數，收到：$*"
  [ -n "${HERDR_ENV:-}" ] || die "tui: 不在 herdr pane 裡。先開 herdr，在 herdr pane 裡跑 opsx tui"
  exec bash "$OPSX_ROOT/herdr-board/scripts/open-pane.sh"
}
