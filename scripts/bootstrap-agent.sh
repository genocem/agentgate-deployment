#!/usr/bin/env bash
#
# Bootstrap the agent VM: upload secure-agent, write .env, install Python deps.
# Connects over SSH. Does NOT print or persist secrets to Terraform outputs.
#
set -euo pipefail

PROG="$(basename "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$TF_DIR/../.." && pwd)"

# Resolve from Terraform outputs unless provided.
AGENT_HOST="${AGENT_HOST:-$(terraform -chdir="$TF_DIR" output -raw agent_vm_public_ip 2>/dev/null || true)}"
SSH_USER="${SSH_USER:-agentgate}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/agentgate_ed25519}"
AUTH_SERVER_URL="${AUTH_SERVER_URL:-}"
CLIENT_ID="${CLIENT_ID:-}"
CLIENT_SECRET="${CLIENT_SECRET:-}"
AGENT_ID="${AGENT_ID:-}"
OLLAMA_MODEL="${OLLAMA_MODEL:-llama3.2:latest}"
REMOTE_DIR="/opt/agentgate/app"

err() { printf '%s: %s\n' "$PROG" "$*" >&2; }
die() { err "$*"; exit 1; }

usage() {
    cat <<EOF
Usage: $PROG --auth-server-url <url> --client-id <id> --client-secret <secret> --agent-id <uuid>
             [--ssh-key <path>] [--ssh-user <u>] [--host <ip>]

Non-secret defaults are resolved from \`terraform output\`. Secrets (client-secret) are not printed.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --auth-server-url) AUTH_SERVER_URL="${2:-}"; shift 2 ;;
        --client-id)       CLIENT_ID="${2:-}"; shift 2 ;;
        --client-secret)   CLIENT_SECRET="${2:-}"; shift 2 ;;
        --agent-id)        AGENT_ID="${2:-}"; shift 2 ;;
        --ssh-key)         SSH_KEY="${2:-}"; shift 2 ;;
        --ssh-user)        SSH_USER="${2:-}"; shift 2 ;;
        --host)            AGENT_HOST="${2:-}"; shift 2 ;;
        -h|--help)         usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

[[ -n "$AGENT_HOST" ]]     || die "could not resolve agent host (set --host or run terraform apply)"
[[ -n "$AUTH_SERVER_URL" ]] || die "--auth-server-url is required"
[[ -n "$CLIENT_ID" ]]      || die "--client-id is required"
[[ -n "$CLIENT_SECRET" ]]  || die "--client-secret is required"
[[ -n "$AGENT_ID" ]]       || die "--agent-id is required"
[[ -f "$SSH_KEY" ]]        || die "SSH key not found: $SSH_KEY"

SSH_OPTS=(-i "$SSH_KEY" -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o IdentitiesOnly=yes)
REMOTE="$SSH_USER@$AGENT_HOST"

echo "==> Preparing remote directories"
ssh "${SSH_OPTS[@]}" "$REMOTE" \
    "sudo mkdir -p '$REMOTE_DIR' /opt/agentgate/sandbox && sudo chown -R '$SSH_USER':'$SSH_USER' /opt/agentgate"

echo "==> Uploading secure-agent (excluding .git/.env)"
tar -C "$REPO_ROOT/secure-agent" --exclude='.git' --exclude='.env' -czf - . \
    | ssh "${SSH_OPTS[@]}" "$REMOTE" "tar -xzf - -C '$REMOTE_DIR'"

# Write .env to a temp file then scp it; never echo the secret.
TMP_ENV="$(mktemp)"; trap 'rm -f "$TMP_ENV"' EXIT
{
    printf 'AGENTGATE_BASE_URL=%s\n' "$AUTH_SERVER_URL"
    printf 'AGENTGATE_CLIENT_ID=%s\n' "$CLIENT_ID"
    printf 'AGENTGATE_CLIENT_SECRET=%s\n' "$CLIENT_SECRET"
    printf 'AGENTGATE_AGENT_ID=%s\n' "$AGENT_ID"
    printf 'OLLAMA_BASE_URL=http://localhost:11434\n'
    printf 'OLLAMA_MODEL=%s\n' "$OLLAMA_MODEL"
    printf 'AGENT_DEFAULT_WORKSPACE=/opt/agentgate/sandbox\n'
} > "$TMP_ENV"

echo "==> Writing remote .env (secrets not printed)"
scp "${SSH_OPTS[@]}" "$TMP_ENV" "$REMOTE:$REMOTE_DIR/.env"
ssh "${SSH_OPTS[@]}" "$REMOTE" "chmod 600 '$REMOTE_DIR/.env'"

echo "==> Installing Python dependencies"
ssh "${SSH_OPTS[@]}" "$REMOTE" \
    "python3 -m venv /opt/agentgate/venv 2>/dev/null || true; /opt/agentgate/venv/bin/pip install --upgrade pip >/dev/null && /opt/agentgate/venv/bin/pip install -r '$REMOTE_DIR/requirements.txt'"

# Upload the bash approval helper for convenience.
if [[ -f "$REPO_ROOT/secure-agent/approve_request.sh" ]]; then
    scp "${SSH_OPTS[@]}" "$REPO_ROOT/secure-agent/approve_request.sh" "$REMOTE:$REMOTE_DIR/approve_request.sh"
    ssh "${SSH_OPTS[@]}" "$REMOTE" "chmod +x '$REMOTE_DIR/approve_request.sh'"
fi

echo "==> Done. Run interactively:"
echo "    ssh ${SSH_OPTS[*]} $REMOTE"
echo "    cd $REMOTE_DIR && /opt/agentgate/venv/bin/python main.py"
