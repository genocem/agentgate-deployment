output "vnet_id" { value = azurerm_virtual_network.this.id }
output "agent_subnet_id" { value = azurerm_subnet.agent.id }
output "agent_nsg_id" { value = azurerm_network_security_group.agent.id }
