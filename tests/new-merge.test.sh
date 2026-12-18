#!/usr/bin/env bash
# opsx new 不自動併卡：提到同一個檔案、還沒開發的卡列在新卡的 ## 候選，一行一張。
# 驗收：specs/card-folding「開卡列出候選不自動併」；card-auto-merge「opsx new 沒有 --dup-of」。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes date herdr
export OPSX_FAKE_LOG="$FX/herdr.log"
export OPSX_TEST_NOW="2026-11-11 10:40"
cd "$FX"

E="$(mk_opsx_repo e)"
C="$E/openspec/changes"
mkdir -p "$E/bin" "$E/.claude/worktrees"
printf 'x\n' > "$E/bin/x.sh"; printf 'y\n' > "$E/bin/y.sh"
git -C "$E" branch -M main
git -C "$E" worktree add -q -b fix/foo/mikaela "$E/.claude/worktrees/foo" || fail "worktree foo 建不起來"
W="$(cd "$E/.claude/worktrees/foo" && pwd -P)"
ER="$(cd "$E" && pwd -P)"
OUT="$FX/out"; ERR="$FX/err"

reset() { rm -rf "$C"/* "$OPSX_FAKE_LOG" "$E/openspec/workplan.yaml"; }
card() { # card <slug> <證據> [frontmatter 行…]：只有 inbox.md 的卡
  local s="$1" d="$C/$1" ev="$2"; shift 2
  mkdir -p "$d"; printf 'schema: opsx\n' > "$d/.openspec.yaml"
  { printf -- '---\ntype: 功能\nsource: me\nfound: 2026-11-10\nrelated:\nkind_of_work: planned\n'; [ $# -eq 0 ] || printf '%s\n' "$@"; printf -- '---\n\n## 一句話\n\n%s\n\n## 證據\n\n%s\n' "$s" "$ev"; } > "$d/inbox.md"
}
new() { (cd "$E" && opsx new --name y "$@") > "$OUT" 2> "$ERR"; assert_eq "$?" 0 "opsx new：$(cat "$ERR")"; }
listed() { awk '/^## 候選$/{f=1;next} /^## /{f=0} f && NF' "$C/$(cat "$OUT")/inbox.md"; }
keep() { cp "$C/$1/inbox.md" "$FX/keep.md"; }
kept() { cmp -s "$C/$1/inbox.md" "$FX/keep.md" || fail "$1/inbox.md 不該變：$(cat "$C/$1/inbox.md")"; }
branch_commit() { # branch_commit <branch>：在那條分支上多一個自己的 commit，不動工作目錄
  local c; c="$(git -C "$E" commit-tree -p main -m own "$(git -C "$E" rev-parse 'main^{tree}')")"
  git -C "$E" update-ref "refs/heads/$1" "$c"
}

# --- 有共用檔案就列候選 ---
reset; card x '`bin/x.sh` 的檢查'; keep x
new --type bug --repo "$E" -- "bin/x.sh:12 漏擋"
assert_eq "$(cat "$OUT")" y "stdout 只印新卡的名字"
assert_eq "$(listed)" "- x：bin/x.sh"
kept x; assert_no_file "$C/x/decisions.tsv"
assert_no_file "$OPSX_FAKE_LOG"
assert_eq "$(tail -3 "$C/y/inbox.md" | grep -c '^## 證據$')" 1 "證據段留在最後"

# --- 不該列的不列 ---
reset; card x 'bin/y.sh'
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "" "只提到 bin/y.sh"
assert_not_grep '^## 候選' "$C/y/inbox.md"
reset; card x 'bin/x.sh'; branch_commit feat/x/mikaela
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "" "分支已有自己的 commit"
git -C "$E" update-ref -d refs/heads/feat/x/mikaela
reset; card x 'bin/x.sh'; branch_commit feat/x--s1/mikaela
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "" "子 change 的分支有 commit 也是開發中"
git -C "$E" update-ref -d refs/heads/feat/x--s1/mikaela
reset; card x 'bin/x.sh'
printf 'features:\n  - name: fx\n    status: active\n    prs:\n      - name: x\n        branch: feat/x/t\n        status: merged\n        changes:\n          - name: x\n            status: done\n' > "$E/openspec/workplan.yaml"
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "" "已合併"
reset; card x 'bin/x.sh'; mkdir -p "$C/archive"; mv "$C/x" "$C/archive/2026-11-10-x"
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "" "已封存"
reset; card x 'bin/nope.sh bin'
new --type bug --repo "$E" -- "bin/nope.sh 錯"; assert_eq "$(listed)" "" "不存在的路徑不算"
reset; card x 'bin/x.sh' 'split_into: [x-a, x-b]'
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "" "已拆的卡收不了併入"

# --- 未開發看 commit，不看有沒有 tasks.md；分支開了但只有 main 的 commit 也是未開發 ---
reset; card x 'bin/x.sh'; printf -- '- [ ] 1.1 a\n' > "$C/x/tasks.md"; git -C "$E" branch feat/x/mikaela main
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "- x：bin/x.sh"
git -C "$E" branch -q -D feat/x/mikaela

# --- workplan 記的分支名跟卡名不同也認 ---
reset; card x 'bin/x.sh'; branch_commit odd/name
printf 'features:\n  - name: fx\n    status: active\n    prs:\n      - name: x\n        branch: odd/name\n        status: pending\n        changes:\n          - name: x\n            status: pending\n' > "$E/openspec/workplan.yaml"
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "" "workplan 的分支有 commit"
git -C "$E" update-ref -d refs/heads/odd/name

# --- 類型與等級不影響列不列 ---
for t in 功能 想法 技術債 待定; do
  reset; card x 'bin/x.sh'; new --type "$t" --repo "$E" -- "bin/x.sh $t"; assert_eq "$(listed)" "- x：bin/x.sh" "$t"
done
reset; card x 'bin/x.sh'
new --type bug --kind-of-work incident --impact security --evidence "bin/x.sh" --repo "$E" -- 出事; assert_eq "$(listed)" "- x：bin/x.sh" incident

# --- 共同檔案多的排前面，平手照卡名 ---
reset; card b 'bin/x.sh'; card a 'bin/x.sh'; card c 'bin/y.sh bin/x.sh:3'
new --type bug --repo "$E" -- "bin/x.sh bin/y.sh 都錯"
assert_eq "$(listed)" "$(printf -- '- c：bin/x.sh、bin/y.sh\n- a：bin/x.sh\n- b：bin/x.sh')"

# --- 檔案怎麼認：絕對路徑、worktree 底下的路徑、frontmatter evidence、併入段 ---
reset; card x 'bin/x.sh'
new --type bug --evidence "$ER/bin/x.sh:5 紅" --repo "$E" -- 一句話沒路徑; assert_eq "$(listed)" "- x：bin/x.sh"
reset; card x "$W/bin/x.sh:2"
new --type bug --repo "$E" -- "見 bin/x.sh:99）"; assert_eq "$(listed)" "- x：bin/x.sh"
reset; card x 沒有路徑 'evidence: bin/x.sh:7 紅'
new --type bug --repo "$E" -- "bin/x.sh 錯"; assert_eq "$(listed)" "- x：bin/x.sh"
reset; card x 沒有路徑
printf '\n## 併入：2026-11-10T09:00:00+08:00 agent:bar\n\n- id: old\n- kind_of_work: planned\n- type: bug\n\nbin/y.sh 錯\n' >> "$C/x/inbox.md"
new --type bug --repo "$E" -- "bin/y.sh 又錯"; assert_eq "$(listed)" "- x：bin/y.sh"
reset; card x 'bin/x.sh'; mkdir -p "$FX/bin"; printf 'o\n' > "$FX/bin/x.sh"
new --type bug --repo "$E" -- "$FX/bin/x.sh 錯"; assert_eq "$(listed)" "" "repo 外的絕對路徑不算"

# --- 一張卡讀不了不能讓新卡開不成：跳過並警告 ---
reset; card x 'bin/x.sh'; card bad 'bin/x.sh'; printf '\xff\xfe\n' >> "$C/bad/inbox.md"
new --type bug --repo "$E" -- "bin/x.sh 有壞卡"; assert_eq "$(listed)" "- x：bin/x.sh"; assert_grep 'bad' "$ERR"

# --- 沒有自己的卡的 agent 一樣列 ---
reset; card x 'bin/x.sh'; keep x
(cd "$W" && opsx new --name agent-card --kind-of-work planned --repo "$E" -- "bin/x.sh 漏擋") > "$OUT" 2> "$ERR"; assert_eq "$?" 0 "$(cat "$ERR")"
assert_eq "$(cat "$OUT")" agent-card; assert_eq "$(listed)" "- x：bin/x.sh"; kept x

# --- 不給 repo 進待分類，沒有候選段 ---
reset; card x 'bin/x.sh'
(cd "$FX" && opsx new --name unfiled-one --type bug -- "bin/x.sh 錯") > "$OUT" 2> "$ERR"
assert_not_grep '^## 候選' "$OPSX_STATE_DIR/unfiled/unfiled-one.md"

# --- opsx new 沒有 --dup-of ---
reset; card x 'bin/x.sh'
assert_rc 2 opsx new --dup-of x --repo "$E" -- y
assert_eq "$(find "$C" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" 1 "沒有新殼"
echo ok
