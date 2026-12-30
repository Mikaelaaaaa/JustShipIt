#!/usr/bin/env bash
# opsx map-range <slug>：產表範圍排除 workplan 裡還沒合的依賴分支（遞移）；沒有未合依賴時照舊 <remote>/main...HEAD；
# 算基準前 fetch 每個未合依賴；依賴分支在 remote 上找不到（fetch 失敗）時非零退出、stdout 空；
# 依賴跟 main 衝突時用 merge-tree 寫出的樹當基準，衝突檔留在範圍內；兩個未合依賴互相衝突時非零退出。
# 驗收：openspec/changes/logic-map-findings-format/specs/logic-map-diff-range/spec.md
#   「有未合依賴時只含自己的改動」「沒有未合依賴時範圍照舊」「遞移依賴也排除」「依賴分支外的改動不被排除」「先 fetch 依賴的最新位置」
#   「依賴順序不影響範圍」「合成失敗不退回」「依賴名稱在 workplan 找不到 PR 時產表失敗」「合成有衝突時衝突檔留在範圍」
#   openspec/changes/map-range-weekly-branch/specs/logic-map-diff-range/spec.md
#   「週分支 repo 的範圍以週分支為基準」「週分支 repo 有未合依賴時也以週分支為基準」「有週分支時不退回 main」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# 一個 bare repo 當 origin，工作 repo 的 main、dep、mid 都推上去；本分支 own 不推也行，範圍的 HEAD 端是本地
ORIGIN="$FX/origin.git"; git init -q --bare "$ORIGIN"
R="$(mk_repo work "$ORIGIN")"
g() { git -C "$R" "$@"; }
commit_file() { # commit_file <path> <content>
  printf '%s\n' "$2" > "$R/$1"; g add "$1"; g commit -q -m "$1"
}
g branch -M main
commit_file base.txt base
g push -q origin main
g switch -q -c feat/dep/m
commit_file dep.txt dep
g push -q origin feat/dep/m
g switch -q -c feat/mid/m
commit_file mid.txt mid
g push -q origin feat/mid/m
g switch -q -c feat/own/m
commit_file own.txt own
g fetch -q origin

mkdir -p "$R/openspec/changes/own" "$R/openspec/changes/dep" "$R/openspec/changes/mid" "$R/openspec/changes/solo"
write_wp() { # write_wp <own 的 depends-on> <dep 的 status> <mid 的 depends-on>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: f
    prs:
      - name: dep
        branch: feat/dep/m
        status: $2
        depends-on: []
        changes:
          - name: dep
            status: pending
      - name: mid
        branch: feat/mid/m
        status: pending
        depends-on: [$3]
        changes:
          - name: mid
            status: pending
      - name: own
        branch: feat/own/m
        status: pending
        depends-on: [$1]
        changes:
          - name: own
            status: pending
      - name: solo
        branch: feat/solo/m
        status: pending
        depends-on: []
        changes:
          - name: solo
            status: pending
EOF
}
files_in() { git -C "$R" diff --name-only "$1"; }

# --- 有未合依賴時只含自己的改動（正例）：own → mid → dep，只寫 own 依賴 mid；mid 依賴 dep ---
write_wp mid pending dep
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "map-range own：$(cat "$FX/err")"
case "$out" in *..HEAD) ;; *) fail "範圍要是 <sha>..HEAD：$out" ;; esac
case "$out" in *...HEAD) fail "有未合依賴時不能是三點範圍：$out" ;; esac
assert_eq "$(cat "$FX/err")" "" "依賴分支 fetch 得到時 stderr 是空的"
assert_eq "$(files_in "$out")" "own.txt" "遞移依賴 mid、dep 的檔都排除，只剩 own.txt"

# --- dispatch worktree 的情況：workplan 在 --repo 給的主 checkout，HEAD 是目前目錄的 ---
MAIN_CO="$FX/main-checkout"; mkdir -p "$MAIN_CO"
cp -R "$R/openspec" "$MAIN_CO/openspec"
out="$(cd "$R" && opsx map-range own --repo "$MAIN_CO" 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "map-range own --repo 主 checkout：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "own.txt" "--repo 只換 workplan 的位置，範圍照目前目錄的 HEAD 算"

# --- 只依賴 dep（未合）：mid 的程式不是依賴，留在表上 ---
write_wp dep pending ""
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "map-range own（只依賴 dep）：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "mid.txt
own.txt" "依賴分支外的改動不被排除"

# --- 沒有未合依賴時範圍照舊（Scenario Outline）---
write_wp "" pending ""
assert_eq "$(cd "$R" && opsx map-range own)" "origin/main...HEAD" "沒有 depends-on"
write_wp dep merged ""
assert_eq "$(cd "$R" && opsx map-range own)" "origin/main...HEAD" "dep 的 PR merged"
# 邊界：dep 的卡已歸檔，等同已合
write_wp dep pending ""
mkdir -p "$R/openspec/changes/archive/2026-12-01-dep"
mv "$R/openspec/changes/dep" "$FX/dep-card-aside"
assert_eq "$(cd "$R" && opsx map-range own)" "origin/main...HEAD" "dep 的卡已歸檔"
mv "$FX/dep-card-aside" "$R/openspec/changes/dep"
mv "$R/openspec/changes/archive" "$FX/archive-aside"

