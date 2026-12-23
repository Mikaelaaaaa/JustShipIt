#!/usr/bin/env bash
# 引述使用者裁示的 gate（holds: no、沒有 建議:）不讓 drive 停；看板與 Stop hook 照舊算它。
# 驗收：openspec/changes/open-tasks-hidden-by-mr/specs/ruling-gate-drive/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

bash_fn() { ( source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/stage.sh"; "$@" ); }
D="$FX/card"; mkdir -p "$D"

# 每列：<holds 行，- 是沒有>|<建議 行，- 是沒有>|<drive 數到幾個>|<備註>
while IFS='|' read -r holds advice want note; do
  {
    printf '## g\ntype: decision\nstatus: open\n問題: 照裁示？\n'
    [ "$holds" = - ] || printf '%s\n' "$holds"
    [ "$advice" = - ] || printf '%s\n' "$advice"
    printf '預設: 照裁示\n'
  } > "$D/gates.md"
  assert_eq "$(bash_fn st_open_gates_drive "$D")" "$want" "drive 計數（${note}）"
  assert_eq "$(bash_fn st_open_gates "$D")" 1 "看板計數不變（${note}）"
done <<'ROWS'
holds: no|-|0|引述裁示的 gate
-|-|1|沒有 holds 行
-|建議: 照做|1|有建議的一般 gate
holds: no|建議: 照做|1|有建議時不能靠加一行躲過
holds: yes|-|1|只認 no
ROWS

# 主殼與子殼各一個：只有一般 gate 算
mkdir -p "$D/subs/api"
printf '## r\ntype: decision\nstatus: open\nholds: no\n' > "$D/gates.md"
printf '## n\ntype: decision\nstatus: open\n' > "$D/subs/api/gates.md"
assert_eq "$(bash_fn st_open_gates_drive "$D")" 1 "子殼的一般 gate 照算"
assert_eq "$(bash_fn st_open_gates "$D")" 2 "看板兩個都算"

# answered 的不算
printf '## r\ntype: decision\nstatus: answered\n' > "$D/subs/api/gates.md"
assert_eq "$(bash_fn st_open_gates_drive "$D")" 0 "只剩引述裁示的 gate"

# grill skill：引述裁示的 gate 要加 holds: no，一般 gate 範本沒有 holds 行
G="$OPSX_ROOT/skills/grill/SKILL.md"
assert_grep 'Add a `holds: no` line to that gate so drive does not stop on it, and write `holds:` on no other gate.' "$G"
sed -n '/^  ```$/,/^  ```$/p' "$G" | grep -q '^  holds:' && fail "一般 gate 範本不該有 holds 行"

echo "ruling-gate-drive ok"
