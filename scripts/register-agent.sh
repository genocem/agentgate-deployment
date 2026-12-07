#!/usr/bin/env bash
#
# Register an agent against AgentGate (admin form login + CSRF + POST /api/admin/agents).
# Prints the JSON response including one-time clientSecret. Requires jq for safe JSON building.
#
set -euo pipefail

PROG="$(basename "$0")"
BASE_URL="${AGENTGATE_BASE_URL:-http://localhost:9000}"
USERNAME="${ADMIN_USERNAME:-admin}"
NAME="file-agent"
DESCRIPTION="Agent registered by register-agent.sh"
SCOPES="tools.read,tools.invoke"

err() { printf '%s: %s\n' "$PROG" "$*" >&2; }
die() { err "$*"; exit "${2:-1}"; }

usage() {
    cat <<EOF
Usage: $PROG --base-url <url> [--username <admin>] --name <name> [--description <d>] [--scopes a,b,c]

Env: AGENTGATE_ADMIN_PASSWORD (skip prompt), otherwise prompted securely.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -u|--base-url)   BASE_URL="${2:-}"; shift 2 ;;
        -U|--username)   USERNAME="${2:-}"; shift 2 ;;
        -n|--name)       NAME="${2:-}"; shift 2 ;;
        -d|--description) DESCRIPTION="${2:-}"; shift 2 ;;
        -s|--scopes)     SCOPES="${2:-}"; shift 2 ;;
        -h|--help)       usage; exit 0 ;;
        *) die "unknown argument: $1" 1 ;;
    esac
done

BASE_URL="${BASE_URL%/}"
command -v curl >/dev/null 2>&1 || die "curl is required" 1
command -v jq   >/dev/null 2>&1 || die "jq is required for safe JSON building" 1

extract_csrf() { { grep -oE 'name="_csrf"[^>]*value="[^"]+"' || true; } | sed -E 's/.*value="//; s/"$//' | head -n1; }

if [[ -n "${AGENTGATE_ADMIN_PASSWORD:-}" ]]; then
    PASSWORD="$AGENTGATE_ADMIN_PASSWORD"
else
    PASSWORD=""; printf 'Admin password: ' >&2; read -rs PASSWORD; printf '\n' >&2
fi

JAR="$(mktemp)"; trap 'rm -f "$JAR"' EXIT

LOGIN_CSRF="$(curl -sS -c "$JAR" "$BASE_URL/login" | extract_csrf || true)"
[[ -n "$LOGIN_CSRF" ]] || die "could not find login CSRF token" 2

META="$(curl -sS -b "$JAR" -c "$JAR" -o /dev/null -w '%{http_code} %{redirect_url}' \
    -X POST "$BASE_URL/login" \
    --data-urlencode "username=$USERNAME" \
    --data-urlencode "password=$PASSWORD" \
    --data-urlencode "_csrf=$LOGIN_CSRF")" || die "login request failed" 2
unset PASSWORD

case "${META%% *}" in 401|403) die "admin login failed" 2 ;; esac
[[ "${META#* }" == *"/login"* ]] && die "admin login failed" 2

CSRF="$(curl -sS -b "$JAR" -c "$JAR" "$BASE_URL/logout" | extract_csrf || true)"
[[ -n "$CSRF" ]] || die "could not obtain CSRF token" 2

# scopes CSV -> JSON array
SCOPES_JSON="$(printf '%s' "$SCOPES" | jq -R 'split(",") | map(gsub("^\\s+|\\s+$";"")) | map(select(length>0))')"

BODY="$(jq -n --arg name "$NAME" --arg desc "$DESCRIPTION" --argjson scopes "$SCOPES_JSON" \
    '{name:$name, description:$desc, scopes:$scopes}')"

RESP_BODY="$(curl -sS -b "$JAR" -o /dev/stdout -w $'\n%{http_code}' \
    -X POST "$BASE_URL/api/admin/agents" \
    -H 'Content-Type: application/json' \
    -H "X-CSRF-TOKEN: $CSRF" \
    --data "$BODY")" || die "request failed" 3

HTTP_CODE="${RESP_BODY##*$'\n'}"
PAYLOAD="${RESP_BODY%$'\n'*}"

if [[ ! "$HTTP_CODE" =~ ^2 ]]; then
    die "server returned HTTP $HTTP_CODE: $PAYLOAD" 3
fi

printf '%s\n' "$PAYLOAD" | jq .
