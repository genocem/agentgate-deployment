# AgentGate on Azure (Terraform)

Well-structured Terraform for a **testing** deployment of both projects:

- `agentgate-auth-server` → container built from `agentgate-auth-server/Dockerfile`, hosted on **App Service for Linux (Containers)** with HTTPS.
- `secure-agent` + **Ollama** → Azure Linux VM (agent host + workspace).

## Prerequisites

- Terraform `>= 1.5`.
- `az` CLI (to build/push the image) and Docker, OR `az acr build` (no local Docker needed).
- The following are already exported in the environment. **They are not validated** and must not be checked in scripts or Terraform variables:
  ```bash
  export ARM_SUBSCRIPTION_ID="your-subscription-id"
  export ARM_TENANT_ID="your-tenant-id"
  export ARM_CLIENT_ID="your-client-id"
  export ARM_CLIENT_SECRET="your-client-secret"
  ```
- An SSH public key for the agent VM. Either leave `agent_vm_ssh_public_key = ""` (Terraform generates an ed25519 keypair; private key output `agent_vm_ssh_private_key`), or pass **key content** (`ssh-ed25519 AAAA... you@host`), not a filesystem path. A path to a `.pub` file is also accepted via `file()`.

## Layout

```
deployment/terraform/
├── versions.tf provider.tf backend.tf main.tf variables.tf outputs.tf locals.tf
├── terraform.tfvars.example
├── modules/{registry,auth-server,frontend,network,agent-vm}
└── scripts/{build-image.sh,build-frontend-image.sh,bootstrap-agent.sh,register-agent.sh}
```

## Run

```bash
cp terraform.tfvars.example terraform.tfvars   # edit; tfvars is git-ignored
terraform init
terraform plan
terraform apply

# 1) Build & push the server image from the existing Dockerfile
./scripts/build-image.sh

# 2) Build & push the dashboard image (nginx SPA + same-origin API proxy)
./scripts/build-frontend-image.sh

# 3) Register an agent (admin form login + CSRF)
./scripts/register-agent.sh \
  --base-url "$(terraform output -raw auth_server_url)" \
  --username admin --name file-agent \
  --scopes tools.read,tools.invoke

# 4) Bootstrap the agent VM (upload code, write .env, install deps)
./scripts/bootstrap-agent.sh \
  --auth-server-url "$(terraform output -raw auth_server_url)" \
  --client-id <clientId> --client-secret <clientSecret> --agent-id <agentId> \
  --ssh-key ~/.ssh/agentgate_ed25519
```

See the generated `outputs` for `auth_server_url`, `frontend_url`, `acr_*`, `agent_vm_*`, `agentgate_env_hint`.

Both image scripts use ACR (`az acr build`) and expect sibling checkouts named
`agentgate-auth-server` and `frontend_ai_approval` (the old `frontend` name still
works). Override with `BACKEND_DIR`/`FRONTEND_DIR` if needed.

The **browser-facing link is `terraform output -raw frontend_url`** (e.g.
`https://agentgate-frontend-dev.azurewebsites.net`). Its nginx reverse-proxies
`/login`, `/logout`, `/api`, `/oauth2` and `/.well-known` to the auth server, so
the dashboard and the API share one origin (cookies and CSRF work unchanged).
The frontend reuses the auth server's App Service plan (no extra plan cost).

## Approvals (bash helper)

```bash
secure-agent/approve_request.sh -u "$(terraform output -raw auth_server_url)" \
  -i <approval-id> -d APPROVED
```

## End-to-end tests

The `scripts/e2e-*.sh` harness implements the end-to-end plan
(see `/home/ahmed/.opencode/plan/e2e-test-plan.md`). It emits TAP-ish output and
exits non-zero on failure. Server state is in-memory, so every run registers
uniquely named agents and never assumes persistence.

| Suite | Script | Covers |
|---|---|---|
| A–E, H-06 | `e2e-auth.sh` | discovery, admin registration, tokens/JWT, demo tool, approvals, secret leak |
| F–H | `e2e-agent.sh` | VM SSH, Ollama/model, `.env`, startup, read-only tools, demo call, traversal, NSG |
| P0 | `run-e2e.sh` | `bash -n`, `terraform validate/fmt`, optional unit tests |

```bash
# Full run — URL/IP resolved from terraform output
export AGENTGATE_ADMIN_PASSWORD='...'
export AGENTGATE_APPROVER_PASSWORD='...'
./scripts/run-e2e.sh

# Or via make
make e2e
make e2e-static
make e2e-auth BASE_URL="$(terraform output -raw auth_server_url)"
make e2e-agent HOST="$(terraform output -raw agent_vm_public_ip)" SSH_KEY=~/.ssh/agentgate_ed25519
make e2e-unit     # python + java unit tests
```

Notes:

- `e2e-agent.sh` exercises read-only tools and the AgentGate demo call by
  importing the deployed agent code on the VM (no LLM needed). The interactive,
  approval-gated writes (G-04..G-07) are reported `SKIP` with manual steps.
- `--with-resilience` runs destructive Suite I (`az webapp restart`); use it only
  when you accept that in-memory state is wiped.
- `H-04` (Ollama not public) and `H-05` (SSH allowlist) run without SSH and need
  `az` logged in for H-05.

## Notes

- In-memory server state: restart wipes agents/approvals/keys → re-register + refresh `.env`.
- `https_only = true`; `WEBSITES_PORT=9000` routes App Service to the Spring Boot port.
- Keep `allow_ssh_cidrs` narrow; Ollama `:11434` stays localhost-only on the VM.
- Local backend by default; see commented remote `azurerm` backend in `backend.tf`.
