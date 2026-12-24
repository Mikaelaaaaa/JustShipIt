#!/usr/bin/env bash
# 引述使用者裁示的 gate（holds: no、沒有 建議:）不讓 drive 停；看板與 Stop hook 照舊算它。
# 驗收：openspec/changes/open-tasks-hidden-by-mr/specs/ruling-gate-drive/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

bash_fn() { ( source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/stage.sh"; "$@" ); }
D="$FX/card"; mkdir -p "$D"
# 裁示的證據：inbox.md 一句、decisions.tsv 一筆使用者裁示、一筆代跑結果（不算裁示）
printf -- '---\nsource: me\n---\n使用者說：工作樹的改動一律分兩個 commit 收\n' > "$D/inbox.md"
printf '2026-12-23T10:00:00+08:00\t你\t已決定\t全部照建議，最後在 MR 審\t\n2026-12-23T11:00:00+08:00\t你\t已決定\t代跑結果：push 完成 abcdefgh\tg-run\n' > "$D/decisions.tsv"
IN='ruling: 工作樹的改動一律分兩個 commit 收'
TSV='ruling: 全部照建議，最後在 MR 審'

# 每列：<多寫的行，; 分隔，- 是沒有>|<drive 數到幾個>|<Stop hook 數到幾個>|<備註>
while IFS='|' read -r extra want stop note; do
  {
    printf '## g\ntype: decision\nstatus: open\n問題: 照裁示？\n'
    [ "$extra" = - ] || printf '%s\n' "$extra" | tr ';' '\n'
    printf '預設: 照裁示\n'
  } > "$D/gates.md"
  assert_eq "$(bash_fn st_open_gates_drive "$D")" "$want" "drive 計數（${note}）"
  assert_eq "$(bash_fn st_open_gates_blocking "$D")" "$stop" "Stop hook 計數（${note}）"
  assert_eq "$(bash_fn st_open_gates "$D")" 1 "看板計數不變（${note}）"
done <<ROWS
holds: no;$IN|0|0|引述裁示、原文在 inbox.md
holds: no;$TSV|0|0|引述裁示、原文在使用者裁示列
holds: no;ruling: push 完成 abcdefgh|1|1|原文只在代跑結果列
holds: no;ruling: 沒有人這樣說過的一句話喔|1|1|原文哪裡都沒有
holds: no;ruling: 工作樹|1|1|原文太短
holds: no|1|1|沒有 ruling 行
-|1|1|沒有 holds 行
建議: 照做|1|1|有建議的一般 gate
holds: no;$IN;建議: 照做|1|1|有建議時不能靠加一行躲過
holds: yes;$IN|1|1|只認 no
holds: no;$IN;type: approval|1|1|approval 只有人能答
holds: no;$IN;needs: run|1|1|needs: run 是代跑
holds: no;$IN;by: coordinator|1|1|by: coordinator 是代跑
ROWS

# 主殼與子殼各一個：只有一般 gate 算；子殼的引述裁示 gate 對主殼的 inbox.md
mkdir -p "$D/subs/api"
printf '## r\ntype: decision\nstatus: open\nholds: no\n%s\n' "$IN" > "$D/gates.md"
printf '## n\ntype: decision\nstatus: open\n' > "$D/subs/api/gates.md"
assert_eq "$(bash_fn st_open_gates_drive "$D")" 1 "子殼的一般 gate 照算"
assert_eq "$(bash_fn st_open_gates "$D")" 2 "看板兩個都算"
printf '## s\ntype: decision\nstatus: open\nholds: no\n%s\n' "$IN" > "$D/subs/api/gates.md"
assert_eq "$(bash_fn st_open_gates_drive "$D")" 0 "子殼的引述裁示 gate 對主殼的證據"

# answered 的不算
printf '## r\ntype: decision\nstatus: answered\n' > "$D/subs/api/gates.md"
assert_eq "$(bash_fn st_open_gates_drive "$D")" 0 "只剩引述裁示的 gate"

# Stop hook：tasks.md 有未勾 task、只有一個引述裁示 gate 開著 → 擋下說還有未勾 task；再加一般 gate → 放行
R="$(mk_repo demo)"
mk_change "$R" demo-card
printf 'prs:\n  - name: demo-card\n    status: in-progress\n' > "$R/openspec/workplan.yaml"
C="$R/openspec/changes/demo-card"
cp "$D/inbox.md" "$C/inbox.md"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
printf '## r\ntype: decision\nstatus: open\nholds: no\n%s\n預設: 照裁示\n' "$IN" > "$C/gates.md"
stop() { printf '{"cwd":"%s","stop_hook_active":false}' "$R" | CLAUDE_PLUGIN_ROOT="$OPSX_ROOT" bash "$OPSX_ROOT/hooks/openspec-stop-gate.sh" 2>/dev/null || true; }
out="$(stop)"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // "allow"')" block "只有引述裁示 gate 時 Stop hook 要擋：$out"
printf '%s' "$out" | jq -r '.reason' | grep -qF '沒勾' || fail "擋下要說還有未勾 task：$out"
printf '\n## n\ntype: decision\nstatus: open\n問題: 要選哪個\n' >> "$C/gates.md"
out="$(stop)"
assert_eq "$out" "" "有一般 gate 開著要放行（沒有輸出）：$out"

# grill skill：引述裁示的 gate 要加 holds: no，一般 gate 範本沒有 holds 行
G="$OPSX_ROOT/skills/grill/SKILL.md"
assert_grep 'Add a `holds: no` line to that gate so drive does not stop on it, and write `holds:` on no other gate.' "$G"
assert_grep 'Under it add `ruling: <the ruling, copied word for word from inbox.md or the decisions.tsv row>`' "$G"
sed -n '/^  ```$/,/^  ```$/p' "$G" | grep -q '^  holds:' && fail "一般 gate 範本不該有 holds 行"

echo "ruling-gate-drive ok"
