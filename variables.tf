variable "location" {
  type    = string
  default = "westeurope"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "prefix" {
  type    = string
  default = "agentgate"
}

# --- app secrets (NOT Azure/ARM credentials; inject via tfvars/secrets, marked sensitive) ---
variable "admin_password" {
  type        = string
  sensitive   = true
  default     = "changeme-admin"
  description = "Password for the in-memory 'admin' user. Override outside prototypes."
}

variable "approver_password" {
  type        = string
  sensitive   = true
  default     = "changeme-approver"
  description = "Password for the in-memory 'approver' user. Override outside prototypes."
}

# --- container registry / server image ---
variable "acr_sku" {
  type    = string
  default = "Basic"
}

variable "acr_admin_enabled" {
  type    = bool
  default = true
}

variable "server_image_tag" {
  type    = string
  default = "latest"
}

variable "app_service_sku" {
  type        = string
  default     = "B1"
  description = "Linux App Service plan SKU."
}

variable "frontend_image_tag" {
  type        = string
  default     = "latest"
  description = "Tag for the frontend dashboard image pushed to ACR."
}

# --- agent VM ---
variable "agent_vm_size" {
  type    = string
  default = "Standard_D4s_v3"
}

variable "use_gpu" {
  type    = bool
  default = false
}

variable "gpu_vm_size" {
  type    = string
  default = "Standard_NC4as_T4_v3"
}

variable "agent_vm_admin_username" {
  type    = string
  default = "agentgate"
}

variable "agent_vm_ssh_public_key" {
  type        = string
  default     = ""
  description = "OpenSSH public key CONTENT (single line, e.g. `ssh-ed25519 AAAA... you@host`), NOT a filesystem path. Empty + generate_ssh_key=true => Terraform generates one."
}

variable "generate_ssh_key" {
  type        = bool
  default     = true
  description = "Generate an ed25519 keypair when agent_vm_ssh_public_key is empty."
}

variable "allow_ssh_cidrs" {
  type        = list(string)
  default     = ["0.0.0.0/0"]
  description = "CIDRs allowed to SSH. Narrow to your IP in real use."
}

variable "ollama_model" {
  type    = string
  default = "llama3.2:latest"
}

# network
variable "vnet_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "agent_subnet_cidr" {
  type    = string
  default = "10.0.1.0/24"
}
