# So far

## What was done

- Reviewed the two-part prototype; gathered structure, contracts, and deployment model.
- Converted `approve_request.ps1` → **`secure-agent/approve_request.sh`** (CSRF login + `X-CSRF-TOKEN`, `-i`/`-d`/`-u`/`-U`); kept `.ps1`. Verified against a mock.
- Updated `secure-agent` prints/README; fixed `workspace.py` `..` rejection cross-platform. Agent tests 24/24; `bash -n`.
- Built `deployment/terraform/` (azurerm `~>4`, `tls ~>4`):
  - `agentgate-auth-server` image → **ACR**; **App Service for Linux Containers** (`WEBSITES_PORT=9000`, `https_only`, `AGENTGATE_*_PASSWORD`, `always_on`, `B1`).
  - Linux VM + NIC + static IP + NSG + VNet; cloud-init installs Ollama + `llama3.2`; CPU `Standard_D4s_v3`, GPU opt-in; optional ed25519 keypair.
  - `modules/{registry,auth-server,network,agent-vm}`, `scripts/`, `terraform.tfvars.example`, local backend, `.gitignore`, README.
- **No `ARM_*` validation.** Uses existing `agentgate-auth-server/Dockerfile`.
- Fixed SSH-key bug: `admin_ssh_key.public_key` needs key **content** (or `file()`), not a path; `pathexpand`/`trimspace`.
- **Applied** (`0 added, 1 changed, 0 destroyed`): NSG `allow-ssh` `0.0.0.0/0` → `197.26.155.146/32`. No drift. ARM env from `.bashrc`.
- **SSH verified** to `agentgate@52.143.56.200`. Cause of `Too many authentication failures`: `ssh-agent` many keys + no `IdentitiesOnly`. Fix: `ssh -i ~/.ssh/agentgate_ed25519 -o IdentitiesOnly=yes …`.

## Key facts

- `auth_server_url=https://agentgate-auth-dev.azurewebsites.net`, `acr=agentgatedevwesteuropeacr`, `rg=rg-agentgate-dev`, VM `52.143.56.200`, user `agentgate`.
- Auth server **in-memory**: restart wipes agents/approvals/keys.
- Server in-memory + `changeme-*` defaults; `terraform.tfvars` currently only sets `allow_ssh_cidrs`.

## Missions (open)

### Mission 1 — ACR jobs during `terraform apply`
Make image build/push run inside `terraform apply`, not `scripts/build-image.sh`. Build `agentgate-auth-server:latest` from `agentgate-auth-server/Dockerfile`, push to `module.registry`, ensure ordering before App Service pulls; wire a restart. Implement in `deployment/terraform` only. (`az acr build` or `azurerm_container_registry_task`; no `ARM_*` checks.)

### Mission 2 — Bootstrapping via Ansible
Move all bootstrapping out of `modules/agent-vm/cloud-init.yaml` + `scripts/bootstrap-agent.sh`. Use an Ansible project: inventory from Terraform outputs; playbooks to install Python/Ollama, pull model, upload `secure-agent`, write `.env`, `pip`, start agent; run after `terraform apply`.
