#!/usr/bin/env bash
# transcript slug 規則只寫在 adapter 的 Paths 表，其他 skill 只指向它。
# 驗收：openspec/changes/reflect-slug-copy/specs/slug-rule-single-source/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

has() { grep -qF -- "$1" "$2" || fail "'$1' not in $2: $(cat "$2")"; }
lacks() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $2: $(cat "$2")"; }
scan() { (cd "$1" && grep -rlE '(changed|replaced|converted) (to|with|by) .-.' skills references | sort); }

# 驗收：slug 規則只寫在 adapter（正例）
assert_eq "$(scan "$OPSX_ROOT")" "references/harness-claude-code.md" "slug 規則抄本"

# 驗收：別處出現 slug 規則抄本就變紅（反例）
mkdir -p "$FX/copy/skills/x" "$FX/copy/references"
cp "$OPSX_ROOT/references/harness-claude-code.md" "$FX/copy/references/"
echo 'the slug is the workspace path with each `/` and `.` changed to `-`' > "$FX/copy/skills/x/SKILL.md"
[ "$(scan "$FX/copy")" != "references/harness-claude-code.md" ] || fail "fixture 的抄本沒被掃到"
scan "$FX/copy" | grep -qxF 'skills/x/SKILL.md' || fail "掃描沒列出 skills/x/SKILL.md: $(scan "$FX/copy")"
mkdir -p "$FX/copy/skills/y"
echo 'the slug is the workspace path with each `/` and `.` replaced with `-`' > "$FX/copy/skills/y/SKILL.md"
scan "$FX/copy" | grep -qxF 'skills/y/SKILL.md' || fail "換句話說的抄本沒被掃到: $(scan "$FX/copy")"

# 驗收：找 transcript 的 skill 指向 adapter 的 Paths 表（正例）
R1="$FX/reflect-step1"
awk '/^## 1\. Locate the active transcript/{on=1;next} /^## /{on=0} on' "$OPSX_ROOT/skills/reflect/SKILL.md" > "$R1"
[ -s "$R1" ] || fail "reflect 沒有「## 1. Locate the active transcript」一節"
has 'Paths table' "$R1"
lacks 'changed to `-`' "$R1"

E6="$FX/eval-step6"
grep -F '6. **Verify the chain from transcripts, not self-report.**' "$OPSX_ROOT/skills/apply/references/playbooks/eval.md" > "$E6"
[ -s "$E6" ] || fail "eval playbook 沒有步 6「Verify the chain from transcripts」"
has 'Paths table' "$E6"
has '../../../../references/harness-claude-code.md' "$E6"
[ -f "$OPSX_ROOT/skills/apply/references/playbooks/../../../../references/harness-claude-code.md" ] || fail "eval.md 指向 adapter 的相對路徑解析不到"
lacks 'changed to `-`' "$E6"

# 驗收：reflect 段落刪抄本時保留其他句子（反例）
has '$CLAUDE_CONFIG_DIR/projects/<slug>/' "$R1"
has 'ls -t' "$R1"
has 'Do not glob across `projects/*/`' "$R1"

echo ok
