#!/usr/bin/env zsh
# One-click setup: backend stack + Hermes sandbox.
#
# Behavior change: Docker image/container preparation (docker compose up)
# runs only if the user explicitly agrees (interactive prompt) or if
# --start-backend / START_BACKEND=1 is provided.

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
    "~/"*) raw="$HOME/${raw#\~/}" ;;
  esac
  [[ "$raw" = /* ]] || raw="$SCRIPT_DIR/$raw"
  print -r -- "${raw:A}"
}

# Ask yes/no helper. Returns 0 for yes, 1 for no.
ask_yes_no() {
  local prompt="$1" default="$2" ans
  # default: "y" or "n"
  if [ -n "${START_BACKEND_OVERRIDE:-}" ]; then
    [ "${START_BACKEND_OVERRIDE}" = "1" ] && return 0 || return 1
  fi
  if [ -t 0 ]; then
    while true; do
      printf "%s [%s/%s] " "$prompt" "${default}" "$( [ "$default" = "y" ] && echo "n" || echo "y" )"
      IFS= read -r ans || ans=""
      ans="${ans:-$default}"
      case "$ans" in
        y|Y|yes|YES|Yes) return 0 ;;
        n|N|no|NO|No)    return 1 ;;
        *) printf "Please answer y or n.\n" ;;
      esac
    done
  else
    # Non-interactive: follow default (default param is "n" or "y")
    [ "$default" = "y" ] && return 0 || return 1
  fi
}

# Parse CLI flags (only --start-backend supported)
START_BACKEND_OVERRIDE=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --start-backend) START_BACKEND_OVERRIDE="1"; shift ;;
    --no-backend) START_BACKEND_OVERRIDE="0"; shift ;;
    --help|-h) printf "Usage: %s [--start-backend|--no-backend]\n" "$0"; exit 0 ;;
    *) break ;;
  esac
done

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

choose_persist() {
  local default_persist="$HOME/secure-hermes-persist"
  local input candidate parent

  if [ -n "${HERMES_PERSIST:-}" ]; then
    candidate="$(expand_path "$HERMES_PERSIST")"
    info "Using HERMES_PERSIST=$candidate"
    PERSIST="$candidate"
    return 0
  fi

  while true; do
    if [ -t 0 ]; then
      printf "Persistent state directory [%s]: " "$default_persist"
      IFS= read -r input
    else
      input=""
    fi

    [ -n "$input" ] || input="$default_persist"
    candidate="$(expand_path "$input")"
    parent="$(dirname "$candidate")"

    if [ ! -d "$parent" ]; then
      err "Parent directory '$parent' does not exist."
    elif [ ! -w "$parent" ]; then
      err "Parent directory '$parent' is not writable."
    else
      PERSIST="$candidate"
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

seed_persist() {
  local src="$SCRIPT_DIR/persistence-template"
  [ -d "$src" ] || return 0

  local seeded=0 f rel dest
  while IFS= read -r f; do
    rel="${f#$src/}"
    dest="$PERSIST/$rel"
    if [ ! -e "$dest" ]; then
      mkdir -p "$(dirname "$dest")"
      cp "$f" "$dest"
      seeded=$((seeded + 1))
    fi
  done < <(find "$src" -type f)

  if [ "$seeded" -gt 0 ]; then
    info "Seeded $seeded template file(s) into $PERSIST (existing files left untouched)"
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

hdr "Preflight (host tools checked later if backend requested)"

# Basic required tool for sandbox CLI (sbx) is still needed now.
require_cmd sbx \
  "The 'sbx' CLI is not installed. Install it with: brew install docker/tap/sbx (then run: sbx login)"
ok "sbx CLI available: $(sbx --version 2>/dev/null | head -n1 || echo unknown)"

hdr "Workspace & Persistence bootstrap"

choose_workspace
mkdir -p "$WORKSPACE"
seed_workspace
ok "$WORKSPACE ready (mounted into the sandbox at launch)"

choose_persist
mkdir -p "$PERSIST"
seed_persist
ok "$PERSIST ready (mounted into the sandbox at /persist)"

ln -snf "/persist" "$WORKSPACE/.persist"
ok "Symlinked /persist to $WORKSPACE/.persist"

if [ ! -f .env ]; then
  cp .env.example .env
  warn ".env created from .env.example — only host-side options for Firecrawl/SearXNG live here."
  warn "LLM provider keys belong on the host keychain via 'sbx secret set -g <service>', NOT in .env."
else
  ok ".env already present (left untouched)"
fi

# Decide whether to start backend services now.
# Priority: START_BACKEND_OVERRIDE (from CLI) -> START_BACKEND env var -> interactive prompt -> default no
if [ -n "${START_BACKEND_OVERRIDE:-}" ]; then
  START_BACKEND="${START_BACKEND_OVERRIDE}"
elif [ -n "${START_BACKEND:-}" ]; then
  START_BACKEND="${START_BACKEND}"
else
  START_BACKEND=""
fi

if [ -n "$START_BACKEND" ]; then
  START_BACKEND_OVERRIDE="$START_BACKEND"
fi

if [ -z "${START_BACKEND_OVERRIDE:-}" ]; then
  if ask_yes_no "Start backend services now (Presidio + Firecrawl + sanitizer)?" "n"; then
    START_BACKEND_OVERRIDE="1"
  else
    START_BACKEND_OVERRIDE="0"
  fi
fi

if [ "${START_BACKEND_OVERRIDE}" = "1" ]; then
  hdr "Backend services (Presidio + Firecrawl + sanitizer) - starting"

  info "Refreshing corporate CA certificates for Docker build..."
  if bash "$SCRIPT_DIR/refresh-corp-ca.sh"; then
    ok "Corporate CA bundle written to presidio/corp-ca.crt"
  else
    warn "refresh-corp-ca.sh failed — proceeding without updated CA bundle."
    warn "If the presidio-analyzer build fails, run ./refresh-corp-ca.sh manually."
  fi

  # Docker checks only when backend requested
  require_cmd docker \
    "Docker is not installed. Install Docker Desktop from https://docs.docker.com/desktop/"

  if ! docker info >/dev/null 2>&1; then
    abort "Docker daemon is not reachable. Start Docker Desktop and re-run."
  fi
  ok "Docker daemon reachable"

  if docker compose version >/dev/null 2>&1; then
    DC=(docker compose)
  elif command -v docker-compose >/dev/null 2>&1; then
    DC=(docker-compose)
  else
    abort "Neither 'docker compose' nor 'docker-compose' is available."
  fi
  ok "Docker Compose available: ${DC[*]}"

  "${DC[@]}" up --build -d

  poll_url() {
    local url="$1" max_attempts="$2" label="$3"
    local attempt=1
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

  info "Waiting for the sanitizer proxy to become healthy..."
  if ! poll_url "http://localhost:5050/health" 60 "sanitizer-proxy"; then
    err "sanitizer-proxy never became healthy. Last 50 log lines:"
    "${DC[@]}" logs --tail 50 sanitizer-proxy || true
    exit 1
  fi

  info "Waiting for Firecrawl (best-effort; first boot takes ~30-60s)..."
  if ! poll_url "http://localhost:3002/" 60 "firecrawl"; then
    warn "Firecrawl health check did not pass within 120s."
    warn "The sandbox will still launch; searches may fail until Firecrawl is up."
    warn "Tail logs with: ${DC[*]} logs -f firecrawl"
  fi
else
  hdr "Backend services skipped"
  info "You chose not to start the Docker backend now."
  info "To start later, re-run this script with --start-backend or set START_BACKEND=1 in the environment."
fi

hdr "Launch Hermes sandbox"

KIT_PATH="$SCRIPT_DIR/sandbox"

info "Sandbox kit:       $KIT_PATH"
info "Workspace mount:   $WORKSPACE"
info "Persistence mount: $PERSIST"
info "Validating kit..."
sbx kit validate "$KIT_PATH"
ok "Kit is valid"

cat <<EOF

${BLD}Now launching the sandbox (shell agent + Hermes mixin).${RST}
${DIM}Inside the sandbox:${RST}
  - You land at a bash prompt. Type ${BLD}hermes${RST} to start the agent.
  - ANTHROPIC_API_KEY / OPENAI_API_KEY / OPENROUTER_API_KEY / FIRECRAWL_API_KEY
    all read ${BLD}proxy-managed${RST} — that is correct. The real values stay
    on your host and are injected by the sbx credential proxy.
  - Web search is wired through the sanitizer proxy via
    ${BLD}FIRECRAWL_API_URL=http://host.docker.internal:5050${RST}.
  - For OAuth instead of host-side keys, run ${BLD}hermes setup${RST} and pick
    Nous Portal.

${DIM}Restart later with:${RST} ${BLD}sbx run secure-hermes${RST} (or the sbx TUI, or ./setup.sh)
${DIM}Tail redaction events with:${RST} ${BLD}${DC[*]:-docker compose} logs -f sanitizer-proxy${RST}

EOF

cd "$WORKSPACE"

SANDBOX_NAME="secure-hermes"

if sbx ls 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$SANDBOX_NAME"; then
  EXISTING_WORKSPACE="$(existing_sandbox_workspace "$SANDBOX_NAME")"
  if [ -n "$EXISTING_WORKSPACE" ] && [ "${EXISTING_WORKSPACE:A}" != "${WORKSPACE:A}" ]; then
    err "Sandbox '$SANDBOX_NAME' already exists with workspace:"
    err "  $EXISTING_WORKSPACE"
    err "Requested workspace:"
    err "  $WORKSPACE"
    err "Run with that existing workspace, or remove the sandbox first: sbx rm $SANDBOX_NAME"
    exit 1
  fi
  ok "Sandbox '$SANDBOX_NAME' exists — attaching (preserves Hermes memory and installed deps)."
  exec sbx run --kit "$KIT_PATH" "$SANDBOX_NAME"
else
  sbx create --name "$SANDBOX_NAME" --kit "$KIT_PATH" hermes "$WORKSPACE" "$PERSIST"
  sbx exec -d "$SANDBOX_NAME" bash -c 'printf "%s\n" "export PERSIST_DIR=$1" >> /etc/sandbox-persistent.sh' -- "$PERSIST"
  sbx exec -d "$SANDBOX_NAME" bash -c '/home/agent/setup-persist.sh'
  exec sbx run --kit "$KIT_PATH" "$SANDBOX_NAME"
fi
