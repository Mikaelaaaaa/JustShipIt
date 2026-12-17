#!/usr/bin/env bash
# opsx merge-card 併進已經 propose 的卡，依賴與 workplan 改指目標，spec: 跟著走。
# 驗收：specs/card-folding「可以併進已經 propose 的卡」「併掉的卡記成併到哪張」、specs/spec-field-carry「新卡帶著母卡的規格」。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes date
export OPSX_TEST_NOW="2026-12-17 09:00" OPSX_USER=mika
A="$(mk_opsx_repo a)"; git -C "$A" branch -M main; cd "$A" || fail "cd"
C="$A/openspec/changes"; WP="$A/openspec/workplan.yaml"; OUT="$FX/out"; ERR="$FX/err"
PYBIN="$(cat "$OPSX_STATE_DIR/python")"
snap() { find "$A/openspec" -type f ! -name '*.lock' -exec shasum {} + | sort; }
reset() { rm -rf "$C" "$WP"; mkdir -p "$C"; }
card() { # card <slug> [frontmatter 行…]
  local s="$1"; shift; mkdir -p "$C/$s"; printf 'schema: opsx\ncreated: 2026-12-17\n' > "$C/$s/.openspec.yaml"
  { printf -- '---\ntype: bug\nsource: me\nfound: 2026-12-17\nrelated:\nkind_of_work: planned\n'; [ $# -eq 0 ] || printf '%s\n' "$@"; printf -- '---\n\n## 一句話\n\n%s 的一句話\n\n## 證據\n\n- 原有\n' "$s"; } > "$C/$s/inbox.md"
}
tasks() { # tasks <slug> <每段幾個 task>…
  local s="$1" n=0 k; shift; : > "$C/$s/tasks.md"
  for k in "$@"; do
    n=$((n + 1)); printf '## %s. %s 第 %s 段\n\n' "$n" "$s" "$n" >> "$C/$s/tasks.md"
    local i; for i in $(seq "$k"); do printf -- '- [ ] %s.%s %s 做 %s-%s\n  - 驗收：R\n  - 測試：t\n' "$n" "$i" "$s" "$n" "$i" >> "$C/$s/tasks.md"; done
    printf '\n' >> "$C/$s/tasks.md"
  done
}
mc() { opsx merge-card "$@" --repo "$A" > "$OUT" 2>&1; }
refused() { # refused <說明> <訊息要含的字> <merge-card 參數…>：退出非零、什麼都沒改
  local why="$1" want="$2" before; shift 2; before="$(snap)"
  mc "$@" && fail "${why}：要退出非零：$(cat "$OUT")"
  assert_grep "$want" "$OUT"
  assert_eq "$(snap)" "$before" "${why}：兩張卡都不變"
}
fm() { awk -v k="$2" 'NR > 1 && /^---/ { exit } index($0, k ":") == 1 { sub(/^[^:]*: */, ""); print; exit }' "$C/$1/inbox.md"; }

# ========== 併進有 tasks.md 的卡 ==========
reset; card x; card y; tasks x 2 1; tasks y 1 2
printf '## R1. review 退回\n\n- [ ] R1.1 退回的\n' >> "$C/x/tasks.md"
mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
assert_eq "$(grep -c '^## 3\. ' "$C/x/tasks.md")" 1 "多第 3 段：$(cat "$C/x/tasks.md")"
assert_eq "$(awk '/^## / { f = ($0 ~ /^## 3\./) } f && /^- / { print $4, ($0 ~ /（y）$/) }' "$C/x/tasks.md" | tr '\n' ' ')" "3.1 1 3.2 1 3.3 1 "
assert_eq "$(awk '/^## / { f = ($0 ~ /^## 3\./) } f && /測試：t/' "$C/x/tasks.md" | wc -l | tr -d ' ')" 3 "驗收與測試行跟著 task"
assert_eq "$(tail -1 "$C/x/tasks.md")" "- [ ] R1.1 退回的" "R 段留在最後"
assert_grep '^- id: y$' "$C/x/inbox.md"; assert_grep '^  y 的一句話$' "$C/x/inbox.md"
assert_no_file "$C/y"; (cd "$A" && opsx check x) | grep -q '併入 y 沒有去處' && fail "每個 task 帶 y，check 不該說沒有去處"

# 來源沒有 tasks.md：來源與它帶的每個併入項目各變成一個沒勾的 task，拆得回來
reset; card x; card y; card z; tasks x 2; cp "$C/x/tasks.md" "$FX/x.tasks"
mc z --into y; assert_eq "$?" 0 "$(cat "$OUT")"; mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
assert_eq "$(grep -A 9 '^## 2\. ' "$C/x/tasks.md" | grep '^- ')" "$(printf -- '- [ ] 2.1 y 的一句話（y）\n- [ ] 2.2 z 的一句話（z）（y）')" "$(cat "$C/x/tasks.md")"
(cd "$A" && opsx check x) | grep -q '沒有去處' && fail "併進來的每一項都要有去處"
opsx split-out --repo "$A" x y > "$OUT" 2>&1 || fail "拆 y：$(cat "$OUT")"
assert_not_grep 'y 的一句話' "$C/x/tasks.md"; assert_grep 'z 的一句話（z）' "$C/x/tasks.md"
opsx split-out --repo "$A" x z > "$OUT" 2>&1 || fail "拆 z：$(cat "$OUT")"
diff -B "$C/x/tasks.md" "$FX/x.tasks" > "$OUT" || fail "全部拆完 tasks.md 要回到併入前：$(cat "$OUT")"
# 整理時已經替 y 寫好 task 的不再加一個；目標已經 5 段就拒絕
reset; card x; card y; tasks x 1; printf -- '- [ ] 1.2 修好 y 那件（y）\n' >> "$C/x/tasks.md"; before="$(shasum "$C/x/tasks.md")"
mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"; assert_eq "$(shasum "$C/x/tasks.md")" "$before"
reset; card x; card y; tasks x 1 1 1 1 1; refused 來源沒tasks也算上限 '上限 5 段' y --into x

# ========== 來源還有要整理的檔 ==========
reset; card x; card y; tasks x 1; tasks y 1
printf 'e\n' > "$C/y/explore.md"; printf 'g\n' > "$C/y/grill.md"; printf 'd\n' > "$C/y/design.md"; mkdir -p "$C/y/specs/cap"; printf 's\n' > "$C/y/specs/cap/spec.md"
refused 沒整理 explore.md y --into x
for f in grill.md design.md specs/cap/spec.md --folded; do assert_grep "$f" "$OUT"; done
mc y --into x --folded; assert_eq "$?" 0 "--folded：$(cat "$OUT")"; assert_no_file "$C/y"
# 目標還沒 propose：來源的 tasks.md 沒有地方接，也要先整理
reset; card x; card y; tasks y 1; refused 目標沒tasks tasks.md y --into x
mc y --into x --folded; assert_eq "$?" 0 "$(cat "$OUT")"; assert_no_file "$C/x/tasks.md"

# ========== 開發中的卡不併 ==========
commit_on() { git -C "$A" checkout -q -b "feat/$1/mika" main && git -C "$A" commit -q --allow-empty -m work && git -C "$A" checkout -q main; }
for who in y x; do
  reset; card x; card y; tasks x 1; tasks y 1; commit_on "$who"
  refused "$who 開發中" '使用者說要併才帶 --in-progress' y --into x; assert_grep "$who" "$OUT"
  export OPSX_CARD=y; refused "卡的 pane 自己加選項" 只有使用者或協調者 y --into x --in-progress; unset OPSX_CARD
  mc y --into x --in-progress; assert_eq "$?" 0 "--in-progress：$(cat "$OUT")"; assert_no_file "$C/y"
  git -C "$A" branch -q -D "feat/$who/mika"
done

# ========== 超過上限 ==========
reset; card x; card y; tasks x 1 1 1 1 1; tasks y 2; refused 五段 '上限 5 段' y --into x
reset; card x; card y; tasks x 1; tasks y 4 3; refused 一段七個 '超過 6 個' y --into x
reset; card x; card y; tasks x 1 1 1 1; tasks y 3 3; mc y --into x; assert_eq "$?" 0 "剛好 5 段、6 個要併得進：$(cat "$OUT")"

# 目標是舊卡：只提醒，照併
reset; card x; card y; tasks x 1 1 1 1 1; tasks y 2; sed -i '' 's/^created: .*/created: 2026-12-16/' "$C/x/.openspec.yaml"
mc y --into x; assert_eq "$?" 0 "舊卡超過上限也要併得進：$(cat "$OUT")"; assert_grep '超過 5 段' "$OUT"; assert_no_file "$C/y"
assert_eq "$(grep -c '（y）$' "$C/x/tasks.md")" 2

# ========== 來源自己的併入段一起帶過去，拆得回來 ==========
reset; card x; card y 'impact: data' 'evidence: y.py:1'; card z 'impact: security' 'evidence: z.py:1' 'spec: docs/z'
sed -i '' 's/^kind_of_work: planned$/kind_of_work: incident/' "$C/y/inbox.md" "$C/z/inbox.md"
cp "$C/x/inbox.md" "$FX/x.md"; cp "$C/y/inbox.md" "$FX/y.md"; cp "$C/z/inbox.md" "$FX/z.md"
mc z --into y; assert_eq "$?" 0 "$(cat "$OUT")"
printf '\n## 併入：2026-12-01T10:00:00+08:00 agent:q\n\n- id: old\n- kind_of_work: planned\n- type: bug\n\n一行形狀的舊段\n' >> "$C/y/inbox.md"
mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
assert_eq "$(grep '^- id: ' "$C/x/inbox.md" | tr '\n' ' ')" "- id: y - id: z - id: old " "三段都是 x 的併入段"
assert_eq "$(fm x impact)" "data, security"; assert_eq "$(fm x spec)" docs/z
assert_eq "$(awk '/^## 證據$/ { f = 1; next } /^## / { f = 0 } f && NF { l = $0 } END { print l }' "$C/x/inbox.md")" "- 併進：a/y · source: me"
assert_grep '^- 併進：a/z · source: me$' "$C/x/inbox.md"
opsx split-out --repo "$A" x z > "$OUT" 2>&1 || fail "拆 z：$(cat "$OUT")"
assert_eq "$(fm x impact)" data "拆走 z 只撤 z 的"; assert_eq "$(fm x spec)" ""
cmp -s "$C/z-2/inbox.md" "$FX/z.md" || fail "z 要一字不差拆回：$(diff "$FX/z.md" "$C/z-2/inbox.md")"
opsx split-out --repo "$A" x y > "$OUT" 2>&1 || fail "拆 y：$(cat "$OUT")"
opsx split-out --repo "$A" x old > "$OUT" 2>&1 || fail "拆 old：$(cat "$OUT")"
diff -B "$C/x/inbox.md" "$FX/x.md" > "$OUT" || fail "全部拆完 x 要回到併入前：$(cat "$OUT")"
diff -B "$C/y-2/inbox.md" "$FX/y.md" > "$OUT" || fail "y 拆回後是自己原本的內容：$(cat "$OUT")"

# ========== 拆回去時，併進來的 task 一起拿掉 ==========
two() { # x 有 2 段與 R 段，y 併了 z 之後再併進 x；y 的 task 底下有縮排的行，其中一個以數字開頭
  reset; card x; card y; card z; tasks x 2 1; tasks y 1; tasks z 2
  printf '## R1. review 退回\n\n- [ ] R1.1 退回的\n' >> "$C/x/tasks.md"; printf -- '- [ ] 2024 年改版要做\n' >> "$C/y/tasks.md"
  cp "$C/x/tasks.md" "$FX/x.tasks"
  mc z --into y; assert_eq "$?" 0 "$(cat "$OUT")"; mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
}
two; assert_grep '2024 年改版要做（y）$' "$C/x/tasks.md"
opsx split-out --repo "$A" x y > "$OUT" 2>&1 || fail "拆 y：$(cat "$OUT")"
assert_not_grep 'y 做\|2024 年' "$C/x/tasks.md"; assert_eq "$(grep -c 'z 做' "$C/x/tasks.md")" 2 "z 還併在 x，它的 task 留著：$(cat "$C/x/tasks.md")"
opsx split-out --repo "$A" x z > "$OUT" 2>&1 || fail "拆 z：$(cat "$OUT")"
diff -B "$C/x/tasks.md" "$FX/x.tasks" > "$OUT" || fail "全部拆完 tasks.md 要回到併入前：$(cat "$OUT")"
# 做過的不拆：兩張卡都不變，沒有新卡
two; perl -pi -e 's/^- \[ \] (.*y 做.*)/- [x] $1/' "$C/x/tasks.md"; before="$(snap)"
opsx split-out --repo "$A" x y > "$OUT" 2>&1 && fail "有做完的 task 要拒絕"
assert_grep 'y 做' "$OUT"; assert_eq "$(snap)" "$before" "拒絕時什麼都不改"
# agent 自己寫的 task 句尾帶 id，也跟著拆走；id 寫在句子中間的是別的事，留著
reset; card x; card y; mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
printf '## 1. 做\n\n- [ ] 1.1 修那個（y）\n  - 驗收：R\n- [ ] 1.2 跟 y 無關\n' > "$C/x/tasks.md"
opsx split-out --repo "$A" x y > "$OUT" 2>&1 || fail "$(cat "$OUT")"
assert_not_grep '修那個\|驗收：R' "$C/x/tasks.md"; assert_grep '1.2 跟 y 無關' "$C/x/tasks.md"

# ========== 中途失敗再跑一次會接著做完 ==========
mkdir -p "$FX/badspec"; printf '#!/usr/bin/env bash\necho "openspec 壞了" >&2\nexit 1\n' > "$FX/badspec/openspec"; chmod +x "$FX/badspec/openspec"
wp() { # wp <z 的 depends-on> [x 的 depends-on]
  printf '# 註解\nfeatures:\n  - name: f\n    status: active\n    prs:\n      - name: x\n        branch: feat/x/mika\n        status: pending\n        depends-on: %s\n        changes:\n          - name: x\n            status: pending\n      # z 等別人\n      - name: z\n        branch: feat/z/mika\n        status: pending\n        depends-on: %s   # 先後\n        changes:\n          - name: z\n            status: pending\n      - name: w\n        branch: feat/w/mika\n        status: pending\n        changes:\n          - name: w\n            status: pending\n  - name: y\n    status: active\n    depends-on: []\n    prs:\n      - name: y\n        branch: feat/y/mika\n        status: pending\n        depends-on: []\n        changes:\n          - name: y\n            status: pending\n' "${2:-[]}" "$1" > "$WP"
}
reset; card x; card y 'impact: data' 'evidence: y.py:1'; tasks x 1; tasks y 2; wp '[y]'
sed -i '' 's/^kind_of_work: planned$/kind_of_work: incident/' "$C/y/inbox.md"
cp -R "$A/openspec" "$FX/clean"; cp "$C/y/inbox.md" "$FX/y.md"
PATH="$FX/badspec:$PATH" mc y --into x && fail "歸檔失敗要退出非零"
assert_grep '再跑一次' "$OUT"; assert_dir "$C/y"; cmp -s "$C/y/inbox.md" "$FX/y.md" || fail "歸檔失敗時 y 還原"
assert_not_grep merged-into "$C/y/.openspec.yaml"
mc y --into x; assert_eq "$?" 0 "重跑要做完：$(cat "$OUT")"; assert_no_file "$C/y"
cp "$C/x/tasks.md" "$FX/twice.tasks"; grep -v -e '^## 併入：' "$C/x/inbox.md" > "$FX/twice.inbox"; cp "$WP" "$FX/twice.wp"
rm -rf "$A/openspec"; cp -R "$FX/clean" "$A/openspec"; mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
cmp -s "$C/x/tasks.md" "$FX/twice.tasks" || fail "重跑的 tasks.md 要跟一次做完一樣"
grep -v -e '^## 併入：' "$C/x/inbox.md" | cmp -s - "$FX/twice.inbox" || fail "重跑的 inbox.md 要跟一次做完一樣"
cmp -s "$WP" "$FX/twice.wp" || fail "重跑的 workplan 要跟一次做完一樣"

# ========== 依賴跟著改、來源的 PR 移除 ==========
deps_of() { "$PYBIN" -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import chain
print([list(p.get("depends-on") or []) for f in chain.load_workplan(sys.argv[2])["features"] for p in f["prs"] if p["name"] == sys.argv[3]][0])' "$OPSX_ROOT/bin/lib" "$WP" "$1"; }
row() { # row <z 併之前> <z 併之後>
  reset; card x; card y; card z; wp "$1"; mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
  assert_eq "$(deps_of z)" "$2" "併之前 $1"
  assert_not_grep 'name: y' "$WP"; assert_grep '# 先後$' "$WP"; assert_grep '^# 註解$' "$WP"; assert_grep '# z 等別人$' "$WP"
}
row '[y]' "['x']"
row '[w, y]' "['w', 'x']"
row '[x, y]' "['x']"
row '[w]' "['w']"
# 有引號的寫法（chain 的解析器不支援引號跟行尾註解同一行，所以拿掉註解）
reset; card x; card y; card z; wp '["y", "w"]'; sed -i '' 's/   # 先後$//' "$WP"
mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"; assert_grep 'depends-on: \["x", "w"\]$' "$WP"; assert_eq "$(deps_of z)" "['x', 'w']"
# 一行一個的寫法
reset; card x; card y; card z; wp '[y]'; sed -i '' 's/^        depends-on: \[y\].*/        depends-on:\
          - w   # 先\
          - y/' "$WP"
mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"; assert_eq "$(deps_of z)" "['w', 'x']"; assert_grep '^          - w   # 先$' "$WP"
# 目標依賴來源：去掉自己
reset; card x; card y; wp '[w]' '[y]'; mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"; assert_eq "$(deps_of x)" "[]"
# 併完會變成互等：拒絕
reset; card x; card y; wp '[w]' '[w]'; sed -i '' 's/^      - name: w$/      - name: w\
        depends-on: [y]/' "$WP"
refused 成環 成環 y --into x

# ========== 拆出去時列出原本依賴它的卡 ==========
told() { grep '原本依賴' "$OUT" || true; }
reset; card x; card y; card z; wp '[y]' '[y]'; mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"; before="$(shasum "$WP")"
opsx split-out --repo "$A" x y > "$OUT" 2>&1 || fail "$(cat "$OUT")"
case "$(told)" in *"依賴 y"*"x、z"*y-2*depends-on*) ;; *) fail "要列出 x 與 z：$(cat "$OUT")" ;; esac
assert_grep 'depends-on: \[x\]' "$WP"   # 只提醒，不自動改回
# 沒有卡依賴它、或依賴的卡後來不等目標了：不列
reset; card x; card y; card z; wp '[w]'; mc y --into x; opsx split-out --repo "$A" x y > "$OUT" 2>&1 || fail "$(cat "$OUT")"; assert_eq "$(told)" ""
reset; card x; card y; card z; wp '[y]'; mc y --into x; sed -i '' 's/depends-on: \[x\]/depends-on: [w]/' "$WP"
opsx split-out --repo "$A" x y > "$OUT" 2>&1 || fail "$(cat "$OUT")"; assert_eq "$(told)" ""
# 跟著別張卡再併一次，記錄不掉
reset; card x; card y; card z; card q; wp '[q]'; mc q --into y; assert_eq "$?" 0 "$(cat "$OUT")"; mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
opsx split-out --repo "$A" x q > "$OUT" 2>&1 || fail "$(cat "$OUT")"; case "$(told)" in *"依賴 q"*z*) ;; *) fail "再併一次後仍要列出 z：$(cat "$OUT")" ;; esac

