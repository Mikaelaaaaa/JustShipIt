---
name: reflect
description: Spawn three parallel review subagents over the active transcript, surface learnings, and route each to a concrete edit on an existing skill. Use when the user says reflect.
disable-model-invocation: true
---

# Reflect

In Claude Code, read [the Claude Code adapter](../../references/harness-claude-code.md) once per session before you follow this skill. It maps the Cursor names in pstack skills to Claude Code.

Mine the current conversation for durable learnings, then route them into skill edits.

Invoke when the user says "reflect" or "/reflect". Skip when the conversation is trivial, off-topic, or already covered by an existing skill the parent followed correctly. One-offs are not learnings.

## 1. Locate the active transcript

Before fanning out, find this conversation's transcript under `$CLAUDE_CONFIG_DIR/projects/<slug>/` (`~/.claude/projects/<slug>/` only when `CLAUDE_CONFIG_DIR` is not set); the slug rule is in the Paths table of the adapter. Do not glob across `projects/*/`. That crosses workspace boundaries and reads private chats from unrelated projects.

The transcript is named after the session id, so look for that file first. Read does not expand environment variables, so check it with Bash:

```bash
ls "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/$CLAUDE_CODE_SESSION_ID.jsonl"
```

Only when `CLAUDE_CODE_SESSION_ID` is not set or that file does not exist, list the candidates:

```bash
ls -t "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>/"*.jsonl 2>/dev/null | head -10
find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/<slug>" -path '*/subagents/*.jsonl' -type f -print0 2>/dev/null | perl -0ne 'chomp; push @f, [-M $_, $_]; END { print "$_->[1]\n" for sort { $a->[0] <=> $b->[0] } @f }' | head -10
```

The first line lists session files (`<session>.jsonl`), the second subagent files (`<session>/subagents/<child>.jsonl`), ten of each, so many newer subagent files never push the session out of the list. The second line sorts every subagent file by modification time in one pass; `-exec ls -t {} +` would sort each batch `find` hands it on its own, so with many files the first ten are not the newest. `find` prints nothing when no subagents folder exists, where a glob would stop zsh with `no matches found`. A transcript opens with data lines such as `last-prompt` and `mode`, with meta user lines such as `<local-command-caveat>`, and with tag lines that Claude Code writes for local commands and `!` commands, such as `<command-name>`, `<local-command-stdout>` and `<bash-input>`. The command below skips every user line that starts with `<`, except a slash command's `<command-message>` line. An opening prompt that itself starts with `<` is skipped too and cannot be matched. So for each candidate print the first line of its first real user message, whether its content is a string or an array of blocks:

```bash
jq -r -R 'fromjson? | select(.type=="user" and .isMeta != true) | (.message.content // "") | if type=="string" then . else ([.[] | select(.type=="text") | .text] | join("\n")) end | sub("^\\s+";"") | select(. != "" and (startswith("<") and (startswith("<command-message>") | not) | not))' "<candidate>" | head -1
```

Take the file whose printed line is the first line of the opening prompt. A session opened with a slash command prints `<command-message>` and the command's name instead of what was typed, so compare the command's name. When several candidates print the same line, take the one `ls -t` listed first, the newest. When Read can open it, pass that file to the reviewers.

When Read cannot open the transcript, whether it is too large, the permission is denied, or the file does not exist, extract it mechanically first: the command below keeps the text, each tool call's name and a trimmed input, and a trimmed head of each tool result, which the reviewers need to tell which skills the session used. The 400- and 300-character cuts are enough for the reviewers to see which skill or tool ran and whether it failed. Thinking blocks are dropped, because they are often longer than the conversation itself and would push the extracted file past the 2 MB limit below. Lines that are not valid JSON, such as a half line left by a killed session, are skipped.

