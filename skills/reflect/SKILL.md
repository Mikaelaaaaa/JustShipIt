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

When Read cannot open the transcript, whether it is too large, the permission is denied, or the file does not exist, extract it mechanically first: the command below keeps the text, each tool call's name and a trimmed input, and a trimmed head of each tool result, which the reviewers need to tell which skills the session used. The 400- and 300-character cuts are enough for the reviewers to see which skill or tool ran and whether it failed. Thinking blocks are dropped, because they are often longer than the conversation itself and would push the extracted file past the 2 MB limit below. Lines that are not valid JSON, such as a half line left by a killed session, are skipped. Inside autopilot the extraction command is denied, so do not run it yourself or rewrite it to get past the deny. Fill in every placeholder (`<path>`, `<session>`, `<size>` and `<absolute tmp dir>`) before you write the gate or the script. `<absolute tmp dir>` is the absolute value of your own `$TMPDIR` (for example `/tmp/claude-502`): whoever runs the command may have a different `$TMPDIR`, and you read back exactly that path.

When this pane works a card (the router line carries `autopilot：`), write this gate in the card's `gates.md`. Without a card, write the same command to `~/.local/state/opsx/reflect-extract.sh` with the Write tool and hand the user `! sh ~/.local/state/opsx/reflect-extract.sh`. A long command pasted into the prompt wraps, and a wrap before `>` leaves an empty file.

```
## reflect-extract
type: decision
status: open
needs: run
by: coordinator
問題: transcript 太大、權限被拒或檔案不存在，Read 打不開，照建議抽出對話內容嗎？跑完把指令輸出（含 EXTRACT_OK）貼進回答
已確認: transcript 在 <path>，<size> bytes（檔案不存在時寫「檔案不存在」）
選項: 照建議跑抽取 (Recommended) | 不跑，改用被審 agent 自述摘要
建議: jq -c -R 'fromjson? | select(.type=="user" or .type=="assistant") | {t: .type, c: ((.message.content // "") | if type=="string" then . else ([.[] | if .type=="text" then .text elif .type=="tool_use" then "[tool] \(.name) \(.input | tostring | .[0:400])" elif .type=="tool_result" then "[result\(if .is_error then " error" else "" end)] \(.content | tostring | .[0:300])" else empty end] | join("\n")) end)} | select(.c != "")' "<path>" > "<absolute tmp dir>/<session>-text.jsonl" && echo EXTRACT_OK
風險: 抽出的檔超過 2 MB 時不讀，改用自述摘要
預設: reflect 停在這裡等，不歸檔
```

In autopilot (archive's long-card reflect), stop and wait for that gate's answer; without a card, stop and wait for the user to say whether they ran the command. Do not run the reviewers on a summary first. Once the gate is answered or the user has run the command, Read `<absolute tmp dir>/<session>-text.jsonl` in parts with `offset` and `limit` and pass that file to the reviewers.

Only when the transcript cannot be used (no candidate matches the opening prompt, the gate is answered 不跑, the user does not run the command, the command fails, the reply (with a card, the gate's answer) shows no `EXTRACT_OK`, the extracted file is missing or empty, or it is larger than 2 MB), have the reviewed agent write a tight digest of the session instead, and open both the reviewers' input and the reflect result with `摘要來源：被審 agent 自述，未對照 transcript`.

## 2. Spawn three reviewers in parallel

One message, three `Task` calls, `subagent_type: generalPurpose`, agent mode (`readonly: false`). Reviewers need MCP access to look up the tickets, chat threads, and observability traces the transcript references, and readonly strips MCPs.

Each reviewer and the synthesizer run on the session model with `model` unset. (Upstream names a role line in its `pstack-models.mdc` rule per spawn; the defaults are kept in the table for diff traceability. This plugin has no model rule.) Pick each subagent's reasoning level for the job.

| Lens | Upstream role line | Upstream default `model` | Prompt template |
|---|---|---|---|
| Judgment | `reflect judgment, divergent, synthesizer` | `claude-opus-5-5-xhigh` | `references/judgment-reviewer.md` |
| Tooling | `reflect tooling` | `grok-4.7-xhigh-fast` | `references/tooling-reviewer.md` |
| Divergent | `reflect judgment, divergent, synthesizer` | `claude-opus-5-5-xhigh` | `references/divergent-reviewer.md` |

Pass each template verbatim, substituting the transcript path or digest where marked. Reviewers return findings in the `Task` response body.

## 3. Synthesize

One `Task` call, `subagent_type: generalPurpose`, `model` unset (upstream: the `reflect judgment, divergent, synthesizer` line, default `claude-opus-5-5-xhigh`), agent mode (`readonly: false`). It spot-verifies citations through MCP, and readonly strips MCPs. Pass `references/synthesizer.md` verbatim, with each reviewer's full output inlined where marked. It returns an Accepted / Rejected / Backlog list.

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
