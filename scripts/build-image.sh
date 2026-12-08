#!/usr/bin/env bash
#
# Build & push the agentgate-auth-server image from its existing Dockerfile to ACR.
# Uses `az acr build` (no local Docker daemon needed).
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$TF_DIR/../.." && pwd)"

BACKEND_DIR="${BACKEND_DIR:-$REPO_ROOT/agentgate-auth-server}"

ACR_NAME="${ACR_NAME:-$(terraform -chdir="$TF_DIR" output -raw acr_name)}"
IMAGE="${IMAGE:-agentgate-auth-server}"
TAG="${TAG:-latest}"
DOCKERFILE="${DOCKERFILE:-$BACKEND_DIR/Dockerfile}"
CONTEXT="${CONTEXT:-$BACKEND_DIR}"

command -v az >/dev/null 2>&1 || { echo "az CLI is required" >&2; exit 1; }

# Log `az` in via service principal using already-set ARM_* env vars if not already authenticated.
# NOTE: ARM_SUBSCRIPTION_ID/ARM_TENANT_ID/ARM_CLIENT_ID/ARM_CLIENT_SECRET are NOT checked; supplied empty => az fails.
if ! az account show >/dev/null 2>&1; then
    az login --service-principal \
        -u "${ARM_CLIENT_ID:-}" \
        -p "${ARM_CLIENT_SECRET:-}" \
        --tenant "${ARM_TENANT_ID:-}" \
        --only-show-errors
    az account set --subscription "${ARM_SUBSCRIPTION_ID:-}" || true
fi

echo "Building $IMAGE:$TAG -> acr $ACR_NAME"
az acr build \
    -r "$ACR_NAME" \
    -t "$IMAGE:$TAG" \
    -f "$DOCKERFILE" \
    "$CONTEXT"

echo "Pushed $ACR_NAME.azurecr.io/$IMAGE:$TAG (verify actual login server: terraform output acr_login_server)"
