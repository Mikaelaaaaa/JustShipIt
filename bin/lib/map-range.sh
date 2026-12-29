#!/usr/bin/env bash
# opsx map-range <slug> [--base] [--repo <top>]：唯讀，印一行產表範圍，給 review 產邏輯表的 range: 行用。
# --base 只印範圍起點的 commit（沒有未合依賴時是 HEAD 跟 <remote>/<目標分支> 的共同祖先，多個時照下面合成）：review 的 diff、commit 清單、base 側內容用同一個起點。
# 失敗時跟不帶旗標一樣非零退出、stdout 空。合成的基準沒有 ref，每次重算，所以呼叫端一次拿一個、之後都用它。
# --repo 只決定讀哪裡的 openspec/workplan.yaml（dispatch worktree 沒有 openspec/，要給主 checkout）；git 一律在目前目錄跑，HEAD 是這個 checkout 的。
# <目標分支> 是 target-branch.sh 給的（MR 的目標、remote 上最新的週分支、main 依序取）；目標是 main 時輸出跟以前逐字相同。
# 卡在 workplan 的依賴（遞移）裡沒有還沒合的分支：<remote>/<目標分支>...HEAD。
# 有：HEAD 跟 <remote>/<目標分支>、跟每個 <remote>/<依賴分支> 的全部 merge-base 合成一個基準 commit，印 <基準>..HEAD。
# 同一條 ref 可以有不只一個 merge-base（合過依賴舊 tip、依賴之後又合目標分支），只取一個會漏掉另一個，依賴的程式碼就算成這張卡的。
# 已是基準祖先的 merge-base 不再合：再合一次會讓基準有重複的 parent（git 印 duplicate parent）。
# 這些 merge-base 都是 HEAD 的祖先，合出來的樹只有 HEAD 已經有的內容，範圍只剩這張卡自己的改動。
# 算之前先 fetch 目標分支和每個依賴分支，fetch 失敗就非零退出：本機的遠端分支停在舊位置時，這張卡已經合進來的依賴新 commit 會被算成這張卡的。
# fetch 失敗（依賴分支在 remote 上找不到、連不上）：非零退出、stdout 空，不退回 <remote>/<目標分支>...HEAD（那會把依賴的程式放回表上）。
# 依賴跟 main 衝突：用 merge-tree 照樣寫出的樹（衝突檔帶標記）當基準，衝突檔因此留在範圍內；解衝突是這張卡做的事。
# 兩個未合依賴互相衝突：非零退出、stdout 空。拿帶標記的樹當基準，表上會多出依賴的程式。
# <remote> 跟 pr skill step 1 同一條：有 gitlab remote 用 gitlab，否則 origin。基準 commit 不掛 ref，每次產表重算。
source "$(dirname "${BASH_SOURCE[0]}")/target-branch.sh"

