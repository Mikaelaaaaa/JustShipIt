#!/usr/bin/env bash
# opsx overlap <slug> [--repo <top>]：唯讀，卡會動到的檔案加分支已改的檔案，跟分支點之後合進本機 <remote>/main 的 commit 比交集。
# 驗收：openspec/changes/propose-done-to-queue/subs/dedup-merged-scope/specs/merged-overlap-check/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
T="$(printf '\t')"

# repo <name>：main 上有 base commit（11-01），卡 c 的 created 是 11-05，openspec/ 不進 git
repo() {
  local r; r="$(mk_repo "$1")"
  mkdir -p "$r/skills/pr" "$r/tests" "$r/bin/lib" "$r/hooks" "$r/openspec/changes/c"
  : > "$r/skills/pr/SKILL.md"; : > "$r/tests/x.test.sh"; : > "$r/bin/lib/a.sh"; : > "$r/bin/lib/b.sh"; : > "$r/hooks/a.sh"
  printf 'openspec/\n' >> "$r/.git/info/exclude"
  git -C "$r" add skills tests bin hooks
  GIT_COMMITTER_DATE="2026-11-01T10:00:00+08:00" git -C "$r" commit -q --date "2026-11-01T10:00:00+08:00" -m base
  printf 'schema: opsx\ncreated: 2026-11-05\n' > "$r/openspec/changes/c/.openspec.yaml"
  printf -- '---\ntype: bug\n---\n\n## 一句話\n\nc\n' > "$r/openspec/changes/c/inbox.md"
  printf '%s' "$r"
}
# workplan <repo>：卡 c 的 PR 分支是 feat/c/m
workplan() {
  printf 'features:\n  - name: c\n    prs:\n      - name: c\n        branch: feat/c/m\n        status: pending\n        depends-on: []\n        changes:\n          - name: c\n            status: pending\n' > "$1/openspec/workplan.yaml"
}
# main_commit <repo> <日期> <標題> <檔案…>：在 main 上改檔、commit，origin/main 跟上
main_commit() {
  local r="$1" when="$2" msg="$3" f; shift 3
  git -C "$r" checkout -q main 2>/dev/null || git -C "$r" checkout -q master
  for f in "$@"; do printf '%s\n' "$msg" >> "$r/$f"; done
  git -C "$r" add -- "$@"
  GIT_COMMITTER_DATE="$when" git -C "$r" commit -q --date "$when" -m "$msg"
  git -C "$r" update-ref refs/remotes/origin/main HEAD
}

# --- Examples 一般場景：交集就印一行，含 m1 與共同檔案 ---
R="$(repo g1)"; workplan "$R"
printf -- '- [ ] 1.1 改 skills/pr/SKILL.md\n' > "$R/openspec/changes/c/tasks.md"
git -C "$R" branch feat/c/m
main_commit "$R" "2026-11-10T10:00:00+08:00" m1 skills/pr/SKILL.md tests/x.test.sh
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "g1: $(cat "$FX/err")"
sha="$(git -C "$R" log -1 --format=%h origin/main)"
assert_eq "$out" "${sha}${T}m1${T}skills/pr/SKILL.md" "交集印 commit、標題、共同檔案"

# --- Examples 一般場景：沒有交集不印、退出 0 ---
R="$(repo g2)"; workplan "$R"
printf -- '- [ ] 1.1 改 bin/lib/a.sh\n' > "$R/openspec/changes/c/tasks.md"
git -C "$R" branch feat/c/m
main_commit "$R" "2026-11-10T10:00:00+08:00" m1 bin/lib/b.sh
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "g2: $(cat "$FX/err")"
assert_eq "$out" "" "沒有交集不印"

# --- 邊界：tasks.md 沒寫檔案，分支改了 skills/pr/SKILL.md，分支 diff 也算 ---
R="$(repo e1)"; workplan "$R"
printf -- '- [ ] 1.1 改說明\n' > "$R/openspec/changes/c/tasks.md"
git -C "$R" checkout -q -b feat/c/m
printf 'mine\n' >> "$R/skills/pr/SKILL.md"; git -C "$R" commit -q -am mine
main_commit "$R" "2026-11-10T10:00:00+08:00" m1 skills/pr/SKILL.md
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "e1: $(cat "$FX/err")"
case "$out" in *"${T}m1${T}skills/pr/SKILL.md") ;; *) fail "分支 diff 要算：[$out]" ;; esac

