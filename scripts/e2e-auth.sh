#!/usr/bin/env bash
#
# e2e-auth.sh — AgentGate end-to-end suite for the auth server (HTTPS).
#
# Covers Suites A–E of the E2E plan, the client-secret leak check (H-06), and
# optional destructive resilience checks (Suite I, --with-resilience).
#
# Output is TAP-ish; exits non-zero if any test fails. State is in-memory on the
# server, so this registers uniquely named agents on every run.
#
# Usage:
#   ./e2e-auth.sh [--base-url URL] [--admin-password P] [--approver-password P]
#                 [--insecure] [--with-resilience] [--app-name NAME] [--resource-group RG]
#
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=e2e-lib.sh
source "$SCRIPT_DIR/e2e-lib.sh"

PROG="$(basename "$0")"
E2E_BASE_URL="${AGENTGATE_BASE_URL:-}"
ADMIN_USER="${ADMIN_USERNAME:-admin}"
APPROVER_USER="${APPROVER_USERNAME:-approver}"
ADMIN_PASSWORD="${AGENTGATE_ADMIN_PASSWORD:-changeme-admin}"
APPROVER_PASSWORD="${AGENTGATE_APPROVER_PASSWORD:-changeme-approver}"
WITH_RESILIENCE=0
APP_NAME="${APP_NAME:-}"
RESOURCE_GROUP="${RESOURCE_GROUP:-}"
E2E_INSECURE="${E2E_INSECURE:-0}"

usage() {
    cat <<EOF
Usage: $PROG [options]

Options:
  -u, --base-url <url>         Auth server base URL (default: AGENTGATE_BASE_URL or terraform output)
      --admin-username <u>     Admin username (default: admin)
      --admin-password <p>     Admin password (default: AGENTGATE_ADMIN_PASSWORD or changeme-admin)
      --approver-username <u>  Approver username (default: approver)
      --approver-password <p>  Approver password (default: AGENTGATE_APPROVER_PASSWORD or changeme-approver)
      --insecure               Skip TLS verification (curl -k; local/self-signed only)
      --with-resilience        Also run destructive Suite I (restarts the App Service)
      --app-name <name>        App Service name (for --with-resilience; derived from RG if omitted)
      --resource-group <rg>    Resource group (for --with-resilience; from terraform output if omitted)
  -h, --help                   Show this help

Env: E2E_TIMEOUT (seconds, default 20).
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -u|--base-url)         E2E_BASE_URL="${2:-}"; shift 2 ;;
        --admin-username)      ADMIN_USER="${2:-}"; shift 2 ;;
        --admin-password)      ADMIN_PASSWORD="${2:-}"; shift 2 ;;
        --approver-username)   APPROVER_USER="${2:-}"; shift 2 ;;
        --approver-password)   APPROVER_PASSWORD="${2:-}"; shift 2 ;;
        --insecure)            E2E_INSECURE=1; shift ;;
        --with-resilience)     WITH_RESILIENCE=1; shift ;;
        --app-name)            APP_NAME="${2:-}"; shift 2 ;;
        --resource-group)      RESOURCE_GROUP="${2:-}"; shift 2 ;;
        -h|--help)             usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

# Rebuild curl knobs now that --insecure has been parsed.
E2E_CURL_EXTRA=()
[[ "$E2E_INSECURE" -eq 1 ]] && E2E_CURL_EXTRA+=(-k)

if [[ -z "$E2E_BASE_URL" ]] && have terraform; then
    E2E_BASE_URL="$(terraform -chdir="$TF_DIR" output -raw auth_server_url 2>/dev/null || true)"
fi
E2E_BASE_URL="${E2E_BASE_URL%/}"
[[ -n "$E2E_BASE_URL" ]] || die "base URL required (--base-url, AGENTGATE_BASE_URL, or terraform output)"
have curl || die "curl is required"
have jq || die "jq is required"

if [[ -z "$RESOURCE_GROUP" ]] && have terraform; then
    RESOURCE_GROUP="$(terraform -chdir="$TF_DIR" output -raw resource_group_name 2>/dev/null || true)"
fi
if [[ -z "$APP_NAME" && "$RESOURCE_GROUP" =~ ^rg-(.+)-([^-]+)$ ]]; then
    APP_NAME="${BASH_REMATCH[1]}-auth-${BASH_REMATCH[2]}"
fi

