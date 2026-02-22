#!/bin/bash
# =============================================================================
# ForgeRock Configuration Validation Script
# Validates exported AM/IDM configuration before promotion
#
# Usage: ./validate_config.sh <export_dir>
# Full tutorial: https://www.iamdevbox.com/posts/forgerock-config-promotion-moving-am-idm-configurations-from-dev-to-production/
# =============================================================================

set -euo pipefail

EXPORT_DIR="${1:?Usage: validate_config.sh <export_dir>}"
ERRORS=0
WARNINGS=0

log() { echo "[VALIDATE] $1"; }
error() { echo "[ERROR] $1" >&2; ((ERRORS++)); }
warn() { echo "[WARNING] $1" >&2; ((WARNINGS++)); }

if [ ! -d "$EXPORT_DIR" ]; then
  error "Directory not found: ${EXPORT_DIR}"
  exit 1
fi

log "Validating configuration in: ${EXPORT_DIR}"
log "========================================="

# --- Check 1: JSON validity ---
log "Check 1: JSON syntax validation..."
while IFS= read -r json_file; do
  if ! python3 -m json.tool "$json_file" > /dev/null 2>&1; then
    error "Invalid JSON: ${json_file}"
  fi
done < <(find "$EXPORT_DIR" -name "*.json" -type f)
JSON_COUNT=$(find "$EXPORT_DIR" -name "*.json" -type f | wc -l | tr -d ' ')
log "  Checked ${JSON_COUNT} JSON files"

# --- Check 2: No hardcoded secrets ---
log "Check 2: Scanning for hardcoded secrets..."
PATTERNS=("password" "secret" "apiKey" "privateKey" "token")
for pattern in "${PATTERNS[@]}"; do
  MATCHES=$(grep -rl "\"${pattern}\"" "$EXPORT_DIR" --include="*.json" 2>/dev/null | head -20)
  if [ -n "$MATCHES" ]; then
    while IFS= read -r match_file; do
      # Check if value is not empty/placeholder
      HAS_VALUE=$(python3 -c "
import json, sys
try:
    data = json.load(open('${match_file}'))
    def check(d, key='${pattern}'):
        if isinstance(d, dict):
            for k, v in d.items():
                if key.lower() in k.lower() and isinstance(v, str) and len(v) > 3 and v not in ['null', 'changeme', '&{PLACEHOLDER}', '']:
                    return True
                if check(v, key): return True
        if isinstance(d, list):
            for item in d:
                if check(item, key): return True
        return False
    print('yes' if check(data) else 'no')
except: print('no')
" 2>/dev/null)
      if [ "$HAS_VALUE" = "yes" ]; then
        warn "Potential secret in ${match_file} (field containing '${pattern}')"
      fi
    done <<< "$MATCHES"
  fi
done

# --- Check 3: Authentication tree integrity ---
log "Check 3: Authentication tree integrity..."
if [ -d "${EXPORT_DIR}/trees" ]; then
  for tree_file in "${EXPORT_DIR}/trees"/*.json; do
    [ -f "$tree_file" ] || continue
    TREE_NAME=$(basename "$tree_file" .json)

    # Check tree has nodes
    NODE_COUNT=$(python3 -c "
import json
data = json.load(open('${tree_file}'))
nodes = data.get('nodes', {})
print(len(nodes))
" 2>/dev/null || echo 0)

    if [ "$NODE_COUNT" -eq 0 ]; then
      warn "Tree '${TREE_NAME}' has no nodes"
    fi

    # Check tree has entry node
    HAS_ENTRY=$(python3 -c "
import json
data = json.load(open('${tree_file}'))
print('yes' if data.get('entryNodeId') else 'no')
" 2>/dev/null || echo "no")

    if [ "$HAS_ENTRY" = "no" ]; then
      error "Tree '${TREE_NAME}' has no entry node"
    fi
  done
  TREE_COUNT=$(find "${EXPORT_DIR}/trees" -name "*.json" -type f | wc -l | tr -d ' ')
  log "  Validated ${TREE_COUNT} trees"
fi

# --- Check 4: Environment-specific URLs ---
log "Check 4: Environment-specific URL detection..."
ENV_PATTERNS=("localhost" "127.0.0.1" "dev\." "staging\." ".internal" ":8080" ":8443")
for pattern in "${ENV_PATTERNS[@]}"; do
  MATCHES=$(grep -rl "$pattern" "$EXPORT_DIR" --include="*.json" 2>/dev/null | head -10)
  if [ -n "$MATCHES" ]; then
    while IFS= read -r match_file; do
      warn "Environment-specific URL pattern '${pattern}' found in $(basename "$match_file")"
    done <<< "$MATCHES"
  fi
done

# --- Check 5: File size anomalies ---
log "Check 5: File size anomalies..."
while IFS= read -r json_file; do
  FILE_SIZE=$(wc -c < "$json_file")
  if [ "$FILE_SIZE" -lt 10 ]; then
    warn "Suspiciously small file (${FILE_SIZE} bytes): $(basename "$json_file")"
  fi
  if [ "$FILE_SIZE" -gt 10485760 ]; then
    warn "Very large file ($(( FILE_SIZE / 1048576 )) MB): $(basename "$json_file")"
  fi
done < <(find "$EXPORT_DIR" -name "*.json" -type f)

# --- Summary ---
log ""
log "========================================="
log "Validation Summary"
log "========================================="
log "Files checked: ${JSON_COUNT}"
log "Errors: ${ERRORS}"
log "Warnings: ${WARNINGS}"
log "========================================="

if [ "$ERRORS" -gt 0 ]; then
  log "FAILED: ${ERRORS} error(s) found. Fix before promoting."
  exit 1
elif [ "$WARNINGS" -gt 0 ]; then
  log "PASSED with ${WARNINGS} warning(s). Review before promoting."
  exit 0
else
  log "PASSED: All checks clean."
  exit 0
fi
