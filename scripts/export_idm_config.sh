#!/bin/bash
# =============================================================================
# ForgeRock IDM Configuration Export Script
# Exports IDM configuration, sync mappings, connectors, and managed objects
#
# Usage: ./export_idm_config.sh [--include-data]
# Full tutorial: https://www.iamdevbox.com/posts/forgerock-config-promotion-moving-am-idm-configurations-from-dev-to-production/
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/../config/promotion.env"

INCLUDE_DATA=false
DATE=$(date +%Y%m%d_%H%M%S)
EXPORT_DIR="${CONFIG_REPO_DIR}/idm-config/${DATE}"

for arg in "$@"; do
  case $arg in
    --include-data) INCLUDE_DATA=true ;;
  esac
done

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [IDM-EXPORT] $1"; }

mkdir -p "$EXPORT_DIR"
log "Exporting IDM configuration from ${SOURCE_IDM_URL}..."

# --- Export config endpoints ---
declare -a CONFIG_ENDPOINTS=(
  "config"
  "config/managed"
  "config/sync"
  "config/provisioner.openicf"
  "config/authentication"
  "config/policy"
  "config/emailTemplate"
  "config/ui/configuration"
  "config/endpoint"
  "config/servletfilter"
)

for endpoint in "${CONFIG_ENDPOINTS[@]}"; do
  SAFE_NAME=$(echo "$endpoint" | tr '/' '_')
  OUTPUT_FILE="${EXPORT_DIR}/${SAFE_NAME}.json"

  HTTP_CODE=$(curl -s -o "$OUTPUT_FILE" -w "%{http_code}" \
    -H "X-OpenIDM-Username: ${IDM_ADMIN_USER}" \
    -H "X-OpenIDM-Password: ${IDM_ADMIN_PASSWORD}" \
    -H "Content-Type: application/json" \
    -X GET "${SOURCE_IDM_URL}/${endpoint}" \
    --connect-timeout 30 \
    --max-time 120)

  if [ "$HTTP_CODE" -eq 200 ]; then
    python3 -m json.tool "$OUTPUT_FILE" > "${OUTPUT_FILE}.tmp" 2>/dev/null && mv "${OUTPUT_FILE}.tmp" "$OUTPUT_FILE"
    log "  Exported ${endpoint}"
  else
    log "  WARNING: ${endpoint} returned HTTP ${HTTP_CODE}"
    rm -f "$OUTPUT_FILE"
  fi
done

# --- Export sync mappings individually ---
log "Exporting sync mappings..."
SYNC_DIR="${EXPORT_DIR}/sync"
mkdir -p "$SYNC_DIR"

SYNC_CONFIG=$(curl -s \
  -H "X-OpenIDM-Username: ${IDM_ADMIN_USER}" \
  -H "X-OpenIDM-Password: ${IDM_ADMIN_PASSWORD}" \
  -X GET "${SOURCE_IDM_URL}/config/sync" 2>/dev/null)

if [ -n "$SYNC_CONFIG" ]; then
  echo "$SYNC_CONFIG" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for mapping in data.get('mappings', []):
    name = mapping.get('name', 'unknown')
    with open('${SYNC_DIR}/' + name + '.json', 'w') as f:
        json.dump(mapping, f, indent=2)
    print(name)
" 2>/dev/null | while IFS= read -r mapping_name; do
    log "  Exported mapping: ${mapping_name}"
  done
fi

# --- Export connector configurations ---
log "Exporting connectors..."
CONN_DIR="${EXPORT_DIR}/connectors"
mkdir -p "$CONN_DIR"

CONN_LIST=$(curl -s \
  -H "X-OpenIDM-Username: ${IDM_ADMIN_USER}" \
  -H "X-OpenIDM-Password: ${IDM_ADMIN_PASSWORD}" \
  -X GET "${SOURCE_IDM_URL}/config?_queryFilter=_id+sw+'provisioner.openicf'" 2>/dev/null)

if [ -n "$CONN_LIST" ]; then
  echo "$CONN_LIST" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for item in data.get('result', []):
    config_id = item.get('_id', '')
    if config_id:
        print(config_id)
" 2>/dev/null | while IFS= read -r conn_id; do
    SAFE_ID=$(echo "$conn_id" | tr '/' '_')
    curl -s \
      -H "X-OpenIDM-Username: ${IDM_ADMIN_USER}" \
      -H "X-OpenIDM-Password: ${IDM_ADMIN_PASSWORD}" \
      -X GET "${SOURCE_IDM_URL}/config/${conn_id}" | python3 -m json.tool > "${CONN_DIR}/${SAFE_ID}.json" 2>/dev/null
    log "  Exported connector: ${conn_id}"
  done
fi

# --- Optionally export managed object schemas ---
if [ "$INCLUDE_DATA" = true ]; then
  log "Exporting managed object data..."
  DATA_DIR="${EXPORT_DIR}/data"
  mkdir -p "$DATA_DIR"

  for object_type in user role assignment; do
    PAGE=0
    TOTAL=0
    while true; do
      OFFSET=$((PAGE * 1000))
      RESULT=$(curl -s \
        -H "X-OpenIDM-Username: ${IDM_ADMIN_USER}" \
        -H "X-OpenIDM-Password: ${IDM_ADMIN_PASSWORD}" \
        -X GET "${SOURCE_IDM_URL}/managed/${object_type}?_queryFilter=true&_pageSize=1000&_pagedResultsOffset=${OFFSET}" 2>/dev/null)

      COUNT=$(echo "$RESULT" | python3 -c "import sys,json; print(len(json.load(sys.stdin).get('result',[])))" 2>/dev/null || echo 0)

      if [ "$COUNT" -eq 0 ]; then break; fi

      echo "$RESULT" | python3 -m json.tool > "${DATA_DIR}/${object_type}_page${PAGE}.json" 2>/dev/null
      TOTAL=$((TOTAL + COUNT))
      PAGE=$((PAGE + 1))

      MORE=$(echo "$RESULT" | python3 -c "import sys,json; print(json.load(sys.stdin).get('pagedResultsCookie',''))" 2>/dev/null || echo "")
      if [ -z "$MORE" ] || [ "$MORE" = "None" ]; then break; fi
    done
    log "  Exported managed/${object_type}: ${TOTAL} records"
  done
fi

TOTAL_FILES=$(find "$EXPORT_DIR" -name "*.json" -type f | wc -l | tr -d ' ')
log "IDM export complete: ${TOTAL_FILES} files in ${EXPORT_DIR}"
