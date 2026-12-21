#!/usr/bin/env bash
# opsx spec-paths <卡>：把 spec: 展開成要讀的檔。驗收：specs/spec-field-carry「spec 可以寫 glob 並取最新的版本」。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
A="$(mk_repo a)"; cd "$A" || fail "cd"
S="$A/docs/s"; OUT="$FX/out"; ERR="$FX/err"; mkdir -p "$A/openspec/changes/x"
files() { rm -rf "$S"; mkdir -p "$S"; local f; for f in "$@"; do printf 'x\n' > "$S/$f"; done; }
spec() { printf -- '---\nsource: me\n%s---\n\n## 一句話\n\nx\n' "${1:+spec: $1
}" > "$A/openspec/changes/x/inbox.md"; opsx spec-paths x > "$OUT" 2> "$ERR"; }
reads() { # reads <spec 的值> <檔名，空白分隔>：印的是這些檔的絕對路徑
  spec "$1" || fail "$1：$(cat "$ERR")"
  local want=""; local f; for f in $2; do want="$want$S/$f"$'\n'; done
  assert_eq "$(cat "$OUT")" "${want%$'\n'}" "$1"
}
unreadable() { # unreadable <spec 的值> <stderr 要含的路徑>
  spec "$1" && fail "$1：要退出非零：$(cat "$OUT")"
  assert_grep "$2" "$ERR"; assert_eq "$(cat "$OUT")" "" "$1：stdout 不印"
}

# --- 一般場景 ---
files spec-F4.r149.md spec-F4.r151.md; reads 'docs/s/spec-F4*.md' spec-F4.r151.md
files spec-F4.r151.md spec-F12.r175.md; reads 'docs/s/spec-*.md' 'spec-F12.r175.md spec-F4.r151.md'
# --- 邊界場景 ---
files spec-F4.r99.md spec-F4.r149.md; reads 'docs/s/spec-F4*.md' spec-F4.r149.md
files spec-appendix.md; reads 'docs/s/spec-*.md' spec-appendix.md
files spec-F12.r175.md; unreadable 'docs/s/spec-F4*.md' 'docs/s/spec-F4\*.md'
# --- 帶匯出時間的檔名：rev 相同取時間最新，rev 大的贏過時間新的；沒有 rev 的全部算 ---
files spec-F4.r149.20261201-1717.md spec-F4.r149.20261203-0900.md spec-F4.r99.20261209-1200.md spec-appendix.20261201-1717.md spec-appendix.20261205-1717.md spec-shared.multi-rev.20261201-1717.md
reads 'docs/s/spec-*.md' 'spec-F4.r149.20261203-0900.md spec-appendix.20261201-1717.md spec-appendix.20261205-1717.md spec-shared.multi-rev.20261201-1717.md'
# 目錄只算 spec-*.md，一樣取最新；直接寫檔名的不換成別的版本；重複的只印一次
printf 'x\n' > "$S/notes.md"
reads docs/s 'spec-F4.r149.20261203-0900.md spec-appendix.20261201-1717.md spec-appendix.20261205-1717.md spec-shared.multi-rev.20261201-1717.md'
reads "docs/s/spec-F4.r99.20261209-1200.md, $S/spec-F4.r99.20261209-1200.md" spec-F4.r99.20261209-1200.md
# --- 讀不到 ---
unreadable 'docs/s/spec-F4*.md, docs/s/nope.md' docs/s/nope.md
unreadable docs/s/notes.md docs/s/notes.md
files notes.md; unreadable docs/s docs/s
# --- 沒有 spec:：什麼都不印、退出 0；從 worktree 跑也是讀主 checkout 的檔 ---
spec ""; assert_eq "$?" 0 "$(cat "$ERR")"; assert_eq "$(cat "$OUT")" ""
files spec-F4.r1.md; spec 'docs/s/spec-F4*.md'
git worktree add -q -b feat/x/m "$A/.claude/worktrees/x" || fail "worktree"
assert_eq "$(cd "$A/.claude/worktrees/x" && opsx spec-paths x)" "$S/spec-F4.r1.md"
assert_eq "$(cd / && opsx spec-paths x --repo "$A")" "$S/spec-F4.r1.md"
assert_rc 2 opsx spec-paths; assert_rc 2 opsx spec-paths nope
opsx --help | grep -q '^  spec-paths ' || fail "opsx --help 要列 spec-paths"
echo ok
