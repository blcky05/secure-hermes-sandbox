#!/usr/bin/env zsh
# Hermes sandbox setup.
#   ./setup.sh [create] [flags]   create a sandbox (default)
#   ./setup.sh stack              start the privacy stack (docker compose)
#   ./setup.sh secrets [--sandbox NAME] [--ref REF | --command CMD]
# See README.md / `./setup.sh --help`.

emulate -L sh 2>/dev/null || true
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
cd "$SCRIPT_DIR"

if [ -t 1 ]; then
  RED=$'\033[0;31m'; GRN=$'\033[0;32m'; YLW=$'\033[0;33m'
  BLU=$'\033[0;34m'; BLD=$'\033[1m'; DIM=$'\033[2m'; RST=$'\033[0m'
else
  RED=""; GRN=""; YLW=""; BLU=""; BLD=""; DIM=""; RST=""
fi

info() { printf "%s[i]%s %s\n" "$BLU" "$RST" "$*"; }
ok()   { printf "%s[+]%s %s\n" "$GRN" "$RST" "$*"; }
warn() { printf "%s[!]%s %s\n" "$YLW" "$RST" "$*"; }
err()  { printf "%s[x]%s %s\n" "$RED" "$RST" "$*" >&2; }
hdr()  { printf "\n%s== %s ==%s\n" "$BLD" "$*" "$RST"; }

abort() { err "$*"; exit 1; }

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || abort "$2"
}