# ========== z 還寫著依賴 y：x 合併前不滿足，合併後滿足 ==========
reset; card x; card y; card z; mkdir -p "$A/.git"
printf 'features:\n  - name: f\n    status: active\n    prs:\n      - name: x\n        branch: feat/x/mika\n        status: pending\n        changes:\n          - name: x\n            status: pending\n' > "$WP"
mc y --into x; assert_eq "$?" 0 "$(cat "$OUT")"
printf '      - name: z\n        branch: feat/z/mika\n        status: pending\n        depends-on: [y]\n        changes:\n          - name: z\n            status: pending\n' >> "$WP"
assert_eq "$(opsx deps z --repo "$A")" "$(printf 'y\topen')" "x 還沒合"
assert_eq "$("$PYBIN" -I "$OPSX_ROOT/bin/lib/chain.py" open-dep-branches "$A" z)" feat/x/mika "產表範圍排除的是 x 的分支"
sed -i '' '/name: x$/,/status/ s/status: pending/status: merged/' "$WP"
assert_eq "$(opsx deps z --repo "$A")" "$(printf 'y\tmerged')" "x 合了"
# x 歸檔、不在 workplan
sed -i '' '/- name: x$/,/status: pending$/ s/name: x$/name: gone/' "$WP"; mkdir -p "$C/archive"; mv "$C/x" "$C/archive/2026-12-17-x"
assert_eq "$(opsx deps z --repo "$A")" "$(printf 'y\tarchived')"
# x 後來被捨棄：等不到
printf 'outcome: declined\n' >> "$C/archive/2026-12-17-x/.openspec.yaml"
assert_eq "$(opsx deps z --repo "$A")" "$(printf 'y\topen')" "x 被捨棄"

