#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
# Version: 1.2.0
# Date:    2025-10-15
# Author:  Sergey Tyurin
# License: MIT
###############################################################################
# build.sh — Smart Docker Compose / Buildx Bake wrapper
# - Local dev:     docker compose build
# - Advanced/Multi-arch/Cache/Push: docker buildx bake -f <compose file>
#
# Requirements:
#   - Docker Engine + Compose v2 preferred (fallback to docker-compose v1)
#   - buildx (for bake / multi-platform / advanced caching)
#   - jq and curl (only when using --refresh-versions)
#
# Usage:
#   ./build.sh [options]
# Options:
#   -s, --service NAME[,NAME]   Build only selected services (default: all)
#   -p, --platform LIST         Target platforms (e.g. linux/amd64,linux/arm64)
#       --push                  Push built images to registry
#       --pull                  Always attempt to pull newer base images
#       --no-cache              Do not use cache
#       --builder NAME          Use/buildx builder name
#   -f, --file FILE             Compose file (auto-detect if omitted)
#   -P, --project NAME          Compose project name (passed as -p)
#       --cache-dir DIR         Buildx local cache dir (default: ./.buildx-cache)
#       --clean-cache           Prune build cache (explicit, off by default)
#       --refresh-versions[=MODE]  Update .env NVM/NODEJS_VERSION (MODE=lts|current; default=lts)
#       --debug                 Enable bash xtrace
#   -h, --help                  Show help
###############################################################################

trap 'echo >&2 "[ERROR] ${BASH_SOURCE[0]}:$LINENO: $BASH_COMMAND"; exit 1' ERR

# ---- Defaults ----
CACHE_DIR="${CACHE_DIR:-.buildx-cache}"
PUSH=0
PULL=0
NO_CACHE=0
CLEAN_CACHE=0
REFRESH_VERSIONS=""
PLATFORM=""
BUILDER_NAME=""
PROJECT_NAME="${COMPOSE_PROJECT_NAME:-}"
COMPOSE_FILE=""
declare -a SERVICES=()

# ---- Helpers ----
log() { echo "[INFO] $*"; }
warn() { echo >&2 "[WARN] $*"; }
fail() { echo >&2 "[ERROR] $*"; exit 1; }
require_cmd() { command -v "$1" >/dev/null 2>&1 || fail "Command not found: $1"; }

usage() {
  sed -n '1,50p' "$0" | sed 's/^# \{0,1\}//' | sed -n '2,40p'
}

# Cross-platform .env upsert (POSIX awk; preserves comments and order)
upsert_env() {
  # Args: FILE KEY VALUE
  local file="$1" key="$2" value="$3"
  [ -f "$file" ] || touch "$file"
  local tmp; tmp="$(mktemp)"
  awk -v k="$key" -v v="$value" '
    BEGIN{found=0}
    /^[[:space:]]*#/ {print; next}
    $0 ~ "^[[:space:]]*"k"=" {print k"="v; found=1; next}
    {print}
    END{if(!found) print k"="v}
  ' "$file" >"$tmp" && mv "$tmp" "$file"
}

detect_compose_cmd() {
  if docker compose version >/dev/null 2>&1; then
    echo "docker compose"
  elif command -v docker-compose >/dev/null 2>&1; then
    echo "docker-compose"
  else
    fail "Docker Compose is not installed"
  fi
}

detect_compose_file() {
  # Respect explicit --file; otherwise autodetect common names
  if [ -n "$COMPOSE_FILE" ]; then
    [ -f "$COMPOSE_FILE" ] || fail "Compose file not found: $COMPOSE_FILE"
    echo "$COMPOSE_FILE"
    return
  fi
  for f in compose.yaml compose.yml docker-compose.yml docker-compose.yaml; do
    if [ -f "$f" ]; then echo "$f"; return; fi
  done
  fail "No compose file found (tried compose.yaml|yml, docker-compose.yml|yaml)"
}

