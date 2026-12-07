#!/usr/bin/env bash
#
# e2e-lib.sh — shared helpers for the AgentGate end-to-end suites.
#
# Sourced by e2e-auth.sh and e2e-agent.sh. Emits TAP-ish output and keeps
# pass/fail/skip counters. Deliberately does NOT use `set -e`: assertions must
# be able to record a failure and continue.
#
set -uo pipefail

E2E_PASS=0
E2E_FAIL=0
E2E_SKIP=0
E2E_TOTAL=0

# Base URL (no trailing slash) and curl knobs, set by the sourcing script.
E2E_BASE_URL="${E2E_BASE_URL:-}"
E2E_TIMEOUT="${E2E_TIMEOUT:-20}"
E2E_INSECURE="${E2E_INSECURE:-0}"
RESP_CODE=""
RESP_BODY=""
LOGIN_ERR=""
E2E_CURL_EXTRA=()
if [[ "$E2E_INSECURE" -eq 1 ]]; then
    E2E_CURL_EXTRA+=(-k)
fi

# --- output helpers ----------------------------------------------------------

banner() {
    printf '\n# ---- %s ----\n' "$*"
}

note() {
    printf '# %s\n' "$*"
}

die() {
    printf '%s: %s\n' "${0##*/}" "$*" >&2
    exit 2
}

have() {
    command -v "$1" >/dev/null 2>&1
}

tap_ok() {
    E2E_TOTAL=$((E2E_TOTAL + 1))
    E2E_PASS=$((E2E_PASS + 1))
    printf 'ok %d - %s\n' "$E2E_TOTAL" "$*"
}

tap_fail() {
    E2E_TOTAL=$((E2E_TOTAL + 1))
    E2E_FAIL=$((E2E_FAIL + 1))
    printf 'not ok %d - %s\n' "$E2E_TOTAL" "$*"
}

tap_skip() {
    E2E_TOTAL=$((E2E_TOTAL + 1))
    E2E_SKIP=$((E2E_SKIP + 1))
    printf 'ok %d - %s # SKIP %s\n' "$E2E_TOTAL" "${1:-test}" "${2:-}"
}

# --- assertions --------------------------------------------------------------

# assert_eq <label> <expected> <actual>
assert_eq() {
    if [[ "$2" == "$3" ]]; then
        tap_ok "$1"
    else
        tap_fail "$1"
        printf '#   expected: %s\n#   actual:   %s\n' "$2" "$3"
    fi
}

# assert_code <label> <expected-http-code>   (uses global RESP_CODE/RESP_BODY)
assert_code() {
    if [[ "$2" == "$RESP_CODE" ]]; then
        tap_ok "$1"
    else
        tap_fail "$1"
        printf '#   expected HTTP %s, got %s: %s\n' "$2" "$RESP_CODE" "${RESP_BODY:0:300}"
    fi
}

# assert_contains <label> <haystack> <needle>
assert_contains() {
    if [[ "$2" == *"$3"* ]]; then
        tap_ok "$1"
    else
        tap_fail "$1"
        printf '#   output did not contain: %s\n' "$3"
    fi
}

# assert_not_contains <label> <haystack> <needle>
assert_not_contains() {
    if [[ "$2" != *"$3"* ]]; then
        tap_ok "$1"
    else
        tap_fail "$1"
        printf '#   output unexpectedly contained: %s\n' "$3"
    fi
}

# assert_true <label> <exit-code>
assert_true() {
    if [[ "$2" -eq 0 ]]; then
        tap_ok "$1"
    else
        tap_fail "$1"
        printf '#   command exited %s\n' "$2"
    fi
}

# --- HTTP helpers ------------------------------------------------------------

curl_e2e() {
    curl -sS --max-time "$E2E_TIMEOUT" "${E2E_CURL_EXTRA[@]}" "$@" 2>/dev/null || true
}

# req <METHOD> <url> [curl args...]
# Sets RESP_CODE and RESP_BODY.
req() {
    local method="$1" url="$2"
    shift 2
    local out
    out="$(curl_e2e -X "$method" -w $'\n%{http_code}' "$@" "$url")"
    if [[ "$out" == *$'\n'* ]]; then
        RESP_CODE="${out##*$'\n'}"
        RESP_BODY="${out%$'\n'*}"
    else
        RESP_CODE="000"
        RESP_BODY="$out"
    fi
}