# --- 被捨棄的依賴不排除（D19）：dep 歸檔且 outcome: declined，它的程式留在 own 的表上 ---
mkdir -p "$R/openspec/changes/archive/2026-12-01-dep"
printf 'schema: opsx\noutcome: declined\n' > "$R/openspec/changes/archive/2026-12-01-dep/.openspec.yaml"
mv "$R/openspec/changes/dep" "$FX/dep-card-aside"
write_wp dep pending ""
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "依賴被捨棄時 map-range own：$(cat "$FX/err")"
assert_eq "$out" "origin/main...HEAD" "被捨棄的依賴不排除，範圍照舊含它的程式"
# 被捨棄的依賴底下還沒合的依賴照樣排除：own → mid（捨棄）→ dep（未合）
mkdir -p "$R/openspec/changes/archive/2026-12-01-mid"
printf 'schema: opsx\noutcome: declined\n' > "$R/openspec/changes/archive/2026-12-01-mid/.openspec.yaml"
mv "$R/openspec/changes/mid" "$FX/mid-card-aside"
mv "$FX/dep-card-aside" "$R/openspec/changes/dep"
rm -r "$R/openspec/changes/archive/2026-12-01-dep"
write_wp mid pending dep
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "own → mid（捨棄）→ dep（未合）：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "mid.txt
own.txt" "被捨棄的 mid 留在表上，它底下未合的 dep 照樣排除"
mv "$FX/mid-card-aside" "$R/openspec/changes/mid"
mv "$R/openspec/changes/archive" "$FX/archive-aside-2"

# --- 有 gitlab remote 時用 gitlab（pr step 1 的主要 remote 規則）---
g remote add gitlab "$ORIGIN"
g fetch -q gitlab
write_wp "" pending ""
assert_eq "$(cd "$R" && opsx map-range own)" "gitlab/main...HEAD" "有 gitlab remote 時用 gitlab"
g remote remove gitlab

# --- main 在依賴分出去後前進、own merge 過 main：合成要真的三方合併，main 新增的檔不算 own 的 ---
g switch -q main
commit_file m.txt m
g push -q origin main
g switch -q feat/own/m
g fetch -q origin
g merge -q --no-edit origin/main
write_wp mid pending dep
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "main 前進後 map-range own：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "own.txt" "main 新增的 m.txt 與依賴的檔都排除"

# --- 依賴在遠端多了 commit、own 已經合進來，本機的遠端分支還停在舊位置：map-range 先 fetch，新 commit 不算 own 的 ---
g switch -q feat/dep/m
old_dep="$(g rev-parse HEAD)"
commit_file dep2.txt dep2
g push -q origin feat/dep/m
g update-ref refs/remotes/origin/feat/dep/m "$old_dep"
g switch -q feat/own/m
g merge -q --no-edit feat/dep/m
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "依賴在遠端前進後 map-range own：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "own.txt" "依賴在遠端新增的 dep2.txt 不算 own 的改動"
assert_eq "$(g rev-parse origin/feat/dep/m)" "$(g rev-parse feat/dep/m)" "map-range 把依賴的遠端分支 fetch 到最新"

# --- remote 的 fetch refspec 只含 main：fetch 依賴時寫明 refspec，遠端分支照樣更新 ---
g switch -q feat/dep/m
old_dep="$(g rev-parse HEAD)"
commit_file dep3.txt dep3
g push -q origin feat/dep/m
g update-ref refs/remotes/origin/feat/dep/m "$old_dep"
g config remote.origin.fetch '+refs/heads/main:refs/remotes/origin/main'
g switch -q feat/own/m
g merge -q --no-edit feat/dep/m
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "fetch refspec 只含 main 時 map-range own：$(cat "$FX/err")"
assert_eq "$(g rev-parse origin/feat/dep/m)" "$(g rev-parse feat/dep/m)" "refspec 縮窄時依賴的遠端分支仍更新"
assert_eq "$(files_in "$out")" "own.txt" "依賴在遠端新增的 dep3.txt 不算 own 的改動"
g config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'

# --- 依賴名稱在 workplan 找不到 PR：產表失敗，訊息寫出名稱與要改 depends-on（D15）---
write_wp ghost pending ""
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
[ "$rc" -ne 0 ] || fail "依賴名稱找不到 PR 要非零退出"
assert_eq "$out" "" "依賴名稱找不到 PR 時 stdout 要空"
assert_grep "ghost" "$FX/err"
assert_grep "depends-on" "$FX/err"

