#!/usr/bin/env bash
# opsx mr-ref <卡>：report.md ## MR 段第一個網址的短編號。驗收：specs/pr-logic-map「mr-ref 印這張卡目前 MR 的短編號」。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
A="$(mk_repo a)"; cd "$A" || fail "cd"
C="$A/openspec/changes/x"; OUT="$FX/out"; ERR="$FX/err"; mkdir -p "$C"
printf -- '---\nsource: me\n---\n\n## 一句話\n\nx\n' > "$C/inbox.md"
report() { printf '# x\n\n%s\n' "$1" > "$C/report.md"; }
prints() { # prints <## MR 段之後的整份 report 內文> <要印的那行，空字串是不印>
  report "$1"
  opsx mr-ref x > "$OUT" 2> "$ERR" || fail "退出非零：$(cat "$ERR")"
  assert_eq "$(cat "$OUT")" "$2" "$1"
}

# --- 一般場景 ---
prints $'## MR\n\nhttps://gitlab.tsg-navigator.com/agentory/agentory-ai/-/merge_requests/412\n' '!412'
prints $'## MR\n\nhttps://github.com/Mikaelaaaaa/opsx-workflow/pull/431\n' '#431'
# --- 邊界場景：只看路徑不看 host；有後續 MR 時取第一個；別段的 MR 不是這張卡的 ---
prints $'## MR\n\nhttps://git.example.com/a/b/-/merge_requests/7\n' '!7'
prints $'## MR\n\nhttps://ghe.example.com/a/b/pull/9\n' '#9'
prints $'## MR\n\nhttps://github.com/a/b/pull/20\nhttps://github.com/a/b/pull/12 已合併\n' '#20'
prints $'## MR\n\n（還沒開）\n\n## Consider\n\n見 https://github.com/a/b/pull/5\n' ''
# --- 認不得：不印、退出 0 ---
prints $'## MR\n\nhttps://example.com/a/b/commit/1\n' ''
prints $'## MR\n\nhttps://gitlab.example.com/a/b/merge_requests/3\n' ''
# 只看結尾：中間夾著另一種 forge 的路徑也照最後一段判斷
prints $'## MR\n\nhttps://gl.example.com/a/-/merge_requests/5/diffs/pull/7\n' '#7'
prints $'## MR\n\nhttps://gh.example.com/a/pull/5/x/-/merge_requests/8\n' '!8'
prints $'## Review\n\nok\n' ''
rm -f "$C/report.md"
opsx mr-ref x > "$OUT" 2> "$ERR" || fail "沒有 report.md 要退出 0：$(cat "$ERR")"
assert_eq "$(cat "$OUT")" "" "沒有 report.md"
# --- 從 worktree 跑讀主 checkout 的卡；--repo 指定主 checkout ---
report $'## MR\n\nhttps://github.com/a/b/pull/44\n'
git worktree add -q -b feat/x/m "$A/.claude/worktrees/x" || fail "worktree"
assert_eq "$(cd "$A/.claude/worktrees/x" && opsx mr-ref x)" "#44"
assert_eq "$(cd / && opsx mr-ref x --repo "$A")" "#44"
# --- 參數錯誤：非 0、stderr 說原因 ---
opsx mr-ref > "$OUT" 2> "$ERR" && fail "不帶 slug 要退出非零"
assert_grep "用法" "$ERR"
opsx mr-ref x --bogus > "$OUT" 2> "$ERR" && fail "不認得的選項要退出非零"
assert_grep "不認得的選項 --bogus" "$ERR"
opsx --help | grep -q '^  mr-ref ' || fail "opsx --help 要列 mr-ref"
echo ok
