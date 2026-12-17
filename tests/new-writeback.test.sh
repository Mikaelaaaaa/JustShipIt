#!/usr/bin/env bash
# 派出去的 agent 跑 opsx new：預設寫回自己的卡，帶 --standalone 才開新卡。
# 驗收：specs/card-folding「寫回哪裡」、specs/spec-field-carry「spec: 跟著卡走」的開卡那幾列。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes date
export OPSX_TEST_NOW="2026-12-17 09:00"
A="$(mk_opsx_repo a)"; git -C "$A" branch -M main
C="$A/openspec/changes"; OUT="$FX/out"; ERR="$FX/err"
mkdir -p "$A/.claude/worktrees"
git -C "$A" worktree add -q -b fix/foo/mikaela "$A/.claude/worktrees/foo" || fail "worktree foo 建不起來"
git -C "$A" worktree add -q -b fix/foo--s1/mikaela "$A/.claude/worktrees/agent-a1b2c3" || fail "worktree foo--s1 建不起來"
W="$A/.claude/worktrees/foo"; WS="$A/.claude/worktrees/agent-a1b2c3"
snap() { find "$C" "$OPSX_STATE_DIR" -type f -exec shasum {} + | sort; }
foo() { # foo [tasks]：重建卡 foo；給 tasks 就有 tasks.md
  rm -rf "$C"; mkdir -p "$C/foo/subs/s1"
  printf 'schema: opsx\ncreated: 2026-12-17\n' > "$C/foo/.openspec.yaml"
  printf -- '---\ntype: bug\nsource: me\nfound: 2026-12-17\nrelated:\nkind_of_work: planned\n%s---\n\n## 一句話\n\nfoo\n\n## 證據\n\n' "${FOO_FM:-}" > "$C/foo/inbox.md"
  [ -z "${1:-}" ] || printf '## 1. 先做\n\n- [x] 1.1 a\n  - 驗收：R\n  - 測試：t\n\n## 2. 再做\n\n- [ ] 2.1 b\n  - 驗收：R\n  - 測試：t\n\n## R1. 審查\n\n- [ ] R1.1 c\n' > "$C/foo/tasks.md"
}
agent() { local d="$1"; shift; (cd "$d" && opsx new --name bar "$@") > "$OUT" 2> "$ERR"; }
orders() { awk '/^## 派工指示/ { f = 1; next } /^## / { f = 0 } f && /^- /' "$C/foo/inbox.md"; }
back() { # back <說明>：剛才那次寫回 foo、沒開新卡
  assert_eq "$(cat "$OUT")" foo "$1：stdout 是自己的卡"
  assert_grep '寫回' "$ERR"; assert_grep '--standalone' "$ERR"
  assert_no_file "$C/bar"
  assert_eq "$(orders | wc -l | tr -d ' ')" 1 "$1：派工指示多一行"
  case "$(orders)" in *"順手看到的問題"*) ;; *) fail "$1：派工指示要有那句話：$(orders)" ;; esac
  case "$(tail -1 "$C/foo/decisions.tsv")" in *寫回*) ;; *) fail "$1：decisions.tsv 要記一列：$(cat "$C/foo/decisions.tsv")" ;; esac
}

# --- 還沒有 tasks.md ---
foo; agent "$W" --repo "$A" -- 順手看到的問題; assert_eq "$?" 0 "$(cat "$ERR")"
back "沒有 tasks.md"; assert_no_file "$C/foo/tasks.md"

# --- 有 tasks.md：多一個沒勾的 task，接在最後一個編號段，R 段不動 ---
foo tasks; n="$(wc -l < "$C/foo/tasks.md")"
agent "$W" --type 技術債 --kind-of-work planned --evidence "bin/x.sh:3" --repo "$A" -- 順手看到的問題; assert_eq "$?" 0 "$(cat "$ERR")"
back "有 tasks.md"
assert_eq "$(( $(wc -l < "$C/foo/tasks.md") - n ))" 1 "tasks.md 只多一行"
assert_grep '^- \[ \] 2.2 順手看到的問題$' "$C/foo/tasks.md"
assert_eq "$(awk '/2.2 順手/ { print NR; exit }' "$C/foo/tasks.md")" 12 "接在第 2 段的尾端：$(cat "$C/foo/tasks.md")"
case "$(orders)" in *技術債*bin/x.sh:3*) ;; *) fail "類型與證據要留在派工指示：$(orders)" ;; esac
# 再寫一次編號往下接
agent "$W" --repo "$A" -- 第二個問題; assert_eq "$?" 0 "$(cat "$ERR")"
assert_grep '^- \[ \] 2.3 第二個問題$' "$C/foo/tasks.md"