# --- 合成失敗不退回（Scenario Outline，反例）---
# 情況一：dep 的分支在 origin 上不存在
write_wp dep pending ""
git -C "$R" push -q origin --delete feat/dep/m
g fetch -q --prune origin
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
[ "$rc" -ne 0 ] || fail "依賴分支找不到要非零退出"
assert_eq "$out" "" "失敗時 stdout 要空"
assert_grep "找不到" "$FX/err"
g push -q origin feat/dep/m
g fetch -q origin

# --- 依賴跟 main 衝突時用 merge-tree 寫出的樹當基準，不失敗；衝突檔列進範圍（解衝突是這張卡做的事）---
# 情況一：唯一的未合依賴跟 main 改同一行，own merge 了 main 並手解
g switch -q main
g switch -q -c feat/d1/m
commit_file x.txt d1
commit_file d1only.txt d1only
g push -q origin feat/d1/m
g switch -q main
commit_file x.txt main
g push -q origin main
g switch -q -c feat/own2/m feat/d1/m
commit_file own2.txt own2
g fetch -q origin
g merge -q --no-edit origin/main >/dev/null 2>&1
printf 'resolved\n' > "$R/x.txt"; g add x.txt; g commit -q --no-edit
mkdir -p "$R/openspec/changes/d1" "$R/openspec/changes/own2"
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: h
    prs:
      - name: d1
        branch: feat/d1/m
        status: pending
        depends-on: []
      - name: own2
        branch: feat/own2/m
        status: pending
        depends-on: [d1]
EOF
out="$(cd "$R" && opsx map-range own2 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "依賴跟 main 衝突、own2 已手解：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "own2.txt
x.txt" "衝突檔 x.txt 與自己的 own2.txt 在範圍內，依賴不衝突的 d1only.txt 與 main 的檔不在"

# --- 依賴順序不影響範圍：d2 疊在 d1 上、merge 過 main 並解了 x.txt 的衝突；own3 疊在 d2 上 ---
g switch -q -c feat/d2/m feat/d1/m
g merge -q --no-edit origin/main >/dev/null 2>&1
printf 'resolved-d2\n' > "$R/x.txt"; g add x.txt; g commit -q --no-edit
commit_file d2only.txt d2only
g push -q origin feat/d2/m
g switch -q -c feat/own3/m
commit_file own3.txt own3
g fetch -q origin
mkdir -p "$R/openspec/changes/d2" "$R/openspec/changes/own3"
write_wp_d12() { # write_wp_d12 <own3 的 depends-on>
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: h
    prs:
      - name: d1
        branch: feat/d1/m
        status: pending
        depends-on: []
      - name: d2
        branch: feat/d2/m
        status: pending
        depends-on: [d1]
      - name: own3
        branch: feat/own3/m
        status: pending
        depends-on: [$1]
EOF
}
write_wp_d12 "d1, d2"
out="$(cd "$R" && opsx map-range own3 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "depends-on [d1, d2]：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "own3.txt" "祖先依賴排前面時，d2 解好的 x.txt 不算 own3 的"
write_wp_d12 "d2, d1"
out="$(cd "$R" && opsx map-range own3 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "depends-on [d2, d1]：$(cat "$FX/err")"
assert_eq "$(cat "$FX/err")" "" "d2 已經含 d1，不是互相衝突"
assert_eq "$(files_in "$out")" "own3.txt" "換順序範圍相同"

# 情況二：兩個未合依賴改同一行就拒絕。both 分別 merge 了兩支改同一行的分支，衝突在 own 上手解過
g switch -q main
g switch -q -c feat/c1/m
commit_file shared.txt c1
commit_file 共用.txt c1
g push -q origin feat/c1/m
g switch -q main
g switch -q -c feat/c2/m
commit_file shared.txt c2
commit_file 共用.txt c2
commit_file c2only.txt c2only
g push -q origin feat/c2/m
g switch -q -c feat/both/m feat/c1/m
g merge -q --no-edit feat/c2/m >/dev/null 2>&1
printf 'resolved\n' | tee "$R/shared.txt" > "$R/共用.txt"; g add shared.txt 共用.txt; g commit -q --no-edit
g fetch -q origin
mkdir -p "$R/openspec/changes/c1" "$R/openspec/changes/c2" "$R/openspec/changes/both"
write_wp_two() { # write_wp_two <卡> <依賴 1> <依賴 1 的 status> <依賴 2>：卡依賴兩者，兩者互不依賴
  cat > "$R/openspec/workplan.yaml" <<EOF
features:
  - name: g
    prs:
      - name: $2
        branch: feat/$2/m
        status: $3
        depends-on: []
      - name: $4
        branch: feat/$4/m
        status: pending
        depends-on: []
      - name: $1
        branch: feat/$1/m
        status: pending
        depends-on: [$2, $4]
EOF
}
refuse_both() { # refuse_both <depends-on 的順序>
  out="$(cd "$R" && opsx map-range both 2>"$FX/err")"; rc=$?
  [ "$rc" -ne 0 ] || fail "兩個依賴互相衝突要非零退出（$1）：$out"
  assert_eq "$out" "" "互相衝突時 stdout 要空（$1）"
  assert_eq "$(($(wc -l < "$FX/err")))" 1 "stderr 只有一行（$1）：$(cat "$FX/err")"
  assert_grep "feat/c1/m" "$FX/err"
  assert_grep "feat/c2/m" "$FX/err"
  assert_grep "shared.txt、共用.txt" "$FX/err"
  assert_grep "進 main" "$FX/err"
  assert_not_grep "c2only.txt" "$FX/err"
}
write_wp_two both c1 pending c2; refuse_both "c1, c2"
write_wp_two both c2 pending c1; refuse_both "c2, c1"
mkdir -p "$R/sub"
out="$(cd "$R/sub" && opsx map-range both 2>"$FX/err")"; rc=$?
[ "$rc" -ne 0 ] || fail "在子目錄跑也要拒絕：$out"

