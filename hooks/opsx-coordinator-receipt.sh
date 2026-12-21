#!/usr/bin/env bash
# UserPromptSubmit（協調者的 --settings 掛上）：頻道事件進 session 時 prompt 是 <channel source="opsx-coordinator"> 包著事件那一行，
# 把行尾帶的鍵追加到 $OPSX_STATE_DIR/coordinator-receipts；coordinate 憑它判斷事件真的進了 session（specs/coordinator-reachability）。
# 寫不出回執只讓 coordinate 下一輪判成送不到，不能擋住使用者的訊息，所以一律以 0 結束。
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

case "$(hook_prompt)" in
  *'<channel source="opsx-coordinator"'*) ;;
  *) exit 0 ;;
esac
if [ -z "${OPSX_PY:-}" ]; then
  echo "opsx：找不到 python，頻道事件的回執沒寫，coordinate 會把協調者判成送不到" >&2
  exit 0
fi
mkdir -p "$OPSX_STATE_DIR"
printf '%s' "$HOOK_INPUT" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/coordq.py" receipt "$OPSX_STATE_DIR" \
  || echo "opsx：頻道事件的回執沒寫進 $OPSX_STATE_DIR/coordinator-receipts，coordinate 會把協調者判成送不到" >&2
exit 0
