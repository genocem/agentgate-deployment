#!/usr/bin/env bash
#
# run-e2e.sh — orchestrates the AgentGate end-to-end test plan.
#
# Phases:
#   P0  static/pre-flight  — bash -n, terraform validate/fmt, optional unit tests
#   P3  auth server E2E    — e2e-auth.sh (Suites A–E, H-06)
#   P6  agent E2E          — e2e-agent.sh (Suites F–H)
#
# Exits non-zero if any phase fails. Child suites print their own TAP output.
#
# Usage:
#   ./run-e2e.sh [options]
#
# Options:
#   --base-url URL           Auth server URL (default: terraform output)
#   --host IP                Agent VM IP (default: terraform output)
#   --ssh-key PATH           SSH private key (default: ~/.ssh/agentgate_ed25519)
#   --ssh-user USER          SSH user (default: agentgate)
#   --admin-password P       Forwarded to e2e-auth via env (prefer env var)
#   --approver-password P    Forwarded to e2e-auth via env (prefer env var)
#   --ollama-model NAME      Expected Ollama model (default: llama3.2:latest)
#   --insecure               curl -k for the auth suite (local/self-signed)
#   --with-resilience        Run destructive Suite I (restarts App Service)
#   --with-unit              Run secure-agent python unit tests
#   --with-java-tests        Run auth-server Maven unit tests
#   --skip-static            Skip P0
#   --skip-auth              Skip P3
#   --skip-agent             Skip P6
#   -h, --help               Show this help
#
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$TF_DIR/../.." && pwd)"
# shellcheck source=e2e-lib.sh
source "$SCRIPT_DIR/e2e-lib.sh"

PROG="$(basename "$0")"
BASE_URL=""
HOST=""
SSH_KEY="${SSH_KEY:-$HOME/.ssh/agentgate_ed25519}"
SSH_USER="${SSH_USER:-agentgate}"
ADMIN_PASSWORD="${AGENTGATE_ADMIN_PASSWORD:-}"
APPROVER_PASSWORD="${AGENTGATE_APPROVER_PASSWORD:-}"
OLLAMA_MODEL="${OLLAMA_MODEL:-llama3.2:latest}"
WITH_RESILIENCE=0
WITH_UNIT=0
WITH_JAVA=0
SKIP_STATIC=0
SKIP_AUTH=0
SKIP_AGENT=0
E2E_INSECURE="${E2E_INSECURE:-0}"

usage() {
    cat <<EOF
Usage: $PROG [options]

Options:
  --base-url URL           Auth server URL (default: terraform output)
  --host IP                Agent VM IP (default: terraform output)
  --ssh-key PATH           SSH private key (default: \$SSH_KEY or ~/.ssh/agentgate_ed25519)
  --ssh-user USER          SSH user (default: agentgate)
  --admin-password P       Forwarded to e2e-auth via env (prefer env var)
  --approver-password P    Forwarded to e2e-auth via env (prefer env var)
  --ollama-model NAME      Expected Ollama model (default: llama3.2:latest)
  --insecure               curl -k for the auth suite (local/self-signed)
  --with-resilience        Run destructive Suite I (restarts App Service)
  --with-unit              Run secure-agent python unit tests
  --with-java-tests        Run auth-server Maven unit tests
  --skip-static            Skip P0
  --skip-auth              Skip P3
  --skip-agent             Skip P6
  -h, --help               Show this help
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --base-url|-u)      BASE_URL="${2:-}"; shift 2 ;;
        --host)             HOST="${2:-}"; shift 2 ;;
        --ssh-key)          SSH_KEY="${2:-}"; shift 2 ;;
        --ssh-user)         SSH_USER="${2:-}"; shift 2 ;;
        --admin-password)   ADMIN_PASSWORD="${2:-}"; shift 2 ;;
        --approver-password) APPROVER_PASSWORD="${2:-}"; shift 2 ;;
        --ollama-model)     OLLAMA_MODEL="${2:-}"; shift 2 ;;
        --insecure)         E2E_INSECURE=1; shift ;;
        --with-resilience)  WITH_RESILIENCE=1; shift ;;
        --with-unit)        WITH_UNIT=1; shift ;;
        --with-java-tests)  WITH_JAVA=1; shift ;;
        --skip-static)      SKIP_STATIC=1; shift ;;
        --skip-auth)        SKIP_AUTH=1; shift ;;
        --skip-agent)       SKIP_AGENT=1; shift ;;
        -h|--help)          usage ;;
        *) die "unknown argument: $1" ;;
    esac
done

mkdir -p "${TMPDIR:-/tmp}"
TMP_WORK="$(mktemp -d)"
trap 'rm -rf "$TMP_WORK"' EXIT

