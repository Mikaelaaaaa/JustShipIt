#!/usr/bin/env bash
# 一次性協調者的 token 實測：tests/fixtures/one-shot/ 底下三種情境（1-judge、3-judge、red-report）各起一次 claude -p，
# 參數與 prompt 跟 opsx coordinate 起的一模一樣，每種情境印一行：步數（模型回合數）、num_turns、input、output、cache 寫入、cache 讀取，失敗時接原因；每題的答案印到 stderr。讀不出 usage、is_error 或 0 token 時非 0 結束。
# 真的呼叫 claude、花 API 費用，所以只由使用者在沙盒外跑（主 change design D14）：bash scripts/measure-one-shot.sh
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec python3 -I "$root/bin/lib/oneshot.py" measure "$root/tests/fixtures/one-shot"
