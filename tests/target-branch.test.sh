#!/usr/bin/env bash
# opsx target-branch <slug>：卡的目標分支依序取 MR 的目標、remote 上最新的 YYMMW[1-5] 週分支、main；forge 查不到就往下找，不失敗。
# 驗收：openspec/changes/map-range-weekly-branch/specs/card-target-branch/spec.md
#   「依情況取目標分支」（一般與邊界兩表每一列）「forge 查不到時往下找」「forge CLI 不在時往下找」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes glab gh
export OPSX_FAKE_LOG="$FX/forge.log"; : > "$OPSX_FAKE_LOG"
export OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_TEST_GH_JSON="$FX/pr.json"

# 一個 bare repo 當 origin，上面有 main。週分支從另一個 clone 推上去，本機沒有它們的 origin/* ref；target-branch 用 ls-remote 直接問 origin，不寫本機 ref（D15）
ORIGIN="$FX/origin.git"; git init -q --bare "$ORIGIN"; git -C "$ORIGIN" symbolic-ref HEAD refs/heads/main
R="$(mk_repo work "$ORIGIN")"
g() { git -C "$R" "$@"; }
g branch -M main
g push -q origin main
OTHER="$FX/other"; git clone -q --no-checkout "$ORIGIN" "$OTHER"
C="$R/openspec/changes/own"; mkdir -p "$C"

# set_weekly <分支…>：origin 上 main 以外的分支換成這幾條（從另一個 clone 推），本機只把消失的 ref 清掉
set_weekly() {
  local b
  for b in $(git -C "$OTHER" ls-remote --heads origin | awk '{ sub("refs/heads/", "", $2); print $2 }'); do
    [ "$b" = main ] || git -C "$OTHER" push -q origin --delete "$b"
  done
  g fetch -q --prune origin
  for b in "$@"; do git -C "$OTHER" push -q origin "refs/remotes/origin/main:refs/heads/$b"; done
}
report_with() { printf '# r\n\n## MR\n%s\n' "$1" > "$C/report.md"; }
GL_URL="https://gitlab.example.com/acme/proj/-/merge_requests/431"
GH_URL="https://github.com/acme/proj/pull/12"
run() { (cd "$R" && opsx target-branch own --repo "$R" 2>"$FX/err"); }

# --- 一般場景 ---
# MR 已開，目標 2612W4；origin 有 2612W4、2612W5：MR 的目標比最新週分支舊，MR 那一層壞掉時這列會紅
set_weekly 2612W4 2612W5
report_with "$GL_URL"
printf '{"state":"opened","target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$rc" 0 "MR 目標 2612W4：$(cat "$FX/err")"
assert_eq "$out" 2612W4 "MR 已開時印它的目標分支，不取最新週分支"
assert_eq "$(cat "$FX/err")" "" "MR 查得到時 stderr 是空的"
assert_grep '^mr view 431 -R gitlab.example.com/acme/proj -F json$' "$OPSX_FAKE_LOG"

# MR 已合併或關閉、目標 2612W4；origin 有 2612W4、2612W5：不再合進任何分支，往下找週分支（D7）
printf '{"state":"merged","target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$rc" 0 "MR 已合併：$(cat "$FX/err")"
assert_eq "$out" 2612W5 "MR 已合併時往下找最新週分支"
printf '{"state":"closed","target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$out" 2612W5 "MR 關閉時往下找最新週分支"
printf '{"target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$out" 2612W5 "讀不到 MR 狀態時往下找最新週分支"

# report.md 沒有 MR 連結；origin 有 2612W4、2612W5（本機還沒 fetch 過）
set_weekly 2612W4 2612W5
printf '# r\n\n## MR\n（還沒開）\n' > "$C/report.md"
out="$(run)"; rc=$?
assert_eq "$rc" 0 "沒有 MR 連結：$(cat "$FX/err")"
assert_eq "$out" 2612W5 "沒有 MR 時取名稱排序最後的週分支"
assert_eq "$(cat "$FX/err")" "" "沒有 MR 連結不算 forge 失敗，不警告"
g rev-parse -q --verify refs/remotes/origin/2612W5 >/dev/null && fail "target-branch 不寫本機 ref（D15），本機不該多出 origin/2612W5"
# 別的 session 正在寫 origin/2612W5（留著 .lock）：只問 remote、不寫 ref，照樣找得到
mkdir -p "$R/.git/refs/remotes/origin"; : > "$R/.git/refs/remotes/origin/2612W5.lock"
out="$(run)"; rc=$?
assert_eq "$rc $out" "0 2612W5" "ref 被別的 session 鎖著時照樣印 2612W5：$(cat "$FX/err")"
rm -f "$R/.git/refs/remotes/origin/2612W5.lock"