# 兩個依賴改不同的檔：照常印範圍
g switch -q main
g switch -q -c feat/c3/m
commit_file c3only.txt c3only
g push -q origin feat/c3/m
g switch -q -c feat/apart/m feat/c1/m
g merge -q --no-edit feat/c3/m
commit_file apart.txt apart
mkdir -p "$R/openspec/changes/c3" "$R/openspec/changes/apart"
write_wp_two apart c1 pending c3
out="$(cd "$R" && opsx map-range apart 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "兩個依賴改不同的檔：$(cat "$FX/err")"
assert_eq "$(cat "$FX/err")" "" "改不同的檔時 stderr 是空的"
assert_eq "$(files_in "$out")" "apart.txt" "改不同的檔時只剩自己的改動"

# 依賴跟 main 衝突、另一個依賴已含那版 main：x.txt 的衝突是 d1 對 main，不算兩個依賴互相衝突
g switch -q main
g switch -q -c feat/viamain/m feat/own2/m
g merge -q --no-edit feat/c3/m
mkdir -p "$R/openspec/changes/viamain"
for deps in "d1 c3" "c3 d1"; do
  write_wp_two viamain "${deps% *}" pending "${deps#* }"
  out="$(cd "$R" && opsx map-range viamain 2>"$FX/err")"; rc=$?
  assert_eq "$rc" 0 "只有 d1 跟 main 衝突（${deps}）：$(cat "$FX/err")"
  assert_eq "$(files_in "$out")" "own2.txt
x.txt" "衝突檔 x.txt 留在範圍（${deps}）"
done

# c1 已進 main：只剩 c2 一個未合依賴，同一行的衝突變成 c2 對 main
g switch -q main
g merge -q --no-edit feat/c1/m
g push -q origin main
g switch -q feat/both/m
g fetch -q origin
g merge -q --no-edit origin/main
write_wp_two both c1 merged c2
out="$(cd "$R" && opsx map-range both 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "c1 已進 main：$(cat "$FX/err")"
assert_eq "$(cat "$FX/err")" "" "c1 已進 main 時 stderr 是空的"
assert_eq "$(g -c core.quotePath=false diff --name-only "$out")" "shared.txt
共用.txt" "只剩手解過的衝突檔"

# --- 週分支 repo（map-range-weekly-branch specs/logic-map-diff-range）：基準是 opsx target-branch 的分支，不是 main ---
# origin 上的 2612W5 比 main 多了別人的 w.txt；wk 從 2612W5 分出加 wk.txt，沒有依賴、沒有 report.md
g switch -q main
g switch -q -c 2612W5
commit_file w.txt w
g push -q origin 2612W5
g switch -q -c feat/wk/m
commit_file wk.txt wk
g fetch -q origin
mkdir -p "$R/openspec/changes/wk" "$R/openspec/changes/wdep" "$R/openspec/changes/wown"
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: w
    prs:
      - name: wk
        branch: feat/wk/m
        status: pending
        depends-on: []
      - name: wdep
        branch: feat/wdep/m
        status: pending
        depends-on: []
      - name: wown
        branch: feat/wown/m
        status: pending
        depends-on: [wdep]