RUN_ID="$(date +%Y%m%d%H%M%S)-$$"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ADMIN_JAR="$WORK/admin.jar"
APPROVER_JAR="$WORK/approver.jar"
ANON_JAR="$WORK/anon.jar"

note "Auth server: $E2E_BASE_URL"
note "Run id: $RUN_ID"

# --- helpers local to this suite --------------------------------------------

register_agent() { # <jar> <csrf> <name> <description> <scopes-json>
    local jar="$1" csrf="$2" name="$3" desc="$4" scopes_json="$5" body
    body="$(jq -n --arg n "$name" --arg d "$desc" --argjson s "$scopes_json" \
        '{name:$n,description:$d,scopes:$s}')"
    req POST "$E2E_BASE_URL/api/admin/agents" \
        -b "$jar" -H 'Content-Type: application/json' \
        -H "X-CSRF-TOKEN: $csrf" --data "$body"
}

create_approval() { # <token> <agent-id> <action> <resource-id> <description>
    local body
    body="$(jq -n --arg a "$2" --arg ac "$3" --arg r "$4" --arg d "$5" \
        '{agentId:$a,action:$ac,resourceId:$r,description:$d}')"
    req POST "$E2E_BASE_URL/api/approvals" \
        -H "Authorization: Bearer $1" -H 'Content-Type: application/json' \
        --data "$body"
}

decide() { # <jar> <csrf> <approval-id> <APPROVED|REJECTED|...>
    req POST "$E2E_BASE_URL/api/approvals/$3/decision" \
        -b "$1" -H 'Content-Type: application/json' \
        -H "X-CSRF-TOKEN: $2" --data "$(jq -n --arg d "$4" '{decision:$d}')"
}

# ===========================================================================
# Suite A — discovery & authn
# ===========================================================================
banner "Suite A — discovery & authn"

req GET "$E2E_BASE_URL/login"
if [[ "$RESP_CODE" == "200" && "$RESP_BODY" == *'name="_csrf"'* ]]; then
    tap_ok "A-01 GET /login -> 200 with CSRF field"
else
    tap_fail "A-01 GET /login -> 200 with CSRF field"
    printf '#   http=%s csrf_fields=%s\n' "$RESP_CODE" \
        "$(printf '%s' "$RESP_BODY" | grep -c 'name="_csrf"' || true)"
fi

req GET "$E2E_BASE_URL/.well-known/openid-configuration"
if [[ "$RESP_CODE" == "200" && -n "$(json '.issuer // empty' "$RESP_BODY")" ]]; then
    tap_ok "A-02 OIDC discovery -> 200 with issuer"
else
    tap_fail "A-02 OIDC discovery -> 200 with issuer"
    printf '#   http=%s body=%s\n' "$RESP_CODE" "${RESP_BODY:0:200}"
fi

req GET "$E2E_BASE_URL/.well-known/oauth-authorization-server"
if [[ "$RESP_CODE" == "200" ]] \
    && [[ -n "$(json '.token_endpoint // empty' "$RESP_BODY")" ]] \
    && [[ -n "$(json '.jwks_uri // empty' "$RESP_BODY")" ]]; then
    tap_ok "A-03 OAuth metadata -> token_endpoint + jwks_uri"
else
    tap_fail "A-03 OAuth metadata -> token_endpoint + jwks_uri"
    printf '#   http=%s body=%s\n' "$RESP_CODE" "${RESP_BODY:0:200}"
fi

req GET "$E2E_BASE_URL/oauth2/jwks"
if [[ "$RESP_CODE" == "200" && "$(json '.keys[0].kty' "$RESP_BODY")" == "RSA" ]]; then
    tap_ok "A-04 JWKS -> 200 with RSA key"
else
    tap_fail "A-04 JWKS -> 200 with RSA key"
    printf '#   http=%s kty=%s\n' "$RESP_CODE" "$(json '.keys[0].kty' "$RESP_BODY")"
fi

