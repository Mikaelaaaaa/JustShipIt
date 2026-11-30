#!/usr/bin/env bash
# 找 transcript 的 skill 根目錄跟著 CLAUDE_CONFIG_DIR，slug 規則只引 adapter。
# 驗收：openspec/changes/transcript-root-config-dir/specs/transcript-root/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

has() { grep -qF -- "$1" "$2" || fail "'$1' not in $2: $(cat "$2")"; }
lacks() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $2: $(cat "$2")"; }

P1="$FX/pickup-step1"
grep -E '^1\. Locate the prior trail' "$OPSX_ROOT/skills/pickup/SKILL.md" > "$P1"
[ -s "$P1" ] || fail "pickup 沒有步 1「Locate the prior trail」"

AUD="$FX/show-me-audit"
awk '/^## Audit the log against the transcript/{on=1;next} /^## /{on=0} on' "$OPSX_ROOT/skills/show-me-your-work/SKILL.md" > "$AUD"
[ -s "$AUD" ] || fail "show-me-your-work 沒有「Audit the log against the transcript」一節"

# 驗收：pickup／show-me-your-work 的 transcript 目錄看 CLAUDE_CONFIG_DIR（正例）
has '$CLAUDE_CONFIG_DIR/projects/<slug>/' "$P1"
has '`~/.claude/projects/<slug>/` only when `CLAUDE_CONFIG_DIR` is not set or empty' "$P1"
has 'ls -t "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/"*.jsonl' "$P1"
has 'CLAUDE_CODE_SESSION_ID' "$P1"
has 'ls -t "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/"*.jsonl' "$AUD"
has '$CLAUDE_CODE_SESSION_ID.jsonl' "$AUD"
has '$CLAUDE_CONFIG_DIR/projects/<slug>/' "$AUD"
has '`~/.claude/projects/<slug>/` only when `CLAUDE_CONFIG_DIR` is not set or empty' "$AUD"

# 驗收：不再寫死 ~/.claude/projects 當唯一根目錄（反例）
lacks '~/.claude/projects/*/' "$P1"
lacks '~/.claude/projects/*/' "$AUD"
has '`projects/*/`' "$P1"
has '`projects/*/`' "$AUD"

# 驗收：pickup 指向 adapter 的 Paths 表（正例）、pickup 不留 slug 抄本（反例）
has 'Paths table' "$P1"
has '../../references/harness-claude-code.md' "$P1"
lacks 'changed to `-`' "$P1"
lacks 'the slug is' "$P1"
lacks '-Users-you-' "$P1"
! grep -qE '(changed|replaced|converted) (to|with|by) .-.' "$P1" || fail "pickup 步 1 還有 slug 換字規則：$(cat "$P1")"

# UPSTREAM.md 的 show-me-your-work 列跟著寫新路徑
U="$FX/upstream-show-me"
grep -F '| `skills/show-me-your-work/SKILL.md` |' "$OPSX_ROOT/UPSTREAM.md" > "$U"
[ -s "$U" ] || fail "UPSTREAM.md 沒有 show-me-your-work 那列"
has 'CLAUDE_CONFIG_DIR' "$U"
has '沒設或是空字串' "$U"

echo ok
