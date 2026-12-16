#!/usr/bin/env bash
# Stop：協調者 session 還有開著的代跑題（gaterule.decide 判給協調者代跑、卡已派出）時擋停；判斷題由一次性 claude 答，不擋。
# 逐行列出 <repo>/<slug> <gate id>。協調者是 session_id 等於 $OPSX_STATE_DIR/coordinator.json 記的那個；別的 session 比完就放行。
# 同一組 gate 連續擋 3 次後放行並寫停住紀錄；讀不到判斷要的資料時原因寫 stderr、以 1 結束（Claude Code 只顯示 stderr，照樣放行）。
# specs/coordinator-stop-gate/spec.md。
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/common.sh"

MAX_BLOCKS=3
f="$OPSX_STATE_DIR/coordinator.json"
if [ ! -f "$f" ]; then
  # opsx lead 開過協調者才有啟動指紋；沒開過就沒有人要檢查，不出聲
  [ -f "$OPSX_STATE_DIR/coordinator-launch.cksum" ] || exit 0
  echo "opsx：沒有 ${f}，認不出哪個 session 是協調者，協調者的 Stop 檢查沒跑；opsx coordinate 下一輪會補寫" >&2
  exit 1
fi
if ! known="$(jq -er '.session_id' "$f" 2>/dev/null)"; then
  echo "opsx：$f 讀不懂（沒有 session_id），協調者的 Stop 檢查沒跑" >&2
  exit 1
fi
[ "$known" = "$(jqr '.session_id')" ] || exit 0

state="$OPSX_STATE_DIR/stop-chain/coordinator"
said="$OPSX_STATE_DIR/stop-said/coordinator"
rc=0
owed="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/gateowed.py" "${OPSX_CODE_ROOT:-$HOME/code}" "$OPSX_STATE_DIR")" || rc=$?
# 3 是查完了但有 repo 略過，原因已在 stderr；放行時要以 1 結束，Claude Code 才顯示
case "$rc" in
  0) allow_rc=0 ;;
  3) allow_rc=1 ;;
  *) echo "opsx：協調者的 Stop 檢查讀不到 gate，這次放行" >&2; exit 1 ;;
esac
if [ -z "$owed" ]; then
  rm -f "$state"
  exit "$allow_rc"
fi

fp="$(printf '%s\n' "$owed" | sort | cksum | tr -d ' ')"
n=0; last_fp=""
[ -f "$state" ] && read -r n last_fp < "$state"
[ "$last_fp" = "$fp" ] || n=0
if [ "$n" -ge "$MAX_BLOCKS" ]; then
  mkdir -p "$(dirname "$said")"
  printf '連續 %s 次擋停，歸協調者的 gate 還開著，放行\n%s\n' "$MAX_BLOCKS" "$(now_iso)" | opsx_replace "$said"
  rm -f "$state"
  exit "$allow_rc"
fi
mkdir -p "$(dirname "$state")"
printf '%s %s\n' "$((n + 1))" "$fp" | opsx_replace "$state"
stop_block "opsx：協調者還有歸你的 gate 開著，代跑完，或拿掉 by: coordinator 再停：
$owed"