# --- 邊界：沒有 tasks.md、沒有分支，inbox 寫了 hooks/a.sh：用 inbox 路徑、從 created 日期起算 ---
R="$(repo e2)"
printf -- '---\ntype: bug\n---\n\n## 一句話\n\nhooks/a.sh:12 會重送\n' > "$R/openspec/changes/c/inbox.md"
main_commit "$R" "2026-11-03T10:00:00+08:00" before hooks/a.sh
main_commit "$R" "2026-11-10T10:00:00+08:00" m1 hooks/a.sh
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "e2: $(cat "$FX/err")"
case "$out" in *"${T}m1${T}hooks/a.sh") ;; *) fail "沒有 tasks.md 用 inbox 路徑：[$out]" ;; esac
assert_eq "$(printf '%s\n' "$out" | grep -c before)" 0 "created 之前的 commit 不算：[$out]"

# --- 邊界：inbox 只寫目錄 hooks/：沒有可比的檔案，stderr 說明，不印、退出 0 ---
R="$(repo e3)"
printf -- '---\ntype: bug\n---\n\n## 一句話\n\nhooks/ 底下會重送\n' > "$R/openspec/changes/c/inbox.md"
main_commit "$R" "2026-11-10T10:00:00+08:00" m1 hooks/a.sh
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "e3: $(cat "$FX/err")"
assert_eq "$out" "" "目錄不算檔案"
assert_grep "沒有可比的檔案" "$FX/err"

# --- 邊界：檔名含中文，分支跟 main 都改了 docs/說明.md：照樣命中，印原本的檔名不是八進位跳脫 ---
R="$(repo zh)"; workplan "$R"
mkdir -p "$R/docs"; : > "$R/docs/說明.md"; git -C "$R" add docs; git -C "$R" commit -q -m docs
printf -- '- [ ] 1.1 改說明\n' > "$R/openspec/changes/c/tasks.md"
git -C "$R" checkout -q -b feat/c/m
printf 'mine\n' >> "$R/docs/說明.md"; git -C "$R" commit -q -am mine
main_commit "$R" "2026-11-10T10:00:00+08:00" m1 docs/說明.md
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "zh: $(cat "$FX/err")"
case "$out" in *"${T}m1${T}docs/說明.md") ;; *) fail "中文檔名要命中、印原檔名：[$out]" ;; esac

# --- 分支點之前的 commit 不算 ---
R="$(repo b1)"; workplan "$R"
printf -- '- [ ] 1.1 改 skills/pr/SKILL.md\n' > "$R/openspec/changes/c/tasks.md"
main_commit "$R" "2026-11-10T10:00:00+08:00" early skills/pr/SKILL.md
git -C "$R" branch feat/c/m
main_commit "$R" "2026-11-11T10:00:00+08:00" later bin/lib/b.sh
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "b1: $(cat "$FX/err")"
assert_eq "$out" "" "分支點之前的 commit 不算"

# --- merge commit 照它對第一個 parent 的差異算一筆 ---
R="$(repo mg)"; workplan "$R"
printf -- '- [ ] 1.1 改 skills/pr/SKILL.md\n' > "$R/openspec/changes/c/tasks.md"
git -C "$R" branch feat/c/m
git -C "$R" checkout -q -b other
printf 'o\n' >> "$R/skills/pr/SKILL.md"; git -C "$R" commit -q -am "side work"
git -C "$R" checkout -q main 2>/dev/null || git -C "$R" checkout -q master
git -C "$R" merge -q --no-ff -m "merge other (#9)" other
git -C "$R" update-ref refs/remotes/origin/main HEAD
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "mg: $(cat "$FX/err")"
case "$out" in *"${T}merge other (#9)${T}skills/pr/SKILL.md") ;; *) fail "merge commit 算一筆：[$out]" ;; esac
assert_eq "$(printf '%s\n' "$out" | grep -c 'side work')" 0 "merge 進來的側枝 commit 不另列：[$out]"

