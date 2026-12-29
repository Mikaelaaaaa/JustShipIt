#!/usr/bin/env bash
# opsx late <slug> [--repo <top>] [--open-gate]：PR 合併後，remote 的分支又多了幾個沒進 main 的 commit 嗎。
# 判斷在 late.py；這裡只取 MR 資料（mr.sh，合併當下的分支 head 是 head_sha）。coordinate 收尾前與 /archive 都叫它。
# 退出 0：none | acked <短 sha>；1：late <N> <短 sha> <branch> 加 commit 清單；2：查不出來（stderr 說缺什麼）；
# 3：只在 --open-gate，輸出同 1，但 gates.md 的鎖被占、late gate 這次沒開。
# 驗收：specs/merged-late-commits/spec.md

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/mr.sh"

# <實體路徑>：是 sync.scan_repos 收的 repo 回 0；sources.toml 壞了只看 code root 底下，跟 collect 一樣，
# 並把讀不了的原因印到 stderr，被拒時看得出是清單壞了（D28）
late_registered() {
  OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "${OPSX_CODE_ROOT:-$HOME/code}" "$OPSX_STATE_DIR" "$1" <<'PY'
import os, pathlib, sys
sys.path.insert(0, os.environ["OPSX_LIB"])
import sync
try:
    sources = sync.source_paths(pathlib.Path(sys.argv[2]))
except ValueError as e:
    print("opsx: late: 登記清單讀不了，只認 code root 底下的 repo：%s" % e, file=sys.stderr)
    sources = []
repos, _, _, _ = sync.scan_repos(pathlib.Path(sys.argv[1]), sources)
want = os.path.realpath(sys.argv[3])
sys.exit(0 if any(os.path.realpath(p) == want for p in repos.values()) else 1)
PY
}

opsx_late() {
  local slug="" top="" gate=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) top="$2"; shift 2 ;;
      --open-gate) gate=1; shift ;;
      --*) die "late: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] || die "late: 只收一個 slug"; slug="$1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "late: 用法 opsx late <slug> [--repo <top>] [--open-gate]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "late: 不在 git repo 裡，或給 --repo"
  top="$(cd "$top" && pwd -P)"
  local d="$top/openspec/changes/$slug" mr
  [ -d "$d" ] || die "late: 沒有這張卡：$d"
  # opsx late 在沙盒例外裡跑（D15），對 top 跑 git：任意路徑的 .git/config 能在沙盒外執行指令，所以只收登記過的 repo（D26）。
  # 登記清單跟 collect、dispatch 同一份（sync.scan_repos：code root 底下的 repo 加 sources.toml）
  late_registered "$top" || { printf 'opsx: late: %s 不是登記過的 repo（%s 底下或 sources.toml），沒登記的路徑不跑 git\n' "$top" "${OPSX_CODE_ROOT:-$HOME/code}" >&2; return 2; }
  mr="$(mr_json "$d")"
  OPSX_LATE_MR="$mr" "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/late.py" "$top" "$slug" "$OPSX_STATE_DIR" "$gate"
}