# ===========================================================================
# P0 — static / pre-flight
# ===========================================================================
if [[ "$SKIP_STATIC" -eq 0 ]]; then
    banner "P0 — static / pre-flight"

    script_total=0
    script_fail=0
    while IFS= read -r f; do
        script_total=$((script_total + 1))
        if ! bash -n "$f" 2>"$TMP_WORK/bashn.err"; then
            script_fail=$((script_fail + 1))
            printf '#   syntax error: %s\n' "$f"
            sed 's/^/#     /' "$TMP_WORK/bashn.err"
        fi
    done < <(find "$REPO_ROOT" -type d -name .git -prune -o -type f -name '*.sh' -print)
    if [[ "$script_fail" -eq 0 ]]; then
        tap_ok "P0-01 bash -n across $script_total scripts"
    else
        tap_fail "P0-01 bash -n ($script_fail/$script_total failed)"
    fi

    if have terraform && [[ -d "$TF_DIR/.terraform" ]]; then
        if terraform -chdir="$TF_DIR" validate -no-color >"$TMP_WORK/tfval" 2>&1; then
            tap_ok "P0-02 terraform validate"
        else
            tap_fail "P0-02 terraform validate"
            sed 's/^/#   /' "$TMP_WORK/tfval"
        fi
        if terraform -chdir="$TF_DIR" fmt -check -recursive >"$TMP_WORK/tffmt" 2>&1; then
            tap_ok "P0-03 terraform fmt -check"
        else
            tap_fail "P0-03 terraform fmt -check"
            sed 's/^/#   /' "$TMP_WORK/tffmt"
        fi
    else
        tap_skip "P0-02 terraform validate" "terraform not installed or not initialised"
        tap_skip "P0-03 terraform fmt -check" "terraform not installed or not initialised"
    fi

    if [[ "$WITH_UNIT" -eq 1 ]]; then
        if have python3 && python3 -c 'import dotenv' >/dev/null 2>&1; then
            if ( cd "$REPO_ROOT/secure-agent" && python3 -m unittest discover -s tests -v ) \
                >"$TMP_WORK/punit" 2>&1; then
                tap_ok "P0-04 secure-agent unit tests"
            else
                tap_fail "P0-04 secure-agent unit tests"
                tail -n 40 "$TMP_WORK/punit" | sed 's/^/#   /'
            fi
        else
            tap_skip "P0-04 secure-agent unit tests" "python-dotenv missing (pip install -r secure-agent/requirements.txt)"
        fi
    else
        tap_skip "P0-04 secure-agent unit tests" "enable with --with-unit"
    fi

    if [[ "$WITH_JAVA" -eq 1 ]]; then
        if ( cd "$REPO_ROOT/agentgate-auth-server" && ./mvnw -q test ) >"$TMP_WORK/junit" 2>&1; then
            tap_ok "P0-05 auth-server unit tests"
        else
            tap_fail "P0-05 auth-server unit tests"
            tail -n 60 "$TMP_WORK/junit" | sed 's/^/#   /'
        fi
    else
        tap_skip "P0-05 auth-server unit tests" "enable with --with-java-tests"
    fi
else
    tap_skip "P0 static/pre-flight" "skipped with --skip-static"
fi

# ===========================================================================
# P3 — auth server E2E
# ===========================================================================
AUTH_RC=0
AUTH_SKIPPED=0
if [[ "$SKIP_AUTH" -eq 0 ]]; then
    banner "P3 — auth server E2E"
    AUTH_ARGS=()
    [[ -n "$BASE_URL" ]] && AUTH_ARGS+=(--base-url "$BASE_URL")
    [[ "$E2E_INSECURE" -eq 1 ]] && AUTH_ARGS+=(--insecure)
    [[ "$WITH_RESILIENCE" -eq 1 ]] && AUTH_ARGS+=(--with-resilience)
    AUTH_ENV=()
    [[ -n "$ADMIN_PASSWORD" ]] && AUTH_ENV+=("AGENTGATE_ADMIN_PASSWORD=$ADMIN_PASSWORD")
    [[ -n "$APPROVER_PASSWORD" ]] && AUTH_ENV+=("AGENTGATE_APPROVER_PASSWORD=$APPROVER_PASSWORD")
    env "${AUTH_ENV[@]}" "$SCRIPT_DIR/e2e-auth.sh" "${AUTH_ARGS[@]}" || AUTH_RC=$?
else
    AUTH_SKIPPED=1
    tap_skip "P3 auth server E2E" "skipped with --skip-auth"
fi

# ===========================================================================
# P6 — agent E2E
# ===========================================================================
AGENT_RC=0
AGENT_SKIPPED=0
if [[ "$SKIP_AGENT" -eq 0 ]]; then
    banner "P6 — agent E2E"
    AGENT_ARGS=()
    [[ -n "$HOST" ]] && AGENT_ARGS+=(--host "$HOST")
    [[ -n "$SSH_KEY" ]] && AGENT_ARGS+=(--ssh-key "$SSH_KEY")
    [[ -n "$SSH_USER" ]] && AGENT_ARGS+=(--ssh-user "$SSH_USER")
    [[ -n "$BASE_URL" ]] && AGENT_ARGS+=(--auth-server-url "$BASE_URL")
    [[ -n "$OLLAMA_MODEL" ]] && AGENT_ARGS+=(--ollama-model "$OLLAMA_MODEL")
    "$SCRIPT_DIR/e2e-agent.sh" "${AGENT_ARGS[@]}" || AGENT_RC=$?
else
    AGENT_SKIPPED=1
    tap_skip "P6 agent E2E" "skipped with --skip-agent"
fi

# ===========================================================================
# Aggregate
# ===========================================================================
banner "run-e2e summary"
if [[ "$AUTH_SKIPPED" -eq 1 ]]; then
    printf '# auth:  SKIPPED\n'
elif [[ "$AUTH_RC" -eq 0 ]]; then
    printf '# auth:  PASS\n'
else
    printf '# auth:  FAIL (exit %d)\n' "$AUTH_RC"
fi
if [[ "$AGENT_SKIPPED" -eq 1 ]]; then
    printf '# agent: SKIPPED\n'
elif [[ "$AGENT_RC" -eq 0 ]]; then
    printf '# agent: PASS\n'
else
    printf '# agent: FAIL (exit %d)\n' "$AGENT_RC"
fi
printf '# static: %d passed, %d failed, %d skipped\n' \
    "$E2E_PASS" "$E2E_FAIL" "$E2E_SKIP"

if [[ "$E2E_FAIL" -gt 0 || "$AUTH_RC" -ne 0 || "$AGENT_RC" -ne 0 ]]; then
    printf '# RESULT: FAIL\n'
    exit 1
fi
printf '# RESULT: PASS\n'
exit 0
