#!/usr/bin/env bash
# PreToolUse hook: block dangerous git operations + credential leak scanning
# Covers: push to main, force push, AI attribution, .env staging, credential leaks
set -euo pipefail

INPUT=$(cat)
COMMAND=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)
[[ -z "$COMMAND" ]] && exit 0

deny() {
  jq -n --arg reason "$1" '{
    "hookSpecificOutput": {
      "hookEventName": "PreToolUse",
      "permissionDecision": "deny",
      "permissionDecisionReason": $reason
    }
  }'
  exit 0
}

# 判斷「是不是 git push / add / commit」只看會執行的部分；引號與 heredoc 內的字樣不算。push 的旗標讀正規化後的文字，其餘仍讀原始 COMMAND。
SKELETON=$(printf '%s' "$COMMAND" | perl "$(dirname "${BASH_SOURCE[0]}")/cmd-skeleton.pl") || deny "perl failed, cannot read the command skeleton. Make sure perl works."
# git 與子命令之間可以夾全域選項（-C、-c、--git-dir 等），樣式跟 hooks/opsx-grant-gate.sh 共用
source "$(dirname "${BASH_SOURCE[0]}")/_git-re.sh"
CMD_AT='(^|\s|&&|\|\||;)'

OPSX_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPSX_STATE_DIR="${OPSX_STATE_DIR:-$HOME/.local/state/opsx}"
CWD=$(echo "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)
CWD="${CWD:-$PWD}"   # same rule as hook_cwd in hooks/_lib.sh

# GIT_TARGETS: the repo each `git push` / `git commit` segment acts on, one
# "<subcommand>US<dir>US<git-dir>US<git env vars>US<takes work tree>US<work tree>US<segment>" line per segment (US is \x1f):
# the cd, pushd and -C before it pile up from the session cwd. An empty dir means the hook cannot work it out, and such a
# segment is denied rather than checked against the cwd. "takes work tree" is 1 when the commit picks up changes from the
# work tree as it runs (-a, paths, -i, -o, -p, unknown options); work tree is the --work-tree path, ? when it cannot be read.
load_git_targets() { # <subcommand>
  [[ -n "${GIT_TARGETS+set}" ]] && return 0
  # shellcheck source=/dev/null
  source "$OPSX_ROOT/bin/lib/python.sh"
  opsx_python_load || deny "git $1: cannot find python to read the git target. $OPSX_PY_ERR"
  # --subshells keeps $(…), bash -c and eval strings wrapped, so a cd inside them is not taken for an outer cd
  GIT_TARGETS=$(printf '%s' "$COMMAND" | perl "$OPSX_ROOT/hooks/cmd-skeleton.pl" --subshells \
    | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" gitdirs "$CWD") \
    || deny "git $1: perl or python failed (cmd-skeleton.pl --subshells, cmdsegments.py gitdirs), cannot read the git target."
}

# Segments whose repo cannot be worked out are denied only after the known ones are checked, so a known main/master
# push is reported as such.
deny_unknown_target() { # <subcommand> <segment>
  [[ -z "$2" ]] || deny "git $1: cannot work out which repo this segment acts on: $2 (a variable, quoted path with spaces, ~, cd -, a glob, a relative cd that does not start with ./ or ../ (CDPATH can send it elsewhere), cd with two arguments, pushd +N or -N, chdir or cd -q / -s / -e / -@ before ; or a newline (one of bash and zsh rejects it, so the shell may stay where it was), git run through another command, or a command that changes directory in a way the hook does not follow: only a plain cd at the start of a segment joined by && ; or newlines is followed, not one inside if / for / while / { }, after || or in a pipeline, the background, a subshell, eval or source). Write the repo path literally with git -C, write a cd path as absolute or starting with ./, use a path without spaces, or split the command so the cd runs on its own."
}

# GIT_DIR and friends point git at another HEAD or index than the one the hook would read, so the segment is denied.
deny_git_env() { # <subcommand> <variables> <segment>
  [[ -z "$2" ]] || deny "git $1: $2 is set for this segment, so the push and credential checks cannot tell which repo it acts on: $3. Drop $2 and name the repo with git -C <repo> or git --git-dir=<repo>/.git."
}

# Runs git on the segment's target: its --git-dir when it has one, otherwise the directory. With --git-dir and no
# --work-tree, git takes the directory it runs in as the work tree, so it runs from the segment's directory too.
git_at() { # <dir> <git-dir> <git args...>
  git -C "$1" ${2:+--git-dir="$2"} "${@:3}"
}

# Appends one diff of the segment's target to the named variable. A failed git diff is denied: an empty result would
# skip the scan. git's stderr goes only into the deny reason, so warnings are not scanned and diff text never lands in
# the reason; on a failure git runs once more just to read its stderr.
add_diff() { # <variable> <dir> <git-dir> <segment> <git args...>
  local out
  if ! out=$(git_at "$2" "$3" "${@:5}" 2>/dev/null); then
    deny "git commit: the credential scan could not read the changes of ${3:-$2}, git said: $(git_at "$2" "$3" "${@:5}" 2>&1 >/dev/null) (segment: $4)"
  fi
  printf -v "$1" '%s%s\n' "${!1}" "$out"
}

# A target that is not a git repo would silently skip the branch check and the credential scan; the session cwd
# itself is exempt, since outside a repo git fails on its own.
require_target_repo() { # <dir> <git-dir> <subcommand> <segment>
  [[ -z "$2" && "$1" == "$CWD" ]] && return 0
  git_at "$1" "$2" rev-parse --git-dir >/dev/null 2>&1 \
    || deny "git $3: the target ${2:-$1} is not a git repo, so the push and credential checks cannot read it: $4. Write the repo path literally."
}

# ── Block push to main/master ──
if echo "$SKELETON" | grep -qE "${CMD_AT}${GIT_PUSH}(\\s|\$)"; then
  load_git_targets push
  FOUND=0
  UNKNOWN=""
  ENV_VARS=""
  ENV_SEG=""
  while IFS=$'\x1f' read -r sub dir gitdir env _ _ seg; do
    [[ "$sub" == push ]] || continue
    FOUND=1
    if [[ -n "$env" && -z "$ENV_VARS" ]]; then ENV_VARS="$env"; ENV_SEG="$seg"; fi
    if [[ -z "$dir" ]]; then UNKNOWN="${UNKNOWN:-$seg}"; continue; fi
    require_target_repo "$dir" "$gitdir" push "$seg"
    BRANCH=$(git_at "$dir" "$gitdir" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
    if [[ "$BRANCH" == "main" || "$BRANCH" == "master" ]]; then
      deny "Do not push directly to main/master. Create a feature branch and open a PR."
    fi
  done <<< "$GIT_TARGETS"
  deny_git_env push "$ENV_VARS" "$ENV_SEG"
  deny_unknown_target push "$UNKNOWN"
  [[ "$FOUND" == 1 ]] || deny "git push: cannot find the git push segment in the command, so the checks cannot tell which repo it acts on. Split the command up."
  # 照 shell 解析參數的方式去引號、併續行後再比對，引號與反斜線藏不住 push 的參數（跟 hooks/opsx-grant-gate.sh 的 cmd_l3norm 同一套）
  HOOK_DIR="$(dirname "${BASH_SOURCE[0]}")"
  NORM_DEFAULT=$(printf '%s' "$COMMAND" | perl "$HOOK_DIR/cmd-containers.pl" | perl "$HOOK_DIR/cmd-normalize.pl") || deny "perl failed, cannot normalize the command. Make sure perl works."
  NORM_KEEP=$(printf '%s' "$COMMAND" | perl "$HOOK_DIR/cmd-containers.pl" | perl "$HOOK_DIR/cmd-normalize.pl" --keep-space) || deny "perl failed, cannot normalize the command. Make sure perl works."
  NORM="${NORM_DEFAULT}"$'\n'"${NORM_KEEP}"
  # 同一段 push 內，refspec 目標是 main / master 才算；分支名只含 main 片段、push 以外的 main 字樣不算（hooks/opsx-grant-gate.sh 同一條）
  push_main="${GIT_PUSH}"'\b[^;&|]*[[:space:]:+"'"'"'](refs/heads/)?(main|master)([^A-Za-z0-9._/:-]|$)'
  if printf '%s\n' "$NORM" | grep -qE "$push_main"; then
    deny "Do not push directly to main/master. Create a feature branch and open a PR."
  fi
  # Block force push：只看同一段 push 的參數，後面串的指令自己的 -f 不算；2>&1、&>file 這類重導向裡的 & 不是分段。
  # --force、含 f 的短選項組合（-uf、-fu）、+ 開頭的 refspec 都是強制推送；--force-with-lease、--force-if-includes 不是
  if printf '%s\n' "$NORM" | grep -qE "${GIT_PUSH}([[:space:]]([^;&|]|>&|&>)*)?[[:space:]](--force|-[a-zA-Z]*f[a-zA-Z]*|\\+[^[:space:]]+)([[:space:]]|\$)"; then
    deny "Force push is blocked. Use --force-with-lease if you must overwrite remote history."
  fi
fi

# ── Block git add of .env files ──
if echo "$SKELETON" | grep -qE "${CMD_AT}${GIT_PRE}add(\\s|\$)"; then
  if echo "$COMMAND" | grep -E '\.(env|env\.local|env\.docker)(\s|$)' | grep -qv 'example'; then
    deny "Adding .env files is blocked. Only .env.example files should be committed."
  fi
fi

# ── Block commits with AI attribution ──
if echo "$SKELETON" | grep -qE "${CMD_AT}${GIT_PRE}commit(\\s|\$)"; then
  # Only the attribution forms count: a trailer line starting with Co-Authored-By / Generated with that names
  # Claude or Anthropic, or --author / --trailer / GIT_AUTHOR_NAME / GIT_COMMITTER_NAME carrying those names.
  # Prose that merely mentions them, and paths like /private/tmp/claude-502/x, are not attribution.
  # shortcut: [已評估] a trailer line is recognised by its first word right after a quote or line start; fine as an accident guard, parsing -m values would not stop -F <file> or an editor message, so deliberate evasion is the commit-msg hook's job
  NAMES='(claude|anthropic)'
  VALUE='("[^"]*|'"'"'[^'"'"']*|[^[:space:]"'"'"']*)'
  # A trailer line starts after a quote, a real newline, or a literal \n / \r (printf, echo -e, $'…'); leading blanks are allowed.
  if echo "$COMMAND" | grep -iqE "(^|[\"']|\\\\n|\\\\r)[[:space:]]*(co-authored-by|generated with).*${NAMES}" \
    || echo "$COMMAND" | grep -iqE "(--author|--trailer)[= ]+${VALUE}${NAMES}" \
    || echo "$COMMAND" | grep -iqE "GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL)=${VALUE}${NAMES}"; then
    deny "Commit must not carry an AI attribution (Co-Authored-By / Generated with / author naming Claude or Anthropic)."
  fi
fi

# ── Credential leak scan on commit ──
if echo "$SKELETON" | grep -qE "${CMD_AT}${GIT_PRE}commit(\\s|\$)"; then
  load_git_targets commit
  FOUND=0
  UNKNOWN=""
  STAGED_DIFF=""
  UNSTAGED_DIFF=""
  ENV_VARS=""
  ENV_SEG=""
  SCANNED_WORK_TREE=""
  while IFS=$'\x1f' read -r sub dir gitdir env takes_wt wt seg; do
    [[ "$sub" == commit ]] || continue
    FOUND=1
    if [[ -n "$env" && -z "$ENV_VARS" ]]; then ENV_VARS="$env"; ENV_SEG="$seg"; fi
    if [[ -z "$dir" ]]; then UNKNOWN="${UNKNOWN:-$seg}"; continue; fi
    [[ "$wt" != "?" ]] || deny "git commit: cannot work out which directory --work-tree names, so the credential scan cannot read it: $seg (a variable, quoted path with spaces, ~ or a glob). Write the work tree path literally."
    require_target_repo "$dir" "$gitdir" commit "$seg"
    # The session cwd before git init (git init && git add a.txt && git commit) has no repo for git diff to read,
    # and nothing has been committed there yet, so the segment is not scanned.
    [[ -z "$gitdir" && "$dir" == "$CWD" ]] && ! git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 && continue
    add_diff STAGED_DIFF "$dir" "$gitdir" "$seg" diff --cached --unified=0 --no-color
    # The commit takes changes from the work tree as it runs, so the unstaged changes of tracked files are scanned too.
    # git diff (index against work tree) rather than git diff HEAD, which fails in a repo with no commit yet.
    if [[ -n "$takes_wt" ]]; then
      SCANNED_WORK_TREE=1
      add_diff UNSTAGED_DIFF "$dir" "$gitdir" "$seg" ${wt:+--work-tree="$wt"} diff --unified=0 --no-color
    fi
  done <<< "$GIT_TARGETS"
  deny_git_env commit "$ENV_VARS" "$ENV_SEG"
  deny_unknown_target commit "$UNKNOWN"
  [[ "$FOUND" == 1 ]] || deny "git commit: cannot find the git commit segment in the command, so the checks cannot tell which repo it acts on. Split the command up."
  [[ -z "${STAGED_DIFF//$'\n'/}${UNSTAGED_DIFF//$'\n'/}" ]] && exit 0

  PATTERNS=(
    "AWS Access Key:::AKIA[0-9A-Z]{16}"
    "OpenAI API Key:::sk-proj-[A-Za-z0-9_-]{80,}"
    "HuggingFace Token:::hf_[A-Za-z0-9]{34,}"
    "Slack Bot/User Token:::xox[bp]-[0-9]{10,}-[0-9A-Za-z-]{20,}"
    "Slack Webhook:::https://hooks\.slack\.com/services/T[A-Z0-9]+/B[A-Z0-9]+/[A-Za-z0-9]+"
    "GitHub PAT:::gh[ps]_[A-Za-z0-9]{36}"
    "GitHub PAT (fine-grained):::github_pat_[A-Za-z0-9_]{82}"
    "Google API Key:::AIza[0-9A-Za-z_-]{35}"
    "Stripe Secret Key:::[sr]k_live_[0-9a-zA-Z]{24,}"
    "Anthropic API Key:::sk-ant-[A-Za-z0-9_-]{80,}"
    "Private Key Header:::-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----"
    "Hardcoded Password:::(password|passwd|pwd)\s*[=:]\s*['\"][^'\"]{8,}"
    "Hardcoded Secret/Token:::(secret|api_secret|token|api_token)\s*[=:]\s*['\"][^'\"]{8,}"
    "Database URL:::(postgres|mysql|mongodb|redis)://[^\s'\"]{10,}"
  )

  FINDINGS=()
  COUNT=0
  UNSTAGED_HIT=""

  # Each hit names the diff it came from, so the advice to stage first and commit plainly is given only when it helps.
  for SOURCE in staged unstaged; do
    if [[ "$SOURCE" == staged ]]; then SOURCE_DIFF="$STAGED_DIFF"; else SOURCE_DIFF="$UNSTAGED_DIFF"; fi
    ADDED=$(echo "$SOURCE_DIFF" | grep '^+' | grep -v '^+++' || true)
    [[ -n "$ADDED" ]] || continue
    for entry in "${PATTERNS[@]}"; do
      LABEL="${entry%%:::*}"
      PATTERN="${entry##*:::}"
      # macOS grep has no -P, so the Perl-syntax patterns are matched by perl itself
      MATCHES=$(echo "$ADDED" | PAT="$PATTERN" perl -ne 'print if $_ =~ $ENV{PAT}') || deny "perl failed, cannot scan the staged diff for credentials. Make sure perl works."
      if [[ -n "$MATCHES" ]]; then
        [[ "$SOURCE" == staged ]] || UNSTAGED_HIT=1
        while IFS= read -r match_line; do
          COUNT=$((COUNT + 1))
          CLEAN=$(echo "$match_line" | sed 's/^\+//' | xargs)
          if [[ ${#CLEAN} -gt 20 ]]; then
            REDACTED="${CLEAN:0:6}...REDACTED...${CLEAN: -4}"
          else
            REDACTED="[REDACTED]"
          fi
          FINDINGS+=("  [$COUNT] $LABEL ($SOURCE): $REDACTED")
        done <<< "$MATCHES"
      fi
    done
  done

  if [[ $COUNT -gt 0 ]]; then
    DETAIL=""
    for f in "${FINDINGS[@]}"; do
      DETAIL="${DETAIL}\n${f}"
    done
    SCOPE="the staged changes"
    [[ -z "$SCANNED_WORK_TREE" ]] || SCOPE="the staged changes and the unstaged changes of tracked files"
    ADVICE=""
    [[ -z "$UNSTAGED_HIT" ]] || ADVICE="\n\nThis commit takes changes from the work tree (-a, paths, -i, -o, -p or an option the hook does not know). Stage only what you mean to commit and run a plain git commit to scan the staged changes alone."
    deny "CREDENTIAL LEAK — commit blocked.\n\nFound ${COUNT} potential secret(s) in ${SCOPE}:${DETAIL}${ADVICE}\n\nRemove secrets before committing."
  fi
fi

exit 0