if [[ "$E2E_BASE_URL" == https://* ]]; then
    http_url="http://${E2E_BASE_URL#https://}"
    code="$(probe "$http_url/login")"
    if [[ "$code" =~ ^30[1278]$ ]]; then
        tap_ok "A-05 http:// redirects to https (HTTP $code)"
    else
        tap_fail "A-05 http:// redirects to https (HTTP $code)"
    fi
else
    tap_skip "A-05 http->https redirect" "base URL is not https"
fi

# ===========================================================================
# Suite B — admin registration
# ===========================================================================
banner "Suite B — admin registration"

if login "$ADMIN_JAR" "$ADMIN_USER" "$ADMIN_PASSWORD"; then
    tap_ok "B-01 admin form login"
else
    tap_fail "B-01 admin form login"
    printf '#   %s\n' "$LOGIN_ERR"
fi
ADMIN_CSRF="$(fresh_csrf "$ADMIN_JAR")"
if [[ -n "$ADMIN_CSRF" ]]; then
    tap_ok "B-01b admin session exposes CSRF"
else
    tap_fail "B-01b admin session exposes CSRF"
fi

register_agent "$ADMIN_JAR" "$ADMIN_CSRF" "e2e-main-$RUN_ID" "E2E primary agent" \
    '["tools.read","tools.invoke"]'
assert_code "B-02 admin registers agent (201)" "201"
PRIMARY_ID="$(json '.id' "$RESP_BODY")"
PRIMARY_CLIENT_ID="$(json '.clientId' "$RESP_BODY")"
PRIMARY_SECRET="$(json '.clientSecret' "$RESP_BODY")"
if [[ -n "$PRIMARY_ID" && -n "$PRIMARY_CLIENT_ID" && -n "$PRIMARY_SECRET" ]]; then
    tap_ok "B-02b response includes id, clientId, clientSecret"
else
    tap_fail "B-02b response includes id, clientId, clientSecret"
    printf '#   body=%s\n' "${RESP_BODY:0:300}"
fi

req GET "$E2E_BASE_URL/api/admin/agents" -b "$ADMIN_JAR"
assert_code "B-03 list agents (200)" "200"
if printf '%s' "$RESP_BODY" | jq -e \
    'type=="array" and all(.[]; (has("clientSecret")|not)) and any(.[]; has("clientId"))' \
    >/dev/null 2>&1; then
    tap_ok "B-03b list omits clientSecret"
else
    tap_fail "B-03b list omits clientSecret"
    printf '#   body=%s\n' "${RESP_BODY:0:300}"
fi

if login "$APPROVER_JAR" "$APPROVER_USER" "$APPROVER_PASSWORD"; then
    tap_ok "B-04a approver form login"
else
    tap_fail "B-04a approver form login"
    printf '#   %s\n' "$LOGIN_ERR"
fi
APPROVER_CSRF="$(fresh_csrf "$APPROVER_JAR")"
register_agent "$APPROVER_JAR" "$APPROVER_CSRF" "e2e-denied-$RUN_ID" "denied" \
    '["tools.read"]'
assert_code "B-04 approver cannot register (403)" "403"

ANON_CSRF="$(anonymous_csrf "$ANON_JAR")"
register_agent "$ANON_JAR" "$ANON_CSRF" "e2e-anon-$RUN_ID" "anon" '["tools.read"]'
assert_code "B-05 anonymous cannot register (401)" "401"

ADMIN_CSRF="$(fresh_csrf "$ADMIN_JAR")"
register_agent "$ADMIN_JAR" "$ADMIN_CSRF" "e2e-badscope-$RUN_ID" "bad" \
    '["tools.read","admin.superuser"]'
assert_code "B-06 unknown scope rejected (400)" "400"

# ===========================================================================
# Suite C — token issuance & JWT claims
# ===========================================================================
banner "Suite C — token & JWT"

get_token "$PRIMARY_CLIENT_ID" "$PRIMARY_SECRET" "tools.read tools.invoke"
assert_code "C-01 client_credentials token issued (200)" "200"
TOKEN="$(json '.access_token' "$RESP_BODY")"
assert_eq "C-01b token_type is Bearer" "Bearer" "$(json '.token_type' "$RESP_BODY")"
expires_in="$(json '.expires_in' "$RESP_BODY")"
if [[ "$expires_in" =~ ^[0-9]+$ ]] && (( expires_in > 0 )); then
    tap_ok "C-01c expires_in > 0 ($expires_in)"
else
    tap_fail "C-01c expires_in > 0 ($expires_in)"
fi

get_token "$PRIMARY_CLIENT_ID" "wrong-secret" "tools.read"
assert_code "C-02 wrong client secret rejected (401)" "401"

ADMIN_CSRF="$(fresh_csrf "$ADMIN_JAR")"
register_agent "$ADMIN_JAR" "$ADMIN_CSRF" "e2e-read-$RUN_ID" "read-only" '["tools.read"]'
READ_CLIENT_ID="$(json '.clientId' "$RESP_BODY")"
READ_SECRET="$(json '.clientSecret' "$RESP_BODY")"
get_token "$READ_CLIENT_ID" "$READ_SECRET" "tools.invoke"
assert_code "C-03 ungranted scope rejected (400)" "400"

payload="$(jwt_payload "$TOKEN")"
assert_eq "C-04 JWT principal_type=agent" "agent" "$(json '.principal_type' "$payload")"
assert_eq "C-04b JWT agent_id matches registration" "$PRIMARY_ID" "$(json '.agent_id' "$payload")"
scope_claim="$(json '.scope | if type=="array" then join(" ") else (. // "") end' "$payload")"
assert_contains "C-04c JWT scope includes tools.read" "$scope_claim" "tools.read"

# ===========================================================================
# Suite D — protected demo tool
# ===========================================================================
banner "Suite D — protected demo tool"

req GET "$E2E_BASE_URL/api/tools/demo" -H "Authorization: Bearer $TOKEN"
assert_code "D-01 demo with tools.read (200)" "200"
assert_eq "D-01b demo status ok" "ok" "$(json '.status' "$RESP_BODY")"
assert_eq "D-01c demo agent_id matches" "$PRIMARY_ID" "$(json '.agent_id' "$RESP_BODY")"

req GET "$E2E_BASE_URL/api/tools/demo"
assert_code "D-02 demo without token (401)" "401"

req GET "$E2E_BASE_URL/api/tools/demo" -H "Authorization: Bearer not-a-jwt"
assert_code "D-03 demo with garbage token (401)" "401"

ADMIN_CSRF="$(fresh_csrf "$ADMIN_JAR")"
register_agent "$ADMIN_JAR" "$ADMIN_CSRF" "e2e-invoke-$RUN_ID" "invoke-only" '["tools.invoke"]'
INVOKE_CLIENT_ID="$(json '.clientId' "$RESP_BODY")"
INVOKE_SECRET="$(json '.clientSecret' "$RESP_BODY")"
get_token "$INVOKE_CLIENT_ID" "$INVOKE_SECRET" "tools.invoke"
INVOKE_TOKEN="$(json '.access_token' "$RESP_BODY")"
req GET "$E2E_BASE_URL/api/tools/demo" -H "Authorization: Bearer $INVOKE_TOKEN"
assert_code "D-04 demo with tools.invoke only (403)" "403"

# ===========================================================================
# Suite E — approvals lifecycle
# ===========================================================================
banner "Suite E — approvals lifecycle"

create_approval "$TOKEN" "$PRIMARY_ID" "file.create" "e2e-$RUN_ID.txt" \
    "E2E approval $RUN_ID"
assert_code "E-01 create approval (201)" "201"
APPROVAL_ID="$(json '.id' "$RESP_BODY")"
assert_eq "E-01b created status PENDING" "PENDING" "$(json '.status' "$RESP_BODY")"

create_approval "$TOKEN" "00000000-0000-0000-0000-000000000000" "file.create" \
    "x.txt" "unknown agent"
assert_code "E-02 approval for unknown agent (404)" "404"

ANON_CSRF="$(anonymous_csrf "$ANON_JAR")"
anon_body="$(jq -n --arg a "$PRIMARY_ID" \
    '{agentId:$a,action:"file.create",resourceId:"x.txt",description:"anon"}')"
req POST "$E2E_BASE_URL/api/approvals" -b "$ANON_JAR" \
    -H 'Content-Type: application/json' -H "X-CSRF-TOKEN: $ANON_CSRF" --data "$anon_body"
assert_code "E-03 unauthenticated create approval (401)" "401"

req GET "$E2E_BASE_URL/api/approvals/$APPROVAL_ID" -H "Authorization: Bearer $TOKEN"
assert_code "E-04 read approval (200)" "200"
assert_eq "E-04b approval agentId matches" "$PRIMARY_ID" "$(json '.agentId' "$RESP_BODY")"
assert_eq "E-04c approval action matches" "file.create" "$(json '.action' "$RESP_BODY")"

APPROVER_CSRF="$(fresh_csrf "$APPROVER_JAR")"
decide "$APPROVER_JAR" "$APPROVER_CSRF" "$APPROVAL_ID" "APPROVED"
assert_code "E-05 approve decision (200)" "200"
assert_eq "E-05b status APPROVED" "APPROVED" "$(json '.status' "$RESP_BODY")"
assert_eq "E-05c decidedBy is $APPROVER_USER" "$APPROVER_USER" "$(json '.decidedBy' "$RESP_BODY")"
if [[ -n "$(json '.decidedAt // empty' "$RESP_BODY")" ]]; then
    tap_ok "E-05d decidedAt is set"
else
    tap_fail "E-05d decidedAt is set"
fi

decide "$APPROVER_JAR" "$APPROVER_CSRF" "$APPROVAL_ID" "APPROVED"
assert_code "E-08 second decision on same id (409)" "409"

create_approval "$TOKEN" "$PRIMARY_ID" "file.delete" "e2e-del-$RUN_ID.txt" \
    "E2E reject $RUN_ID"
REJECT_ID="$(json '.id' "$RESP_BODY")"
decide "$APPROVER_JAR" "$APPROVER_CSRF" "$REJECT_ID" "REJECTED"
assert_code "E-06 reject decision (200)" "200"
assert_eq "E-06b status REJECTED" "REJECTED" "$(json '.status' "$RESP_BODY")"

create_approval "$TOKEN" "$PRIMARY_ID" "file.create" "e2e-pending-$RUN_ID.txt" \
    "E2E invalid decision $RUN_ID"
PENDING_ID="$(json '.id' "$RESP_BODY")"
decide "$APPROVER_JAR" "$APPROVER_CSRF" "$PENDING_ID" "PENDING"
assert_code "E-07 invalid decision PENDING (400)" "400"

# ===========================================================================
# Suite H (client side) — secret leak
# ===========================================================================
banner "Suite H — security"

req GET "$E2E_BASE_URL/api/admin/agents" -b "$ADMIN_JAR"
if [[ "$RESP_CODE" == "200" && "$RESP_BODY" != *"$PRIMARY_SECRET"* ]]; then
    tap_ok "H-06 client secret not leaked by GET /api/admin/agents"
else
    tap_fail "H-06 client secret not leaked by GET /api/admin/agents"
    printf '#   http=%s\n' "$RESP_CODE"
fi

# ===========================================================================
# Suite I — resilience (opt-in, destructive)
# ===========================================================================
if [[ "$WITH_RESILIENCE" -eq 1 ]]; then
    banner "Suite I — resilience (destructive)"
    if have az && [[ -n "$APP_NAME" && -n "$RESOURCE_GROUP" ]]; then
        note "Restarting App Service $APP_NAME (rg $RESOURCE_GROUP)"
        if az webapp restart --name "$APP_NAME" --resource-group "$RESOURCE_GROUP" \
            --only-show-errors -o none 2>/dev/null; then
            tap_ok "I-01a az webapp restart issued"
            code=""
            for _ in $(seq 1 30); do
                code="$(probe "$E2E_BASE_URL/login")"
                [[ "$code" == "200" ]] && break
                sleep 5
            done
            assert_eq "I-01b app back up after restart" "200" "$code"
            req GET "$E2E_BASE_URL/api/tools/demo" -H "Authorization: Bearer $TOKEN"
            assert_code "I-01 pre-restart token rejected (401)" "401"
            if login "$ADMIN_JAR" "$ADMIN_USER" "$ADMIN_PASSWORD"; then
                tap_ok "I-02a admin login after restart"
                ADMIN_CSRF="$(fresh_csrf "$ADMIN_JAR")"
                register_agent "$ADMIN_JAR" "$ADMIN_CSRF" "e2e-restart-$RUN_ID" \
                    "post-restart" '["tools.read"]'
                assert_code "I-02 re-register after restart (201)" "201"
            else
                tap_fail "I-02a admin login after restart"
                printf '#   %s\n' "$LOGIN_ERR"
            fi
        else
            tap_fail "I-01a az webapp restart issued"
        fi
    else
        tap_skip "I-01 restart wipes state" "az CLI or app/resource-group unavailable"
        tap_skip "I-02 re-register after restart" "az CLI or app/resource-group unavailable"
    fi
else
    tap_skip "I-01 restart wipes state" "enable with --with-resilience"
    tap_skip "I-02 re-register after restart" "enable with --with-resilience"
fi

e2e_summary "e2e-auth"
