resource "azurerm_resource_group" "this" {
  name     = local.resource_group_name
  location = local.location
}

module "registry" {
  source = "./modules/registry"

  name                = local.acr_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  sku                 = var.acr_sku
  admin_enabled       = var.acr_admin_enabled
}

module "auth_server" {
  source = "./modules/auth-server"

  name                = local.app_service_name
  plan_name           = local.app_service_plan
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  app_service_sku     = var.app_service_sku

  acr_login_server   = module.registry.login_server
  acr_admin_username = module.registry.admin_username
  acr_admin_password = module.registry.admin_password
  docker_image_name  = "${local.docker_image}:${local.server_image_tag}"

  admin_password    = var.admin_password
  approver_password = var.approver_password
}

module "frontend" {
  source = "./modules/frontend"

  name                = local.frontend_app_service_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  service_plan_id     = module.auth_server.service_plan_id

  acr_login_server   = module.registry.login_server
  acr_admin_username = module.registry.admin_username
  acr_admin_password = module.registry.admin_password
  docker_image_name  = "${local.frontend_docker_image}:${local.frontend_image_tag}"

  # The dashboard proxies auth/API calls here; it is the browser-facing origin.
  auth_server_url = module.auth_server.default_hostname
}

module "network" {
  source = "./modules/network"

  vnet_name           = local.vnet_name
  nsg_name            = local.nsg_name
  subnet_name         = local.subnet_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  vnet_cidr           = var.vnet_cidr
  agent_subnet_cidr   = var.agent_subnet_cidr
  allow_ssh_cidrs     = var.allow_ssh_cidrs
}

module "agent_vm" {
  source = "./modules/agent-vm"

  name                = local.vm_name
  nic_name            = local.vm_nic_name
  public_ip_name      = local.vm_pip_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  size                = local.vm_size
  subnet_id           = module.network.agent_subnet_id
  admin_username      = var.agent_vm_admin_username
  ssh_public_key      = local.agent_ssh_public_key
  ollama_model        = var.ollama_model
}

# Optional generated SSH keypair when no public key is supplied.
resource "tls_private_key" "agent_ssh" {
  count     = var.generate_ssh_key && var.agent_vm_ssh_public_key == "" ? 1 : 0
  algorithm = "ED25519"
}