opsx_map-range() {
  local slug="" top="" want_base="" remote target out notes="" git_err branches base b ref mb other keep merge_base merged rc tree i j f files in_i in_j
  local -a names=() mbs=() tips=() tip_names=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "map-range: --repo 要接路徑"; top="$2"; shift 2 ;;
      --base) want_base=1; shift ;;
      -*) die "map-range: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "map-range: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "map-range: 用法 opsx map-range <slug> [--base] [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "map-range: 不在 git repo 裡，或給 --repo"
  remote="$(primary_remote .)"
  branches="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/chain.py" open-dep-branches "$top" "$slug")" || exit 1
  # target-branch 的警告和 git 自己的訊息先留著：logic-map 只引 stderr 第一行，失敗原因要排在它們前面
  out="$(target_branch "$top" "$slug" "$remote" 2>&1)" || { printf '%s\n' "$out" >&2; exit 1; }
  target="${out##*$'\n'}"
  [ "$target" = "$out" ] || notes="${out%$'\n'*}"
  # 每次都 fetch：本機的 ref 不在或停在舊位置時，目標分支上別人新合的 commit 會被算成這張卡的
  git_err="$(git fetch -q "$remote" "+refs/heads/$target:refs/remotes/$remote/$target" 2>&1 </dev/null)" \
    || range_die "map-range: fetch $remote/$target 失敗（目標分支在 remote 上找不到，或連不上）" "$git_err"
  if [ -z "$branches" ] && [ -z "$want_base" ]; then
    [ -z "$notes" ] || printf '%s\n' "$notes" >&2
    printf '%s/%s...HEAD\n' "$remote" "$target"
    return 0
  fi
  # HEAD 跟同一條 ref 可以有不只一個 merge-base（合過舊 tip、對方之後又合目標分支）：第一個當基準起點，其餘進候選
  merged="$(git merge-base --all HEAD "$remote/$target")" || range_die "map-range: 找不到 HEAD 跟 $remote/$target 的 merge-base"
  base="${merged%%$'\n'*}"
  while IFS= read -r mb; do
    [ -n "$mb" ] && [ "$mb" != "$base" ] && { mbs+=("$mb"); names+=("$remote/$target"); }
  done <<< "$merged"
  # 沒有未合依賴（只有 --base 會走到這裡）：沒有依賴分支可 fetch，基準只含目標分支的 merge-base
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    ref="$remote/$b"
    # 寫明 refspec：remote 的 fetch 設定只含 main 時，只給分支名不會更新 refs/remotes/<remote>/<b>
    git_err="$(git fetch -q "$remote" "+refs/heads/$b:refs/remotes/$ref" 2>&1 </dev/null)" \
      || range_die "map-range: fetch $ref 失敗（remote 上找不到這個分支，或連不上）" "$git_err"
    merged="$(git merge-base --all HEAD "$ref")" || range_die "map-range: 找不到 HEAD 跟 $ref 的 merge-base"
    while IFS= read -r mb; do
      [ -n "$mb" ] && { mbs+=("$mb"); names+=("$b"); }
    done <<< "$merged"
  done <<< "$branches"
  # 只合各條依賴鏈的末端：另一條依賴已經包含的 merge-base 再合一次，會跟末端已解好的衝突重新衝突，結果隨 depends-on 順序不同
  for i in "${!mbs[@]}"; do
    mb="${mbs[i]}"; keep=1
    for other in "${mbs[@]}"; do
      if [ "$other" != "$mb" ] && git merge-base --is-ancestor "$mb" "$other"; then keep=0; break; fi
    done
    [ "$keep" = 1 ] || continue
    case " ${tips[*]-} " in *" $mb "*) continue ;; esac
    tips+=("$mb"); tip_names+=("${names[i]}")
  done
  for ((i = 0; i < ${#tips[@]}; i++)); do
    for ((j = i + 1; j < ${#tips[@]}; j++)); do
      # 目標分支的額外 merge-base 不是依賴，同一條依賴的兩個 merge-base 也不是兩個依賴：這兩種的衝突由下面合進基準的迴圈處理（衝突檔留在範圍）
      [ "${tip_names[i]}" != "$remote/$target" ] && [ "${tip_names[j]}" != "$remote/$target" ] && [ "${tip_names[i]}" != "${tip_names[j]}" ] || continue
      rc=0
      merged="$(git -c core.quotePath=false merge-tree --write-tree --no-messages --name-only "${tips[i]}" "${tips[j]}")" || rc=$?
      [ "$rc" -le 1 ] || range_die "map-range: git merge-tree 比對 ${tip_names[i]} 與 ${tip_names[j]} 失敗（退出碼 ${rc}）"
      [ "$rc" = 1 ] || continue
      files=""
      while IFS= read -r f; do
        # 只有一邊自己改過的檔，衝突的另一方是那一邊合進來的 main，照依賴跟 main 衝突處理
        in_i=0; in_j=0
        git diff --quiet "$base...${tips[i]}" -- ":(top,literal)$f" || in_i=1
        git diff --quiet "$base...${tips[j]}" -- ":(top,literal)$f" || in_j=1
        [ "$in_i" != "$in_j" ] || files="${files:+${files}、}$f"
      done <<< "${merged#*$'\n'}"
      [ -z "$files" ] || range_die "map-range: 未合的依賴 ${tip_names[i]} 與 ${tip_names[j]} 互相衝突（${files}），等其中一張進 main 再產表"
    done
  done
  # --base 沒有未合依賴時 tips 是空的：bash 3.2 配 set -u 展開空陣列會中止
  for mb in ${tips[@]+"${tips[@]}"}; do
    git merge-base --is-ancestor "$mb" "$base" && continue
    merge_base="$(git merge-base "$base" "$mb")" || range_die "map-range: 找不到 $base 跟 $mb 的共同祖先"
    # 退出碼 0 是乾淨合併、1 是有衝突，兩種都在第一行印出寫好的樹；其他退出碼才是 merge-tree 自己出錯
    rc=0
    merged="$(git merge-tree --write-tree --no-messages --merge-base="$merge_base" "$base" "$mb")" || rc=$?
    [ "$rc" -le 1 ] || range_die "map-range: git merge-tree 失敗（退出碼 ${rc}，--merge-base 要 git 2.40 以上）"
    tree="${merged%%$'\n'*}"
    base="$(git commit-tree "$tree" -p "$base" -p "$mb" -m "opsx map-range base")" || range_die "map-range: commit-tree 失敗"
  done
  [ -z "$notes" ] || printf '%s\n' "$notes" >&2
  if [ -n "$want_base" ]; then printf '%s\n' "$base"; else printf '%s..HEAD\n' "$base"; fi
}

# 失敗原因印在第一行，之後才是先留著的 target-branch 警告與 git 的訊息（notes 是 opsx_map-range 的 local）
range_die() { # <原因> [git 的訊息]
  printf 'opsx: %s\n' "$1" >&2
  [ -z "${notes:-}" ] || printf '%s\n' "$notes" >&2
  [ -z "${2:-}" ] || printf '%s\n' "$2" >&2
  exit 2
}
