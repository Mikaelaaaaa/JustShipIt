#!/usr/bin/env bash
# opsx candidates <卡>：拿 explore.md 的 ## 會改的檔案 比對別張還沒做完的卡。
# 驗收：specs/card-folding「比對出候選」。「沒有這一段就不算 explore 做完」「舊卡不查這一段」在 check-size.test.sh。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
A="$(mk_repo a)"; cd "$A" || fail "cd"; git branch -M main
C="$A/openspec/changes"; OUT="$FX/out"; ERR="$FX/err"
mkdir -p bin; printf 'x\n' > bin/a.sh; printf 'x\n' > bin/b.sh; git add bin; git commit -q -m bin
card() { # card <slug> <證據> [<## 會改的檔案 的內容>]
  rm -rf "${C:?}/$1"; mkdir -p "$C/$1"; printf 'schema: opsx\ncreated: 2026-12-17\n' > "$C/$1/.openspec.yaml"
  printf -- '---\nsource: me\nkind_of_work: planned\n---\n\n## 一句話\n\n%s\n\n## 證據\n\n%s\n' "$1" "$2" > "$C/$1/inbox.md"
  [ $# -lt 3 ] || printf '## 已知\n\n- bin/b.sh 也看過\n\n## 會改的檔案\n\n%s\n\n## 步驟\n\n- 1 讀卡：done\n' "$3" > "$C/$1/explore.md"
}
cand() { opsx candidates me > "$OUT" 2> "$ERR" || fail "candidates：$(cat "$ERR")"; }
one() { # one <說明> <要含的字>…：只有 x 一行
  local why="$1" w; shift; cand; assert_eq "$(wc -l < "$OUT" | tr -d ' ')" 1 "${why}：$(cat "$OUT")"
  for w in x "$@"; do assert_grep "$w" "$OUT"; done
}
card me 無 '- bin/a.sh：opsx_mine'

# --- 一般場景 ---
card x 無 '- bin/a.sh：foo'; one 兩邊都有 bin/a.sh foo opsx_mine; assert_not_grep '只從 inbox.md' "$OUT"; assert_not_grep 開發中 "$OUT"
card x 'bin/a.sh:3 壞了' '- bin/b.sh：bar'; cand; assert_eq "$(cat "$OUT")" "" "x 有這一段，不看 inbox.md"
card x 'bin/a.sh:3 壞了'; one '沒有 explore.md' bin/a.sh '只從 inbox.md 比對'
card x 'bin/a.sh:3 壞了' ''; one '這一段是空的' '只從 inbox.md 比對'
# --- 邊界場景 ---
card x 無 '- bin/a.sh：foo'; git checkout -q -b feat/x/m; git commit -q --allow-empty -m work; git checkout -q main
one 開發中 bin/a.sh 開發中 改成依賴它
git branch -q -D feat/x/m
# --- 寫法：反引號、行號、空白接函式、沒寫函式；新檔還不存在也比得到 ---
card me 無 '- `bin/a.sh:12` 的 opsx_mine
- bin/new.sh：新的'
card x 無 'bin/a.sh foo、bar'; one 空白接函式 'bin/a.sh' 'foo、bar' opsx_mine
card x 無 '* bin/new.sh'; one 新檔 bin/new.sh
card me 無 $'- bin/a.sh：opsx_mine\n- 無'; card x 無 '- 無'; cand; assert_eq "$(cat "$OUT")" "" "「無」不是路徑"
# 一張讀不了的卡只警告，其他照列
card x 無 '- bin/a.sh：foo'; card y 無 '- bin/a.sh：foo'; printf '\377\n' >> "$C/y/inbox.md"; one 壞卡 bin/a.sh; assert_grep '看不出 y' "$ERR"; rm -rf "$C/y"
# --- 不列：已拆、已合併、提到別的檔；自己也不列 ---
card x 無 '- bin/a.sh：foo'; sed -i '' 's/^source: me$/source: me\
split_into: p, q/' "$C/x/inbox.md"; cand; assert_eq "$(cat "$OUT")" "" "已拆"
card x 無 '- bin/a.sh：foo'
printf 'features:\n  - name: f\n    prs:\n      - name: x\n        branch: feat/x/m\n        status: merged\n        changes:\n          - name: x\n            status: done\n' > "$A/openspec/workplan.yaml"
cand; assert_eq "$(cat "$OUT")" "" "已合併"; rm "$A/openspec/workplan.yaml"
# --- 自己沒有這一段、沒有這張卡 ---
card me 無; opsx candidates me > "$OUT" 2> "$ERR" && fail "自己沒有 ## 會改的檔案 要退出非零"; assert_grep '## 會改的檔案' "$ERR"
assert_rc 2 opsx candidates; assert_rc 2 opsx candidates nope
opsx --help | grep -q '^  candidates ' || fail "opsx --help 要列 candidates"
echo ok