EOF
out="$(cd "$R" && opsx map-range wk 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "週分支、沒有依賴：$(cat "$FX/err")"
assert_eq "$out" "origin/2612W5...HEAD" "沒有依賴時範圍以週分支為基準"
[ "$out" != "origin/main...HEAD" ] || fail "有週分支時不退回 origin/main...HEAD"
assert_eq "$(files_in "$out")" "wk.txt" "週分支上別人的 w.txt 不算 wk 的"
# 有未合依賴：wdep 從 2612W5 分出加 wdep.txt；wown 從 wdep 分出加 wown.txt。
# 之後 2612W5 又多了 w2.txt，wown 照 apply 的規則 merge 了 origin/2612W5：基準要從週分支算，w2.txt 才不會算成 wown 的
g switch -q -c feat/wdep/m 2612W5
commit_file wdep.txt wdep
g push -q origin feat/wdep/m
g switch -q -c feat/wown/m
commit_file wown.txt wown
g switch -q 2612W5
commit_file w2.txt w2
g push -q origin 2612W5
g switch -q feat/wown/m
g fetch -q origin
g merge -q --no-edit origin/2612W5
out="$(cd "$R" && opsx map-range wown 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "週分支、有未合依賴：$(cat "$FX/err")"
case "$out" in *..HEAD) ;; *) fail "有未合依賴時範圍要是 <sha>..HEAD：$out" ;; esac
assert_eq "$(files_in "$out")" "wown.txt" "週分支的 w.txt、w2.txt 與依賴的 wdep.txt 都排除"
# MR 已開、目標 2612W4（比 remote 上最新的 2612W5 舊）。wk4 從 2612W4 分出加 wk4.txt；
# 之後 2612W4 多了 w4b.txt，wk4 merge 了它
g switch -q main
g switch -q -c 2612W4
commit_file w4.txt w4
g push -q origin 2612W4
old_w4="$(g rev-parse HEAD)"
g switch -q -c feat/wk4/m
commit_file wk4.txt wk4
g switch -q 2612W4
commit_file w4b.txt w4b
g push -q origin 2612W4
g switch -q feat/wk4/m
g merge -q --no-edit 2612W4
mkdir -p "$R/openspec/changes/wk4"
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: w
    prs:
      - name: wk4
        branch: feat/wk4/m
        status: pending
        depends-on: []
EOF
use_fakes glab
export OPSX_FAKE_LOG="$FX/glab.log" OPSX_TEST_GLAB_JSON="$FX/mr.json"
printf '{"state":"opened","target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
printf '# r\n\n## MR\nhttps://gitlab.example.com/acme/proj/-/merge_requests/7\n' > "$R/openspec/changes/wk4/report.md"
# 目標分支本機還沒有遠端 ref：map-range 先 fetch 那條，範圍才不會指到不存在的 ref
g update-ref -d refs/remotes/origin/2612W4
out="$(cd "$R" && opsx map-range wk4 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "MR 目標本機沒有 ref：$(cat "$FX/err")"
assert_eq "$out" "origin/2612W4...HEAD" "MR 的目標分支當基準，不取最新週分支"
assert_eq "$(files_in "$out")" "wk4.txt" "fetch 回來的週分支當基準，只剩 wk4.txt"
# 本機的 origin/2612W4 停在舊位置：map-range 每次都 fetch，W4 較新的 w4b.txt 不算 wk4 的
g update-ref refs/remotes/origin/2612W4 "$old_w4"
out="$(cd "$R" && opsx map-range wk4 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "本機目標 ref 舊了：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "wk4.txt" "目標分支在 remote 上新的 commit 不算 wk4 的"
# 目標分支本機有 ref、remote 上已經沒有：fetch 失敗就非零退出，不拿本機的舊 ref 算
printf '{"state":"opened","target_branch":"2612W3"}' > "$OPSX_TEST_GLAB_JSON"
g update-ref refs/remotes/origin/2612W3 "$old_w4"
out="$(cd "$R" && opsx map-range wk4 2>"$FX/err")"; rc=$?
[ "$rc" -ne 0 ] || fail "目標分支在 remote 上找不到要非零退出：$out"
assert_eq "$out" "" "fetch 目標分支失敗時 stdout 要空"
assert_grep "2612W3" "$FX/err"
first="$(head -n 1 "$FX/err")"
[[ $first == "opsx: map-range: fetch origin/2612W3 失敗"* ]] || fail "失敗原因要在 stderr 第一行（logic-map 只引第一行），第一行是 [$first]"
# 沒有 MR、找週分支的 fetch 失敗：map-range 非零退出，不照本機的週分支算（D14）
rm -f "$R/openspec/changes/wk4/report.md"
g remote set-url origin "$FX/no-such-origin.git"
out="$(cd "$R" && opsx map-range wk4 2>"$FX/err")"; rc=$?
[ "$rc" -ne 0 ] || fail "找週分支 fetch 失敗要非零退出：$out"
assert_eq "$out" "" "找週分支 fetch 失敗時 stdout 要空"
first="$(head -n 1 "$FX/err")"
[[ $first == "opsx: target-branch: "*"失敗"* ]] || fail "找週分支失敗的原因要在 stderr 第一行，第一行是 [$first]"
g remote set-url origin "$ORIGIN"
unset OPSX_FAKE_LOG OPSX_TEST_GLAB_JSON