# ========== spec: 跟著走 ==========
spec_row() { # spec_row <a 的> <c 的> <併完 c 的>
  reset; card a ${1:+"spec: $1"}; card c ${2:+"spec: $2"}; cp "$C/c/inbox.md" "$FX/c.md"
  mc a --into c; assert_eq "$?" 0 "$(cat "$OUT")"; assert_eq "$(fm c spec)" "$3" "a=$1 c=$2"
  assert_eq "$(grep -c '^spec:' "$C/c/inbox.md")" "$([ -n "$3" ] && echo 1 || echo 0)" "不寫空欄、不寫兩行"
  opsx split-out --repo "$A" c a > "$OUT" 2>&1 || fail "split-out：$(cat "$OUT")"
  assert_eq "$(fm a-2 spec)" "$1" "拆出的 a"; diff -B "$C/c/inbox.md" "$FX/c.md" > "$OUT" || fail "c 要回到併入前：$(cat "$OUT")"
}
spec_row docs/s "" docs/s
spec_row docs/s docs/t "docs/t, docs/s"
spec_row docs/s docs/s docs/s
spec_row "" docs/t docs/t
# 兩張來源帶同一份規格：拆掉先併的，另一張還在，規格留著
reset; card a 'spec: docs/s'; card b 'spec: docs/s'; card c
mc a --into c; mc b --into c; assert_eq "$(fm c spec)" docs/s
opsx split-out --repo "$A" c a > "$OUT" 2>&1 || fail "$(cat "$OUT")"; assert_eq "$(fm c spec)" docs/s "b 還在"
opsx split-out --repo "$A" c b > "$OUT" 2>&1 || fail "$(cat "$OUT")"; assert_eq "$(fm c spec)" ""

# a 的 agent 用 --standalone 開卡 b
git -C "$A" worktree add -q -b feat/a/mika "$A/.claude/worktrees/a" || fail "worktree a"
for s in docs/s ""; do
  reset; card a ${s:+"spec: $s"}
  (cd "$A/.claude/worktrees/a" && opsx new --name b --standalone 範圍外 --kind-of-work planned --repo "$A" -- 新的) > "$OUT" 2>&1 || fail "$(cat "$OUT")"
  assert_eq "$(fm b spec)" "$s"; [ -n "$s" ] || assert_not_grep '^spec:' "$C/b/inbox.md"
done
echo ok