# report.md 沒有 MR 連結；origin 沒有週分支
set_weekly
out="$(run)"; rc=$?
assert_eq "$rc" 0 "沒有週分支：$(cat "$FX/err")"
assert_eq "$out" main "沒有 MR、沒有週分支時印 main"

# MR 已開，目標 main（hotfix）；origin 有 2612W5：MR 的目標優先於週分支命名
set_weekly 2612W5
report_with "$GL_URL"
printf '{"state":"opened","target_branch":"main"}' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$rc" 0 "MR 目標 main：$(cat "$FX/err")"
assert_eq "$out" main "MR 指向 main 時不改用週分支"

# GitHub 的 PR：gh pr view <n> -R <owner/repo> --json baseRefName,state
report_with "$GH_URL"
printf '{"baseRefName":"main","state":"OPEN"}' > "$OPSX_TEST_GH_JSON"
: > "$OPSX_FAKE_LOG"
out="$(run)"; rc=$?
assert_eq "$rc" 0 "GitHub PR：$(cat "$FX/err")"
assert_eq "$out" main "GitHub PR 讀 baseRefName"
assert_grep '^pr view 12 -R acme/proj --json baseRefName,state$' "$OPSX_FAKE_LOG"
printf '{"baseRefName":"main","state":"MERGED"}' > "$OPSX_TEST_GH_JSON"
out="$(run)"; rc=$?
assert_eq "$out" 2612W5 "GitHub PR 已合併時往下找週分支"

# --- 邊界場景 ---
# 沒有 report.md；origin 有 2612W5、2701W1：跨年時名稱排序仍是最新一條
rm -f "$C/report.md"
set_weekly 2612W5 2701W1
out="$(run)"; rc=$?
assert_eq "$rc" 0 "沒有 report.md：$(cat "$FX/err")"
assert_eq "$out" 2701W1 "跨年取 2701W1"

# report.md 沒有 MR 連結；origin 只有 feat/2612W5-x：只有完整名稱符合才算週分支
printf '# r\n' > "$C/report.md"
set_weekly feat/2612W5-x 2612W6 12612W5 2612W5x
out="$(run)"; rc=$?
assert_eq "$rc" 0 "只有不完整符合的分支：$(cat "$FX/err")"
assert_eq "$out" main "feat/2612W5-x、2612W6、12612W5、2612W5x 都不是週分支"

# --- forge 查不到時往下找（反例）：替身 glab 對 mr view 非零退出 ---
set_weekly 2612W5
report_with "$GL_URL"
out="$(OPSX_TEST_VIEW_FAIL="401 Unauthorized" bash -c 'cd "$1" && opsx target-branch own --repo "$1" 2>"$2"' _ "$R" "$FX/err")"; rc=$?
assert_eq "$rc" 0 "glab 失敗不讓查詢失敗：$(cat "$FX/err")"
assert_eq "$out" 2612W5 "glab 失敗時往下找週分支"
assert_grep "2612W5" "$FX/err"
assert_grep "週分支" "$FX/err"
# forge 回的不是 JSON、或沒有目標分支欄位：一樣往下找
printf 'not json' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$rc" 0 "glab 回壞 JSON：$(cat "$FX/err")"
assert_eq "$out" 2612W5 "壞 JSON 當作沒有 MR"
printf '{"state":"opened"}' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$out" 2612W5 "沒有 target_branch 欄位當作沒有 MR"
# forge 掛住：逾時後往下找，stderr 說逾時
printf '{"state":"opened","target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
out="$(OPSX_MR_TIMEOUT=1 OPSX_TEST_GLAB_SLEEP=5 bash -c 'cd "$1" && opsx target-branch own --repo "$1" 2>"$2"' _ "$R" "$FX/err")"; rc=$?
assert_eq "$rc" 0 "glab 逾時不讓查詢失敗：$(cat "$FX/err")"
assert_eq "$out" 2612W5 "glab 逾時時往下找週分支"
assert_grep "逾時" "$FX/err"

# --- forge CLI 不在時往下找（反例）：PATH 上沒有 glab 也沒有 gh，origin 沒有週分支 ---
set_weekly
mkdir -p "$FX/gitonly"; ln -s "$(command -v git)" "$FX/gitonly/git"
NOFORGE_PATH="$FX/gitonly"
IFS=: read -r -a dirs <<< "$PATH"
for d in "${dirs[@]}"; do
  [ -x "$d/glab" ] || [ -x "$d/gh" ] || NOFORGE_PATH="$NOFORGE_PATH:$d"