# --- 多個 merge-base（map-range-duplicate-parent）：HEAD 跟 main、跟依賴分支有不只一個 merge-base 時全部納入基準 ---
# 驗收：openspec/changes/map-range-duplicate-parent/specs/logic-map-diff-range/spec.md
#   「依賴分支合過 main 後仍只含自己的改動」「merge-base 已是基準祖先時不重複合」「本分支自己的改動不因多個 merge-base 被排除」「HEAD 跟 main 有兩個 merge-base 時照樣排除依賴」
mb_setup() { # mb_setup <name>：bare origin + 工作 repo，main 有 base.txt，dep 從 main 分出加 dep.txt 並推上去
  ORIGIN="$FX/$1-origin.git"; git init -q --bare "$ORIGIN"
  R="$(mk_repo "$1" "$ORIGIN")"
  g branch -M main
  commit_file base.txt base
  g push -q origin main
  g switch -q -c feat/dep/m
  commit_file dep.txt dep
  g push -q origin feat/dep/m
  mkdir -p "$R/openspec/changes/own" "$R/openspec/changes/dep"
  cat > "$R/openspec/workplan.yaml" <<WP
features:
  - name: f
    prs:
      - name: dep
        branch: feat/dep/m
        status: pending
        depends-on: []
      - name: own
        branch: feat/own/m
        status: pending
        depends-on: [dep]
WP
}
parents_unique() { # parents_unique <commit>：沒有重複的 parent
  assert_eq "$(g rev-list --parents -n 1 "$1" | tr ' ' '\n' | tail -n +2 | wc -l | tr -d ' ')" "$(g rev-list --parents -n 1 "$1" | tr ' ' '\n' | tail -n +2 | sort -u | wc -l | tr -d ' ')" "基準 commit 的 parent 不重複"
}

# 情況一：本分支合過 dep 當時的 tip；main 前進、本分支合 main；dep 也合 main 再前進一步。HEAD 跟 dep 有兩個 merge-base（舊 dep tip、main tip）
mb_setup mb1
g switch -q -c feat/own/m
commit_file own.txt own
g switch -q main
commit_file m.txt m
g push -q origin main
g switch -q feat/own/m
g merge -q --no-edit main
g switch -q feat/dep/m
g merge -q --no-edit main
commit_file dep2.txt dep2
g push -q origin feat/dep/m
g switch -q feat/own/m
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "依賴合過 main 後 map-range own：$(cat "$FX/err")"
case "$out" in *..HEAD) ;; *) fail "範圍要是 <sha>..HEAD：$out" ;; esac
assert_eq "$(cat "$FX/err")" "" "合過 main 的依賴：stderr 是空的（沒有 duplicate parent）"
assert_eq "$(files_in "$out")" "own.txt" "依賴的 dep.txt、main 的 m.txt 都排除，只剩 own.txt"
parents_unique "${out%..HEAD}"

# 反例：本分支在合 main 之後又改了 dep.txt，這個改動是本分支自己的
commit_file dep.txt own-changed
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "本分支改了 dep.txt 後 map-range own：$(cat "$FX/err")"
assert_eq "$(files_in "$out")" "dep.txt
own.txt" "本分支自己的 dep.txt 改動留在範圍"

# 情況二：x 不是依賴；本分支合了 x 舊 tip 和 main，x 合 main、main 再用 merge commit 合進 x。HEAD 跟 main 有兩個 merge-base
mb_setup mb2
g switch -q main
g switch -q -c feat/x/m
commit_file x.txt x
g push -q origin feat/x/m
g switch -q feat/dep/m
g switch -q -c feat/own/m
commit_file own.txt own
g switch -q main
commit_file m.txt m
g push -q origin main
g switch -q feat/own/m
g merge -q --no-edit feat/x/m
g merge -q --no-edit main
g switch -q feat/x/m
g merge -q --no-edit main
commit_file x2.txt x2
g switch -q main
g merge -q --no-ff --no-edit feat/x/m
g push -q origin main
g switch -q feat/own/m
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "HEAD 跟 main 有兩個 merge-base 時 map-range own：$(cat "$FX/err")"
assert_eq "$(cat "$FX/err")" "" "HEAD 跟 main 有兩個 merge-base：stderr 是空的"
assert_eq "$(files_in "$out")" "own.txt" "x 與 main 的檔、依賴 dep.txt 都排除，只剩 own.txt"
parents_unique "${out%..HEAD}"

