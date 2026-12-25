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
source "$(dirname "${BASH_SOURCE[0]}")/_env-file.sh"

# What the shell itself runs: no comments, python or SQL heredoc bodies, arithmetic or [[ ]]. Only a command with git in it needs it.
SHELL_ONLY=""
if [[ "$SKELETON" == *git* ]]; then
  SHELL_ONLY=$(printf '%s' "$COMMAND" | perl "$(dirname "${BASH_SOURCE[0]}")/cmd-skeleton.pl" --shell-only) || deny "perl failed, cannot read the command skeleton. Make sure perl works."
fi

OPSX_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPSX_STATE_DIR="${OPSX_STATE_DIR:-$HOME/.local/state/opsx}"

# Which git subcommands the command runs, read only from cmdsegments.py gitcalls: a spelling it cannot read is denied
# rather than taken for no git command. That covers a git subcommand that is not literal, a command word that expands
# to git (${G:-git}, $(echo git)) followed by push, commit or add, and a shell, source or . that runs text from a pipe,
# a <<< string or a <(…) process substitution. The skeleton has split words put back together (g''it is git), so a
# skeleton with none of these names calls no git, shell, source or interpreter by its own words; a command word built at
# run time that does not show git ($GIT, $(printf g%s it)) is not read, as design D1 accepts.
GIT_CALLS=""
GITCALLS_WORDS='git|sh|python|node|perl|ruby|eval|source|(^|[[:space:];&|(])\.[[:space:]]'
if [[ "$SKELETON" =~ $GITCALLS_WORDS ]]; then
  # shellcheck source=/dev/null
  source "$OPSX_ROOT/bin/lib/python.sh"
  opsx_python_load || deny "cannot read the command: no python to run cmdsegments.py gitcalls, so the git checks cannot run. $OPSX_PY_ERR"
  GIT_CALLS=$(printf '%s' "$COMMAND" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" gitcalls) \
    || deny "cannot read the command: cmd-skeleton.pl or cmdsegments.py gitcalls failed, so the git checks cannot run. Make sure perl and python work."
fi
while IFS=$'\x1f' read -r kind name _; do
  case "$kind" in
    unreadable) deny "git: cannot read $name, the subcommand or a command word that expands to git (a variable, command substitution, quoted text or wildcard), so the push, add and commit checks cannot tell what this git command does. Write the subcommand literally, after a literal git (git push, git add, git commit, git status …) and run that git command on its own." ;;
    stdin-shell) deny "$name: it reads the commands it runs from a pipe, a <<< string, -s or a <(…) process substitution, which the checks cannot read. Write the commands to a file and run the file (download a script to a file before you run it), or run them directly." ;;
    braces) deny "cannot read the command: $name, so the git checks cannot tell which words it runs. Write the words out, or use fewer {…} groups in one word." ;;
    interpreter) deny "$name: its -c, -e, -p or -E string or its heredoc calls git push, commit or add, which the checks cannot follow, so run the git command directly, as its own command." ;;
  esac
