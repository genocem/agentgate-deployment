#!/usr/bin/env bash
#
# Build & push the AgentGate frontend (nginx SPA) image to ACR.
# Uses `az acr build` (no local Docker daemon needed).
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$TF_DIR/../.." && pwd)"

# The dashboard repo is checked out as `frontend_ai_approval`; accept `frontend`
# too for older layouts.
FRONTEND_DIR="${FRONTEND_DIR:-$REPO_ROOT/frontend_ai_approval}"
if [ ! -d "$FRONTEND_DIR" ] && [ -d "$REPO_ROOT/frontend" ]; then
    FRONTEND_DIR="$REPO_ROOT/frontend"
fi

ACR_NAME="${ACR_NAME:-$(terraform -chdir="$TF_DIR" output -raw acr_name)}"
IMAGE="${IMAGE:-agentgate-frontend}"
TAG="${TAG:-latest}"
DOCKERFILE="${DOCKERFILE:-$FRONTEND_DIR/Dockerfile}"
CONTEXT="${CONTEXT:-$FRONTEND_DIR}"

command -v az >/dev/null 2>&1 || { echo "az CLI is required" >&2; exit 1; }

# Log `az` in via service principal using already-set ARM_* env vars if needed.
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

echo "Pushed $ACR_NAME.azurecr.io/$IMAGE:$TAG"