# 情況三：main 的額外 merge-base 相對基準一定有自己的改動，不能當成「兩個未合依賴互相衝突」的一邊。
# dep 與 x 都改 f.txt；本分支從 dep 分出，合 x 解衝突、合 main；x 合 main 後 main 再用 merge commit 合進 x。
# HEAD 跟 main 有兩個 merge-base（main 的 m.txt 那個、x 那個），誰先列看 commit 時間，兩種都跑
mb_crisscross() { # mb_crisscross <名稱> <main commit 的時間> <x commit 的時間>
  ORIGIN="$FX/$1-origin.git"; git init -q --bare "$ORIGIN"
  R="$(mk_repo "$1" "$ORIGIN")"
  g branch -M main
  commit_file base.txt base
  commit_file f.txt c0
  g push -q origin main
  g switch -q -c feat/dep/m
  commit_file f.txt dep
  g push -q origin feat/dep/m
  g switch -q main
  g switch -q -c feat/x/m
  GIT_COMMITTER_DATE="$3" commit_file f.txt x
  g push -q origin feat/x/m
  g switch -q main
  GIT_COMMITTER_DATE="$2" commit_file m.txt m
  g push -q origin main
  g switch -q feat/dep/m
  g switch -q -c feat/own/m
  commit_file own.txt own
  g merge -q --no-edit feat/x/m >/dev/null 2>&1
  printf 'resolved\n' > "$R/f.txt"; g add f.txt; g commit -q --no-edit
  g merge -q --no-edit main
  g switch -q feat/x/m
  g merge -q --no-edit main
  commit_file x2.txt x2
  g switch -q main
  g merge -q --no-ff --no-edit feat/x/m
  g push -q origin main
  g switch -q feat/own/m
  mkdir -p "$R/openspec/changes/own" "$R/openspec/changes/dep"
  cat > "$R/openspec/workplan.yaml" <<WP
features:
  - name: f
    prs:
      - name: dep
        branch: feat/dep/m
        status: pending
        depends-on: []
      - name: own
        branch: feat/own/m
        status: pending
        depends-on: [dep]
WP
  assert_eq "$(g merge-base --all HEAD origin/main | wc -l | tr -d ' ')" 2 "$1：HEAD 跟 main 有兩個 merge-base"
  out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
  assert_eq "$rc" 0 "$1：main 有兩個 merge-base 且跟依賴改同一檔：$(cat "$FX/err")"
  assert_eq "$(cat "$FX/err")" "" "$1：stderr 是空的"
  assert_eq "$(files_in "$out")" "f.txt
own.txt" "$1：解過衝突的 f.txt 與自己的 own.txt 在範圍內"
  parents_unique "${out%..HEAD}"
}
mb_crisscross mb3a "2026-01-01T00:00:00" "2026-01-02T00:00:00"
mb_crisscross mb3b "2026-01-02T00:00:00" "2026-01-01T00:00:00"

# 情況四：HEAD 跟同一條依賴有兩個互相獨立的 merge-base（本分支與 dep 各自合過同一條不是 main 祖先的分支 w），
# 兩個同屬 dep，不能當成兩個依賴互相比對而報「dep 與 dep 互相衝突」。dep 與 w 都改 f.txt
mb_setup mb4
g switch -q main
commit_file f.txt c0
g push -q origin main
g switch -q feat/dep/m
g merge -q --no-edit main
commit_file f.txt dep
g push -q origin feat/dep/m
g switch -q main
g switch -q -c feat/w/m
commit_file f.txt w
g push -q origin feat/w/m
g switch -q feat/dep/m
g switch -q -c feat/own/m
commit_file own.txt own
g merge -q --no-edit feat/w/m >/dev/null 2>&1
printf 'resolved\n' > "$R/f.txt"; g add f.txt; g commit -q --no-edit
g switch -q feat/dep/m
g merge -q --no-edit feat/w/m >/dev/null 2>&1
printf 'resolved\n' > "$R/f.txt"; g add f.txt; g commit -q --no-edit
commit_file dep2.txt dep2
g push -q origin feat/dep/m
g switch -q feat/own/m
assert_eq "$(g merge-base --all HEAD origin/feat/dep/m | wc -l | tr -d ' ')" 2 "mb4：HEAD 跟 dep 有兩個 merge-base"
out="$(cd "$R" && opsx map-range own 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "同一條依賴有兩個 merge-base 且改同一檔：$(cat "$FX/err")"
assert_eq "$(cat "$FX/err")" "" "mb4：stderr 是空的"
assert_eq "$(files_in "$out")" "f.txt
own.txt" "mb4：解過衝突的 f.txt 與自己的 own.txt 在範圍內"