expand_path() {
  local raw="$1"
  case "$raw" in
    "~") raw="$HOME" ;;
    "~/"*) raw="$HOME/${raw#\~/}" ;;  # \~ to defeat zsh tilde expansion inside ${#…}
  esac
  [[ "$raw" = /* ]] || raw="$SCRIPT_DIR/$raw"
  print -r -- "${raw:A}"
}

choose_workspace() {
  local default_workspace="$HOME/secure-hermes-workspace"
  local input candidate parent

  if [ -n "${HERMES_WORKSPACE:-}" ]; then
    candidate="$(expand_path "$HERMES_WORKSPACE")"
    info "Using HERMES_WORKSPACE=$candidate"
    WORKSPACE="$candidate"
    return 0
  fi

  while true; do
    if [ -t 0 ]; then
      printf "Workspace directory [%s]: " "$default_workspace"
      IFS= read -r input
    else
      input=""
    fi

    [ -n "$input" ] || input="$default_workspace"
    candidate="$(expand_path "$input")"
    parent="$(dirname "$candidate")"

    if [ ! -d "$parent" ]; then
      err "Parent directory '$parent' does not exist."
    elif [ ! -w "$parent" ]; then
      err "Parent directory '$parent' is not writable."
    else
      WORKSPACE="$candidate"
      return 0
    fi

    [ -t 0 ] || exit 1
  done
}

seed_workspace() {
  local src="$SCRIPT_DIR/workspace-template"
  [ -d "$src" ] || return 0

  local seeded=0 f rel dest
  while IFS= read -r f; do
    rel="${f#$src/}"
    dest="$WORKSPACE/$rel"
    if [ ! -e "$dest" ]; then
      mkdir -p "$(dirname "$dest")"
      cp "$f" "$dest"
      seeded=$((seeded + 1))
    fi
  done < <(find "$src" -type f)

  if [ "$seeded" -gt 0 ]; then
    info "Seeded $seeded template file(s) into $WORKSPACE (existing files left untouched)"
  fi
}

existing_sandbox_workspace() {
  local sandbox_name="$1"
  sbx ls 2>/dev/null | awk -v name="$sandbox_name" '
    NR > 1 && $1 == name {
      start = (NF >= 5 ? 5 : 4)
      for (i = start; i <= NF; i++) printf "%s%s", (i == start ? "" : " "), $i
      print ""
    }
  '
}


usage() {
  cat <<'USAGE'
Usage:
  setup.sh [create] [--sync|--no-sync] [--privacy|--direct] [--name N]
                    [--shared-dir DIR] [--workspace DIR] [--publish HOSTPORT]
                    [--api-port PORT] [--sync-interval S] [--skip-secret-check]
                    [--mount PATH]... [--mount-ro PATH]... [--dry-run]
  setup.sh stack
  setup.sh secrets [--sandbox NAME] [--ref REF | --command CMD]

Defaults: --sync --privacy, --name secure-hermes-<timestamp>,
          --shared-dir ~/.local/share/secure-hermes/shared, API port 8642.
--sync   shared skills/memories + shared Hindsight bank `hermes`.
--no-sync isolated sandbox + own Hindsight bank `hermes-<timestamp>`.
USAGE
}

DEFAULT_SHARED_DIR="$HOME/.local/share/secure-hermes/shared"
KITS_DIR="$SCRIPT_DIR/sandbox/kits"

poll_url() {
  local url="$1" max_attempts="$2" label="$3" attempt=1
  while [ "$attempt" -le "$max_attempts" ]; do
    if curl -fsS -o /dev/null --max-time 3 "$url"; then
      ok "$label is healthy ($url)"
      return 0
    fi
    printf "  %swaiting for %s (%d/%d)%s\r" "$DIM" "$label" "$attempt" "$max_attempts" "$RST"
    sleep 2
    attempt=$((attempt + 1))
  done
  printf "\n"
  return 1
}

compose_cmd() {
  if docker compose version >/dev/null 2>&1; then
    DC=(docker compose)
  elif command -v docker-compose >/dev/null 2>&1; then
    DC=(docker-compose)
  else
    abort "Neither 'docker compose' nor 'docker-compose' is available."
  fi
}

seed_env() {
  if [ ! -f .env ]; then
    cp .env.example .env
    warn ".env created from .env.example: set OPENROUTER_API_KEY in it."
  fi
  if grep -q '^OPENAI_PROVIDER_URL=' .env 2>/dev/null; then
    warn ".env sets OPENAI_PROVIDER_URL (old corporate-gateway override?); remove it to use OpenRouter."
  fi
}

# Load OPENROUTER_API_KEY from .env without sourcing it.
load_env_key() {
  [ -f .env ] || return 0
  local v
  v="$(grep -E '^OPENROUTER_API_KEY=' .env | tail -n1 | cut -d= -f2- | sed -e 's/^["'"'"']//' -e 's/["'"'"']$//')" || true
  if [ -n "$v" ]; then
    OPENROUTER_API_KEY="$v"
    export OPENROUTER_API_KEY
  fi
}

cmd_stack() {
  hdr "Privacy stack (PasteGuard + Presidio + Firecrawl + sanitizer + Hindsight)"
  require_cmd docker "Docker is not installed."
  docker info >/dev/null 2>&1 || abort "Docker daemon is not reachable."
  compose_cmd
  seed_env
  load_env_key
  [ -n "${OPENROUTER_API_KEY:-}" ] || abort "OPENROUTER_API_KEY is empty. Set it in $SCRIPT_DIR/.env"
  info "Refreshing corporate CA certificates for Docker build..."
  if bash "$SCRIPT_DIR/refresh-corp-ca.sh"; then
    ok "Corporate CA bundle written to presidio/corp-ca.crt"
  else
    warn "refresh-corp-ca.sh failed — proceeding without updated CA bundle."
  fi
  "${DC[@]}" up --build -d
  poll_url "http://localhost:5050/health" 60 "sanitizer-proxy" \
    || { "${DC[@]}" logs --tail 50 sanitizer-proxy || true; abort "sanitizer-proxy never became healthy."; }
  poll_url "http://localhost:4000/health" 30 "pasteguard" || warn "pasteguard not healthy yet"
  poll_url "http://localhost:9077/health" 30 "hindsight" || warn "hindsight not healthy yet (first boot can be slow)"
  poll_url "http://localhost:4002/" 30 "firecrawl" || warn "firecrawl not healthy yet (best-effort)"
}

have_secret() { sbx secret ls 2>/dev/null | grep -qiw "$1"; }

cmd_secrets() {
  local sandbox="" ref="" command=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --sandbox) sandbox="$2"; shift 2 ;;
      --ref) ref="$2"; shift 2 ;;
      --command) command="$2"; shift 2 ;;
      *) abort "secrets: unknown option $1" ;;
    esac
  done
  require_cmd sbx "The 'sbx' CLI is not installed."
  if [ -z "$ref" ] && [ -z "$command" ]; then
    [ -f .env ] || abort "No .env found. Copy .env.example and set OPENROUTER_API_KEY."
    load_env_key
    [ -n "${OPENROUTER_API_KEY:-}" ] || abort "OPENROUTER_API_KEY is empty in .env"
    command="$SCRIPT_DIR/scripts/print-env-key.sh OPENROUTER_API_KEY"
  fi
  local args=(secret set openrouter)
  [ -z "$sandbox" ] || args+=(--sandbox "$sandbox")
  [ -z "$ref" ] || args+=(--ref "$ref")
  [ -z "$command" ] || args+=(--command "$command")
  info "Registering the OpenRouter key (from .env) with the sbx host credential proxy (direct route)."
  info "Running: sbx ${args[*]}"
  sbx "${args[@]}"
  ok "Done. Global secrets are applied at sandbox creation; recreate existing sandboxes to pick them up."
}

cmd_create() {
  local sync=1 route=privacy name="" shared_dir="" publish="" api_port=8642
  local interval=5 dry=0 skip_secret=0
  local user_mounts=() m p
  WORKSPACE=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --sync) sync=1; shift ;;
      --no-sync) sync=0; shift ;;
      --privacy) route=privacy; shift ;;
      --direct) route=direct; shift ;;
      --name) name="$2"; shift 2 ;;
      --shared-dir) shared_dir="$2"; shift 2 ;;
      --workspace) HERMES_WORKSPACE="$2"; shift 2 ;;
      --publish) publish="$2"; shift 2 ;;
      --api-port) api_port="$2"; shift 2 ;;
      --sync-interval) interval="$2"; shift 2 ;;
      --skip-secret-check) skip_secret=1; shift ;;
      --mount|--mount-ro)
        [ $# -ge 2 ] || abort "$1 needs a path"
        m="$2"
        case "$m" in "~"|"~/"*|/*) ;; *) m="$PWD/$m" ;; esac
        p="$(expand_path "$m")"
        [ -d "$p" ] || abort "$1: not a directory: $2"
        if [ "$1" = --mount ]; then
          [ "$p" != / ] && [ "$p" != "${HOME:A}" ] || abort "--mount: refusing read-write mount of $p (use --mount-ro)"
          user_mounts+=("$p")
        else
          user_mounts+=("$p:ro")
        fi
        shift 2 ;;
      --dry-run) dry=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) usage >&2; abort "create: unknown option $1" ;;
    esac
  done

  local ts; ts="$(date +%Y%m%d%H%M%S)"
  [ -n "$name" ] || name="secure-hermes-$ts"
  [ -n "$shared_dir" ] || shared_dir="$DEFAULT_SHARED_DIR"
  shared_dir="$(expand_path "$shared_dir")"

  local bank="hermes"
  [ "$sync" -eq 1 ] || bank="hermes-$ts"

  hdr "Preflight"
  require_cmd sbx "The 'sbx' CLI is not installed. Install it with: brew install docker/tap/sbx (then run: sbx login)"
  ok "sbx CLI available: $(sbx --version 2>/dev/null | head -n1 || echo unknown)"

  if [ "$dry" -eq 1 ] && [ -z "${HERMES_WORKSPACE:-}" ]; then
    WORKSPACE="$HOME/secure-hermes-workspace"
  else
    choose_workspace
  fi

  local kit_args=(--kit "$KITS_DIR/hermes")
  local kit_arg_flags=(--kit-arg "hermes.HERMES_API_PORT=$api_port" --kit-arg "hermes.HINDSIGHT_BANK_PREFIX=$bank")
  kit_args+=(--kit "$KITS_DIR/route-$route")
  local extra_paths=()
  if [ "$sync" -eq 1 ]; then
    kit_args+=(--kit "$KITS_DIR/sync")
    kit_arg_flags+=(--kit-arg "sync.HERMES_SYNC_DIR=$shared_dir" --kit-arg "sync.HERMES_SYNC_INTERVAL=$interval")
    extra_paths+=("$shared_dir")
  fi
  extra_paths+=("${user_mounts[@]}")

  info "Validating kits (v3 source kits: built + inspected; 'sbx kit validate' does not accept them)..."
  sbx kit inspect "$KITS_DIR/hermes" --kit-arg "hermes.HERMES_API_PORT=$api_port" --kit-arg "hermes.HINDSIGHT_BANK_PREFIX=$bank" >/dev/null || abort "kit hermes invalid (is Docker Buildx usable? see README 'Kits')"
  sbx kit inspect "$KITS_DIR/route-$route" >/dev/null || abort "kit route-$route invalid"
  if [ "$sync" -eq 1 ]; then
    sbx kit inspect "$KITS_DIR/sync" --kit-arg "sync.HERMES_SYNC_DIR=$shared_dir" --kit-arg "sync.HERMES_SYNC_INTERVAL=$interval" >/dev/null || abort "kit sync invalid"
  fi
  ok "Kits valid"

  if sbx ls 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$name"; then
    err "Sandbox '$name' already exists (workspace: $(existing_sandbox_workspace "$name"))."
    err "Refusing to reuse it: its kit config would be stale. Remove it first:  sbx rm $name"
    err "Or re-attach without changes:  sbx run --name $name"
    exit 1
  fi

  if [ "$dry" -eq 0 ] && [ "$route" = privacy ]; then
    load_env_key
    [ -n "${OPENROUTER_API_KEY:-}" ] || warn "OPENROUTER_API_KEY missing in .env: the privacy stack (PasteGuard/Hindsight) cannot reach OpenRouter."
  fi
  if [ "$skip_secret" -eq 0 ] && [ "$dry" -eq 0 ] && [ "$route" = direct ]; then
    if ! have_secret openrouter; then
      err "No 'openrouter' secret registered with sbx (needed for --direct)."
      err "Register it (not stored on disk):  ./setup.sh secrets"
      err "(per-sandbox: ./setup.sh secrets --sandbox <name> after creation, then --skip-secret-check)"
      exit 1
    fi
    ok "openrouter secret present"
  fi

  if [ "$route" = privacy ] && [ "$dry" -eq 0 ]; then
    local down=()
    for u in 4000 5050 9077; do
      curl -fsS -o /dev/null --max-time 3 "http://localhost:$u/health" || down+=("$u")
    done
    if [ ${#down[@]} -gt 0 ]; then
      warn "Privacy stack not healthy on port(s): ${down[*]}"
      local ans=""
      if [ -t 0 ]; then
        printf "Start it now with './setup.sh stack'? [y/N] "; IFS= read -r ans
      fi
      case "$ans" in
        y|Y) cmd_stack ;;
        *) abort "Start the stack first: ./setup.sh stack  (or use --direct)" ;;
      esac
    else
      ok "Privacy stack healthy (4000/5050/9077)"
    fi
  fi

  local sbx_cmd=(sbx run --name "$name")
  [ -z "$publish" ] || sbx_cmd+=(-p "$publish:$api_port")
  sbx_cmd+=("${kit_args[@]}" "${kit_arg_flags[@]}" shell "$WORKSPACE" "${extra_paths[@]}")

  if [ "$dry" -eq 1 ]; then
    printf "%s" "${sbx_cmd[0]}"
    local a
    for a in "${sbx_cmd[@]:1}"; do printf " %q" "$a"; done
    printf "\n"
    return 0
  fi

  mkdir -p "$WORKSPACE"
  seed_workspace
  seed_env
  [ "$sync" -eq 0 ] || mkdir -p "$shared_dir"
  info "Sandbox $name | route=$route | sync=$sync | bank=$bank"
  [ -z "$publish" ] || info "Hermes API: http://127.0.0.1:$publish (start 'hermes gateway' in the sandbox)"
  exec "${sbx_cmd[@]}"
}

sub="create"
case "${1:-}" in
  create|stack|secrets) sub="$1"; shift ;;
  -h|--help|help) usage; exit 0 ;;
esac
case "$sub" in
  create) cmd_create "$@" ;;
  stack) cmd_stack ;;
  secrets) cmd_secrets "$@" ;;
esac
