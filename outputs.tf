output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "auth_server_url" {
  value = module.auth_server.default_hostname
}

# Browser-facing dashboard (same-origin proxy to the auth server).
output "frontend_url" {
  value = module.frontend.default_hostname
}

output "acr_name" {
  value = module.registry.name
}

output "acr_login_server" {
  value = module.registry.login_server
}

output "agent_vm_public_ip" {
  value = module.agent_vm.public_ip_address
}

output "agent_vm_ssh" {
  value = "${var.agent_vm_admin_username}@${module.agent_vm.public_ip_address}"
}

output "agent_vm_name" {
  value = module.agent_vm.name
}

# Convenience hint for secure-agent/.env (non-secret fields).
output "agentgate_env_hint" {
  value = join("\n", [
    "AGENTGATE_BASE_URL=${module.auth_server.default_hostname}",
    "OLLAMA_BASE_URL=http://localhost:11434",
    "OLLAMA_MODEL=${var.ollama_model}",
    "AGENT_DEFAULT_WORKSPACE=/opt/agentgate/sandbox",
  ])
}

# When Terraform generated the SSH keypair, expose it (sensitive). Save then `chmod 600`.
output "agent_vm_ssh_private_key" {
  value     = try(tls_private_key.agent_ssh[0].private_key_openssh, null)
  sensitive = true
}

output "agent_vm_ssh_public_key" {
  value = local.agent_ssh_public_key
}