# --- 最後一段滿 6 個：開新的一段，接在 R 段前面；再寫一次接在同一段 ---
foo tasks; perl -0pi -e 's/(  - 測試：t\n)(\n## R1)/$1 . join("", map { "- [ ] 2.$_ b$_\n" } 2..6) . $2/e' "$C/foo/tasks.md"
agent "$W" --repo "$A" -- 順手看到的問題; assert_eq "$?" 0 "$(cat "$ERR")"; back "最後一段滿 6 個"
assert_grep '^## 3\. 寫回$' "$C/foo/tasks.md"; assert_grep '^- \[ \] 3.1 順手看到的問題$' "$C/foo/tasks.md"
assert_eq "$(grep '^## ' "$C/foo/tasks.md" | tail -1)" "## R1. 審查" "R 段留在最後"
(cd "$A" && opsx check foo) | grep -q '超過 6 個' && fail "寫回之後不該超過一段 6 個"
agent "$W" --repo "$A" -- 第二個問題; assert_eq "$?" 0 "$(cat "$ERR")"; assert_grep '^- \[ \] 3.2 第二個問題$' "$C/foo/tasks.md"
# 已經 5 段、最後一段也滿：照樣寫回不弄丟，但要說超過上限
foo; { for n in 1 2 3 4 5; do printf '## %s. 段\n\n' "$n"; for k in 1 2 3 4 5 6; do printf -- '- [ ] %s.%s x\n' "$n" "$k"; done; printf '\n'; done; } > "$C/foo/tasks.md"
agent "$W" --repo "$A" -- 順手看到的問題; assert_eq "$?" 0 "$(cat "$ERR")"
assert_grep '^- \[ \] 6.1 順手看到的問題$' "$C/foo/tasks.md"; assert_grep '超過 5 段' "$ERR"

# --- 沒給 --repo 也認得自己的卡 ---
foo; agent "$W" -- 順手看到的問題; assert_eq "$?" 0 "$(cat "$ERR")"; back "沒給 --repo"
assert_no_file "$OPSX_STATE_DIR/unfiled/bar.md"

# --- agent 離開 worktree，只剩 OPSX_CARD ---
foo; export OPSX_CARD=foo; agent "$A" --repo "$A" -- 順手看到的問題; rc=$?; unset OPSX_CARD
assert_eq "$rc" 0 "$(cat "$ERR")"; back "只有 OPSX_CARD"

# --- --standalone 開新卡，理由在 inbox.md ---
foo tasks; before="$(shasum "$C/foo/tasks.md" "$C/foo/inbox.md")"
agent "$W" --standalone "main 上也會壞" --kind-of-work planned --repo "$A" -- 別張卡的問題; assert_eq "$?" 0 "$(cat "$ERR")"
assert_eq "$(cat "$OUT")" bar; assert_grep 'main 上也會壞' "$C/bar/inbox.md"; assert_grep '^source: agent:foo$' "$C/bar/inbox.md"
assert_eq "$(shasum "$C/foo/tasks.md" "$C/foo/inbox.md")" "$before" "開新卡時 foo 不變"