# probe <url> -> prints the HTTP status (or 000).
probe() {
    local out
    out="$(curl_e2e -o /dev/null -w '%{http_code}' "$1")"
    printf '%s' "${out:-000}"
}

# json <jq-filter> <json-string> -> prints the result, empty on error.
json() {
    printf '%s' "$2" | jq -r "$1" 2>/dev/null || true
}

# --- CSRF / session helpers --------------------------------------------------

# extract_csrf reads HTML on stdin and prints the first `_csrf` value.
extract_csrf() {
    { grep -oE 'name="_csrf"[^>]*value="[^"]+"' || true; } \
        | sed -E 's/.*value="//; s/"$//' \
        | head -n1
}

# login <jar> <username> <password> -> 0 on success, sets LOGIN_ERR on failure.
login() {
    local jar="$1" user="$2" pass="$3"
    local page csrf meta code redirect
    LOGIN_ERR=""
    page="$(curl_e2e -c "$jar" "$E2E_BASE_URL/login")"
    csrf="$(printf '%s' "$page" | extract_csrf)"
    if [[ -z "$csrf" ]]; then
        LOGIN_ERR="no login CSRF token"
        return 1
    fi
    meta="$(curl_e2e -b "$jar" -c "$jar" -o /dev/null -w '%{http_code} %{redirect_url}' \
        -X POST "$E2E_BASE_URL/login" \
        --data-urlencode "username=$user" \
        --data-urlencode "password=$pass" \
        --data-urlencode "_csrf=$csrf")"
    code="${meta%% *}"
    redirect="${meta#* }"
    if [[ -z "$code" || "$code" == "000" ]]; then
        LOGIN_ERR="no HTTP response"
        return 1
    fi
    case "$code" in
        401|403) LOGIN_ERR="HTTP $code"; return 1 ;;
    esac
    if [[ "$redirect" == *"/login"* ]]; then
        LOGIN_ERR="redirected back to /login"
        return 1
    fi
    return 0
}

# fresh_csrf <jar> -> prints a CSRF token valid for the authenticated session.
fresh_csrf() {
    local page
    page="$(curl_e2e -b "$1" -c "$1" "$E2E_BASE_URL/logout")"
    printf '%s' "$page" | extract_csrf
}

# anonymous_csrf <jar> -> primes an anonymous session and prints its CSRF token.
anonymous_csrf() {
    local page
    page="$(curl_e2e -c "$1" "$E2E_BASE_URL/login")"
    printf '%s' "$page" | extract_csrf
}

# --- OAuth helpers -----------------------------------------------------------

# get_token <client-id> <client-secret> <scope> -> sets RESP_CODE/RESP_BODY.
get_token() {
    req POST "$E2E_BASE_URL/oauth2/token" \
        -u "$1:$2" \
        -H 'Content-Type: application/x-www-form-urlencoded' \
        -H 'Accept: application/json' \
        --data-urlencode "grant_type=client_credentials" \
        --data-urlencode "scope=$3"
}

# jwt_payload <token> -> prints the decoded JSON payload.
jwt_payload() {
    local p
    p="$(printf '%s' "$1" | cut -d. -f2 | tr '_-' '/+')"
    case $(( ${#p} % 4 )) in
        2) p="${p}==" ;;
        3) p="${p}=" ;;
    esac
    printf '%s' "$p" | base64 -d 2>/dev/null || true
}

# --- summary -----------------------------------------------------------------

# e2e_summary <suite-name> -> prints counts, returns non-zero if any failed.
e2e_summary() {
    local name="${1:-suite}"
    printf '\n# %s: %d passed, %d failed, %d skipped (total %d)\n' \
        "$name" "$E2E_PASS" "$E2E_FAIL" "$E2E_SKIP" "$E2E_TOTAL"
    printf '1..%d\n' "$E2E_TOTAL"
    [[ "$E2E_FAIL" -eq 0 ]]
}