# --- --base（review-base-side-range specs/logic-map-diff-range）：只印範圍起點的 commit，base 側內容跟 diff 同一份 ---
# 驗收：openspec/changes/review-base-side-range/specs/logic-map-diff-range/spec.md
#   「--base 印的基準跟範圍起點同一份內容」（沒有 depends-on、depends-on 還沒合的 dep、main 往前走）「--base 失敗時不印基準」
# 不比 sha 字串：合成基準每次重算的 sha 不同，只比 git show 讀到的內容和 diff 的檔案清單
base_setup() { # base_setup <名稱> <本分支從哪裡分出>：main 有 base.txt（a），dep 從 main 分出加 dep.txt，own 加 own.txt；workplan 的 depends-on 由 base_wp 寫
  ORIGIN="$FX/$1-origin.git"; git init -q --bare "$ORIGIN"
  R="$(mk_repo "$1" "$ORIGIN")"
  g branch -M main
  commit_file base.txt a
  g push -q origin main
  g switch -q -c feat/dep/m
  commit_file dep.txt dep
  g push -q origin feat/dep/m
  g switch -q -c feat/own/m "$2"
  commit_file own.txt own
  g fetch -q origin
  mkdir -p "$R/openspec/changes/own" "$R/openspec/changes/dep"
}
base_wp() { # base_wp <own 的 depends-on>
  cat > "$R/openspec/workplan.yaml" <<WP
features:
  - name: f
    prs:
      - name: dep
        branch: feat/dep/m
        status: pending
        depends-on: []
      - name: own
        branch: feat/own/m
        status: pending
        depends-on: [$1]
WP
}
check_base() { # check_base <情況> <查看的檔> <內容>
  local b
  b="$(cd "$R" && opsx map-range own --base 2>"$FX/err")"; rc=$?
  assert_eq "$rc" 0 "$1：map-range own --base：$(cat "$FX/err")"
  assert_eq "$(printf '%s\n' "$b" | wc -l | tr -d ' ')" 1 "$1：stdout 只有一行"
  assert_eq "$(files_in "$b..HEAD")" "own.txt" "$1：基準到 HEAD 只有 own.txt"
  assert_eq "$(g show "$b:$2")" "$3" "$1：基準裡的 $2"
  assert_eq "$(files_in "$b..HEAD")" "$(files_in "$(cd "$R" && opsx map-range own)")" "$1：跟不帶旗標的範圍算出同一份檔案清單"
}
# 沒有 depends-on
base_setup bs1 main
base_wp ""
assert_eq "$(cd "$R" && opsx map-range own)" "origin/main...HEAD" "沒有 depends-on 時不帶旗標的輸出不變"
check_base "沒有 depends-on" base.txt a
# 沒有未合依賴時 tips、mbs 是空陣列：macOS 內建 bash 3.2 配 set -u 也不能中止（review-base-side-range R1.1）
if [ -x /bin/bash ]; then
  b="$(cd "$R" && /bin/bash "$OPSX_ROOT/bin/opsx" map-range own --base 2>"$FX/err")"; rc=$?
  assert_eq "$rc" 0 "/bin/bash 跑 --base（沒有 depends-on）：$(cat "$FX/err")"
  assert_eq "$(printf '%s\n' "$b" | wc -l | tr -d ' ')" 1 "/bin/bash 跑 --base：stdout 只有一行"
  assert_eq "$(files_in "$b..HEAD")" "own.txt" "/bin/bash 跑 --base：基準到 HEAD 只有 own.txt"
fi
# depends-on 還沒合的 dep：本分支從 dep 分出，基準裡要有 dep 的檔
base_setup bs2 feat/dep/m
base_wp dep
check_base "depends-on 還沒合的 dep" dep.txt dep
# 邊界：沒有 depends-on，本分支分出後 main 把 base.txt 改成 a2：基準是分支點的內容
base_setup bs3 main
base_wp ""
g switch -q main
commit_file base.txt a2
g push -q origin main
g switch -q feat/own/m
check_base "main 往前走" base.txt a
assert_eq "$(g show origin/main:base.txt)" "a2" "main 確實往前走了（不是 main 的內容）"
# 沒有 depends-on、HEAD 跟 main 有兩個 merge-base（review-base-side-range R1.2）：本分支合了同事分支 x 與 main，x 合 main 後 main 再用 merge commit 合進 x
base_setup bs5 main
base_wp ""
g switch -q main
g switch -q -c feat/x/m
commit_file x.txt x
g push -q origin feat/x/m
g switch -q main
commit_file m.txt m
g push -q origin main
g switch -q feat/own/m
g merge -q --no-edit feat/x/m
g merge -q --no-edit main
g switch -q feat/x/m
g merge -q --no-edit main
commit_file x2.txt x2
g switch -q main
g merge -q --no-ff --no-edit feat/x/m
g push -q origin main
g switch -q feat/own/m
assert_eq "$(g merge-base --all HEAD origin/main | wc -l | tr -d ' ')" 2 "多個共同祖先：HEAD 跟 main 有兩個 merge-base"
b="$(cd "$R" && opsx map-range own --base 2>"$FX/err")"; rc=$?
assert_eq "$rc" 0 "多個共同祖先：map-range own --base：$(cat "$FX/err")"
assert_eq "$(printf '%s\n' "$b" | wc -l | tr -d ' ')" 1 "多個共同祖先：stdout 只有一行"
assert_eq "$(files_in "$b..HEAD")" "own.txt" "多個共同祖先：x 與 main 的檔都在基準裡，基準到 HEAD 只有 own.txt"
# 反例：dep 分支在 remote 上找不到：非零退出、stdout 空
base_setup bs4 feat/dep/m
base_wp dep
git -C "$R" push -q origin --delete feat/dep/m
g fetch -q --prune origin
out="$(cd "$R" && opsx map-range own --base 2>"$FX/err")"; rc=$?
[ "$rc" -ne 0 ] || fail "--base 在依賴分支找不到時要非零退出：$out"
assert_eq "$out" "" "--base 失敗時 stdout 要空"
assert_grep "找不到" "$FX/err"

# --- 用法錯：沒給 slug ---
out="$(cd "$R" && opsx map-range 2>&1 >/dev/null)"; rc=$?
[ "$rc" -ne 0 ] || fail "沒給 slug 要非零退出"