done
out="$(PATH="$NOFORGE_PATH" bash -c 'if command -v glab || command -v gh; then exit 9; fi; cd "$1" && opsx target-branch own --repo "$1" 2>"$2"' _ "$R" "$FX/err")"; rc=$?
assert_eq "$rc" 0 "沒有 forge CLI：$(cat "$FX/err")"
assert_eq "$out" main "沒有 forge CLI、沒有週分支時印 main"
assert_grep "main" "$FX/err"
assert_grep "找不到 glab" "$FX/err"

# --- 找週分支時問不到 remote：非零退出，不照本機可能是舊的 ref 挑（D14、D15）---
set_weekly 2612W5
g fetch -q origin
rm -f "$C/report.md"
g remote set-url origin "$FX/no-such-origin.git"
out="$(run)"; rc=$?
[ "$rc" -ne 0 ] || fail "問不到 remote 要非零退出，印了 [$out]"
assert_eq "$out" "" "問不到 remote 時 stdout 是空的"
assert_eq "$(head -n 1 "$FX/err")" "opsx: target-branch: ls-remote origin 失敗，找不到 origin 上的週分支；連得上 origin 後再跑" "失敗原因在 stderr 第一行"
# MR 開著時不找週分支，不受 fetch 失敗影響
report_with "$GL_URL"
printf '{"state":"opened","target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$rc $out" "0 2612W4" "MR 開著時 remote 連不上也照舊印 MR 的目標"
rm -f "$C/report.md"
g remote set-url origin "$ORIGIN"

# --- 有 gitlab remote 時用 gitlab 的週分支 ---
g remote add gitlab "$ORIGIN"
out="$(run)"; rc=$?
assert_eq "$out" 2612W5 "gitlab remote 上的週分支"
g remote set-url origin "$FX/no-such-origin.git"
out="$(run)"; rc=$?
assert_eq "$rc $out" "0 2612W5" "有 gitlab remote 時問的是 gitlab，origin 連不上也不影響：$(cat "$FX/err")"
g remote set-url origin "$ORIGIN"
g remote remove gitlab

# --- remote 的 fetch 設定只含 main：照樣找得到週分支；本機留著、remote 上已刪的週分支不被選 ---
g config remote.origin.fetch '+refs/heads/main:refs/remotes/origin/main'
set_weekly 2612W5
g update-ref -d refs/remotes/origin/2612W5
g update-ref refs/remotes/origin/2701W1 refs/remotes/origin/main
out="$(run)"; rc=$?
assert_eq "$rc" 0 "fetch 設定只含 main：$(cat "$FX/err")"
assert_eq "$out" 2612W5 "fetch 設定只含 main 時也看得到 2612W5，本機留著、remote 上沒有的 2701W1 不被選"
g rev-parse -q --verify refs/remotes/origin/2701W1 >/dev/null || fail "target-branch 不動本機 ref，2701W1 要留著"
g update-ref -d refs/remotes/origin/2701W1
g config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'

# --- hotfix/ 分支、沒有開著的 MR：目標是 main，不找週分支（D13）---
set_weekly 2612W5
rm -f "$C/report.md"
orig="$(g branch --show-current)"
g switch -q -c hotfix/x
out="$(run)"; rc=$?
assert_eq "$rc" 0 "hotfix 分支：$(cat "$FX/err")"
assert_eq "$out" main "hotfix/ 分支沒有 MR 時目標是 main"
# MR 開著時仍用 MR 的目標
report_with "$GL_URL"
printf '{"state":"opened","target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
set_weekly 2612W4 2612W5
out="$(run)"; rc=$?
assert_eq "$out" 2612W4 "hotfix/ 分支 MR 開著時用 MR 的目標"
# MR 已合併：不沿用舊目標，hotfix 規則照樣印 main
printf '{"state":"merged","target_branch":"2612W4"}' > "$OPSX_TEST_GLAB_JSON"
out="$(run)"; rc=$?
assert_eq "$out" main "hotfix/ 分支 MR 已合併時目標是 main"
rm -f "$C/report.md"
# 只有開頭是 hotfix/ 才算
g switch -q -c feat/hotfix-x
out="$(run)"; rc=$?
assert_eq "$out" 2612W5 "feat/hotfix-x 不是 hotfix 分支"
g switch -q "$orig"

# --- 用法錯：沒給 slug ---
(cd "$R" && opsx target-branch >/dev/null 2>&1); rc=$?
[ "$rc" -ne 0 ] || fail "沒給 slug 要非零退出"
