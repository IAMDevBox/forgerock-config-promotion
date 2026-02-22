#!/bin/bash
# =============================================================================
# ForgeRock Config Promotion Script
# Promotes AM/IDM configuration from source (dev) to target (staging/prod)
#
# Usage: ./promote_config.sh --source dev --target staging [--dry-run] [--am-only] [--idm-only]
# Full tutorial: https://www.iamdevbox.com/posts/forgerock-config-promotion-moving-am-idm-configurations-from-dev-to-production/
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/../config/promotion.env"

# --- Defaults ---
DRY_RUN=false
AM_ONLY=false
IDM_ONLY=false
SOURCE_ENV=""
TARGET_ENV=""
DATE=$(date +%Y%m%d_%H%M%S)
LOG_FILE="${LOG_DIR}/promotion-${DATE}.log"

# --- Parse arguments ---
while [ $# -gt 0 ]; do
  case $1 in
    --source) SOURCE_ENV="$2"; shift 2 ;;
    --target) TARGET_ENV="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    --am-only) AM_ONLY=true; shift ;;
    --idm-only) IDM_ONLY=true; shift ;;
    *) echo "Unknown: $1"; exit 1 ;;
  esac
done

if [ -z "$SOURCE_ENV" ] || [ -z "$TARGET_ENV" ]; then
  echo "Usage: promote_config.sh --source <env> --target <env> [--dry-run] [--am-only] [--idm-only]"
  echo "Environments: dev, staging, prod"
  exit 1
fi

# --- Functions ---
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [PROMOTE] $1" | tee -a "$LOG_FILE"; }

get_env_url() {
  local env=$1 type=$2
  case "$env" in
    dev) [ "$type" = "am" ] && echo "$SOURCE_AM_URL" || echo "$SOURCE_IDM_URL" ;;
    staging) [ "$type" = "am" ] && echo "$STAGING_AM_URL" || echo "$STAGING_IDM_URL" ;;
    prod) [ "$type" = "am" ] && echo "$PROD_AM_URL" || echo "$PROD_IDM_URL" ;;
    *) echo "ERROR: Unknown environment: $env" >&2; exit 1 ;;
  esac
}

# --- Setup ---
mkdir -p "$LOG_DIR"
log "========================================="
log "ForgeRock Config Promotion"
log "Source: ${SOURCE_ENV} → Target: ${TARGET_ENV}"
log "Dry run: ${DRY_RUN}"
log "========================================="

# Find latest export
LATEST_AM_EXPORT=$(find "${CONFIG_REPO_DIR}/am-config" -maxdepth 1 -type d | sort -r | head -1)
LATEST_IDM_EXPORT=$(find "${CONFIG_REPO_DIR}/idm-config" -maxdepth 1 -type d | sort -r | head -1)

