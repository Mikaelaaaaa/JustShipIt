#!/usr/bin/env bash
# 協調者、apply 與 grants.md 對 MCP approval gate 的寫法。條件句整句比對，寫反或少一個條件就紅。
# 驗收：openspec/changes/lead-skill-mcp-grant/specs/mcp-grant-docs/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
LEAD="$OPSX_ROOT/skills/lead/SKILL.md"
APPLY="$OPSX_ROOT/skills/apply/SKILL.md"
GRANTS="$OPSX_ROOT/references/grants.md"
assert_file "$LEAD"
assert_file "$APPLY"
assert_file "$GRANTS"

section() { awk -v h="$1" '$0 == h {f=1; next} /^## /{f=0} f' "$2"; }
must() { printf '%s' "$1" | grep -qF -- "$2" || fail "$3 缺「$2」"; }

# --- lead：MCP gate 的兩級授權，沒有裸准 ---
ask="$(section '## 怎麼問 gate' "$LEAD")"
[ -n "$ask" ] || fail "lead skill 沒有 ## 怎麼問 gate"
mcp="$(printf '%s\n' "$ask" | grep -F 'mcp__<server>__<tool>')"
[ -n "$mcp" ] || fail "怎麼問 gate 沒有提到 mcp__<server>__<tool> 的那一條"
must "$mcp" 'its options are `--grant card`, `--grant repo` and 不准, never `--grant this` and never an approve option without `--grant`' "MCP gate 選項"
must "$mcp" 'When `--grant card` is not offered, say in the question that this card'"'"'s current pane cannot read a `--grant repo` grant and gets it only when the card is dispatched again as autopilot claude.' "拿不到 card 時講明"
must "$mcp" 'Offer `--grant card` only when the card is in dispatch.json with a mode other than `mode: stopped` or `interactive` and an agent other than codex (an entry with no agent is claude); `--grant repo` needs none of that.' "card 條件"

# --- lead：九個 Bash 動作原句仍在；「一定有准」與「其他 action」都寫明 MCP 例外 ---
bash_rule="$(printf '%s\n' "$ask" | grep -F 'Add grant levels only when its `action:` is one the grant gate checks')"
[ -n "$bash_rule" ] || fail "九個 Bash 動作的授權原句不見了"
must "$bash_rule" 'push, mr, migrate, delete, install, rebase, external, env, test-path' "九個 Bash 動作原句"
must "$bash_rule" 'An approval gate always has an approve option (准) and a 不准 option, both passed without `--grant`, except an MCP gate (next bullet), which has no approve option without `--grant`.' "「一定有准」那句"
must "$bash_rule" '`merge`, any other action except a list of MCP tool names, or no `action:` gets no `--grant` at all.' "「其他 action 不帶 --grant」那句"

# --- lead：不合格的 MCP action 只給不准，觸發條件跟 mcpgrant.parse 一樣看任一值 ---
must "$mcp" 'An approval gate is an MCP gate when any comma-separated value of its `action:` starts with `mcp__`.' "MCP gate 觸發條件"
must "$mcp" 'When any value is not a full tool name (only the server, a wildcard, an empty value, or a Bash action mixed in, as in `push, mcp__x__y`), the only answer is 不准, and AskUserQuestion needs at least two options, so the gate stays out of the pop-up: list it in block ① with the line `! opsx answer <card> --gate <id> 不准，請把 action: 改寫成完整工具名 mcp__<server>__<tool>`.' "不合格 MCP action"
reread="$(printf '%s\n' "$ask" | grep -F 'Each time the pop-up returns')"
must "$reread" 'except a `needs: run` gate, an MCP gate whose `action:` is not a list of full tool names, and a `waits-on` gate whose card has not merged.' "pop-up 回來後重讀的例外"

# --- apply 第 5 列：MCP action 寫法，Bash 動作仍從 deny 訊息抄 ---
row5="$(grep -F '| 5 | Need the user?' "$APPLY")"
[ -n "$row5" ] || fail "apply skill 找不到第 5 列"
must "$row5" 'An `approval` gate also carries `action: <value>`, copied from the grant hook'"'"'s deny message' "apply 第 5 列原句"
must "$row5" 'When dontAsk denies an MCP tool there is no such message to copy: write the full name of the denied tool, `mcp__<server>__<tool>`, and when one piece of work needs several, put them comma-separated in the same gate; never stop at the server, never a wildcard, never mix in a Bash action.' "apply 第 5 列 MCP 寫法"
must "$row5" 'The board then offers this card (only for an autopilot claude card) and this repo, never this time.' "apply 第 5 列看板選項"

# --- grants.md：三級原句仍在，MCP 只有兩級 ---
assert_grep '授權由人在 gate 上答（這次 / 這張卡 / 這個 repo 永遠）' "$GRANTS"
assert_grep '^MCP 工具（`mcp__<server>__<tool>`，一次一支完整工具名）只給「這張卡」與「這個 repo 永遠」，不給「這次」；只有 autopilot 的 claude pane 讀得到這個授權。$' "$GRANTS"

echo ok
