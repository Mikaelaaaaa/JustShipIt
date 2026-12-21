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
