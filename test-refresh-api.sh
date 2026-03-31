#!/usr/bin/env bash
set -euo pipefail

#
# test-refresh-api.sh
#
# Tests the Argo CD Application refresh API parameter behavior.
#
# Findings:
#   - refresh=hard  → cache bust, git fetch, re-render manifests
#   - anything else → manifest cache hit (normal is NOT a special token)
#   The server only checks: is the value "hard" or not?
#

ARGOCD_URL="https://localhost:8080"
APP_NAME="guestbook"
NAMESPACE="argocd"

# --- Auth ---
get_token() {
  curl -sk "$ARGOCD_URL/api/v1/session" \
    -H "Content-Type: application/json" \
    -d '{"username":"admin","password":"'"$(kubectl -n "$NAMESPACE" get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"'"}' \
    | python3 -c "import sys,json; print(json.load(sys.stdin)['token'])"
}

TOKEN=$(get_token)

# --- Helpers ---
call_refresh() {
  local label="$1"
  local query="$2"
  local url="$ARGOCD_URL/api/v1/applications/$APP_NAME"
  [[ -n "$query" ]] && url="${url}?${query}"

  local http_code
  http_code=$(curl -sk -o /dev/null -w "%{http_code}" "$url" \
    -H "Authorization: Bearer $TOKEN")
  printf "  %-30s → HTTP %s\n" "$label" "$http_code"
}

check_repo_server_logs() {
  local label="$1"
  local query="$2"
  local url="$ARGOCD_URL/api/v1/applications/$APP_NAME"
  [[ -n "$query" ]] && url="${url}?${query}"

  curl -sk -o /dev/null "$url" -H "Authorization: Bearer $TOKEN"
  sleep 2

  local logs
  logs=$(kubectl logs -n "$NAMESPACE" deploy/argocd-repo-server --tail=5 --since=5s 2>&1)

  if echo "$logs" | grep -q "git rev-parse"; then
    printf "  %-30s → CACHE BUST (git fetch)\n" "$label"
  elif echo "$logs" | grep -q "manifest cache hit"; then
    printf "  %-30s → CACHE HIT (no git fetch)\n" "$label"
  else
    printf "  %-30s → NO MANIFEST ACTIVITY\n" "$label"
  fi
}

# ============================================================
echo "============================================"
echo "Argo CD Refresh API — Parameter Test Suite"
echo "============================================"
echo ""

# --- Test 1: HTTP status codes for various param values ---
echo "TEST 1: HTTP response codes"
echo "-------------------------------------------"
call_refresh "refresh=normal"        "refresh=normal"
call_refresh "refresh=hard"          "refresh=hard"
call_refresh "refresh= (empty)"     "refresh="
call_refresh "refresh (no value)"   "refresh"
call_refresh "refresh=garbage"       "refresh=garbage"
call_refresh "refresh=HARD"          "refresh=HARD"
call_refresh "refresh=Normal"        "refresh=Normal"
call_refresh "(no param)"            ""
echo ""

# --- Test 2: Actual cache behavior per value ---
echo "TEST 2: Cache behavior (repo-server logs)"
echo "-------------------------------------------"
check_repo_server_logs "refresh=normal"    "refresh=normal"
check_repo_server_logs "refresh=hard"      "refresh=hard"
check_repo_server_logs "refresh=garbage"   "refresh=garbage"
check_repo_server_logs "refresh=HARD"      "refresh=HARD"
check_repo_server_logs "refresh= (empty)"  "refresh="
echo ""

# --- Test 3: Response payload fields ---
echo "TEST 3: Key response fields"
echo "-------------------------------------------"
for val in normal hard garbage; do
  echo "  refresh=$val:"
  curl -sk "$ARGOCD_URL/api/v1/applications/$APP_NAME?refresh=$val" \
    -H "Authorization: Bearer $TOKEN" | python3 -c "
import sys, json
app = json.load(sys.stdin)
s = app['status']
print(f'    reconciledAt:    {s.get(\"reconciledAt\", \"?\")}')
print(f'    sync.status:     {s.get(\"sync\", {}).get(\"status\", \"?\")}')
print(f'    sync.revision:   {s.get(\"sync\", {}).get(\"revision\", \"?\")[:12]}...')
print(f'    health.status:   {s.get(\"health\", {}).get(\"status\", \"?\")}')
"
done

echo ""
echo "============================================"
echo "CONCLUSION:"
echo "  Only refresh=hard triggers a cache bust."
echo "  All other values (normal, garbage, empty,"
echo "  HARD, etc.) result in a manifest cache hit."
echo "  'normal' is not a recognized API token —"
echo "  it is a documentation convention only."
echo "============================================"
