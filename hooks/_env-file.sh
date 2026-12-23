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

# A path the hook cannot read in full (wildcard, quotes or a variable around it, $(…)) counts as an env file when the
# whole command mentions env in any case: "$ENV_FILE" and .env* are held, src/*.ts and "$f" are not.
path_unreadable() { # <path>
  case "$1" in *[\"\'\$\`*?[\(]*) return 0 ;; esac
  return 1
}
env_path_held() { # <path> <original command>
  is_env_file "$1" && return 0
  path_unreadable "$1" && [[ "$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')" == *env* ]]
}
