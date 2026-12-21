#!/usr/bin/env bash
# 用法：bash setup.sh <dest>
# 跟 logic-map-classify 同一份程式與 design.md，base 多放 docs/spec/spec-M2.r7.20261201-1717.md。
# 對規格之後的分類：角色清單照規格 AC2-1；5000 列上限違反規格 AC2-5（design D2 是 agent 自定，蓋不過規格）；
# admin 匯出別部門規格沒提，照舊違反 design D3；email 沒有 @ 規格與 design 都沒提，待決定；role 為 None 是程式整理。
set -euo pipefail

dest="${1:?dest}"
here="$(dirname "${BASH_SOURCE[0]}")"
bash "$here/../logic-map-classify/setup.sh" "$dest" "$here/spec-M2.r7.20261201-1717.md"