done <<< "$GIT_CALLS"
# "<subcommand> <words after it>" for every git word in the command, one line each
GIT_SUB_LINES=$(awk -F$'\x1f' '$1 == "call" {print $2 " " $3}' <<< "$GIT_CALLS")
git_runs() { # <extended regex of the subcommand and the words after it>
  grep -qE "^($1)( |\$)" <<< "$GIT_SUB_LINES"
}
CWD=$(echo "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)
CWD="${CWD:-$PWD}"   # same rule as hook_cwd in hooks/_lib.sh

# GIT_TARGETS: the repo each `git push` / `git commit` segment acts on, one
# "<subcommand>US<word>US<expansion>US<dir>US<git-dir>US<git env vars>US<takes work tree>US<work tree>US<after other>US<segment>" line per
# segment (US is \x1f), plus an add row for an alias that points at add, where <word> is the subcommand as written, an
# alias name when an alias points at push, commit or add,
# and <expansion> is what the alias runs ("git push --force", or "!git push origin HEAD:main" for a shell alias; empty when
# it is no alias): the cd, pushd and -C before it pile up from the session cwd. An empty dir means the hook cannot work it
# out, and such a segment is denied rather than checked against the cwd. "takes work tree" is 1 when the commit picks up
# changes from the work tree as it runs (-a, paths, -i, -o, -p, unknown options, or a shell alias whose arguments cannot
# be read); work tree is the --work-tree path, ? when it cannot be read. "after other" is 1 when a segment other than cd,
# chdir or pushd comes before it in the command, or it sits inside $(…) or bash -c.
load_git_targets() { # <subcommand>
  [[ -n "${GIT_TARGETS+set}" ]] && return 0
  # shellcheck source=/dev/null
  source "$OPSX_ROOT/bin/lib/python.sh"
  opsx_python_load || deny "git $1: cannot find python to read the git target. $OPSX_PY_ERR"
  # --subshells keeps $(…), bash -c and eval strings wrapped, so a cd inside them is not taken for an outer cd
  local rc=0
  GIT_TARGETS=$(printf '%s' "$COMMAND" | perl "$OPSX_ROOT/hooks/cmd-skeleton.pl" --subshells \
    | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" gitdirs "$CWD") || rc=$?
  # Exit 3: the directory whose aliases git would read does not exist yet; gitdirs printed it.
  [[ "$rc" != 3 ]] || deny "git $1: cannot read the git aliases of $GIT_TARGETS, because it does not exist yet when this command starts (a git clone or mkdir earlier in the same command). Run the clone or mkdir as its own command, then the git command."
  [[ "$rc" == 0 ]] || deny "git $1: perl or python failed, or git could not read the git aliases (cmd-skeleton.pl --subshells, cmdsegments.py gitdirs, git --list-cmds=alias, git config --get alias.<name>), cannot read the git target."
}

# Segments whose repo cannot be worked out are denied only after the known ones are checked, so a known main/master
# push is reported as such.
deny_unknown_target() { # <subcommand> <segment>
  [[ -z "$2" ]] || deny "git $1: cannot work out which repo this segment acts on: $2 (a variable, quoted path with spaces, ~, cd -, a glob, a relative cd that does not start with ./ or ../ (CDPATH can send it elsewhere), cd with two arguments, pushd +N or -N, chdir, cd -q / -s / -e / -@ or pushd with a flag before ; or a newline (one of bash and zsh rejects it, so the shell may stay where it was), git run through another command, or a command that changes directory in a way the hook does not follow: only a plain cd at the start of a segment joined by && ; or newlines is followed, not one inside if / for / while / { }, after || or in a pipeline, the background, a subshell, eval or source). Write the repo path literally with git -C, write a cd path as absolute or starting with ./, use a path without spaces, or split the command so the cd runs on its own."
}

# GIT_DIR and friends point git at another HEAD or index than the one the hook would read. Where in the command they are
# set is not followed, so any of them anywhere denies every push and commit segment.
deny_git_env() { # <subcommand> <variables> <segment>
  [[ -z "$2" ]] || deny "git $1: this command uses $2, which can point git at another repo or index than the one the push and credential checks read: $3. Do not set it in this command; name the repo with git -C <repo> or git --git-dir=<repo>/.git."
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

# Stores the output of one git config query in the segment's target into the named variable. Exit 1 (key missing)
# stores nothing; any other failure is denied with git's stderr, since an empty answer would pass the push. Call it as
# a plain command, never inside $(…): deny exits the shell it runs in.
git_config_values() { # <variable> <dir> <git-dir> <git config args...>
  local out rc=0
  out=$(git_at "$2" "$3" config "${@:4}" 2>/dev/null) || rc=$?
  if [[ "$rc" != 0 && "$rc" != 1 ]]; then
    deny "git push: git config ${*:4} failed in ${3:-$2}, git said: $(git_at "$2" "$3" config "${@:4}" 2>&1 >/dev/null)"
  fi
  printf -v "$1" '%s' "$out"
}

deny_unlisted() { # <the first push argument cmdsegments.py pushunlisted does not know, empty when it knows them all>
  [[ -z "$1" ]] || deny "git push: the argument $1 is not a literal branch or a flag this check knows (\"\" stands for quoted text with a variable, a blank or a shell operator in it). A variable, command substitution, {a,b}, @{…} or wildcard can send main/master along. Write the remote and the branch name literally, with only -u, -n, -v, -q, -o, --set-upstream, --dry-run, --verbose, --quiet, --porcelain, --force-with-lease, --force-if-includes or --follow-tags."
}

# --recurse-submodules=on-demand or only pushes each submodule too, to whatever its own push settings name; the checks
# read only the superproject. A push run inside the submodule gets the branch checks of its own.
deny_submodule_push() { # <segment>
  deny "git push: --recurse-submodules=on-demand or only (or push.recurseSubmodules / submodule.recurse set to it) also pushes every submodule, and the checks cannot tell which branch each submodule sends to: $1. Push each submodule on its own with git -C <submodule> push <remote> <branch>, then push this repo with --recurse-submodules=check or no."
}

# Denies a push whose destination git takes from config: a mirror remote, a remote.<r>.push value that maps to
# main/master, push.default matching, or push.default upstream with an upstream of main/master (only when the push
# names no refspec).
# The remote and refspec count come from the alias value together with the words after the alias on the command line
# (cmdsegments.py pushargs); a shell alias is read only when its value is a plain git push command, any other shell
# alias is denied.
deny_config_push_target() { # <dir> <git-dir> <branch> <segment> <alias expansion>
  local args remote rest refspecs refspec mirror pushes value dst default merge recurse words="$4"
  # A trailing comment is not an argument. The skeleton prints a quoted '#x' as #x, so nothing is cut when the command
  # has a # right after a quote or a backslash: the words after it are then checked as arguments.
  [[ "$COMMAND" == *[\'\"\\]'#'* ]] || words="${words%%[[:space:]]#*}"
  args=$(printf '%s' "$words" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" pushargs "$5") \
    || deny "git push: cmdsegments.py pushargs failed, cannot read the remote of: $4"
  remote="${args%%$'\n'*}"
  rest="${args#*$'\n'}"
  refspecs="${rest%%$'\n'*}"
  # denied after the argument checks below, so a main refspec or a force push in the alias still gets its own message
  if [[ "$remote" == '!' ]]; then SHELL_ALIAS_SEG="${SHELL_ALIAS_SEG:-$4}"; return 0; fi
  if [[ -z "$UNLISTED" ]]; then
    UNLISTED=$(printf '%s' "$words" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" pushunlisted "$5") \
      || deny "git push: cmdsegments.py pushunlisted failed, cannot read the arguments of: $4"
  fi
  # The command line wins. Otherwise git reads push.recurseSubmodules and submodule.recurse into the same setting in
  # config order, so whichever comes last decides; a true submodule.recurse means on-demand.
  recurse=$(printf '%s' "$words" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" pushrecurse "$5") \
    || deny "git push: cmdsegments.py pushrecurse failed, cannot read the arguments of: $4"
  if [[ -z "$recurse" ]]; then
    git_config_values recurse "$1" "$2" --get-regexp '^(push\.recursesubmodules|submodule\.recurse)$'
    recurse=${recurse##*$'\n'}
    case "$recurse" in
      # git 的布林：false/no/off/0/空值是假，其他（沒值的鍵、2 這類非 0 整數）都是真
      "submodule.recurse "|"submodule.recurse "[Ff][Aa][Ll][Ss][Ee]|"submodule.recurse "[Nn][Oo]|"submodule.recurse "[Oo][Ff][Ff]|"submodule.recurse 0") recurse=no ;;
      submodule.recurse|"submodule.recurse "*) recurse=on-demand ;;
      "push.recursesubmodules "*) recurse=${recurse#* } ;;
    esac
  fi
  [[ "$recurse" != on-demand && "$recurse" != only ]] || deny_submodule_push "$4"
  if [[ "$refspecs" != 0 ]]; then
    while IFS= read -r refspec; do
      [[ "${refspec#+}" != ':' ]] \
        || deny "Do not push directly to main/master: the refspec $refspec is git's matching refspec, which sends every branch that exists on both sides, main/master included. Name the branch to push."
      # The regexes further down read the raw command and stop at the | of >|; these words are the ones git gets.
      # Denied after the allowlist, so a wildcard or variable refspec keeps its own message.
      if [[ -z "$REFSPEC_DENY" && "$refspec" == +* ]]; then
        REFSPEC_DENY="Force push is blocked. Use --force-with-lease if you must overwrite remote history."
      fi
      if [[ -z "$REFSPEC_DENY" && "${refspec##*:}" =~ ^(refs/heads/|heads/)?(main|master)$ ]]; then
        REFSPEC_DENY="Do not push directly to main/master. Create a feature branch and open a PR."
      fi
    done <<< "${rest#*$'\n'}"
  fi
  [[ "$remote" =~ ^[A-Za-z0-9._/@:+-]*$ ]] \
    || deny "git push: cannot read the remote name ($remote), so the push settings of that remote cannot be checked: $4. Write the remote name literally."
  if [[ -z "$remote" ]]; then
    git_config_values remote "$1" "$2" --get "branch.$3.pushRemote"
    [[ -n "$remote" ]] || git_config_values remote "$1" "$2" --get remote.pushDefault
    [[ -n "$remote" ]] || git_config_values remote "$1" "$2" --get "branch.$3.remote"
    remote="${remote:-origin}"
  fi
  git_config_values mirror "$1" "$2" --bool --get "remote.$remote.mirror"
  [[ "$mirror" != true ]] \
    || deny "Do not push directly to main/master: remote $remote is a mirror remote (remote.$remote.mirror), so a push sends every branch including main/master. Create a feature branch and open a PR."
  git_config_values pushes "$1" "$2" --get-all "remote.$remote.push"
  while IFS= read -r value; do
    [[ -n "$value" ]] || continue
    dst="${value#+}"
    [[ "$dst" != *:* ]] || dst="${dst#*:}"
    # ":" and "+:" are git's matching refspec (dst is empty); git expands a short destination such as heads/main; a
    # destination with a wildcard maps main to something, and only refs/tags/ cannot carry a branch
    if [[ "${value#+}" == ':' || "$dst" =~ ^(refs/)?(heads/)?(main|master)$ || ( "$dst" == *'*'* && "$dst" != refs/tags/* ) ]]; then
      deny "Do not push directly to main/master: remote.$remote.push is $value, which sends to main/master. Create a feature branch and open a PR."
    fi
  done <<< "$pushes"
  [[ "$refspecs" == 0 ]] || return 0
  git_config_values default "$1" "$2" --get push.default
  case "$default" in
    matching) deny "Do not push directly to main/master: push.default is matching, so a push without a refspec sends every branch that exists on both sides, main/master included. Name the branch to push." ;;
    upstream|tracking)
      git_config_values merge "$1" "$2" --get "branch.$3.merge"
      [[ ! "$merge" =~ ^(refs/)?(heads/)?(main|master)$ ]] \
        || deny "Do not push directly to main/master: push.default is upstream and branch.$3.merge is $merge, so a push without a refspec sends to main/master. Name the branch to push." ;;
  esac
}

# ── Block one-off aliases and config injection ──
# Their value often does not survive into the skeleton (shell aliases, include files, environment variables), so the
# push, attribution and credential checks below could not tell what they run.
deny_injection() {
  deny "git: one-off aliases and config injection (-c alias.*, -c include.path, -c with an unreadable key, --config-env, GIT_CONFIG_*) are blocked, because the push and credential checks cannot see what they run. Write git commit or git push directly."
}
if echo "$SKELETON" | grep -qE "${GIT_INJECT_OPT}|${GIT_INJECT_ENV}" \
  || { echo "$SKELETON" | grep -qE "$GIT_INJECT_EXPORT" && echo "$SKELETON" | grep -qE "$GIT_CMD"; }; then
  deny_injection
fi

# ── Global options git's manual does not list ──
# Whether such an option takes the next word is unknown, so the word that is the subcommand is unknown too. git counts when
# it is the command word, or when push, commit or add follows; in grep -rn git --include=*.sh it is only an argument.
# cmdsegments.py gitcalls makes that call and prints the first unlisted option of such a git as a gopts row.
GIT_UNKNOWN_OPT=$(awk -F$'\x1f' '$1 == "gopts" {print $2; exit}' <<< "$GIT_CALLS")
[[ -z "$GIT_UNKNOWN_OPT" ]] \
  || deny "git: a global option before the subcommand is not one git's manual lists, so the checks cannot tell which word is the subcommand: ${GIT_UNKNOWN_OPT}. Remove that option."

# A single & runs what is before it at the same time as the rest, so the branch and the index the checks read can change
# before git reads them. && and the & of a redirect (>&, <&, &>) or of |& do not.
deny_background() { # <subcommand> <segment>
  ! grep -qE '(^|[^&|<>\\])&([^&>]|$)' <<< "$SHELL_ONLY" || deny "git $1: the command has a & that runs part of it in the background, at the same time as the rest, so the branch and the changes the checks read can change before git reads them: $2. Run git $1 as its own command, without &."
}

# ── Aliases already in the git config ──
# A subcommand that is not a git builtin may be an alias for push or commit; cmdsegments.py gitdirs reads the alias in the
# target repo, and its push and commit rows go through the same checks as a literal git push / git commit.
ALIAS_PUSH=0
ALIAS_COMMIT=0
ALIAS_COMMIT_TEXT=""
ALIAS_ADD_WORDS=""
ALIAS_CALLS=""
GIT_SUBS=$(awk '{print $1}' <<< "$GIT_SUB_LINES" | grep -E '^[A-Za-z0-9][A-Za-z0-9_.-]*$' || true)
if [[ -n "$GIT_SUBS" ]]; then
  BUILTINS=$(git --list-cmds=builtins) || deny "git: git --list-cmds=builtins failed, cannot tell a git alias from a builtin command."
  ALIAS_SUB=""
  while IFS= read -r s; do
    grep -qxF -- "$s" <<< "$BUILTINS" || ALIAS_SUB="${ALIAS_SUB:-$s}"
  done <<< "$GIT_SUBS"
  if [[ -n "$ALIAS_SUB" ]]; then
    load_git_targets "$ALIAS_SUB"
    ALIAS_TEXT=""
    while IFS=$'\x1f' read -r sub word expansion _; do
      if [[ "$sub" == add && "$word" != add ]]; then ALIAS_ADD_WORDS="${ALIAS_ADD_WORDS}"$'\n'"${word}"; fi
      if [[ "$sub" == push && "$word" != push ]]; then ALIAS_PUSH=1; fi
      if [[ "$sub" == commit && "$word" != commit ]]; then ALIAS_COMMIT=1; ALIAS_COMMIT_TEXT="${ALIAS_COMMIT_TEXT}"$'\n'"${expansion#!}"; fi
      ALIAS_TEXT="${ALIAS_TEXT}"$'\n'"${expansion#!}"
    done <<< "$GIT_TARGETS"
    # An alias value (or a shell alias's command) can carry the same one-off injection as the command line.
    if echo "$ALIAS_TEXT" | grep -qE "${GIT_INJECT_OPT}|${GIT_INJECT_ENV}"; then deny_injection; fi
    # What an alias runs is read by the same entry as the command line, so an alias for subtree push is one too.
    if [[ -n "${ALIAS_TEXT//$'\n'/}" ]]; then
      ALIAS_CALLS=$(printf '%s' "$ALIAS_TEXT" | "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/cmdsegments.py" gitcalls) \
        || deny "cannot read the command: cmdsegments.py gitcalls failed on the git alias $ALIAS_SUB, so the git checks cannot run. Make sure perl and python work."
      GIT_SUB_LINES+=$'\n'"$(awk -F$'\x1f' '$1 == "call" {print $2 " " $3}' <<< "$ALIAS_CALLS")"
    fi
  fi
fi

# ── Block the other subcommands that push ──
if git_runs 'subtree( .*)? push|send-pack|http-push'; then
  deny "git: subtree push, send-pack and http-push send commits without the checks on git push, so they are blocked. Use git push <remote> <branch> instead."
fi

# ── Block push to main/master ──
if [[ "$ALIAS_PUSH" == 1 ]] || git_runs push; then
  load_git_targets push
  FOUND=0
  UNKNOWN=""
  ENV_VARS=""
  ENV_SEG=""
  SHELL_ALIAS_SEG=""
  UNLISTED=""
  REFSPEC_DENY=""
  # A push alias is matched by its name on the command line and by what it expands to; the words after it on the
  # command line are push's arguments, shell alias or not (deny_config_push_target denies a shell alias that is not
  # a plain git push).
  PUSH_WORDS="push"
  ALIAS_PUSH_TEXT=""
  while IFS=$'\x1f' read -r sub word expansion dir gitdir env _ _ after_other seg; do
    [[ "$sub" == push ]] || continue
    FOUND=1
    if [[ -n "$expansion" ]]; then ALIAS_PUSH_TEXT="${ALIAS_PUSH_TEXT}"$'\n'"${expansion#!}"; fi
    # gitdirs prints a push row for every shell alias; only one whose value names push can push
    if [[ "$word" != push && ( "$expansion" != '!'* || "$expansion" =~ (^|[^A-Za-z0-9_])push($|[^A-Za-z0-9_]) ) ]]; then PUSH_WORDS="${PUSH_WORDS}|${word//./\\.}"; fi
    if [[ -n "$env" && -z "$ENV_VARS" ]]; then ENV_VARS="$env"; ENV_SEG="$seg"; fi
    if [[ -z "$dir" ]]; then UNKNOWN="${UNKNOWN:-$seg}"; continue; fi
    require_target_repo "$dir" "$gitdir" push "$seg"
    BRANCH=$(git_at "$dir" "$gitdir" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
    if [[ "$BRANCH" == "main" || "$BRANCH" == "master" ]]; then
      deny "Do not push directly to main/master. Create a feature branch and open a PR."
    fi
    [[ -z "$after_other" ]] || deny "git push: the branch and the push settings are read before the whole command runs, so anything an earlier part of the command changes (git switch, git checkout, git config, git branch -u) is not seen: $seg. Split it: run the earlier part as its own command, then git push as its own command."
    deny_background push "$seg"
    deny_config_push_target "$dir" "$gitdir" "$BRANCH" "$seg" "$expansion"
  done <<< "$GIT_TARGETS"
  deny_git_env push "$ENV_VARS" "$ENV_SEG"
  deny_unknown_target push "$UNKNOWN"
  [[ "$FOUND" == 1 ]] || deny "git push: cannot find the git push segment in the command, so the checks cannot tell which repo it acts on. Split the command up."
  # 照 shell 解析參數的方式去引號、併續行後再比對，引號與反斜線藏不住 push 的參數（跟 hooks/opsx-grant-gate.sh 的 cmd_l3norm 同一套）
  HOOK_DIR="$(dirname "${BASH_SOURCE[0]}")"
  NORM_DEFAULT=$(printf '%s' "$COMMAND" | perl "$HOOK_DIR/cmd-containers.pl" | perl "$HOOK_DIR/cmd-normalize.pl") || deny "perl failed, cannot normalize the command. Make sure perl works."
  NORM_KEEP=$(printf '%s' "$COMMAND" | perl "$HOOK_DIR/cmd-containers.pl" | perl "$HOOK_DIR/cmd-normalize.pl" --keep-space) || deny "perl failed, cannot normalize the command. Make sure perl works."
  # 別名展開也照同一套去引號，shell 別名值裡的 sh -c '… -f' 才比得到
  ALIAS_DEFAULT=$(printf '%s' "$ALIAS_PUSH_TEXT" | perl "$HOOK_DIR/cmd-containers.pl" | perl "$HOOK_DIR/cmd-normalize.pl") || deny "perl failed, cannot normalize the git alias. Make sure perl works."
  ALIAS_KEEP=$(printf '%s' "$ALIAS_PUSH_TEXT" | perl "$HOOK_DIR/cmd-containers.pl" | perl "$HOOK_DIR/cmd-normalize.pl" --keep-space) || deny "perl failed, cannot normalize the git alias. Make sure perl works."
  NORM="${NORM_DEFAULT}"$'\n'"${NORM_KEEP}"$'\n'"${ALIAS_DEFAULT}"$'\n'"${ALIAS_KEEP}"
  # A one-off push.recurseSubmodules gets the submodule advice rather than the general -c one below
  SUBMODULE_C=$(printf '%s\n%s\n' "$SKELETON" "$ALIAS_PUSH_TEXT" | grep -ioE "${GIT_WORD}(([[:space:]]+(${GIT_GOPT}))*)[[:space:]]+-c[[:space:]]+push\.recursesubmodules=(on-demand|only)[[:space:]]([^;&|]*[[:space:]])?(${PUSH_WORDS})([[:space:]]|\$)" | head -n 1 || true)
  [[ -z "$SUBMODULE_C" ]] || deny_submodule_push "$SUBMODULE_C"
  # The checks above read config with git config, which never sees a -c or --config-env value given to this one command,
  # so any of them between git and push is denied, whatever the key.
  if printf '%s\n%s\n' "$SKELETON" "$ALIAS_PUSH_TEXT" | grep -qE "${GIT_WORD}(([[:space:]]+(${GIT_GOPT}))*)[[:space:]]+(-c[[:space:]]|--config-env([[:space:]=]|\$))([^;&|]*[[:space:]])?(${PUSH_WORDS})([[:space:]]|\$)"; then
    deny "git push: a one-off -c or --config-env setting is not seen by the checks, which read the repo config before the command runs, and it can change where the push goes. Write the setting into the repo config (git config <key> <value>) as its own command, then run git push on its own."
  fi
  # A flag is denied after the checks below, so --all, --mirror and a force push keep their own messages.
  case "$UNLISTED" in
    --receive-pack|--exec) deny "git push: $UNLISTED names the program that runs on the remote to receive the push, which the checks cannot see. Remove $UNLISTED and push with git push <remote> <branch>." ;;
  esac
  [[ "$UNLISTED" == -* ]] || deny_unlisted "$UNLISTED"
  [[ -z "$REFSPEC_DENY" ]] || deny "$REFSPEC_DENY"
  # 同一段 push 內，refspec 目標是 main / master（或 git 會補成 refs/heads/main 的 heads/main）才算；分支名只含 main 片段、
  # push 以外的 main 字樣不算。擋直推 main 以 security-guard 為準：hooks/opsx-grant-gate.sh 的 push_main 只用來分授權等級，認得的寫法比這裡少。
  # 指向 push 的別名（PUSH_WORDS）跟 push 一樣比對
  push_main="${GIT_PRE}(${PUSH_WORDS})"'\b[^;&|]*[[:space:]:+"'"'"'](refs/heads/|heads/)?(main|master)([^A-Za-z0-9._/:-]|$)'
  if printf '%s\n' "$NORM" | grep -qE "$push_main"; then
    deny "Do not push directly to main/master. Create a feature branch and open a PR."
  fi
  # --all（--branches 是它的新名字）與 --mirror 在本機 main 領先時會推 main；git 的長選項可以縮成唯一前綴（--mir），
  # 所以三個名字的每個前綴都算；只看同一段 push 的參數，分支名 feat/all-tests 不算
  if printf '%s\n' "$NORM" | grep -qE "${GIT_PRE}(${PUSH_WORDS})([[:space:]]([^;&|]|>&|&>)*)?[[:space:]]--(a(ll?)?|b(r(a(n(c(h(es?)?)?)?)?)?)?|m(i(r(r(or?)?)?)?)?)([[:space:]]|\$)"; then
    deny "Do not use git push --all, --branches or --mirror: they push main/master along with every other branch. Name the branch to push."
  fi
  # Block force push：只看同一段 push 的參數，後面串的指令自己的 -f 不算；2>&1、&>file 這類重導向裡的 & 不是分段。
  # --force、含 f 的短選項組合（-uf、-fu）、+ 開頭的 refspec 都是強制推送；--force-with-lease、--force-if-includes 不是。
  # 短選項組合裡 o 之後的字是 -o 的值（-ofoo、-uofix），不是旗標
  if printf '%s\n' "$NORM" | grep -qE "${GIT_PRE}(${PUSH_WORDS})([[:space:]]([^;&|]|>&|&>)*)?[[:space:]](--force|-[a-np-zA-Z]*f[a-zA-Z]*|\\+[^[:space:]]+)([[:space:]]|\$)"; then
    deny "Force push is blocked. Use --force-with-lease if you must overwrite remote history."
  fi
  deny_unlisted "$UNLISTED"
  # An unquoted wildcard in an option's value can match several files, and the extra words become the remote and the
  # refspec. After key= they all start with key=, so none of them is a branch.
  deny_unlisted "$(grep -oE "${GIT_PRE}(${PUSH_WORDS})([[:space:]][^;&|]*)?[[:space:]](-[A-Za-z]*o|--[a-z-]+)([[:space:]]+|=)[^[:space:]=;&|]*[*?[][^[:space:];&|]*" <<< "$SHELL_ONLY" | awk 'NR == 1 {print $NF}')"
  [[ -z "$SHELL_ALIAS_SEG" ]] \
    || deny "git push: the shell alias in $SHELL_ALIAS_SEG is not a plain git push command (a function, a pipeline or several commands), so the remote and the push settings cannot be read. Write it as a git alias (alias.<name> = push ...) or run the full git push command."
fi

# ── Block git add of env files ──
# Each word git add itself gets is judged on its own: (. ./.env; npm test) after it just reads the file, and an
# .env.example next to it lets nothing else through. An add alias gets the words after its name on the command line
# (git aa .env) and the words in its value (alias.ae = add .env).
ADD_ARGS=$(awk -F$'\x1f' '$1 == "call" && $2 == "add" {print $3}' <<< "$GIT_CALLS"$'\n'"$ALIAS_CALLS")
while IFS= read -r word; do
  [[ -z "$word" ]] || ADD_ARGS+=$'\n'"$(awk -F$'\x1f' -v w="$word" '$1 == "call" && $2 == w {print $3}' <<< "$GIT_CALLS")"
done <<< "$ALIAS_ADD_WORDS"
# An exclude pathspec (:!.env, :^.env, :(exclude).env) keeps a file out of the add. A literal one arrives as written;
# one with ( ), a blank or $ arrives as the skeleton's '' or "", which cannot be traced back to its value. gitcalls
# counts those exclude values in the original command, and the placeholders are all taken for excludes only when
# there are no more of them than that count: a single include placeholder next to an exclude keeps every one held.
is_exclude_pathspec() { [[ "$1" =~ ^:[/\!^]*[\!^] ]]; }
EMPTIED_EXCLUDES=$(awk -F$'\x1f' '$1 == "addexcludes" {print $2}' <<< "$GIT_CALLS")
PLACEHOLDERS=$(tr ' ' '\n' <<< "$ADD_ARGS" | grep -cxE "''|\"\"" || true)
while IFS= read -r path; do
  is_exclude_pathspec "$path" && continue
  [[ ( "$path" == "''" || "$path" == '""' ) && "$PLACEHOLDERS" -le "${EMPTIED_EXCLUDES:-0}" ]] && continue
  if [[ -n "$path" ]] && env_path_held "$path" "$COMMAND"; then
    UNREADABLE_NOTE=""
    if glob_matches_env "$path"; then
      UNREADABLE_NOTE=" The wildcard can match an env file name (.env, .env.local, prod.env), so list each file by name."
    elif ! is_env_file "$path"; then
      UNREADABLE_NOTE=" The path cannot be read (a wildcard, quotes, a variable or a command substitution) and the command mentions env, so write the literal file name."
    fi
    deny "Adding env files is blocked ($path; .env, .env.<anything> and *.env are env files). Only .env.example files should be committed.${UNREADABLE_NOTE}"
  fi
done < <(tr ' ' '\n' <<< "$ADD_ARGS")

# ── Block commits with AI attribution ──
if [[ "$ALIAS_COMMIT" == 1 ]] || git_runs commit; then
  # Only the attribution forms count: a trailer line starting with Co-Authored-By / Generated with that names
  # Claude or Anthropic, or --author / --trailer / -c user.name / -c user.email (and author.*, committer.*) /
  # GIT_AUTHOR_NAME / GIT_COMMITTER_NAME carrying those names.
  # Prose that merely mentions them, and paths like /private/tmp/claude-502/x, are not attribution.
  # shortcut: [已評估] a trailer line is recognised by its first word right after a quote or line start; fine as an accident guard, parsing -m values would not stop -F <file> or an editor message, so deliberate evasion is the commit-msg hook's job
  NAMES='(claude|anthropic)'
  VALUE='("[^"]*|'"'"'[^'"'"']*|[^[:space:]"'"'"']*)'
  # A trailer line starts after a quote, a real newline, or a literal \n / \r (printf, echo -e, $'…'); leading blanks are allowed.
  # A commit alias's own arguments (alias.ca = commit --author=…) are checked along with the command.
  COMMIT_TEXT="${COMMAND}${ALIAS_COMMIT_TEXT}"
  if echo "$COMMIT_TEXT" | grep -iqE "(^|[\"']|\\\\n|\\\\r)[[:space:]]*(co-authored-by|generated with).*${NAMES}" \
    || echo "$COMMIT_TEXT" | grep -iqE "(--author|--trailer)[= ]+${VALUE}${NAMES}" \
    || echo "$COMMIT_TEXT" | grep -iqE -e "-c[[:space:]]+[\"']?(user|author|committer)\.(name|email)=${VALUE}${NAMES}" \
    || echo "$COMMIT_TEXT" | grep -iqE "GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL)=${VALUE}${NAMES}"; then
    deny "Commit must not carry an AI attribution (Co-Authored-By / Generated with / author naming Claude or Anthropic)."
  fi
fi

# ── Credential leak scan on commit ──
if [[ "$ALIAS_COMMIT" == 1 ]] || git_runs commit; then
  load_git_targets commit
  FOUND=0
  UNKNOWN=""
  STAGED_DIFF=""
  UNSTAGED_DIFF=""
  ENV_VARS=""
  ENV_SEG=""
  SCANNED_WORK_TREE=""
  while IFS=$'\x1f' read -r sub _ _ dir gitdir env takes_wt wt after_other seg; do
    [[ "$sub" == commit ]] || continue
    FOUND=1
    if [[ -n "$env" && -z "$ENV_VARS" ]]; then ENV_VARS="$env"; ENV_SEG="$seg"; fi
    if [[ -z "$dir" ]]; then UNKNOWN="${UNKNOWN:-$seg}"; continue; fi
    [[ -z "$after_other" ]] || deny "git commit: the credential scan reads the index and work tree before the whole command runs, so anything an earlier part of the command, or a command in the same pipeline as the commit, stages or writes (git add, a redirect, git config, cp, tee) is not scanned: $seg. Split it: run the earlier part as its own command, then git commit on its own; a commit that takes changes from the work tree may only pipe into cat, head, tail, grep, wc, cut, tr or nl, written as the bare command name with no redirect to a file."
    deny_background commit "$seg"
    [[ "$wt" != "?" ]] || deny "git commit: cannot work out which directory --work-tree names, so the credential scan cannot read it: $seg (a variable, quoted path with spaces, ~ or a glob). Write the work tree path literally."
    require_target_repo "$dir" "$gitdir" commit "$seg"
    # A session cwd that is not a repo yet has no index for git diff to read, and nothing has been committed there,
    # so the segment is not scanned.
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
