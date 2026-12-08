locals {
  name_suffix  = lower(replace(var.environment, "-", ""))
  prefix_short = lower(replace(var.prefix, "-", ""))

  resource_group_name = "rg-${var.prefix}-${var.environment}"
  location            = var.location

  # ACR name: alphanumeric, 5-50 chars
  acr_name = "${local.prefix_short}${local.name_suffix}${lower(replace(var.location, "-", ""))}acr"

  app_service_name = "${var.prefix}-auth-${var.environment}"
  app_service_plan = "${var.prefix}-auth-${var.environment}-plan"

  frontend_app_service_name = "${var.prefix}-frontend-${var.environment}"

  vnet_name   = "vnet-${var.prefix}-${var.environment}"
  subnet_name = "snet-agent"
  nsg_name    = "nsg-${var.prefix}-${var.environment}-agent"

  vm_name          = "vm-${var.prefix}-agent-${var.environment}"
  vm_nic_name      = "nic-${var.prefix}-agent-${var.environment}"
  vm_pip_name      = "pip-${var.prefix}-agent-${var.environment}"
  vm_size          = var.use_gpu ? var.gpu_vm_size : var.agent_vm_size
  docker_image     = "${var.prefix}-auth-server"
  server_image_tag = var.server_image_tag

  frontend_docker_image = "${var.prefix}-frontend"
  frontend_image_tag    = var.frontend_image_tag
}

# Resolve SSH public key for the agent VM.
locals {
  agent_ssh_public_key = var.agent_vm_ssh_public_key != "" ? trimspace(
    try(file(pathexpand(var.agent_vm_ssh_public_key)), var.agent_vm_ssh_public_key)
  ) : try(tls_private_key.agent_ssh[0].public_key_openssh, "")
}