current_builder_driver() {
  # Returns "docker" or "docker-container" if buildx is available
  docker buildx inspect --bootstrap 2>/dev/null | awk -F': ' '/Driver:/ {print $2; exit}'
}

ensure_buildx_and_builder() {
  # Ensure buildx exists and a docker-container builder is selected for multi-arch/push
  require_cmd docker
  if ! docker buildx version >/dev/null 2>&1; then
    fail "docker buildx is required for multi-platform/push/bake"
  fi
  local driver; driver="$(current_builder_driver || true)"
  if [ "$driver" != "docker-container" ]; then
    local name="${BUILDER_NAME:-compose-bake}"
    log "Creating and selecting buildx builder '$name' (docker-container)…"
    docker buildx create --driver docker-container --name "$name" --use >/dev/null
    docker buildx inspect --bootstrap >/dev/null
    BUILDER_NAME="$name"
  fi
}

refresh_versions() {
  # MODE: lts (default) | current
  local mode="${1:-lts}"
  require_cmd curl
  require_cmd jq

  log "Refreshing NVM_VERSION and NODEJS_VERSION ($mode)…"
  local nvm node_major
  nvm="$(curl -fsSL https://api.github.com/repos/nvm-sh/nvm/releases/latest | jq -r '.tag_name')"

  if [ "$mode" = "current" ]; then
    node_major="$(curl -fsSL https://nodejs.org/dist/index.json | jq -r '.[0].version | sub("^v";"") | split(".")[0]')"
  else
    node_major="$(curl -fsSL https://nodejs.org/dist/index.json | jq -r '[.[] | select(.lts != false)][0].version | sub("^v";"") | split(".")[0]')"
  fi

  upsert_env ".env" "NVM_VERSION" "$nvm"
  upsert_env ".env" "NODEJS_VERSION" "$node_major"
}

# ---- Parse args ----
while [ $# -gt 0 ]; do
  case "$1" in
    -s|--service)
      IFS=',' read -r -a arr <<< "${2:-}"; SERVICES+=("${arr[@]}"); shift 2 ;;
    -p|--platform) PLATFORM="${2:-}"; shift 2 ;;
    --push)        PUSH=1; shift ;;
    --pull)        PULL=1; shift ;;
    --no-cache)    NO_CACHE=1; shift ;;
    --builder)     BUILDER_NAME="${2:-}"; shift 2 ;;
    -f|--file)     COMPOSE_FILE="${2:-}"; shift 2 ;;
    -P|--project)  PROJECT_NAME="${2:-}"; shift 2 ;;
    --cache-dir)   CACHE_DIR="${2:-}"; shift 2 ;;
    --clean-cache) CLEAN_CACHE=1; shift ;;
    --refresh-versions)
      # optional next arg: lts|current, else default lts
      if [ "${2:-}" = "lts" ] || [ "${2:-}" = "current" ]; then
        REFRESH_VERSIONS="$2"; shift 2
      else
        REFRESH_VERSIONS="lts"; shift 1
      fi ;;
    --refresh-versions=*) REFRESH_VERSIONS="${1#*=}"; shift 1 ;;
    --debug) set -x; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown option: $1" ;;
  esac
done

# ---- Detect tools and compose file ----
COMPOSE_CMD="$(detect_compose_cmd)"
FILE="$(detect_compose_file)"
log "Using compose file: $FILE"
log "Compose CLI: $COMPOSE_CMD"

# ---- Optional cache prune ----
if [ "$CLEAN_CACHE" -eq 1 ]; then
  if docker buildx version >/dev/null 2>&1; then
    log "Pruning buildx cache (aggressive)…"
    docker buildx prune -af
  else
    warn "buildx not available; skipping buildx prune"
  fi
fi

# ---- Sync .env with user IDs and optional versions ----
touch .env
USER_NAME="${USER:-$(id -un)}"
upsert_env ".env" "USER_ID"    "$(id -u)"
upsert_env ".env" "GROUP_ID"   "$(id -g)"
upsert_env ".env" "USER_NAME"  "$USER_NAME"

