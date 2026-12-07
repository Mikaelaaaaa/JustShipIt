#!/usr/bin/env bash
# opsx map-range <slug>：產表範圍排除 workplan 裡還沒合的依賴分支（遞移）；沒有未合依賴時照舊 <remote>/main...HEAD；
# 合成有衝突或依賴分支在 remote 上找不到時非零退出、stdout 空。
# 驗收：openspec/changes/logic-map-findings-format/subs/map-diff-range/specs/logic-map-diff-range/spec.md
#   「有未合依賴時只含自己的改動」「沒有未合依賴時範圍照舊」「遞移依賴也排除」「依賴分支外的改動不被排除」「合成失敗不退回」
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

# --- 有 gitlab remote 時用 gitlab（pr step 1 的主要 remote 規則）---
g remote add gitlab "$ORIGIN"
g fetch -q gitlab
write_wp "" pending ""
assert_eq "$(cd "$R" && opsx map-range own)" "gitlab/main...HEAD" "有 gitlab remote 時用 gitlab"
g remote remove gitlab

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

# 情況二：兩個未合依賴改同一行，合成有衝突。own 分別 merge 了兩支改同一行的分支，衝突在 own 上手解過
g switch -q main
g switch -q -c feat/c1/m
commit_file shared.txt c1
g push -q origin feat/c1/m
g switch -q main
g switch -q -c feat/c2/m
commit_file shared.txt c2
g push -q origin feat/c2/m
g switch -q -c feat/both/m feat/c1/m
g merge -q --no-edit feat/c2/m >/dev/null 2>&1
printf 'resolved\n' > "$R/shared.txt"; g add shared.txt; g commit -q --no-edit
g fetch -q origin
mkdir -p "$R/openspec/changes/c1" "$R/openspec/changes/c2" "$R/openspec/changes/both"
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: g
    prs:
      - name: c1
        branch: feat/c1/m
        status: pending
        depends-on: []
      - name: c2
        branch: feat/c2/m
        status: pending
        depends-on: []
      - name: both
        branch: feat/both/m
        status: pending
        depends-on: [c1, c2]
EOF
out="$(cd "$R" && opsx map-range both 2>"$FX/err")"; rc=$?
[ "$rc" -ne 0 ] || fail "合成有衝突要非零退出"
assert_eq "$out" "" "衝突時 stdout 要空"
assert_grep "衝突" "$FX/err"

# --- 用法錯：沒給 slug ---
out="$(cd "$R" && opsx map-range 2>&1 >/dev/null)"; rc=$?
[ "$rc" -ne 0 ] || fail "沒給 slug 要非零退出"
