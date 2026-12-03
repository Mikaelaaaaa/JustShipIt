#!/usr/bin/env bash
# PreToolUse (Bash): in a session whose settings carry OPSX_VITEST_QUEUE=1 (dispatch sets it for the repos listed in
# the state dir's config.toml vitest_queue_repos), a vitest command is rewritten to `opsx vitest-queue '<command>'`,
# which waits for the machine-wide vitest lock before running it.
# Only the shapes the dispatch allow list already lets through are rewritten (pnpm test, pnpm test:<script>, pnpm vitest, npx vitest,
# optionally after TEST_DATABASE_URL=), and only with no shell metacharacters: the rewritten command is allowed as
# `opsx …`, so wrapping anything wider would let it past the allow list. The rewritten call gets the Bash tool's
# maximum timeout (600000 ms): waiting for the lock plus the run itself often outlasts the default two minutes.
set -euo pipefail
[ "${OPSX_VITEST_QUEUE:-}" = 1 ] || exit 0

INPUT="$(cat)"
COMMAND="$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty')"
plain=$'[^;&|`$()<>\\\n]'
# pnpm test:<script>（test:ring0 這類，底下也是 vitest）同樣在 allow 清單的 pnpm test 字首內
re="^(TEST_DATABASE_URL=${plain}*[[:blank:]]+)?(pnpm[[:blank:]]+(test(:[A-Za-z0-9_.-]+)?|vitest)|npx[[:blank:]]+vitest)([[:blank:]]${plain}*)?\$"
[[ "$COMMAND" =~ $re ]] || exit 0

printf '%s' "$INPUT" | jq --arg c "opsx vitest-queue $(printf '%q' "$COMMAND")" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "allow",
    updatedInput: (.tool_input | .command = $c | .timeout = 600000)
  }
}'
