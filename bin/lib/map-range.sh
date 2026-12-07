#!/usr/bin/env bash
# opsx map-range <slug> [--repo <top>]：唯讀，印一行產表範圍，給 review 產邏輯表的 range: 行用。
# --repo 只決定讀哪裡的 openspec/workplan.yaml（dispatch worktree 沒有 openspec/，要給主 checkout）；git 一律在目前目錄跑，HEAD 是這個 checkout 的。
# 卡在 workplan 的依賴（遞移）裡沒有還沒合的分支：<remote>/main...HEAD。
# 有：HEAD 跟 <remote>/main、跟每個 <remote>/<依賴分支> 的 merge-base 合成一個基準 commit，印 <基準>..HEAD。
# 這些 merge-base 都是 HEAD 的祖先，合出來的樹只有 HEAD 已經有的內容，範圍只剩這張卡自己的改動。
# 算之前先 fetch 每個依賴分支：本機的遠端分支停在舊位置時，這張卡已經合進來的依賴新 commit 會被算成這張卡的。
# fetch 失敗（依賴分支在 remote 上找不到、連不上）：非零退出、stdout 空，不退回 <remote>/main...HEAD（那會把依賴的程式放回表上）。
# 合成有衝突：用 merge-tree 照樣寫出的樹（衝突檔帶標記）當基準，衝突檔因此留在範圍內；解衝突是這張卡做的事。
# <remote> 跟 pr skill step 1 同一條：有 gitlab remote 用 gitlab，否則 origin。基準 commit 不掛 ref，每次產表重算。

opsx_map-range() {
  local slug="" top="" remote branches base b ref mb merge_base merged rc tree
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "map-range: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "map-range: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "map-range: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "map-range: 用法 opsx map-range <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "map-range: 不在 git repo 裡，或給 --repo"
  if git remote get-url gitlab >/dev/null 2>&1; then remote=gitlab; else remote=origin; fi
  branches="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/chain.py" open-dep-branches "$top" "$slug")" || exit 1
  if [ -z "$branches" ]; then
    printf '%s/main...HEAD\n' "$remote"
    return 0
  fi
  base="$(git merge-base HEAD "$remote/main")" || die "map-range: 找不到 HEAD 跟 $remote/main 的 merge-base"
  while IFS= read -r b; do
    ref="$remote/$b"
    git fetch -q "$remote" "$b" </dev/null || die "map-range: fetch $ref 失敗（remote 上找不到這個分支，或連不上）"
    git rev-parse --verify -q "$ref^{commit}" >/dev/null || die "map-range: fetch 之後仍找不到 $ref"
    mb="$(git merge-base HEAD "$ref")" || die "map-range: 找不到 HEAD 跟 $ref 的 merge-base"
    merge_base="$(git merge-base "$base" "$mb")" || die "map-range: 找不到 $base 跟 $mb 的共同祖先"
    # 退出碼 0 是乾淨合併、1 是有衝突，兩種都在第一行印出寫好的樹；其他退出碼才是 merge-tree 自己出錯
    rc=0
    merged="$(git merge-tree --write-tree --no-messages --merge-base="$merge_base" "$base" "$mb")" || rc=$?
    [ "$rc" -le 1 ] || die "map-range: git merge-tree 失敗（退出碼 $rc，git 要 2.38 以上）"
    tree="${merged%%$'\n'*}"
    base="$(git commit-tree "$tree" -p "$base" -p "$mb" -m "opsx map-range base")" || die "map-range: commit-tree 失敗"
  done <<< "$branches"
  printf '%s..HEAD\n' "$base"
}
