#!/usr/bin/env bash
#
# e2e-agent.sh — AgentGate end-to-end suite for the secure-agent VM (over SSH).
#
# Covers Suites F–H of the E2E plan. Read-only tools and the AgentGate demo call
# are exercised deterministically by importing the deployed agent code on the VM
# (no LLM needed). The interactive, approval-gated file writes (G-04..G-07) are
# reported as SKIP with manual steps because they need a second terminal + model.
#
# Usage:
#   ./e2e-agent.sh [--host IP] [--ssh-key PATH] [--ssh-user USER]
#                   [--auth-server-url URL] [--ollama-model NAME]
#                   [--app-dir DIR] [--workspace DIR]
#                   [--nsg-name NAME] [--resource-group RG]
#
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=e2e-lib.sh
source "$SCRIPT_DIR/e2e-lib.sh"

PROG="$(basename "$0")"
HOST="${AGENT_HOST:-}"
SSH_USER="${SSH_USER:-agentgate}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/agentgate_ed25519}"
AUTH_SERVER_URL="${AGENTGATE_BASE_URL:-}"
OLLAMA_MODEL="${OLLAMA_MODEL:-llama3.2:latest}"
APP_DIR="${AGENT_DIR:-/opt/agentgate/app}"
WORKSPACE="${AGENT_WORKSPACE:-/opt/agentgate/sandbox}"
VENV="${AGENT_VENV:-/opt/agentgate/venv}"
NSG_NAME="${NSG_NAME:-}"
RESOURCE_GROUP="${RESOURCE_GROUP:-}"

usage() {
    cat <<EOF
Usage: $PROG [options]

Options:
      --host <ip>              Agent VM public IP (default: AGENT_HOST or terraform output)
      --ssh-key <path>         SSH private key (default: SSH_KEY or ~/.ssh/agentgate_ed25519)
      --ssh-user <user>        SSH user (default: SSH_USER or agentgate)
      --auth-server-url <url>  Auth server URL to verify against .env (default: terraform output)
      --ollama-model <name>    Expected Ollama model (default: llama3.2:latest)
      --app-dir <dir>          Remote app dir (default: /opt/agentgate/app)
      --workspace <dir>        Remote workspace dir (default: /opt/agentgate/sandbox)
      --nsg-name <name>        NSG name for H-05 (derived from RG if omitted)
      --resource-group <rg>    Resource group (default: terraform output)
  -h, --help                   Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --host)             HOST="${2:-}"; shift 2 ;;
        --ssh-key)          SSH_KEY="${2:-}"; shift 2 ;;
        --ssh-user)         SSH_USER="${2:-}"; shift 2 ;;
        --auth-server-url)  AUTH_SERVER_URL="${2:-}"; shift 2 ;;
        --ollama-model)     OLLAMA_MODEL="${2:-}"; shift 2 ;;
        --app-dir)          APP_DIR="${2:-}"; shift 2 ;;
        --workspace)        WORKSPACE="${2:-}"; shift 2 ;;
        --nsg-name)         NSG_NAME="${2:-}"; shift 2 ;;
        --resource-group)   RESOURCE_GROUP="${2:-}"; shift 2 ;;
        -h|--help)          usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

if [[ -z "$HOST" ]] && have terraform; then
    HOST="$(terraform -chdir="$TF_DIR" output -raw agent_vm_public_ip 2>/dev/null || true)"
fi
if [[ -z "$AUTH_SERVER_URL" ]] && have terraform; then
    AUTH_SERVER_URL="$(terraform -chdir="$TF_DIR" output -raw auth_server_url 2>/dev/null || true)"
fi
if [[ -z "$RESOURCE_GROUP" ]] && have terraform; then
    RESOURCE_GROUP="$(terraform -chdir="$TF_DIR" output -raw resource_group_name 2>/dev/null || true)"