if [ -n "$REFRESH_VERSIONS" ]; then
  refresh_versions "$REFRESH_VERSIONS"
else
  log "Skipping versions refresh (use --refresh-versions[=lts|current] to update NVM/Node)."
fi

# ---- Ensure data dir exists ----
if [ ! -d "./data" ]; then
  mkdir -p ./data
  log "Created data directory ./data"
fi

# ---- Choose build path: bake vs compose ----
USE_BAKE=0
if [ -n "$PLATFORM" ]; then
  USE_BAKE=1   # platform requires bake unless encoded in compose file
fi

# Compose v1 does not support '--push'; switch to bake if requested
if [ "$PUSH" -eq 1 ] && [ "$COMPOSE_CMD" = "docker-compose" ]; then
  warn "Compose V1 lacks 'build --push'; switching to buildx bake"
  USE_BAKE=1
fi

# ---- Bake build (multi-arch / push / cache control) ----
if [ "$USE_BAKE" -eq 1 ]; then
  ensure_buildx_and_builder

  # Prepare cache arguments (local cache rotation: write to -tmp, then swap)
  mkdir -p "$CACHE_DIR"
  CACHE_FROM="type=local,src=$CACHE_DIR"
  CACHE_TO="type=local,dest=${CACHE_DIR}-tmp,mode=max"

  log "Building with buildx bake…"
  cmd=( docker buildx bake -f "$FILE" )
  [ -n "$BUILDER_NAME" ] && cmd+=( --builder "$BUILDER_NAME" )
  [ "$PUSH" -eq 1 ] && cmd+=( --push )
  [ "$PULL" -eq 1 ] && cmd+=( --pull )
  [ "$NO_CACHE" -eq 1 ] && cmd+=( --no-cache )
  # Platform / cache overrides
  [ -n "$PLATFORM" ] && cmd+=( --set "*.platform=$PLATFORM" )
  cmd+=( --set "*.cache-from=$CACHE_FROM" )
  cmd+=( --set "*.cache-to=$CACHE_TO" )
  # Targets (services)
  if [ "${#SERVICES[@]}" -gt 0 ]; then
    cmd+=( "${SERVICES[@]}" )
  fi

  printf '[INFO] Exec: %q ' "${cmd[@]}"; echo
  "${cmd[@]}"

  # Rotate cache on success
  if [ -d "${CACHE_DIR}-tmp" ]; then
    rm -rf "$CACHE_DIR"
    mv "${CACHE_DIR}-tmp" "$CACHE_DIR"
  fi

  log "Build completed (bake)."
  exit 0
fi

# ---- Compose build (local dev) ----
# BuildKit is default in modern Docker; envs kept for older setups
export DOCKER_BUILDKIT=1
export COMPOSE_DOCKER_CLI_BUILD=1

echo "Cleaning unused build cache …"
docker builder prune -f

log "Building with docker compose build…"
cmd=( $COMPOSE_CMD )
[ -n "$PROJECT_NAME" ] && cmd+=( -p "$PROJECT_NAME" )
cmd+=( -f "$FILE" build )
[ "$NO_CACHE" -eq 1 ] && cmd+=( --no-cache )
[ "$PULL" -eq 1 ] && cmd+=( --pull )
[ "$PUSH" -eq 1 ] && cmd+=( --push )         # supported in Compose v2
[ -n "$BUILDER_NAME" ] && cmd+=( --builder "$BUILDER_NAME" )
if [ "${#SERVICES[@]}" -gt 0 ]; then
  cmd+=( "${SERVICES[@]}" )
fi

printf '[INFO] Exec: %q ' "${cmd[@]}"; echo
"${cmd[@]}"

echo
log "Docker image(s) built successfully."
echo "Run the containers by ./run-docker.sh or  with: $COMPOSE_CMD -f $FILE up -d"
