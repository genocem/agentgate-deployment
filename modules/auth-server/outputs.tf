output "name" { value = azurerm_linux_web_app.this.name }

output "default_hostname" {
  value = "https://${azurerm_linux_web_app.this.default_hostname}"
}