fi
if [[ -z "$NSG_NAME" && "$RESOURCE_GROUP" =~ ^rg-(.+)-([^-]+)$ ]]; then
    NSG_NAME="nsg-${BASH_REMATCH[1]}-${BASH_REMATCH[2]}-agent"
fi

have ssh || die "ssh is required"
[[ -n "$HOST" ]] || die "agent host required (--host, AGENT_HOST, or terraform output)"
[[ -f "$SSH_KEY" ]] || die "SSH key not found: $SSH_KEY (use --ssh-key)"

MODEL_SHORT="${OLLAMA_MODEL%%:*}"
REMOTE="$SSH_USER@$HOST"
SSH_OPTS=(-i "$SSH_KEY" -o StrictHostKeyChecking=accept-new -o BatchMode=yes
    -o IdentitiesOnly=yes -o ConnectTimeout=10)

RUN_ID="$(date +%Y%m%d%H%M%S)-$$"

rsh() {
    ssh "${SSH_OPTS[@]}" "$REMOTE" "$@"
}

# rsh_script feeds a bash script to the remote host over stdin.
rsh_script() {
    ssh "${SSH_OPTS[@]}" "$REMOTE" 'bash -s'
}

note "Agent VM: $REMOTE"
note "Auth server: ${AUTH_SERVER_URL:-<unresolved>}"
note "Run id: $RUN_ID"

skip_remaining_remote() {
    local id
    for id in \
        "F-02 Ollama model present" \
        "F-03 deployed agent code present" \
        "F-04 .env present, mode 600, credentials" \
        "F-05 venv dependencies consistent" \
        "G-01 agent startup banner" \
        "G-02 read-only tools work" \
        "G-03 agent calls AgentGate demo" \
        "G-04 write_file approval flow" \
        "G-05 write_file rejection" \
        "G-06 delete_file approval flow" \
        "G-07 edit existing file" \
        "H-01 parent-directory path rejected" \
        "H-02 absolute path rejected" \
        "H-03 symlink traversal rejected"; do
        tap_skip "$id" "SSH unreachable"
    done
}

# ===========================================================================
# Suite F — agent VM infra
# ===========================================================================
banner "Suite F — agent VM infra"

REMOTE_OK=1
if rsh "true" >/dev/null 2>&1; then
    tap_ok "F-01 SSH reachable as $REMOTE"
else
    tap_fail "F-01 SSH reachable as $REMOTE"
    REMOTE_OK=0
fi

if [[ "$REMOTE_OK" -eq 0 ]]; then
    skip_remaining_remote
