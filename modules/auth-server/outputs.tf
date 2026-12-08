output "name" { value = azurerm_linux_web_app.this.name }

output "default_hostname" {
  value = "https://${azurerm_linux_web_app.this.default_hostname}"
}

# Shared with the frontend web app so it reuses the same plan.
output "service_plan_id" { value = azurerm_service_plan.this.id }