# --- 開到別的 repo：不寫回自己的卡，也不帶自己卡的規格（路徑在那邊讀不到）---
B="$(mk_opsx_repo b)"; git -C "$B" branch -M main
for why in "" "b 的問題"; do
  rm -rf "$B/openspec/changes/bar"; FOO_FM=$'spec: docs/s\n'; foo tasks; FOO_FM=; before="$(shasum "$C/foo/tasks.md" "$C/foo/inbox.md")"
  agent "$W" ${why:+--standalone "$why"} --kind-of-work planned --repo "$B" -- b 的問題; assert_eq "$?" 0 "$(cat "$ERR")"
  assert_eq "$(cat "$OUT")" bar "別的 repo"; assert_grep '^source: agent:foo$' "$B/openspec/changes/bar/inbox.md"
  assert_not_grep '^spec:' "$B/openspec/changes/bar/inbox.md"; assert_no_file "$C/bar"
  assert_eq "$(shasum "$C/foo/tasks.md" "$C/foo/inbox.md")" "$before" "替別的 repo 開卡時 foo 不變"
done

# --- 已合併或已封存：開新卡 ---
foo; mkdir -p "$C/archive"; mv "$C/foo" "$C/archive/2026-12-17-foo"
agent "$W" --kind-of-work planned --repo "$A" -- 封存後看到的; assert_eq "$?" 0 "$(cat "$ERR")"
assert_eq "$(cat "$OUT")" bar "已封存"; assert_file "$C/bar/inbox.md"
foo tasks
printf 'features:\n  - name: f\n    status: active\n    prs:\n      - name: foo\n        branch: fix/foo/mikaela\n        status: merged\n        changes:\n          - name: foo\n            status: done\n' > "$A/openspec/workplan.yaml"
OPSX_USER=mika agent "$W" --kind-of-work planned --repo "$A" -- 合併後看到的; assert_eq "$?" 0 "$(cat "$ERR")"
assert_eq "$(cat "$OUT")" bar "已合併"; assert_not_grep '派工指示' "$C/foo/inbox.md"
rm "$A/openspec/workplan.yaml"

# --- 理由是空的：什麼都不寫 ---
foo tasks; before="$(snap)"
for why in "" "  "; do
  agent "$W" --standalone "$why" --kind-of-work planned --repo "$A" -- x; [ "$?" -ne 0 ] || fail "空理由要退出非零"
  assert_grep '--standalone' "$ERR"
done
agent "$W" --kind-of-work planned --repo "$A" --standalone; [ "$?" -ne 0 ] || fail "--standalone 後面沒給理由要退出非零"
agent "$W" --standalone "$(printf 'a\nb')" --kind-of-work planned --repo "$A" -- x; [ "$?" -ne 0 ] || fail "理由換行要退出非零"
assert_eq "$(snap)" "$before" "被拒時不能寫任何檔"

# --- incident 的 bug 照樣寫回 ---
foo tasks
agent "$W" --type bug --kind-of-work incident --impact data --evidence "log 有一筆" --repo "$A" -- 順手看到的問題; assert_eq "$?" 0 "$(cat "$ERR")"
back incident; assert_grep '^- \[ \] 2.2 ' "$C/foo/tasks.md"

# --- 子 change 的 agent 寫回主卡 ---
foo tasks; agent "$WS" --repo "$A" -- 順手看到的問題; assert_eq "$?" 0 "$(cat "$ERR")"
back 子change; assert_grep '^- \[ \] 2.2 ' "$C/foo/tasks.md"; assert_eq "$(find "$C/foo/subs" -type f)" "" "子殼不變"

# --- 附件跟著寫回，撞名換檔名，不蓋掉原有的 ---
foo; mkdir -p "$C/foo/attachments"; printf old > "$C/foo/attachments/shot.png"; printf new > "$FX/shot.png"
agent "$W" --attach "$FX/shot.png" --repo "$A" -- 順手看到的問題; assert_eq "$?" 0 "$(cat "$ERR")"
back 附件; assert_eq "$(cat "$C/foo/attachments/shot.png")" old; assert_eq "$(cat "$C/foo/attachments/shot-2.png")" new
case "$(orders)" in *attachments/shot-2.png*) ;; *) fail "派工指示要寫附件路徑：$(orders)" ;; esac

# --- 使用者與協調者開卡不受影響 ---
foo; (cd "$A" && opsx new --name bar --repo "$A" -- 使用者的) > "$OUT" 2> "$ERR"; assert_eq "$(cat "$OUT")" bar "$(cat "$ERR")"
assert_not_grep '派工指示' "$C/foo/inbox.md"
echo ok