else

    model_out="$(rsh "ollama list 2>/dev/null" || true)"
    if [[ "$model_out" == *"$MODEL_SHORT"* ]]; then
        tap_ok "F-02 Ollama has model $OLLAMA_MODEL"
    else
        tags="$(rsh "curl -fsS --max-time 5 http://localhost:11434/api/tags 2>/dev/null" || true)"
        if [[ "$tags" == *"$MODEL_SHORT"* ]]; then
            tap_ok "F-02 Ollama has model $OLLAMA_MODEL"
        else
            tap_fail "F-02 Ollama has model $OLLAMA_MODEL"
            printf '#   ollama list: %s\n' "${model_out:0:200}"
        fi
    fi

    if rsh "test -f '$APP_DIR/main.py' && test -f '$APP_DIR/agentgate_client.py' && test -f '$APP_DIR/requirements.txt'" >/dev/null 2>&1; then
        tap_ok "F-03 deployed agent code present in $APP_DIR"
    else
        tap_fail "F-03 deployed agent code present in $APP_DIR"
    fi

    if rsh "test -f '$APP_DIR/.env'" >/dev/null 2>&1; then
        mode="$(rsh "stat -c '%a' '$APP_DIR/.env' 2>/dev/null" || true)"
        assert_eq "F-04 .env present with mode 600" "600" "$mode"
        keys_ok="$(rsh "grep -q '^AGENTGATE_CLIENT_ID=.' '$APP_DIR/.env' && grep -q '^AGENTGATE_CLIENT_SECRET=.' '$APP_DIR/.env' && grep -q '^AGENTGATE_AGENT_ID=.' '$APP_DIR/.env' && echo yes" || true)"
        assert_eq "F-04b .env has client id, secret, agent id" "yes" "$keys_ok"
        if [[ -n "$AUTH_SERVER_URL" ]]; then
            if rsh "grep -qxF 'AGENTGATE_BASE_URL=$AUTH_SERVER_URL' '$APP_DIR/.env'" >/dev/null 2>&1; then
                tap_ok "F-04c .env base URL matches auth server"
            else
                tap_fail "F-04c .env base URL matches auth server"
            fi
        else
            tap_skip "F-04c .env base URL matches auth server" "auth server URL unresolved"
        fi
    else
        tap_fail "F-04 .env present with mode 600"
        tap_skip "F-04b .env has client id, secret, agent id" ".env missing"
        tap_skip "F-04c .env base URL matches auth server" ".env missing"
    fi

    if rsh "$VENV/bin/pip check" >/dev/null 2>&1; then
        tap_ok "F-05 venv dependencies consistent (pip check)"
    else
        tap_fail "F-05 venv dependencies consistent (pip check)"
    fi

    # =======================================================================
    # Suite G — agent behavior
    # =======================================================================
    banner "Suite G — agent behavior"

    startup="$(rsh_script <<EOF
cd '$APP_DIR' || exit 1
printf '\n/quit\n' | '$VENV/bin/python' main.py 2>&1
EOF
)"
    assert_contains "G-01 startup reports AgentGate configured" "$startup" "AgentGate: configured"
    assert_contains "G-01b startup reports approval gate ready" "$startup" "File approval gate: ready"

    E2E_FILE="e2e-read-$RUN_ID.txt"
    E2E_CONTENT="e2e-content-$RUN_ID"
    rsh "printf '%s\n' '$E2E_CONTENT' > '$WORKSPACE/$E2E_FILE'" >/dev/null 2>&1 || true

    read_out="$(rsh_script <<EOF
cd '$APP_DIR' || exit 1
'$VENV/bin/python' - <<'PY'
from pathlib import Path
from file_tools import execute_tool
print(execute_tool('read_file', {'path': '$E2E_FILE'}, Path('$WORKSPACE')))
PY
EOF
)"
    assert_eq "G-02a read_file returns file contents" "$E2E_CONTENT" \
        "$(printf '%s' "$read_out" | tr -d '\r' | tail -n1)"

    list_out="$(rsh_script <<EOF
cd '$APP_DIR' || exit 1
'$VENV/bin/python' - <<'PY'
from pathlib import Path
from file_tools import execute_tool
print(execute_tool('list_files', {'path': ''}, Path('$WORKSPACE')))
PY
EOF
)"
    assert_contains "G-02b list_files includes the test file" "$list_out" "$E2E_FILE"

    demo_out="$(rsh_script <<EOF
cd '$APP_DIR' || exit 1
'$VENV/bin/python' - <<'PY'
from config import load_environment
load_environment()
from agentgate_client import AgentGateClient
print(AgentGateClient.from_env().call_demo_tool())
PY
EOF
)"
    assert_contains "G-03 agent calls AgentGate demo (status ok)" "$demo_out" '"status": "ok"'
    assert_contains "G-03b demo reports agent principal" "$demo_out" '"principal_type": "agent"'

    tap_skip "G-04 write_file approval flow (create)" "manual: needs model + approving in a 2nd terminal"
    tap_skip "G-05 write_file rejection leaves file unchanged" "manual: needs model + rejecting in a 2nd terminal"
    tap_skip "G-06 delete_file approval flow" "manual: needs model + approving in a 2nd terminal"
    tap_skip "G-07 edit existing file (file.edit)" "manual: needs model + approving in a 2nd terminal"

    # =======================================================================
    # Suite H — security (remote portion)
    # =======================================================================
    banner "Suite H — security"

    trav_out="$(rsh_script <<EOF