**Does this pane work a card?** It does when the newest router line names one: the parallel-flow line carries `卡 <card slug>`, as in `opsx 平行流程：reflect · 卡 <card slug> · Read …`, or the main-flow line `opsx：<stage> · <card slug> · …` carries it right after the stage, as it does when archive reads this skill directly. `沒有對到卡` in that place names no card. The dispatch mode (`autopilot：`, `interactive：` or none) does not decide it. `<card slug>` is the card name on the router line, not the projects-folder `<slug>` above. The card's folder follows `st_card_dir` in `bin/lib/stage.sh`: a card slug `<main>--<sub>` is the sub-change folder `<main checkout>/openspec/changes/<main>/subs/<sub>/`, and any other card slug is `<main checkout>/openspec/changes/<card slug>/`, both in the main checkout because a dispatch worktree has no `openspec/`.

When this pane works a card, run `opsx transcript-extract <card slug> --prompt '<first line of the opening prompt>'` as its own Bash command. It picks the transcript of the card's worktree by the same rule as above, the newest one whose first real user message matches that line (for a slash command, its name), and the newest of all when none matches, runs the same extraction on it, writes it under the opsx state directory and prints one line, the path of the extracted file. Read the file at the path it prints, in parts with `offset` and `limit`, and pass that file to the reviewers. When it exits non-zero, it found no transcript for the card, as for a card that was never dispatched or a `<main>--<sub>` card: when the router line has `autopilot：`, go straight to the fallback below; otherwise extract this session's transcript with `! sh` as in the next paragraph.

Without a card, and on a card whose `opsx transcript-extract` exits non-zero, extract this session's transcript with `! sh`. When the router line has `autopilot：`, skip the `! sh` steps (the rest of this paragraph, the command below and the wait after it): nobody is at the pane to run the command, so do not hand the `! sh` and do not stop; go straight to the fallback below. Otherwise write the command below to `~/.local/state/opsx/reflect-extract.sh` with the Write tool, filling in every placeholder (`<path>`, `<session>` and `<absolute tmp dir>`) first, and hand the user `! sh ~/.local/state/opsx/reflect-extract.sh`. `<absolute tmp dir>` is the absolute value of your own `$TMPDIR` (for example `/tmp/claude-502`): the user's shell may have a different `$TMPDIR`, and you read back exactly that path. A long command pasted into the prompt wraps, and a wrap before `>` leaves an empty file.

```
jq -c -R 'fromjson? | select(.type=="user" or .type=="assistant") | {t: .type, c: ((.message.content // "") | if type=="string" then . else ([.[] | if .type=="text" then .text elif .type=="tool_use" then "[tool] \(.name) \(.input | tostring | .[0:400])" elif .type=="tool_result" then "[result\(if .is_error then " error" else "" end)] \(.content | tostring | .[0:300])" else empty end] | join("\n")) end)} | select(.c != "")' "<path>" > "<absolute tmp dir>/<session>-text.jsonl" && echo EXTRACT_OK
```

Unless the router line has `autopilot：`, stop and wait for the user to say whether they ran it. Do not run the reviewers on a summary first. Once the user has run it, Read `<absolute tmp dir>/<session>-text.jsonl` in parts with `offset` and `limit` and pass that file to the reviewers.

Only when the transcript cannot be used (no candidate matches the opening prompt, `opsx transcript-extract` exits non-zero and the router line has `autopilot：`, Read cannot open the transcript and the router line has `autopilot：` and names no card, the user does not run the command, the command fails or its output shows no `EXTRACT_OK`, the extracted file is missing or empty, or it is larger than 2 MB), fall back to a summary in one of the two ways below.

When this pane works a card, look for the card's `report.md`, `decisions.tsv`, `gates.md` and `tasks.md` in the card's folder and, when that folder has a `subs/` folder, in each `subs/<sub>/` folder under it as well. Pass the three reviewers the absolute paths of these files (pass only those that exist), plus a short digest the reviewed agent writes, and tell them to Read each file in parts with `offset` and `limit`. Open both the reviewers' input and the reflect result with `摘要來源：卡的 <the files you passed> 與被審 agent 自述，未對照 transcript`, listing only the files you passed. When none of the four exists in any folder you looked in, have the reviewed agent write a tight digest of the session instead, and open both with `摘要來源：找不到卡的紀錄（找過 <every folder you looked in>），被審 agent 自述，未對照 transcript`, listing the card's folder and every `subs/<sub>/` folder you looked in, so a wrong folder shows in the label.