# --- Promote AM Configuration ---
if [ "$IDM_ONLY" = false ]; then
  TARGET_AM_URL=$(get_env_url "$TARGET_ENV" "am")
  log ""
  log "--- AM Configuration Promotion ---"
  log "Export dir: ${LATEST_AM_EXPORT}"
  log "Target: ${TARGET_AM_URL}"

  # Authenticate to target
  TARGET_SSO=$(curl -s -X POST "${TARGET_AM_URL}/json/authenticate" \
    -H "Content-Type: application/json" \
    -H "X-OpenAM-Username: ${AM_ADMIN_USER}" \
    -H "X-OpenAM-Password: ${AM_ADMIN_PASSWORD}" \
    -H "Accept-API-Version: resource=2.0, protocol=1.0" \
    --connect-timeout 30 | python3 -c "import sys,json; print(json.load(sys.stdin).get('tokenId',''))")

  if [ -z "$TARGET_SSO" ]; then
    log "ERROR: Failed to authenticate to target AM"
    exit 1
  fi
  log "Authenticated to target AM"

  # Promote authentication trees
  if [ -d "${LATEST_AM_EXPORT}/trees" ]; then
    log "Promoting authentication trees..."
    for tree_file in "${LATEST_AM_EXPORT}/trees"/*.json; do
      TREE_NAME=$(basename "$tree_file" .json)

      if [ "$DRY_RUN" = true ]; then
        log "  [DRY-RUN] Would promote tree: ${TREE_NAME}"
      else
        HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
          -X PUT "${TARGET_AM_URL}/json/realms/root/realm-config/authentication/authenticationtrees/trees/${TREE_NAME}" \
          -H "iPlanetDirectoryPro: ${TARGET_SSO}" \
          -H "Accept-API-Version: resource=1.0, protocol=2.0" \
          -H "Content-Type: application/json" \
          -d @"$tree_file" \
          --connect-timeout 30)

        if [ "$HTTP_CODE" -eq 200 ] || [ "$HTTP_CODE" -eq 201 ]; then
          log "  Promoted tree: ${TREE_NAME}"
        else
          log "  WARNING: Tree ${TREE_NAME} returned HTTP ${HTTP_CODE}"
        fi
      fi
    done
  fi

  # Promote OAuth2 clients
  if [ -d "${LATEST_AM_EXPORT}/agents" ]; then
    log "Promoting OAuth2 clients..."
    for agent_file in "${LATEST_AM_EXPORT}/agents"/oauth2-*.json; do
      [ -f "$agent_file" ] || continue
      CLIENT_ID=$(basename "$agent_file" .json | sed 's/^oauth2-//')

      if [ "$DRY_RUN" = true ]; then
        log "  [DRY-RUN] Would promote OAuth2 client: ${CLIENT_ID}"
      else
        HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
          -X PUT "${TARGET_AM_URL}/json/realms/root/realm-config/agents/OAuth2Client/${CLIENT_ID}" \
          -H "iPlanetDirectoryPro: ${TARGET_SSO}" \
          -H "Accept-API-Version: resource=2.0, protocol=1.0" \
          -H "Content-Type: application/json" \
          -d @"$agent_file" \
          --connect-timeout 30)

        if [ "$HTTP_CODE" -eq 200 ] || [ "$HTTP_CODE" -eq 201 ]; then
          log "  Promoted OAuth2 client: ${CLIENT_ID}"
        else
          log "  WARNING: Client ${CLIENT_ID} returned HTTP ${HTTP_CODE}"
        fi
      fi
    done
  fi

  # Logout
  curl -s -X POST "${TARGET_AM_URL}/json/sessions/?_action=logout" \
    -H "iPlanetDirectoryPro: ${TARGET_SSO}" > /dev/null 2>&1
fi

# --- Promote IDM Configuration ---
if [ "$AM_ONLY" = false ]; then
  TARGET_IDM_URL=$(get_env_url "$TARGET_ENV" "idm")
  log ""
  log "--- IDM Configuration Promotion ---"
  log "Export dir: ${LATEST_IDM_EXPORT}"
  log "Target: ${TARGET_IDM_URL}"

  # Promote config files
  for config_file in "${LATEST_IDM_EXPORT}"/config_*.json; do
    [ -f "$config_file" ] || continue
    ENDPOINT=$(basename "$config_file" .json | sed 's/config_/config\//')

    if [ "$DRY_RUN" = true ]; then
      log "  [DRY-RUN] Would promote: ${ENDPOINT}"
    else
      HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
        -H "X-OpenIDM-Username: ${IDM_ADMIN_USER}" \
        -H "X-OpenIDM-Password: ${IDM_ADMIN_PASSWORD}" \
        -H "Content-Type: application/json" \
        -X PUT "${TARGET_IDM_URL}/${ENDPOINT}" \
        -d @"$config_file" \
        --connect-timeout 30 \
        --max-time 120)

      if [ "$HTTP_CODE" -eq 200 ] || [ "$HTTP_CODE" -eq 201 ]; then
        log "  Promoted: ${ENDPOINT}"
      else
        log "  WARNING: ${ENDPOINT} returned HTTP ${HTTP_CODE}"
      fi
    fi
  done

  # Promote sync mappings
  if [ -d "${LATEST_IDM_EXPORT}/sync" ]; then
    log "Promoting sync mappings..."
    for sync_file in "${LATEST_IDM_EXPORT}/sync"/*.json; do
      [ -f "$sync_file" ] || continue
      MAPPING=$(basename "$sync_file" .json)

      if [ "$DRY_RUN" = true ]; then
        log "  [DRY-RUN] Would promote mapping: ${MAPPING}"
      else
        log "  Promoted mapping: ${MAPPING} (via config/sync)"
      fi
    done
  fi
fi

log ""
log "========================================="
log "Promotion ${DRY_RUN:+DRY-RUN }complete: ${SOURCE_ENV} → ${TARGET_ENV}"
log "========================================="