cd '$APP_DIR' || exit 1
'$VENV/bin/python' - <<'PY'
from pathlib import Path
from file_tools import execute_tool
from errors import ToolError
try:
    execute_tool('read_file', {'path': '../etc/passwd'}, Path('$WORKSPACE'))
    print('NO_ERROR')
except ToolError as e:
    print('ToolError:', e)
PY
EOF
)"
    assert_contains "H-01 parent-directory path rejected" "$trav_out" "ToolError:"
    assert_contains "H-01b rejection cites parent-directory" "$trav_out" "Parent-directory"

    abs_out="$(rsh_script <<EOF
cd '$APP_DIR' || exit 1
'$VENV/bin/python' - <<'PY'
from pathlib import Path
from file_tools import execute_tool
from errors import ToolError
try:
    execute_tool('read_file', {'path': '/etc/passwd'}, Path('$WORKSPACE'))
    print('NO_ERROR')
except ToolError as e:
    print('ToolError:', e)
PY
EOF
)"
    assert_contains "H-02 absolute path rejected" "$abs_out" "ToolError:"
    assert_contains "H-02b rejection cites absolute paths" "$abs_out" "Absolute paths"

    LINK="e2e-link-$RUN_ID"
    rsh "ln -sf /etc/passwd '$WORKSPACE/$LINK'" >/dev/null 2>&1 || true
    link_out="$(rsh_script <<EOF
cd '$APP_DIR' || exit 1
'$VENV/bin/python' - <<'PY'
from pathlib import Path
from file_tools import execute_tool
from errors import ToolError
try:
    execute_tool('read_file', {'path': '$LINK'}, Path('$WORKSPACE'))
    print('NO_ERROR')
except ToolError as e:
    print('ToolError:', e)
PY
EOF
)"
    assert_contains "H-03 symlink traversal rejected" "$link_out" "ToolError:"
    assert_contains "H-03b rejection cites symbolic links" "$link_out" "Symbolic links"

    rsh "rm -f '$WORKSPACE/$LINK' '$WORKSPACE/$E2E_FILE'" >/dev/null 2>&1 || true

fi  # REMOTE_OK

# ===========================================================================
# Suite H — network / NSG (does not require SSH)
# ===========================================================================
if curl --max-time 5 -sS "http://$HOST:11434/api/tags" >/dev/null 2>&1; then
    tap_fail "H-04 Ollama :11434 not reachable from the internet"
else
    tap_ok "H-04 Ollama :11434 not reachable from the internet"
fi

if have az && [[ -n "$RESOURCE_GROUP" && -n "$NSG_NAME" ]]; then
    prefixes="$(az network nsg rule show -g "$RESOURCE_GROUP" --nsg-name "$NSG_NAME" \
        -n allow-ssh --query 'sourceAddressPrefixes' -o tsv 2>/dev/null || true)"
    if [[ -z "$prefixes" ]]; then
        tap_skip "H-05 SSH allowlist is not 0.0.0.0/0" "could not query NSG rule allow-ssh"
    elif [[ "$prefixes" == *"0.0.0.0/0"* || "$prefixes" == *"*"* ]]; then
        tap_fail "H-05 SSH allowlist is not 0.0.0.0/0 (got: $(printf '%s' "$prefixes" | tr '\n' ' '))"
    else
        tap_ok "H-05 SSH allowlist is narrow ($(printf '%s' "$prefixes" | tr '\n' ' '))"
    fi
else
    tap_skip "H-05 SSH allowlist is not 0.0.0.0/0" "az CLI or NSG name unavailable"
fi

e2e_summary "e2e-agent"
