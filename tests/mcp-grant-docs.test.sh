#!/usr/bin/env bash
# 協調者、apply 與 grants.md 對 MCP approval gate 的寫法。只證明文件寫了；內容對不對由 review 對照 design.md。
# 驗收：openspec/changes/lead-skill-mcp-grant/specs/mcp-grant-docs/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
LEAD="$OPSX_ROOT/skills/lead/SKILL.md"
APPLY="$OPSX_ROOT/skills/apply/SKILL.md"
GRANTS="$OPSX_ROOT/references/grants.md"
assert_file "$LEAD"
assert_file "$APPLY"
assert_file "$GRANTS"

section() { awk -v h="$1" '$0 == h {f=1; next} /^## /{f=0} f' "$2"; }
must() { printf '%s' "$1" | grep -qF -- "$2" || fail "$3 缺「$2」：$1"; }

# --- lead：MCP gate 的兩級授權 ---
ask="$(section '## 怎麼問 gate' "$LEAD")"
[ -n "$ask" ] || fail "lead skill 沒有 ## 怎麼問 gate"
mcp="$(printf '%s\n' "$ask" | grep -F 'mcp__<server>__<tool>')"
[ -n "$mcp" ] || fail "怎麼問 gate 沒有提到 mcp__<server>__<tool> 的那一條"
for k in '`--grant card`' '`--grant repo`' 'never `--grant this`' 'comma' '`mode: stopped`' '`interactive`' 'codex'; do
  must "$mcp" "$k" "MCP gate 那條"
done

# --- lead：九個 Bash 動作原句仍在，「其他 action」寫明 MCP 例外 ---
bash_rule="$(printf '%s\n' "$ask" | grep -F 'Add grant levels only when its `action:` is one the grant gate checks')"
[ -n "$bash_rule" ] || fail "九個 Bash 動作的授權原句不見了"
must "$bash_rule" 'push, mr, migrate, delete, install, rebase, external, env, test-path' "九個 Bash 動作原句"
must "$bash_rule" 'except a list of MCP tool names' "「其他 action 不帶 --grant」那句"

# --- lead：不合格的 MCP action 只給不准 ---
for k in 'only a 不准 option' 'only the server' 'wildcard' 'mixed with a Bash action' 'rewrite'; do
  must "$mcp" "$k" "不合格 MCP action"
done

# --- apply 第 5 列：MCP action 寫法，Bash 動作仍從 deny 訊息抄 ---
row5="$(grep -F '| 5 | Need the user?' "$APPLY")"
[ -n "$row5" ] || fail "apply skill 找不到第 5 列"
must "$row5" 'An `approval` gate also carries `action: <value>`, copied from the grant hook'"'"'s deny message' "apply 第 5 列原句"
for k in 'dontAsk denies an MCP tool' '`mcp__<server>__<tool>`' 'comma-separated' 'never stop at the server' 'never a wildcard' 'never mix in a Bash action'; do
  must "$row5" "$k" "apply 第 5 列 MCP 寫法"
done

# --- grants.md：三級原句仍在，MCP 只有兩級 ---
assert_grep '授權由人在 gate 上答（這次 / 這張卡 / 這個 repo 永遠）' "$GRANTS"
mcp_line="$(grep -F 'mcp__<server>__<tool>' "$GRANTS")"
[ -n "$mcp_line" ] || fail "grants.md 沒有 MCP 那一行"
for k in '只給「這張卡」與「這個 repo 永遠」' '不給「這次」' 'autopilot 的 claude pane'; do
  must "$mcp_line" "$k" "grants.md MCP 行"
done

echo ok