Without a card, have the reviewed agent write a tight digest of the session instead, and open both the reviewers' input and the reflect result with `摘要來源：被審 agent 自述，未對照 transcript`.

## 2. Spawn three reviewers in parallel

One message, three `Task` calls, `subagent_type: generalPurpose`, agent mode (`readonly: false`). Reviewers need MCP access to look up the tickets, chat threads, and observability traces the transcript references, and readonly strips MCPs.

Each reviewer and the synthesizer run on the session model with `model` unset. (Upstream names a role line in its `pstack-models.mdc` rule per spawn; the defaults are kept in the table for diff traceability. This plugin has no model rule.) Pick each subagent's reasoning level for the job.

| Lens | Upstream role line | Upstream default `model` | Prompt template |
|---|---|---|---|
| Judgment | `reflect judgment, divergent, synthesizer` | `claude-opus-5-5-xhigh` | `references/judgment-reviewer.md` |
| Tooling | `reflect tooling` | `grok-4.7-xhigh-fast` | `references/tooling-reviewer.md` |
| Divergent | `reflect judgment, divergent, synthesizer` | `claude-opus-5-5-xhigh` | `references/divergent-reviewer.md` |

Pass each template verbatim. Put the transcript path, or the path of the extracted file, in `<ABSOLUTE_PATH>`. On the card fallback of §1, put the absolute paths of the card files you passed in `<ABSOLUTE_PATH>`, one per line, sub-change files included, and the §1 label followed by the short digest in `<DIGEST IF FILE PATH UNAVAILABLE>`. On a fallback with no card files, leave `<ABSOLUTE_PATH>` empty and put the §1 label followed by the digest in `<DIGEST IF FILE PATH UNAVAILABLE>`. Reviewers return findings in the `Task` response body.

## 3. Synthesize

One `Task` call, `subagent_type: generalPurpose`, `model` unset (upstream: the `reflect judgment, divergent, synthesizer` line, default `claude-opus-5-5-xhigh`), agent mode (`readonly: false`). It spot-verifies citations through MCP, and readonly strips MCPs. Pass `references/synthesizer.md` verbatim, with each reviewer's full output inlined where marked. On the card fallback of §1, put the §1 label on its own line right above `Reviewer outputs:`, so the synthesizer applies its card-record rule. It returns an Accepted / Rejected / Backlog list.

## 4. Structural enforcement check

Move any Accepted item that a lint rule, script, metadata flag, or runtime check would enforce more reliably to Backlog. See the **encode-lessons-in-structure** principle skill.

## 5. Apply

Present the synthesizer's full Accepted / Rejected / Backlog output and wait for explicit approval before applying any Accepted edit. The user picks the subset and may redirect routings. Skill changes affect every future agent in the org. Do not auto-apply.

File each Backlog item to your team's devex or backlog tracker without waiting. Only the Accepted list waits for approval.

The skills to edit are opsx-workflow's own, under `<pstack>/skills/<skill>/` and `<pstack>/references/`. Before approval, show the destination path. Never edit the upstream plugin cache (`~/.claude/plugins/cache/`, `~/.claude-work/plugins/cache/`). A skill that `UPSTREAM.md` lists as copied gets a new row note describing the edit. Never open a PR or push.

Follow each approved row's Routing exactly:

- Trivial existing-skill edit (a one-line bullet, a tightened sentence, a stale fact corrected): the parent does it directly.
- Substantive existing-skill edit (a new section, a new pattern table, more than ~10 lines): hand to the `skill-creator` skill and run its draft / test / iterate loop.
- `tune description: <skill path>` (the skill exists but didn't trigger when it should have): hand to `skill-creator` and run its description-optimization loop.
- `new skill via skill-creator: <kebab-name>`: hand creation to `skill-creator`. Do not invent the shape ad hoc.

If your environment ships a SKILL.md validator, run it on every touched skill before declaring done.

## 6. Summarize for the user

Short list, no preamble:

- Edits applied: `<skill path>`. What changed, one line each.
- New skills created: `<skill path>`. One line each (rare).
- Backlog filed to the devex tracker: `<issue title>` (`<tags>`). One line each.
- Dropped: one line per rejected finding + reason from the synthesizer.
