#!/bin/bash
# =============================================================================
# ForgeRock AM Configuration Export Script
# Exports AM configuration (realms, services, agents, trees) via REST API
#
# Usage: ./export_am_config.sh [--realm <realm>] [--trees-only]
# Full tutorial: https://www.iamdevbox.com/posts/forgerock-config-promotion-moving-am-idm-configurations-from-dev-to-production/
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/../config/promotion.env"

REALM="/"
TREES_ONLY=false
DATE=$(date +%Y%m%d_%H%M%S)
EXPORT_DIR="${CONFIG_REPO_DIR}/am-config/${DATE}"

for arg in "$@"; do
  case $arg in
    --realm) shift; REALM="$1"; shift ;;
    --trees-only) TREES_ONLY=true ;;
  esac
done

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [AM-EXPORT] $1"; }

# --- Authenticate ---
log "Authenticating to AM at ${SOURCE_AM_URL}..."
SSO_TOKEN=$(curl -s -X POST "${SOURCE_AM_URL}/json/authenticate" \
  -H "Content-Type: application/json" \
  -H "X-OpenAM-Username: ${AM_ADMIN_USER}" \
  -H "X-OpenAM-Password: ${AM_ADMIN_PASSWORD}" \
  -H "Accept-API-Version: resource=2.0, protocol=1.0" \
  --connect-timeout 30 | python3 -c "import sys,json; print(json.load(sys.stdin).get('tokenId',''))")

if [ -z "$SSO_TOKEN" ]; then
  log "ERROR: Authentication failed"
  exit 1
fi
log "Authenticated successfully"

mkdir -p "$EXPORT_DIR"

# --- Encode realm path for API ---
REALM_PATH=$(echo "$REALM" | sed 's|/|%2F|g; s|^%2F||')
if [ "$REALM" = "/" ]; then
  REALM_API="realms/root"
else
  REALM_API="realms/root/realms/${REALM_PATH}"
fi

# --- Export authentication trees ---
log "Exporting authentication trees..."
TREES_DIR="${EXPORT_DIR}/trees"
mkdir -p "$TREES_DIR"

TREE_LIST=$(curl -s "${SOURCE_AM_URL}/json/${REALM_API}/realm-config/authentication/authenticationtrees/trees?_queryFilter=true" \
  -H "iPlanetDirectoryPro: ${SSO_TOKEN}" \
  -H "Accept-API-Version: resource=1.0, protocol=2.0")

echo "$TREE_LIST" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for tree in data.get('result', []):
    tree_id = tree.get('_id', '')
    if tree_id:
        print(tree_id)
" 2>/dev/null | while IFS= read -r tree_name; do
  if [ -n "$tree_name" ]; then
    curl -s "${SOURCE_AM_URL}/json/${REALM_API}/realm-config/authentication/authenticationtrees/trees/${tree_name}" \
      -H "iPlanetDirectoryPro: ${SSO_TOKEN}" \
      -H "Accept-API-Version: resource=1.0, protocol=2.0" | python3 -m json.tool > "${TREES_DIR}/${tree_name}.json" 2>/dev/null
    log "  Exported tree: ${tree_name}"
  fi
done

TREE_COUNT=$(find "$TREES_DIR" -name "*.json" -type f | wc -l | tr -d ' ')
log "Exported ${TREE_COUNT} authentication trees"

if [ "$TREES_ONLY" = true ]; then
  log "Trees-only mode: skipping other exports"
  exit 0
fi

# --- Export services ---
log "Exporting realm services..."
SERVICES_DIR="${EXPORT_DIR}/services"
mkdir -p "$SERVICES_DIR"

declare -a SERVICE_TYPES=(
  "authentication"
  "agents"
  "services"
)

for svc_type in "${SERVICE_TYPES[@]}"; do
  SERVICE_FILE="${SERVICES_DIR}/${svc_type}.json"
  curl -s "${SOURCE_AM_URL}/json/${REALM_API}/realm-config/${svc_type}?_queryFilter=true" \
    -H "iPlanetDirectoryPro: ${SSO_TOKEN}" \
    -H "Accept-API-Version: resource=1.0, protocol=2.0" | python3 -m json.tool > "$SERVICE_FILE" 2>/dev/null
  log "  Exported ${svc_type}"
done

# --- Export OAuth2 clients ---
log "Exporting OAuth2 clients..."
AGENTS_DIR="${EXPORT_DIR}/agents"
mkdir -p "$AGENTS_DIR"

AGENT_LIST=$(curl -s "${SOURCE_AM_URL}/json/${REALM_API}/realm-config/agents/OAuth2Client?_queryFilter=true" \
  -H "iPlanetDirectoryPro: ${SSO_TOKEN}" \
  -H "Accept-API-Version: resource=2.0, protocol=1.0")

echo "$AGENT_LIST" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for agent in data.get('result', []):
    agent_id = agent.get('_id', '')
    if agent_id:
        print(agent_id)
" 2>/dev/null | while IFS= read -r client_id; do
  if [ -n "$client_id" ]; then
    curl -s "${SOURCE_AM_URL}/json/${REALM_API}/realm-config/agents/OAuth2Client/${client_id}" \
      -H "iPlanetDirectoryPro: ${SSO_TOKEN}" \
      -H "Accept-API-Version: resource=2.0, protocol=1.0" | python3 -m json.tool > "${AGENTS_DIR}/oauth2-${client_id}.json" 2>/dev/null
    log "  Exported OAuth2 client: ${client_id}"
  fi
done

# --- Export SAML entities ---
log "Exporting SAML entities..."
SAML_DIR="${EXPORT_DIR}/saml"
mkdir -p "$SAML_DIR"

SAML_LIST=$(curl -s "${SOURCE_AM_URL}/json/${REALM_API}/realm-config/saml2?_queryFilter=true" \
  -H "iPlanetDirectoryPro: ${SSO_TOKEN}" \
  -H "Accept-API-Version: resource=1.0, protocol=2.0" 2>/dev/null)

if echo "$SAML_LIST" | python3 -m json.tool > /dev/null 2>&1; then
  echo "$SAML_LIST" | python3 -m json.tool > "${SAML_DIR}/saml-entities.json"
  log "  Exported SAML entities"
fi

# --- Logout ---
curl -s -X POST "${SOURCE_AM_URL}/json/sessions/?_action=logout" \
  -H "iPlanetDirectoryPro: ${SSO_TOKEN}" > /dev/null 2>&1

TOTAL_FILES=$(find "$EXPORT_DIR" -name "*.json" -type f | wc -l | tr -d ' ')
log "Export complete: ${TOTAL_FILES} files in ${EXPORT_DIR}"