# --- 依賴自己合進 main 的 commit 不列：GitHub squash 的 (#N) 對到依賴卡 report.md 的 PR、GitLab 的 Merge branch '<依賴分支>' ---
RMG="$R"
R="$(repo dp)"
printf 'features:\n  - name: c\n    prs:\n      - name: d\n        branch: feat/d/m\n        status: merged\n        changes:\n          - name: d\n            status: done\n      - name: e\n        branch: feat/e/m\n        status: merged\n        changes:\n          - name: e\n            status: done\n      - name: c\n        branch: feat/c/m\n        status: pending\n        depends-on: [d, e]\n        changes:\n          - name: c\n            status: pending\n' > "$R/openspec/workplan.yaml"
mkdir -p "$R/openspec/changes/archive/2026-11-08-d"
printf '# report\n\n## MR\nhttps://github.com/o/r/pull/12 · opened 2026-11-07\n' > "$R/openspec/changes/archive/2026-11-08-d/report.md"
printf -- '- [ ] 1.1 改 skills/pr/SKILL.md\n' > "$R/openspec/changes/c/tasks.md"
git -C "$R" branch feat/c/m
main_commit "$R" "2026-11-08T10:00:00+08:00" "feat: d 的功能 (#12)" skills/pr/SKILL.md
main_commit "$R" "2026-11-09T10:00:00+08:00" "Merge branch 'feat/e/m' into 'main'" skills/pr/SKILL.md
main_commit "$R" "2026-11-10T10:00:00+08:00" "fix: 別人修的 (#13)" skills/pr/SKILL.md
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"; assert_eq "$?" 0 "dp: $(cat "$FX/err")"
assert_eq "$(printf '%s\n' "$out" | grep -c .)" 1 "只剩不是依賴的那筆：[$out]"
case "$out" in *"${T}fix: 別人修的 (#13)${T}skills/pr/SKILL.md") ;; *) fail "不是依賴的 commit 照列：[$out]" ;; esac
# 反例：PR 編號只是前綴相同（#120）不算依賴
main_commit "$R" "2026-11-11T10:00:00+08:00" "feat: 另一張 (#120)" skills/pr/SKILL.md
out="$(opsx overlap c --repo "$R" 2>"$FX/err")"
case "$out" in *"(#120)"*) ;; *) fail "#120 不是依賴的 #12：[$out]" ;; esac
R="$RMG"

# --- 唯讀：卡的檔案與 git ref 都不變 ---
ls -lR "$R/openspec" > "$FX/before"; git -C "$R" for-each-ref > "$FX/refs.before"
opsx overlap c --repo "$R" >/dev/null 2>&1
ls -lR "$R/openspec" > "$FX/after"; git -C "$R" for-each-ref > "$FX/refs.after"
cmp -s "$FX/before" "$FX/after" || fail "overlap 不能改卡的檔案"
cmp -s "$FX/refs.before" "$FX/refs.after" || fail "overlap 不能改 ref"

# --- 不給 --repo：用 cwd 的 repo ---
out="$(cd "$R" && opsx overlap c 2>&1)"; assert_eq "$?" 0 "cwd: $out"
case "$out" in *"merge other (#9)"*) ;; *) fail "不給 --repo 讀 cwd 的 repo：[$out]" ;; esac

# --- 沒有這張卡：退出非 0，stderr 含卡名 ---
out="$(opsx overlap nope --repo "$R" 2>&1 >/dev/null)"; rc=$?
[ "$rc" -ne 0 ] || fail "沒有這張卡要退出非 0"
case "$out" in *nope*) ;; *) fail "stderr 要含卡名：$out" ;; esac

# --- 沒有 origin/main：退出非 0，stderr 點名 ref ---
R="$(repo nr)"; printf -- '- [ ] 1.1 改 skills/pr/SKILL.md\n' > "$R/openspec/changes/c/tasks.md"
out="$(opsx overlap c --repo "$R" 2>&1 >/dev/null)"; rc=$?
[ "$rc" -ne 0 ] || fail "沒有 origin/main 要退出非 0"
case "$out" in *origin/main*) ;; *) fail "stderr 要點名 origin/main：$out" ;; esac
echo "overlap ok"
