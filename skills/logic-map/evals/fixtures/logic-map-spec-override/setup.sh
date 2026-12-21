#!/usr/bin/env bash
# 用法：bash setup.sh <dest>
# 跟 logic-map-spec-classify 同一份程式與規格，只差 design D2 的理由寫明是使用者定的：
# 規格 AC2-5 寫 1000 列，使用者後來定 5000 列，程式照使用者的，所以是「照 design D2，改規格」，不是違反規格。
set -euo pipefail

dest="${1:?dest}"
here="$(dirname "${BASH_SOURCE[0]}")"
bash "$here/../logic-map-classify/setup.sh" "$dest" "$here/../logic-map-spec-classify/spec-M2.r7.20261201-1717.md" \
  '使用者 2026-12-07 看過規格後定 5000 列，1000 列不夠用。'
