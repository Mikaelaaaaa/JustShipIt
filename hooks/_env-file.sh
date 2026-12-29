# What counts as an env file, shared by hooks/security-guard.sh (git add) and hooks/opsx-grant-gate.sh (writes).
# Only defines a function: reads no stdin.

# The file name ends in .env or has .env. in it (.env, .env.production, prod.env); .env.example is the one exception.
# Case does not count: APFS does not tell .Env from .env.
is_env_file() { # <path>
  case "$(printf '%s' "${1##*/}" | tr '[:upper:]' '[:lower:]')" in
    *.env.example) return 1 ;;
    *.env|*.env.*) return 0 ;;
  esac
  return 1
}

# A path the hook cannot read in full (wildcard, quotes or a variable around it, $(…)) counts as an env file when its
# wildcard can match an env file name (glob_matches_env), or when it shows an env file name or an env variable name:
# "$ENV_FILE", .env* and .en? are held, src/environments/*.ts and "$f" are not. The skeleton turns a quoted string
# into "" and a command substitution into $S, so for those the whole original command is searched instead of the path;
# .venv and the env command are neither a name nor a variable.
path_unreadable() { # <path>
  case "$1" in *[\"\'\$\`*?[\(]*) return 0 ;; esac
  return 1
}
mentions_env_name() { # <text>
  [[ "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" =~ \.env([^a-z0-9_-]|$)|\$\{?([a-z0-9]+_)*env(_[a-z0-9_]*)?([^a-z0-9_]|$) ]]
}
# A wildcard in the file name counts when it can match one of the sample env file names, whether or not the command
# says env: .en?, .e[n]v, .* and * all match .env. The skeleton cannot tell a quoted '*' from a bare one, and git
# expands a quoted one itself, so every wildcard is matched.
glob_matches_env() { # <path>
  local pattern
  pattern="$(printf '%s' "${1##*/}" | tr '[:upper:]' '[:lower:]')"
  case "$pattern" in *[*?[]*) ;; *) return 1 ;; esac
  # The pattern stays unquoted so [[ ]] reads its wildcards.
  [[ .env == $pattern || .env.local == $pattern || prod.env == $pattern ]]
}
env_path_held() { # <path> <original command>
  is_env_file "$1" && return 0
  path_unreadable "$1" || return 1
  glob_matches_env "$1" && return 0
  case "$1" in
    *[\"\'\`]*|*'$('*|*'$S'|*'$S'[!A-Za-z0-9_]*) mentions_env_name "$2" ;;
    *) mentions_env_name "$1" ;;
  esac
}
